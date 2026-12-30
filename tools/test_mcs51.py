#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
"""Self-check of palim_mcs51 against the model of the Intel manual, with Icarus Verilog.

    python tools/test_mcs51.py --output DIRECTORY [--seeds 60] [--period 48] [--mutants]
        [--iverilog iverilog] [--vvp vvp] [--prefix "COMMAND ..."] [--jobs 3]

Runs on sim/mcs51_tb.sv:
  examples   the worked examples of the instruction descriptions of the manual
  ports      every instruction that reads or writes a port, with pins held low
             from outside; the interrupt enables, flags and levels set by program
  arith      ADD, ADDC, SUBB on boundary values with both carries; DA A on every
             accumulator, CY and AC; MUL and DIV on boundary and random values
  random     programs of random instructions with random levels on the pins;
             timers in every mode and the four timer and external interrupts
  serial     frames sent and received in modes 1 and 3, checked on the line
Every instruction is compared with tools/mcs51_model.py: machine cycle in which
it ends, program counter, registers, port latches, timers, interrupt control
and the contents of the internal and external RAM. The run fails unless the
256 opcodes, the timer modes and the interrupt sources were all exercised.
--mutants then changes the core or its microprogram in one place at a time;
each change has to fail. Functional simulation only.
"""
import argparse
import random
import shlex
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'tools'))
import mcs51_asm  # noqa: E402
import mcs51_model  # noqa: E402
from mcs51_asm import OPCODES  # noqa: E402

BOUND = [0x00, 0x01, 0x06, 0x09, 0x0A, 0x0F, 0x10, 0x60, 0x66, 0x7F, 0x80, 0x81, 0x99, 0x9A, 0xA0, 0xF0, 0xFE, 0xFF]
SFRS = [0x80, 0x82, 0x83, 0x87, 0x88, 0x89, 0x8A, 0x8B, 0x8C, 0x8D, 0x90, 0xA0, 0xA8, 0xB0, 0xB8, 0xD0, 0xE0,
        0xF0, 0x81, 0x8F, 0xC8, 0xFF]

# Worked examples of the manual: program, then the registers to find at the end.
EXAMPLES = [
    ('ADD', 'MOV A,#0C3h\nMOV R0,#0AAh\nADD A,R0', dict(a=0x6D, cy=1, ac=0, ov=1)),
    ('ADDC', 'MOV A,#0C3h\nMOV R0,#0AAh\nSETB C\nADDC A,R0', dict(a=0x6E, cy=1, ac=0, ov=1)),
    ('SUBB', 'MOV A,#0C9h\nMOV R2,#54h\nSETB C\nSUBB A,R2', dict(a=0x74, cy=0, ac=0, ov=1)),
    ('DA', 'MOV A,#56h\nMOV R3,#67h\nSETB C\nADDC A,R3\nDA A', dict(a=0x24, cy=1)),
    ('DA-99', 'MOV A,#30h\nADD A,#99h\nDA A', dict(a=0x29, cy=1)),
    ('MUL', 'MOV A,#80\nMOV B,#160\nMUL AB', dict(a=0x00, b=0x32, cy=0, ov=1)),
    ('DIV', 'MOV A,#251\nMOV B,#18\nDIV AB', dict(a=0x0D, b=0x11, cy=0, ov=0)),
    ('ANL', 'MOV A,#0C3h\nMOV R0,#55h\nANL A,R0', dict(a=0x41)),
    ('ORL', 'MOV A,#0C3h\nMOV R0,#55h\nORL A,R0', dict(a=0xD7)),
    ('XRL', 'MOV A,#0C3h\nMOV R0,#0AAh\nXRL A,R0', dict(a=0x69)),
    ('RL', 'MOV A,#0C5h\nRL A', dict(a=0x8B)),
    ('RLC', 'MOV A,#0C5h\nCLR C\nRLC A', dict(a=0x8A, cy=1)),
    ('RR', 'MOV A,#0C5h\nRR A', dict(a=0xE2)),
    ('RRC', 'MOV A,#0C5h\nCLR C\nRRC A', dict(a=0x62, cy=1)),
    ('SWAP', 'MOV A,#0C5h\nSWAP A', dict(a=0x5C)),
    ('XCH', 'MOV R0,#20h\nMOV A,#3Fh\nMOV 20h,#75h\nXCH A,@R0', dict(a=0x75, m20=0x3F)),
    ('XCHD', 'MOV R0,#20h\nMOV A,#36h\nMOV 20h,#75h\nXCHD A,@R0', dict(a=0x35, m20=0x76)),
    ('INC', 'MOV R0,#7Eh\nMOV 7Eh,#0FFh\nMOV 7Fh,#40h\nINC @R0\nINC R0\nINC @R0', dict(m7e=0x00, m7f=0x41)),
    ('DEC', 'MOV R0,#7Fh\nMOV 7Eh,#00h\nMOV 7Fh,#40h\nDEC @R0\nDEC R0\nDEC @R0', dict(m7e=0xFF, m7f=0x3F)),
    ('PUSH-POP', 'MOV SP,#09h\nMOV DPTR,#0123h\nPUSH DPL\nPUSH DPH\nMOV DPTR,#0\nPOP DPH\nPOP DPL',
     dict(sp=0x09, dpl=0x23, dph=0x01)),
    ('INC-DPTR', 'MOV DPTR,#12FEh\nINC DPTR\nINC DPTR\nINC DPTR', dict(dpl=0x01, dph=0x13)),
    ('CJNE', 'MOV A,#34h\nMOV R7,#56h\nCJNE R7,#60h,L1\nMOV A,#0\nL1: JC L2\nMOV A,#1\nL2: NOP', dict(a=0x34, cy=1)),
    ('DJNZ', 'MOV 40h,#01h\nMOV 50h,#70h\nMOV A,#5\nDJNZ 40h,L1\nDJNZ 50h,L2\nL1: MOV A,#0\nL2: NOP',
     dict(a=5, m40=0x00, m50=0x6F)),
    ('JBC', 'MOV A,#56h\nJBC ACC.3,L1\nJBC ACC.2,L2\nL1: MOV A,#0\nL2: NOP', dict(a=0x52)),
    ('ANL-C', 'MOV P1,#01h\nMOV A,#80h\nSETB OV\nMOV C,P1.0\nANL C,ACC.7\nANL C,/OV', dict(cy=0)),
    ('ORL-C', 'MOV P1,#00h\nMOV A,#80h\nCLR OV\nMOV C,P1.0\nORL C,ACC.7\nORL C,/OV', dict(cy=1)),
    ('MOVC', 'MOV A,#2\nMOVC A,@A+PC\nSJMP L1\nDB 66h,77h\nL1: NOP', dict(a=0x66)),
    ('LCALL', 'MOV SP,#07h\nLCALL S1\nSJMP L1\nORG 1234h\nS1: MOV A,SP\nRET\nORG 60h\nL1: NOP', dict(a=0x09, sp=0x07)),
    ('MOV-P1', 'MOV 30h,#40h\nMOV 40h,#10h\nMOV R0,#30h\nMOV A,@R0\nMOV R1,A\nMOV B,@R1\nMOV @R1,P1\nMOV P2,P1',
     dict(a=0x40, b=0x10, m40=0xFF, p2=0xFF)),
]


