#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
"""MCS-51 assembler and instruction table for the tests of palim_mcs51.

    python tools/mcs51_asm.py SOURCE.asm --hex OUT.hex [--size 4096] [--fill FF] [--sha256]

The table is the opcode map of Intel's MCS 51 Microcontroller Family User's
Manual (272383-002): mnemonic, operands, bytes and machine cycles of the 255
defined opcodes. The assembler takes the usual Intel syntax (labels, ORG, DB,
DW, EQU, also with a leading dot; numbers 12h, 0x12, 1010b, 'c'; the register
and bit names of the 8051) and writes one byte per line in hexadecimal.
"""
import argparse
import hashlib
import re
import sys
from pathlib import Path

SFR = {'P0': 0x80, 'SP': 0x81, 'DPL': 0x82, 'DPH': 0x83, 'PCON': 0x87, 'TCON': 0x88, 'TMOD': 0x89, 'TL0': 0x8A,
       'TL1': 0x8B, 'TH0': 0x8C, 'TH1': 0x8D, 'P1': 0x90, 'SCON': 0x98, 'SBUF': 0x99, 'P2': 0xA0, 'IE': 0xA8,
       'P3': 0xB0, 'IP': 0xB8, 'PSW': 0xD0, 'ACC': 0xE0, 'B': 0xF0}
BITS = {'IT0': 0x88, 'IE0': 0x89, 'IT1': 0x8A, 'IE1': 0x8B, 'TR0': 0x8C, 'TF0': 0x8D, 'TR1': 0x8E, 'TF1': 0x8F,
        'RI': 0x98, 'TI': 0x99, 'RB8': 0x9A, 'TB8': 0x9B, 'REN': 0x9C, 'SM2': 0x9D, 'SM1': 0x9E, 'SM0': 0x9F,
        'EX0': 0xA8, 'ET0': 0xA9, 'EX1': 0xAA, 'ET1': 0xAB, 'ES': 0xAC, 'EA': 0xAF,
        'RXD': 0xB0, 'TXD': 0xB1, 'INT0': 0xB2, 'INT1': 0xB3, 'T0': 0xB4, 'T1': 0xB5, 'WR': 0xB6, 'RD': 0xB7,
        'PX0': 0xB8, 'PT0': 0xB9, 'PX1': 0xBA, 'PT1': 0xBB, 'PS': 0xBC,
        'P': 0xD0, 'OV': 0xD2, 'RS0': 0xD3, 'RS1': 0xD4, 'F0': 0xD5, 'AC': 0xD6, 'CY': 0xD7}


