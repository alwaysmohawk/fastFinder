-- Offline EdgeTX simulator for 128x64 black-and-white tools scripts.
-- Usage is in README.md. Runs under Lua 5.4; the script under test sees
-- something close to the Lua 5.2 environment of EdgeTX 2.10.
local HERE = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local font = dofile(HERE .. "font.lua")
local fakefc = dofile(HERE .. "fakefc.lua")

local sim = {}
sim.outDir = HERE .. "out/"
sim.sdDir = sim.outDir .. "sd/"

local W, H = 128, 64
local TICKS_PER_RUN = 5
local START_TICK = 1000                 -- a radio is never at tick 0 when a tool starts
local START_TIME = os.time { year = 2026, month = 1, day = 15, hour = 12 }

os.execute(("mkdir -p '%sLOGS' '%sSCRIPTS/TOOLS'"):format(sim.sdDir, sim.sdDir))

-- ---------------------------------------------------------------- constants

local FLAGS = {
  LEFT = 0, SMLSIZE = 0x100, MIDSIZE = 0x200, DBLSIZE = 0x400, XXLSIZE = 0x800,
  BOLD = 0x1000, INVERS = 0x2000, BLINK = 0x4000, RIGHT = 0x8000,
  CENTER = 0x10000, FORCE = 0x20000, ERASE = 0x40000,
  PREC1 = 0x80000, PREC2 = 0x100000,
  SOLID = 0xFF, DOTTED = 0x55,          -- line patterns, one bit per pixel
  PLAY_NOW = 1, PLAY_BACKGROUND = 2,
}

local EVENTS = {
  -- as on the radio: key number (EXIT 1, ENTER 2) + 0x20 for released, 0x80 for held
  EVT_VIRTUAL_ENTER = 0x22, EVT_VIRTUAL_ENTER_LONG = 0x82,
  EVT_VIRTUAL_EXIT = 0x21,
  EVT_VIRTUAL_NEXT = 0x104, EVT_VIRTUAL_INC = 0x104,   -- same wheel
  EVT_VIRTUAL_PREV = 0x105, EVT_VIRTUAL_DEC = 0x105,
  EVT_VIRTUAL_NEXT_PAGE = 0x106, EVT_VIRTUAL_PREV_PAGE = 0x107,
  EVT_VIRTUAL_MENU = 0x108, EVT_VIRTUAL_MENU_LONG = 0x109,
}
sim.flags, sim.events = FLAGS, EVENTS
for k, v in pairs(EVENTS) do sim[k] = v end
sim.HELD_RTN = 0x81         -- the radio sends this but has no name for it in Lua

local function has(flags, name) return flags & FLAGS[name] ~= 0 end

-- -------------------------------------------------------------------- state

local fb = {}               -- fb[y * W + x] = true for a dark pixel
local boxes = {}            -- text drawn in the current frame
local sensors, sensorIds, nextId = {}, {}, 1
local env, script
local inRun = false
local lastLeft, lastRight = 0, 0

function sim.reset()
  sim.tick = START_TICK     -- virtual clock, 10 ms ticks
  sim.frame = 0             -- number of run() calls
  sim.rssi = 0
  sim.blinkAlwaysOn = false
  sim.allowFloatCoords = false
  sim.xor = false           -- true: shapes without FORCE/ERASE invert pixels, as on the radio
  sim.allGlyphs = false     -- true: DBLSIZE/BOLD/XXLSIZE draw characters the radio lacks
  sim.sdFail = false
  sim.maxInstructions = 2000000        -- per run() call, to catch endless loops
  sim.tones, sim.haptics, sim.killed = {}, {}, {}
  sim.warnings = {}         -- things that work here but not on the radio
  sim.exited, sim.result = false, nil
  sim.openFiles = 0
  sim.absent = {}           -- names to remove from the environment, e.g. { killEvents = true }
  sim.optional = { killEvents = true } -- names that may be nil without an error
  sim.fc = fakefc.new(function() return sim.tick end)
  fb, boxes, sensors, sensorIds, nextId = {}, {}, {}, {}, 1
  env, script = nil, nil
end

