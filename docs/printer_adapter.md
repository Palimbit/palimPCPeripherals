# IBM Printer Adapter

One file: `rtl/chips/palim_printer_adapter.sv`, `palim_printer_adapter`, the
parallel printer port of the IBM Personal Computer as an adapter card built
from TTL parts: an 8-bit data latch, a 5-bit control latch with
open-collector drivers, buffers that read both back from the connector pins,
a buffer for five status pins, and an interrupt driver.

Sources, by printed page number. None of the documents is in the repository.

- IBM Personal Computer Hardware Reference Library, *Printer Adapter*,
  6361507 ("PA" below): description (p.1), block diagram (p.2), programming
  considerations (p.3-5), connector (p.7), logic diagram (p.10).
- IBM Personal Computer *Technical Reference*, 6025005, August 1981 ("TR"):
  the same adapter on p.2-65 to 2-69 and its logic diagram on p.D-34.

## Ports

| Port | Dir | Meaning |
| --- | --- | --- |
| `clk`, `reset` | in | Service clock; `reset` is the RESET line of the bus, synchronous here. It clears the control latch and the pending response; the data latch keeps its value |
| `valid`, `ready`, `write`, `address[1:0]`, `wdata[7:0]` | | One access to the card, already decoded by the board. `address` is A1 A0 |
| `rsp_valid`, `rsp_ready`, `rdata[7:0]` | | The held response of each accepted access, as in `palim_ns16450`. `rdata` is FFh for a write |
| `data[7:0]` | out | Pins 9-2, +Data Bit 7-0, as the data latch drives them |
| `data_ext[7:0]` | in | Pins 9-2 driven high by an external device; 0 when only a printer is attached |
| `strobe_n` | out | Pin 1, -Strobe |
| `autofd_n` | out | Pin 14, -Auto Feed |
| `init_n` | out | Pin 16, -Initialize Printer |
| `slctin_n` | out | Pin 17, -Select Input |
| `ctrl_ext_low[3:0]` | in | An external driver pulls low pin 17 (bit 3), 16 (bit 2), 14 (bit 1), 1 (bit 0); 0 when only a printer is attached |
| `ack_n` | in | Pin 10, -Acknowledge |
| `busy` | in | Pin 11, +Busy |
| `pe` | in | Pin 12, +P.End (out of paper) |
| `slct` | in | Pin 13, +Select |
| `error_n` | in | Pin 15, -Error |
| `irq` | out | IRQ 7 as the card drives it: the level of pin 10 while enabled, 0 otherwise |
| `irq_enable` | out | The card drives IRQ 7 (control bit 4) |

The four control outputs are the levels on the pins: the card's driver
combined with `ctrl_ext_low`. All inputs are synchronous to `clk`; the board
synchronizes the lines that come from outside. There are no parameters.

## The five instructions

"The Printer Adapter responds to five I/O instructions; two output and three
input" (PA p.3). The command decoder is a 74LS155 on A0, A1, -IOW and -IOR
(PA p.10); the names WPA, WPC, RPA, RPB and RPC are its outputs.

