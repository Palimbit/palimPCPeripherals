#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
"""Self-check of palim_slow_engine and its assembler with Icarus Verilog.

    python tools/test_slow_engine.py --output DIRECTORY [--iverilog iverilog] [--vvp vvp]

Assembles sim/slow_engine_test.asm with and without --fold and runs both on
the engine; then changes the engine in one place at a time, and each change
has to fail the check. Functional simulation only.
"""
import argparse
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
RTL = ROOT / 'rtl/engine/palim_slow_engine.sv'
MUTANTS = [
    ('carry', "+{8'b0,instruction[11]}", "+9'd0"),
    ('not-a', "a&~ram_rdata", "a&ram_rdata"),
    ('link', "link<=next", "link<=pc"),
    ('page', "{m[1:0],x}", "{2'b00,x}"),
    ('pair', "same==instruction[18]", "same!=instruction[18]"),
    ('pair-load', "if(execute&&pair&&!test)a<=ram_rdata;", ""),
    ('zero', "z<=sum[7:0]==0", "z<=sum[6:0]==0"),
    ('jump-x', "{instruction[17:15],x}", "{instruction[17:15],8'h00}"),
    ('choice', "choice[x[2:0]]", "choice[0]"),
]


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('--output', type=Path, required=True)
    ap.add_argument('--iverilog', default='iverilog')
    ap.add_argument('--vvp', default='vvp')
    a = ap.parse_args()
    out = a.output.resolve()
    out.mkdir(parents=True, exist_ok=True)

    def run(name, rtl, fold):
        p, d, v = out / (name + '_program.sv'), out / (name + '_data.sv'), out / (name + '.vvp')
        subprocess.run([sys.executable, str(ROOT / 'tools/slow_asm.py'), str(ROOT / 'sim/slow_engine_test.asm'), '--program', str(p),
                        '--program-module', 'slow_engine_test_program', '--data', str(d), '--data-module', 'slow_engine_test_data',
                        *(['--fold'] if fold else [])], check=True, stdout=subprocess.DEVNULL)
        subprocess.run([a.iverilog, '-g2012', '-o', str(v), str(ROOT / 'sim/slow_engine_tb.sv'), str(rtl), str(p), str(d)], check=True)
        return subprocess.run([a.vvp, '-n', str(v)], capture_output=True, text=True).stdout

    for name, fold in (('plain', False), ('fold', True)):
        text = run(name, RTL, fold)
        assert 'PASS' in text, (name, text)
        print(name, text.splitlines()[0])
    source = RTL.read_text(encoding='utf-8')
    for name, old, new in MUTANTS:
        assert source.count(old) == 1, name
        m = out / ('mutant_' + name + '.sv')
        m.write_text(source.replace(old, new), encoding='utf-8')
        assert 'PASS' not in run('mutant_' + name, m, True), 'mutant not rejected: ' + name
    print('PASS: %d mutants rejected' % len(MUTANTS))


if __name__ == '__main__':
    main()