# the registers go to the internal RAM, where a test that sees only the pins and the RAM finds them
STORE = '\nMOV 60h,A\nMOV 61h,PSW\nMOV 62h,B\nMOV 63h,SP\nMOV 64h,DPL\nMOV 65h,DPH'


def run(command, tries=4, **k):
    """subprocess.run with check; a simulator wrapper that fails to start is tried again."""
    for n in range(tries):
        done = subprocess.run(command, **k)
        if not done.returncode:
            return done
        time.sleep(2)
    raise subprocess.CalledProcessError(done.returncode, command)


def hexfile(path, values, width=2):
    path.write_text(''.join('%0*X\n' % (width, v) for v in values))


def directed_arith():
    """Programs that walk the boundary values; the trace compares every step."""
    rng = random.Random(51)
    out = []
    for name, op in (('add', 'ADD'), ('addc', 'ADDC'), ('subb', 'SUBB')):
        s = []
        for x in BOUND:
            for y in BOUND:
                for c in (0, 1):
                    s.append('MOV A,#%d\n%s C\n%s A,#%d\nMOV 30h,A\nMOV 31h,PSW' % (x, 'SETB' if c else 'CLR', op, y))
        out.append((name, '\n'.join(s)))
    s = []
    for v in range(256):
        for flags in (0x00, 0x40, 0x80, 0xC0):
            s.append('MOV PSW,#%d\nMOV A,#%d\nDA A\nMOV 30h,A\nMOV 31h,PSW' % (flags, v))
    out.append(('da', '\n'.join(s)))
    for name, op in (('mul', 'MUL'), ('div', 'DIV')):
        s = []
        pairs = [(x, y) for x in BOUND for y in BOUND] + [(rng.randrange(256), rng.randrange(256)) for _ in range(500)]
        for x, y in pairs:
            s.append('MOV PSW,#%d\nMOV A,#%d\nMOV B,#%d\n%s AB\nMOV 30h,A\nMOV 31h,PSW\nMOV 32h,B'
                     % (rng.choice((0, 0x84, 0xC4)), x, y, op))
        out.append((name, '\n'.join(s)))
    return out


def random_program(rng, kind, defined=False):
    """A whole 64 KiB of random instructions; kind chooses what the first ones set up.

    With defined set the program keeps to what the manual defines for as long as it can:
    only the registers and bits of the 8051, indirect addresses and the stack below 80h,
    no division by zero."""
    rom = bytearray(65536)
    sfrs = [d for d in SFRS if d in mcs51_model.DEFINED and d not in (0x81, 0x87)] if defined else SFRS

    def value():
        return rng.choice(BOUND) if rng.random() < 0.4 else rng.randrange(256)

    def direct(write):
        if rng.random() < 0.5:
            return rng.randrange(0x80)
        d = rng.choice(sfrs)
        if d == 0x81 and write and rng.random() < 0.9:
            d = 0xE0
        if d in (0xA8, 0x88, 0x89, 0xB8) and write and kind == 'plain':
            d = 0xF0
        if d in (0xA8, 0xB8) and write and kind == 'polled':
            d = 0xF0
        return d

    def bit():
        while True:
            b = rng.randrange(256)
            if defined and b >= 0x80 and b & 0xF8 not in mcs51_model.DEFINED:
                continue
            if kind == 'polled' and b & 0xF8 in (0xA8, 0xB8):
                continue
            if not 0x98 <= b <= 0x9F and not (kind == 'plain' and b & 0xF8 in (0x88, 0xA8, 0xB8)):
                return b

    def emit(pc, limit):
        while True:
            op = rng.randrange(256)
            if op in (0x22, 0x32, 0x73, 0x02, 0x12) and rng.random() < 0.7:
                continue
            if op == 0x32 and kind in ('plain', 'polled'):
                continue
            if defined and op == 0xA5:
                continue
            break
        if op not in OPCODES:
            rom[pc] = op
            return pc + 1
        m, kinds, nbytes, _ = OPCODES[op]
        if defined and pc + nbytes + 3 <= limit:
            # the pointer or the divisor is set just before it is used
            if '@Ri' in kinds and m != 'MOVX':
                rom[pc:pc + 2] = bytes([0x78 | op & 1, rng.randrange(0x80)])
                pc += 2
            elif m == 'DIV':
                rom[pc:pc + 3] = bytes([0x75, 0xF0, rng.randrange(1, 256)])
                pc += 3
        if pc + nbytes > limit:
            rom[pc] = 0x00
            return pc + 1
        out = [op]
        for i, k in enumerate(kinds):
            if k == 'dir':
                write = i == 0 and m not in ('PUSH', 'CJNE') or m in ('POP', 'XCH')
                if m == 'MOV' and kinds == ('dir', 'dir'):
                    write = i == 1
                out.append(direct(write))
            elif k in ('bit', '/bit'):
                out.append(bit())
            elif k == '#':
                out.append(value())
            elif k == '#16':
                out += [rng.randrange(256), rng.randrange(256)]
            elif k == 'rel':
                out.append(rng.randrange(0, 24) if rng.random() < 0.85 else rng.randrange(0xE8, 0x100))
            elif k == 'a16':
                t = (pc + rng.randrange(3, 0x300)) & 0xFFFF
                out += [t >> 8, t & 255]
            elif k == 'a11':
                out.append(rng.randrange(256))
        rom[pc:pc + len(out)] = bytes(out)
        return pc + nbytes

    rom[0:3] = bytes([0x02, 0x00, 0x30])
    for v in mcs51_model.VECTORS:
        rom[v:v + 7] = bytes(handler(rng)) if kind != 'plain' else bytes(7)
        rom[v + 7] = 0x32
    pc = 0x30
    if kind != 'plain':
        tmod = rng.randrange(256) if kind in ('timers', 'polled') else rng.choice((0x00, 0x11, 0x22, 0x12, 0x23, 0x55, 0x66, 0x99, 0x03, 0x07, 0x27, 0x67))
        setup = [0x75, 0x89, tmod, 0x75, 0x8C, rng.choice((0xFF, 0xFE, 0xF0, rng.randrange(256))),
                 0x75, 0x8A, rng.choice((0xF0, 0xE0, rng.randrange(256))),
                 0x75, 0x8D, rng.choice((0xFF, 0xFD, rng.randrange(256))), 0x75, 0x8B, rng.choice((0xE8, rng.randrange(256))),
                 0x75, 0xB8, rng.randrange(32), 0x75, 0x88, rng.choice((0x50, 0x55, 0x51, 0x54, 0x10, 0x40, 0x05)),
                 0x75, 0xA8, 0x00 if kind == 'polled' else 0x80 | rng.randrange(16) | rng.choice((0, 0x0F))]
        rom[pc:pc + len(setup)] = bytes(setup)
        pc += len(setup)
    while pc < 65536:
        pc = emit(pc, 65536)
    return rom


