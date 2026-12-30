#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
"""Microprogram of palim_mcs51: source, placement and the tables in the RTL.

    python tools/mcs51_microcode.py [--output rtl/chips/palim_mcs51.sv] [--listing FILE] [--check]

The microprogram is written below as a list of words. A word names the internal
RAM cell it addresses, what goes on the bus, the adder function, where the sum
goes and the word that follows. Words 100h-1FFh hold the first word of each
opcode. The tables are written into the RTL file between two marker lines;
--check fails if the RTL does not hold what this file generates.

Word, 44 bits:
  [8:0]   next   following word
  [13:9]  cs     0 next, 1 end of machine cycle, 2 dispatch on the opcode,
                 3 next + OPX, 4.. next + a condition
  [15:14] asel   RAM address: 0 {1,c}, 1 AD, 2 {1,c[7:3],AD[2:0]}, 3 register of the opcode
  [23:16] c      constant of the address
  [26:24] bus    0 zero, 1 RAM, 2 program byte, 3 PCL, 4 PCH, 5 RAM or port pins, 6 port 0 pins
  [30:27] alu    adder function
  [33:31] f      flags taken from the sum
  [35:34] t      T: 0 keep, 1 sum, 2 bus, 3 bus and PC + 1
  [38:36] ad     0 keep; AD from the bus as 1 direct (and PC + 1), 2 indirect, 3 bit address;
                 4 AD = register of the opcode; 5 PCL = sum, 6 PCH = sum, 7 PCH[2:0] = opcode[7:5]
  [39]    we     RAM write of the sum
  [43:40] x      first words: {two-cycle, OPX}; shared words: a strobe

The opcodes x8h-xFh, which differ only in the register, share the first word
1x8h; 1x9h-1xFh hold shared words.
"""
import argparse
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DEFAULT = ROOT / 'rtl/chips/palim_mcs51.sv'

# RAM cells the microprogram names: page 100h (c7 = 0) and the SFR page 180h (c7 = 1).
CELL = {'MASK': 0x00, 'K07': 0x0F, 'K06': 0x10, 'K60': 0x11, 'KFF': 0x12, 'K0F': 0x13,
        'TXBUF': 0x19, 'RXS': 0x1A, 'VEC0': 0x20, 'VEC1': 0x21, 'VEC2': 0x22, 'VEC3': 0x23, 'VEC4': 0x24,
        'TMP': 0x28, 'TMP2': 0x29, 'TMPM': 0x2A, 'TMPH': 0x2B}
SFR = {'P0': 0x80, 'SP': 0x81, 'DPL': 0x82, 'DPH': 0x83, 'PCON': 0x87, 'TCON': 0x88, 'TMOD': 0x89, 'TL0': 0x8A,
       'TL1': 0x8B, 'TH0': 0x8C, 'TH1': 0x8D, 'P1': 0x90, 'SCON': 0x98, 'SBUF': 0x99, 'P2': 0xA0, 'IE': 0xA8,
       'P3': 0xB0, 'IP': 0xB8, 'PSW': 0xD0, 'ACC': 0xE0, 'B': 0xF0}
CELL.update(SFR)
RAM_INIT = {0x100 + i: 1 << i for i in range(8)}
RAM_INIT.update({0x10F: 0x07, 0x110: 0x06, 0x111: 0x60, 0x112: 0xFF, 0x113: 0x0F,
                 0x120: 0x03, 0x121: 0x0B, 0x122: 0x13, 0x123: 0x1B, 0x124: 0x23})

BUS = {'0': 0, 'ram': 1, 'rom': 2, 'pcl': 3, 'pch': 4, 'ramp': 5, 'p0': 6}
ALU = {'PASSB': 0, 'INCB': 1, 'DECB': 2, 'ADD': 3, 'ADDC': 4, 'ADDK': 5, 'SUB': 6, 'SUBB': 7, 'AND': 8, 'OR': 9,
       'XOR': 10, 'ADDT7': 11, 'SHRC': 12, 'SHR0': 13, 'SHRK': 14, 'SHRR': 15}
# f: 1 Z, K and H only; 2 CY, AC, OV of an addition; 3 of a subtraction; 4 CY = carry; 5 CY = not carry;
# 6 OV = carry; 7 CY = CY or carry
TLD = {None: 0, 'sum': 1, 'bus': 2, 'buspc': 3}
ALD = {None: 0, 'dir': 1, 'ind': 2, 'bit': 3, 'reg': 4, 'PCL': 5, 'PCH': 6, 'PCPG': 7}
COND = ['-', 'TICK', 'DISP', 'MW', 'Z', 'K', 'CY', 'T7', 'T0', 'DAL', 'DAH', 'ARMED', 'CYC0', 'COUNT0', 'COUNT1',
        'RARE', 'OVF0P', 'OVF1P', 'TH0RUN', 'TXEV', 'RXEV', 'T0M1', 'T0M0', 'T1M1', 'RXLAST', 'RXOK', 'IDX0',
        'IDX1', 'IDX2', 'LOOP', 'IR4', 'OPX2']
STROBE = ['-', 'SAMPLE', 'T0INC', 'T1INC', 'TF0SET', 'T1OVF', 'TF1SET', 'INTACK', 'RETI', 'BUSRD', 'BUSWR',
          'XHLD', 'TXBIT', 'LOOP', 'RXWR', 'ARM3']

words = {}
order = []


