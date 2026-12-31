local toolName = "TNS|fastFinder|TNE"
-- fastFinder: find a downed quad by its ExpressLRS signal.
-- For 128x64 black-and-white EdgeTX radios; written for the RadioMaster Pocket.
-- https://github.com/alwaysmohawk/fastFinder
-- A fastAF Industries project (fastaf.ca). MIT licence.
--
-- ENT       mark this spot (the screen then shows the change since the mark)
-- hold ENT  menu: sweep for direction, VTX down/restore, sound, found tune, log
-- RTN       back / quit
--
-- This file is built from parts/ by build.sh. Edit the parts, not this file.

-- ---------- VTX control (Betaflight MSP over CRSF) ----------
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

-- ---------- SD card log ----------
-- CSV log on the SD card. EdgeTX io: io.write(f, s) and io.close(f), no f:write.
local LOG_PATH = "/LOGS/fastfinder.csv"
local log = { on = true }
local logBuf, logLines = "", 0

-- one decimal by hand: not every radio's printf can do %f
local function logNum(v)
  if not v then return "" end
  local n = math.floor(v * 10 + 0.5)
  local sign = ""
  if n < 0 then sign, n = "-", -n end
  return string.format("%s%d.%d", sign, math.floor(n / 10), n % 10)
end

function log.flush()
  if logLines == 0 then return end
  local text = logBuf
  logBuf, logLines = "", 0
  local out
  if io and io.open then
    local old = io.open(LOG_PATH, "r")
    if old then
      io.close(old)
    else
      text = "date,time,t,src,rssi,lq,batt,mark,vtx\n" .. text
    end
    out = io.open(LOG_PATH, "a")
  end
  if not out then
    log.on, log.err = false, true
    return
  end
  io.write(out, text)
  io.close(out)
end

function log.add(t, src, rssi, lq, batt, mark, vtxState)
  if not log.on then return end
  local d = getDateTime()
  logBuf = logBuf .. string.format("%04d-%02d-%02d,%02d:%02d:%02d,%d,%s,",
    d.year, d.mon, d.day, d.hour, d.min, d.sec, math.floor(t), src or "")
    .. logNum(rssi) .. "," .. (lq and string.format("%d", math.floor(lq)) or "") .. ","
    .. logNum(batt) .. "," .. logNum(mark) .. "," .. (vtxState or "") .. "\n"
  logLines = logLines + 1
  if logLines >= 5 then log.flush() end
end

-- ---------- helpers ----------
local floor = math.floor

local function clamp(v, lo, hi)
  if v < lo then return lo end
  if v > hi then return hi end
  return v
end

local function round(v) return floor(v + 0.5) end

-- "+3" / "-3" / "0"
local function signed(v)
  v = round(v)
  if v > 0 then return "+" .. v end
  return "" .. v
end

