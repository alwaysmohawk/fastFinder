-- VTX control: Betaflight MSP tunnelled over CRSF (ExpressLRS).
-- mspXxx is the transport (one request at a time), vtxXxx the sequence on top.
-- A request ends in its callback with: the payload table on success,
-- false if the quad rejected it, nil if nothing came back.

local MSP_VTX_CONFIG, MSP_SET_VTX_CONFIG = 88, 89
local mspSeq = 0                      -- outgoing chunk counter, mod 16
local mspCb                           -- set while a request is outstanding
local mspCmd, mspFrame, mspAt, mspSent, mspTries, mspWait, mspDeadline
local mspRx, mspRxSize, mspRxSeq      -- reply being assembled

-- Our largest request is 7 body bytes (size, cmd, 4 payload, crc), so every
-- request fits one frame and there is no chunking on the way out.
local function mspStart(cmd, payload, cb, delay, quick)
  local n = payload and #payload or 0
  local frame = { 0xC8, 0xEA, 0, n, cmd, 0, 0, 0, 0, 0 }
  local crc = bit32.bxor(n, cmd)
  for i = 1, n do
    frame[5 + i] = payload[i]
    crc = bit32.bxor(crc, payload[i])
  end
  frame[6 + n] = crc
  mspCmd, mspFrame, mspCb = cmd, frame, cb
  mspSent, mspRx = false, nil
  mspTries = quick and 1 or 3
  mspWait = quick and 80 or 100
  mspAt = getTime() + (delay or 0)
  mspDeadline = mspAt + mspWait
end

local function mspFinish(result)
  local cb = mspCb
  mspCb, mspRx = nil, nil
  cb(result)                          -- may start the next request
end