def w(label, go, a=None, bus='0', alu='PASSB', f=0, t=None, ad=None, we=0, pc=0, x=0):
    """One word. go: a label, 'END', 'DISP', ('if', COND, FALSE, TRUE) or ('mw', [8 labels])."""
    assert label not in words, label
    if ad == 'dir':
        assert pc, label
    elif pc:
        assert t in (None, 'bus'), label
        t = 'buspc'
    words[label] = dict(go=go, a=a, bus=bus, alu=alu, f=f, t=t, ad=ad, we=we, x=x)
    order.append(label)


def entry(op, go, multi=0, opx=0, **k):
    """First word of an opcode; given once for the eight opcodes of a register form."""
    assert op & 15 <= 8, op
    w('E_%02X' % op, go, x=(8 if multi else 0) | opx, **k)


def build():
    # ---- reset: the SFR cells take their reset values; the hardware registers reset on their own
    w('RST0', 'RST1', t='bus')
    zero = ['ACC', 'B', 'PSW', 'DPL', 'DPH', 'TCON', 'TMOD', 'TL0', 'TL1', 'TH0', 'TH1', 'SCON', 'IE', 'IP', 'PCON']
    ones = ['P0', 'P1', 'P2', 'P3']
    n = 1
    for r in zero:
        w('RST%d' % n, 'RST%d' % (n + 1), a=r, we=1)
        n += 1
    for r in ones:
        w('RST%d' % n, 'RST%d' % (n + 1), a=r, alu='DECB', we=1)
        n += 1
    w('RST%d' % n, 'RSTSP', a='K07')
    w('RSTSP', 'END0', a='SP', bus='ram', we=1)

    # ---- the end of every machine cycle, then the once-a-cycle service
    w('END0', 'END')
    w('SVC0', ('if', 'COUNT0', 'SVC1', 'SVC0A'), a='TL0')
    w('SVC0A', 'SVC1', a='TL0', bus='ram', alu='INCB', we=1, x='T0INC')
    w('SVC1', ('if', 'COUNT1', 'SVC3', 'SVC1A'), a='TL1')
    w('SVC1A', 'SVC3', a='TL1', bus='ram', alu='INCB', we=1, x='T1INC')
    w('SVC3', ('if', 'RARE', 'SVC4', 'RA0'), x='SAMPLE')
    w('SVC4', 'DISP', a='ACC', t='bus')
    # timer 0 overflowed out of TL0
    w('RA0', ('if', 'OVF0P', 'RA1', 'RA0M'), a='TH0')
    w('RA0M', ('if', 'T0M1', 'RA0_01', 'RA0_23'), a='TH0')
    w('RA0_01', 'RA0_01B', a='TH0', bus='ram', alu='INCB', we=1, f=1)
    w('RA0_01B', ('if', 'K', 'RA1', 'RA0_TF'))
    w('RA0_TF', 'RA1', x='TF0SET')
    w('RA0_23', ('if', 'T0M0', 'RA0_2', 'RA0_TF'), a='TH0')
    w('RA0_2', 'RA1', a='TL0', bus='ram', we=1, x='TF0SET')
    # timer 1 overflowed out of TL1
    w('RA1', ('if', 'OVF1P', 'RA2', 'RA1M'), a='TH1')
    w('RA1M', ('if', 'T1M1', 'RA1_01', 'RA1_2'), a='TH1')
    w('RA1_01', 'RA1_01B', a='TH1', bus='ram', alu='INCB', we=1, f=1)
    w('RA1_01B', ('if', 'K', 'RA2', 'RA1_OV'))
    w('RA1_OV', 'RA2', x='T1OVF')
    w('RA1_2', 'RA2', a='TL1', bus='ram', we=1, x='T1OVF')
    # TH0 as the second 8-bit timer of mode 3
    w('RA2', ('if', 'TH0RUN', 'RA3', 'RA2A'), a='TH0')
    w('RA2A', 'RA2B', a='TH0', bus='ram', alu='INCB', we=1, f=1)
    w('RA2B', ('if', 'K', 'RA3', 'RA2C'))
    w('RA2C', 'RA3', x='TF1SET')
    # serial port: next transmit bit, received bit
    w('RA3', ('if', 'TXEV', 'RA4', 'RA3A'), a='TXBUF')
    w('RA3A', 'RA3B', a='TXBUF', bus='ram', t='bus')
    w('RA3B', 'RA4', a='TXBUF', alu='SHRC', we=1, x='TXBIT')
    w('RA4', ('if', 'RXEV', 'SVC4', 'RA4A'), a='RXS')
    w('RA4A', ('if', 'RXLAST', 'RA4S', 'RA4L'), a='RXS', bus='ram', t='bus')
    w('RA4S', 'SVC4', a='RXS', alu='SHRR', we=1)
    w('RA4L', ('if', 'RXOK', 'SVC4', 'RA4W'))
    w('RA4W', 'SVC4', a='SBUF', alu='ADD', we=1, x='RXWR')

    # ---- operand chains. At a first word the bus can show ACC and T is zero.
    FACC = ['FA_ADD', 'FA_ADDC', 'FA_SUBB', 'FA_ANL', 'FA_ORL', 'FA_XRL', 'FA_MOV', 'XC1']
    w('FA_ADD', 'END', a='ACC', bus='ram', alu='ADD', f=2, we=1)
    w('FA_ADDC', 'END', a='ACC', bus='ram', alu='ADDC', f=2, we=1)
    w('FA_SUBB', 'END', a='ACC', bus='ram', alu='SUBB', f=3, we=1)
    w('FA_ANL', 'END', a='ACC', bus='ram', alu='AND', we=1)
    w('FA_ORL', 'END', a='ACC', bus='ram', alu='OR', we=1)
    w('FA_XRL', 'END', a='ACC', bus='ram', alu='XOR', we=1)
    w('FA_MOV', 'END', a='ACC', alu='ADD', we=1)
    w('XC1', 'XC2', a='TMP', bus='ram', we=1)
    w('XC2', 'XC3', a='ACC', alu='ADD', we=1)
    w('XC3', 'XC4', a='TMP')
    w('XC4', 'FD_MOV', bus='ram', t='bus')
    w('CH_T', ('mw', FACC), a='ACC', bus='ramp', t='bus')
    w('CH_AD_T', 'CH_T', a='AD')
    w('CH_IND_T', 'CH_AD_T', bus='ram', ad='ind')
    FAD = ['FD_INC', 'FD_DEC', 'FD_MOV', 'FD_ANL', 'FD_ORL', 'FD_XRL', 'END0', 'END0']
    w('FD_INC', 'END', a='AD', bus='ram', alu='INCB', we=1)
    w('FD_DEC', 'END', a='AD', bus='ram', alu='DECB', we=1)
    w('FD_MOV', 'END', a='AD', alu='ADD', we=1)
    w('FD_ANL', 'END', a='AD', bus='ram', alu='AND', we=1)
    w('FD_ORL', 'END', a='AD', bus='ram', alu='OR', we=1)
    w('FD_XRL', 'END', a='AD', bus='ram', alu='XOR', we=1)
    w('CH_AD_F', ('mw', FAD), a='AD')
    w('CH_IND_F', 'CH_AD_F', bus='ram', ad='ind')
    w('CH_TA', ('mw', FAD), a='AD', bus='ram', t='bus')

    for base, name, opx in ((0x20, 'FA_ADD', 0), (0x30, 'FA_ADDC', 1), (0x90, 'FA_SUBB', 2), (0x50, 'FA_ANL', 3),
                            (0x40, 'FA_ORL', 4), (0x60, 'FA_XRL', 5), (0xE0, 'FA_MOV', 6), (0xC0, 'XC1', 7)):
        if base == 0xE0:
            entry(0x74, name, a='ACC', bus='rom', t='bus', pc=1)
        elif base != 0xC0:
            entry(base + 4, name, a='ACC', bus='rom', t='bus', pc=1)
        entry(base + 5, 'CH_AD_T', opx=opx, bus='rom', ad='dir', pc=1)
        for i in (0, 1):
            entry(base + 6 + i, 'CH_IND_T', opx=opx, a='REG')
        for r in (0,):
            entry(base + 8 + r, 'CH_T', opx=opx, a='REG', ad='reg')

    # ---- INC, DEC
    entry(0x04, 'END', a='ACC', bus='ram', alu='INCB', we=1)
    entry(0x14, 'END', a='ACC', bus='ram', alu='DECB', we=1)
    for base, opx, name in ((0x00, 0, 'FD_INC'), (0x10, 1, 'FD_DEC')):
        entry(base + 5, 'CH_AD_F', opx=opx, bus='rom', ad='dir', pc=1)
        for i in (0, 1):
            entry(base + 6 + i, 'CH_IND_F', opx=opx, a='REG')
        for r in (0,):
            entry(base + 8 + r, name, a='REG', ad='reg')

    # ---- MOV
    w('MDA1', 'FD_MOV', bus='ram', t='bus')
    w('MIA1', 'FD_MOV', bus='ram', ad='ind')
    entry(0xF5, 'MDA1', a='ACC', bus='rom', ad='dir', pc=1)
    for i in (0, 1):
        entry(0xF6 + i, 'MIA1', a='REG', bus='ram', t='bus')
        entry(0x76 + i, 'MIA1', a='REG', bus='rom', t='bus', pc=1)
    for r in (0,):
        entry(0xF8 + r, 'FD_MOV', bus='ram', t='bus', ad='reg')
        entry(0x78 + r, 'FD_MOV', bus='rom', t='bus', ad='reg', pc=1)
        entry(0xA8 + r, 'MRD1', multi=1, bus='rom', ad='dir', pc=1)
        entry(0x88 + r, 'MDA1', multi=1, a='REG', bus='rom', ad='dir', pc=1)
    entry(0x75, 'MDI1', multi=1, bus='rom', ad='dir', pc=1)
    w('MDI1', 'MDI2', pc=1)
    w('MDI2', 'FD_MOV', bus='rom', t='bus')
    w('MRD1', 'MRD2', a='AD')
    w('MRD2', 'FD_MOV', bus='ramp', t='bus', ad='reg')
    for i in (0, 1):
        entry(0x86 + i, 'MDR1', multi=1, a='REG')
        entry(0xA6 + i, 'MID1', multi=1, bus='rom', ad='dir', pc=1)
    w('MDR1', 'MDR2', bus='ram', ad='ind')
    w('MDR2', 'MDR3', a='AD')
    w('MDR3', 'MDR4', bus='ram', t='bus')
    w('MDR4', 'FD_MOV', bus='rom', ad='dir', pc=1)
    w('MID1', 'MID2', a='AD')
    w('MID2', 'MID3', bus='ramp', t='bus', ad='reg')
    w('MID3', 'MIA1', a='AD')
    entry(0x85, 'MDD1', multi=1, bus='rom', ad='dir', pc=1)
    w('MDD1', 'MDD2', a='AD')
    w('MDD2', 'MDD3', bus='ramp', t='bus')
    w('MDD3', 'FD_MOV', bus='rom', ad='dir', pc=1)
    entry(0x90, 'MDP1', multi=1, a='DPH', bus='rom', we=1, pc=1)
    w('MDP1', 'MDP2', pc=1)
    w('MDP2', 'END0', a='DPL', bus='rom', we=1)

    # ---- ANL, ORL, XRL on a direct byte
    for op, opx in ((0x52, 3), (0x42, 4), (0x62, 5)):
        entry(op, 'CH_TA', opx=opx, a='ACC', bus='rom', ad='dir', pc=1)
        entry(op + 1, 'LDI1', multi=1, opx=opx, bus='rom', ad='dir', pc=1)
    w('LDI1', 'LDI2', a='AD', pc=1)
    w('LDI2', ('mw', FAD), a='AD', bus='rom', t='bus')

    # ---- stack
    entry(0xC0, 'PU1', multi=1, bus='rom', ad='dir', pc=1)
    w('PU1', 'PU2', a='AD')
    w('PU2', 'PU3', a='SP', bus='ramp', t='bus')
    w('PU3', 'PU4', a='SP', bus='ram', alu='INCB', we=1)
    w('PU4', 'MIA1', a='SP')
    entry(0xD0, 'PO1', multi=1, a='SP')
    w('PO1', 'MDR2', a='SP', bus='ram', alu='DECB', we=1, ad='ind')

    # ---- bits
    BIT = ['B_SET', 'B_CLR', 'B_CPL', 'B_J', 'B_C', 'B_NC', 'B_PUT', 'B_JBC']
    w('BIT1', 'BIT2', a=('lo', 'MASK'), bus='rom', ad='bit')
    w('BIT2', ('mw', BIT), a='AD', bus='ram', t='bus')
    w('B_SET', 'END', a='AD', bus='ram', alu='OR', we=1)
    w('B_CLR', 'B_CLR2', a='AD', alu='DECB', t='sum')
    w('B_CLR2', 'END', a='AD', bus='ram', alu='AND', we=1)
    w('B_CPL', 'END', a='AD', bus='ram', alu='XOR', we=1)
    w('B_C', 'B_C2', bus='ramp', alu='AND', t='sum')
    w('B_C2', 'END', alu='SUB', f=5)
    w('B_NC', 'B_NC2', bus='ramp', alu='AND', t='sum')
    w('B_NC2', 'END', alu='SUB', f=4)
    w('B_PUT', ('if', 'CY', 'B_CLR', 'B_SET'), a='AD')
    w('B_J', ('if', 'IR4', 'B_JB', 'B_JNB'), bus='ramp', alu='AND', f=1)
    w('B_JB', ('if', 'Z', 'REL1', 'SKIP1'))
    w('B_JNB', ('if', 'Z', 'SKIP1', 'REL1'))
    w('B_JBC', 'B_JBC2', a='AD', bus='ram', alu='AND', f=1)
    w('B_JBC2', ('if', 'Z', 'B_JBC3', 'SKIP1'), a='AD', alu='DECB', t='sum')
    w('B_JBC3', 'REL1', a='TMP', bus='ram', alu='AND', we=1)
    for op, opx, multi in ((0xD2, 0, 0), (0xC2, 1, 0), (0xB2, 2, 0), (0xA2, 4, 0), (0x92, 6, 1), (0x20, 3, 1),
                           (0x30, 3, 1), (0x10, 7, 1)):
        entry(op, 'BIT1', multi=multi, opx=opx, bus='rom', ad='dir', pc=1)
    entry(0x82, ('if', 'CY', 'END0', 'BIT1'), multi=1, opx=4, bus='rom', ad='dir', pc=1)
    entry(0x72, ('if', 'CY', 'BIT1', 'END0'), multi=1, opx=4, bus='rom', ad='dir', pc=1)
    entry(0xB0, ('if', 'CY', 'END0', 'BIT1'), multi=1, opx=5, bus='rom', ad='dir', pc=1)
    entry(0xA0, ('if', 'CY', 'BIT1', 'END0'), multi=1, opx=5, bus='rom', ad='dir', pc=1)
    entry(0xC3, 'END', f=4)
    entry(0xD3, 'END', f=5)
    entry(0xB3, ('if', 'CY', 'SETC', 'CLRC'))
    w('SETC', 'END', f=5)
    w('CLRC', 'END', f=4)

    # ---- relative jumps. The instructions that still owe a write have OPX bit 2 set.
    w('REL1', 'REL2', bus='rom', t='bus', pc=1)
    w('REL2', 'REL3', bus='pcl', alu='ADD', ad='PCL', f=1)
    w('REL3', ('if', 'T7', 'REL4P', 'REL4N'), t='bus')
    w('REL4P', ('if', 'OPX2', 'END0', 'CT1'), bus='pch', alu='ADDK', ad='PCH')
    w('REL4N', 'REL4P', alu='DECB', t='sum')
    w('SKIP1', 'END0', pc=1)
    w('CT1', 'CT2', a='TMP')
    w('CT2', 'FD_MOV', bus='ram', t='bus')
    entry(0x40, ('if', 'CY', 'SKIP1', 'REL1'), multi=1)
    entry(0x50, ('if', 'CY', 'REL1', 'SKIP1'), multi=1)
    entry(0x60, 'JZ1', multi=1, bus='ram', f=1)
    entry(0x70, 'JNZ1', multi=1, bus='ram', f=1)
    w('JZ1', ('if', 'Z', 'SKIP1', 'REL1'))
    w('JNZ1', ('if', 'Z', 'REL1', 'SKIP1'))
    entry(0x80, 'REL2', multi=1, bus='rom', t='bus', pc=1)
    w('CJ1', 'JNZ1', bus='ram', alu='SUB', f=5)
    entry(0xB4, 'CJ1', multi=1, a='ACC', bus='rom', t='bus', pc=1)
    entry(0xB5, 'CJD1', multi=1, bus='rom', ad='dir', pc=1)
    w('CJD1', 'CJD2', a='AD')
    w('CJD2', 'CJ1', a='ACC', bus='ramp', t='bus')
    for i in (0, 1):
        entry(0xB6 + i, 'CJI1', multi=1, a='REG', bus='rom', t='bus', pc=1)
    w('CJI1', 'CJI2', bus='ram', ad='ind')
    w('CJI2', 'CJ1', a='AD')
    for r in (0,):
        entry(0xB8 + r, 'CJ1', multi=1, a='REG', bus='rom', t='bus', pc=1)
        entry(0xD8 + r, 'DJ1', multi=1, a='REG', ad='reg')
    w('DJ1', 'JNZ1', a='AD', bus='ram', alu='DECB', f=1, we=1)
    entry(0xD5, 'DJD1', multi=1, opx=4, bus='rom', ad='dir', pc=1)
    w('DJD1', 'DJD2', a='AD')
    w('DJD2', 'DJD3', bus='ram', alu='DECB', f=1, t='sum')
    w('DJD3', ('if', 'Z', 'REL1', 'SKIPC'), a='TMP', alu='ADD', we=1)
    w('SKIPC', 'CT1', pc=1)

    # ---- absolute jumps, calls, returns, interrupt entry
    entry(0x02, 'LJ1', multi=1, bus='rom', t='bus', pc=1)
    w('LJ1', 'LJ2')
    w('LJ2', 'LJ3', bus='rom', ad='PCL')
    w('LJ3', 'END0', alu='ADD', ad='PCH')
    w('AJ1', 'AJ2', bus='rom', ad='PCL')
    w('AJ2', 'END0', ad='PCPG')
    w('PP1', 'PP2', a='SP')
    w('PP2', 'PP3', a='SP', bus='ram', alu='INCB', we=1)
    w('PP3', 'PP4', a='SP')
    w('PP4', 'PP5', bus='ram', ad='ind')
    w('PP5', 'PP6', a='AD', bus='pcl', we=1)
    w('PP6', 'PP7', a='SP')
    w('PP7', 'PP8', a='SP', bus='ram', alu='INCB', we=1)
    w('PP8', 'PP9', a='SP')
    w('PP9', 'PP10', bus='ram', ad='ind')
    w('PP10', ('if', 'IR4', 'IV0', 'PP11'), a='AD', bus='pch', we=1)
    w('PP11', ('if', 'OPX2', 'LC1', 'AC1'), a='TMP')
    entry(0x12, 'LC0A', multi=1, opx=0, pc=1)
    w('LC0A', 'LC0B', bus='rom', t='bus', pc=1)
    w('LC0B', 'PP1', a='TMP', bus='rom', we=1)
    w('LC1', 'LC2', a='TMP', alu='ADD', ad='PCH')
    w('LC2', 'END0', bus='ram', ad='PCL')
    w('AC0', 'PP1', a='TMP', bus='rom', we=1)
    w('AC1', 'AJ2', bus='ram', ad='PCL')
    for page in range(8):
        entry(page * 0x20 + 0x01, 'AJ1', multi=1, pc=1)
        entry(page * 0x20 + 0x11, 'AC0', multi=1, opx=4, pc=1)
    entry(0x00, ('if', 'ARMED', 'END0', 'IN0'), opx=2)
    w('IN0', ('if', 'CYC0', 'END0', 'IN1'))
    w('IN1', 'PP1', x='INTACK')
    w('IV0', ('if', 'IDX2', 'IV0A', 'IV_4'))
    w('IV0A', ('if', 'IDX1', 'IV0B', 'IV0C'))
    w('IV0B', ('if', 'IDX0', 'IV_0', 'IV_1'))
    w('IV0C', ('if', 'IDX0', 'IV_2', 'IV_3'))
    for i in range(5):
        w('IV_%d' % i, 'IVL', a='VEC%d' % i)
    w('IVL', 'IVH', bus='ram', ad='PCL')
    w('IVH', 'END0', ad='PCH')
    entry(0x22, 'RT1', multi=1, opx=0, a='SP')
    entry(0x32, 'RT1', multi=1, opx=1, a='SP')
    w('RT1', 'RT2', a='SP', bus='ram', alu='DECB', we=1, ad='ind')
    w('RT2', 'RT3', a='AD')
    w('RT3', 'RT4', a='SP', bus='ram', ad='PCH')
    w('RT4', 'RT5', a='SP', bus='ram', alu='DECB', we=1, ad='ind')
    w('RT5', 'RT6', a='AD')
    w('RT6', ('if', 'IR4', 'END0', 'ENDR'), bus='ram', ad='PCL')
    w('ENDR', 'END', x='RETI')
    entry(0x73, 'JD1', multi=1, a='DPL', bus='ram', t='bus')
    w('JD1', 'JD2', a='DPH', bus='ram', alu='ADD', ad='PCL', f=1)
    w('JD2', 'JD3', a='DPH', t='bus')
    w('JD3', 'END0', bus='ram', alu='ADDK', ad='PCH')

    # ---- MOVC: the program counter is kept in two cells while it addresses the table
    entry(0x93, 'MC1', multi=1, bus='ram', t='bus')
    w('MC1', 'MC2', a='TMP', bus='pcl', we=1)
    w('MC2', 'MC3', a='TMP2', bus='pch', we=1)
    w('MC3', 'MC4', a='DPL')
    w('MC4', 'MC5', a='DPH', bus='ram', alu='ADD', ad='PCL', f=1)
    w('MC5', 'MC6', a='DPH', t='bus')
    w('MC6', 'MC7', bus='ram', alu='ADDK', ad='PCH')
    w('MC7', 'MC8')
    w('MC8', 'MC9', a='ACC', bus='rom', we=1)
    w('MC9', 'MC10', a='TMP')
    w('MC10', 'MC11', a='TMP2', bus='ram', ad='PCL')
    w('MC11', 'END0', bus='ram', ad='PCH')
    entry(0x83, 'MP1', multi=1, bus='ram', t='bus')
    w('MP1', 'MP2', a='TMP', bus='pcl', we=1)
    w('MP2', 'MP3', a='TMP2', bus='pch', we=1)
    w('MP3', 'MP4', bus='pcl', alu='ADD', ad='PCL', f=1)
    w('MP4', 'MP5', t='bus')
    w('MP5', 'MC7', bus='pch', alu='ADDK', ad='PCH')

    # ---- DPTR, MOVX
    entry(0xA3, 'ID1', multi=1, a='DPL')
    w('ID1', 'ID2', a='DPL', bus='ram', alu='INCB', f=1, we=1)
    w('ID2', 'ID3', a='DPH')
    w('ID3', 'END', a='DPH', bus='ram', alu='ADDK', we=1)
    entry(0xE0, 'XD1', multi=1, a='DPL')
    w('XD1', 'XD2', a='DPH', bus='ram', ad='ind')
    w('XD2', 'XR1', bus='ram', x='XHLD')
    w('XR1', 'XR2', a='P0', alu='DECB', we=1)
    w('XR2', 'XR3', x='BUSRD')
    w('XR3', 'END', a='ACC', bus='p0', we=1)
    w('XI1', 'XD2', a='P2', bus='ram', ad='ind')
    entry(0xF0, 'XWD1', multi=1, a='DPL')
    w('XWD1', 'XWD2', a='DPH', bus='ram', ad='ind')
    w('XWD2', 'XW1', bus='ram', x='XHLD')
    w('XW1', 'XW2', a='P0', alu='DECB', we=1)
    w('XW2', 'XW3', a='ACC')
    w('XW3', 'XW4', bus='ram', t='bus')
    w('XW4', 'END0', x='BUSWR')
    w('XWI1', 'XWD2', a='P2', bus='ram', ad='ind')
    for i in (0, 1):
        entry(0xE2 + i, 'XI1', multi=1, a='REG')
        entry(0xF2 + i, 'XWI1', multi=1, a='REG')

    # ---- accumulator alone
    entry(0x23, 'RL1', a='ACC', bus='ram', t='bus')
    w('RL1', 'END', a='ACC', bus='ram', alu='ADDT7', we=1)
    entry(0x33, 'RLC1', a='ACC', bus='ram', t='bus')
    w('RLC1', 'END', a='ACC', bus='ram', alu='ADDC', f=4, we=1)
    entry(0x03, 'RR1', bus='ram', t='bus')
    w('RR1', 'END', a='ACC', alu='SHR0', we=1)
    entry(0x13, 'RRC1', bus='ram', t='bus')
    w('RRC1', 'END', a='ACC', alu='SHRC', f=4, we=1)
    entry(0xC4, 'SW1', bus='ram', t='bus')
    w('SW1', 'SW2', alu='SHR0', t='sum')
    w('SW2', 'SW3', alu='SHR0', t='sum')
    w('SW3', 'RR1', alu='SHR0', t='sum')
    entry(0xE4, 'END', a='ACC', we=1)
    entry(0xF4, 'CPL1', bus='ram', t='bus')
    w('CPL1', 'END', a='ACC', alu='DECB', we=1)
    entry(0xD4, 'DA1', a='K06', bus='ram', t='bus')
    w('DA1', 'DA2', a='K06', bus='ram', alu='ADD', f=1)
    w('DA2', ('if', 'DAL', 'DA4', 'DA3'), a='K06')
    w('DA3', 'DA4', bus='ram', alu='ADD', f=7, t='sum')
    w('DA4', 'DA5', a='K60')
    w('DA5', 'DA6', a='K60', bus='ram', alu='ADD', f=1)
    w('DA6', ('if', 'DAH', 'FD_ACC', 'DA7'), a='K60')
    w('DA7', 'FD_ACC', bus='ram', alu='ADD', f=7, t='sum')
    w('FD_ACC', 'END', a='ACC', alu='ADD', we=1)
    for i in (0, 1):
        entry(0xD6 + i, 'XH1', a='REG', bus='ram', t='bus')
    w('XH1', 'XH2', bus='ram', ad='ind')
    w('XH2', 'XH3', a='AD')
    w('XH3', 'XH4', a='K0F', bus='ram', alu='XOR', t='sum')
    w('XH4', 'XH5', a='AD', bus='ram', alu='AND', t='sum')
    w('XH5', 'XH6', a='AD', bus='ram', alu='XOR', we=1)
    w('XH6', 'FA_XRL', a='ACC')

    # ---- MUL and DIV: two steps in each of the four machine cycles
    entry(0xA4, ('if', 'ARMED', 'MU0', 'MI1'), a='B', bus='ram', t='bus')
    w('MU0', 'MU1', a='TMPM', bus='ram', we=1)
    w('MU1', 'MI1', a='TMPH', we=1)
    w('MI1', ('if', 'T0', 'MI2B', 'MI2A'), a='TMPM')
    w('MI2A', 'MI3A', a='TMPH', bus='ram', t='bus')
    w('MI3A', 'MJ', bus='ram', alu='ADD', f=1, t='sum')
    w('MI2B', 'MI3B', a='TMPH')
    w('MI3B', 'MJ', bus='ram', f=1, t='bus')
    w('MJ', 'MJ2', a='TMPH', alu='SHRK', f=1, we=1)
    w('MJ2', 'MJ3', a='ACC')
    w('MJ3', 'MJ4', bus='ram', t='bus')
    w('MJ4', 'MJ5', a='ACC', alu='SHRK', t='sum', we=1)
    w('MJ5', ('if', 'LOOP', 'MI1', 'MBE'), x='LOOP')
    w('MBE', ('if', 'ARMED', 'MARM', 'MUE'))
    w('MARM', 'END0', x='ARM3')
    w('MUE', ('if', 'CYC0', 'END0', 'MUF'))
    w('MUF', 'MUF2', a='TMPH')
    w('MUF2', 'MUF3', a='KFF', bus='ram', t='bus')
    w('MUF3', 'MUF4', bus='ram', alu='ADD', f=6)
    w('MUF4', 'CLRC', a='B', alu='ADD', we=1)
    entry(0x84, ('if', 'ARMED', 'DV0', 'D1'), a='ACC', bus='ram', t='bus')
    w('DV0', 'DV0B', a='B')
    w('DV0B', 'DV1', a='TMPM', bus='ram', we=1)
    w('DV1', 'DV2', a='TMPH', we=1)
    w('DV2', 'D1', a='ACC')
    w('D1', 'D2', a='ACC', bus='ram', alu='ADD', f=1, we=1)
    w('D2', 'D3', a='TMPH')
    w('D3', 'D4', a='TMPH', bus='ram', t='bus')
    w('D4', 'D5', a='TMPH', bus='ram', alu='ADDK', f=1, we=1)
    w('D5', ('if', 'K', 'D6', 'D6O'), a='TMPM')
    w('D6', 'D7', a='TMPH', bus='ram', t='bus')
    w('D7', 'D8', a='TMPH', bus='ram', alu='SUB', f=1)
    w('D8', ('if', 'K', 'D10N', 'D9'), a='TMPH')
    w('D6O', 'D9', a='TMPH', bus='ram', t='bus')
    w('D9', 'D10S', a='TMPH', bus='ram', alu='SUB', we=1)
    w('D10S', 'D11S', a='ACC')
    w('D11S', 'D12', a='ACC', bus='ram', alu='INCB', t='sum', we=1)
    w('D12', 'DBE0', a='ACC')
    w('D10N', 'D11N', a='ACC')
    w('D11N', 'DBE0', a='ACC', bus='ram', t='bus')
    w('DBE0', ('if', 'LOOP', 'D1', 'DBE'), a='ACC', x='LOOP')
    w('DBE', ('if', 'ARMED', 'MARM', 'DVE'))
    w('DVE', ('if', 'CYC0', 'END0', 'DVF'))
    w('DVF', 'DVF2', a='TMPH')
    w('DVF2', 'DVF3', bus='ram', t='bus')
    w('DVF3', 'DVF4', a='B', alu='ADD', we=1)
    w('DVF4', 'DVF5', a='TMPM')
    w('DVF5', 'DVF6', bus='ram', t='bus')
    w('DVF6', 'CLRC', alu='SUB', f=6)

    # ---- the opcode Intel leaves undefined runs as NOP
    entry(0xA5, 'END0')
    missing = [op for op in range(256) if op & 15 <= 8 and 'E_%02X' % op not in words]
    assert not missing, ['%02X' % m for m in missing]
    # A word that waits for the end of the machine cycle reads the RAM again at its own
    # address while it waits: what it takes from the RAM has to be at that address.
    before = {}
    for l, d in words.items():
        go = d['go']
        for t in ([go] if not isinstance(go, tuple) else list(go[2:]) if go[0] == 'if' else list(go[1])):
            before.setdefault(t, []).append(l)
    first = [l for l, d in words.items() if d['go'] == 'DISP']
    # Nothing is taken from the RAM in the clock after a write: the block may give the old or the new byte.
    for l, d in words.items():
        if d['bus'] in ('ram', 'ramp'):
            for b in (first if l.startswith('E_') else before.get(l, [])):
                assert not words[b]['we'], 'the word %s reads the RAM right after the write of %s' % (l, b)
    for l, d in words.items():
        if d['go'] == 'END' and d['bus'] in ('ram', 'ramp'):
            for b in (first if l.startswith('E_') else before[l]):
                same = words[b]['a'] == d['a'] or (words[b]['a'], words[b]['ad'], d['a']) == ('REG', 'reg', 'AD')
                assert same, 'the word %s reads what %s addressed, at another address' % (l, b)


