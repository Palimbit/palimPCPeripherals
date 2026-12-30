# MPU-401 MIDI interface, UART mode subset

`palim_mpu401_uart` is the host side of a Roland MPU-401 reduced to what a
program that uses UART mode needs: DATAPORT, STATPORT/COMPORT, the UART mode
command, RESET with its acknowledge, a MIDI OUT transmitter and an optional
MIDI IN receiver. The intelligent mode (sequencer, timers, track and
conductor requests) is not modelled.

## Sources

- Roland MIDI Processing Unit MPU-401 Technical Reference Manual, manual
  version 1.5 of 29 May 1985, CPU version 1.5A ("TRM p.", printed page).
- MMA/AMEI CA-033, MIDI 1.0 Electrical Specification Update [2014]
  ("CA-033 p.").

The documents are not included. No emulator, other core or driver was
consulted.

## Interface

See [interface](interface.md). The board hands over each bus cycle as a
one-clock strobe with the select applied: `rd` or `wr`, with `a0` choosing
DATAPORT (0) or STATPORT/COMPORT (1) and `wdata` the byte written. `rdata`
holds the byte read in the clock of `rd`; a DATAPORT read empties DATAPORT at
the end of that clock. `irq` is DSR* asserted. `midi_out` and `midi_in` are
the MIDI line levels, 1 while idle. `reset` returns the interface to its
power-up state. Parameters: `CLOCK_HZ` (default 80 MHz), `MIDI_BAUD` (31,250)
and `RX` (1: receiver present).

## Readings

| Behaviour | Model | Source |
|---|---|---|
| Ports | A0 0: DATAPORT read/write. A0 1: STATPORT read, COMPORT write | TRM p.7 |
| STATPORT | bit 7 DSR*: 0 while a byte waits in DATAPORT. bit 6 DRR*: 0 while a byte or command can be written | TRM p.7, p.57 |
| STATPORT bits 5-0 | read as 1 | *unknown*: the manual does not define them |
| Interrupt | DSR* is the open-collector interrupt output; `irq` = DSR* asserted, so every ACK and every MIDI IN byte interrupts until DATAPORT is read | TRM p.7, p.57 ("read DATAPORT to clear the DSR") |
| ACK | $FE in DATAPORT after a command | TRM p.13 |
| $3F UART mode | ACK, then DATAPORT writes go to MIDI OUT, MIDI IN bytes to DATAPORT; only $FF is recognised | TRM p.22 |
| $FF RESET | power-up state, buffers cleared; ACK $FE, except when it leaves UART mode | TRM p.13, p.22, p.37 |
| Other commands | outside UART mode: ACK only, no other effect | subset (intelligent mode absent) |
| Data writes outside UART mode | ignored | subset |
| MIDI frame | 31.25 kbaud, start bit 0, D0-D7 LSB first, stop bit 1; 320 us per byte | CA-033 p.2 |
| Transmit buffer | one holding byte while the previous byte is sent; bytes leave back to back. A write while DRR* is 1 is lost | subset; the host waits for DRR* (TRM p.57-59) |
| MIDI IN buffer | none: a byte that arrives while DATAPORT is full is lost (the MPU-401 keeps about 1,700 bytes in UART mode) | TRM p.62; subset |
| MIDI IN sampling | the middle of each bit from the start bit's falling level; a frame whose stop bit is 0 is dropped | CA-033 p.2 |

## Differences from the MPU-401

- No intelligent mode: commands other than $3F and $FF are only
  acknowledged; commands that return data ($A0-$AF) return only the ACK.
- No MIDI IN buffer beyond DATAPORT, and MIDI IN is not passed outside UART
  mode.
- The ACK is in DATAPORT in the clock after the command; the MPU-401's
  firmware takes longer. Hosts poll DSR*, so the time is not visible to a
  program that follows TRM p.57.
- MIDI THRU is not modelled.

## Verification

Suite `mpu401-uart` (sim/mpu401_uart_test.cpp, 80 MHz): power-up status,
ACK and interrupt on RESET and other commands, RESET over a waiting byte,
UART mode entry, three bytes on MIDI OUT with every bit exactly 2,560 clocks
and back to back, DRR* while the holding byte is full, commands ignored in
UART mode, RESET leaving UART mode without ACK, holding byte cleared by
RESET, MIDI IN byte with DSR* and interrupt, low stop bit dropped, byte lost
while DATAPORT is full, MIDI IN ignored outside UART mode. Negative controls
`mpu401-uart-exit-ack`, `-lsb-first`, `-drr` and `-rx-stop`. Simulation
only.

`sim/isa_mpu401_tb.sv` (Icarus Verilog) checks the decode of the card,
`palim_isa_mpu401`: every port with each setting, and that it follows the
settings taken during reset while the port does not change.
