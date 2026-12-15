#!/usr/bin/env python3
"""Verilator-only source rewrite for sim/run_verilator.sh. Upstream (S32X_MiSTer) files lose their
translate_off regions, as in Vivado. An unpacked net array declared with an
assignment pattern (wire [7:0] x[4] = '{a, b, c, d};), which Questa accepts and Verilator 5.032
does not parse, becomes a declaration plus one continuous assign per element. The meaning is the
same. Usage: vl_netinit.py <in> <out>"""
import re, sys

def split_top(s):
    out, depth, cur = [], 0, ''
    for ch in s:
        if ch in '({[':
            depth += 1
        elif ch in ')}]':
            depth -= 1
        if ch == ',' and depth == 0:
            out.append(cur.strip()); cur = ''
        else:
            cur += ch
    if cur.strip():
        out.append(cur.strip())
    return out

pat = re.compile(r"^([ \t]*)wire\b([^;=\n]*?)\b(\w+)\s*\[\s*(\d+)\s*\]\s*=\s*'\{(.*?)\}\s*;", re.M | re.S)

def rew(m):
    ind, typ, name, n, body = m.groups()
    elems = split_top(body)
    if len(elems) != int(n):
        return m.group(0)
    lines = [f"{ind}wire{typ} {name}[{n}];"]
    lines += [f"{ind}assign {name}[{i}] = {e};" for i, e in enumerate(elems)]
    return ' '.join(lines)  # keep the line count: everything on the declaration's first line
src = open(sys.argv[1], errors='replace').read()
if 'S32X_MiSTer' in sys.argv[1]:
    # Upstream sources are read as Vivado reads them: translate_off regions dropped (e.g. the
    # tri0/tri1 redeclarations of megafunction wrapper inputs, which Verilator rejects).
    src = re.sub(r'//\s*(synopsys|synthesis|pragma)\s+translate_off.*?//\s*(synopsys|synthesis|pragma)\s+translate_on[^\n]*',
                 lambda m: '\n' * m.group(0).count('\n'), src, flags=re.S)
out = pat.sub(lambda m: rew(m) + '\n' * m.group(0).count('\n'), src)
open(sys.argv[2], 'w').write(out)