def handler(rng):
    """Seven bytes of an interrupt routine: short instructions that fall through to RETI."""
    out = []
    while len(out) < 7:
        c = rng.choice(('inc', 'xrl', 'nop', 'reg', 'cpl', 'push'))
        if c == 'inc' and len(out) <= 5:
            out += [0x05, rng.choice((0x30, 0x31, 0x90, 0xF0))]
        elif c == 'xrl' and len(out) <= 4:
            out += [0x63, rng.choice((0x90, 0xA0, 0x32)), rng.randrange(256)]
        elif c == 'reg':
            out.append(rng.choice((0x08, 0x19, 0x04, 0x14, 0xA3, 0xC4)))
        elif c == 'cpl' and len(out) <= 5:
            out += [0xB2, rng.choice((0x00, 0x95, 0xD5, 0xB4))]
        elif c == 'push' and len(out) <= 3:
            out += [0xC0, 0xE0, 0xD0, 0xE0]
        else:
            out.append(0x00)
    return out


def ext_levels(rng, cycles, kind):
    """Levels outside the pins, one word for each machine cycle."""
    if kind == 'plain' and rng.random() < 0.3:
        return [0xFFFFFFFF] * (cycles + 2)
    v, out = 0xFFFFFFFF, []
    rate = rng.choice((0.02, 0.1, 0.4))
    hold = 0
    for _ in range(cycles + 2):
        if rng.random() < rate:
            v ^= 1 << rng.randrange(1, 32) if rng.random() < 0.5 else 1 << rng.choice((26, 27, 28, 29))
        if hold:
            hold -= 1
            if not hold:
                v |= 0x0C000000
        elif not v & 0x0C000000 == 0x0C000000:
            hold = rng.randrange(1, 12)
        out.append(v | 0x01000000)
    return out


# Serial port: the program echoes what it receives. (name, SCON, SMOD, bits, by interrupt, sent, echoed)
SERIAL = [
    ('mode1', 0x50, 1, 8, 0, [0x55, 0xA3, 0x00, 0xFF, 0x81], None),
    ('mode1_slow', 0x50, 0, 8, 0, [0x3C, 0xC5], None),
    ('mode1_interrupt', 0x50, 1, 8, 1, [0x12, 0xEF, 0x80], [0x12, 0xED, 0xEF, 0x10, 0x80, 0x7F]),
    ('mode3', 0xD0, 1, 9, 0, [0x155, 0x0A3, 0x100, 0x0FF], None),
    ('mode3_sm2', 0xF0, 1, 9, 0, [0x155, 0x0A3, 0x100, 0x0FF], [0x155, 0x100]),
    ('mode1_ren_off', 0x40, 1, 8, 0, [0x55, 0xA3], []),
]
SERIAL_POLL = '''
        MOV TMOD,#20h
        MOV TH1,#0FFh
        MOV TL1,#0FFh
        MOV PCON,#%d
        MOV SCON,#%d
        SETB TR1
LOOP:   JNB RI,LOOP
        MOV A,SBUF
        MOV C,RB8
        MOV TB8,C
        CLR RI
        MOV P1,A
        MOV SBUF,A
WAIT:   JNB TI,WAIT
        CLR TI
        SJMP LOOP
'''
SERIAL_INT = '''
        LJMP START
        ORG 23h
        JBC RI,GOT
        CLR TI
        JBC F0,AGAIN
        RETI
AGAIN:  MOV A,R5
        CPL A
        MOV SBUF,A
        RETI
GOT:    MOV R5,SBUF
        MOV SBUF,R5
        SETB F0
        RETI
START:  MOV TMOD,#20h
        MOV TH1,#0FFh
        MOV TL1,#0FFh
        MOV PCON,#%d
        MOV SCON,#%d
        SETB TR1
        MOV IE,#90h
STOP:   SJMP STOP
'''

