-- Walks fastFinder through a whole search in the simulator, checks each screen
-- and saves screenshots. Run from the project root: lua test/scenario.lua
local sim = dofile("test/sim.lua")
local TOOL = "SCRIPTS/TOOLS/fastFinder.lua"
local E = sim

local passed, problems = 0, 0
local function check(ok, what)
  if ok then passed = passed + 1 else problems = problems + 1; print("FAIL  " .. what) end
end
local function drawn(needle)
  for _, t in ipairs(sim.text()) do
    if tostring(t):find(needle, 1, true) then return true end
  end
  return false
end
local function shot(name)
  sim.blinkAlwaysOn = true
  sim.shot(name)
  for _, t in ipairs(sim.overflows()) do problems = problems + 1; print("OVERFLOW " .. name .. ": " .. tostring(t)) end
  for _, p in ipairs(sim.overlaps()) do problems = problems + 1; print("OVERLAP  " .. name .. ": " .. tostring(p[1]) .. " <-> " .. tostring(p[2])) end
end
-- hold or ramp the signal for a while
local function hold(ticks, from, to)
  to = to or from
  local n = math.floor(ticks / 10)
  for i = 1, n do
    sim.set { TRSS = math.floor(from + (to - from) * i / n + 0.5) }
    local _, exited = sim.step(10)
    if exited then return true end
  end
end

local function warnings()
  for _, wmsg in ipairs(sim.warnings) do problems = problems + 1; print("WARN  " .. tostring(wmsg)) end
end

-- hold ENT, then let go: the radio sends the long press and then the release
local function menu()
  sim.press(sim.EVT_VIRTUAL_ENTER_LONG)
  sim.step(60)
  sim.press(sim.EVT_VIRTUAL_ENTER)
  sim.step(10)
end

sim.wipeSd()
sim.xor = true
sim.rssi = 0
sim.load(TOOL)
sim.init()

sim.step(100)
check(drawn("NO LINK") and drawn("Power the quad"), "waiting screen before any link")
shot("waiting")

sim.rssi = 95
sim.step(250)
check(drawn("NO SIGNAL SENSORS"), "link without sensors explains discovery")
shot("nosensors")

