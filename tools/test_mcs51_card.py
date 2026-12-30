#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
"""palim_mcs51 against an external reference 8051 on the firmware of a sound card DSP.

    python tools/test_mcs51_card.py --output DIRECTORY --reference DIRECTORY --bridge FILE
        --firmware IMAGE [--pro2] [--iverilog iverilog] [--vvp vvp] [--prefix "COMMAND ..."]

--reference is a checkout of the JT8051 core, --bridge the file sb_card_bridge.sv
of palimSoundBlasterPro2, --firmware a 4096-byte image of the DSP program
(binary, or one hexadecimal byte a line). None of them belongs to this
repository and the firmware is never copied into it. sim/mcs51_card_tb.sv
runs both cores behind their own host mailbox through the same sequences of
DSP commands: reset, version, identification, test register, speaker, direct
DAC and ADC, interrupt request, time constant, single-cycle, automatic,
paused and high-speed DMA playback, ADPCM playback and MIDI in and out.
The script goes on when the card answers or asks for an interrupt, not after
a fixed time, so that a small difference in speed changes no count. What
each host saw has to be the same in value and order: bytes read, DAC levels,
mute, DMA bytes taken, interrupts and the MIDI output line. The largest
distance in time between the two is printed. Functional
simulation only.
"""
import argparse
import shlex
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'tools'))
import test_mcs51  # noqa: E402


def W(v):
    return [1 << 28 | v]


def R(n=1):
    return [2 << 28] * n


def wait(us):
    return [3 << 28 | us]


def port(offset, v):
    return [4 << 28 | offset << 8 | v]


def irqs(n):
    return [7 << 28 | n]


def reset():
    return port(6, 1) + wait(100) + port(6, 0) + R()


def cmd(*b):
    return sum((W(x) for x in b), [])


