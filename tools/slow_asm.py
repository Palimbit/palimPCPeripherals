#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
"""Assembler of palim_slow_engine (rtl/engine/palim_slow_engine.sv).

    python tools/slow_asm.py SOURCE... --program OUT.sv --program-module NAME
        --data OUT.sv --data-module NAME [--listing FILE] [--check]
        [--fold] [--bound LABEL=N]... [--words 2048]

The sources are read one after the other as one text. docs/slow_engine.md
describes the language. The two outputs are Verilog block RAMs with their
contents: the program, and the data memory with tables, constants and zeros.
--check compares the outputs with the files instead of writing them.
--fold makes the program smaller: equal ends of code are kept once.
--bound computes the longest path, in instructions, from LABEL back to LABEL
and fails if it is over N. Every loop that does not pass through LABEL needs a
".loop N" before its first instruction.
"""
import argparse
import re
import sys
from pathlib import Path

DEST = {'a': 0, 'x': 1, 'm': 2, 'f': 3}
# name: (P, Q, carry)
ALU = {'ld': (0, 0, 0), 'inc': (0, 0, 1), 'dec': (3, 0, 0), 'not': (0, 1, 0), 'neg': (0, 1, 1),
       'add': (1, 0, 0), 'sub': (1, 1, 1), 'and': (0, 2, 0), 'or': (1, 3, 0), 'xor': (2, 3, 0), 'st': (2, 2, 0)}
# Two instructions in one word, made by --fold: 'cmp C' with jz or jnz, and
# 'ld a,C' with jmp, C a direct address below 80h.
FUSED = {'cmp_jz': 2, 'cmp_jnz': 3, 'ld_jmp': 1}
JUMPS = {'jz': (1, 0), 'jnz': (1, 1), 'jc': (2, 0), 'jnc': (2, 1)}


class Error(Exception):
    pass