sim.set { TRSS = -92, RQly = 95, RxBt = 7.4 }
sim.step(250)
check(drawn("-92"), "reading shown once the sensor is found")
check(drawn("10s: wait"), "no trend claimed before 10 s of data")
hold(1300, -92, -84)
check(drawn("closer"), "walking toward it reads closer")
check(drawn("TRSS LQ95 7.4V"), "source, link quality and battery on the info line")
check(#sim.tones > 5, "click track is running")
shot("main")

sim.press(E.EVT_VIRTUAL_ENTER)
hold(600, -84, -79)
check(drawn("mark +"), "mark shows a positive change after getting closer")
shot("mark")
hold(900, -79, -90)
check(drawn("mark -") and drawn("farther"), "walking away reads farther and below the mark")
check(drawn("peak -79") or drawn("peak -80"), "peak holds the best reading")

sim.press(E.EVT_VIRTUAL_ENTER_LONG)
sim.step(150)                    -- key held a long time
sim.press(E.EVT_VIRTUAL_ENTER)   -- the release after a long press must not select
check(drawn("Sweep for direction") and drawn("VTX: turn down"), "long press opens the menu, late release ignored")
shot("menu")
sim.step(60)

-- sweep: one full turn in 20 s, 10 dB between facing it and facing away
sim.press(E.EVT_VIRTUAL_ENTER)
check(drawn("one slow full circle."), "sweep starts from the menu")
for i = 1, 200 do
  sim.set { TRSS = math.floor(-88 + 5 * math.cos(i / 200 * 2 * math.pi + 2) + 0.5) }
  sim.step(10)
end
check(drawn("max -8"), "sweep tracks the strongest reading")
shot("sweep")
sim.press(E.EVT_VIRTUAL_ENTER)
hold(300, -92)
check(drawn("dB off best") and drawn("Turn back until the tone"), "sweep result guides back toward the peak")
shot("seek")
hold(300, -83)
check(drawn("FACING IT"), "facing the peak is called out")
shot("facing")
sim.press(E.EVT_VIRTUAL_ENTER)
sim.step(20)
check(drawn("mark"), "leaving the sweep result returns to search with a mark")

-- a flat sweep must not claim a direction
menu()
sim.press(E.EVT_VIRTUAL_ENTER)
hold(400, -83)
sim.press(E.EVT_VIRTUAL_ENTER)
sim.step(10)
check(drawn("No clear direction") and not drawn("FACING IT"), "flat sweep claims no direction")
shot("flat")
sim.press(E.EVT_VIRTUAL_EXIT)

-- VTX down through the menu
menu()
sim.press(E.EVT_VIRTUAL_NEXT)
sim.press(E.EVT_VIRTUAL_ENTER)
hold(400, -83)
check(drawn("VTX OFF"), "VTX goes to pit mode and the header says so")
local w = sim.fc.writes[#sim.fc.writes]
check(w and w.pit == 1, "the quad received a pit-mode write")
shot("vtx")

-- link lost with the VTX down
sim.rssi = 0
sim.fc.silent = true
sim.step(1300)
check(drawn("NO LINK") and drawn("last -83 dBm") and drawn("0:13 ago"), "link loss keeps the last reading and its age")
shot("nolink")

-- short dropout keeps the averages and the mark
sim.rssi = 95
sim.fc.silent = false
hold(1500, -83)
sim.rssi = 0; sim.step(150); sim.rssi = 95
hold(100, -83)
check(not drawn("10s: wait"), "a 1.5 s dropout does not wipe the trend")

-- quit with the VTX down and no reply, then retry with the link back
sim.rssi = 0
sim.fc.silent = true
sim.press(E.EVT_VIRTUAL_EXIT)
check(drawn("Restoring VTX..."), "quit tries to restore the VTX first")
local _, exited = sim.step(400)
check(not exited and drawn("VTX is still down"), "failed restore is reported, not hidden")
shot("quitfail")
sim.rssi = 95
sim.fc.silent = false
sim.press(E.EVT_VIRTUAL_ENTER)
_, exited = sim.step(400)
check(exited, "retry restores the VTX and quits")
w = sim.fc.writes[#sim.fc.writes]
check(w and w.pit == 0, "the last write to the quad turned pit mode off")

local f = io.open(sim.outDir .. "sd/LOGS/fastfinder.csv", "r")
local head = f and f:read("l")
local lines = 0
if f then for _ in f:lines() do lines = lines + 1 end f:close() end
check(head == "date,time,t,src,rssi,lq,batt,mark,vtx", "log file has its header")
check(lines > 60, "log has about a line a second (" .. lines .. ")")
check(sim.openFiles == 0, "no file left open")
check(#sim.fc.errors == 0, "no MSP framing errors (" .. #sim.fc.errors .. ")")

-- quit while the VTX is still being turned down, on a slow VTX: Betaflight
-- ignores an early "pit off", so the script has to check and send it again
warnings()
sim.reset()
sim.rssi = 95
sim.set { TRSS = -70, RQly = 95 }
sim.fc.pitMode, sim.fc.pitDelay = "delayed", 40
sim.load(TOOL); sim.init()
sim.step(250)
menu()
sim.press(E.EVT_VIRTUAL_NEXT); sim.press(E.EVT_VIRTUAL_ENTER)
sim.step(45)
sim.press(E.EVT_VIRTUAL_EXIT)
_, exited = sim.step(1200)
check(exited, "quit during turn-down finishes")
check(sim.fc.pitStatus() == 0, "and the VTX really is out of pit mode afterwards")

-- holding RTN: EdgeTX closes the tool after this one call, so the restore has
-- to go out within it
warnings()
sim.reset()
sim.rssi = 95
sim.set { TRSS = -70, RQly = 95 }
sim.load(TOOL); sim.init()
sim.step(250)
menu()
sim.press(E.EVT_VIRTUAL_NEXT); sim.press(E.EVT_VIRTUAL_ENTER)
sim.step(400)
check(sim.fc.pitStatus() == 1, "VTX is down before RTN is held")
sim.press(E.HELD_RTN)
check(sim.exited and sim.fc.pitStatus() == 0, "a held RTN restores the VTX before the tool closes")

-- muted means silent
warnings()
sim.reset()
sim.rssi = 95
sim.set { TRSS = -70, RQly = 95 }
sim.load(TOOL); sim.init()
sim.step(250)
menu()
sim.press(E.EVT_VIRTUAL_NEXT); sim.press(E.EVT_VIRTUAL_NEXT); sim.press(E.EVT_VIRTUAL_ENTER)
local before = #sim.tones
sim.press(E.EVT_VIRTUAL_ENTER)                       -- mark
sim.step(200); sim.rssi = 0; sim.step(100); sim.rssi = 95; sim.step(100)
check(#sim.tones == before, "sound off silences clicks, mark and link tones")
check(#sim.haptics >= 3, "vibration keeps going with sound off")

-- one strong stray sample after a long dropout must not become the peak
sim.rssi = 0; sim.step(400)
sim.set { TRSS = -50 }; sim.rssi = 95; sim.step(5)
sim.set { TRSS = -70 }; sim.step(400)
check(not drawn("peak -5") and drawn("peak -7"), "a stray sample on regaining link is not the peak")

-- moving closer makes the sweep stale; it must not keep saying FACING IT
hold(400, -82)
menu()
sim.press(E.EVT_VIRTUAL_ENTER)
for i = 1, 200 do
  sim.set { TRSS = math.floor(-85 + 5 * math.cos(i / 200 * 2 * math.pi) + 0.5) }
  sim.step(10)
end
sim.press(E.EVT_VIRTUAL_ENTER)
hold(300, -72)
check(drawn("CLOSER NOW") and drawn("Sweep again from here.") and not drawn("FACING IT"), "a stale sweep asks for a new one")
shot("closer")
sim.press(E.EVT_VIRTUAL_EXIT)

-- found-it jingle: plays once at the set strength, re-arms after walking away,
-- and the strength is changed in the menu and remembered
warnings()
sim.reset()
sim.rssi = 95
sim.set { TRSS = -60, RQly = 95 }
sim.load(TOOL); sim.init()
sim.step(300)
local function highTones(from)
  local n = 0
  for i = from + 1, #sim.tones do
    local t = sim.tones[i]
    if (t.freq or t[1]) == 1760 then n = n + 1 end
  end
  return n
end
local t0 = #sim.tones
hold(300, -30)
check(highTones(t0) == 0 and not drawn("FOUND"), "no jingle below the set strength")
hold(400, -24)
check(highTones(t0) == 2 and drawn("FOUND") and drawn("Press ENT to exit"), "jingle plays at -25 dBm, then the found screen")
shot("found")
local tn, hn = #sim.tones, #sim.haptics
hold(1500, -20)
check(#sim.tones == tn and #sim.haptics == hn, "found screen: no more beeps or vibration")
hold(400, -60); hold(400, -20)
check(#sim.tones == tn and drawn("Press ENT to exit"), "it stays put and silent whatever the signal does")
sim.press(E.EVT_VIRTUAL_NEXT)
check(not sim.exited and drawn("Press ENT to exit"), "other keys do nothing")
sim.press(E.EVT_VIRTUAL_ENTER)
check(sim.exited, "ENT exits")

-- found with the VTX turned down: exiting restores it first
sim.reset()
sim.fc.present = true
sim.rssi = 95
sim.set { TRSS = -60, RQly = 95 }
sim.load(TOOL); sim.init()
sim.step(300)
menu(); sim.press(E.EVT_VIRTUAL_NEXT); sim.press(E.EVT_VIRTUAL_ENTER)
hold(600, -60)
check(sim.fc.pitStatus() == 1, "VTX is down before the find")
hold(500, -20)
check(drawn("FOUND") and drawn("VTX restores on exit"), "found screen says the VTX will be restored")
sim.press(E.EVT_VIRTUAL_ENTER)
sim.step(600)
check(sim.exited and sim.fc.pitStatus() == 0, "ENT restores the VTX, then exits")

-- found tune off: the search never ends by itself; vibration runs to full
sim.reset()
sim.rssi = 95
sim.set { TRSS = -60, RQly = 95 }
sim.load(TOOL); sim.init()
sim.step(300)
menu()
sim.press(E.EVT_VIRTUAL_NEXT); sim.press(E.EVT_VIRTUAL_NEXT); sim.press(E.EVT_VIRTUAL_NEXT)
for i = 1, 5 do sim.press(E.EVT_VIRTUAL_ENTER) end
check(drawn("Found tune: off"), "found tune can be turned off")
sim.press(E.EVT_VIRTUAL_EXIT)
hold(600, -15)
check(not drawn("FOUND") and not sim.exited, "with it off there is no found screen")
do
  -- vibration: sparse pulses below -30 dBm, continuous from -30 up
  local function gaps(ticks, dbm)
    hold(300, dbm)                 -- settle
    local from = #sim.haptics
    hold(ticks, dbm)
    local lo, hi, n = math.huge, 0, 0
    for i = from + 2, #sim.haptics do
      local g = sim.haptics[i].tick - sim.haptics[i - 1].tick
      if g < lo then lo = g end
      if g > hi then hi = g end
      n = n + 1
    end
    return lo, hi, n
  end
  local lo, hi = gaps(1200, -90)
  check(lo >= 300, "weak signal: a pulse every 3 to 4 s (" .. lo .. " ticks)")
  lo = gaps(900, -47)
  check(lo >= 150, "at -47 dBm pulses are still well apart (" .. lo .. " ticks)")
  lo = gaps(600, -33)
  check(lo >= 50, "just short of -30 dBm they are still separate pulses (" .. lo .. " ticks)")
  lo, hi = gaps(300, -30)
  check(hi <= 15 and sim.haptics[#sim.haptics].length >= 100, "at -30 dBm the motor runs without a break (" .. hi .. " ticks)")
  lo, hi = gaps(300, -20)
  check(hi <= 15, "and stays on beyond it")
end
menu()
sim.press(E.EVT_VIRTUAL_NEXT); sim.press(E.EVT_VIRTUAL_NEXT); sim.press(E.EVT_VIRTUAL_NEXT)
check(drawn("Found tune: off"), "off is remembered while the tool runs")
sim.press(E.EVT_VIRTUAL_ENTER); sim.press(E.EVT_VIRTUAL_ENTER)   -- off, -20, -25
check(drawn("Found tune: -25 dBm") and not drawn("Press ENT to exit"), "stepping it in the menu does not end the search")
sim.press(E.EVT_VIRTUAL_ENTER)
check(drawn("Found tune: -30 dBm"), "ENT steps it")
shot("menu")
sim.press(E.EVT_VIRTUAL_EXIT); sim.step(10, E.EVT_VIRTUAL_EXIT)
sim.reset()
sim.rssi = 95
sim.set { TRSS = -60, RQly = 95 }
sim.load(TOOL); sim.init()
sim.step(250)
menu()
check(drawn("Found tune: -30 dBm"), "the found strength is remembered between runs")

-- a radio without CRSF Lua access or killEvents must still run
warnings()
sim.reset()
sim.fc.present = false
sim.absent.killEvents = true
sim.absent.playHaptic = true
sim.rssi = 95
sim.set { ["1RSS"] = -70, ["2RSS"] = -64, RQly = 95 }
sim.load(TOOL); sim.init()
sim.step(300)
check(drawn("-64") and drawn("1RSS LQ95"), "falls back to the stronger of 1RSS/2RSS")
menu()
sim.press(E.EVT_VIRTUAL_NEXT); sim.press(E.EVT_VIRTUAL_ENTER)
sim.step(20)
check(drawn("VTX control unavailable"), "VTX control reports when it cannot work")
shot("fallback")
_, exited = sim.step(10, E.EVT_VIRTUAL_EXIT)
check(exited, "RTN quits at once when the VTX was never touched")

-- SD card missing
warnings()
sim.reset()
sim.sdFail = true
sim.rssi = 95
sim.set { TRSS = -70, RQly = 95 }
sim.load(TOOL); sim.init()
sim.step(800)
menu()
check(drawn("Log to SD: failed"), "a failed SD write is shown in the menu")

warnings()
print(passed .. " checks passed, " .. problems .. " problems")
os.exit(problems == 0 and 0 or 1)
