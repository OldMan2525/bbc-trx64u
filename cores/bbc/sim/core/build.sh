#!/usr/bin/env bash
# The whole core as a program (verilator 5): sim/core/build.sh <output folder>; then <folder>/Vbbc_core <folder with the ROMs and a disk> [picture.ppm]
set -euo pipefail
H=$(cd "$(dirname "$0")" && pwd); O=${1:-/tmp/bbc_core}
verilator --cc --exe --build -j 2 -O3 --x-assign fast --x-initial fast --noassert --public-flat-rw -Wno-fatal -Wno-WIDTH -Wno-CASEINCOMPLETE -Wno-lint --top-module bbc_core -GSIMFAST=1 \
  -CFLAGS "-O3 -march=native" --Mdir "$O" "$H"/../../rtl/bbc_*.v "$H"/../../rtl/trx/bbc_*.v "$H/tb_core.cpp" 2>&1 | grep -E "%Error|error:" || true
