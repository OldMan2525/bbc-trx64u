#!/usr/bin/env bash
# The machine as a program (verilator 5): sim/sys/build.sh <output folder> [exact] -> <folder>/Vbbc_machine
# Without 'exact' the 16 MHz pulse comes every clock and the DDR2 side runs on the same clock (four times as fast)
set -euo pipefail
H=$(cd "$(dirname "$0")" && pwd); O=${1:-/tmp/bbc_sys}; F=(); [ "${2:-}" = exact ] || F=(-GSIMFAST=1 -CFLAGS -DFASTSIM)
verilator --cc --exe --build -j 2 -O3 --x-assign fast --x-initial fast --noassert --public-flat-rw -Wno-fatal -Wno-WIDTH -Wno-CASEINCOMPLETE -Wno-lint --top-module bbc_machine \
  -CFLAGS "-O3 -march=native" --Mdir "$O" "${F[@]}" "$H"/../../rtl/bbc_*.v "$H/tb_sys.cpp" 2>&1 | grep -E "%Error|error:" || true
ls -l "$O/Vbbc_machine" | awk '{print $5}'