def place():
    """Give every word an address; a branch needs its two targets side by side."""
    addr = {'RST0': 0x000, 'END0': 0x0FE, 'SVC0': 0x0FF}
    firsts = ['E_%02X' % op for op in range(256) if op & 15 <= 8]
    for l in firsts:
        addr[l] = 0x100 + int(l[2:], 16)
    used = dict((a, l) for l, a in addr.items())
    groups = {}          # tuple of labels -> base address
    clones = {}          # address -> label of the word copied there
    reach = set()
    stack = ['RST0', 'SVC0', 'END0'] + firsts
    while stack:
        l = stack.pop()
        if l in reach:
            continue
        reach.add(l)
        go = words[l]['go']
        if isinstance(go, tuple):
            stack += list(go[2:]) if go[0] == 'if' else list(go[1])
        elif go not in ('END', 'DISP'):
            stack.append(go)
    dead = [l for l in order if l not in reach]
    assert not dead, 'unreachable: %s' % dead
    need = []
    for l in order:
        go = words[l]['go']
        if isinstance(go, tuple):
            g = tuple(go[2:]) if go[0] == 'if' else tuple(go[1])
            if g not in need:
                need.append(g)
    free = lambda a, n: all((a + i) not in used for i in range(n))
    high = [0x100 + r * 16 + i for r in range(16) for i in range(9, 16)]
    for g in sorted(need, key=lambda g: -len(g)):
        n = len(g)
        where = range(0, 0x100, n) if n > 2 else [a for a in high if a % 2 == 0] + list(range(0, 0x100, 2))
        base = next(a for a in where if free(a, n))
        groups[g] = base
        for i, l in enumerate(g):
            if l in addr:
                clones[base + i] = l
                used[base + i] = l + '~'
            else:
                addr[l] = base + i
                used[base + i] = l
    for l in order:
        if l not in addr:
            a = next(a for a in high + list(range(0x100)) if a not in used)
            addr[l] = a
            used[a] = l
    return addr, groups, clones


