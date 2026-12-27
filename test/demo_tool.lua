-- Demo tools script for the simulator. ENTER_LONG exits, NEXT/PREV change
-- page. Only the scenario in demo_scenario.lua is meant to run it.
local page, PAGES = 1, 8
local lastEvent, seq, vtx, packet = 0, 0, nil, nil
local pages = {}

local function ascii(flags, lineHeight, perLine, first, last)
  local y, code = 0, first
  while code <= last do
    local line = ""
    for c = code, math.min(code + perLine - 1, last) do line = line .. string.char(c) end
    lcd.drawText(0, y, line, flags)
    code, y = code + perLine, y + lineHeight
  end
end

pages[1] = function()                                   -- shapes
  lcd.drawText(0, 0, "Shapes", BOLD)
  lcd.drawRectangle(2, 12, 30, 20, 0)
  lcd.drawFilledRectangle(36, 12, 30, 20, 0)
  lcd.drawFilledRectangle(41, 17, 20, 10, ERASE)
  lcd.drawFilledRectangle(70, 12, 30, 20, FORCE)
  lcd.drawText(74, 18, "dark", INVERS)
  lcd.drawLine(2, 40, 60, 40, SOLID, FORCE)
  lcd.drawLine(2, 44, 60, 44, DOTTED, FORCE)
  lcd.drawLine(2, 48, 60, 62, SOLID, FORCE)
  lcd.drawLine(66, 36, 66, 62, DOTTED, FORCE)
  for i = 0, 9 do lcd.drawPoint(72 + i * 3, 40 + i % 2 * 3) end
  lcd.drawNumber(127, 40, -87, RIGHT)
  lcd.drawNumber(127, 50, 742, RIGHT + PREC2)
  lcd.drawFilledRectangle(110, -5, 40, 12, FORCE)       -- clipped by the screen
end

pages[2] = function()                                   -- sizes and flags
  lcd.drawText(0, 0, "Small -87dBm", SMLSIZE)
  lcd.drawText(127, 0, "right", SMLSIZE + RIGHT)
  lcd.drawText(0, 8, "Standard")
  lcd.drawText(52, 8, "Bold 12", BOLD)
  lcd.drawText(1, 18, "INVERS", INVERS)
  lcd.drawText(48, 18, "BLINK", BLINK)
  lcd.drawText(86, 18, "BOTH", BLINK + INVERS)
  lcd.drawText(0, 28, "Mid -87", MIDSIZE)
  lcd.drawText(80, 28, "Inv", MIDSIZE + INVERS)
  lcd.drawText(0, 44, "-87dBm", DBLSIZE)
  lcd.drawText(127, 44, "OK", DBLSIZE + INVERS + RIGHT)
end

pages[3] = function() ascii(0, 9, 19, 32, 126) end
pages[4] = function() ascii(SMLSIZE, 8, 24, 32, 126) end
pages[5] = function() ascii(MIDSIZE, 13, 13, 32, 96) end
pages[6] = function()
  if lastEvent == EVT_VIRTUAL_ENTER then ascii(MIDSIZE, 13, 13, 97, 126)
  else ascii(DBLSIZE, 16, 10, 48, 87) end
end
pages[7] = function()                                   -- deliberate mistakes
  lcd.drawText(100, 0, "too long")
  lcd.drawText(0, 60, "low")
  lcd.drawText(10, 20, "one")
  lcd.drawText(20, 24, "two")
  lcd.drawText(0, 40, "50%", DBLSIZE)
end

local function push(frameType, cmd, payload)
  local body, crc = { #payload, cmd }, bit32.bxor(#payload, cmd)
  for _, b in ipairs(payload) do
    body[#body + 1] = b
    crc = bit32.bxor(crc, b)
  end
  body[#body + 1] = crc
  local ok = true
  for from = 1, #body, 7 do
    local frame = { 0xC8, 0xEA, seq + 0x20 + (from == 1 and 0x10 or 0) }
    for i = from, from + 6 do frame[#frame + 1] = body[i] or 0 end
    seq = (seq + 1) % 16
    ok = crossfireTelemetryPush(frameType, frame) and ok
  end
  return ok
end

pages[8] = function(event)                              -- MSP, sensors, files
  if event == EVT_VIRTUAL_ENTER then packet = push(0x7A, 88, {}) end
  if event == EVT_VIRTUAL_MENU then packet = push(0x7C, 89, { 32, 0, 1, 1 }) end
  local cmd, data = crossfireTelemetryPop()
  while cmd do
    if cmd == 0x7B and data[5] == 88 then vtx = data end
    cmd, data = crossfireTelemetryPop()
  end
  lcd.drawText(0, 0, "MSP " .. tostring(packet))
  if vtx then
    lcd.drawText(0, 10, string.format("band %d ch %d pit %d", vtx[7], vtx[8], vtx[10]))
    lcd.drawText(0, 20, (vtx[11] + vtx[12] * 256) .. " MHz")
  end
  lcd.drawText(0, 32, getFieldInfo("TRSS") and "TRSS " .. getValue("TRSS") or "no TRSS")
  lcd.drawText(0, 42, "RSSI " .. getRSSI())
  local t = getDateTime()
  lcd.drawText(0, 54, string.format("%d-%02d-%02d %02d:%02d:%02d",
    t.year, t.mon, t.day, t.hour, t.min, t.sec), SMLSIZE)
end

local function init()
  local f = io.open("/LOGS/demo.csv", "a")
  if f then
    io.write(f, "tick,", getTime(), "\n")
    io.close(f)
  end
end

local function run(event)
  if event == EVT_VIRTUAL_ENTER_LONG then
    if killEvents then killEvents(event) end
    return 2
  end
  if event ~= 0 then
    lastEvent = event
    playTone(880, 50, 0, PLAY_NOW)
  end
  if event == EVT_VIRTUAL_NEXT then page = page % PAGES + 1 end
  if event == EVT_VIRTUAL_PREV then page = (page - 2) % PAGES + 1 end
  lcd.clear()
  pages[page](event)
  return 0
end

return { init = init, run = run }
