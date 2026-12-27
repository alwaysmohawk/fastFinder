-- Proves the simulator. Run from the project root: lua test/demo_scenario.lua
local here = arg[0]:match("^(.*/)") or "./"
local sim = dofile(here .. "sim.lua")
local TOOL = here .. "demo_tool.lua"

local passed = 0
local function check(ok, what)
  if not ok then error("FAILED: " .. what, 2) end
  passed = passed + 1
end
local function fails(pattern, fn, ...)
  local ok, err = pcall(fn, ...)
  check(not ok and tostring(err):find(pattern, 1, true),
    ("expected an error with '%s', got: %s"):format(pattern, tostring(err)))
  return err
end
local function list(title, items)
  print(title)
  for _, item in ipairs(items) do
    print("  " .. (item[1] and tostring(item[1]) .. "  <->  " .. tostring(item[2]) or tostring(item)))
  end
end
-- Load a throwaway script from a string.
local function try(body)
  local path = sim.outDir .. "snippet.lua"
  local f = assert(io.open(path, "w"))
  f:write(body)
  f:close()
  local ok, err = pcall(function()
    sim.load(path)
    sim.init()
    sim.press(0)
  end)
  os.remove(path)
  if not ok then error(err, 0) end
end
local function tryRun(body) try("return { run = function(event) " .. body .. " return 0 end }") end

sim.wipeSd()
sim.load(TOOL)
sim.init()

