#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
"""Machine-cycle model of the 8051 for the tests of palim_mcs51.

Written from Intel's MCS 51 Microcontroller Family User's Manual (272383-002):
the instruction set with its flags, the timer/counters in their four modes,
the external interrupt flags and the interrupt sequence. One call of cycle()
is one machine cycle: the timers count and the pins are sampled first, and an
instruction takes effect at the end of its last cycle. The serial port is not
modelled; a write to SCON or SBUF sets `serial`, and the tests stop comparing
there. Where the manual gives no result the model follows palim_mcs51 and the
case is listed in docs/mcs51.md: division by zero, the upper bits of TL in
mode 0, the SFR addresses the 8051 does not have.
"""
from mcs51_asm import OPCODES

VECTORS = (0x03, 0x0B, 0x13, 0x1B, 0x23)
DEFINED = {0x80, 0x81, 0x82, 0x83, 0x87, 0x88, 0x89, 0x8A, 0x8B, 0x8C, 0x8D, 0x90, 0x98, 0x99, 0xA0, 0xA8, 0xB0,
           0xB8, 0xD0, 0xE0, 0xF0}
READ_LATCH = {'ANL', 'ORL', 'XRL', 'JBC', 'CPL', 'INC', 'DEC', 'DJNZ', 'CLR', 'SETB'}


def mix(addr, value):
    return ((addr * 257 + value + 1) * 2654435761) & 0xFFFFFFFF


def xram_reset(addr):
    return (addr * 37 + 11 + (addr >> 8)) & 0xFF


