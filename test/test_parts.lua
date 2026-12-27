-- Run from the project root: lua test/test_parts.lua
-- Each case loads a fresh copy of a fragment into its own environment. Reading a
-- global that is not mocked, or writing any global, is an error, so this also
-- catches use of `table` and accidental globals.

local bit32 = {
  band = function(a, b) return a & b end,
  bxor = function(a, b) return a ~ b end,
}
local clock

local function loadPart(name, env)
  local f = assert(io.open("parts/" .. name .. ".lua", "r"))
  local src = f:read("a")
  f:close()
  env.math, env.string = math, string
  env.getTime = function() return clock end
  local optional = { bit32 = 1, io = 1, crossfireTelemetryPush = 1, crossfireTelemetryPop = 1 }
  setmetatable(env, {
    __index = function(_, k) if not optional[k] then error("unknown global " .. k, 2) end end,
    __newindex = function(_, k) error("global write " .. k, 2) end,
  })
  return assert(load(src .. "\nreturn " .. name, name, "t", env))()
end

-- Fake flight controller -------------------------------------------------

local function newRig(opts)
  clock = 1000
  local fc = {
    type = 3, band = 5, chan = 3, power = 3, pit = 0, freq = 5732, ready = 1,
    pitAfter = 1,        -- pit shows on this read after the write; nil = never
    writes = {}, reads = 0, out = {}, rx = {}, times = {},
  }
  for k, v in pairs(opts or {}) do fc[k] = v end
  local lastSeq

  local function reply(cmd, payload, flags)
    if fc.silent or fc.muteWrites and cmd == 89 then return end
    local body = { #payload, cmd }
    local crc = #payload ~ cmd
    for _, b in ipairs(payload) do body[#body + 1] = b; crc = crc ~ b end
    body[#body + 1] = crc
    local per, seq, i = fc.chunk or 57, fc.replySeq or 0, 1
    while i <= #body do
      local d = { 0xEA, 0xC8, seq + 0x20 + (i == 1 and 0x10 or 0) + (flags or 0) }
      for _ = 1, per do d[#d + 1] = body[i]; i = i + 1 end
      fc.out[#fc.out + 1] = { 0x7B, d }
      seq = (seq + 1) % 16
    end
  end

  local function handle(ftype, cmd, p)
    fc.times[#fc.times + 1] = clock
    if cmd == 88 then
      assert(ftype == 0x7A and #p == 0, "bad read request")
      fc.reads = fc.reads + 1
      if fc.pending then
        fc.pending = fc.pending - 1
        if fc.pending <= 0 then fc.pit, fc.pending = 1, nil end
      end
      if fc.stale then
        fc.out[#fc.out + 1] = { 0x7B, { 0xEA, 0xC8, 0x30, 0, 89, 89 } }
        fc.out[#fc.out + 1] = { 0x14, { 1, 2, 3 } }
      end
      reply(88, { fc.type, fc.band, fc.chan, fc.power, fc.pit, fc.freq % 256, fc.freq // 256,
                  fc.ready, 0, 0, 0, 0, 1, 5, 8 })
    elseif cmd == 89 then
      assert(ftype == 0x7C and #p == 4, "bad write request")
      fc.writes[#fc.writes + 1] = string.format("%d,%d,%d", p[1] + p[2] * 256, p[3], p[4])
      if fc.reject then return reply(89, {}, 0x80) end
      fc.power = p[3]
      if p[4] == 1 then fc.pending = fc.pitAfter else fc.pit, fc.pending = 0, nil end
      reply(89, {})
    else
      error("unknown command " .. cmd)
    end
  end

  local env = { bit32 = bit32 }
  function env.crossfireTelemetryPush(ftype, d)
    if fc.busy and fc.busy > 0 then fc.busy = fc.busy - 1; return false end
    assert(#d == 10 and d[1] == 0xC8 and d[2] == 0xEA, "bad frame")
    for _, b in ipairs(d) do assert(math.type(b) == "integer" and b >= 0 and b < 256, "bad byte") end
    local st = d[3]
    assert(st & 0xE0 == 0x20, "bad version/flags")
    assert(not lastSeq or st & 15 == (lastSeq + 1) % 16, "bad seq")
    lastSeq = st & 15
    if st & 0x10 ~= 0 then fc.rx = {} else assert(#fc.rx > 0, "no start chunk") end
    for i = 4, 10 do fc.rx[#fc.rx + 1] = d[i] end
    local n = fc.rx[1]
    if #fc.rx >= n + 3 then
      local crc, p = n ~ fc.rx[2], {}
      for i = 1, n do p[i] = fc.rx[2 + i]; crc = crc ~ p[i] end
      assert(fc.rx[n + 3] == crc, "bad crc")
      for i = n + 4, #fc.rx do assert(fc.rx[i] == 0, "padding not zero") end
      handle(ftype, fc.rx[2], p)
      fc.rx = {}
    end
    return true
  end
  function env.crossfireTelemetryPop()
    if #fc.out == 0 then return nil end
    local f = table.remove(fc.out, 1)
    return f[1], f[2]
  end
  return loadPart("vtx", env), fc
end

local function eq(got, want, what)
  if got ~= want then
    error((what or "value") .. ": got " .. tostring(got) .. ", want " .. tostring(want), 2)
  end
end

local function step(v)
  clock = clock + 5
  v.tick()
  assert(not v.msg or #v.msg <= 25, "message too long")
end

-- Tick until settled; returns elapsed clock ticks.
local function settle(v, limit)
  local t0 = clock
  while v.state == "busy" do
    step(v)
    assert(clock - t0 <= (limit or 3000), "still busy")
  end
  return clock - t0
end

local function down(v) v.toggle(); eq(v.state, "busy", "state"); return settle(v) end

-- Cases --------------------------------------------------------------------

local cases = {}
local function case(name, fn) cases[#cases + 1] = { name, fn } end

case("pit success, then restore", function()
  local v, fc = newRig()
  down(v)
  eq(v.state, "pit"); eq(v.msg, "VTX off (pit mode)"); eq(v.isDown(), true)
  eq(fc.writes[1], "34,3,1")
  v.toggle(); settle(v)
  eq(v.state, "on"); eq(v.msg, "VTX restored"); eq(v.isDown(), false)
  eq(fc.writes[2], "34,3,0"); eq(fc.pit, 0)
end)

case("pit shows on 3rd verify read, reads 50 ticks apart", function()
  local v, fc = newRig { pitAfter = 3 }
  down(v)
  eq(v.state, "pit"); eq(fc.reads, 4); eq(#fc.writes, 1)
  for i = 3, #fc.times do assert(fc.times[i] - fc.times[i - 1] >= 50, "reads too close") end
end)

case("pit never takes -> low power, then restore", function()
  local v, fc = newRig { pitAfter = false }
  down(v)
  eq(v.state, "low"); eq(v.msg, "VTX at lowest power"); eq(fc.reads, 5); eq(fc.writes[2], "34,1,0")
  v.toggle(); settle(v)
  eq(v.state, "on"); eq(fc.power, 3)
end)

case("power already 1 -> can't go lower", function()
  local v, fc = newRig { pitAfter = false, power = 1 }
  down(v)
  eq(v.state, "on"); eq(v.msg, "VTX can't go lower"); eq(fc.writes[2], "34,1,0")
end)

case("already in pit mode", function()
  local v, fc = newRig { pit = 1 }
  down(v)
  eq(v.state, "pit"); eq(v.msg, "VTX already in pit mode"); eq(#fc.writes, 0)
end)

case("frequency used when band is 0", function()
  local v, fc = newRig { band = 0, chan = 0 }
  down(v)
  eq(fc.writes[1], "5732,3,1")
end)

case("unsupported vtxType or device not ready", function()
  for _, o in ipairs { { type = 0 }, { type = 255 }, { ready = 0 } } do
    local v, fc = newRig(o)
    down(v)
    eq(v.state, "on"); eq(v.msg, "No VTX control on quad"); eq(#fc.writes, 0)
  end
end)

case("no replies at all", function()
  local v, fc = newRig { silent = true }
  local dt = down(v)
  eq(v.state, "on"); eq(v.msg, "No reply. Telemetry on?"); eq(fc.reads, 3)
  assert(dt >= 300 and dt <= 330, "took " .. dt)
end)

case("push busy for a while, and forever", function()
  local v, fc = newRig { busy = 12 }
  down(v)
  eq(v.state, "pit"); eq(fc.reads, 2)
  v = newRig { busy = math.huge }
  down(v)
  eq(v.state, "on")
end)

case("failed restore goes back to low, then pit", function()
  for want, after in pairs { low = false, pit = 1 } do
    local v, fc = newRig { pitAfter = after }
    down(v); eq(v.state, want)
    fc.silent = true
    v.toggle(); settle(v)
    eq(v.state, want); eq(v.msg, "No reply. VTX still down")
    fc.silent = nil
    v.toggle(); settle(v)
    eq(v.state, "on"); eq(fc.power, 3); eq(fc.pit, 0)
  end
end)

case("quick restore: success, no reply, push stuck", function()
  local v, fc = newRig()
  down(v); v.restore(true)
  assert(settle(v) <= 90); eq(v.state, "on")  -- ack, then a status read 0.5 s later
  for _, o in ipairs { { "silent", true }, { "busy", math.huge }, { "busy", 14 } } do
    v, fc = newRig()
    down(v)
    fc[o[1]] = o[2]
    if o[2] == 14 then fc.silent = true end
    v.restore(true)
    assert(settle(v) <= 200, "too slow"); eq(v.state, "pit")
    assert(#fc.writes <= 2, "more than one attempt")
  end
end)

case("restore while turning down cancels and undoes", function()
  local v, fc = newRig { pitAfter = 3 }
  v.toggle(); step(v)               -- config read sent, nothing written yet
  v.restore(true); eq(v.state, "on")
  for _ = 1, 100 do step(v) end
  eq(#fc.writes, 0); eq(v.state, "on")
  v.toggle()
  while #fc.writes == 0 do step(v) end
  v.restore(true); v.restore(true); settle(v, 200)
  eq(v.state, "on"); eq(fc.writes[2], "34,3,0"); eq(fc.pending, nil)
  -- a slow restore already running is replaced by a quick one
  down(v); fc.silent = true
  v.toggle(); step(v); v.restore(true)
  assert(settle(v) <= 200); eq(v.state, "pit")
end)

case("link lost after the write leaves VTX restorable", function()
  local v, fc = newRig()
  v.toggle()
  while #fc.writes == 0 do step(v) end
  fc.silent, fc.out = true, {}
  settle(v)
  eq(v.state, "pit"); eq(v.msg, "No reply. VTX may be down")
end)

case("lost write reply is resolved by the verify read", function()
  local v = newRig { muteWrites = true }
  down(v)
  eq(v.state, "pit"); eq(v.msg, "VTX off (pit mode)")
end)

case("quad rejects the write", function()
  local v = newRig { reject = true }
  down(v)
  eq(v.state, "on"); eq(v.msg, "Quad refused VTX change")
end)

case("stale reply for another command ignored", function()
  local v, fc = newRig { stale = true }
  down(v)
  eq(v.state, "pit"); eq(fc.writes[1], "34,3,1"); eq(#fc.writes, 1)
end)

case("reply split over frames, seq wraps; gap is dropped", function()
  local v, fc = newRig { chunk = 5, replySeq = 14 }
  down(v)
  eq(v.state, "pit"); eq(fc.writes[1], "34,3,1")
  v, fc = newRig { chunk = 5 }
  v.toggle(); step(v)
  table.remove(fc.out, 2)
  settle(v)
  eq(v.state, "pit"); eq(fc.reads, 3)   -- one retry
end)

case("toggle ignored when busy", function()
  local v = newRig()
  v.toggle(); v.toggle(); settle(v)
  eq(v.state, "pit")
end)

case("no crossfire API or bit32", function()
  local pop, push = function() end, function() end
  for _, env in ipairs { {}, { bit32 = bit32 },
                         { crossfireTelemetryPush = push, crossfireTelemetryPop = pop } } do
    clock = 0
    local v = loadPart("vtx", env)
    v.tick(); v.toggle(); v.restore(true); v.tick()
    eq(v.state, "on"); eq(v.msg, "VTX control unavailable"); eq(v.msgT, 0)
  end
end)

-- Log ----------------------------------------------------------------------

local csv = (os.getenv("TMPDIR") or "/tmp"):gsub("/$", "") .. "/finder_test.csv"

local function newLog(failMode)
  local env = {
    getDateTime = function()
      return { year = 2026, mon = 1, day = 2, hour = 3, min = 4, sec = 5 }
    end,
    io = {
      open = function(path, mode)
        assert(path == "/LOGS/fastfinder.csv", "wrong path")
        if mode == failMode then return nil end
        local f = io.open(csv, mode)
        return f and { h = f }          -- opaque: f:write would fail, as on the radio
      end,
      write = function(f, s) f.h:write(s) end,
      close = function(f) f.h:close() end,
    },
  }
  return loadPart("log", env), env
end

local function readLines()
  local t = {}
  local f = io.open(csv, "r")
  if f then
    for l in f:lines() do t[#t + 1] = l end
    f:close()
  end
  return t
end

case("log: header once, buffering, line format", function()
  os.remove(csv)
  local l = newLog()
  for i = 1, 4 do l.add(i + 0.7, "1RSS", -71, 100, 15.24, nil, "on") end
  eq(#readLines(), 0, "lines before 5th add")
  l.add(5, "1RSS", nil, 0, 0, -80.26, "pit")
  eq(#readLines(), 6, "lines")
  l.add(6, "1RSS", -90.5, 50.9, 14.8, -80, "low")
  l.flush(); l.flush()
  l = newLog()                          -- second session appends
  l.add(0, "2RSS", -60, 99, 16, nil, "on"); l.flush()
  local t = readLines()
  eq(#t, 8, "lines")
  eq(t[1], "date,time,t,src,rssi,lq,batt,mark,vtx")
  eq(t[2], "2026-01-02,03:04:05,1,1RSS,-71.0,100,15.2,,on")
  eq(t[6], "2026-01-02,03:04:05,5,1RSS,,0,0.0,-80.3,pit")
  eq(t[7], "2026-01-02,03:04:05,6,1RSS,-90.5,50,14.8,-80.0,low")
  for i, line in ipairs(t) do
    eq(select(2, line:gsub(",", "")), 8, "commas in line " .. i)
  end
  os.remove(csv)
end)

case("log: io failing or missing", function()
  os.remove(csv)
  for _, mode in ipairs { "open", "noio", "noopen" } do
    local l, env = newLog(mode == "open" and "a" or nil)
    if mode == "noio" then rawset(env, "io", nil) end
    if mode == "noopen" then env.io.open = nil end
    eq(l.on, true)
    for i = 1, 7 do l.add(i, "1RSS", -70, 100, 15, nil, "on") end
    l.flush()
    eq(l.on, false); eq(l.err, true)
  end
  eq(#readLines(), 0)
end)

local failed = 0
for _, c in ipairs(cases) do
  local ok, err = pcall(c[2])
  if not ok then failed = failed + 1 end
  print((ok and "PASS  " or "FAIL  ") .. c[1] .. (ok and "" or "  -- " .. tostring(err)))
end
print(string.format("%d/%d passed", #cases - failed, #cases))
os.exit(failed == 0)