class Program:
    def __init__(self, words):
        self.words = words
        self.symbols, self.labels = {}, {}
        self.data, self.owner = {}, {}
        self.constants = {}
        self.code = {}          # address: (kind, fields, line)
        self.pc = 0
        self.volatile = range(0)
        self.free = []          # addresses for constants
        self.loops, self.pages = {}, {}
        self.here = ''

    def value(self, text):
        text = text.strip()
        names = {**self.symbols, **self.labels}

        def name(m):
            if m.group(0) not in names:
                raise Error('unknown name ' + m.group(0))
            return str(names[m.group(0)])
        low = text.startswith('<')
        body = re.sub(r'(?<![\w])[A-Za-z_]\w*', name, re.sub(r'0x([0-9a-fA-F]+)', lambda m: str(int(m.group(1), 16)), text[low:]))
        if not re.fullmatch(r'[\d\s+\-*&|()~]+', body):
            raise Error('bad expression ' + text)
        v = eval(body)
        return v & 255 if low else v

    def put(self, address, value):
        if address in self.data:
            raise Error('data address %03x used twice' % address)
        if not 0 <= address < 1024 or not 0 <= value < 256:
            raise Error('bad data %x at %x' % (value, address))
        self.data[address] = value

    def read(self, text, where):
        for n, line in enumerate(text.splitlines(), 1):
            line = line.split(';')[0].strip()
            self.here = '%s:%d' % (where, n)
            if not line:
                continue
            m = re.match(r'(\w+):\s*(.*)', line)
            if m:
                if m.group(1) in self.labels or m.group(1) in self.symbols:
                    raise Error('name %s used twice' % m.group(1))
                self.labels[m.group(1)] = self.pc
                line = m.group(2)
                if not line:
                    continue
            word, _, rest = line.partition(' ')
            rest = rest.strip()
            if word == '.equ':
                k, v = rest.split(None, 1)
                self.symbols[k] = self.value(v)
            elif word == '.at':           # next variable address
                self.var = self.value(rest)
            elif word == '.var':          # .var NAME [size]
                k, *size = rest.split()
                size = self.value(size[0]) if size else 1
                self.symbols[k] = self.var
                for a in range(self.var, self.var + size):
                    self.put(a, 0)
                self.var += size
            elif word == '.data':         # .data ADDRESS, bytes
                first, *values = rest.split(',')
                for i, v in enumerate(values):
                    self.put(self.value(first) + i, self.value(v))
            elif word == '.volatile':     # .volatile FIRST, LAST: written by others too
                a, b = map(self.value, rest.split(','))
                self.volatile = range(a, b + 1)
            elif word == '.constants':    # .constants FIRST, LAST
                a, b = map(self.value, rest.split(','))
                self.free = list(range(a, b + 1))
            elif word == '.page':         # .page [words]: the next words share one 256-word page
                need = self.value(rest) if rest else 256
                if self.pc % 256 + need > 256:
                    self.pc += -self.pc % 256
                self.pages[self.pc] = need
            elif word == '.loop':
                self.loops[self.pc] = self.value(rest)
            elif word.startswith('.'):
                raise Error('unknown directive ' + word)
            else:
                self.code[self.pc] = (word, rest, self.here)
                self.pc += 1

    @staticmethod
    def flags_live(words, sets, nexts):
        """For each instruction, if the flags are looked at from there on."""
        live = [False] * (len(words) + 1)
        change = True
        while change:
            change = False
            for i in reversed(range(len(words))):
                now = words[i] in ('jz', 'jnz', 'jc', 'jnc') or sets[i] is None and any(live[n] for n in nexts(i))
                if now != live[i]:
                    live[i] = change = True
        return live

    # ---- Loads of A or X, and tests, that change nothing: the register holds
    # that byte already and the flags are the same or not looked at. A fact is
    # the set of constants and bytes known to be equal to the register.
    # Returns the instructions (indexes) to leave out.
    def useless(self, items, pairs=False):
        where = {n: i for i, item in enumerate(items) for n in item[0]}
        volatile = self.volatile              # written from outside
        returns = [i + 1 for i, item in enumerate(items) if item[1][0] == 'call']
        parsed = []
        for _, (word, rest, _), _, _ in items:
            d = source = None
            if word in ALU:
                d, source = re.fullmatch(r'(?:([axmf])\s*,\s*)?(.+)', rest).groups()
                d = d or 'm'
            elif word in ('cmp', 'tst', 'chk'):
                d, source = 'f', rest
            key = None
            if source and source.strip()[0] == '#':
                key = '#%d' % (self.value(source.strip()[1:]) & 255)
            elif source and source.strip()[0] != '[':
                key = self.value(source)
            parsed.append((word, d, key, source))

        def nexts(i):
            word, rest = items[i][1][:2]
            if word in ('jmp', 'call'):
                return [where[rest.strip()]]
            if word == 'ret':
                return returns
            if word == 'jx':
                return [where[s.strip()] for s in rest.split(',')]
            if word in JUMPS:
                return [where[rest.strip()], i + 1]
            if word in ('jf', 'jnf'):
                return [where[rest.split(',')[1].strip()], i + 1]
            return [i + 1]
        live = self.flags_live([w[0] for w in parsed], [w[1] for w in parsed], nexts)
        # State before an instruction: facts of A, of X, what the flags show
        # ('a', or ('cmp', key), or None).
        state = {0: (frozenset(), frozenset(), None)}
        todo = [0]

        def step(i, s):
            a, x, f = s
            word, d, key, source = parsed[i]
            if d is None:
                return s
            known = key is not None and key not in volatile
            if word == 'ld' and d in 'ax':
                v = frozenset([key]) if known else frozenset()
                if known and key in a:
                    v = a
                elif known and key in x:
                    v = x
                return (v, x, 'a') if d == 'a' else (a, v, None)
            if word == 'chk':
                return a, x, ('a' if known and key in a else None)
            if word == 'cmp':
                return a, x, (('cmp', key) if known else None)
            if d == 'f':
                return a, x, None
            if d == 'a':
                return frozenset(), x, 'a' if word in ('and', 'or', 'xor') else None
            if d == 'x':
                return a, frozenset(), None
            if key is None:                   # a write through X
                a = frozenset(k for k in a if isinstance(k, str))
                x = frozenset(k for k in x if isinstance(k, str))
                return a, x, ('a' if word == 'st' else None)
            a, x = a - {key}, x - {key}
            if word == 'st' and known:
                a = a | {key}
            return a, x, ('a' if word == 'st' else None)
        while todo:
            i = todo.pop()
            s = step(i, state[i])
            word = parsed[i][0]
            for k, n in enumerate(nexts(i)):
                a, x, f = s
                if (word == 'jz' and k == 0 or word == 'jnz' and k == 1) and f:
                    a = a | ({'#0'} if f == 'a' else {f[1]})
                new = a, x, f
                if n in state:
                    old = state[n]
                    new = old[0] & a, old[1] & x, f if old[2] == f else None
                    if new == old:
                        continue
                state[n] = new
                todo.append(n)
        dead, same = set(), set()             # flags not looked at; flags the same
        for i, s in state.items():
            word, d, key, _ = parsed[i]
            if key is None or items[i][2]:
                continue
            if word == 'chk' or word == 'ld' and (d == 'a' and key in s[0] or d == 'x' and key in s[1]):
                if not live[i + 1]:
                    dead.add(i)
                elif s[2] == 'a' and key in s[0]:
                    same.add(i)
        if pairs:                             # what can go into one word
            out = {}
            for i in range(len(items) - 1):
                (word, d, key, source), (after, rest, _) = parsed[i], items[i + 1][1]
                if items[i + 1][0] or items[i][2] or key is None or after not in ('jz', 'jnz', 'jmp') or word not in ('ld', 'cmp'):
                    continue
                if not isinstance(key, str) and key >= 0x80 or (word, after == 'jmp') not in (('ld', True), ('cmp', False)) or word == 'ld' and d != 'a':
                    continue
                if not any(live[n] for n in nexts(i + 1)):
                    out[i] = word + '_' + after, source.strip() + ',' + rest.strip()
            return out
        return dead or same

    # ---- Smaller program, the same results: jumps to the next word or to a
    # jump, code nothing reaches, and equal ends of two blocks kept once.
    def fold(self):
        def norm(item):
            return item[0], re.sub(r'\s+', '', item[1])
        order = sorted(self.code)
        at = {}
        for k, v in self.labels.items():
            at.setdefault(v, []).append(k)
        # items: [names, instruction, loop bound, page need]
        items = [[at.get(a, []), self.code[a], self.loops.get(a), self.pages.get(a)] for a in order]
        kept = set()                      # labels with an address in the data or in jx
        for _, (word, rest, _), _, _ in items:
            kept.update(re.findall(r'<\s*(\w+)', rest))
            if word == 'jx':
                kept.update(s.strip() for s in rest.split(','))
        fresh = 0
        while True:
            where = {n: i for i, item in enumerate(items) for n in item[0]}

            def end(name):                # the instruction a jump to name reaches
                seen = set()
                while name not in seen:
                    seen.add(name)
                    word, rest, _ = items[where[name]][1]
                    if word != 'jmp':
                        break
                    name = rest.strip()
                return items[where[name]][0][0]
            for item in items:
                word, rest, line = item[1]
                if word in ('jmp', 'call') or word in JUMPS:
                    item[1] = (word, end(rest.strip()), line)
                elif word in ('jf', 'jnf'):
                    f, n = rest.split(',')
                    item[1] = (word, f + ',' + end(n.strip()), line)
            # Reached from the first word.
            reached, todo = set(), [0]
            while todo:
                i = todo.pop()
                if i in reached:
                    continue
                reached.add(i)
                word, rest, _ = items[i][1]
                if word in ('jmp', 'call') or word in JUMPS:
                    todo.append(where[rest.strip()])
                elif word in ('jf', 'jnf'):
                    todo.append(where[rest.split(',')[1].strip()])
                elif word == 'jx':
                    todo += [where[s.strip()] for s in rest.split(',')]
                if word not in ('jmp', 'jx', 'ret'):
                    todo.append(i + 1)
            drop = {i for i in range(len(items)) if i not in reached}
            for i in range(len(items) - 1):
                word, rest, _ = items[i][1]
                if word == 'jmp' and where[rest.strip()] == i + 1 and not kept & set(items[i][0]):
                    drop.add(i)
            drop = drop or self.useless(items)
            if drop:
                out, names = [], []
                for i, item in enumerate(items):
                    if i in drop:
                        names = names + item[0]
                    else:
                        item[0], names = names + item[0], []
                        out.append(item)
                items = out
                continue
            # Equal ends. A block that runs into a label ends as if with a
            # jump to it.
            ends = {}
            for i, item in enumerate(items):
                word = item[1][0]
                if word in ('jmp', 'ret'):
                    ends.setdefault(norm(item[1]), []).append((i - 1, i))
                if i and item[0] and items[i - 1][1][0] not in ('jmp', 'ret', 'jx'):
                    for n in item[0]:
                        ends.setdefault(('jmp', n), []).append((i - 1, None))
            best = None
            for places in ends.values():
                for x, (i, _) in enumerate(places):
                    for j, last in places:
                        if last is None or i == j or kept & set(items[last][0]):
                            continue      # j is the copy that goes away
                        n = 0
                        while (i - n >= 0 and j - n >= 0 and i - n != j and j - n != i and
                               norm(items[i - n][1]) == norm(items[j - n][1]) and
                               items[i - n][1][0] not in ('jmp', 'ret', 'jx') and
                               not any(items[k - n][2] or items[k - n][3] for k in (i, j))):
                            n += 1
                        if n and (best is None or n > best[0]):
                            best = n, i, j, last
            if best is None:
                break
            n, i, j, last = best
            for k in range(n):            # labels inside the copy move to the one kept
                items[i - k][0] += [x for x in items[j - k][0]]
                items[j - k][0] = []
            if not items[i - n + 1][0]:
                fresh += 1
                items[i - n + 1][0] = ['same_%d' % fresh]
            items[i + 1][0] += items[last][0]   # a jump to the last word does not run the rest
            items[last][0] = []
            line = items[last][1][2]
            items[last][1] = ('jmp', items[i - n + 1][0][0], line)
            del items[j - n + 1:j + 1]
        for i, (word, rest) in sorted(self.useless(items, True).items(), reverse=True):
            items[i][1] = word, rest, items[i][1][2]
            del items[i + 1]
        self.code, self.labels, self.loops, self.pc = {}, {}, {}, 0
        for names, instruction, loop, page in items:
            if page and self.pc % 256 + page > 256:
                self.pc += -self.pc % 256
            for n in names:
                self.labels[n] = self.pc
            if loop:
                self.loops[self.pc] = loop
            self.code[self.pc] = instruction
            self.pc += 1

    def operand(self, text, write):
        text = text.strip()
        m = re.fullmatch(r'\[\s*(\w+)\s*,\s*x\s*\]', text)
        if m:
            page = self.value(m.group(1))
            if not 0 <= page < 4:
                raise Error('bad page')
            return 0x200 | page
        if text.startswith('#'):
            v = self.value(text[1:]) & 255
            if write:
                raise Error('write to a constant')
            if v not in self.constants:
                if not self.free:
                    raise Error('no room for constants')
                self.constants[v] = self.free.pop(0)
                self.put(self.constants[v], v)
            return self.constants[v]
        v = self.value(text)
        if not 0 <= v < 512:
            raise Error('address %x is not direct' % v)
        return v

    def encode(self, address):
        word, rest, self.here = self.code[address]
        if word in ALU:
            d, s = re.fullmatch(r'(?:([axmf])\s*,\s*)?(.+)', rest).groups()
            d = d or ('m' if word in ('st', 'inc', 'dec') else '?')
            if d not in DEST or word == 'st' and d != 'm':
                raise Error('bad destination in ' + rest)
            p, q, c = ALU[word]
            return self.alu(DEST[d], p, q, c, self.operand(s, d == 'm'))
        if word in ('cmp', 'tst', 'chk'):
            p, q, c = ALU[{'cmp': 'sub', 'tst': 'and', 'chk': 'ld'}[word]]
            return self.alu(3, p, q, c, self.operand(rest, False))
        if word in FUSED:
            source, name = rest.split(',')
            return FUSED[word] << 18 | self.target(name) << 7 | self.operand(source, False)
        if word in ('jmp', 'call'):
            return self.jump(0, word == 'call', self.target(rest))
        if word == 'ret':
            return self.jump(14, 0, 0)
        if word == 'jx':
            pages = {self.target(t) >> 8 for t in rest.split(',')}
            if len(pages) != 1:
                raise Error('jx targets in several pages')
            return self.jump(14, 1, pages.pop() << 8)
        if word in JUMPS:
            f, n = JUMPS[word]
            return self.jump(f, n, self.target(rest))
        if word in ('jf', 'jnf'):
            f, t = rest.split(',')
            f = self.value(f)
            if not (3 <= f <= 13 or f == 15):
                raise Error('bad flag')
            return self.jump(f, word == 'jnf', self.target(t))
        raise Error('unknown instruction ' + word)

    @staticmethod
    def alu(d, p, q, c, m):
        return d << 16 | p << 14 | q << 12 | c << 11 | (m >> 6) << 7 | m & 0x3f

    @staticmethod
    def jump(f, n, t):
        return t << 7 | 0x40 | f << 2 | n << 1

    def target(self, text):
        text = text.strip()
        if text not in self.labels:
            raise Error('unknown label ' + text)
        return self.labels[text]

    # ---- Longest path.
    def successors(self, a):
        word, rest, _ = self.code[a]
        if word == 'jmp':
            return [self.target(rest)]
        if word == 'ret':
            return []
        if word == 'jx':
            return [self.target(t) for t in rest.split(',')]
        if word == 'ld_jmp':
            return [self.target(rest.split(',')[1])]
        if word in FUSED:
            return [self.target(rest.split(',')[1]), a + 1]
        if word in JUMPS:
            return [self.target(rest), a + 1]
        if word in ('jf', 'jnf'):
            return [self.target(rest.split(',')[1]), a + 1]
        return [a + 1]

    def longest(self, start, end):
        """Longest path from start to end (None: to a return)."""
        memo, open_ = {}, set()

        def walk(a, first=False):
            if a == end and not first:
                return 0, []
            if a in memo:
                return memo[a]
            if a in open_:
                raise Error('loop without bound at %03x (%s)' % (a, self.code[a][2]))
            if a not in self.code:
                raise Error('path runs into no code at %03x' % a)
            open_.add(a)
            word, rest, _ = self.code[a]
            cost, names = 1, []
            if word == 'call':
                if end is None:
                    raise Error('call in a subroutine at %03x: one return address' % a)
                c, inner = self.longest(self.target(rest), None)
                cost += c
                names = ['(' + ' '.join([rest.strip()] + inner) + ')']
            if word == 'ret':
                if end is not None:
                    raise Error('return outside a subroutine at %03x' % a)
                best = 0, []
            else:
                nexts = self.successors(a)
                if a in self.loops:
                    # The body, a straight line back to a, counts N times.
                    body = self.longest(a, a)[0]
                    exits = [s for b in range(a, a + 64) if b in self.code and a in self.successors(b) for s in self.successors(b) if s != a]
                    cost = body * self.loops[a]
                    nexts = exits
                best = max((walk(s) for s in nexts), key=lambda r: r[0])
            open_.discard(a)
            label = [k for k, v in self.labels.items() if v == a]
            memo[a] = cost + best[0], label[:1] + names + best[1]
            return memo[a]
        sys.setrecursionlimit(20000)
        saved = self.loops
        if start in self.loops:
            self.loops = {k: v for k, v in saved.items() if k != start}
        try:
            return walk(start, True)
        finally:
            self.loops = saved


