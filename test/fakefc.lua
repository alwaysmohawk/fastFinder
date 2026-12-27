-- Fake Betaflight flight controller on the far end of a CRSF link.
-- Speaks MSP v1 over CRSF: VTX_CONFIG (88) and SET_VTX_CONFIG (89).
local M = {}

local READ_REQ, WRITE_REQ, REPLY = 0x7A, 0x7C, 0x7B
local RADIO, FC = 0xEA, 0xC8
local VTX_CONFIG, SET_VTX_CONFIG = 88, 89

local FREQ = {
  { 5865, 5845, 5825, 5805, 5785, 5765, 5745, 5725 }, -- A
  { 5733, 5752, 5771, 5790, 5809, 5828, 5847, 5866 }, -- B
  { 5705, 5685, 5665, 5645, 5885, 5905, 5925, 5945 }, -- E
  { 5740, 5760, 5780, 5800, 5820, 5840, 5860, 5880 }, -- F
  { 5658, 5695, 5732, 5769, 5806, 5843, 5880, 5917 }, -- R
}

-- now: function returning the virtual clock in ticks
function M.new(now)
  local fc = {
    present = true,    -- false: the crossfire functions do not exist (set before load)
    silent = false,    -- true: never reply
    noise = false,     -- true: put unrelated frames in front of each reply
    pushBusy = 0,      -- reject this many pushes
    latency = 15,      -- ticks from the last request chunk to the reply
    pitMode = "ok",    -- "ok" | "delayed" | "never"
    pitDelay = 120,    -- ticks, for "delayed"
    vtx = {
      type = 3, band = 5, channel = 1, power = 1, pit = 0, freq = 5658,
      ready = 1, lowPowerDisarm = 0, pitFreq = 0, bands = 5, channels = 8,
      powerLevels = 5,
    },
    errors = {},       -- protocol violations, as strings
    writes = {},       -- accepted SET_VTX_CONFIG: tick, band, channel, freq, power, pit
    requests = {},     -- every complete MSP request: tick, cmd, payload
  }

  local queue = {}     -- { at = tick, cmd = n, data = {} }
  local rx             -- request being reassembled
  local replySeq = 0
  local pitActiveAt    -- tick at which pit status starts to read 1

  local function violation(fmt, ...)
    fc.errors[#fc.errors + 1] = ("tick %d: "):format(now()) .. fmt:format(...)
  end

  local function queueFrame(cmd, data)
    queue[#queue + 1] = { at = now() + fc.latency, cmd = cmd, data = data }
  end

  local function mspFrame(cmd, payload, isError)
    local status = 0x30 + replySeq + (isError and 0x80 or 0)
    replySeq = (replySeq + 1) % 16
    local data = { RADIO, FC, status, #payload, cmd }
    local crc = #payload ~ cmd
    for _, b in ipairs(payload) do
      data[#data + 1] = b
      crc = crc ~ b
    end
    data[#data + 1] = crc
    return data
  end

  local function reply(cmd, payload, isError)
    if fc.silent then return end
    if fc.noise then
      queueFrame(0x14, { 60, 60, 100, 5, 0, 2, 3, 80, 98, 9 })  -- link statistics
      queueFrame(REPLY, mspFrame(101, { 1, 2, 3, 4 }))          -- someone else's MSP reply
    end
    queueFrame(REPLY, mspFrame(cmd, payload, isError))
  end

  -- What the FC would report right now.
  local function pitStatus()
    if pitActiveAt then return now() >= pitActiveAt and 1 or 0 end
    return fc.vtx.pit
  end
  fc.pitStatus = pitStatus

  local function vtxConfig()
    local v = fc.vtx
    return {
      v.type, v.band, v.channel, v.power, pitStatus(),
      v.freq & 0xFF, v.freq >> 8, v.ready, v.lowPowerDisarm,
      v.pitFreq & 0xFF, v.pitFreq >> 8, 1, v.bands, v.channels, v.powerLevels,
    }
  end

  local function setVtxConfig(p)
    if #p ~= 4 then
      violation("SET_VTX_CONFIG payload is %d bytes, expected 4", #p)
      return false
    end
    local v, value = fc.vtx, p[1] | p[2] << 8
    local band, channel, freq
    if value <= 63 then
      band, channel = value // 8 + 1, value % 8 + 1
      freq = FREQ[band] and FREQ[band][channel]
      if not freq then violation("SET_VTX_CONFIG band %d is not in the VTX table", band) end
    else
      band, channel, freq = 0, 0, value
      if value < 5000 or value > 5999 then violation("SET_VTX_CONFIG frequency %d MHz", value) end
    end
    if p[3] < 1 or p[3] > v.powerLevels then
      violation("SET_VTX_CONFIG power index %d, table has 1..%d", p[3], v.powerLevels)
    end
    if p[4] > 1 then violation("SET_VTX_CONFIG pit mode %d", p[4]) end

    v.band, v.channel, v.freq, v.power = band, channel, freq or 0, p[3]
    -- As Betaflight does: the pit request is only passed to the VTX when it
    -- differs from the status the VTX currently reports. So "pit off" sent while
    -- a "pit on" is still pending is acknowledged and ignored.
    if p[4] ~= pitStatus() then
      if p[4] == 0 then
        v.pit, pitActiveAt = 0, nil
      elseif fc.pitMode == "ok" then
        v.pit, pitActiveAt = 1, nil
      elseif fc.pitMode == "delayed" then
        pitActiveAt = pitActiveAt or now() + fc.pitDelay
      end
    end
    fc.writes[#fc.writes + 1] = {
      tick = now(), band = band, channel = channel, freq = v.freq,
      power = p[3], pit = p[4],
    }
    return true
  end

  local function complete()
    local req = rx
    rx = nil
    local size, cmd = req.body[1], req.body[2]
    local crc, payload = 0, {}
    for i = 1, size + 2 do crc = crc ~ req.body[i] end
    for i = 1, size do payload[i] = req.body[i + 2] end
    if crc ~= req.body[size + 3] then
      return violation("MSP %d crc is 0x%02X, expected 0x%02X", cmd, req.body[size + 3], crc)
    end
    for i = size + 4, #req.body do
      if req.body[i] ~= 0 then
        violation("MSP %d padding is not zero", cmd)
        break
      end
    end
    fc.requests[#fc.requests + 1] = { tick = now(), cmd = cmd, payload = payload }

    local expected = cmd == VTX_CONFIG and READ_REQ or cmd == SET_VTX_CONFIG and WRITE_REQ
    if expected and req.frameType ~= expected then
      violation("MSP %d sent as frame type 0x%02X, expected 0x%02X", cmd, req.frameType, expected)
    end
    if cmd == VTX_CONFIG then
      if size ~= 0 then violation("VTX_CONFIG request has a payload") end
      reply(cmd, vtxConfig())
    elseif cmd == SET_VTX_CONFIG then
      reply(cmd, {}, not setVtxConfig(payload))
    else
      violation("MSP command %d is not emulated", cmd)
      reply(cmd, {}, true)
    end
  end

  -- crossfireTelemetryPush. With no arguments it only reports whether the
  -- output buffer is free, as on the radio.
  function fc.push(frameType, payload)
    if frameType == nil then return fc.pushBusy <= 0 end
    if fc.pushBusy > 0 then
      fc.pushBusy = fc.pushBusy - 1
      return false
    end
    if frameType ~= READ_REQ and frameType ~= WRITE_REQ then
      violation("frame type %s is not an MSP request", tostring(frameType))
      return true
    end
    if type(payload) ~= "table" or #payload ~= 10 then
      violation("payload must be a table of 10 bytes, got %s",
        type(payload) == "table" and #payload or type(payload))
      return true
    end
    local p = {}
    for i = 1, 10 do
      p[i] = math.tointeger(payload[i])
      if not p[i] or p[i] < 0 or p[i] > 255 then
        violation("payload[%d] = %s is not a byte", i, tostring(payload[i]))
        return true
      end
    end
    if p[1] ~= FC or p[2] ~= RADIO then
      violation("addresses are 0x%02X 0x%02X, expected 0xC8 0xEA", p[1], p[2])
      return true
    end
    local status = p[3]
    local seq, first = status & 0x0F, status & 0x10 ~= 0
    if status & 0xE0 ~= 0x20 then
      violation("status 0x%02X does not say MSP version 1", status)
      return true
    end
    if first then
      if rx then violation("new request before the last one was finished") end
      rx = { frameType = frameType, body = {} }
    elseif not rx then
      violation("continuation chunk without a first chunk")
      return true
    else
      if seq ~= (rx.seq + 1) % 16 then
        violation("sequence %d after %d", seq, rx.seq)
        rx = nil
        return true
      end
      if frameType ~= rx.frameType then violation("frame type changed inside a request") end
    end
    rx.seq = seq
    for i = 4, 10 do rx.body[#rx.body + 1] = p[i] end
    if #rx.body >= rx.body[1] + 3 then complete() end
    return true
  end

  -- crossfireTelemetryPop
  function fc.pop()
    local head = queue[1]
    if not head or head.at > now() then return nil end
    table.remove(queue, 1)
    return head.cmd, head.data
  end

  -- Queue any frame by hand, delivered after fc.latency.
  fc.inject = queueFrame

  return fc
end

return M
