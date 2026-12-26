#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Names used before their declaration in a Verilog module (Vivado stops there, iverilog and verilator do not): check_decl_order.py FILES"""
import re, sys
bad = 0
for f in sys.argv[1:]:
    t = open(f).read()
    t = re.sub(r"//[^\n]*", "", t)
    t = re.sub(r"/\*.*?\*/", lambda m: "\n" * m.group(0).count("\n"), t, flags=re.S)
    t = re.sub(r"function.*?endfunction", lambda m: "\n" * m.group(0).count("\n"), t, flags=re.S)
    for m in re.finditer(r"\bmodule\b.*?\bendmodule\b", t, re.S):
        body, base = m.group(0), t.count("\n", 0, m.start()) + 1
        seen = {}
        for d in re.finditer(r"^\s*(?:\([^)\n]*\*\)\s*)?(?:wire|reg|integer|localparam)\b([^;]*);", body, re.M):
            decl, last = d.group(1), None
            while decl != last:
                last, decl = decl, re.sub(r"\{[^{}]*\}|\([^()]*\)", " ", decl)
            decl = re.sub(r"^\s*(?:signed\s*)?(?:integer\s*)?(?:\[[^\]]*\]\s*)?", "", decl)
            depth0 = re.sub(r"\[[^\]]*\]", "", decl)
            for part in depth0.split(","):
                n = re.match(r"\s*([A-Za-z_]\w*)", part)
                if n and n.group(1) not in seen:
                    seen[n.group(1)] = d.start(1)
        for n, pos in seen.items():
            u = re.search(r"(?<![.\w'])" + re.escape(n) + r"\b(?!\s*:)", body)
            if u and u.start() < pos:
                print("%s:%d: %s used, declared at line %d" % (f, base + body.count("\n", 0, u.start()), n, base + body.count("\n", 0, pos)))
                bad += 1
print("check_decl_order: %d found" % bad)
sys.exit(bad != 0)
