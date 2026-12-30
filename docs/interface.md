# Interface contract

All inputs are synchronous to the service clock unless a module explicitly
contains synchronizers. All transaction interfaces retain separate request and
response valid/ready. A stalled accepted response is held; a stretched request
is accepted only when ready is asserted. Board adapters must decode each port
and provide reset, enables and interrupt routing appropriate to the machine.

* `palim_pic8259`: single 8086-mode controller. IRQs must be synchronized before
  entry. INTA is a complete transaction; inta_end represents release of the
  physical pulse for AEOI behavior. MCS-80 vectoring is unsupported.
  `palim_pic8259_core` with `CASCADE=1` adds master/slave cascade operation
  through `sp`, `cas_in`, `cas_out`, `cas_drive` and `rsp_drive`; see
  [pic8259.md](pic8259.md).
* `palim_dma8237`: four channels, PC page registers and byte transfer handshake.
  Supply tick4 and HRQ/grant arbitration. This is the subset the PC1512 and
  PC1640 use; memory-to-memory and electrical 8237 pin timing are not implemented.
  `palim_dma8237_core` with `PLAIN=1` has the same ports and no page registers;
  `palim_ls612` is the AT page register file and `palim_at_dma` the AT pair
  with 24-bit addresses and `transfer_word`; see [dma8237.md](dma8237.md).
* `palim_uart8250`: INS8250 registers and serial/modem signals, no FIFO or scratch
  register. Supply the 1.8432 MHz enable. Internal loopback and interrupt behavior
  follow the INS8250, not later UART derivatives. LSR bit 6 is therefore TSRE,
  the shift register alone: "set whenever the transmitter shift register is
  idle" and cleared by the transfer from the holding register (IBM PC XT
  Technical Reference 1502237, Asynchronous Adapter; PC1512 Technical
  Reference, 3.4). It is not the TEMT of later parts, which also needs the
  holding register empty.
* `palim_uart_clock48`: 24/625 service-clock enable generator. Service
  clock must be 48 MHz. Do not instantiate it at CPU or SDRAM clock rates.
* `palim_amstrad_xt_keyboard`: host make code plus pressed level, six joystick bits
  and two mouse buttons. The two keyboard lines are open-collector release
  indications; a board provides their logical/pin integration. Its serial,
  ACK and reset timing assumes 48 MHz. It is not PS/2 or ASCII.
  `REPEAT_DELAY_MS` is how long a key is held before its code repeats: 1000,
  the default, for the PC1512 keyboard (PC1512 Technical Reference, 1.15.4:
  "more than one second") and 500 for the PC1640 keyboard (PC1640 Technical
  Reference, 1.15.4: "one half second"). Both repeat every 83 ms. Ctrl, both
  Shift, Alt, Caps Lock, Num Lock, Scroll Lock and Ins do
  not repeat; the PC1640 reference names only Pause/Break and the PC1512 one
  gives no list, so the others are a reading, not a documented fact.
* `palim_amstrad_xt_keyboard_rx`: falling-edge MSB-first eight-bit receiver, with line
  synchronization, enable qualification and backpressure. ACK belongs to the
  board control-port latch, not to this receiver.
* `palim_amstrad_xt_mouse`: synchronous coordinate steps, positive right/up, one
  increment per asserted service edge. Reads preserve counters; writes to
  selected even ports clear them. Warm reset clears motion and drains an
  accepted response. A clear wins over a simultaneous step on the same
  axis: a model choice, not a hardware measurement.

The precise reset/status ports and widths are declared in the RTL. Each module
is independent; its reported probes remain observers. The tests use directed
bus/protocol checks and targeted negative controls.

Optional PIT: see [8253 contract](pit.md); 48 MHz chip service clock, explicit
channel edge enables, separate accepted request and held response.

8254 PIT: see [8254 contract](pit8254.md); `palim_pit8254` has the same
request/response bus, a CLK enable `clk_tick[2:0]` and `gate[2:0]` per
counter, and `out[2:0]`; any service clock.

ATA disk: see [ATA disk contract](ata_disk.md); `palim_ata_disk` takes one
register access per request with `cs0`/`cs1`, `address[2:0]` and 16-bit data, a
held response with `rsp_float`, gives `iocs16`, `intrq` with `intrq_enable`,
and reads and writes 512-byte sectors of an image by LBA through
`sec_req_*`, `sec_rd_*`, `sec_wr_*` and `sec_done_*`; any clock (`CLOCK_HZ`).