local function warn(fmt, ...)
  local text = fmt:format(...)
  for _, w in ipairs(sim.warnings) do
    if w == text then return end
  end
  sim.warnings[#sim.warnings + 1] = text
end

-- ------------------------------------------------------------ argument checks

-- Errors point at the script line that made the call: level 1 is this
-- function, 2 the API function, 3 the script.
local function int(value, name, level)
  level = (level or 3)
  local n = tonumber(value)
  if type(value) ~= "number" and not (type(value) == "string" and n) then
    error(("%s: number expected, got %s"):format(name, type(value)), level)
  end
  local i = math.tointeger(n)
  if i then return i end
  if n ~= n or n == math.huge or n == -math.huge then
    error(("%s: %s"):format(name, tostring(n)), level)
  end
  if not sim.allowFloatCoords then
    error(("%s: %s is not an integer"):format(name, tostring(n)), level)
  end
  return n >= 0 and math.floor(n) or math.ceil(n)
end

-- EdgeTX prints 5.0 as "5"; Lua 5.4 does not.
local function str(value)
  if math.type(value) == "float" then
    local i = math.tointeger(value)
    return i and tostring(i) or ("%.14g"):format(value)
  end
  return tostring(value)
end

local function drawing(name)
  if inRun then return true end
  warn("lcd.%s called outside run(); the radio ignores it", name)
  return false
end

-- ------------------------------------------------------------------- pixels

local function plot(x, y, on)
  if x >= 0 and x < W and y >= 0 and y < H then fb[y * W + x] = on or nil end
end

-- Shapes. Returns nothing; notes where the radio's XOR default would differ.
local function shapePixel(x, y, flags, name)
  if x < 0 or x >= W or y < 0 or y >= H then return end
  local i = y * W + x
  if has(flags, "FORCE") then
    fb[i] = true
  elseif has(flags, "ERASE") then
    fb[i] = nil
  else
    if fb[i] then
      warn("lcd.%s without FORCE or ERASE drawn over dark pixels; the radio inverts them", name)
    end
    if sim.xor then fb[i] = not fb[i] or nil else fb[i] = true end
  end
end

function sim.pixel(x, y) return fb[y * W + x] == true end

-- --------------------------------------------------------------------- text

local SIZES = { SMLSIZE = "sml", MIDSIZE = "mid", DBLSIZE = "dbl", XXLSIZE = "xxl" }

local function sizeOf(flags)
  local size
  for name, key in pairs(SIZES) do
    if has(flags, name) then
      if size then error("two font sizes in one flags value", 0) end
      size = key
    end
  end
  return size or "std"
end

local EMPTY = { w = 0, h = 0 }

-- Picks the font and glyph the way getCharPattern() in EdgeTX does.
local function glyphFor(char, flags)
  local size = sizeOf(flags)
  local bold = has(flags, "BOLD")
  local set = font[size]
  if size == "dbl" then
    if (font.reduced(char) and char ~= "_" and char ~= "/") or sim.allGlyphs then
      return set.glyphs[char] or EMPTY, set
    end
    if char == "/" or char == "_" then
      if char == "/" then warn("DBLSIZE draws '/' as '_'") end
      return set.glyphs["_"], set
    end
    warn("DBLSIZE has no '%s'; the radio leaves a space", char)
    return set.glyphs[" "], set
  elseif size == "xxl" then
    if set.glyphs[char] then return set.glyphs[char], set end
    warn("XXLSIZE has digits and + , - . / : only, not '%s'", char)
    return { w = 14, h = 0 }, set
  elseif bold and size == "std" then
    if font.reduced(char) then return font.bold.glyphs[char], font.bold end
    return set.glyphs[char] or EMPTY, set       -- radio falls back to normal weight
  elseif bold and font.reduced(char) then
    -- The radio looks up the shortened BOLD index in the full font.
    warn("BOLD with SMLSIZE or MIDSIZE prints the wrong characters")
    return set.glyphs[string.char(32 + font.reduced(char))] or EMPTY, set
  end
  return set.glyphs[char] or EMPTY, set
end

local function printable(text)
  return (text:gsub("[^\32-\126]", function(c)
    warn("character 0x%02X in \"%s\" is not printable ASCII; dropped here", c:byte(), text)
    return ""
  end))
end

-- Width in pixels including the 1 px gap after the last character, which is
-- what the radio uses for RIGHT and CENTER.
function sim.textWidth(text, flags)
  local width = 0
  for char in printable(str(text)):gmatch(".") do
    width = width + glyphFor(char, flags or 0).w + 1
  end
  return width
end

local boxMeta = {
  __tostring = function(b)
    return ("\"%s\" x %d..%d y %d..%d"):format(b.text, b.x0, b.x1, b.y0, b.y1)
      .. (b.clipped and " clipped: " .. b.clipped or "")
  end,
}

local function blinkOff()
  return not sim.blinkAlwaysOn and sim.tick % 100 >= 50
end

local function drawText(x, y, text, flags)
  text = printable(text)
  local width = sim.textWidth(text, flags)
  if has(flags, "RIGHT") then
    x = x - width
  elseif has(flags, "CENTER") then
    x = x - width // 2
  end
  lastLeft, lastRight = x, x + width

  local invers, hidden = has(flags, "INVERS"), false
  if has(flags, "BLINK") and blinkOff() then
    if invers then invers = false else hidden = true end
  end

  local box = { text = text }
  local function cover(px0, py0, px1, py1)
    box.x0 = math.min(box.x0 or px0, px0)
    box.y0 = math.min(box.y0 or py0, py0)
    box.x1 = math.max(box.x1 or px1, px1)
    box.y1 = math.max(box.y1 or py1, py1)
  end

  local cx = x
  for char in text:gmatch(".") do
    local g, set = glyphFor(char, flags)
    -- Text is opaque: the whole cell is written, not just the ink. Small
    -- fonts have one extra row below, and INVERS adds a row above and a
    -- column to the left.
    local small = set.cell < 12
    local top = small and invers and -1 or 0
    local bottom = small and set.cell or set.cell - 1
    for row = top, bottom do
      for col = invers and -1 or 0, g.w do
        local ink = row >= 0 and row < g.h and g[row + 1][col + 1] or false
        if ink then cover(cx + col, y + row, cx + col, y + row) end
        if not hidden then plot(cx + col, y + row, ink ~= invers) end
      end
    end
    cx = cx + g.w + 1
  end
  if box.x0 then
    -- Clipping is judged on the ink, so an INVERS margin may hang over the edge.
    local sides = {}
    if box.x0 < 0 then sides[#sides + 1] = "left" end
    if box.x1 >= W then sides[#sides + 1] = "right" end
    if box.y0 < 0 then sides[#sides + 1] = "top" end
    if box.y1 >= H then sides[#sides + 1] = "bottom" end
    if sides[1] then box.clipped = table.concat(sides, " ") end
    if has(flags, "INVERS") then
      local cell = font[sizeOf(flags)].cell
      cover(x - 1, y - (cell < 12 and 1 or 0), x + width - 1, y + (cell < 12 and cell or cell - 1))
    end
  end
  box.drawnAt = { x = x, y = y, flags = flags }
  boxes[#boxes + 1] = setmetatable(box, boxMeta)
end

-- --------------------------------------------------------------------- lcd

local lcd = {}

function lcd.clear()
  if drawing("clear") then fb, boxes = {}, {} end
end

function lcd.drawText(x, y, text, flags)
  if type(text) ~= "string" and type(text) ~= "number" then
    error("lcd.drawText text: string expected, got " .. type(text), 2)
  end
  x, y = int(x, "lcd.drawText x"), int(y, "lcd.drawText y")
  flags = int(flags or 0, "lcd.drawText flags")
  if drawing("drawText") then drawText(x, y, str(text), flags) end
end

function lcd.drawNumber(x, y, number, flags)
  x, y = int(x, "lcd.drawNumber x"), int(y, "lcd.drawNumber y")
  number = int(number, "lcd.drawNumber number")
  flags = int(flags or 0, "lcd.drawNumber flags")
  local text = tostring(number)
  local prec = has(flags, "PREC2") and 2 or has(flags, "PREC1") and 1 or 0
  if prec > 0 then
    text = ("%s%d.%0" .. prec .. "d"):format(number < 0 and "-" or "",
      math.abs(number) // 10 ^ prec, math.abs(number) % 10 ^ prec // 1)
  end
  if drawing("drawNumber") then drawText(x, y, text, flags) end
end

function lcd.drawPoint(x, y, flags)
  x, y = int(x, "lcd.drawPoint x"), int(y, "lcd.drawPoint y")
  flags = int(flags or 0, "lcd.drawPoint flags")
  if drawing("drawPoint") then shapePixel(x, y, flags, "drawPoint") end
end

function lcd.drawLine(x1, y1, x2, y2, pattern, flags)
  x1, y1 = int(x1, "lcd.drawLine x1"), int(y1, "lcd.drawLine y1")
  x2, y2 = int(x2, "lcd.drawLine x2"), int(y2, "lcd.drawLine y2")
  -- Both are mandatory on the radio.
  pattern = int(pattern, "lcd.drawLine pattern")
  flags = int(flags, "lcd.drawLine flags")
  if not drawing("drawLine") then return end
  if math.min(x1, y1, x2, y2) < 0 or math.max(x1, x2) > W or math.max(y1, y2) > H then
    warn("lcd.drawLine(%d, %d, %d, %d) leaves the screen; the radio draws nothing", x1, y1, x2, y2)
    return
  end
  local dx, dy = math.abs(x2 - x1), math.abs(y2 - y1)
  local sx, sy = x1 < x2 and 1 or -1, y1 < y2 and 1 or -1
  local err = dx - dy
  while true do
    local phase = dx >= dy and x1 or y1
    if pattern & 1 << phase % 8 ~= 0 then shapePixel(x1, y1, flags, "drawLine") end
    if x1 == x2 and y1 == y2 then break end
    local e2 = 2 * err
    if e2 > -dy then err, x1 = err - dy, x1 + sx end
    if e2 < dx then err, y1 = err + dx, y1 + sy end
  end
end

function lcd.drawFilledRectangle(x, y, w, h, flags)
  x, y = int(x, "lcd.drawFilledRectangle x"), int(y, "lcd.drawFilledRectangle y")
  w, h = int(w, "lcd.drawFilledRectangle w"), int(h, "lcd.drawFilledRectangle h")
  flags = int(flags or 0, "lcd.drawFilledRectangle flags")
  if not drawing("drawFilledRectangle") then return end
  for py = math.max(y, 0), math.min(y + h, H) - 1 do
    for px = math.max(x, 0), math.min(x + w, W) - 1 do
      shapePixel(px, py, flags, "drawFilledRectangle")
    end
  end
end

function lcd.drawRectangle(x, y, w, h, flags)
  x, y = int(x, "lcd.drawRectangle x"), int(y, "lcd.drawRectangle y")
  w, h = int(w, "lcd.drawRectangle w"), int(h, "lcd.drawRectangle h")
  flags = int(flags or 0, "lcd.drawRectangle flags")
  if not drawing("drawRectangle") or w <= 0 or h <= 0 then return end
  for py = y, y + h - 1 do
    local edge = py == y or py == y + h - 1
    for px = x, x + w - 1 do
      if edge or px == x or px == x + w - 1 then
        shapePixel(px, py, flags, "drawRectangle")
      end
    end
  end
end

function lcd.getLastPos() return lastRight end
function lcd.getLastRightPos() return lastRight end
function lcd.getLastLeftPos() return lastLeft end

-- ---------------------------------------------------------------- libraries

-- A table whose missing fields raise an error instead of reading as nil.
local function strict(t, prefix, allowNil)
  return setmetatable(t, {
    __index = function(_, key)
      if allowNil and allowNil(key) then return nil end
      error(("%s'%s' does not exist on the radio, or the simulator does not emulate it")
        :format(prefix, tostring(key)), 2)
    end,
  })
end

local function pick(lib, names)
  local t = {}
  for name in names:gmatch("%S+") do t[name] = lib[name] end
  return t
end

local function u32(n)
  local i = math.tointeger(n)
  if not i then error("bit32: integer expected, got " .. str(n), 3) end
  return i & 0xFFFFFFFF
end

local function shift(n, by)
  if by <= -32 or by >= 32 then return 0 end
  return (by >= 0 and n << by or n >> -by) & 0xFFFFFFFF
end

local function makeBit32()
  local function fold(op, start)
    return function(...)
      local acc = start
      for i = 1, select("#", ...) do acc = op(acc, u32((select(i, ...)))) end
      return acc
    end
  end
  local b = {
    band = fold(function(a, c) return a & c end, 0xFFFFFFFF),
    bor = fold(function(a, c) return a | c end, 0),
    bxor = fold(function(a, c) return a ~ c end, 0),
    bnot = function(n) return ~u32(n) & 0xFFFFFFFF end,
    lshift = function(n, by) return shift(u32(n), by) end,
    rshift = function(n, by) return shift(u32(n), -by) end,
  }
  b.btest = function(...) return b.band(...) ~= 0 end
  return b
end

-- Lua 5.2's %d truncates and %s prints 5.0 as "5".
local function format52(fmt, ...)
  local args, n = table.pack(...), 0
  for spec in fmt:gsub("%%%%", ""):gmatch("%%[%-+ #0]*%d*%.?%d*(%a)") do
    n = n + 1
    local v = args[n]
    if math.type(v) == "float" then
      if spec:match("[dixXocu]") and v == v and math.abs(v) < 2 ^ 63 then
        args[n] = math.tointeger(v >= 0 and math.floor(v) or math.ceil(v))
      elseif spec == "s" then
        args[n] = str(v)
      end
    end
  end
  return string.format(fmt, table.unpack(args, 1, math.max(args.n, n)))
end

local function sdPath(path)
  path = path:gsub("^/+", "")
  if ("/" .. path .. "/"):find("/../", 1, true) then error("'..' in an SD card path", 3) end
  return sim.sdDir .. path
end

local fileMeta = {
  __index = function(_, key)
    error(("file handles have no '%s' method on the radio; use io.%s(file, ...)")
      :format(tostring(key), tostring(key)), 2)
  end,
  __name = "file",
}
local handles = setmetatable({}, { __mode = "k" })

local function handle(f, name)
  local h = handles[f]
  if not h then error(name .. ": file expected, got " .. type(f), 3) end
  if h.closed then error(name .. ": attempt to use a closed file", 3) end
  return h
end

local function makeIo()
  local lib = {}
  function lib.open(path, mode)
    mode = (mode or "r"):sub(1, 1)
    if mode ~= "w" and mode ~= "a" then mode = "r" end
    if sim.sdFail then return nil end
    local real = io.open(sdPath(path), mode .. "b")
    if not real then return nil end
    if mode == "r" and select(3, real:read(0)) then     -- a directory
      real:close()
      return nil
    end
    local f = setmetatable({}, fileMeta)
    handles[f] = { real = real, mode = mode }
    sim.openFiles = sim.openFiles + 1
    return f
  end
  -- Returns "" at end of file, not nil, like the FatFS build of EdgeTX.
  function lib.read(f, n)
    local h = handle(f, "io.read")
    if type(n) ~= "number" then error("io.read: byte count expected (no \"*l\" on the radio)", 2) end
    return h.mode == "r" and h.real:read(int(n, "io.read count")) or ""
  end
  function lib.write(f, ...)
    local h = handle(f, "io.write")
    if h.mode == "r" then return nil end
    for i = 1, select("#", ...) do
      local v = select(i, ...)
      if type(v) ~= "string" and type(v) ~= "number" then
        error("io.write: string expected, got " .. type(v), 2)
      end
      h.real:write(str(v))
    end
    return f
  end
  function lib.close(f)
    local h = handle(f, "io.close")
    h.real:close()
    h.closed = true
    sim.openFiles = sim.openFiles - 1
  end
  return lib
end

-- -------------------------------------------------------------- environment

local function makeEnv()
  local e = pick(_G, "assert error getmetatable ipairs next pairs pcall rawequal rawget rawlen "
    .. "rawset select setmetatable tonumber type xpcall collectgarbage print")
  e._G = e
  e.LCD_W, e.LCD_H = W, H
  for k, v in pairs(FLAGS) do e[k] = v end
  for k, v in pairs(EVENTS) do e[k] = v end

  e.tostring = function(v)
    if type(v) == "number" then return str(v) end
    return tostring(v)
  end
  local stringLib = pick(string, "byte char find gmatch gsub len lower match rep reverse sub upper")
  stringLib.format = format52
  e.string = strict(stringLib, "string.")
  local mathLib = pick(math, "abs acos asin atan ceil cos deg exp floor fmod huge log max min modf "
    .. "pi rad random randomseed sin sqrt tan")
  mathLib.pow = function(a, b) return a ^ b end
  mathLib.log10 = function(a) return math.log(a, 10) end
  mathLib.atan2 = function(y, x) return math.atan(y, x) end
  e.math = strict(mathLib, "math.")
  e.bit32 = strict(makeBit32(), "bit32.")
  e.io = strict(makeIo(), "io.")

  local lcdLib = {}
  for k, v in pairs(lcd) do lcdLib[k] = v end
  -- lcd.sizeText exists on colour radios only, so probing for it is fair.
  e.lcd = strict(lcdLib, "lcd.", function(key) return key == "sizeText" end)

  e.getTime = function() return sim.tick end
  e.getValue = function(source)
    if type(source) == "number" then source = sensorIds[source] end
    return sensors[source] or 0
  end
  e.getFieldInfo = function(source)
    if type(source) == "number" then source = sensorIds[source] end
    if source == nil or sensors[source] == nil then return nil end
    return { id = sensorIds[source], name = source, desc = source }
  end
  -- Real radios cap this at 99 and add the two alarm levels.
  e.getRSSI = function() return math.min(sim.rssi, 99), 45, 42 end
  e.getDateTime = function()
    local t = os.date("*t", START_TIME + (sim.tick - START_TICK) // 100)
    return {
      year = t.year, mon = t.month, day = t.day, hour = t.hour, min = t.min, sec = t.sec,
      hour12 = (t.hour + 11) % 12 + 1, suffix = t.hour < 12 and "am" or "pm",
    }
  end
  e.playTone = function(freq, length, pause, flags, freqIncr)
    sim.tones[#sim.tones + 1] = {
      tick = sim.tick, freq = int(freq, "playTone frequency"),
      length = int(length, "playTone length"), pause = int(pause, "playTone pause"),
      flags = int(flags or 0, "playTone flags"), freqIncr = freqIncr,
    }
  end
  e.playHaptic = function(length, pause, flags)
    sim.haptics[#sim.haptics + 1] = {
      tick = sim.tick, length = int(length, "playHaptic length"),
      pause = int(pause, "playHaptic pause"), flags = int(flags or 0, "playHaptic flags"),
    }
  end
  e.killEvents = function(event)
    sim.killed[#sim.killed + 1] = { tick = sim.tick, event = event }
  end
  if sim.fc.present then
    e.crossfireTelemetryPush = function(...) return sim.fc.push(...) end
    e.crossfireTelemetryPop = function() return sim.fc.pop() end
  end

  -- extra globals a scenario provides, e.g. sim.extra = { model = {...} }
  for name, value in pairs(sim.extra or {}) do e[name] = value end
  for name in pairs(sim.absent) do e[name] = nil end
  local function mayBeNil(key)
    return sim.optional[key] or sim.absent[key]
      or key == "crossfireTelemetryPush" or key == "crossfireTelemetryPop"
  end
  return strict(e, "global ", mayBeNil)
end

-- ----------------------------------------------------------------- lua 5.2

-- Lua 5.4 accepts operators that Lua 5.2 does not. Blank out strings and
-- comments, then look for them.
local function check52(source, path)
  local out, pos = {}, 1
  local function skipTo(stop)
    out[#out + 1] = source:sub(pos, stop):gsub("[^\n]", " ")
    pos = stop + 1
  end
  while pos <= #source do
    local c = source:sub(pos, pos)
    local comment = source:match("^%-%-()", pos)
    local eq = source:match("^%[(=*)%[", comment or pos)
    if eq then
      local _, stop = source:find("]" .. eq .. "]", pos, true)
      skipTo(stop or #source)
    elseif comment then
      skipTo((source:find("\n", pos, true) or #source + 1) - 1)
    elseif c == '"' or c == "'" then
      local stop = pos + 1
      while stop < #source and source:sub(stop, stop) ~= c do
        stop = stop + (source:sub(stop, stop) == "\\" and 2 or 1)
      end
      skipTo(stop)
    else
      out[#out + 1], pos = c, pos + 1
    end
  end
  local line = 0
  for text in (table.concat(out) .. "\n"):gmatch("(.-)\n") do
    line = line + 1
    local bad = text:match("//") or text:match("<<") or text:match(">>")
      or text:match("[&|]") or text:gsub("~=", ""):match("~")
      or text:match("<%s*const%s*>") or text:match("<%s*close%s*>")
    if bad then error(("%s:%d: '%s' is not Lua 5.2"):format(path, line, bad), 0) end
  end
end

-- ------------------------------------------------------------ scenario side

local function guarded(what, fn, ...)
  local where = ("%s at tick %d (frame %d)"):format(what, sim.tick, sim.frame)
  debug.sethook(function()
    error(("more than %d instructions in one call; endless loop?"):format(sim.maxInstructions), 2)
  end, "", sim.maxInstructions)
  local result = table.pack(xpcall(fn, function(err)
    debug.sethook()
    return debug.traceback(("%s: %s"):format(where, tostring(err)), 2)
  end, ...))
  debug.sethook()
  inRun = false
  if not result[1] then error(result[2], 0) end
  return table.unpack(result, 2, result.n)
end

function sim.load(path)
  local f = assert(io.open(path, "rb"))
  local source = f:read("a")
  f:close()
  check52(source, path)
  env = makeEnv()
  local chunk = assert(loadfile(path, "t", env))
  script = guarded("load", chunk)
  if type(script) ~= "table" or type(script.run) ~= "function" then
    error(path .. ": must return a table with a run function", 0)
  end
  sim.exited, sim.result = false, nil
  return script
end

function sim.init()
  assert(script, "sim.load first")
  if script.init then guarded("init", script.init) end
end

-- Run the script for `ticks`, one run() per 5 ticks and at least one. The
-- clock moves first, so afterwards sim.tick is the time of the last frame.
-- Returns run()'s last value and whether the script has exited.
function sim.step(ticks, event)
  assert(script, "sim.load first")
  for i = 1, math.max(1, (ticks or TICKS_PER_RUN) // TICKS_PER_RUN) do
    if sim.exited then break end
    sim.tick = sim.tick + TICKS_PER_RUN
    sim.frame = sim.frame + 1
    boxes = {}
    inRun = true
    local result = guarded("run", script.run, i == 1 and event or 0)
    if type(result) ~= "number" and type(result) ~= "string" then
      error(("run at tick %d: returned %s, the radio needs a number"):format(sim.tick, type(result)), 0)
    end
    sim.result = result
    sim.exited = result ~= 0
  end
  return sim.result, sim.exited
end

function sim.press(event) return sim.step(TICKS_PER_RUN, event) end

function sim.set(values)
  for name, value in pairs(values) do
    if not sensorIds[name] then
      sensorIds[name], sensorIds[nextId], nextId = nextId, name, nextId + 1
    end
    sensors[name] = value
  end
end

function sim.unset(...)
  for _, name in ipairs { ... } do sensors[name] = nil end
end

function sim.text()
  local list = {}
  for i, box in ipairs(boxes) do list[i] = box.text end
  return list
end

function sim.texts() return boxes end

function sim.overflows()
  local list = {}
  for _, box in ipairs(boxes) do
    if box.clipped then list[#list + 1] = box end
  end
  return list
end

function sim.overlaps()
  local list = {}
  for i, a in ipairs(boxes) do
    for j = i + 1, #boxes do
      local b = boxes[j]
      if a.x0 and b.x0 and a.x0 <= b.x1 and b.x0 <= a.x1 and a.y0 <= b.y1 and b.y0 <= a.y1 then
        list[#list + 1] = { a, b }
      end
    end
  end
  return list
end

function sim.wipeSd()
  os.execute(("rm -rf '%s' && mkdir -p '%sLOGS' '%sSCRIPTS/TOOLS'")
    :format(sim.sdDir, sim.sdDir, sim.sdDir))
end

function sim.shot(name)
  assert(name:match("^[%w_.-]+$"), "shot name: letters, digits, _ . - only")
  local pbm, png = sim.outDir .. name .. ".pbm", sim.outDir .. name .. ".png"
  local f = assert(io.open(pbm, "w"))
  f:write("P1\n", W, " ", H, "\n")
  for y = 0, H - 1 do
    local row = {}
    for x = 0, W - 1 do row[#row + 1] = fb[y * W + x] and "1" or "0" end
    f:write(table.concat(row), "\n")
  end
  f:close()
  local ok = os.execute(("python3 '%spbm2png.py' '%s' '%s'"):format(HERE, pbm, png))
  os.remove(pbm)
  assert(ok, "pbm2png.py failed")
  return png
end

sim.reset()
return sim
