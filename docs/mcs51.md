# palim_mcs51

The Intel 8051 single-chip microcontroller, small: the MCS-51 instruction
set, 128 bytes of internal RAM, four ports, timer/counters 0 and 1, the
serial port in modes 1 and 3 and five interrupt sources on two priority
levels. The program memory is outside the module. Every instruction takes
the machine cycles the manual gives it.

Written from Intel's "MCS 51 Microcontroller Family User's Manual" (order
number 272383-002, February 1994); the page numbers below are its own. No
other description of the chip was used.

| | |
|---|---|
| RTL | `rtl/chips/palim_mcs51.sv` |
| Microprogram | `tools/mcs51_microcode.py` writes the tables inside the RTL; `--check` compares them |
| Assembler | `tools/mcs51_asm.py` (also the opcode table of the tests) |
| Model of the manual | `tools/mcs51_model.py` |
| Self-check | `tools/test_mcs51.py` (`sim/mcs51_tb.sv`) |
| Against a reference core | `tools/test_mcs51_reference.py` (`sim/mcs51_reference_tb.sv`), `tools/test_mcs51_card.py` (`sim/mcs51_card_tb.sv`) |
| Size of one module | `tools/fit_module.py` |

## Ports

| Port | |
|---|---|
| `clk`, `reset` | Every register is clocked by `clk`. `reset` is synchronous and holds the chip in its reset state; the internal RAM keeps its contents, as in the chip |
| `mc_en` | One clock high in every machine cycle, which is twelve oscillator periods: 1 MHz for a 12 MHz crystal |
| `rom_addr`, `rom_data` | Program memory with a registered read: `rom_data` is the byte at the `rom_addr` of the clock before |
| `p0_o`..`p3_o` | The port latches. `p3_o[1]` is the AND of the latch and TXD; `p3_o[7]` and `p3_o[6]` go low as RD and WR |
| `p0_i`..`p3_i` | The levels at the pins. A board with nothing else on a pin gives it the latch output. P3.0 is RXD, P3.2 and P3.3 INT0 and INT1, P3.4 and P3.5 T0 and T1 |
| `bus_addr`, `bus_wdata`, `bus_rd`, `bus_wr` | MOVX: address and data to write; `bus_rd` or `bus_wr` is high through the second machine cycle of the instruction and the byte read is taken from `p0_i` on the clock of the `mc_en` that ends it |

## How it is built

One 8-bit adder with a one-byte operand register, a 9-bit address register
and a 16-bit program counter run a microprogram of 44-bit words, one word
a clock. The accumulator, B, SP, DPTR, the timers, the 128 bytes of RAM and
the other special function registers are bytes of one block RAM; the bits
that hardware has to see at once (the flags, the port latches, the timer and
interrupt control bits) are kept in registers as well and put back in their
place when the byte is read. Three M9K blocks: two hold 36 bits of the
microprogram, the third holds the RAM on one port and the other 8 bits of
the microprogram on the other.

Time is counted in machine cycles. After each `mc_en` the core does the
housekeeping of the cycle (the timers count, the pins INT0, INT1, T0 and T1
are sampled, the serial port moves) and then the work of the instruction,
which waits in its last word for the next `mc_en`: the write that a port, a
timer or a control register sees happens on that clock. An instruction of
two or four machine cycles lets the first ones pass and does its work in the
last one. An interrupt request is taken into account one machine cycle after
its flag was set, and only at the end of an instruction; the call to the
vector takes two machine cycles (pages 3-24 and 3-25).

The longest machine cycle found in the tests takes 51 clocks. A machine
cycle of fewer clocks is not lost: the instruction ends a few clocks late
and the following ones catch up. A 12 MHz crystal and a 48 MHz clock give
48 clocks, and in 268,417 instructions a machine cycle ends late, by three
clocks at most, and none is lost. A shorter set of the tests passes with
96, 40 and 36 clocks to the machine cycle and fails with 32, where machine
cycles are lost.

## Not built

- Serial port modes 0 and 2 (the shift register and the fixed 9-bit rate).
  With SM1 clear the port neither sends nor receives.
