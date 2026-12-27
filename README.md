<p align="center"><img src="docs/img/banner.svg" alt="fastFinder: find a downed quad by its radio signal. A fastAF industries project." width="100%"></p>

**fastFinder** is an EdgeTX tool that helps you walk to a downed FPV quad using its ExpressLRS signal.
It runs on the radio, shows how strongly the radio hears the quad, and gives you three ways to turn that
into a direction: a live reading with a peak, a mark you can compare against, and a sweep that finds the
strongest heading. It can also turn the quad's VTX down while you search, and it logs the search to the SD card.

Written for the RadioMaster Pocket (128 x 64 black-and-white screen). One Lua file, MIT licence.

<p align="center">
  <img src="docs/img/main.png" alt="Search screen: signal in dBm, peak, signal bar and ten-second trend" width="384">
  <img src="docs/img/facing.png" alt="Sweep result screen reading FACING IT" width="384">
</p>

**Project page:** [fastfinder.fastaf.ca](https://fastfinder.fastaf.ca)

> [!NOTE]
> **Status: v0.3, confirmed on real hardware.** The search screen, the sweep, the VTX turn-down and the vibration
> pulse have been used on a RadioMaster Pocket with a 2.5" quad (ExpressLRS, Betaflight, analog SmartAudio VTX).
> The found screen and continuous vibration at -30 dBm are new in v0.3 and, like the SD card log, have only been
> tested in simulation so far.
> Please [open an issue](../../issues) with what you find.

## Highlights

- **A number, not a guess.** Live signal in dBm, the best reading so far, and a click track that speeds up as you close in.
- **Mark and compare.** Press the roller to mark where you stand; the screen then shows the change since the mark.
- **Direction sweep.** Turn one slow circle with the radio at your chest. fastFinder records the signal and tells you when you face the strongest heading again.
- **Ten-second trend.** Closer, farther or steady, from a three-second average, so it does not chase every flicker.
- **Last heard.** When the link drops, the last reading, its age and the best reading stay on screen.
- **VTX down while you search.** Pit mode, or lowest power if the VTX will not pit, through Betaflight. Restored when you quit.
- **SD card log.** One CSV line a second: time, signal, link quality, quad battery, mark and VTX state.
- **Found tune.** A short jingle when the signal reaches a set strength (default -25 dBm), after which the tool goes quiet and waits for ENT to exit. Adjustable in the menu and remembered.
- **Vibration.** A slow pulse that quickens with the signal (every 4 s when weak, about twice a second when strong) and becomes continuous at -30 dBm and stronger, plus a buzz on mark, FACING IT and the found tune, on radios with a motor. Independent of *Sound: off*.
- **Quad battery and search timer** on the search screen.

## Screens

| | | |
|:-:|:-:|:-:|
| <img src="docs/img/mark.png" width="256" alt="Search screen showing plus four against the mark"><br>Mark: stronger than where you marked | <img src="docs/img/sweep.png" width="256" alt="Sweep screen with a chart of signal against time"><br>Sweep: signal recorded as you turn | <img src="docs/img/seek.png" width="256" alt="Sweep result screen showing nine decibels off the best heading"><br>Sweep result: how far off the best heading |
| <img src="docs/img/nolink.png" width="256" alt="No link screen with last reading and its age"><br>Link lost: what you had, and when | <img src="docs/img/menu.png" width="256" alt="Menu with sweep, VTX, sound, log and clear"><br>Menu: hold the roller | <img src="docs/img/vtx.png" width="256" alt="Search screen with VTX OFF in the header"><br>VTX off: state stays in the header |

Screenshots come from the test harness in [`test/`](test/), which draws with fonts measured from EdgeTX 2.10.

## Requirements

| | |
|---|---|
| Radio | A black-and-white EdgeTX radio with a 128 x 64 screen. Written for the RadioMaster Pocket on EdgeTX 2.10. Other radios with that screen (Boxer, Zorro, GX12 and similar) should work but are untested. |
| Link | ExpressLRS with telemetry on. |
| Sensors | `TRSS` discovered on the model (see Install). Falls back to `1RSS` / `2RSS`. |
| VTX control (optional) | Betaflight, and a VTX it controls over SmartAudio or Tramp. Digital systems that Betaflight cannot set (for example Walksnail) are reported as "No VTX control on quad"; everything else still works. |

## Install

1. Download `fastFinder.lua` from the [latest release](../../releases/latest), or take [`SCRIPTS/TOOLS/fastFinder.lua`](SCRIPTS/TOOLS/fastFinder.lua) from this repository.
2. Connect the radio by USB as storage, or take out the SD card, and copy the file into `SCRIPTS/TOOLS/`.
3. With the quad powered and bound, open the model's **Telemetry** page and choose **Discover new sensors**. This is needed once per model.
4. Press **SYS**, open **Tools**, and start **fastFinder**.

## Using it

| Key | Action |
|---|---|
| **ENT** (press the roller) | Mark this spot |
| **Hold ENT** | Open the menu |
| **Roller** | Move in the menu |
| **RTN** (tap) | Back, or quit from the search screen |

Tap RTN to quit; do not hold it. A held RTN makes EdgeTX close the tool at once, which leaves fastFinder a single
attempt at restoring the VTX and no chance to confirm it.

Menu: *Sweep for direction*, *VTX: turn down / restore*, *Sound: on / off*, *Found tune*, *Log to SD: on / off*, *Clear peak and mark*.

*Found tune* sets the signal strength at which fastFinder plays its jingle and ends the search. Press ENT on it to step
through -20, -25, -30, -35, -40, -50 dBm and off. After the jingle the tool goes quiet (no clicks, no vibration) and
shows FOUND with *Press ENT to exit*; exiting restores the VTX if it was turned down. Start the tool again to search
again. With the setting off, the search never ends by itself. The choice is kept in `SCRIPTS/TOOLS/fastFinder.cfg`. A small quad with a weak receiver antenna
may need a lower setting such as -40.

### A search, step by step

1. **Go to where you last had video or control** and start fastFinder. If it shows NO LINK, walk toward where the quad went down until the reading appears.
2. **Turn the VTX down** from the menu if the quad has an analog VTX. A VTX with no airflow gets hot.
3. **Sweep.** Hold the radio against your chest and turn one slow full circle, about 20 seconds. Press ENT. Turn back until the screen reads FACING IT. That is the direction to walk. If the screen says there is no clear direction, move ten metres and sweep again. Once you have walked closer the screen reads CLOSER NOW, because the sweep is out of date: sweep again from there.
4. **Mark, walk, compare.** Press ENT to mark, walk 20 to 30 steps, and read the change. Positive means closer. If it goes negative, go back to the mark and try another heading.
5. **Repeat** the sweep whenever you are unsure. Close in, the reading climbs quickly and the clicks run together. When it reaches the found-tune strength, the jingle plays and the tool goes quiet: look down, then press ENT to exit.

The bar has two ticks: the one above is the peak so far, the one below is your mark.

### Reading the numbers

- Signal is in dBm and is negative. **Closer to zero is stronger**: -60 is much stronger than -90.
- Doubling the distance costs roughly 6 dB in open ground. A change of 2 or 3 dB at one spot is usually just fading.
- Trees, wet grass and the quad lying on its antenna all cost signal. The reading tells you about change, not distance.

## How it works

An ExpressLRS receiver keeps sending telemetry while the quad has power, at a fixed strength. The radio reports how
strongly it hears that telemetry as the `TRSS` sensor, so `TRSS` rises as you get closer. The reading in the other
direction (`1RSS`, the radio as heard by the quad) changes with Dynamic Power, so fastFinder only uses it when `TRSS`
is missing, and never switches source during a search.

Readings are smoothed twice: over about 0.7 s for the display and clicks, and over about 3 s for the mark and the
trend. A dropout shorter than 3 s keeps both averages; a longer one starts them again.

The sweep works because your body blocks 2.4 GHz well. With the radio at your chest, the signal is strongest when
you face the quad. fastFinder asks for at least 4 dB between the strongest and weakest heading before it will call
a direction.

### VTX control

fastFinder talks to Betaflight with MSP over the CRSF telemetry link, the same route the Betaflight Lua scripts use.
It reads the VTX settings, asks for pit mode, then checks the live status several times, because VTX protocols apply
pit mode a moment after Betaflight accepts it. If pit mode never shows, it sets the lowest power level instead.

- **Nothing is saved on the quad.** The change is in memory only. Quitting fastFinder restores it, and so does a battery cycle.
- **Restoring is checked.** After the quad accepts the restore, fastFinder reads the VTX status back and sends it again if pit mode is still on. Betaflight ignores a "pit off" that arrives before the VTX has reported pit on, so one acknowledgement is not enough.
- If the VTX was already in pit mode when you chose *turn down*, quitting still turns pit mode off.
- If the quad does not answer when you quit, fastFinder says the VTX is still down instead of quitting quietly.
- If a reply is lost after a change was sent, the VTX is reported as down, so that restoring stays available.

### Log

`/LOGS/fastfinder.csv` on the SD card, appended to on every run:

```csv
date,time,t,src,rssi,lq,batt,mark,vtx
2026-12-27,14:02:11,37,TRSS,-84.2,95,7.4,-88.0,pit
```

`t` is seconds since fastFinder started. `rssi` is empty while there is no link.

## Repository map

| Path | What it is |
|---|---|
| `SCRIPTS/TOOLS/fastFinder.lua` | The file the radio loads. Built, do not edit by hand. |
| `parts/` | The source: `head.lua`, `vtx.lua` (MSP and VTX control), `log.lua`, `core.lua` (signal, screens, keys). |
| `build.sh` | Joins `parts/` into the one file and syntax-checks it. |
| `test/` | Radio simulator, fake flight controller, and the tests. See [`test/README.md`](test/README.md). |
| `docs/` | The project page at fastfinder.fastaf.ca. |

## Development

Needs `lua` (5.4) and `python3`. Nothing else.

```sh
./build.sh                 # parts/ -> SCRIPTS/TOOLS/fastFinder.lua
lua test/test_parts.lua    # VTX control and log, against a mock flight controller
lua test/scenario.lua      # a whole search in the simulator; writes screenshots to test/out/
```

The radio runs Lua 5.2 with little memory. The source avoids the `table` library, string methods and 5.3+ operators,
and the simulator rejects them.

## Known gaps

- Tested on one radio and one quad (see Status). Other radios, receivers and VTXs are unconfirmed.
- Vibration needs a radio with a motor. On a radio without one nothing happens.
- Black-and-white 128 x 64 only. No colour-screen layout.
- The sweep needs you to turn at a steady pace; it has no compass and cannot tell you a bearing in degrees.
- No GPS support. If your quad has GPS, its last position is a better starting point than any signal reading.
- VTX control is written against Betaflight's MSP as of 2025.12. INAV and other firmware are untested.

## Credits

- [EdgeTX](https://edgetx.org), for the radio firmware and its Lua API.
- [Betaflight](https://betaflight.com), whose MSP-over-CRSF protocol the VTX control implements.
- [ExpressLRS](https://www.expresslrs.org), for the link and its telemetry sensors.

## Licence

[MIT](LICENSE). Copyright 2026 fastAF industries.

fastFinder is a [fastAF industries](https://fastaf.ca) project.