-- one decimal without %f (not every radio's printf has float support)
local function fix1(v)
  local n = round(v * 10)
  local s = ""
  if n < 0 then s = "-"; n = -n end
  return s .. floor(n / 10) .. "." .. (n % 10)
end

local function mmss(ticks)
  local s = floor(ticks / 100)
  local m = floor(s / 60)
  s = s % 60
  if s < 10 then return m .. ":0" .. s end
  return m .. ":" .. s
end

-- adv = pixel advance per character for the font in use
local function centre(y, s, flags, adv)
  lcd.drawText(floor((LCD_W - #s * adv) / 2), y, s, flags)
end

-- ---------- signal ----------
-- TRSS is the quad's telemetry as heard by this radio. The receiver sends
-- telemetry at fixed power, so it tracks distance. 1RSS/2RSS are the radio as
-- heard by the quad, which moves with Dynamic Power, so they are second choice.
-- The source is latched: switching mid-search would look like a jump in signal.
local BAR_LO, BAR_HI = -115, -40
local src, srcCheckT = nil, -1000
local linked, everLinked = false, false
local fast, slow = nil, nil   -- smoothed dBm: ~0.7 s for display, ~3 s for comparing places
local sigT, lastT = 0, 0      -- last update tick, last tick with a reading
local peak, mark = nil, nil
-- slow value once a second with its tick, newest at [histN]
local hist, histAt, histN, histT = {}, {}, 0, 0
local HIST_MAX = 14
local seedT = 0               -- when the averages were last started over
local muted = false

local function tone(freq, ms)
  if not muted then playTone(freq, ms, 0, PLAY_NOW) end
end

-- Vibration, for radios that have a motor. Not tied to "Sound: off", so the
-- radio can be silent and still tell you something.
local lastBuzz = 0
local function buzz(ms)
  if playHaptic then
    playHaptic(ms, 0)
    lastBuzz = getTime()
  end
end

-- Vibration by signal strength. s runs 0..1. Weak signal is a pulse every 4 s;
-- it quickens slowly at first and faster near the top, to about 0.5 s. At full
-- (s = 1) the motor runs without a break. The motor is slow to start and stop,
-- so pulses much under half a second apart would already feel continuous;
-- keeping them apart until s = 1 makes "full" an unmistakable change.
local HAPTIC_FULL = -30   -- dBm: this strong or stronger is continuous vibration
local function pulse(now, s)
  if s >= 1 then
    if now - lastBuzz >= 10 then buzz(150) end
  elseif now - lastBuzz >= floor(400 - 350 * s * s) then
    buzz(30)
  end
end

local function findSource(now)
  if src or now - srcCheckT < 200 then return end
  srcCheckT = now
  if getFieldInfo("TRSS") then src = "TRSS"
  elseif getFieldInfo("1RSS") then src = "1RSS" end
end

local function readRaw()
  if getRSSI() == 0 or not src then return nil end
  local v = getValue(src) or 0
  if src == "1RSS" then
    local b = getValue("2RSS") or 0
    if b ~= 0 and (v == 0 or b > v) then v = b end
  end
  if v == 0 then return nil end
  return v
end

local function updateSignal(now)
  findSource(now)
  local dt = clamp(now - sigT, 1, 50)
  sigT = now
  local raw = readRaw()
  if raw == nil then
    if linked then tone(300, 150); buzz(250) end
    linked = false
    return
  end
  if not linked and everLinked then tone(1200, 80) end
  -- a short dropout keeps the averages; after 3 s away they are stale, start over
  if fast == nil or now - lastT > 300 then
    fast, slow = raw, raw
    histN, histT, seedT = 0, now, now
  else
    fast = fast + (raw - fast) * dt / (dt + 70)
    slow = slow + (raw - slow) * dt / (dt + 300)
  end
  linked, everLinked, lastT = true, true, now
  -- the average starts from one raw sample and takes about 3 s to forget it;
  -- until then it must not set the peak
  if now - seedT >= 300 and (peak == nil or fast > peak) then peak = fast end
  if now - histT >= 100 then
    histT = now
    if histN == HIST_MAX then
      for i = 1, HIST_MAX - 1 do hist[i], histAt[i] = hist[i + 1], histAt[i + 1] end
    else
      histN = histN + 1
    end
    hist[histN], histAt[histN] = slow, now
  end
end

-- Change in the slow average against the reading from 10 s ago. Entries are only
-- added while linked, so go by their tick, not their position: nil until there is
-- one about 10 s old, and nil if dropouts left nothing between 10 and 13 s.
local function trend10(now)
  for i = histN, 1, -1 do
    local age = now - histAt[i]
    if age >= 1000 then
      if age > 1300 then return nil end
      return slow - hist[i]
    end
  end
  return nil
end

-- ---------- state ----------
local mode = "main"   -- main | menu | sweep | seek | found | quit
local startT, lastBeep, lastLogT = 0, 0, 0
local swallow = false   -- the ENTER release that follows a long press is not a tap
local menuSel = 1
-- EdgeTX sends this event but has no Lua name for it. An event is a key number plus
-- a flag for how it was pressed, so take the "long" flag from ENTER.
local EXIT_LONG = EVT_VIRTUAL_ENTER_LONG - EVT_VIRTUAL_ENTER + EVT_VIRTUAL_EXIT

-- "found it": a jingle the first time the signal reaches a set strength.
-- The strength is picked in the menu and kept in a small file on the SD card.
local FOUND_OPTS = { -20, -25, -30, -35, -40, -50, 0 }   -- dBm; 0 = off
local FOUND_CFG = "/SCRIPTS/TOOLS/fastFinder.cfg"
local foundIdx, found = 2, false
local JINGLE = { 660, 880, 1100, 1320, 0, 880, 1100, 1320, 1760, 1760 }   -- Hz, 0 = rest
local jingleI, jingleT = 0, 0

local function foundLoad()
  local f = io and io.open and io.open(FOUND_CFG, "r")
  if not f then return end
  local n = tonumber(io.read(f, 1))
  io.close(f)
  if n and FOUND_OPTS[n] then foundIdx = n end
end

local function foundNext()
  foundIdx = foundIdx % #FOUND_OPTS + 1
  found = false
  local f = io and io.open and io.open(FOUND_CFG, "w")
  if f then
    io.write(f, "" .. foundIdx)
    io.close(f)
  end
end

-- Reaching the set strength ends the search: the jingle plays, then the tool
-- goes quiet on the found screen until the pilot exits. Not while in the menu,
-- so stepping the setting past the current reading does not end the search.
local foundT, foundAt = 0, 0
local function foundTick(now)
  local at = FOUND_OPTS[foundIdx]
  if not found and at ~= 0 and linked and fast >= at and (mode == "main" or mode == "sweep" or mode == "seek") then
    found = true
    foundT, foundAt = now - startT, fast
    jingleI, jingleT = 1, now
    buzz(400)
  end
  if jingleI > 0 and now >= jingleT then
    if JINGLE[jingleI] > 0 then tone(JINGLE[jingleI], 80) end
    jingleI, jingleT = jingleI + 1, now + 9
    if jingleI > #JINGLE then
      jingleI = 0
      if mode ~= "quit" then mode = "found" end
    end
  end
end

-- sweep: readings taken while the pilot turns a full circle
local sw = { v = {}, n = 0, per = 15, t = 0, max = nil, min = nil }
local SW_CAP = 120

local function sweepStart(now)
  sw.n, sw.per, sw.t, sw.max, sw.min = 0, 15, now, nil, nil
  mode = "sweep"
end

local function sweepSample(now)
  if not linked or now - sw.t < sw.per then return end
  sw.t = now
  if sw.n == SW_CAP then
    -- full: keep the stronger of each pair and sample half as often
    for i = 1, SW_CAP / 2 do
      local a, b = sw.v[2 * i - 1], sw.v[2 * i]
      if b > a then a = b end
      sw.v[i] = a
    end
    sw.n, sw.per = SW_CAP / 2, sw.per * 2
  end
  sw.n = sw.n + 1
  sw.v[sw.n] = fast
  if sw.max == nil or fast > sw.max then sw.max = fast end
  if sw.min == nil or fast < sw.min then sw.min = fast end
end

-- ---------- sound ----------
local function geiger(now, s)
  if jingleI > 0 then return end   -- let the jingle play
  if now - lastBeep >= floor(120 - s * 110) then
    tone(floor(500 + s * 1500), 40)
    lastBeep = now
  end
end

-- ---------- drawing ----------
local function header(title)
  lcd.drawFilledRectangle(0, 0, LCD_W, 9)
  lcd.drawText(2, 1, title, SMLSIZE + INVERS)
  local r = ""
  if vtx.state == "busy" then r = "VTX.."
  elseif vtx.state == "pit" then r = "VTX OFF"
  elseif vtx.state == "low" then r = "VTX LOW" end
  if muted then
    if r ~= "" then r = r .. " " end
    r = r .. "MUTE"
  end
  if r ~= "" then lcd.drawText(LCD_W - 2, 1, r, SMLSIZE + INVERS + RIGHT) end
end

local function footer(now, hint)
  if vtx.msg and now - vtx.msgT < 500 then hint = vtx.msg end
  lcd.drawText(1, 57, hint, SMLSIZE)
end

local function barX(v)
  return 3 + floor(clamp((v - BAR_LO) / (BAR_HI - BAR_LO), 0, 1) * (LCD_W - 7))
end

local function drawNoLink(now)
  centre(12, "NO LINK", MIDSIZE, 8)
  if everLinked then
    lcd.drawText(2, 27, "last " .. round(fast) .. " dBm", 0)
    lcd.drawText(LCD_W - 2, 28, mmss(now - lastT) .. " ago", SMLSIZE + RIGHT)
    lcd.drawText(2, 36, "best " .. round(peak or fast) .. " dBm", 0)
    lcd.drawText(2, 47, "Go back to the last signal.", SMLSIZE)
  else
    lcd.drawText(2, 29, "Power the quad, or walk", SMLSIZE)
    lcd.drawText(2, 37, "to where it went down.", SMLSIZE)
  end
  footer(now, "hold ENT menu   RTN quit")
end

local function drawNoSensors(now)
  centre(11, "NO SIGNAL SENSORS", 0, 6)
  lcd.drawText(2, 22, "With the quad powered:", SMLSIZE)
  lcd.drawText(2, 30, "MDL > Telemetry >", SMLSIZE)
  lcd.drawText(2, 38, "Discover new sensors.", SMLSIZE)
  lcd.drawText(2, 46, "Then reopen fastFinder.", SMLSIZE)
  footer(now, "RTN quit")
end

local function drawMain(now)
  header("FASTFINDER")
  if getRSSI() ~= 0 and not src then drawNoSensors(now); return end
  if not linked then drawNoLink(now); return end

  local big = "" .. round(fast)
  lcd.drawText(2, 11, big, DBLSIZE)
  lcd.drawText(5 + #big * 9, 19, "dBm", SMLSIZE)
  lcd.drawText(LCD_W - 2, 11, "peak " .. round(peak or fast), RIGHT)
  if mark then
    lcd.drawText(LCD_W - 2, 20, "mark " .. signed(slow - mark), RIGHT)
  else
    lcd.drawText(LCD_W - 2, 21, "ENT = mark", SMLSIZE + RIGHT)
  end

  -- bar, with a tick above for the peak and below for the mark
  lcd.drawRectangle(2, 31, LCD_W - 4, 7)
  lcd.drawFilledRectangle(3, 32, barX(fast) - 3, 5)
  local x = barX(peak or fast)
  lcd.drawLine(x, 29, x, 30, SOLID, FORCE)
  if mark then
    x = barX(mark)
    lcd.drawLine(x, 38, x, 39, SOLID, FORCE)
  end

  local d = trend10(now)
  if found then
    lcd.drawText(2, 40, "FOUND", INVERS)
  elseif d == nil then
    lcd.drawText(2, 40, "10s: wait", 0)
  else
    local w = "steady"
    if d >= 2 then w = "closer" elseif d <= -2 then w = "farther" end
    lcd.drawText(2, 40, "10s: " .. signed(d) .. " dB " .. w, 0)
  end

  local info = src .. " LQ" .. getRSSI()
  local batt = getValue("RxBt") or 0
  if batt > 0 then info = info .. " " .. fix1(batt) .. "V" end
  lcd.drawText(2, 49, info, SMLSIZE)
  lcd.drawText(LCD_W - 2, 49, mmss(now - startT), SMLSIZE + RIGHT)
  footer(now, "ENT mark   hold ENT menu")

  geiger(now, clamp((fast - BAR_LO) / (BAR_HI - BAR_LO), 0, 1))
  pulse(now, clamp((fast + 0.5 - BAR_LO) / (HAPTIC_FULL - BAR_LO), 0, 1))
end

local function menuLabel(i)
  if i == 1 then return "Sweep for direction" end
  if i == 2 then
    if vtx.state == "busy" then return "VTX: working..." end
    if vtx.isDown() then return "VTX: restore" end
    return "VTX: turn down"
  end
  if i == 3 then return muted and "Sound: off" or "Sound: on" end
  if i == 4 then
    local at = FOUND_OPTS[foundIdx]
    if at == 0 then return "Found tune: off" end
    return "Found tune: " .. at .. " dBm"
  end
  if i == 5 then
    if log.err then return "Log to SD: failed" end
    return log.on and "Log to SD: on" or "Log to SD: off"
  end
  return "Clear peak and mark"
end

local function drawMenu(now)
  header("FASTFINDER MENU")
  -- six rows fill the screen; the keys are the usual ones, so no hint line
  for i = 1, 6 do
    lcd.drawText(4, 3 + i * 8, menuLabel(i), (i == menuSel) and INVERS or 0)
  end
end

local function drawChart()
  local span = sw.max - sw.min
  if span < 1 then span = 1 end
  for i = 1, sw.n do
    local h = floor((sw.v[i] - sw.min) / span * 19)
    lcd.drawLine(3 + i, 46 - h, 3 + i, 46, SOLID, FORCE)
  end
end

local function drawSweep(now)
  header("SWEEP")
  lcd.drawText(2, 11, "Radio at your chest. Turn", SMLSIZE)
  lcd.drawText(2, 18, "one slow full circle.", SMLSIZE)
  if sw.n > 0 then
    drawChart()
    lcd.drawText(2, 49, "now " .. round(fast) .. " max " .. round(sw.max) .. " min " .. round(sw.min), SMLSIZE)
  elseif not linked then
    lcd.drawText(2, 34, "No link.", 0)
  end
  footer(now, "ENT done   RTN cancel")
end

local function drawSeek(now)
  header("SWEEP RESULT")
  local span = sw.max - sw.min
  local clear = span >= 4   -- less than that is fading, not direction
  local moved = false
  if not linked then
    centre(14, "NO LINK", MIDSIZE, 8)
  elseif not clear then
    local big = "" .. round(fast)
    lcd.drawText(2, 11, big, DBLSIZE)
    lcd.drawText(5 + #big * 9, 19, "dBm", SMLSIZE)
  else
    local d = fast - sw.max
    -- the margin narrows for weak sweeps, or half the circle would count as facing
    local margin = span * 0.15
    if margin > 1.5 then margin = 1.5 end
    if d > 3 then
      -- stronger than anything in the sweep: we have moved, the sweep is out of date
      moved = true
      centre(13, "CLOSER NOW", MIDSIZE, 8)
    elseif d >= -margin then
      lcd.drawFilledRectangle(0, 11, LCD_W, 16)
      centre(13, "FACING IT", MIDSIZE + INVERS, 8)
      if now - lastBuzz >= 100 then buzz(80) end
      if now - lastBeep >= 12 then
        tone(1900, 110)
        lastBeep = now
      end
    else
      local big = signed(d)
      lcd.drawText(2, 11, big, DBLSIZE)
      lcd.drawText(5 + #big * 9, 19, "dB off best", SMLSIZE)
      geiger(now, clamp(1 + d / span, 0, 1))
      -- stays a pulse here: FACING IT has its own buzz
      pulse(now, clamp(1 + d / span, 0, 0.95))
    end
  end
  if moved then
    lcd.drawText(2, 30, "Stronger than the sweep.", SMLSIZE)
    lcd.drawText(2, 38, "Sweep again from here.", SMLSIZE)
  elseif clear then
    lcd.drawText(2, 30, "Turn back until the tone", SMLSIZE)
    lcd.drawText(2, 38, "is solid. Walk that way.", SMLSIZE)
  else
    lcd.drawText(2, 30, "No clear direction, " .. round(span) .. " dB.", SMLSIZE)
    lcd.drawText(2, 38, "Move 10 m, sweep again.", SMLSIZE)
  end
  lcd.drawText(2, 48, "best " .. round(sw.max) .. "  spread " .. round(span) .. " dB", SMLSIZE)
  footer(now, "ENT mark here   RTN back")
end

-- The search is over: no clicks, no vibration.
local function drawFound(now)
  header("FASTFINDER")
  centre(12, "FOUND", DBLSIZE, 11)
  centre(31, round(foundAt) .. " dBm after " .. mmss(foundT), 0, 6)
  if vtx.isDown() then
    centre(42, "VTX restores on exit", SMLSIZE, 5)
  elseif linked then
    centre(42, "now " .. round(fast) .. " dBm", SMLSIZE, 5)
  else
    centre(42, "link lost", SMLSIZE, 5)
  end
  lcd.drawFilledRectangle(0, 54, LCD_W, 10)
  centre(56, "Press ENT to exit", SMLSIZE + INVERS, 5)
end

local function drawQuit(now)
  header("FASTFINDER")
  if vtx.state == "busy" then
    centre(22, "Restoring VTX...", 0, 6)
  else
    centre(13, "VTX is still down", 0, 6)
    lcd.drawText(2, 26, "No reply from the quad. A", SMLSIZE)
    lcd.drawText(2, 34, "battery cycle fixes it.", SMLSIZE)
    lcd.drawText(1, 57, "ENT retry   RTN quit", SMLSIZE)
  end
end

-- ---------- main ----------
local function init()
  local now = getTime()
  startT, sigT, lastT, lastLogT = now, now, now, now
  foundLoad()
end

local function menuPick(now)
  if menuSel == 1 then sweepStart(now); return end
  if menuSel == 2 then vtx.toggle()
  elseif menuSel == 3 then muted = not muted
  elseif menuSel == 4 then
    foundNext()
    return
  elseif menuSel == 5 then
    if not log.err then log.on = not log.on end
    return
  else peak, mark = fast, nil end
  mode = "main"
end

local function run(event)
  local now = getTime()
  vtx.tick()
  updateSignal(now)
  foundTick(now)
  if now - lastLogT >= 100 then
    lastLogT = now
    log.add(floor((now - startT) / 100), src or "", linked and fast or nil,
      getRSSI(), getValue("RxBt") or 0, mark, vtx.state)
  end

  -- Holding RTN makes EdgeTX close the tool after this call, whatever it returns.
  -- Best effort: get one restore frame out and save the log.
  if event == EXIT_LONG then
    if vtx.isDown() or vtx.state == "busy" then
      vtx.restore(true)
      vtx.tick()
    end
    log.flush()
    return 1
  end

  -- EdgeTX still sends the ENTER release after a long press, however long the
  -- key is held, and scripts cannot suppress it. Swallow exactly that one release.
  local long = event == EVT_VIRTUAL_ENTER_LONG
  local enter = event == EVT_VIRTUAL_ENTER
  local exit = event == EVT_VIRTUAL_EXIT
  if long then swallow = true
  elseif enter and swallow then enter, swallow = false, false
  elseif exit or event == EVT_VIRTUAL_NEXT or event == EVT_VIRTUAL_PREV then swallow = false end

  lcd.clear()

  if mode == "quit" then
    if vtx.state ~= "busy" then
      if not vtx.isDown() or exit then log.flush(); return 1 end
      if enter then vtx.restore(true) end
    end
    drawQuit(now)
    return 0
  end

  if mode == "found" then
    if not (enter or exit) then drawFound(now); return 0 end
    mode, exit = "main", true   -- leave through the normal quit path
  end

  if mode == "menu" then
    if exit then mode = "main"
    elseif enter then menuPick(now)
    elseif event == EVT_VIRTUAL_NEXT then menuSel = menuSel % 6 + 1
    elseif event == EVT_VIRTUAL_PREV then menuSel = (menuSel + 4) % 6 + 1 end
    if mode == "menu" then drawMenu(now); return 0 end
    enter, exit = false, false
  end

  if mode == "sweep" then
    sweepSample(now)
    if exit then mode = "main"
    elseif enter and sw.n >= 8 then mode = "seek" end
    if mode == "sweep" then drawSweep(now); return 0 end
    enter, exit = false, false
  end

  if mode == "seek" then
    if exit then mode = "main"
    elseif enter then
      if linked then mark = slow end
      mode = "main"
    end
    if mode == "seek" then drawSeek(now); return 0 end
    enter, exit = false, false
  end

  if exit then
    if vtx.isDown() or vtx.state == "busy" then
      -- restore right away; safe mid turn-down, it cancels or undoes it
      mode = "quit"
      vtx.restore(true)
      drawQuit(now)
      return 0
    end
    log.flush()
    return 1
  end
  if long then
    mode, menuSel = "menu", 1
    drawMenu(now)
    return 0
  end
  if enter and linked then
    mark = slow
    tone(1000, 60)
    buzz(60)
  end
  drawMain(now)
  return 0
end

return { init = init, run = run }