SCRIPTS = {
    'identity': reset() + cmd(0xE1) + R(2) + cmd(0xE0, 0x55) + R() + cmd(0xE0, 0xA7) + R() + cmd(0xE4, 0x3C, 0xE8) + R()
    + cmd(0xD1) + wait(200) + cmd(0xD8) + R() + cmd(0xD3) + wait(200) + cmd(0xD8) + R() + cmd(0xF2) + wait(600)
    + reset() + cmd(0xE1) + R(2),
    'direct': reset() + cmd(0xD1) + sum((cmd(0x10, v) + wait(60) for v in (0x00, 0x40, 0x80, 0xC1, 0xFF, 0x7E, 0x01)), [])
    + [5 << 28 | 0x9C] + cmd(0x20) + R() + [5 << 28 | 0x21] + cmd(0x20) + R() + cmd(0xD3) + wait(100),
    'single': reset() + cmd(0xD1, 0x40, 0xD3, 0x14, 0x1F, 0x00) + wait(2500) + cmd(0x40, 0xA5, 0x14, 0x07, 0x00) + wait(1500)
    + cmd(0x14, 0x00, 0x00) + wait(600),
    'auto': reset() + cmd(0xD1, 0x40, 0xD3, 0x48, 0x0F, 0x00, 0x1C) + irqs(2) + cmd(0xD0) + wait(400) + cmd(0xD4)
    + irqs(4) + cmd(0xDA) + irqs(5) + wait(1500) + cmd(0xE1) + R(2),
    'highspeed': reset() + cmd(0xD1, 0x40, 0xEA, 0x48, 0x1F, 0x00, 0x91) + irqs(1) + wait(300) + cmd(0x48, 0x0B, 0x00, 0x90)
    + irqs(4) + reset() + cmd(0xE1) + R(2),
    'adpcm': reset() + cmd(0xD1, 0x40, 0xD3, 0x17, 0x0B, 0x00) + wait(3500) + cmd(0x75, 0x07, 0x00) + wait(3500)
    + cmd(0x77, 0x07, 0x00) + wait(3000) + cmd(0x16, 0x05, 0x00) + wait(3000),
    'record': reset() + [5 << 28 | 0x6B] + cmd(0x40, 0xD3, 0x24, 0x07, 0x00) + wait(2500) + cmd(0x80, 0x20, 0x00) + wait(2500),
    'midi': reset() + cmd(0x38, 0x90, 0x38, 0x3C, 0x38, 0x7F) + wait(1500) + cmd(0x30) + wait(300) + [6 << 28 | 0x45]
    + R() + cmd(0x31) + wait(300) + [6 << 28 | 0xB2] + wait(1200) + R() + reset() + cmd(0x35) + wait(200)
    + cmd(0x55) + wait(600) + [6 << 28 | 0x99] + wait(900) + R() + reset(),
}


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('--output', type=Path, required=True)
    ap.add_argument('--reference', type=Path, required=True)
    ap.add_argument('--bridge', type=Path, required=True)
    ap.add_argument('--firmware', type=Path, required=True)
    ap.add_argument('--pro2', action='store_true')
    ap.add_argument('--only', default='')
    ap.add_argument('--show', type=int, default=6)
    ap.add_argument('--iverilog', default='iverilog')
    ap.add_argument('--vvp', default='vvp')
    ap.add_argument('--prefix', default='')
    a = ap.parse_args()
    out = a.output.resolve()
    out.mkdir(parents=True, exist_ok=True)
    prefix = shlex.split(a.prefix) if a.prefix else []
    ref = a.reference.resolve()
    data = a.firmware.read_bytes()
    if len(data) != 4096:
        data = bytes(int(x, 16) for x in data.split())
    assert len(data) == 4096, 'the firmware image is 4096 bytes'
    tag = 'pro2' if a.pro2 else 'plain'
    rom = out / ('card_%s.rom' % tag)
    rom.write_text(''.join('%02X\n' % b for b in data))
    vvp = out / 'card.vvp'
    test_mcs51.run(prefix + [a.iverilog, '-g2012', '-I', str(ref / 'generated'), '-I', str(ref / 'hdl'), '-s', 'mcs51_card_tb',
                             '-o', str(vvp), str(ROOT / 'sim/mcs51_card_tb.sv'), str(ROOT / 'rtl/chips/palim_mcs51.sv'),
                             str(a.bridge.resolve())] + [str(f) for f in sorted((ref / 'hdl').glob('*.v'))])
    bad, total, skew = 0, 0, 0
    try:
        for name, script in SCRIPTS.items():
            if a.only not in name:
                continue
            s, fa, fb = (out / ('card_%s_%s%s' % (tag, name, x)) for x in ('.script', '.core', '.reference'))
            s.write_text(''.join('%08X\n' % w for w in script + [0]))
            test_mcs51.run(prefix + [a.vvp, '-n', str(vvp), '+rom=' + rom.as_posix(), '+script=' + s.as_posix(),
                                     '+core=' + fa.as_posix(), '+reference=' + fb.as_posix(), '+pro2=%d' % a.pro2],
                           stdout=subprocess.DEVNULL, cwd=str(ref / 'generated'))
            core = [l.split() for l in fa.read_text().splitlines()]
            other = [l.split() for l in fb.read_text().splitlines()]
            s.unlink()
            kinds = sorted(set(l[0] for l in core + other))
            text, worst = [], 0
            for k in kinds:
                x, y = [l for l in core if l[0] == k], [l for l in other if l[0] == k]
                if [l[:-1] for l in x] != [l[:-1] for l in y]:
                    i = next((i for i in range(min(len(x), len(y))) if x[i][:-1] != y[i][:-1]), min(len(x), len(y)))
                    text.append('%s: %d and %d events, first difference at %d: %s / %s' % (
                        k, len(x), len(y), i, ' '.join(x[i]) if i < len(x) else '-', ' '.join(y[i]) if i < len(y) else '-'))
                else:
                    worst = max([worst] + [abs(int(p[-1]) - int(q[-1])) for p, q in zip(x, y)])
            counts = ', '.join('%s %d' % (k, sum(1 for l in core if l[0] == k)) for k in kinds)
            total += len(core)
            skew = max(skew, worst)
            print('%s %s: %s; times within %d clocks of 48 MHz' % (tag, name, counts, worst))
            for t in text[:a.show]:
                print('  DIFFERENT ' + t)
            bad += bool(text)
    finally:
        rom.unlink()
    if bad:
        sys.exit('FAIL: %d sequences differ' % bad)
    print('PASS: %d events the same on both cores, times within %d clocks' % (total, skew))


if __name__ == '__main__':
    main()