-- Pages
sim.press(0)
sim.shot("demo1_shapes")
check(not sim.pixel(45, 20) and sim.pixel(37, 13), "ERASE punches a hole in a filled rectangle")
check(sim.pixel(73, 17) and #sim.text() == 4, "INVERS text over a filled rectangle; text list")
check(sim.text()[4] == "7.42", "PREC2")

sim.press(sim.EVT_VIRTUAL_NEXT)
sim.shot("demo2_text")
check(#sim.overflows() == 0 and #sim.overlaps() == 0, "clean page reports nothing")
local function blinkInk()
  local n = 0
  for y = 18, 24 do for x = 48, 78 do n = n + (sim.pixel(x, y) and 1 or 0) end end
  return n
end
check(blinkInk() > 0, "BLINK visible in the first half second")
sim.step(50)
sim.shot("demo2_text_blink_off")
check(blinkInk() == 0, "BLINK hidden in the second half second")
sim.blinkAlwaysOn = true
sim.press(0)
check(blinkInk() > 0, "blinkAlwaysOn")

sim.allGlyphs = true
for _, name in ipairs { "demo3_ascii_std", "demo4_ascii_sml", "demo5_ascii_mid", "demo6_ascii_dbl" } do
  sim.press(sim.EVT_VIRTUAL_NEXT)
  sim.shot(name)
end
sim.press(sim.EVT_VIRTUAL_ENTER)
sim.shot("demo6_ascii_mid_lower")
sim.allGlyphs = false

sim.warnings = {}
sim.press(sim.EVT_VIRTUAL_NEXT)
sim.shot("demo7_mistakes")
list("overflows on the mistakes page:", sim.overflows())
list("overlaps on the mistakes page:", sim.overlaps())
list("warnings on the mistakes page:", sim.warnings)
check(#sim.overflows() == 2 and #sim.overlaps() == 1, "deliberate overflow and overlap are reported")
check(sim.warnings[1]:find("DBLSIZE has no '%'", 1, true), "missing DBLSIZE glyph is reported")

-- Sensors and MSP
sim.press(sim.EVT_VIRTUAL_NEXT)
check(sim.text()[2] == "no TRSS", "missing sensor")
sim.set { TRSS = -87 }
sim.rssi = 100
sim.fc.noise = true
sim.press(sim.EVT_VIRTUAL_ENTER)
check(#sim.text() == 4, "no reply before the latency has passed")
sim.step(20)
check(sim.text()[2] == "band 5 ch 1 pit 0" and sim.text()[3] == "5658 MHz", "VTX_CONFIG reply")
check(sim.text()[4] == "TRSS -87" and sim.text()[5] == "RSSI 99", "sensor values")
sim.fc.pitMode = "delayed"
sim.press(sim.EVT_VIRTUAL_MENU)
local w = sim.fc.writes[1]
check(w and w.band == 5 and w.channel == 1 and w.power == 1 and w.pit == 1, "SET_VTX_CONFIG logged")
check(sim.fc.pitStatus() == 0, "pit status still 0 right after the write")
sim.step(120)
sim.press(sim.EVT_VIRTUAL_ENTER)
sim.step(20)
check(sim.text()[2] == "band 5 ch 1 pit 1", "delayed pit status")
sim.shot("demo8_msp")
sim.unset("TRSS")
sim.fc.pushBusy = 1
sim.press(sim.EVT_VIRTUAL_ENTER)
check(sim.text()[1] == "MSP false", "busy push is rejected")
check(#sim.fc.errors == 0, "demo's MSP frames are clean")

-- Each kind of broken frame is noticed
local fc = sim.fc
local function violates(what, frameType, ...)
  local before = #fc.errors
  for _, frame in ipairs { ... } do fc.push(frameType, frame) end
  check(#fc.errors > before, "violation noticed: " .. what)
end
violates("crc", 0x7A, { 0xC8, 0xEA, 0x30, 0, 88, 1, 0, 0, 0, 0 })
violates("length", 0x7A, { 0xC8, 0xEA, 0x30, 0, 88, 88 })
violates("address", 0x7A, { 0xEA, 0xC8, 0x30, 0, 88, 88, 0, 0, 0, 0 })
violates("version", 0x7A, { 0xC8, 0xEA, 0x10, 0, 88, 88, 0, 0, 0, 0 })
violates("frame type", 0x7C, { 0xC8, 0xEA, 0x30, 0, 88, 88, 0, 0, 0, 0 })
violates("no first chunk", 0x7A, { 0xC8, 0xEA, 0x21, 0, 0, 0, 0, 0, 0, 0 })
violates("sequence", 0x7C, { 0xC8, 0xEA, 0x30, 5, 89, 1, 0, 1, 1, 0 },
  { 0xC8, 0xEA, 0x22, 0, 0, 0, 0, 0, 0, 0 })
check(fc.errors[#fc.errors]:find("sequence 2 after 0", 1, true), "sequence error text")
list("protocol violations provoked on purpose:", fc.errors)

-- Exit, tones, files
check(#sim.tones > 0 and sim.tones[1].freq == 880, "tones recorded")
local value, exited = sim.press(sim.EVT_VIRTUAL_ENTER_LONG)
check(value == 2 and exited and #sim.killed == 1, "exit value, exit flag, killEvents")
local f = assert(io.open(sim.sdDir .. "LOGS/demo.csv"))
check(f:read("a") == "tick,1000\n" and sim.openFiles == 0, "SD card file")
f:close()

-- What the environment refuses
sim.reset()
print("error report for an undefined global:")
print((fails("global 'BOLDD' does not exist", tryRun, "lcd.drawText(0, 0, 'x', BOLDD)")
  :gsub("\n", "\n  "):gsub("^", "  ")))
for _, name in ipairs { "table", "os", "require", "utf8", "coroutine", "debug" } do
  fails("global '" .. name .. "'", tryRun, "local t = " .. name)
end
fails("lcd.drawText x: 1.5 is not an integer", tryRun, "lcd.drawText(1.5, 0, 'x')")
fails("lcd.drawLine flags", tryRun, "lcd.drawLine(0, 0, 9, 9, SOLID)")
fails("'>>' is not Lua 5.2", tryRun, "local a = 8 >> 1 -- shift")
fails("endless loop", tryRun, "while true do end")
fails("returned nil", try, "return { run = function() end }")
sim.allowFloatCoords = true
tryRun("lcd.drawText(1.5, 0, 'x')")
sim.allowFloatCoords = false
tryRun [[ assert(lcd.sizeText == nil) assert(string.format("%d %s", 3.7, 6 / 2) == "3 3")
  assert(tostring(10 / 2) == "5") -- a // comment is fine
  assert(bit32.band(0xFF, 0x0F) == 15 and bit32.lshift(1, 31) == 2147483648)
  assert(bit32.btest(3, 4) == false and bit32.rshift(256, 8) == 1 and bit32.bxor(5, 1) == 4)
  local f = io.open("/LOGS/a.txt", "w") io.write(f, "ab", 5) io.close(f)
  f = io.open("/LOGS/a.txt", "r") assert(io.read(f, 10) == "ab5" and io.read(f, 10) == "") io.close(f)
  assert(io.open("/LOGS/none", "r") == nil and io.open("/NODIR/a", "w") == nil)
  assert(io.open("/LOGS", "r") == nil) ]]
sim.sdFail = true
tryRun("assert(io.open('/LOGS/a.txt', 'r') == nil)")
sim.absent.killEvents = true
sim.fc.present = false
tryRun("assert(killEvents == nil and crossfireTelemetryPush == nil and crossfireTelemetryPop == nil)")
sim.warnings = {}
sim.xor = true
tryRun("lcd.clear() lcd.drawFilledRectangle(0, 0, 9, 9) lcd.drawFilledRectangle(0, 0, 5, 5)")
check(not sim.pixel(2, 2) and sim.pixel(7, 7) and #sim.warnings == 1, "xor mode and its warning")

print(passed .. " checks passed; screens are in " .. sim.outDir)