- Idle and power-down modes: PCON keeps the bits and nothing stops.
- The address and data of MOVX on the pins of ports 0 and 2, ALE and PSEN:
  the access is given on the `bus_` signals. Program memory is always
  outside; EA is not a pin.
- The 8052: no timer 2, no RAM above 7Fh by design.

## Where the manual gives no result

The core does the following; a program that depends on it is outside what
the manual defines.

| Case | The core |
|---|---|
| DIV AB by zero (page 2-42: A and B undefined, OV set) | A = FFh, B = the dividend, OV set, CY clear |
| Upper three bits of TL0 or TL1 in mode 0 (page 3-10) | they go on counting: TL is an 8-bit counter whose carry out of bit 4 goes to TH |
| Opcode A5h | runs as NOP, one machine cycle |
| Direct addresses that are no register of the 8051 | each is a byte that keeps what is written |
| Indirect addresses and a stack above 7Fh | 128 more bytes of RAM, as in an 8052 |
| Bits of PSW, IE, IP, PCON without a function | keep what is written |
| SBUF before a byte arrives | 00h |
| PUSH SP, POP SP | PUSH stores the value before the increment; POP leaves the byte read in SP |
| Timer 1 while timer 0 is in mode 3 | counts whenever it is not in its own mode 3, with its GATE and C/T; it sets no flag |
| The machine cycle in which a multi-cycle instruction reads a pin | the last one |
| A flag set by software and by hardware in the same machine cycle | the instruction, which writes at the end of the cycle, wins |

## Tests

All of it is functional simulation with Icarus Verilog; no board has run
this module.

`tools/test_mcs51.py` compares every instruction the core runs with the
model: the machine cycle in which it ends, the program counter, A, B, PSW,
SP, DPTR, the four port latches, TCON, TMOD, both timers, IE, IP and a sum
of the whole internal and external RAM.

With 60 seeds: 101 programs, 268,417 instructions, none different. They
are the 29 worked examples of the instruction descriptions (pages 2-28 to
2-75), every instruction on a port with pins held low from outside, the
interrupt enables and levels, ADD, ADDC and SUBB on boundary values, DA A on
its 1,024 cases, MUL and DIV, and random programs: plain, with the four
interrupt sources on both levels, and with timers and counters. The harness checks that the 256 opcodes run, that both timers
overflow in every mode as timer and as counter, and that the four sources
interrupt on both levels. Six more runs send and receive on the serial port
in modes 1 and 3, with SMOD, SM2, REN and the serial interrupt.

The harness then changes the core 84 times, 44 in the RTL and 40 in the
microprogram, and every change is rejected.

The model was written from the manual by the author of the core, so an
error in reading the manual can be in both. The worked examples of the
instruction descriptions are the check of the model that does not depend on
that, and the reference core below is a second one.

## Against a reference core

`tools/test_mcs51_reference.py` runs the same programs on palim_mcs51 and on
JT8051 (Jotego, GPL-3.0-or-later, commit f64dbe2 of jtcores), which is not in
this repository and is used only through its ports. It compares what can be
seen from outside: port latches, internal RAM writes and external data
accesses, in value, order and time. `tools/test_mcs51_card.py` does the same
with both cores running a sound card DSP firmware behind the card's mailbox.

With 80 seeds and the same programs plus ones that poll the flags: 161
programs, 32,272 events. palim_mcs51 gives the events
the model gives in every program. JT8051 gives them in the 100 programs
without interrupts, up to the first case of the table below or the first
one the manual leaves open, where the comparison of a program ends; in 43
of the 61 with interrupts it takes one at another point. Both cores count
twelve oscillator periods to the machine cycle and the same machine cycles
for every instruction; a port latch changes 13 oscillator periods later in
palim_mcs51 and an external access comes 18 later, always the same.

