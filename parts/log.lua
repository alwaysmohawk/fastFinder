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
