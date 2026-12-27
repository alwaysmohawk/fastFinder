-- Bitmap fonts for the simulator.
-- The glyph shapes are original (drawn or scaled from the tables below). The
-- advance widths, however, are measured from the EdgeTX 2.10 font images, so
-- text comes out exactly as wide as on the radio even though it looks a
-- little different.
local M = {}

-- Glyph width per character, one hex digit each, from the EdgeTX 2.10 fonts.
-- Advance = width + 1. std/sml/mid start at ASCII 32. bold/dbl use the
-- shortened EdgeTX set: space , - . / 0-9 : A-Z a-z.
local WIDTHS = {
  std  = "21355552335524154444444444224545455555555355455555555555555353543555555553443555555555555554145",
  sml  = "21355441223534144444444444133433344444444344454444443445434343342443444443343544444444354443134",
  mid  = "42577882557535286666666666246667688887888668788888888888887585684777777776766777777777777765257",
  bold = "33424555555555525555555545545555555455555555555555454455555555555555",
  dbl  = "5482888888888884aaaaaaaa6aaaaaaaaaaaaaaaaaaaaaaaaa6886aaaaaaaaaaaaaa",
}
-- EdgeTX maps XXLSIZE characters from '+' to ':' only.
local XXL_WIDTHS = { 14, 8, 11, 12, 14, 22, 22, 22, 22, 22, 22, 22, 22, 22, 22, 12 }

-- 5x7, ASCII 32..126, one byte per column, bit 0 = top row.
local STD = {
  "0000000000","00005F0000","0007000700","147F147F14","242A7F2A12","2313086462",
  "3649552250","0000030000","001C224100","0041221C00","14083E0814","08083E0808",
  "0050300000","0808080800","0000600000","2010080402",
  "3E41413E","42427F40","62514946","22494936","1C127F10","2F494931","3E494932",
  "01710907","36494936","2649493E",
  "0000360000","0000563600","0814224100","1414141400","0041221408","0201510906",
  "324979413E",
  "7E1111117E","7F49494936","3E41414122","7F4141221C","7F49494941","7F09090901",
  "3E4149497A","7F0808087F","00417F4100","2040413F01","7F08142241","7F40404040",
  "7F020C027F","7F0408107F","3E4141413E","7F09090906","3E4151215E","7F09192946",
  "4649494931","01017F0101","3F4040403F","1F2040201F","3F4038403F","6314081463",
  "0708700807","6151494543",
  "007F414100","0204081020","0041417F00","0402010204","4040404040","0001020400",
  "2054545478","7F48444438","3844444420","384444487F","3854545418","087E090102",
  "0C5252523E","7F08040478","00447D4000","2040443D00","7F10284400","00417F4000",
  "7C04180478","7C08040478","3844444438","7C14141408","081414187C","7C08040408",
  "4854545420","043F444020","3C4040207C","1C2040201C","3C4030403C","4428102844",
  "0C5050503C","4464544C44",
  "0008364100","00007F0000","0041360800","0804081008",
}