# Every way an instruction reads or writes a port, with pins held low from outside: the
# read-modify-write instructions take the latch, the others the pins (page 3-9).
PORTS = '''
        MOV SP,#50h
        MOV %(p)s,#0FFh
        MOV A,%(p)s
        MOV 30h,%(p)s
        MOV R0,#31h
        MOV @R0,%(p)s
        MOV R2,%(p)s
        ANL %(p)s,#0F7h
        ORL %(p)s,#08h
        XRL %(p)s,#81h
        MOV A,#7Eh
        ANL %(p)s,A
        ORL %(p)s,A
        XRL %(p)s,A
        MOV %(p)s,#0FFh
        INC %(p)s
        DEC %(p)s
        DEC %(p)s
        CPL %(p)s.1
        SETB %(p)s.2
        CLR %(p)s.3
        CPL %(p)s.6
        MOV C,%(p)s.4
        MOV %(p)s.5,C
        MOV C,%(p)s.1
        MOV %(p)s.0,C
        ANL C,%(p)s.7
        MOV 20h.0,C
        SETB C
        ANL C,/%(p)s.6
        MOV 20h.1,C
        CLR C
        ORL C,%(p)s.2
        MOV 20h.2,C
        ORL C,/%(p)s.3
        MOV 20h.3,C
        MOV %(p)s,#0FFh
        JBC %(p)s.4,A%(n)d
        INC 40h
A%(n)d: JBC %(p)s.1,B%(n)d
        INC 41h
B%(n)d: JB %(p)s.6,C%(n)d
        INC 42h
C%(n)d: JNB %(p)s.6,D%(n)d
        INC 43h
D%(n)d: JB %(p)s.5,E%(n)d
        INC 44h
E%(n)d: JNB %(p)s.0,F%(n)d
        INC 45h
F%(n)d: MOV %(p)s,#03h
        DJNZ %(p)s,G%(n)d
        INC 46h
G%(n)d: DJNZ %(p)s,H%(n)d
        INC 47h
H%(n)d: MOV %(p)s,#0FFh
        MOV A,#5Ah
        XCH A,%(p)s
        MOV 32h,A
        MOV %(p)s,#0FFh
        MOV A,#0FFh
        ANL A,%(p)s
        MOV 33h,A
        CLR A
        ORL A,%(p)s
        MOV 34h,A
        XRL A,%(p)s
        ADD A,%(p)s
        ADDC A,%(p)s
        SUBB A,%(p)s
        MOV 35h,A
        MOV A,#0FFh
        CJNE A,%(p)s,I%(n)d
        INC 48h
I%(n)d: PUSH %(p)s
        MOV %(p)s,#0C3h
        POP 36h
        POP %(p)s
        MOV 37h,%(p)s
        MOV %(p)s,#0FFh
'''

# The interrupt enables, the flags set by the program and the two levels.
INTCTL = '''
        LJMP START
        ORG 03h
        INC 30h
        MOV P1,30h
        RETI
        ORG 0Bh
        INC 31h
        MOV P2,31h
        RETI
        ORG 13h
        INC 32h
        SETB TF0
        NOP
        NOP
        RETI
        ORG 1Bh
        INC 33h
        SETB IE0
        NOP
        NOP
        RETI
        ORG 23h
        INC 34h
        CLR TI
        RETI
START:  MOV TCON,#05h
        SETB TF0
        MOV IE,#02h
        NOP
        NOP
        NOP
        MOV IE,#80h
        NOP
        NOP
        MOV IE,#82h
        NOP
        NOP
        NOP
        SETB IE0
        SETB IE1
        SETB TF1
        NOP
        NOP
        MOV IE,#8Fh
        NOP
        NOP
        NOP
        NOP
        NOP
        NOP
        MOV IP,#02h
        SETB IE1
        NOP
        NOP
        NOP
        NOP
        NOP
        NOP
        NOP
        MOV IP,#01h
        SETB TF1
        NOP
        NOP
        NOP
        NOP
        NOP
        NOP
        NOP
        NOP
        CLR EA
        SETB TF0
        SETB IE0
        NOP
        NOP
        SETB EA
        MOV IP,#0Ah
        MUL AB
        NOP
        NOP
        NOP
        NOP
        NOP
        NOP
        MOV IE,#00h
        SETB IE1
        NOP
        NOP
        MOV IE,#84h
        RET
'''