local function mspHandle(d)
  if d[1] ~= 0xEA or d[2] ~= 0xC8 or not d[3] then return end
  local status = d[3]
  local seq, i = bit32.band(status, 0x0F), 4
  if bit32.band(status, 0x10) ~= 0 then
    local v1 = bit32.band(status, 0x60) == 0x20
    mspRx = nil
    if v1 and d[5] ~= mspCmd then return end
    if bit32.band(status, 0x80) ~= 0 then return mspFinish(false) end
    mspRx, mspRxSize = {}, d[4] or 0
    i = v1 and 6 or 5
  elseif not mspRx or seq ~= (mspRxSeq + 1) % 16 then
    mspRx = nil                       -- a frame went missing; let it time out
    return
  end
  mspRxSeq = seq
  while #mspRx < mspRxSize and d[i] do
    mspRx[#mspRx + 1] = d[i]
    i = i + 1
  end
  if #mspRx >= mspRxSize then mspFinish(mspRx) end
end

local function mspTick()
  -- Drain even when idle: the radio's queue drops new frames once it is full.
  for _ = 1, 6 do
    local cmd, data = crossfireTelemetryPop()
    if not cmd then break end
    if cmd == 0x7B and data and mspCb and mspSent then mspHandle(data) end
  end
  local now = getTime()
  if mspCb and now >= mspDeadline then
    mspTries = mspTries - 1
    if mspTries > 0 then
      mspSent, mspRx, mspDeadline = false, nil, now + mspWait
    else
      mspFinish(nil)
    end
  end
  if mspCb and not mspSent and now >= mspAt then
    mspFrame[3] = 0x30 + mspSeq       -- version 1, start of message
    if crossfireTelemetryPush(mspCmd == MSP_SET_VTX_CONFIG and 0x7C or 0x7A, mspFrame) then
      mspSeq = (mspSeq + 1) % 16
      mspSent, mspDeadline = true, now + mspWait
    end
  end
end

local vtx = { state = "on" }
local vtxHeld = "on"                  -- what the quad is assumed to be doing while "busy"
local vtxEnc, vtxPower                -- original settings
local vtxChecks                       -- pit verify reads left
local vtxRestoring                    -- nil, "slow" or "quick"
local vtxRounds                       -- restore attempts left

local function vtxSay(msg)
  vtx.msg, vtx.msgT = msg, getTime()
end

local function vtxSettle(state, msg)
  vtx.state, vtxHeld, vtxRestoring = state, state, nil
  vtxSay(msg)
end

local function vtxWrite(power, pit, cb, quick)
  mspStart(MSP_SET_VTX_CONFIG, { vtxEnc % 256, math.floor(vtxEnc / 256), power, pit }, cb, 0, quick)
end

-- Once a write has gone out, silence means we can't tell. Report "down" so that
-- restoring stays available, both from the button and on exit.
local function vtxUnsure(state)
  vtxSettle(state, "No reply. VTX may be down")
end

local function vtxOnLow(r)
  if r == nil then vtxUnsure(vtxPower > 1 and "low" or "pit")
  elseif r and vtxPower > 1 then vtxSettle("low", "VTX at lowest power")
  else vtxSettle("on", "VTX can't go lower") end
end

local function vtxOnVerify(r)
  if r and r[5] == 1 then return vtxSettle("pit", "VTX off (pit mode)") end
  if r == nil then return vtxUnsure("pit") end
  vtxChecks = vtxChecks - 1
  if vtxChecks > 0 then
    mspStart(MSP_VTX_CONFIG, nil, vtxOnVerify, 50)
  else                                -- drop the pit request, go to lowest power
    vtxWrite(math.min(vtxPower, 1), 0, vtxOnLow)
  end
end

local function vtxOnPitSet(r)
  if r == false then return vtxSettle("on", "Quad refused VTX change") end
  -- SmartAudio and friends apply pit mode some time after the quad has accepted
  -- it, so poll the live status. Also done after a lost reply: the write may have landed.
  vtxChecks = 4
  mspStart(MSP_VTX_CONFIG, nil, vtxOnVerify, 50)
end

local function vtxOnConfig(r)
  if not r then return vtxSettle("on", "No reply. Telemetry on?") end
  if #r < 8 or r[1] == 0 or r[1] == 255 or r[8] == 0 then
    return vtxSettle("on", "No VTX control on quad")
  end
  local byBand = r[2] > 0 and r[3] > 0
  vtxEnc = byBand and (r[2] - 1) * 8 + r[3] - 1 or r[6] + r[7] * 256
  vtxPower = r[4]
  if r[5] == 1 then return vtxSettle("pit", "VTX already in pit mode") end
  vtxHeld = "pit"
  vtxWrite(vtxPower, 1, vtxOnPitSet)
end

-- An acknowledged restore is not proof. The ack may belong to an earlier write,
-- and Betaflight ignores "pit off" while the VTX has not yet reported pit on.
-- So read the live status back, and send the restore again if it did not take.
local vtxOnRestored

local function vtxSendRestore()
  vtxWrite(vtxPower, 0, vtxOnRestored, vtxRestoring == "quick")
end

local function vtxOnRestoreCheck(r)
  if r and r[5] == 0 and r[4] == vtxPower then return vtxSettle("on", "VTX restored") end
  vtxRounds = vtxRounds - 1
  if vtxRounds > 0 then return vtxSendRestore() end
  vtxSettle(vtxHeld, r and "VTX did not restore" or "No reply. VTX still down")
end

vtxOnRestored = function(r)
  if not r then return vtxSettle(vtxHeld, "No reply. VTX still down") end
  mspStart(MSP_VTX_CONFIG, nil, vtxOnRestoreCheck, 50, vtxRestoring == "quick")
end

function vtx.isDown() return vtx.state == "pit" or vtx.state == "low" end

-- Also valid while turning down: cancels, and undoes whatever was already sent.
function vtx.restore(quick)
  if vtxRestoring == "quick" or (vtxRestoring and not quick) then return end
  if vtxHeld == "on" then
    if vtx.state == "busy" then mspCb, vtx.state = nil, "on" end
    return
  end
  vtx.state, vtxRestoring = "busy", quick and "quick" or "slow"
  vtxRounds = quick and 2 or 3
  vtxSay("Restoring VTX...")
  vtxSendRestore()
end

function vtx.toggle()
  if not (crossfireTelemetryPush and crossfireTelemetryPop and bit32) then
    vtxSay("VTX control unavailable")
  elseif vtx.isDown() then
    vtx.restore(false)
  elseif vtx.state == "on" then
    vtx.state = "busy"
    vtxSay("Turning VTX down...")
    mspStart(MSP_VTX_CONFIG, nil, vtxOnConfig)
  end
end

function vtx.tick()
  if crossfireTelemetryPush and crossfireTelemetryPop and bit32 then mspTick() end
end