-- SMLSIZE, ASCII 32..126, rows top to bottom, 7-row cell, "/" between rows.
local SML = {
  "", "X/X/X/X/./X", "X.X/X.X/X.X", "/.X.X./XXXXX/.X.X./XXXXX/.X.X.",
  "/.XXXX/X.X../.XXX./..X.X/XXXX.", "X..X/...X/..X./.X../X.../X..X",
  ".X../X.X./.X../X.XX/X.X./.X.X", "X/X/X", ".X/X./X./X./X./.X",
  "X./.X/.X/.X/.X/X.", "/X.X/.X./XXX/.X./X.X", "/..X../..X../XXXXX/..X../..X..",
  "////.X/.X/X.", "///XXX", "/////X", "/...X/..X./.X../X...",
  ".XX./X..X/X..X/X..X/X..X/.XX.", ".X./XX./.X./.X./.X./XXX",
  ".XX./X..X/...X/..X./.X../XXXX", "XXX./...X/.XX./...X/...X/XXX.",
  "..X./.XX./X.X./XXXX/..X./..X.", "XXXX/X.../XXX./...X/...X/XXX.",
  ".XX./X.../XXX./X..X/X..X/.XX.", "XXXX/...X/..X./..X./.X../.X..",
  ".XX./X..X/.XX./X..X/X..X/.XX.", ".XX./X..X/X..X/.XXX/...X/.XX.",
  "//X/./X", "/.X/.././.X/.X/X.", "/..X/.X./X../.X./..X", "//XXX/.../XXX",
  "/X../.X./..X/.X./X..", "XX./..X/.X./.X./.../.X.",
  ".XX./X..X/X.XX/X.XX/X.../.XXX",
  ".XX./X..X/X..X/XXXX/X..X/X..X", "XXX./X..X/XXX./X..X/X..X/XXX.",
  ".XX./X..X/X.../X.../X..X/.XX.", "XXX./X..X/X..X/X..X/X..X/XXX.",
  "XXXX/X.../XXX./X.../X.../XXXX", "XXXX/X.../XXX./X.../X.../X...",
  ".XXX/X.../X.XX/X..X/X..X/.XXX", "X..X/X..X/XXXX/X..X/X..X/X..X",
  "XXX/.X./.X./.X./.X./XXX", "...X/...X/...X/...X/X..X/.XX.",
  "X..X/X.X./XX../XX../X.X./X..X", "X.../X.../X.../X.../X.../XXXX",
  "X...X/XX.XX/X.X.X/X...X/X...X/X...X", "X..X/XX.X/XX.X/X.XX/X.XX/X..X",
  ".XX./X..X/X..X/X..X/X..X/.XX.", "XXX./X..X/X..X/XXX./X.../X...",
  ".XX./X..X/X..X/X..X/X.X./.X.X", "XXX./X..X/X..X/XXX./X.X./X..X",
  ".XXX/X.../.XX./...X/...X/XXX.", "XXX/.X./.X./.X./.X./.X.",
  "X..X/X..X/X..X/X..X/X..X/.XX.", "X.X/X.X/X.X/X.X/X.X/.X.",
  "X...X/X...X/X...X/X.X.X/XX.XX/X...X", "X..X/X..X/.XX./.XX./X..X/X..X",
  "X.X/X.X/X.X/.X./.X./.X.", "XXXX/...X/..X./.X../X.../XXXX",
  "XX/X./X./X./X./XX", "/X.../.X../..X./...X", "XX/.X/.X/.X/.X/XX",
  ".X./X.X", "/////XXXX", "X./.X",
  "//.XXX/X..X/X..X/.XXX", "X.../X.../XXX./X..X/X..X/XXX.",
  "//.XX/X../X../.XX", "...X/...X/.XXX/X..X/X..X/.XXX",
  "//.XX./X.XX/XX../.XXX", ".XX/X../XXX/X../X../X..",
  "//.XXX/X..X/.XXX/...X/XXX.", "X.../X.../XXX./X..X/X..X/X..X",
  "X/./X/X/X/X", ".X/../.X/.X/.X/.X/X.", "X../X../X.X/XX./XX./X.X",
  "X./X./X./X./X./.X",
  "//XX.X./X.X.X/X.X.X/X.X.X", "//XXX./X..X/X..X/X..X",
  "//.XX./X..X/X..X/.XX.", "//XXX./X..X/X..X/XXX./X...",
  "//.XXX/X..X/X..X/.XXX/...X", "//X.X/XX./X../X..",
  "//.XXX/XX../..XX/XXX.", ".X./.X./XXX/.X./.X./..X",
  "//X..X/X..X/X..X/.XXX", "//X.X/X.X/X.X/.X.",
  "//X.X.X/X.X.X/X.X.X/.X.X.", "//X..X/.XX./.XX./X..X",
  "//X..X/X..X/.XXX/...X/XXX.", "//XXXX/..X./.X../XXXX",
  ".XX/.X./X../.X./.X./.XX", "X/X/X/X/X/X", "XX./.X./..X/.X./.X./XX.",
  "//.X.X/X.X.",
}

-- A glyph is a list of rows; each row is a list of booleans, 1-based.
local function blank(w, h)
  local g = { w = w, h = h }
  for y = 1, h do g[y] = {} end
  return g
end

local function trim(g)
  local lo, hi
  for y = 1, g.h do
    for x = 1, g.w do
      if g[y][x] then
        lo = math.min(lo or x, x)
        hi = math.max(hi or x, x)
      end
    end
  end
  if not lo then return blank(0, g.h) end
  local t = blank(hi - lo + 1, g.h)
  for y = 1, g.h do
    for x = lo, hi do t[y][x - lo + 1] = g[y][x] end
  end
  return t
end

