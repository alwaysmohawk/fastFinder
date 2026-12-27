#!/bin/sh
# Joins parts/ into the one file the radio loads, then syntax-checks it.
set -e
cd "$(dirname "$0")"
out=SCRIPTS/TOOLS/fastFinder.lua
{
  cat parts/head.lua
  printf -- '-- ---------- VTX control (Betaflight MSP over CRSF) ----------\n'
  cat parts/vtx.lua
  printf -- '\n-- ---------- SD card log ----------\n'
  cat parts/log.lua
  printf '\n'
  cat parts/core.lua
} > "$out"
luac -p "$out"
echo "built $out ($(wc -c < "$out" | tr -d ' ') bytes, $(wc -l < "$out" | tr -d ' ') lines)"