def program_text(module, words, size):
    lines = ["  words[11'h%03x]=20'h%05x;" % (a, w) for a, w in sorted(words.items())]
    return HEAD + '''module %s(input wire clk,enable,input wire [10:0] address,output reg [19:0] q);
 (* romstyle="M9K" *) reg [19:0] words[0:%d];
 integer i;
 initial begin
  for(i=0;i<%d;i=i+1)words[i]=20'h00040;
%s
 end
 always @(posedge clk)if(enable)q<=words[address%s];
endmodule
''' % (module, size - 1, size, '\n'.join(lines), '' if size == 2048 else '[%d:0]' % (size.bit_length() - 2))


def data_text(module, data):
    lines = ["  bytes[10'h%03x]=8'h%02x;" % (a, v) for a, v in sorted(data.items()) if v]
    return HEAD + '''module %s(input wire clk,
 input wire [9:0] a_address,input wire a_write,input wire [7:0] a_wdata,output reg [7:0] a_q,
 input wire [9:0] b_address,input wire b_write,input wire [7:0] b_wdata,output reg [7:0] b_q);
 (* ramstyle="M9K, no_rw_check" *) reg [7:0] bytes[0:1023];
 integer i;
 initial begin
  for(i=0;i<1024;i=i+1)bytes[i]=8'h00;
%s
 end
 always @(posedge clk)if(a_write)begin bytes[a_address]<=a_wdata;a_q<=a_wdata;end else a_q<=bytes[a_address];
 always @(posedge clk)if(b_write)begin bytes[b_address]<=b_wdata;b_q<=b_wdata;end else b_q<=bytes[b_address];
endmodule
''' % (module, '\n'.join(lines))