class Bench:
    def __init__(self, a, out):
        self.a, self.out = a, out
        self.prefix = shlex.split(a.prefix) if a.prefix else []
        self.covered, self.modes, self.sources, self.count, self.worst = set(), set(), set(), 0, 0

    def build(self, name, rtl):
        v = self.out / (name + '.vvp')
        run(self.prefix + [self.a.iverilog, '-g2012', '-o', str(v), str(ROOT / 'sim/mcs51_tb.sv'), str(rtl)])
        return v

    def simulate(self, vvp, name, rom, cycles, ext=None, period=None, extra=()):
        r, t = self.out / (name + '.rom'), self.out / (name + '.trace')
        hexfile(r, rom)
        args = ['+rom=' + r.as_posix(), '+trace=' + t.as_posix(), '+cycles=%d' % cycles,
                '+period=%d' % (period or self.a.period)]
        if ext:
            e = self.out / (name + '.ext')
            hexfile(e, ext, 8)
            args.append('+ext=' + e.as_posix())
        run(self.prefix + [self.a.vvp, '-n', str(vvp)] + args + list(extra), stdout=subprocess.DEVNULL)
        lines = t.read_text().splitlines()
        r.unlink()
        t.unlink()
        if ext:
            e.unlink()
        return lines

    def serial(self, vvp, case, tag=''):
        """Empty text if the frames on TXD are the ones expected."""
        name, scon, smod, bits, by_int, sent, echoed = case
        name = tag + name
        rom = mcs51_asm.assemble((SERIAL_INT if by_int else SERIAL_POLL) % (smod << 7, scon), 65536, 0x00)
        d = self.out / ('serial_' + name + '.rx')
        hexfile(d, sent, 3)
        bit = (16 if smod else 32)
        got = self.simulate(vvp, 'serial_' + name, rom, 40 + len(sent) * (bits + 32) * bit, None, None,
                            ['+serial=%d' % (bit * self.a.period), '+bits=%d' % bits, '+rxcount=%d' % len(sent),
                             '+rxstart=30', '+rxdata=' + d.as_posix()])
        d.unlink()
        want = sent if echoed is None else echoed
        frames = [int(l.split()[2], 16) for l in got if l.startswith('T ')]
        good = [1 << (bits + 1) | v << 1 for v in want]
        if frames != good:
            return 'serial_%s: frames %s, expected %s' % (name, ['%03X' % f for f in frames], ['%03X' % f for f in good])
        return ''

    def compare(self, vvp, name, rom, cycles, ext=None, period=None, record=True):
        """Empty text if the trace of the core is that of the model, else the first difference."""
        want, model = mcs51_model.run(rom, cycles, ext)
        got = self.simulate(vvp, name, rom, cycles, ext, period)
        steps = [l for l in got if l[0].isdigit()]
        tail = [l for l in got if l.startswith('END')]
        if any(l.startswith('RESET') for l in got):
            return name + ': the ports are not high in reset'
        if not tail:
            return name + ': the bench did not finish'
        if ' lost 0' not in tail[0]:
            return name + ': a machine cycle was lost, ' + tail[0]
        limit = len(want) if model.stopped else max(len(want), len(steps))
        for i in range(limit):
            g = steps[i] if i < len(steps) else '(none)'
            w = want[i] if i < len(want) else '(none)'
            if g != w:
                pc = int(want[i - 1].split()[1], 16) if i else 0
                return '%s: step %d after %04X %s\n  core  %s\n  model %s' % (
                    name, i, pc, mcs51_asm.disassemble(rom, pc)[0], g, w)
        if record:
            self.count += len(want)
            self.worst = max(self.worst, int(tail[0].split()[2]))
        return ''


def coverage(rom, cycles, ext, covered, modes, sources):
    """What a run exercises, from the model: opcodes, timer modes that overflow, interrupt sources."""
    m = mcs51_model.Model(rom, ext)
    m.n, m.op, m.left = 1, rom[0], 1
    m.left = OPCODES[m.op][3] if m.op in OPCODES else 1
    while m.n < cycles and not m.serial:
        before = (m.tf0, m.tf1)
        entry = m.entry
        if m.left == 1 and m.op is not None:
            covered.add(m.op)
        if m.left == 1 and entry:
            sources.add(entry)
        m.cycle()
        if m.tf0 and not before[0]:
            modes.add((0, m.sfr[9] & 3, m.sfr[9] >> 2 & 1))
        if m.tf1 and not before[1]:
            modes.add((1, m.sfr[9] >> 4 & 3 if m.sfr[9] & 3 != 3 else 'TH0', m.sfr[9] >> 6 & 1))


def tests(a):
    """(name, rom, cycles, ext) of the whole suite."""
    out = []
    for name, text, want in EXAMPLES:
        rom = mcs51_asm.assemble(text + STORE + '\nSTOP: SJMP STOP\n', 65536, 0x00)
        lines, m = mcs51_model.run(rom, 60)
        have = dict(a=m.a, b=m.sfr[0x70], cy=m.cy, ac=m.ac, ov=m.ov, sp=m.sfr[1], dpl=m.sfr[2], dph=m.sfr[3],
                    p2=m.sfr[0x20], m20=m.ram[0x20], m40=m.ram[0x40], m50=m.ram[0x50], m7e=m.ram[0x7E],
                    m7f=m.ram[0x7F])
        for k, v in want.items():
            assert have[k] == v, 'the model fails the example %s of the manual: %s is %02X' % (name, k, have[k])
        out.append(('example_' + name, rom, 60, None))
    for n, (port, levels) in enumerate((('P0', 0xFFFFFF5A), ('P1', 0xFFFFA5FF), ('P2', 0xFF3CFFFF), ('P1', 0xFFFF00FF),
                                        ('P2', 0xFFFFFFFF))):
        rom = mcs51_asm.assemble(PORTS % dict(p=port, n=n) + STORE + '\nSTOP: SJMP STOP\n', 65536, 0x00)
        out.append(('ports_%d' % n, rom, 260, [levels] * 270))
    out.append(('interrupt_control', mcs51_asm.assemble(INTCTL, 65536, 0x00), 260, None))
    for name, text in directed_arith():
        rom = mcs51_asm.assemble(text + '\nSTOP: SJMP STOP\n', 65536, 0x00)
        n = sum(OPCODES[mcs51_asm.assemble(l)[0]][3] for l in text.splitlines()) + 8
        out.append(('arith_' + name, rom, n, None))
    for seed in range(a.seeds):
        rng = random.Random(1000 + seed)
        kind = ('plain', 'interrupts', 'timers', 'interrupts')[seed % 4]
        cycles = 6000
        defined = getattr(a, 'defined', False)
        out.append(('random_%s_%d' % (kind, seed), random_program(rng, kind, defined), cycles,
                    ext_levels(rng, cycles, kind)))
        if defined and seed % 2:
            # timers that the program reads, with the interrupts off
            rng = random.Random(5000 + seed)
            out.append(('random_polled_%d' % seed, random_program(rng, 'polled', True), cycles,
                        ext_levels(rng, cycles, 'polled')))
    return out