def _table():
    """opcode -> (mnemonic, operand kinds, bytes, machine cycles)"""
    t = {0x00: ('NOP', (), 1, 1), 0x02: ('LJMP', ('a16',), 3, 2), 0x12: ('LCALL', ('a16',), 3, 2),
         0x22: ('RET', (), 1, 2), 0x32: ('RETI', (), 1, 2), 0x03: ('RR', ('A',), 1, 1), 0x13: ('RRC', ('A',), 1, 1),
         0x23: ('RL', ('A',), 1, 1), 0x33: ('RLC', ('A',), 1, 1), 0x10: ('JBC', ('bit', 'rel'), 3, 2),
         0x20: ('JB', ('bit', 'rel'), 3, 2), 0x30: ('JNB', ('bit', 'rel'), 3, 2), 0x40: ('JC', ('rel',), 2, 2),
         0x50: ('JNC', ('rel',), 2, 2), 0x60: ('JZ', ('rel',), 2, 2), 0x70: ('JNZ', ('rel',), 2, 2),
         0x80: ('SJMP', ('rel',), 2, 2), 0x72: ('ORL', ('C', 'bit'), 2, 2), 0x82: ('ANL', ('C', 'bit'), 2, 2),
         0xA0: ('ORL', ('C', '/bit'), 2, 2), 0xB0: ('ANL', ('C', '/bit'), 2, 2), 0x73: ('JMP', ('@A+DPTR',), 1, 2),
         0x83: ('MOVC', ('A', '@A+PC'), 1, 2), 0x93: ('MOVC', ('A', '@A+DPTR'), 1, 2),
         0x84: ('DIV', ('AB',), 1, 4), 0xA4: ('MUL', ('AB',), 1, 4), 0x90: ('MOV', ('DPTR', '#16'), 3, 2),
         0x92: ('MOV', ('bit', 'C'), 2, 2), 0xA2: ('MOV', ('C', 'bit'), 2, 1), 0xA3: ('INC', ('DPTR',), 1, 2),
         0xB2: ('CPL', ('bit',), 2, 1), 0xB3: ('CPL', ('C',), 1, 1), 0xC2: ('CLR', ('bit',), 2, 1),
         0xC3: ('CLR', ('C',), 1, 1), 0xD2: ('SETB', ('bit',), 2, 1), 0xD3: ('SETB', ('C',), 1, 1),
         0xC0: ('PUSH', ('dir',), 2, 2), 0xD0: ('POP', ('dir',), 2, 2), 0xC4: ('SWAP', ('A',), 1, 1),
         0xD4: ('DA', ('A',), 1, 1), 0xE4: ('CLR', ('A',), 1, 1), 0xF4: ('CPL', ('A',), 1, 1),
         0xE0: ('MOVX', ('A', '@DPTR'), 1, 2), 0xF0: ('MOVX', ('@DPTR', 'A'), 1, 2),
         0x85: ('MOV', ('dir', 'dir'), 3, 2), 0x75: ('MOV', ('dir', '#'), 3, 2), 0xF5: ('MOV', ('dir', 'A'), 2, 1),
         0x74: ('MOV', ('A', '#'), 2, 1), 0xE5: ('MOV', ('A', 'dir'), 2, 1),
         0xB4: ('CJNE', ('A', '#', 'rel'), 3, 2), 0xB5: ('CJNE', ('A', 'dir', 'rel'), 3, 2),
         0xD5: ('DJNZ', ('dir', 'rel'), 3, 2), 0xC5: ('XCH', ('A', 'dir'), 2, 1)}
    for page in range(8):
        t[page << 5 | 0x01] = ('AJMP', ('a11',), 2, 2)
        t[page << 5 | 0x11] = ('ACALL', ('a11',), 2, 2)
    for base, m in ((0x00, 'INC'), (0x10, 'DEC')):
        t[base + 4] = (m, ('A',), 1, 1)
        t[base + 5] = (m, ('dir',), 2, 1)
        for i in range(2):
            t[base + 6 + i] = (m, ('@Ri',), 1, 1)
        for r in range(8):
            t[base + 8 + r] = (m, ('Rn',), 1, 1)
    for base, m in ((0x20, 'ADD'), (0x30, 'ADDC'), (0x40, 'ORL'), (0x50, 'ANL'), (0x60, 'XRL'), (0x90, 'SUBB')):
        t[base + 4] = (m, ('A', '#'), 2, 1)
        t[base + 5] = (m, ('A', 'dir'), 2, 1)
        for i in range(2):
            t[base + 6 + i] = (m, ('A', '@Ri'), 1, 1)
        for r in range(8):
            t[base + 8 + r] = (m, ('A', 'Rn'), 1, 1)
    for base, m in ((0x40, 'ORL'), (0x50, 'ANL'), (0x60, 'XRL')):
        t[base + 2] = (m, ('dir', 'A'), 2, 1)
        t[base + 3] = (m, ('dir', '#'), 3, 2)
    for i in range(2):
        t[0x76 + i] = ('MOV', ('@Ri', '#'), 2, 1)
        t[0x86 + i] = ('MOV', ('dir', '@Ri'), 2, 2)
        t[0xA6 + i] = ('MOV', ('@Ri', 'dir'), 2, 2)
        t[0xB6 + i] = ('CJNE', ('@Ri', '#', 'rel'), 3, 2)
        t[0xC6 + i] = ('XCH', ('A', '@Ri'), 1, 1)
        t[0xD6 + i] = ('XCHD', ('A', '@Ri'), 1, 1)
        t[0xE2 + i] = ('MOVX', ('A', '@Ri'), 1, 2)
        t[0xE6 + i] = ('MOV', ('A', '@Ri'), 1, 1)
        t[0xF2 + i] = ('MOVX', ('@Ri', 'A'), 1, 2)
        t[0xF6 + i] = ('MOV', ('@Ri', 'A'), 1, 1)
    for r in range(8):
        t[0x78 + r] = ('MOV', ('Rn', '#'), 2, 1)
        t[0x88 + r] = ('MOV', ('dir', 'Rn'), 2, 2)
        t[0xA8 + r] = ('MOV', ('Rn', 'dir'), 2, 2)
        t[0xB8 + r] = ('CJNE', ('Rn', '#', 'rel'), 3, 2)
        t[0xC8 + r] = ('XCH', ('A', 'Rn'), 1, 1)
        t[0xD8 + r] = ('DJNZ', ('Rn', 'rel'), 2, 2)
        t[0xE8 + r] = ('MOV', ('A', 'Rn'), 1, 1)
        t[0xF8 + r] = ('MOV', ('Rn', 'A'), 1, 1)
    assert len(t) == 255 and 0xA5 not in t
    return t


