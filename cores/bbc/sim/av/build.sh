#!/usr/bin/env bash
# The A/V port's scan-out of a frame of sim/core: AVDUMP=<prefix> Vbbc_core <ROM folder> writes <prefix>_<mode>.av; then sim/av/build.sh <folder> <av_port.v of the tree>;
# <folder>/Vav_rgb <file.av> <out.ppm> <50|60> [plain]: the picture a television gets (plain: with the map off, the host's even fit)
set -euo pipefail
H=$(cd "$(dirname "$0")" && pwd)
verilator --cc --exe --build -O3 -Wno-fatal -Wno-WIDTH -Wno-lint --top-module av_rgb -GPORT=0 --Mdir "$1" "$H/../../mono/host/av_rgb.v" "$2" "$H/tb_av.cpp" 2>&1 | grep -E "%Error|error:" || true
