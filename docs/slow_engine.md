# palim_slow_engine

A very small 8-bit microcontroller for devices that need little speed, for
boards with little logic. One program can serve several devices; the glue
around it holds only what a bus or a line needs at once.

| | |
|---|---|
| RTL | `rtl/engine/palim_slow_engine.sv` |
| Assembler | `tools/slow_asm.py` |
| Self-check | `tools/test_slow_engine.py` (`sim/slow_engine_test.asm`, `sim/slow_engine_tb.sv`) |

## Machine

- Program: up to 2048 words of 20 bits. Data: 1024 bytes. Both are block RAMs
  outside the module, with registered reads; the second port of the data
  memory is free for the glue.
- Registers: accumulator A, index X, flags Z and C, one return address. A
  subroutine cannot call another one; the assembler checks it.
- Two clocks per instruction: the operand address leaves in the first one, the
  result is stored and the next program address leaves in the second one.
- No interrupts and no immediate operands: constants are bytes of the data
  memory, placed by the assembler.

The header of the RTL gives the instruction word. Every instruction that uses
the ALU, `ld` and `st` included, changes Z and C.

## Assembler

| Instruction | Effect |
|---|---|
| `ld d,m` | d = m |
| `inc` `dec` `not` `neg` `d,m` | m + 1, m - 1, inverted, 0 - m |
| `add` `sub` `d,m` | A + m, A - m (C set: no borrow) |
| `and` `or` `xor` `d,m` | with A |
| `st m` | m = A |
| `cmp m` `tst m` `chk m` | flags of A - m, A and m, m |
| `jmp` `call` `ret` | |
| `jz` `jnz` `jc` `jnc` `label` | |
| `jf n,label` `jnf n,label` | flag input 3-13; 15 is bit X[2:0] of `choice` |
| `jx label,...` | to the word X of the page of the labels |

`d` is `a`, `x`, `m` (the operand itself) or `f` (flags only). `m` is a direct
address (000h-1FFh), `#constant` or `[page,x]`. `<label` is the low byte of a
label.

Directives: `.equ`, `.at`, `.var`, `.data`, `.constants first,last` (room for
constants), `.volatile first,last` (bytes also written from outside), `.page`,
`.loop n`.

`--fold` removes loads that change nothing, keeps equal ends of code once and
puts `cmp C` + `jz`/`jnz` and `ld a,C` + `jmp` into one word when C is below
80h and the flags are not looked at afterwards.
`--bound LABEL=N` computes the longest path from LABEL back to it and fails
over N instructions: the proof of the longest time between two passes of a
main loop.

## Checks

`tools/test_slow_engine.py` runs the self-check program with and without
`--fold` and requires that nine changed engines fail it. Simulation only.
The RTL is not in `rtl/all.f` and has not been linted with Verilator.