OPCODES = _table()
ALIASES = {'JMP': 'LJMP', 'CALL': 'LCALL'}


def number(text, symbols):
    """Value of an expression of numbers and symbols with + - * / ( ) and the bit dot."""
    def atom(tok):
        u = tok.upper()
        if re.fullmatch(r'[0-9][0-9A-F]*H', u):
            return int(u[:-1], 16)
        if re.fullmatch(r'0X[0-9A-F]+', u):
            return int(u[2:], 16)
        if re.fullmatch(r'[01]+B', u):
            return int(u[:-1], 2)
        if re.fullmatch(r'[0-9]+D?', u):
            return int(u.rstrip('D'))
        if re.fullmatch(r"'.'", tok):
            return ord(tok[1])
        if u in symbols:
            return symbols[u]
        if u in SFR:
            return SFR[u]
        if u in BITS:
            return BITS[u]
        raise KeyError(tok)
    text = text.strip()
    m = re.fullmatch(r'(.+)\.([0-7])', text)
    if m:
        byte = number(m.group(1), symbols)
        if 0x20 <= byte <= 0x2F:
            return (byte - 0x20) * 8 + int(m.group(2))
        if byte >= 0x80 and byte % 8 == 0:
            return byte + int(m.group(2))
        raise ValueError('not bit addressable: ' + text)
    toks = re.findall(r"'.'|[A-Za-z_?.$][\w?.$]*|[0-9][0-9A-Fa-fXx]*[HhBbDd]?|[-+*/()]", text)
    if ''.join(toks) != text.replace(' ', '').replace('\t', ''):
        raise ValueError('cannot read: ' + text)
    expr = ''.join(t if t in '+-*/()' else str(atom(t)) for t in toks).replace('/', '//')
    return int(eval(expr, {'__builtins__': {}}))


def kind_of(op):
    u = op.upper().replace(' ', '')
    if u in ('A', 'C', 'AB', 'DPTR', '@A+DPTR', '@A+PC', '@DPTR'):
        return u, None
    if u in ('@R0', '@R1'):
        return '@Ri', int(u[2])
    if re.fullmatch(r'R[0-7]', u):
        return 'Rn', int(u[1])
    if u.startswith('#'):
        return '#', op.strip()[1:]
    if u.startswith('/'):
        return '/bit', op.strip()[1:]
    return 'x', op.strip()