def encode(label, here, addr, groups):
    d = words[label]
    go = d['go']
    cs, nxt = 0, 0
    if go == 'END':
        cs, nxt = 1, here
    elif go == 'DISP':
        cs = 2
    elif isinstance(go, tuple) and go[0] == 'if':
        cs, nxt = COND.index(go[1]), groups[tuple(go[2:])]
    elif isinstance(go, tuple):
        cs, nxt = 3, groups[tuple(go[1])]
    else:
        nxt = addr[go]
    assert 0 <= nxt < 0x200, (label, nxt)
    a = d['a']
    if a is None:
        asel, c = 0, 0
    elif a == 'AD':
        asel, c = 1, 0
    elif isinstance(a, tuple) and a[0] == 'lo':
        asel, c = 2, CELL[a[1]]
        assert c & 7 == 0
    elif a == 'REG':
        asel, c = 3, 0
    else:
        asel, c = 0, CELL[a]
    x = d['x'] if isinstance(d['x'], int) else STROBE.index(d['x'])
    v = (nxt | cs << 9 | asel << 14 | c << 16 | BUS[d['bus']] << 24 | ALU[d['alu']] << 27 | d['f'] << 31 |
         TLD[d['t']] << 34 | ALD[d['ad']] << 36 | d['we'] << 39 | x << 40)
    return v


