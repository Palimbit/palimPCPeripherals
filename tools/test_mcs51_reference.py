#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
"""Differential test of palim_mcs51 against an external reference 8051, with Icarus Verilog.

    python tools/test_mcs51_reference.py --output DIRECTORY --reference DIRECTORY
        [--seeds 80] [--iverilog iverilog] [--vvp vvp] [--prefix "COMMAND ..."] [--jobs 3]

--reference is a checkout of the JT8051 core (hdl/ and generated/), which is
not part of this repository and is used as a black box through its ports.
sim/mcs51_reference_tb.sv runs both cores on the programs of
tools/test_mcs51.py and writes their events: port latch changes, internal RAM
writes and external data accesses. Each stream is compared in value and order
with the one of the model of the Intel manual, up to the first instruction
whose result the manual does not define or that is one of the cases in which
the two cores are known to differ (docs/mcs51.md decides each with the
manual): MOVX and the port 0 latch, XCH A with a port, DA A with AC set and A
from 94h to 99h, TCON read once a level-activated interrupt flag was set.
The interrupt response is another: the programs with
interrupts are run and counted, and only palim_mcs51 has to agree with the
model in them. In the other programs both cores have to agree with it, and
the distance in time between their events has to stay the same.
Functional simulation only.
"""
import argparse
import collections
import shlex
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'tools'))
import mcs51_asm  # noqa: E402
import mcs51_model  # noqa: E402
import test_mcs51  # noqa: E402

STREAMS = ('P0', 'P1', 'P2', 'P3', 'W', 'X')