local function fromColumns(hex)
  local g = blank(#hex // 2, 7)
  for x = 1, g.w do
    local byte = tonumber(hex:sub(x * 2 - 1, x * 2), 16)
    for y = 1, 7 do g[y][x] = byte & (1 << (y - 1)) ~= 0 end
  end
  return trim(g)
end

local function fromRows(text)
  local g = blank(5, 7)
  local y = 1
  for row in (text .. "/"):gmatch("(.-)/") do
    for x = 1, #row do g[y][x] = row:sub(x, x) == "X" end
    y = y + 1
  end
  return trim(g)
end

-- Every source pixel becomes a pw x ph block at (xs[x], ys[y]).
local function stamp(src, xs, ys, pw, ph, h)
  local g = blank(src.w > 0 and xs[src.w] + pw or 0, h)
  for y = 1, src.h do
    for x = 1, src.w do
      if src[y][x] then
        for dy = 1, ph do
          for dx = 1, pw do g[ys[y] + dy][xs[x] + dx] = true end
        end
      end
    end
  end
  return g
end

-- Remove the column that differs least from its neighbour; on a tie, the one
-- nearest the middle, so stems keep their thickness.
local function squeeze(g)
  local best, drop
  for x = 1, g.w - 1 do
    local diff = math.abs(x - g.w / 2) / 100
    for y = 1, g.h do
      if (g[y][x] or false) ~= (g[y][x + 1] or false) then diff = diff + 1 end
    end
    if not best or diff < best then best, drop = diff, x end
  end
  local out = blank(g.w - 1, g.h)
  for y = 1, g.h do
    for x = 1, out.w do out[y][x] = g[y][x < drop and x or x + 1] end
  end
  return out
end

-- Make a glyph exactly as wide as the radio's: centre it if it is narrower,
-- drop near-duplicate columns if it is wider.
local function fit(g, w)
  while g.w > w do g = squeeze(g) end
  local pad = (w - g.w) // 2
  local out = blank(w, g.h)
  for y = 1, g.h do
    for x = 1, g.w do out[y][x + pad] = g[y][x] end
  end
  return out
end

-- MIDSIZE: 5x7 stretched by 1.5 with 2 px strokes, giving 8x11, less the
-- bottom row so the ink sits on rows 1-10 of the cell as on the radio.
local MID_X, MID_Y = { 0, 1, 3, 4, 6 }, { 1, 2, 4, 5, 7, 8, 10 }
local DBL_X, DBL_Y = { 0, 2, 4, 6, 8 }, { 1, 3, 5, 7, 9, 11, 13 }
local XXL_X, XXL_Y = { 0, 5, 10, 15, 20 }, { 2, 7, 12, 17, 22, 27, 32 }

local function reduced(char)
  local c = char:byte()
  if char == " " then return 0 end
  if char == "_" then return 4 end
  if char:match("[,-:]") then return c - 44 + 1 end
  if char:match("%u") then return c - 65 + 16 end
  if char:match("%l") then return c - 97 + 42 end
end
M.reduced = reduced

local function widthAt(set, index)
  return tonumber(set:sub(index + 1, index + 1), 16)
end

-- cell = the EdgeTX fontHeight table; it sets the INVERS box height.
M.std  = { cell = 7,  glyphs = {} }
M.sml  = { cell = 6,  glyphs = {} }
M.mid  = { cell = 12, glyphs = {} }
M.dbl  = { cell = 16, glyphs = {} }
M.xxl  = { cell = 38, glyphs = {} }
M.bold = { cell = 7,  glyphs = {} }

for i = 0, 94 do
  local char = string.char(32 + i)
  local base = fromColumns(STD[i + 1])
  M.std.glyphs[char] = fit(base, widthAt(WIDTHS.std, i))
  M.sml.glyphs[char] = fit(fromRows(SML[i + 1]), widthAt(WIDTHS.sml, i))
  local mid = stamp(base, MID_X, MID_Y, 2, 2, 12)
  mid[12] = {}
  M.mid.glyphs[char] = fit(mid, widthAt(WIDTHS.mid, i))
  local r = reduced(char)
  local double = stamp(base, DBL_X, DBL_Y, 2, 2, 16)
  M.dbl.glyphs[char] = fit(double, r and widthAt(WIDTHS.dbl, r) or double.w)
  if r then
    local smeared = blank(base.w > 0 and base.w + 1 or 0, 7)
    for y = 1, 7 do
      for x = 1, base.w do
        if base[y][x] then smeared[y][x], smeared[y][x + 1] = true, true end
      end
    end
    M.bold.glyphs[char] = fit(smeared, widthAt(WIDTHS.bold, r))
  end
  if char:match("[+-:]") then
    M.xxl.glyphs[char] = fit(stamp(base, XXL_X, XXL_Y, 4, 5, 38),
      XXL_WIDTHS[32 + i - 43 + 1])
  end
end

return M