def generate():
    build()
    addr, groups, clones = place()
    rom = [None] * 512
    names = [''] * 512
    for l, a in addr.items():
        rom[a] = encode(l, a, addr, groups)
        names[a] = l
    for a, l in clones.items():
        rom[a] = encode(l, a, addr, groups)
        names[a] = l + '~'
    count = sum(1 for a in range(512) if rom[a] is not None)
    for a in range(512):
        if rom[a] is None:
            rom[a] = encode('END0', a, addr, groups)
            names[a] = '(free)'
    return rom, names, count


BEGIN = '  // ---- tables made by tools/mcs51_microcode.py; do not edit them here\n'
END = '  // ---- end of the tables\n'


def tables(rom):
    """The assignments that fill the microprogram ROM and the constants of the RAM block."""
    one = ["micro[%d]=36'h%09X;" % (a, rom[a] & 0xFFFFFFFFF) for a in range(512)]
    mem = [0] * 1024
    for a, v in RAM_INIT.items():
        mem[a] = v
    for a in range(512):
        mem[512 + a] = rom[a] >> 36
    two = ["store[%d]=8'h%02X;" % (a, mem[a]) for a in range(1024) if mem[a]]
    lines = ['  ' + ''.join(one[i:i + 5]) for i in range(0, len(one), 5)]
    lines += ['  ' + ''.join(two[i:i + 8]) for i in range(0, len(two), 8)]
    return '\n'.join(lines) + '\n'


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('--output', type=Path, default=DEFAULT)
    ap.add_argument('--listing', type=Path)
    ap.add_argument('--check', action='store_true')
    a = ap.parse_args()
    rom, names, count = generate()
    if a.listing:
        a.listing.write_text(''.join('%03X %011X %s\n' % (i, rom[i], names[i]) for i in range(512)))
    old = a.output.read_text(encoding='utf-8')
    head, rest = old.split(BEGIN)
    text = head + BEGIN + tables(rom) + END + rest.split(END)[1]
    if a.check:
        if old != text:
            sys.exit('%s does not hold the tables the generator makes' % a.output)
        print('PASS: the tables in the RTL are the generated ones, %d of 512 words' % count)
        return
    a.output.write_bytes(text.encode('utf-8'))
    print('%d of 512 words used' % count)


if __name__ == '__main__':
    main()