MUTANTS_RTL = [
    ('carry-in', "3'd2:cin=cy;", "3'd2:cin=1'b0;"),
    ('borrow', "3'd3:cin=!cy;", "3'd3:cin=cy;"),
    ('aux-carry', "3'd2:begin cy<=c8;ac<=c4;", "3'd2:begin cy<=c8;ac<=c5;"),
    ('overflow', "3'd3:begin cy<=!c8;ac<=!c4;ov<=c7^c8;end", "3'd3:begin cy<=!c8;ac<=!c4;ov<=c7;end"),
    ('carry-or', "3'd7:cy<=cy||c8;", "3'd7:cy<=c8;"),
    ('parity', "par<=^sum;", "par<=^sum[6:0];"),
    ('bank', "wire [4:0] regaddr={rs,", "wire [4:0] regaddr={2'b00,"),
    ('indirect-reg', "ir[1]&&ir[3],ir[0]}", "ir[1],ir[0]}"),
    ('bit-sfr', "{1'b1,bus[7:3],3'b000}:{5'b00010,bus[6:3]}", "{1'b1,bus[7:3],3'b000}:{5'b00010,bus[7:4]}"),
    ('pins', "3'd5:bus=rd_port ? pins:ramx;", "3'd5:bus=ramx;"),
    ('latch', "3'd1:bus=ramx;", "3'd1:bus=rd_port ? pins:ramx;"),
    ('psw-read', "rd_psw ? {cy,ac,ram_q[5:3],ov,ram_q[1],par}", "rd_psw ? {cy,ac,ram_q[5:3],ov,ram_q[1],1'b0}"),
    ('tcon-read', "rd_tcon ? {tf1,ram_q[6],tf0,", "rd_tcon ? {tf1,ram_q[6],ram_q[5],"),
    ('two-cycle', "wire skip=first&&u_x[3]&&!armed;", "wire skip=1'b0;"),
    ('page', "pc[10:8]<=ir[7:5];", "pc[10:8]<=ir[6:4];"),
    ('gate', "tr0&&(!tmod[3]||p3_i[2])", "tr0&&(!tmod[3]||!p3_i[2])"),
    ('counter-edge', "(!tmod[2]||t0p&&!t0s)", "(!tmod[2]||!t0p&&t0s)"),
    ('timer1-mode3', "&&tmod[5:4]!=2'd3;", ";"),
    ('th0-run', "wire th0run=t0m3&&tr1;", "wire th0run=t0m3&&tr0;"),
    ('mode0-carry', "ovf0p<=tmod[1:0]==2'd0 ? c5:c8;", "ovf0p<=c8;"),
    ('tf1-mode3', "strobe==TF1SET||strobe==T1OVF&&!t0m3", "strobe==TF1SET||strobe==T1OVF"),
    ('edge-flag', "ie0<=it0 ? ie0||i0s&&!p3_i[2]:!p3_i[2];", "ie0<=!p3_i[2];"),
    ('level-flag', "ie1<=it1 ? ie1||i1s&&!p3_i[3]:!p3_i[3];", "ie1<=ie1||i1s&&!p3_i[3];"),
    ('flag-clear', "3'd0:if(it0)ie0<=1'b0;", "3'd0:ie0<=1'b0;"),
    ('tf-clear', "3'd1:tf0<=1'b0;", "3'd1:;"),
    ('enable-all', "req=snap&ien&{5{ea}}", "req=snap&ien"),
    ('priority', "take_lo=|rl&&!isv_hi&&!isv_lo&&!(|rh)", "take_lo=|rl&&!isv_hi&&!(|rh)"),
    ('nesting', "wire take_hi=|rh&&!isv_hi,", "wire take_hi=|rh&&!isv_hi&&!isv_lo,"),
    ('order', "rsel[0] ? 3'd0:rsel[1] ? 3'd1:rsel[2] ? 3'd2", "rsel[0] ? 3'd0:rsel[2] ? 3'd2:rsel[1] ? 3'd1"),
    ('reti-hold', "&&strobe!=RETI&&!(we&&(a_ie||a_ip))", "&&!(we&&(a_ie||a_ip))"),
    ('ie-hold', "&&strobe!=RETI&&!(we&&(a_ie||a_ip))", "&&strobe!=RETI"),
    ('reti-level', "if(isv_hi)isv_hi<=1'b0;else isv_lo<=1'b0;", "isv_lo<=1'b0;"),
    ('movx-high', "if(strobe==XHLD)xh<=bus;", "if(strobe==XHLD)xh<=8'h00;"),
    ('movx-data', "3'd6:bus=p0_i;", "3'd6:bus=ramx;"),
    ('reset-port', "p0<=8'hFF;p1<=8'hFF;", "p0<=8'hFF;p1<=8'h00;"),
    ('baud-double', "wire tick16=btick&&(smod||bdiv);", "wire tick16=btick;"),
    ('tx-stop', "else if(tx_cnt==4'd1)begin txd<=1'b1;ti<=1'b1;", "else if(tx_cnt==4'd1)begin txd<=1'b0;ti<=1'b1;"),
    ('tx-ninth', "begin txd<=tb8;tx_cnt<=4'd1;end", "begin txd<=1'b1;tx_cnt<=4'd1;end"),
    ('rx-enable', "if(ren&&sm1&&rx_prev&&!rxn)", "if(sm1&&rx_prev&&!rxn)"),
    ('rx-sm2', "wire rx_ok=!ri&&(!sm2||rb8v);", "wire rx_ok=!ri;"),
    ('rx-ninth', "if(strobe==RXWR)begin ri<=1'b1;rb8<=rb8v;end", "if(strobe==RXWR)begin ri<=1'b1;end"),
    ('rx-majority', "wire rxmaj=s7&&s8||s7&&rxn||s8&&rxn;", "wire rxmaj=!rxn;"),
    ('sbuf-read', "wire [8:0] wa={ra[8],ra[7]&&!sbuf_tx,ra[6:0]};", "wire [8:0] wa=ra;"),
    ('serial-flag', "snap<={ri||ti,tf1,ie1,tf0,ie0}", "snap<={ri,tf1,ie1,tf0,ie0}"),
]
# microprogram: (name, text in tools/mcs51_microcode.py, replacement)
MUTANTS_MICRO = [
    ('add-flags', "w('FA_ADD', 'END', a='ACC', bus='ram', alu='ADD', f=2, we=1)", "w('FA_ADD', 'END', a='ACC', bus='ram', alu='ADD', f=4, we=1)"),
    ('subb', "w('FA_SUBB', 'END', a='ACC', bus='ram', alu='SUBB', f=3, we=1)", "w('FA_SUBB', 'END', a='ACC', bus='ram', alu='SUB', f=3, we=1)"),
    ('rmw-latch', "w('FD_ANL', 'END', a='AD', bus='ram', alu='AND', we=1)", "w('FD_ANL', 'END', a='AD', bus='ramp', alu='AND', we=1)"),
    ('read-pins', "w('CH_T', ('mw', FACC), a='ACC', bus='ramp', t='bus')", "w('CH_T', ('mw', FACC), a='ACC', bus='ram', t='bus')"),
    ('push-pins', "w('PU2', 'PU3', a='SP', bus='ramp', t='bus')", "w('PU2', 'PU3', a='SP', bus='ram', t='bus')"),
    ('cjne-pins', "w('CJD2', 'CJ1', a='ACC', bus='ramp', t='bus')", "w('CJD2', 'CJ1', a='ACC', bus='ram', t='bus')"),
    ('carry-pins', "w('B_C', 'B_C2', bus='ramp', alu='AND', t='sum')", "w('B_C', 'B_C2', bus='ram', alu='AND', t='sum')"),
    ('inc-latch', "w('FD_INC', 'END', a='AD', bus='ram', alu='INCB', we=1)", "w('FD_INC', 'END', a='AD', bus='ramp', alu='INCB', we=1)"),
    ('bit-latch', "w('B_CPL', 'END', a='AD', bus='ram', alu='XOR', we=1)", "w('B_CPL', 'END', a='AD', bus='ramp', alu='XOR', we=1)"),
    ('jbc-latch', "w('B_JBC', 'B_JBC2', a='AD', bus='ram', alu='AND', f=1)", "w('B_JBC', 'B_JBC2', a='AD', bus='ramp', alu='AND', f=1)"),
    ('jb-pins', "w('B_J', ('if', 'IR4', 'B_JB', 'B_JNB'), bus='ramp', alu='AND', f=1)", "w('B_J', ('if', 'IR4', 'B_JB', 'B_JNB'), bus='ram', alu='AND', f=1)"),
    ('mov-pins', "w('MDD2', 'MDD3', bus='ramp', t='bus')", "w('MDD2', 'MDD3', bus='ram', t='bus')"),
    ('djnz-latch', "w('DJD2', 'DJD3', bus='ram', alu='DECB', f=1, t='sum')", "w('DJD2', 'DJD3', bus='ramp', alu='DECB', f=1, t='sum')"),
    ('da-low', "w('DA2', ('if', 'DAL', 'DA4', 'DA3'), a='K06')", "w('DA2', ('if', 'K', 'DA4', 'DA3'), a='K06')"),
    ('da-high', "w('DA6', ('if', 'DAH', 'FD_ACC', 'DA7'), a='K60')", "w('DA6', ('if', 'K', 'FD_ACC', 'DA7'), a='K60')"),
    ('mul-ov', "w('MUF3', 'MUF4', bus='ram', alu='ADD', f=6)", "w('MUF3', 'MUF4', bus='ram', alu='ADD')"),
    ('div-ov', "w('DVF6', 'CLRC', alu='SUB', f=6)", "w('DVF6', 'CLRC', alu='SUB')"),
    ('mul-carry', "w('MUF4', 'CLRC', a='B', alu='ADD', we=1)", "w('MUF4', 'END', a='B', alu='ADD', we=1)"),
    ('nop-cycles', "entry(0xA3, 'ID1', multi=1, a='DPL')", "entry(0xA3, 'ID1', multi=0, a='DPL')"),
    ('mov-cycles', "entry(0x85, 'MDD1', multi=1, bus='rom', ad='dir', pc=1)", "entry(0x85, 'MDD1', multi=0, bus='rom', ad='dir', pc=1)"),
    ('movbit-cycles', "(0x92, 6, 1)", "(0x92, 6, 0)"),
    ('mul-cycles', "w('MARM', 'END0', x='ARM3')", "w('MARM', 'END0')"),
    ('reload', "w('RA0_2', 'RA1', a='TL0', bus='ram', we=1, x='TF0SET')", "w('RA0_2', 'RA1', a='TL0', bus='ram', x='TF0SET')"),
    ('reload1', "w('RA1_2', 'RA2', a='TL1', bus='ram', we=1, x='T1OVF')", "w('RA1_2', 'RA2', a='TL1', we=1, x='T1OVF')"),
    ('th-carry', "w('RA0_01B', ('if', 'K', 'RA1', 'RA0_TF'))", "w('RA0_01B', ('if', 'K', 'RA0_TF', 'RA1'))"),
    ('th0-flag', "w('RA2C', 'RA3', x='TF1SET')", "w('RA2C', 'RA3', x='TF0SET')"),
    ('vector', "0x121: 0x0B", "0x121: 0x13"),
    ('ack', "w('IN1', 'PP1', x='INTACK')", "w('IN1', 'PP1')"),
    ('reti', "w('ENDR', 'END', x='RETI')", "w('ENDR', 'END')"),
    ('push-order', "w('PP5', 'PP6', a='AD', bus='pcl', we=1)", "w('PP5', 'PP6', a='AD', bus='pch', we=1)"),
    ('movx-port0', "w('XR1', 'XR2', a='P0', alu='DECB', we=1)", "w('XR1', 'XR2', a='P0')"),
    ('movx-write', "w('XW4', 'END0', x='BUSWR')", "w('XW4', 'END0')"),
    ('movx-ri-high', "w('XI1', 'XD2', a='P2', bus='ram', ad='ind')", "w('XI1', 'XD2', a='DPH', bus='ram', ad='ind')"),
    ('sp-reset', "w('RST%d' % n, 'RSTSP', a='K07')", "w('RST%d' % n, 'RSTSP', a='K06')"),
    ('xchd', "w('XH4', 'XH5', a='AD', bus='ram', alu='AND', t='sum')", "w('XH4', 'XH5', a='AD', bus='ram', alu='OR', t='sum')"),
    ('cjne-carry', "w('CJ1', 'JNZ1', bus='ram', alu='SUB', f=5)", "w('CJ1', 'JNZ1', bus='ram', alu='SUB', f=4)"),
    ('rel-back', "w('REL4N', 'REL4P', alu='DECB', t='sum')", "w('REL4N', 'REL4P', t='sum')"),
    ('a5', "entry(0xA5, 'END0')", "entry(0xA5, 'SKIP1')"),
    ('tx-shift', "w('RA3B', 'RA4', a='TXBUF', alu='SHRC', we=1, x='TXBIT')", "w('RA3B', 'RA4', a='TXBUF', alu='SHRC', x='TXBIT')"),
    ('rx-shift', "w('RA4S', 'SVC4', a='RXS', alu='SHRR', we=1)", "w('RA4S', 'SVC4', a='RXS', alu='SHRC', we=1)"),
]


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('--output', type=Path, required=True)
    ap.add_argument('--seeds', type=int, default=60)
    ap.add_argument('--period', type=int, default=48)
    ap.add_argument('--mutants', action='store_true')
    ap.add_argument('--only', default='')
    ap.add_argument('--mutant', default='', help='with --mutants: only the ones named here, with commas')
    ap.add_argument('--iverilog', default='iverilog')
    ap.add_argument('--vvp', default='vvp')
    ap.add_argument('--prefix', default='')
    ap.add_argument('--jobs', type=int, default=3)
    a = ap.parse_args()
    out = a.output.resolve()
    out.mkdir(parents=True, exist_ok=True)
    b = Bench(a, out)
    suite = [t for t in tests(a) if a.only in t[0]]
    vvp = b.build('core', ROOT / 'rtl/chips/palim_mcs51.sv')
    with ThreadPoolExecutor(a.jobs) as pool:
        results = list(pool.map(lambda t: b.compare(vvp, *t), suite))
    if not a.only or 'serial' in a.only:
        results += [b.serial(vvp, c) for c in SERIAL]
    bad = [r for r in results if r]
    for r in bad[:6]:
        print(r)
    if bad:
        sys.exit('FAIL: %d of %d programs' % (len(bad), len(suite)))
    print('%d programs, %d instructions compared, longest machine cycle %d clocks' % (len(suite), b.count, b.worst))
    for name, rom, cycles, ext in suite:
        coverage(rom, cycles, ext, b.covered, b.modes, b.sources)
    if not a.only and not a.mutant and a.seeds >= 60:
        missing = ['%02X' % op for op in range(256) if op not in b.covered]
        assert not missing, 'opcodes not run: ' + ' '.join(missing)
        need = [(t, m, c) for t in (0, 1) for m in (0, 1, 2) for c in (0, 1)] + [(0, 3, 0), (0, 3, 1), (1, 'TH0', 0)]
        lack = [x for x in need if x not in b.modes]
        assert not lack, 'timer overflow not seen (timer, mode, counter): %s' % lack
        lack = [(i, l) for i in range(4) for l in (0, 1) if (i, l) not in b.sources]
        assert not lack, 'interrupt not taken (source, level): %s' % lack
        print('256 opcodes run; timer overflows in every mode as timer and as counter; '
              'INT0, timer 0, INT1 and timer 1 interrupts taken on both levels')
    if a.mutants:
        chosen = [n for n in a.mutant.split(',') if n]
        rtl_list = [m for m in MUTANTS_RTL if not chosen or m[0] in chosen]
        micro_list = [m for m in MUTANTS_MICRO if not chosen or m[0] in chosen]
        short = [t for t in suite if t[0].startswith('random')][:12] + [t for t in suite if not t[0].startswith('random')]
        short.sort(key=lambda t: t[2])
        source = (ROOT / 'rtl/chips/palim_mcs51.sv').read_text(encoding='utf-8')
        micro = (ROOT / 'tools/mcs51_microcode.py').read_text(encoding='utf-8')
        alive = []

        def killed(vvp_m, tag):
            for t in short:
                if b.compare(vvp_m, tag + '_' + t[0], *t[1:], record=False):
                    return True
            return any(b.serial(vvp_m, c, tag) for c in SERIAL)

        def rtl_mutant(m):
            name, old, new = m
            assert source.count(old) == 1, name
            d = out / ('mutant_' + name)
            d.mkdir(exist_ok=True)
            (d / 'palim_mcs51.sv').write_text(source.replace(old, new), encoding='utf-8')
            return name, killed(b.build('mutant_' + name, d / 'palim_mcs51.sv'), 'mutant_' + name)

        def micro_mutant(m):
            name, old, new = m
            assert micro.count(old) == 1, name
            d = out / ('micro_' + name)
            d.mkdir(exist_ok=True)
            (d / 'mcs51_microcode.py').write_text(micro.replace(old, new), encoding='utf-8')
            (d / 'palim_mcs51.sv').write_text(source, encoding='utf-8')
            subprocess.run([sys.executable, str(d / 'mcs51_microcode.py'), '--output', str(d / 'palim_mcs51.sv')],
                           check=True, stdout=subprocess.DEVNULL)
            return name, killed(b.build('micro_' + name, d / 'palim_mcs51.sv'), 'micro_' + name)

        with ThreadPoolExecutor(a.jobs) as pool:
            done = list(pool.map(rtl_mutant, rtl_list)) + list(pool.map(micro_mutant, micro_list))
        alive = [n for n, k in done if not k]
        if alive:
            sys.exit('FAIL: mutants not rejected: ' + ' '.join(alive))
        print('PASS: %d mutants of the core and %d of the microprogram rejected' % (len(rtl_list), len(micro_list)))
    else:
        print('PASS')


if __name__ == '__main__':
    main()
