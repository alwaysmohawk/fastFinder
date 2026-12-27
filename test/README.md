# Test harness

Runs an EdgeTX tools script for a 128x64 black-and-white radio on the desktop,
under Lua 5.4, and saves its screen as PNG. Needs `lua` and `python3`, nothing
else.

    lua test/demo_scenario.lua      # proves the harness, writes test/out/*.png

| File | What it is |
|---|---|
| `sim.lua` | the simulator |
| `font.lua` | bitmap fonts |
| `fakefc.lua` | fake Betaflight FC answering MSP over CRSF |
| `pbm2png.py` | `pbm2png.py in.pbm out.png [scale]`, default scale 4 |
| `demo_tool.lua`, `demo_scenario.lua` | demo script and the scenario that checks it |

## Writing a scenario

```lua
local sim = dofile("test/sim.lua")
sim.set { TRSS = -87, RQly = 100 }
sim.rssi = 90
sim.load("SCRIPTS/TOOLS/fastFinder.lua")
sim.init()
sim.step(100)                       -- 1 s, 20 run() calls
sim.press(sim.EVT_VIRTUAL_ENTER)    -- one run() call with an event
sim.shot("main")                    -- test/out/main.png
for _, t in ipairs(sim.overflows()) do print(t) end
```

| Call | Effect |
|---|---|
| `sim.load(path)`, `sim.init()` | load the script, call its `init` |
| `sim.step(ticks, event)` | run for `ticks` (10 ms each); returns last value, exited |
| `sim.press(event)` | one `run()` call |
| `sim.set{...}`, `sim.unset("TRSS", ...)` | make sensors exist or vanish |
| `sim.shot(name)` | write `test/out/<name>.png` |
| `sim.text()` | strings drawn in the last frame |
| `sim.texts()` | the same with boxes: `text, x0, y0, x1, y1, clipped, drawnAt` |
| `sim.overflows()` | texts clipped by the screen edge |
| `sim.overlaps()` | pairs of texts whose boxes intersect |
| `sim.pixel(x, y)` | true if dark |
| `sim.textWidth(text, flags)` | width including the trailing 1 px gap |
| `sim.reset()` | everything back to defaults; SD card files stay |
| `sim.wipeSd()` | delete the fake SD card, `test/out/sd/` |

Records: `sim.tones`, `sim.haptics`, `sim.killed`, `sim.warnings`,
`sim.openFiles` (count of unclosed files), `sim.tick`, `sim.frame`.

Check `sim.warnings` at the end of a scenario. It lists things that look fine
here but would not on the radio.

Switches, all cleared by `sim.reset()`:

| Switch | Default | Meaning |
|---|---|---|
| `sim.blinkAlwaysOn` | false | never hide BLINK text |
| `sim.allowFloatCoords` | false | truncate fractional numbers instead of failing |
| `sim.xor` | false | shapes without FORCE or ERASE invert pixels, as on the radio |
| `sim.allGlyphs` | false | draw characters that DBLSIZE lacks |
| `sim.sdFail` | false | `io.open` returns nil |
| `sim.absent` | `{}` | globals to remove, e.g. `sim.absent.killEvents = true` before load |
| `sim.optional` | `{ killEvents = true }` | globals that may be nil without an error |
| `sim.maxInstructions` | 2000000 | limit per call, to catch endless loops |

`sim.fc` switches: `present` (set before load), `silent`, `noise`, `pushBusy`,
`latency`, `pitMode` ("ok", "delayed", "never"), `pitDelay`, and the `vtx`
table. Records: `sim.fc.errors`, `sim.fc.writes`, `sim.fc.requests`.
`sim.reset()` makes a new `sim.fc`, so look it up again afterwards.

## Fonts

Glyph shapes are our own; character widths are measured from the EdgeTX 2.10
font images. Advance is glyph width + 1 and varies by character.

| Size | Digit advance | Letter advance | Space | Ink height | INVERS box height |
|---|---|---|---|---|---|
| SMLSIZE | 5 | 4-6, mostly 5 | 3 | 6, descenders 7 | 8 |
| standard | 5 | 4-6, mostly 6 | 3 | 7 | 9 |
| BOLD | 6 | 5-6 | 4 | 7 | 9 |
| MIDSIZE | 7 | 7-9: capitals 9, lowercase 8 | 5 | 10, starting 1 px below y | 12 |
| DBLSIZE | 9 | 7-11, mostly 11 | 6 | 14, starting 1 px below y | 16 |
| XXLSIZE | 23 | none | none | 35, starting 2 px below y | 38 |

## Differences from the radio

- Shapes without FORCE or ERASE set pixels here. EdgeTX inverts them. The
  harness warns when that would show; `sim.xor = true` copies the radio.
- BLINK has a 1 s cycle here, 1.28 s on the radio.
- `a .. b` with a whole float gives "5.0" here and "5" on the radio.
  `tostring`, `string.format`, `io.write` and `lcd.drawText` are corrected;
  the `..` operator cannot be.
- String methods (`s:format()`) work here. On the radio they depend on a build
  option, so prefer `string.format(s)`.
- The fake FC answers even when `sim.rssi` is 0; set `sim.fc.silent` as well.
