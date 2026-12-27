# CLAUDE.md — fastFinder

A fastAF industries open-source project: an EdgeTX Lua tool that finds a downed
FPV quad by its ExpressLRS signal. Public repo `alwaysmohawk/fastFinder`, MIT.
Project page: https://fastfinder.fastaf.ca (GitHub Pages from `docs/`).
Started 27 Dec 2026.

## Layout

| Path | Notes |
|---|---|
| `parts/` | **The source.** `head.lua`, `vtx.lua`, `log.lua`, `core.lua`. Edit these. |
| `SCRIPTS/TOOLS/fastFinder.lua` | Built by `./build.sh`. Never edit by hand; rebuild and commit it with the parts. |
| `test/` | `sim.lua` (radio simulator), `fakefc.lua` (fake Betaflight), `scenario.lua`, `test_parts.lua`. |
| `docs/` | Project page (`index.html`, self-contained), screenshots in `docs/img/`, `CNAME`. |

After any change: `./build.sh && lua test/test_parts.lua && lua test/scenario.lua`.
If a screen changed, copy the new PNGs from `test/out/` to `docs/img/`
(main, mark, sweep, seek, facing, nolink, menu, vtx, found).

## Rules

- Target is the RadioMaster Pocket: 128x64 B&W, EdgeTX 2.10, Lua 5.2, little RAM.
  No `table` library, no string methods (`s:format()`), no 5.3+ operators.
  DBLSIZE has no `+ % ? ! ( )`; BOLD only at standard size; pass `SOLID, FORCE` to `drawLine`.
- Screen text: plain wording, no jokes. Small-font lines stay within about 25 characters.
- fastFinder is original code. Do not copy from other finder scripts, whatever their licence.
- Write "fastAF industries" exactly like that. The page follows the fastaf.ca design system
  (dark ground, cyan for actions only, Host Grotesk and JetBrains Mono).
- EdgeTX facts the simulator cannot show: the ENTER release always follows a long press
  (scripts cannot suppress it); a held RTN closes the tool after one more `run()`; Betaflight
  ignores a pit request equal to the VTX's currently reported status.
- Be honest about status in the README and on the page: say what has and has not been
  tested on real hardware.

## Status

v0.3 (27 Dec 2026). Alexander confirmed on the Pocket with Zippy (analog SmartAudio VTX):
search screen, sweep, VTX turn-down. Vibration spacing confirmed on the Pocket (v0.2.1). Simulation only so far: found tune and found screen (v0.3), continuous vibration at -30 dBm, SD log.
Tree (Walksnail) untested; should report "No VTX control on quad".