class Model:
    def __init__(self, rom, ext=None):
        self.rom = rom
        self.ext = ext or []
        self.ram = [0] * 256
        self.sfr = [0] * 128
        for a in (0x80, 0x90, 0xA0, 0xB0):
            self.sfr[a - 0x80] = 0xFF
        self.sfr[0x01] = 0x07
        self.xram = {}
        self.pc = 0
        self.cy = self.ac = self.ov = 0
        self.tf0 = self.tf1 = self.ie0 = self.ie1 = self.ti = self.ri = 0
        self.level_seen = False     # a level-activated external interrupt flag has been set
        self.i0s = self.i1s = self.t0s = self.t0p = self.t1s = self.t1p = 1
        self.snap = (0, 0, 0, 0, 0)
        self.isv_hi = self.isv_lo = 0
        self.entry = None           # (index, level) while the call to a vector runs
        self.left = 1
        self.op = None              # None: the reset sequence
        self.n = 0
        self.hash = self.xhash = 0
        self.serial = False
        self.undefined = ''         # the first thing done that the manual does not define
        self.noted = ''             # the first thing done that tools/test_mcs51_reference.py sets apart
        self.stale = [False, False]  # TL0, TL1 counted in mode 0: their upper bits are not defined
        self.events = {'P0': [], 'P1': [], 'P2': [], 'P3': [], 'W': [], 'X': []}
        self.blocked = False
        self.rd = self.wr = 0
        self.taken = 0

    # ---- registers
    @property
    def a(self):
        return self.sfr[0x60]

    @a.setter
    def a(self, v):
        self.sfr[0x60] = v & 255

    def psw(self):
        p = bin(self.a).count('1') & 1
        return self.cy << 7 | self.ac << 6 | self.sfr[0x50] & 0x3A | self.ov << 2 | p

    def tcon(self):
        return (self.tf1 << 7 | self.tf0 << 5 | self.ie1 << 3 | self.ie0 << 1 | self.sfr[0x08] & 0x55)

    def scon(self):
        return self.sfr[0x18] & 0xFC | self.ti << 1 | self.ri

    def pins(self, port):
        e = self.ext[self.n] if self.n < len(self.ext) else 0xFFFFFFFF
        v = self.sfr[port * 16] & (e >> (8 * port)) & 0xFF
        if port == 3:
            v &= ~(self.rd << 7 | self.wr << 6) & 0xFF
        return v

    def reg(self, r):
        return (self.sfr[0x50] & 0x18) | r

    def undef(self, why):
        self.undefined = self.undefined or why

    def note(self, why):
        self.noted = self.noted or why

    def setram(self, addr, v):
        if addr >= 0x80:
            self.undef('internal RAM above 7Fh')
        elif self.ram[addr] != v:
            self.events['W'].append((addr, v))
        self.hash ^= mix(addr, self.ram[addr]) ^ mix(addr, v)
        self.ram[addr] = v

    def rd_direct(self, d, latch=False):
        if d < 0x80:
            return self.ram[d]
        if d not in DEFINED:
            self.undef('register %02Xh' % d)
        if d in (0x8A, 0x8B) and self.stale[d - 0x8A]:
            self.undef('upper bits of TL in mode 0')
        if d == 0xD0:
            return self.psw()
        if d == 0x88:
            if self.level_seen:
                self.note('TCON read after a level-activated interrupt flag was set')
            return self.tcon()
        if d == 0x98:
            return self.scon()
        if d in (0x80, 0x90, 0xA0, 0xB0) and not latch:
            return self.pins((d - 0x80) >> 4)
        return self.sfr[d - 0x80]

    def wr_direct(self, d, v):
        v &= 255
        if d < 0x80:
            self.setram(d, v)
            return
        if d not in DEFINED:
            self.undef('register %02Xh' % d)
        if d in (0x80, 0x90, 0xA0, 0xB0) and self.sfr[d - 0x80] != v:
            self.events['P%d' % ((d - 0x80) >> 4)].append(v | (0xC0 if d == 0xB0 else 0))
        if d == 0x87 and v & 3:
            self.undef('idle or power-down mode')
        self.sfr[d - 0x80] = v
        if d in (0x8A, 0x8B):
            self.stale[d - 0x8A] = False
        if d == 0xD0:
            self.cy, self.ac, self.ov = v >> 7, v >> 6 & 1, v >> 2 & 1
        elif d == 0x88:
            self.tf1, self.tf0, self.ie1, self.ie0 = v >> 7, v >> 5 & 1, v >> 3 & 1, v >> 1 & 1
        elif d == 0x98:
            self.ti, self.ri = v >> 1 & 1, v & 1
            self.serial = True
        elif d == 0x99:
            self.serial = True
        elif d in (0xA8, 0xB8):
            self.blocked = True

    def bit_addr(self, b):
        return (0x20 + (b >> 3) if b < 0x80 else b & 0xF8), 1 << (b & 7)

    def rd_bit(self, b, latch=False):
        d, m = self.bit_addr(b)
        return 1 if self.rd_direct(d, latch) & m else 0

    def wr_bit(self, b, v):
        d, m = self.bit_addr(b)
        old = self.rd_direct(d, True)
        self.wr_direct(d, old | m if v else old & ~m)

    def push(self, v):
        sp = (self.sfr[1] + 1) & 255
        self.sfr[1] = sp
        self.setram(sp, v)

    def pop(self):
        sp = self.sfr[1]
        self.sfr[1] = (sp - 1) & 255
        if sp >= 0x80:
            self.undef('internal RAM above 7Fh')
        return self.ram[sp]

    def xread(self, addr):
        return self.xram.get(addr, xram_reset(addr))

    def xwrite(self, addr, v):
        self.xhash ^= mix(addr, self.xread(addr)) ^ mix(addr, v)
        self.xram[addr] = v

    # ---- arithmetic
    def add(self, x, c):
        a = self.a
        r = a + x + c
        self.cy = r >> 8
        self.ac = ((a & 15) + (x & 15) + c) >> 4
        self.ov = (((a & 127) + (x & 127) + c) >> 7) ^ self.cy
        self.a = r

    def sub(self, x, c):
        a = self.a
        r = a - x - c
        self.cy = 1 if r < 0 else 0
        self.ac = 1 if (a & 15) - (x & 15) - c < 0 else 0
        self.ov = (1 if (a & 127) - (x & 127) - c < 0 else 0) ^ self.cy
        self.a = r

    # ---- one instruction
    def execute(self):
        rom, pc = self.rom, self.pc
        op = rom[pc]
        if op not in OPCODES:
            self.pc = (pc + 1) & 0xFFFF
            self.undef('opcode A5h')
            return
        m, kinds, nbytes, _ = OPCODES[op]
        b1, b2 = rom[(pc + 1) & 0xFFFF], rom[(pc + 2) & 0xFFFF]
        self.pc = npc = (pc + nbytes) & 0xFFFF
        # read-modify-write: the latch is read when the port is the destination
        latch = m in READ_LATCH and kinds[:1] in (('dir',), ('bit',))
        rel = lambda b: (npc + (b ^ 0x80) - 0x80) & 0xFFFF

        def ri():
            v = self.ram[self.reg(op & 1)]
            if v >= 0x80 and m != 'MOVX':
                self.undef('internal RAM above 7Fh')
            return v
        operand = [b1, b2]

        def src(kind, i):
            """Value of the operand of this kind; i is the index of its byte."""
            if kind == 'A':
                return self.a
            if kind == '#':
                return operand[i]
            if kind == 'dir':
                return self.rd_direct(operand[i], latch)
            if kind == '@Ri':
                return self.ram[ri()]
            if kind == 'Rn':
                return self.ram[self.reg(op & 7)]
            raise KeyError(kind)

        def dst(kind, i, v):
            v &= 255
            if kind == 'A':
                self.a = v
            elif kind == 'dir':
                self.wr_direct(operand[i], v)
            elif kind == '@Ri':
                self.setram(ri(), v)
            elif kind == 'Rn':
                self.setram(self.reg(op & 7), v)
            else:
                raise KeyError(kind)

        k = kinds
        if m == 'NOP':
            pass
        elif m in ('ADD', 'ADDC', 'SUBB'):
            x = src(k[1], 0)
            if m == 'SUBB':
                self.sub(x, self.cy)
            else:
                self.add(x, self.cy if m == 'ADDC' else 0)
        elif m in ('ANL', 'ORL', 'XRL') and k[0] != 'C':
            i = 1 if k == ('dir', '#') else 0
            x, y = src(k[0], 0), src(k[1], i)
            dst(k[0], 0, x & y if m == 'ANL' else x | y if m == 'ORL' else x ^ y)
        elif m in ('ANL', 'ORL'):
            v = self.rd_bit(b1) ^ (1 if k[1] == '/bit' else 0)
            self.cy = self.cy & v if m == 'ANL' else self.cy | v
        elif m in ('INC', 'DEC') and k[0] != 'DPTR':
            dst(k[0], 0, src(k[0], 0) + (1 if m == 'INC' else -1))
        elif m == 'INC':
            v = (self.sfr[3] << 8 | self.sfr[2]) + 1
            self.sfr[2], self.sfr[3] = v & 255, v >> 8 & 255
        elif m == 'MOV' and k == ('DPTR', '#16'):
            self.sfr[3], self.sfr[2] = b1, b2
        elif m == 'MOV' and k == ('C', 'bit'):
            self.cy = self.rd_bit(b1)
        elif m == 'MOV' and k == ('bit', 'C'):
            self.wr_bit(b1, self.cy)
        elif m == 'MOV' and k == ('dir', 'dir'):
            self.wr_direct(b2, self.rd_direct(b1))
        elif m == 'MOV':
            i = 1 if k == ('dir', '#') else 0
            dst(k[0], 0, src(k[1], i))
        elif m == 'MOVC':
            base = npc if k[1] == '@A+PC' else self.sfr[3] << 8 | self.sfr[2]
            self.a = rom[(base + self.a) & 0xFFFF]
        elif m == 'MOVX':
            hi = self.sfr[3] if '@DPTR' in k else self.sfr[0x20]
            lo = self.sfr[2] if '@DPTR' in k else ri()
            if self.sfr[0] != 0xFF:
                self.events['P0'].append(0xFF)
                self.note('MOVX with the port 0 latch not at FFh')
            self.sfr[0] = 0xFF
            if k[0] == 'A':
                self.a = self.xread(hi << 8 | lo)
                self.events['X'].append(('r', hi << 8 | lo, self.a))
            else:
                self.xwrite(hi << 8 | lo, self.a)
                self.events['X'].append(('w', hi << 8 | lo, self.a))
        elif m == 'XCH':
            if k[1] == 'dir' and b1 in (0x80, 0x90, 0xA0, 0xB0):
                self.note('XCH A with a port')
            v = src(k[1], 0)
            old = self.a
            self.a = v
            dst(k[1], 0, old)
        elif m == 'XCHD':
            v, old = src(k[1], 0), self.a
            self.a = old & 0xF0 | v & 15
            dst(k[1], 0, v & 0xF0 | old & 15)
        elif m == 'PUSH':
            self.push(self.rd_direct(b1))
        elif m == 'POP':
            self.wr_direct(b1, self.pop())
        elif m == 'SWAP':
            self.a = self.a << 4 | self.a >> 4
        elif m == 'RL':
            self.a = self.a << 1 | self.a >> 7
        elif m == 'RR':
            self.a = self.a >> 1 | (self.a & 1) << 7
        elif m == 'RLC':
            v = self.a << 1 | self.cy
            self.cy, self.a = v >> 8, v
        elif m == 'RRC':
            v = self.a >> 1 | self.cy << 7
            self.cy, self.a = self.a & 1, v
        elif m == 'DA':
            v = self.a
            if self.ac and not self.cy and 0x94 <= v <= 0x99:
                self.note('DA A with AC set and A from 94h to 99h')
            if v & 15 > 9 or self.ac:
                v += 6
                if v > 255:
                    self.cy = 1
                v &= 255
            if v >> 4 > 9 or self.cy:
                v += 0x60
                if v > 255:
                    self.cy = 1
            self.a = v
        elif m == 'MUL':
            v = self.a * self.sfr[0x70]
            self.a, self.sfr[0x70] = v, v >> 8
            self.cy, self.ov = 0, 1 if v > 255 else 0
        elif m == 'DIV':
            x, y = self.a, self.sfr[0x70]
            self.cy, self.ov = 0, 1 if y == 0 else 0
            if not y:
                self.undef('quotient of a division by zero')
            self.a, self.sfr[0x70] = (x // y, x % y) if y else (0xFF, x)
        elif m == 'CLR' and k == ('A',):
            self.a = 0
        elif m == 'CPL' and k == ('A',):
            self.a = ~self.a
        elif m in ('CLR', 'SETB', 'CPL') and k == ('C',):
            self.cy = 0 if m == 'CLR' else 1 if m == 'SETB' else self.cy ^ 1
        elif m in ('CLR', 'SETB'):
            self.wr_bit(b1, m == 'SETB')
        elif m == 'CPL':
            self.wr_bit(b1, not self.rd_bit(b1, True))
        elif m in ('LJMP', 'LCALL'):
            if m == 'LCALL':
                self.push(npc & 255)
                self.push(npc >> 8)
            self.pc = b1 << 8 | b2
        elif m in ('AJMP', 'ACALL'):
            if m == 'ACALL':
                self.push(npc & 255)
                self.push(npc >> 8)
            self.pc = npc & 0xF800 | (op >> 5) << 8 | b1
        elif m in ('RET', 'RETI'):
            hi = self.pop()
            self.pc = hi << 8 | self.pop()
            if m == 'RETI':
                if self.isv_hi:
                    self.isv_hi = 0
                else:
                    self.isv_lo = 0
                self.blocked = True
        elif m == 'JMP':
            self.pc = ((self.sfr[3] << 8 | self.sfr[2]) + self.a) & 0xFFFF
        elif m == 'SJMP':
            self.pc = rel(b1)
        elif m in ('JC', 'JNC'):
            if self.cy == (m == 'JC'):
                self.pc = rel(b1)
        elif m in ('JZ', 'JNZ'):
            if (self.a == 0) == (m == 'JZ'):
                self.pc = rel(b1)
        elif m in ('JB', 'JNB'):
            if self.rd_bit(b1) == (m == 'JB'):
                self.pc = rel(b2)
        elif m == 'JBC':
            if self.rd_bit(b1, True):
                self.wr_bit(b1, 0)
                self.pc = rel(b2)
        elif m == 'CJNE':
            x, y = src(k[0], 0), src(k[1], 0 if k[1] == '#' or k[0] == 'A' else 1)
            self.cy = 1 if x < y else 0
            if x != y:
                self.pc = rel(operand[nbytes - 2])
        elif m == 'DJNZ':
            v = (src(k[0], 0) - 1) & 255
            dst(k[0], 0, v)
            if v:
                self.pc = rel(operand[nbytes - 2])
        else:
            raise KeyError(m)

    # ---- one machine cycle
    def timers(self):
        s, p3 = self.sfr, self.pins(3)
        tmod, tr0, tr1 = s[9], s[8] >> 4 & 1, s[8] >> 6 & 1
        m0, m1 = tmod & 3, tmod >> 4 & 3
        c0 = tr0 and (not tmod & 8 or p3 & 4) and (not tmod & 4 or self.t0p and not self.t0s)
        c1 = ((tr1 or m0 == 3) and (not tmod & 0x80 or p3 & 8) and (not tmod & 0x40 or self.t1p and not self.t1s)
              and m1 != 3)
        th0run = m0 == 3 and tr1
        if c0 and m0 == 0:
            self.stale[0] = True
        if c1 and m1 == 0:
            self.stale[1] = True
        if c0:
            old = s[0x0A]
            s[0x0A] = (old + 1) & 255
            if (old & 31 == 31) if m0 == 0 else old == 255:
                if m0 < 2:
                    s[0x0C] = (s[0x0C] + 1) & 255
                    if s[0x0C] == 0:
                        self.tf0 = 1
                else:
                    if m0 == 2:
                        s[0x0A] = s[0x0C]
                    self.tf0 = 1
        if c1:
            old = s[0x0B]
            s[0x0B] = (old + 1) & 255
            if (old & 31 == 31) if m1 == 0 else old == 255:
                over = True
                if m1 < 2:
                    s[0x0D] = (s[0x0D] + 1) & 255
                    over = s[0x0D] == 0
                else:
                    s[0x0B] = s[0x0D]
                if over and m0 != 3:
                    self.tf1 = 1
        if th0run:
            s[0x0C] = (s[0x0C] + 1) & 255
            if s[0x0C] == 0:
                self.tf1 = 1
        # the pins, once in the cycle
        i0, i1 = p3 >> 2 & 1, p3 >> 3 & 1
        self.ie0 = (self.ie0 or (self.i0s and not i0)) if s[8] & 1 else 1 - i0
        self.ie1 = (self.ie1 or (self.i1s and not i1)) if s[8] & 4 else 1 - i1
        self.ie0, self.ie1 = int(bool(self.ie0)), int(bool(self.ie1))
        if self.ie0 and not s[8] & 1 or self.ie1 and not s[8] & 4:
            self.level_seen = True
        self.i0s, self.i1s = i0, i1
        self.t0p, self.t0s, self.t1p, self.t1s = self.t0s, p3 >> 4 & 1, self.t1s, p3 >> 5 & 1

    def cycle(self):
        """One machine cycle; returns True when an instruction or a vector call ended in it."""
        self.timers()
        if self.left > 1:
            self.left -= 1
            if self.left == 1 and self.op in (0xE0, 0xE2, 0xE3):
                self.rd = 1
            if self.left == 1 and self.op in (0xF0, 0xF2, 0xF3):
                self.wr = 1
            self.snap = (self.ie0, self.tf0, self.ie1, self.tf1, self.ri | self.ti)
            self.n += 1
            return False
        ie, ip = self.sfr[0x28], self.sfr[0x38]
        hi, lo = self.isv_hi, self.isv_lo
        self.blocked = False
        if self.entry:
            idx, level = self.entry
            if level:
                self.isv_hi = hi = 1
            else:
                self.isv_lo = lo = 1
            if idx == 0 and self.sfr[8] & 1:
                self.ie0 = 0
            elif idx == 1:
                self.tf0 = 0
            elif idx == 2 and self.sfr[8] & 4:
                self.ie1 = 0
            elif idx == 3:
                self.tf1 = 0
            pre = (self.ie0, self.tf0, self.ie1, self.tf1, self.ri | self.ti)
            self.push(self.pc & 255)
            self.push(self.pc >> 8)
            self.pc = VECTORS[idx]
            self.entry = None
        else:
            pre = (self.ie0, self.tf0, self.ie1, self.tf1, self.ri | self.ti)
            if self.op is not None:
                self.execute()
        self.rd = self.wr = 0
        req = [f and ie >> i & 1 and ie >> 7 for i, f in enumerate(self.snap)]
        rh = [i for i in range(5) if req[i] and ip >> i & 1]
        rl = [i for i in range(5) if req[i] and not ip >> i & 1]
        self.snap = pre
        self.taken = 0
        if not self.blocked:
            if rh and not hi:
                self.entry = (rh[0], 1)
            elif rl and not rh and not hi and not lo:
                self.entry = (rl[0], 0)
        if self.entry:
            self.left, self.op, self.taken = 2, None, 1
        else:
            self.op = self.rom[self.pc]
            self.left = OPCODES[self.op][3] if self.op in OPCODES else 1
        self.n += 1
        return True

    def line(self):
        s = self.sfr
        f = [self.n, self.pc, s[0x60], s[0x70], self.psw(), s[1], s[2], s[3], s[0], s[0x10], s[0x20], s[0x30],
             self.tcon(), s[9], s[0x0A], s[0x0C], s[0x0B], s[0x0D], s[0x28], s[0x38], self.hash, self.xhash,
             self.taken]
        return '%d %04x ' % (f[0], f[1]) + ' '.join('%02x' % v for v in f[2:20]) + ' %08x %08x %d' % tuple(f[20:])


def run(rom, cycles, ext=None, defined=False):
    """Trace lines of `cycles` machine cycles after reset, one for each instruction.

    With defined set the run also ends before the first instruction that does something
    the manual leaves undefined or that the differential test sets apart (noted), and
    the events of that instruction are dropped."""
    m = Model(rom, ext)
    m.n = 1
    m.op = rom[0]
    m.left = OPCODES[m.op][3] if m.op in OPCODES else 1
    out = [m.line()]
    # for each event: address of its instruction, machine cycle, whether it is a vector call, SP before
    m.marks = dict((k, []) for k in m.events)
    while m.n < cycles:
        before = dict((k, len(v)) for k, v in m.events.items())
        mark = (m.pc, m.n, bool(m.entry), m.sfr[1])
        ended = m.cycle()
        for k, v in m.events.items():
            m.marks[k] += [mark] * (len(v) - len(m.marks[k]))
        if m.serial or defined and (m.undefined or m.noted):
            for k, v in m.events.items():
                del v[before[k]:]
            break
        if ended:
            out.append(m.line())
    m.stopped = m.serial or bool(defined and (m.undefined or m.noted))
    return out, m
