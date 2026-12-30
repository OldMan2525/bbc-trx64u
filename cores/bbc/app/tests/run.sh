#!/usr/bin/env bash
# The app's code on the PC: app/tests/run.sh <unpacked SDK package 0.10.0>
set -euo pipefail
D=$(cd "$(dirname "$0")" && pwd); S=${1:?the unpacked SDK package}; O=${TMPDIR:-/tmp}/bbc-app-test; mkdir -p "$O"
python3 -I - "$D/../gateware.toml" > "$O/drvtab.h" <<'P'
import sys, tomllib
for b in tomllib.load(open(sys.argv[1], "rb"))["block"]:
    print("#define DRV_%s_ADDR 0x%08Xu" % (b["name"], b["address"]))
    for p in b.get("property", []): print("#define DRV_%s_%s_ADDR 0x%08Xu" % (b["name"], p["name"], b["address"] + p["offset"]))
P
g++ -std=gnu++20 -Wall -Wno-unused-function -fsanitize=address,undefined -I"$O" -I"$S/include" -o "$O/t" "$D/test_bbc.cc"
"$O/t"
g++ -std=gnu++20 -Wall -Wno-unused-function -fsanitize=address,undefined -I"$S/include" -o "$O/r" "$D/test_rommsg.cc"
"$O/r"