With the 2.02 and 3.02 firmware of a Sound Blaster DSP behind the mailbox
of the card, eight sequences of commands (identification, direct output and
input, single-cycle, auto-initialize and high-speed DMA playback, ADPCM,
recording, MIDI) give the same bytes read, DAC levels, DMA requests,
interrupts and MIDI output on both cores: 1,620 and 675 events. The
firmware is no part of this repository; the test takes the path of a file.

Where the two differ, the manual decides:

| Case | palim_mcs51 | JT8051 | Manual |
|---|---|---|---|
| Interrupt response | The first instruction of the routine starts four machine cycles after the cycle in which the flag is set, when nothing delays it | Two machine cycles earlier | Pages 3-24 and 3-25: the flag is polled in the cycle after the one that sets it and the call takes two; "a minimum of three complete machine cycles elapse between activation of an external interrupt request and the beginning of execution of the first instruction of the service routine". palim_mcs51 follows it |
| MOVX and the port 0 latch | Every MOVX writes FFh to the latch | The latch keeps its value | Page 3-9: "during any access to external memory, the CPU writes 0FFH to the Port 0 latch". palim_mcs51 follows it |
| XCH A,P0..P3 | A takes the pins | A takes the latch | Page 3-9: the read-modify-write instructions, which read the latch, are ANL, ORL, XRL, JBC, CPL, INC, DEC, DJNZ, MOV PX.Y,C, CLR PX.Y and SETB PX.Y; XCH is not one of them. palim_mcs51 follows it |
| DA A with AC set, CY clear and A from 94h to 99h | 9Ah to 9Fh, CY clear | FAh to FFh, CY clear | Page 2-39: six is added to the high nibble "if the carry flag is now set, or if the four high-order bits now exceed nine". They are nine. palim_mcs51 follows it |
| An interrupt waiting when RETI runs | One instruction of the interrupted program runs and then the call | Two instructions run before the call | Page 3-24: the call is blocked when "the instruction in progress is RETI or any write to the IE or IP registers". Page 3-26, single step: the CPU "will execute RETI, go back to the task program, execute one instruction, and immediately re-enter" the routine. palim_mcs51 follows it |
| IE0 or IE1 read in TCON while the interrupt is level-activated | The flag is the pin: set while it is low, clear when it is high | The bit does not follow the pin and keeps the value it had | Page 3-23: if the interrupt is level-activated "the external requesting source is what controls the request flag, rather than the on-chip hardware". palim_mcs51 follows it |
| Upper three bits of TL in mode 0 | Count on | Read as zero once the timer has counted | Page 3-10: "indeterminate and should be ignored". Neither is wrong |

With a routine that takes almost the whole period of its timer the first
two rows add up to a different rate. The 2.02 firmware plays 8-bit samples
with time constant D3h (45 machine cycles) and its routine, with the call
and one instruction of the main loop, takes 44: on palim_mcs51 the samples
are 45 machine cycles apart, on JT8051 46, in this bench, where the byte
asked for arrives within one pass of the wait loop.

## In a card

The pins are inputs of the module: `pN_i` has to be the latch `pN_o` ANDed
with what the board drives, as on the chip, whose pin a zero in the latch
pulls low. A port given a constant FFh reads back ones in bits the program
holds low. `bus_rd` and `bus_wr` stay high for a machine cycle: a peripheral
that wants one strobe takes their rising edge. The internal RAM is in the
module and reset does not clear it, as in the chip (page 3-26: "the internal
RAM is not affected by reset").

## Size

Quartus Prime 21.1 Lite, the module alone with every port a virtual pin,
EP4CE22F17C8, area settings (`tools/fit_module.py`), seed 1, fitted:

| Logic elements | Combinational | Registers | M9K | Memory bits | Multipliers | Fmax, slow 85 C | Fmax, slow 0 C |
|---|---|---|---|---|---|---|---|
| 532 | 497 | 191 | 3 | 26,624 | 0 | 61.63 MHz | 65.61 MHz |

The clock was constrained to 48 MHz: the setup slack is 4.6 ns. The module
does not reach 96 MHz. The program memory is outside and not counted.

Synthesis, fit and static timing of the module alone. Inside a machine the
numbers change with what surrounds it, and no board has been programmed.