Game adapter: see [game adapter contract](game_adapter.md);
`palim_game_adapter` takes one access to port 201h per request (write fires,
read returns switches and one-shots) on the request/response bus of
`palim_pit8254`, a `tick` enable of `TICK_HZ`, four potentiometers in ohms
(`axis_ohms`), `axis_open` and `button`; `palim_ne558` is the quad timer it
uses. Any service clock.

NS16450 UART: see [NS16450 contract](ns16450.md); `palim_ns16450` has the
same request/response bus with `address[2:0]`, an XIN enable `xin_tick`,
`baudout` and `rclk_tick` (tie them together as PC cards do), `sin`/`sout`,
active-low modem lines and `intr`; OUT 2 gating of `intr` belongs to the board.
`palim_ns16450_xin` gives the 1.8432 MHz `xin_tick` at any clock (`CLOCK_HZ`).

Printer adapter: see [printer adapter contract](printer_adapter.md);
`palim_printer_adapter` has the same request/response bus with
`address[1:0]`, the connector pins as levels (`data`, `strobe_n`, `autofd_n`,
`init_n`, `slctin_n` out; `ack_n`, `busy`, `pe`, `slct`, `error_n` in;
`data_ext` and `ctrl_ext_low` for a device that drives the output pins) and
`irq` with `irq_enable`. Any service clock.

VL16C451 UART and printer port: see [VL16C451 contract](vl16c451.md);
`palim_vl16c451` has the chip's own bus pins instead of the request/response
bus: `csa_n` and `csp_n`, `a[2:0]`, `ior_n`, `iow_n`, `d_in`, `d_out` with
`rdout`, and `reset_n`. A read acts in the clock its strobe is first low, a
write when `iow_n` rises. `xtal1_tick` is the 1.8432 MHz enable; `ints` with
`ints_oe` and `intp_n` with `intp_oe` are the two three-state interrupt pins;
`pd_out`, `pd_oe` and `pd_in` are the printer data pins, and the four
open-drain control pins have an `_out` and an `_in` each. Any board clock.

DS1287 real-time clock: see [DS1287 contract](ds1287.md). `palim_ds1287`
takes each bus cycle as a one-clock strobe with CS~ applied: `as_strobe`
latches `ad_in[5:0]` as the address, `rd_strobe` reads the addressed byte
(`ad_out`, valid in that clock; the read acts at its end) and `wr_strobe`
writes `ad_in`. `reset` is RESET~ asserted, `tick32768` the internal crystal
enable, `image_address`/`image_data` a read without side effects for a host
save, `irq` IRQ~ asserted. Any board clock.
MPU-401 in UART mode: see [MPU-401 contract](mpu401_uart.md). `palim_isa_mpu401` is the
ISA card around it: an 8-bit I/O request with `io_valid`, `io_write`, `io_port` and `io_wdata`,
answered with `io_rsp_valid` one clock later (`io_ready` is always 1), plus `probe_*` for a
board's address decode, `irq9` and the MIDI lines.
`palim_mpu401_uart` takes each bus cycle as a one-clock `rd` or `wr` strobe
with the select applied; `a0` 0 is DATAPORT, 1 STATPORT (read) or COMPORT
(write). `rdata` is valid in the clock of `rd`; a DATAPORT read acts at its
end. `irq` is DSR* asserted; `midi_out`/`midi_in` are the MIDI line levels,
1 while idle. Any board clock of at least 16 times the MIDI bit rate
(`CLOCK_HZ`, default 80 MHz).

## Reset and physical limits

Request/response wires are synchronous protocol interfaces, not physical ISA
pins. Map them in the host; do not use a peripheral's ready as universal READY
or infer ownership from it. Each accepted response remains stable until consumed.
The PIC/UART/mouse separate bus-reset handling from system-reset state changes:
an already accepted snapshot may drain through a warm reset, while a bus reset
cancels the bus response. Use the actual module's reset contract rather than
assuming all blocks reset their status and observations identically.

The 8237 model supports a PC1512 page-register profile (shared page0/1, separate
page2/3) and 16-bit address wrap within the selected page. It is not a generic
32-bit DMA engine. abort/reply-draining and byte-transfer grants belong to the
host's arbitration contract. Keyboard attach changes should be coordinated with
reset; hot-plug line recovery is not qualified by the tests.

The UART interrupt-service gap is one 1.8432 MHz enable in this model, an explicit
functional approximation rather than a measured INS8250 pin pulse. Mouse events
represent logical one-eighth-millimetre increments; raw quadrature/host scaling
must be handled before this interface. PIT rise/fall events are distinct from
service clocks. See the dedicated PIT contract for undefined-count policies.