| Access | Address | Port (first printer) | Behaviour | Source |
| --- | --- | --- | --- | --- |
| Write, WPA | 0 | 378h | Loads the 74LS374 data latch; bits 7-0 appear on pins 9-2 | PA p.3, p.10; TR p.2-67 |
| Read, RPA | 0 | 378h | The 74LS244 reads pins 9-2: the latch, ORed with any data an external device drives | PA p.4, p.10; TR p.2-68 |
| Read, RPB | 1 | 379h | Real-time status of pins 11, 10, 12, 13, 15 in bits 7-3 | PA p.4, p.10; TR p.2-68 |
| Write, WPC | 2 | 37Ah | Loads the 74LS174 control latch from bits 4-0 | PA p.3-4, p.10; TR p.2-67 |
| Read, RPC | 2 | 37Ah | Pins 17, 16, 14, 1 in bits 3-0 and the IRQ enable in bit 4 | PA p.5, p.10; TR p.2-68 |
| Write | 1, 3 | 379h, 37Bh | Selects nothing | PA p.10 |
| Read | 3 | 37Bh | No buffer is enabled: FFh (see [Readings](#readings)) | PA p.10 |

### Status, read of address 1

| Bit | Pin | Signal | Path | Reads |
| --- | --- | --- | --- | --- |
| 7 | 11 | +Busy | 74LS240 (inverting) | 0 while busy |
| 6 | 10 | -Acknowledge | XOR with +5 V, then 74LS240 | the pin: 0 during the acknowledge pulse |
| 5 | 12 | +P.End | XOR with +5 V, then 74LS240 | the pin: 1 out of paper |
| 4 | 13 | +Select | NOR as inverter, then 74LS240 | the pin: 1 selected |
| 3 | 15 | -Error | 74LS125 | the pin: 0 on error |
| 2-0 | | | not driven | 1 |

The pins and bits are those of PA p.4 and TR p.2-68; TR marks pin 11 with an
asterisk and the logic diagrams show the inversion. "All inputs are real
time signals (not latched)" (TR p.2-69).

### Control, address 2

| Bit | Written | Pin | Driver | After RESET |
| --- | --- | --- | --- | --- |
| 4 | IRQ enable | | 5Q of the 74LS174 | 0 |
| 3 | 1 = pin low | 17, -Select Input | one 7405 | pin high |
| 2 | 1 = pin high | 16, -Initialize Printer | two 7405 in series | pin low |
| 1 | 1 = pin low | 14, -Auto Feed | one 7405 | pin high |
| 0 | 1 = pin low | 1, -Strobe | one 7405 | pin high |

"The four least significant bits present their outputs, or inverted versions
of their outputs, to the respective pins" (PA p.3). RESET drives the CLR
input of the 74LS174 (PA p.10), which gives the states of the table on PA
p.5 and TR p.2-68: IRQ enable 0, pin 17 high, pin 16 low, pin 14 high, pin 1
high. Pin 16 low is the printer's initialize signal: "a reset from the
power-on circuit is also ORed with a program output point, allowing a device
to receive a 'power-on reset'" (PA p.1). The printer stays in that state until
software writes bit 2 as 1.

The read returns the pins, not the latch: pins 1, 14 and 17 through the
inverting 74LS240, pin 16 through a 7405 and then the 74LS240, and +IRQ EN
through a 74LS125. Without external drive "data read by the system unit's
microprocessor will match data last written ... in the same bit positions"
(PA p.5). Bits 7-5 are not driven and read 1: E0h after RESET.

### Open-collector pins

Pins 1, 14, 16 and 17 "are driven by open-collector drivers pulled to +5 Vdc"
through 4.7 kohm resistors (PA p.4). An external driver on one of these pins
can only pull it low, and the read of address 2 shows the result: "that data
will be ORed with data applied to the pins" (PA p.5).

| Pin | Level | Bit read |
| --- | --- | --- |
| 1 | high unless bit 0 is 1 or `ctrl_ext_low[0]` | bit 0 = not pin |
| 14 | high unless bit 1 is 1 or `ctrl_ext_low[1]` | bit 1 = not pin |
| 16 | high only if bit 2 is 1 and not `ctrl_ext_low[2]` | bit 2 = pin |
| 17 | high unless bit 3 is 1 or `ctrl_ext_low[3]` | bit 3 = not pin |

Software that writes 0 to bits 3, 1 and 0 and 1 to bit 2 releases the four
pins and can then read four inputs there.

### Data pins

The 74LS374 has its output enable tied to ground (PA p.10): the data pins are
always driven. They "are each capable of sourcing 2.6 mA and sinking 24 mA"
and "it is essential that the external device does not try to pull these
lines to ground" (PA p.3). An external device that drives them in spite of
that is seen ORed with the latch in the read of address 0 (PA p.4);
`data_ext` is that device.

## Interrupt

"If bit 4 is written as a 1, the card will interrupt the system unit's
microprocessor on the condition that pin 10 changes from high to low"
(PA p.3-4). On the logic diagram of PA p.10 IRQ 7 is the output of a 74LS125
whose enable is -IRQ EN and whose input is pin 10:

- With bit 4 = 0 the driver is off and the card does not drive IRQ 7:
  `irq_enable` = 0, `irq` = 0.
- With bit 4 = 1 IRQ 7 is the level of pin 10: high while the printer is
  idle, low during the -Acknowledge pulse, high again at its end.
  `irq_enable` = 1, `irq` = `ack_n`.

Nothing on the card latches the request, and no read clears it. An
edge-triggered interrupt controller sees one rising edge per acknowledge
pulse, at the end of the pulse.

## Readings

The documents do not settle these; the model takes the smallest reading.

- **Input of the IRQ 7 driver.** The two logic diagrams differ. On PA p.10
  the 74LS125 takes pin 10 itself; on TR p.D-34 it takes the output of the
  XOR that feeds status bit 6, the complement of pin 10, so IRQ 7 would be
  high only during the acknowledge pulse and rise at its start. Both texts
  have the same sentence about pin 10 changing from high to low. The model
  follows PA p.10, the adapter's own manual and the later of the two
  drawings.
- **IRQ 7 while disabled.** The driver is off and the line takes whatever
  level the board gives it. `irq` is 0 then, and `irq_enable` tells the board
  that the card is not driving. With a line that rests low, setting bit 4
  while -Acknowledge is high is a rising edge.
- **Bits that no buffer drives.** Status bits 2-0, control bits 7-5 and the
  whole byte at address 3 come from card data lines that nothing drives while
  the 74LS245 passes them to the bus (PA p.10). The documents give no level.
  The model reads 1, the level of open LS-TTL inputs.
- **"Data bits 0-2 are not included".** PA p.5 and TR p.2-68 say this of the
  read of address 2, under a table and a logic diagram in which bits 4-0 are
  read and bits 7-5 are the ones without a buffer. The model follows the
  table and the diagram.
- **Power-up of the data latch.** The 74LS374 has no clear input and RESET
  does not reach it. Its content after power-up is not defined; the model
  starts at 00h and `reset` leaves it alone.
- **Pins with nothing connected.** The documents give no level for open
  inputs. The module takes the pin levels from the board; a board with no
  printer attached that follows the level of open LS-TTL inputs ties
  `ack_n`, `busy`, `pe`, `slct` and `error_n` to 1 (status 7Fh).
- **Latch timing.** The latches load on the rising edge of WPA and WPC, the
  end of the write strobe; the model loads them in the service clock that
  accepts the access. A read returns the pins as they are in that clock.
- **An access during RESET.** The model answers it; a write then changes
  nothing.

## Board use

The card selects itself with A9-A3 and AEN and does not connect A2 (PA
p.10): its four addresses repeat once in a block of eight, 378h-37Fh with
jumper J1 as drawn and 278h-27Fh with the jumper moved (A8 is compared
through an XOR). The I/O map of the IBM 5170 Technical Reference, 6280070,
p.1-38, lists "378-37F Parallel printer port 1" and "278-27F Parallel
printer port 2". The board decodes the range of its card, passes A1 A0 as
`address` and routes `irq` to the interrupt request of the port (IRQ 7 on
the IBM card) while `irq_enable` is 1.

A printer sink connects to `data`, `strobe_n`, `autofd_n`, `init_n` and
`slctin_n` and drives `ack_n`, `busy`, `pe`, `slct` and `error_n`;
`data_ext` and `ctrl_ext_low` are 0 unless a device that drives those pins
is attached.

## Not modelled

- Pin timing and electrical behaviour: propagation delays, the 30 ohm series
  resistors and 0.0022 uF capacitors on the outputs (PA p.10), drive
  currents, the rise time of the open-collector pins.
- A real conflict on the data pins: the read is the OR of PA p.4.
- The address decode and jumper J1, which belong to the board.
- No physical adapter was measured. Everything is simulation.

## Tests

| Suite | What it checks |
| --- | --- |
| `printer-adapter` | The reset states of pins 17, 16, 14, 1 and of the IRQ enable, and E0h at address 2; all 256 data values on the pins and read back; only address 0 loads the data latch; external data ORed into the read; RESET leaves the data latch; all 256 control values: pin polarities, IRQ enable from bit 4, read-back with bits 7-5 at 1; the sixteen external pull-downs against the sixteen control values, pins and read-back; the 32 combinations of the five status pins, bit by bit, real time, bits 2-0 at 1, no status latch; IRQ 7 off while disabled, the level of pin 10 while enabled, not latched, not cleared by reads, released by bit 4 and by RESET; address 3 reads FFh and writes nothing; ten characters sent with data, -Strobe and a printer that answers with Busy and -Acknowledge, one rising edge of IRQ 7 per character; the held response |

Negative controls (`component.json`) mutate the RTL; each must make the
suite fail with the expected message:

| Control | Mutation |
| --- | --- |
| `printer-adapter-strobe-polarity` | pin 1 follows bit 0 without inversion |
| `printer-adapter-init-polarity` | pin 16 inverted like the other three |
| `printer-adapter-reset-control` | RESET does not clear the control latch |
| `printer-adapter-reset-data` | RESET clears the data latch |
| `printer-adapter-init-readback` | bit 2 read as the complement of pin 16 |
| `printer-adapter-control-float` | control bits 7-5 read 0 |
| `printer-adapter-readback-latch` | address 2 reads the latch instead of the pins |
| `printer-adapter-data-ext` | external data not seen at address 0 |
| `printer-adapter-write-decode` | a write of address 1 loads the data latch |
| `printer-adapter-irq-bit` | IRQ enable taken from bit 3 |
| `printer-adapter-busy-polarity` | status bit 7 not inverted |
| `printer-adapter-status-order` | status bits 6 and 5 exchanged |
| `printer-adapter-status-float` | status bits 2-0 read 0 |
| `printer-adapter-irq-gate` | IRQ 7 driven while disabled |
| `printer-adapter-irq-polarity` | IRQ 7 is the complement of pin 10 |
| `printer-adapter-read-3` | address 3 reads the control port |
| `printer-adapter-a1-alias` | a write of address 3 loads the control latch |