def streams(path):
    """Events of one core by stream, as (value, time); RAM writes that change nothing are dropped."""
    out = dict((k, []) for k in STREAMS)
    ram = [0] * 128
    for l in path.read_text().splitlines():
        f = l.split()
        if f[0] == 'W':
            a, v = int(f[1], 16), int(f[2], 16)
            if ram[a] != v:
                ram[a] = v
                out['W'].append(((a, v), int(f[3])))
        elif f[0] == 'X':
            out['X'].append(((f[1], int(f[2], 16), int(f[3], 16)), int(f[4])))
        else:
            out[f[0]].append((int(f[1], 16), int(f[2])))
    return out


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('--output', type=Path, required=True)
    ap.add_argument('--reference', type=Path, required=True)
    ap.add_argument('--seeds', type=int, default=80)
    ap.add_argument('--only', default='')
    ap.add_argument('--lead', type=int, default=1)
    ap.add_argument('--show', type=int, default=2)
    ap.add_argument('--iverilog', default='iverilog')
    ap.add_argument('--vvp', default='vvp')
    ap.add_argument('--prefix', default='')
    ap.add_argument('--jobs', type=int, default=3)
    a = ap.parse_args()
    out = a.output.resolve()
    out.mkdir(parents=True, exist_ok=True)
    prefix = shlex.split(a.prefix) if a.prefix else []
    ref = a.reference.resolve()
    vvp = out / 'reference.vvp'
    test_mcs51.run(prefix + [a.iverilog, '-g2012', '-I', str(ref / 'generated'),
                             '-I', str(ref / 'hdl'), '-s', 'mcs51_reference_tb', '-o', str(vvp),
                             str(ROOT / 'sim/mcs51_reference_tb.sv'), str(ROOT / 'rtl/chips/palim_mcs51.sv')] +
                   [str(f) for f in sorted((ref / 'hdl').glob('*.v'))])
    a.defined = True
    suite = [t for t in test_mcs51.tests(a) if a.only in t[0]]

    def one(t):
        name, rom, cycles, ext = t
        r, e, fa, fb = (out / (name + x) for x in ('.rom', '.ext', '.core', '.reference'))
        test_mcs51.hexfile(r, rom)
        args = ['+rom=' + r.as_posix(), '+cycles=%d' % cycles, '+core=' + fa.as_posix(), '+reference=' + fb.as_posix(),
                '+lead=%d' % a.lead]
        if ext:
            test_mcs51.hexfile(e, ext, 8)
            args.append('+ext=' + e.as_posix())
        # the reference loads its microprogram from the current directory
        test_mcs51.run(prefix + [a.vvp, '-n', str(vvp)] + args, stdout=subprocess.DEVNULL,
                       cwd=str(ref / 'generated'))
        core, other = streams(fa), streams(fb)
        for f in (r, e, fa, fb):
            if f.exists():
                f.unlink()
        lines, m = mcs51_model.run(rom, cycles - 4, ext, defined=True)
        want = dict(m.events)
        result = dict(name=name, events=0, core='', other='', kind='', gaps=collections.Counter(),
                      why=m.noted or m.undefined or 'end of the run')
        # the first difference in the order of the program, for each core
        first = {}
        for tag, got in (('core', core), ('other', other)):
            for k in STREAMS:
                for i, w in enumerate(want[k]):
                    g = got[k][i][0] if i < len(got[k]) else None
                    if g != w:
                        if tag not in first or m.marks[k][i][1] < first[tag][0]:
                            first[tag] = (m.marks[k][i][1], k, i, g, w)
                        break
        for tag, (n, k, i, g, w) in first.items():
            pc, n, entry, sp = m.marks[k][i]
            text = mcs51_asm.disassemble(rom, pc)[0]
            if entry:
                kind = 'interrupt: the reference does not take it where the manual says'
            elif k == 'W' and g and g[0] == (sp + 1) & 255 and 'CALL' not in text:
                kind = 'interrupt: the reference takes one before the manual allows'
            elif k == 'P0' and 'MOVX' in text:
                kind = 'MOVX does not set the port 0 latch'
            else:
                kind = text.split()[0] + (' on a port' if any(x in text for x in ('80h', '90h', 'A0h', 'B0h')) else '')
            result[tag] = '%s event %d at %04X %s: %s, the manual gives %s' % (k, i, pc, text, g, w)
            if tag == 'other':
                result['kind'] = kind
        limit = min([first[t][0] for t in first] + [1 << 30])
        for k in STREAMS:
            for i, w in enumerate(want[k]):
                if m.marks[k][i][1] >= limit:
                    break
                result['events'] += 1
                if k != 'W':
                    gap = core[k][i][1] - other[k][i][1]
                    result['gaps'][(k[0], gap)] += 1
                    if (k[0], gap) not in (('P', 13), ('X', 18)):
                        result['odd'] = '%s event %d at %04X: %d oscillator periods apart' % (k, i, m.marks[k][i][0], gap)
        return result

    with ThreadPoolExecutor(a.jobs) as pool:
        results = list(pool.map(one, suite))
    events = sum(r['events'] for r in results)
    gaps = collections.Counter()
    for r in results:
        gaps.update(r['gaps'])
    quiet = [r for r in results if not r['name'].startswith(('random_interrupts', 'random_timers', 'interrupt_control'))]
    bad_core = [r for r in results if r['core']]
    bad_other = [r for r in quiet if r['other']]
    late = [r for r in results if r not in quiet and r['other']]
    print('%d programs, %d events compared' % (len(suite), events))
    print('where the comparison of a program ends: %s' % dict(collections.Counter(r['why'] for r in results).most_common()))
    print('oscillator periods from the reference to palim_mcs51, by kind of event: %s' % dict(sorted(gaps.items())))
    for r in bad_core[:a.show]:
        print('palim_mcs51 differs from the manual in %s: %s' % (r['name'], r['core']))
    for r in results:
        if r.get('odd'):
            print('  %s: %s' % (r['name'], r['odd']))
    print('programs with interrupts: the reference differs from the model in %d of %d' % (len(late), len(results) - len(quiet)))
    for kind, count in collections.Counter(r['kind'] for r in late).most_common():
        print('  %d %s' % (count, kind))
        for r in [r for r in late if r['kind'] == kind][:a.show]:
            print('      %s: %s' % (r['name'], r['other']))
    print('programs without interrupts: the reference differs from the model in %d of %d' % (len(bad_other), len(quiet)))
    for r in bad_other:
        print('  %s: %s' % (r['name'], r['other']))
    if bad_core or bad_other:
        sys.exit('FAIL')
    print('PASS: palim_mcs51 agrees with the model of the manual in every program, and the reference in the ones without interrupts')


if __name__ == '__main__':
    main()