def assemble(source, size=None, fill=0xFF):
    """Return the image as a bytearray (the highest address used + 1, or size)."""
    lines = []
    for raw in source.splitlines():
        line, quote = '', ''
        for ch in raw:
            if ch in '\'"' and quote in ('', ch):
                quote = '' if quote else ch
            if ch == ';' and not quote:
                break
            line += ch
        if line.strip():
            lines.append(line.strip())
    forms = {}
    for code, (m, ops, nbytes, _) in OPCODES.items():
        forms.setdefault(m, []).append((ops, code, nbytes))
    symbols, image = {}, {}
    for final in (False, True):
        pc = 0
        for line in lines:
            m = re.match(r'^([A-Za-z_?][\w?]*)\s*:\s*(.*)$', line)
            if m and m.group(1).upper() not in forms:
                if not final:
                    symbols[m.group(1).upper()] = pc
                line = m.group(2).strip()
                if not line:
                    continue
            parts = line.split(None, 1)
            word, rest = parts[0].upper().lstrip('.'), parts[1] if len(parts) > 1 else ''
            m = re.match(r'^([A-Za-z_?][\w?]*)\s+\.?(EQU|SET)\s+(.*)$', line, re.I)
            if m:
                symbols[m.group(1).upper()] = number(m.group(3), symbols)
                continue
            if word in ('EQU', 'SET'):
                name, value = rest.split(',', 1)
                symbols[name.strip().upper()] = number(value, symbols)
                continue
            if word == 'ORG':
                pc = number(rest, symbols)
                continue
            if word == 'END':
                break
            if word in ('DB', 'BYTE', 'DW', 'WORD'):
                for item in re.findall(r"""'[^']*'|"[^"]*"|[^,]+""", rest):
                    item = item.strip()
                    if len(item) > 3 and item[0] in '\'"' and item[-1] == item[0] or item[:1] == '"':
                        vals = [ord(c) for c in item[1:-1]]
                    else:
                        try:
                            v = number(item, symbols)
                        except KeyError:
                            if final:
                                raise
                            v = 0
                        vals = [v >> 8 & 255, v & 255] if word in ('DW', 'WORD') else [v & 255]
                    for v in vals:
                        if final:
                            image[pc] = v
                        pc += 1
                continue
            if not (word == 'JMP' and rest.upper().replace(' ', '') == '@A+DPTR'):
                word = ALIASES.get(word, word)
            if word not in forms:
                raise ValueError('unknown: ' + line)
            given = [kind_of(o) for o in rest.split(',')] if rest.strip() else []

            def val(text, default=0):
                try:
                    return number(text, symbols)
                except KeyError:
                    if final:
                        raise
                    return default
            best = None
            for ops, code, nbytes in forms[word]:
                if len(ops) != len(given):
                    continue
                ok, out = True, [code]
                for want, (kind, arg) in zip(ops, given):
                    if want in ('A', 'C', 'AB', 'DPTR', '@A+DPTR', '@A+PC', '@DPTR'):
                        ok = kind == want
                    elif want == '@Ri':
                        ok = kind == '@Ri' and code & 1 == arg
                    elif want == 'Rn':
                        ok = kind == 'Rn' and code & 7 == arg
                    elif want in ('#', '#16'):
                        ok = kind == '#'
                        if ok:
                            v = val(arg)
                            out += [v >> 8 & 255, v & 255] if want == '#16' else [v & 255]
                    elif want == '/bit':
                        ok = kind == '/bit'
                        if ok:
                            out.append(val(arg) & 255)
                    elif want in ('dir', 'bit'):
                        ok = kind == 'x' or kind == 'A' and want == 'dir' and word in ('PUSH', 'POP', 'XCH_')
                        if ok:
                            out.append(0xE0 if kind == 'A' else val(arg) & 255)
                    elif want == 'rel':
                        ok = kind == 'x'
                        if ok:
                            d = val(arg, pc + nbytes) - (pc + nbytes)
                            if final and not -128 <= d <= 127:
                                raise ValueError('out of range: ' + line)
                            out.append(d & 255)
                    elif want == 'a16':
                        ok = kind == 'x'
                        if ok:
                            v = val(arg)
                            out += [v >> 8 & 255, v & 255]
                    elif want == 'a11':
                        ok = kind == 'x'
                        if ok:
                            v = val(arg, pc + 2)
                            if final and (v ^ (pc + 2)) & 0xF800:
                                raise ValueError('out of page: ' + line)
                            ok = code >> 5 == v >> 8 & 7
                            out.append(v & 255)
                    if not ok:
                        break
                if ok:
                    if code == 0x85:        # MOV direct,direct holds the source address first
                        out[1], out[2] = out[2], out[1]
                    best = out
                    break
            if best is None:
                raise ValueError('operands: ' + line)
            for v in best:
                if final:
                    image[pc] = v
                pc += 1
    top = size or (max(image) + 1 if image else 0)
    out = bytearray([fill]) * top
    for a, v in image.items():
        if a >= top:
            raise ValueError('address %04X beyond the image' % a)
        out[a] = v
    return out


def disassemble(code, pc):
    """Text of the instruction at pc and its length."""
    op = code[pc]
    if op not in OPCODES:
        return 'DB 0A5h', 1
    m, ops, nbytes, _ = OPCODES[op]
    i, out = pc + 1, []
    for o in ops:
        if o == '@Ri':
            out.append('@R%d' % (op & 1))
        elif o == 'Rn':
            out.append('R%d' % (op & 7))
        elif o == '#':
            out.append('#%02Xh' % code[i]); i += 1
        elif o in ('#16', 'a16'):
            out.append(('#' if o == '#16' else '') + '%04Xh' % (code[i] << 8 | code[i + 1])); i += 2
        elif o in ('dir', 'bit'):
            out.append('%02Xh' % code[i]); i += 1
        elif o == '/bit':
            out.append('/%02Xh' % code[i]); i += 1
        elif o == 'rel':
            out.append('%04Xh' % ((pc + nbytes + (code[i] ^ 0x80) - 0x80) & 0xFFFF)); i += 1
        elif o == 'a11':
            out.append('%04Xh' % ((pc + 2) & 0xF800 | (op >> 5) << 8 | code[i])); i += 1
        else:
            out.append(o)
    return (m + ' ' + ','.join(out)).strip(), nbytes


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('source', type=Path)
    ap.add_argument('--hex', type=Path)
    ap.add_argument('--size', type=int)
    ap.add_argument('--fill', default='FF')
    ap.add_argument('--sha256', action='store_true')
    a = ap.parse_args()
    image = assemble(a.source.read_text(encoding='utf-8', errors='replace'), a.size, int(a.fill, 16))
    if a.hex:
        a.hex.write_text(''.join('%02X\n' % b for b in image))
    if a.sha256:
        print(hashlib.sha256(bytes(image)).hexdigest())
    print('%d bytes' % len(image))


if __name__ == '__main__':
    main()