HEAD = '''// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit).
// Written by slow_asm.py; do not edit.
`timescale 1ns/1ps
'''


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('sources', nargs='+', type=Path)
    ap.add_argument('--program', type=Path, required=True)
    ap.add_argument('--program-module', required=True)
    ap.add_argument('--data', type=Path, required=True)
    ap.add_argument('--data-module', required=True)
    ap.add_argument('--listing', type=Path)
    ap.add_argument('--check', action='store_true')
    ap.add_argument('--bound', action='append', default=[])
    ap.add_argument('--fold', action='store_true')
    ap.add_argument('--words', type=int, default=2048)
    args = ap.parse_args()
    p = Program(args.words)
    try:
        for s in args.sources:
            p.read(s.read_text(encoding='utf-8'), s.name)
        if args.fold:
            p.fold()
        words = {a: p.encode(a) for a in sorted(p.code)}
        if p.pc > args.words:
            raise Error('program too long: %d words' % p.pc)
        for bound in args.bound:
            label, limit = bound.split('=')
            n, names = p.longest(p.target(label), p.target(label))
            print('longest path %s: %d instructions, %d clocks: %s' % (label, n, 2 * n, ' '.join(names)))
            if n > int(limit):
                raise Error('path from %s over %s instructions' % (label, limit))
    except Error as e:
        sys.exit('%s: %s' % (p.here, e))
    for path, text in ((args.program, program_text(args.program_module, words, args.words)), (args.data, data_text(args.data_module, p.data))):
        if args.check:
            if path.read_bytes().replace(b'\r\n', b'\n') != text.encode():
                sys.exit('%s differs from its source' % path)
        else:
            path.write_bytes(text.encode())
    if args.listing:
        names = {}
        for k, v in p.labels.items():
            names.setdefault(v, []).append(k)
        args.listing.write_text(''.join('%s%03x %05x  %s %s\n' % (''.join(k + ':\n' for k in names.get(a, [])), a, w, *p.code[a][:2])
                                        for a, w in words.items()) + ''.join('%03x %s\n' % (v, k) for k, v in p.symbols.items()))
    print('%s: %d words, %d data bytes, %d constants' % ('PASS' if args.check else 'written', len(words), len(p.data), len(p.constants)))


if __name__ == '__main__':
    main()
