# palimPCPeripherals

The support chips of a PC/XT-class motherboard, plus the Amstrad keyboard and
mouse, for FPGA recreations of 1980s computers. Written in SystemVerilog.

**License: [GPL-3.0-or-later](LICENSE).** It is free software, and any core
that includes it has to be distributed with its source under the same terms.

The modules were written for Amstrad PC1512 and PC1640 cores and later pulled
out into their own project so that other machines can share them.
`palim_wd37c65` was added for the Olivetti PCS86 and PCS286 cores, and the
cascade mode of the 8259A, the AT DMA pair and the 8254 timer for AT-class cores. Each one is
independent: use only the ones your core needs.

## Version

0.1.1

The tag `v0.1.1` of this repository marks the commit of this version. Its RTL is
the one of commit `be55532` of `palimPCPeripherals-dev`, the development repository.

Changes since 0.1.0:

- New module `palim_f82c206`, the OPTi F82C206 integrated peripheral
  controller ([docs/f82c206.md](docs/f82c206.md)).
- `palim_pic8259` and `palim_at_pic_compact`: after a poll read, INT falls
  before it shows another waiting request; in special mask mode, a level in
  service no longer blocks the requests that are not masked.
- `palim_rtc146818`: the parameter `TIME_BASE_SELECT` lets register A select
  the other time bases of the chip. It is off by default.
- `palim_wd37c65`: the parameter `HEAD_LOAD` applies the head load and unload
  times of SPECIFY. It is off by default.
- `palim_isa_mpu401`: the port decode no longer stays unknown in an event
  driven simulator until the port changes. The logic is meant to be the same.

## Status

This is an experimental release. Every module passes its own simulation
tests. They model how the chips behave for software, not every pin or every
mode of the real parts, and none of them has been compared against real
hardware on a bench. The limits of each one are listed below.

## How it was made

This component was made with generative AI through agentic development: AI
coding agents did the work under the author's direction.

The tests in this repository are the evidence that it works.

## Experimental, no warranty

Treat this as an experimental project for retrocomputing and learning. It is
not ready for production use and is not meant for commercial, industrial or
safety-related designs.

As the GPL says, it comes with no warranty of any kind. If you use it, you do
so at your own risk, and the author accepts no responsibility for the results.

## What is in it

Standard chips:

| Module | Chip | Notes |
| --- | --- | --- |
| `palim_pic8259` | 8259A interrupt controller | 8086 mode: masks, EOI, rotation and poll. `palim_pic8259` is the single controller; `palim_pic8259_core` with `CASCADE=1` can also be the master or a slave of a cascade, as on the IBM PC AT. No MCS-80 mode |
| `palim_dma8237` | 8237 DMA controller | Four channels with PC page registers, byte transfers. No memory-to-memory mode. `palim_dma8237_core` with `PLAIN=1` is the chip without page registers |
| `palim_ls612` | 74LS612 memory mapper | Sixteen 8-bit registers and a mapped output, as the IBM PC AT uses it for its DMA page registers. Only that use |
| `palim_at_dma` | IBM PC AT DMA | Two 8237A with channel 4 cascading channels 0-3, the 74LS612 page registers, byte channels 0-3 and word channels 5-7 with 24-bit addresses |
| `palim_pit8253` | 8253 timer | Three counters, modes 0 to 5, binary and BCD. Uses `palim_pit_channel` |
| `palim_pit8254` | 8254 timer | Three counters, modes 0 to 5, binary and BCD, counter latch and read-back commands, CLK as a clock enable. A separate chip from the 8253; uses `palim_pit8254_counter` |
| `palim_uart8250` | INS8250 serial port | Registers, modem signals and loopback. No FIFO: it is not a 16550 |
| `palim_ns16450` | NS16450 / INS8250A serial port | Every register, baud generator, 5-8 bit framing with all parity and stop modes, break, line and modem status, prioritized interrupts and loop mode, as on ISA multi-I/O cards. No FIFO. A separate chip from the INS8250; `palim_ns16450_xin` makes its 1.8432 MHz clock from any system clock |
| `palim_rtc146818` | 146818 real-time clock | Time, calendar with leap years, alarm, periodic interrupt and 50 bytes of CMOS memory. Only a 32.768 kHz crystal; `TIME_BASE_SELECT` lets register A select the other bases. The memory is not kept when the FPGA loses power: the core has to save and reload it, for example with `palim_battery_rtc` |
| `palim_fdc765` | µPD765A floppy controller | Works on sector images, drives A and B, DMA or not. No flux or data separator model. Uses `palim_fdc765_seek_delay` |
| `palim_ata_disk` | ATA (IDE) hard disk | The Conner CP30104 (121.7 MB, 1991) as Drive 0 through its task file: PIO commands, translation, read/write multiple, power modes, IDENTIFY. Works on a sector image addressed by LBA. The host adapter decode belongs to the board |
| `palim_ne558` | NE558 quad timer | Four edge-triggered one-shots, t = RC from a resistance input per timer, the RESET pin and open inputs, timed by a clock enable |
| `palim_game_adapter` | PC game control adapter (port 201h) | The IBM Game Control Adapter circuit: an OUT fires the four one-shots of a `palim_ne558`, an IN reads four switches and the one-shots; 24.2 us + 0.011 us per ohm. The port decode belongs to the board |
| `palim_printer_adapter` | IBM Printer Adapter (parallel port) | The TTL circuit of the adapter: data latch on pins 2-9, control latch with open-collector drivers on pins 1, 14, 16 and 17, both read back from the pins, real-time status of five pins, IRQ 7 from -Acknowledge with its enable bit, RESET states. Connector pins as ports for a printer sink. The port decode belongs to the board |
| `palim_vl16c451` | VL16C451 serial and printer port | One 16C450-class UART (every register, baud generator, 5-8 bit framing with all parity and stop modes, break, prioritized interrupts, loop-back) and a bidirectional Centronics printer port with its direction control and ACK interrupt, behind the chip's own pins: two chip selects, A0-A2, read and write strobes. No FIFO. Written from the data sheet of the pin-compatible Silicon Logic LD1107 and the TL16C451 |
| `palim_ds1287` | DS1287 real-time clock module | The Dallas module with its own crystal and cell: 64 bytes (time, calendar, alarm, registers A-D, 50 bytes of RAM, AD6 not decoded), binary/BCD, 12/24 h, leap years, daylight saving, alarm, periodic and update interrupts, oscillator control by DV bits. A separate chip from the HD146818; written from the DS1287, DS12887 and MC146818A data sheets. The memory is not kept when the FPGA loses power: the core has to save and reload it |
| `palim_mpu401_uart` | MPU-401 MIDI interface, UART mode | The host side of the Roland MPU-401 for UART-mode programs: DATAPORT, STATPORT (DSR*, DRR*) and COMPORT, $3F UART mode and $FF RESET with the $FE acknowledge (none when RESET leaves UART mode), DSR* as the interrupt, MIDI OUT at 31.25 kbaud with one holding byte, optional MIDI IN into DATAPORT. No intelligent mode. Written from the MPU-401 Technical Reference Manual and the MIDI 1.0 electrical specification. The port decode belongs to the board |
| `palim_isa_mpu401` | MPU-401 MIDI interface card, ISA | `palim_mpu401_uart` with the card's port decode (330h-331h, or 300h-301h), taken at reset with an enable, and DSR* on IRQ 2 of the slot (IRQ9 of an AT). The card drives the data lines on every read of its ports. The MIDI IN receiver is a parameter |
| `palim_mcs51` | Intel 8051 microcontroller | The MCS-51 instruction set with the machine cycles of each instruction, 128 bytes of internal RAM, four ports with the read-modify-write rule, timer/counters 0 and 1 in their four modes, the serial port in modes 1 and 3, and five interrupt sources on two priority levels. A microprogram on one 8-bit datapath, with the registers and the internal RAM in block RAM; the program memory is outside. No idle or power-down mode, no serial modes 0 and 2. Written from the MCS 51 Microcontroller Family User's Manual |
| `palim_wd37c65` | WD37C65B floppy subsystem controller | The 765-compatible command set, the operations and control registers, Base/Special/PC AT modes, 250/300/500 kbit/s, 360K to 1.44M drives, parallel seeks on four units and the disk change bit, at any clock of 4 MHz or more (`CLOCK_HZ`, default 48 MHz). One file, `palim_wd37c65.sv` |

Files on the card:

| Module | What it does |
| --- | --- |
| `palim_battery_rtc` | Keeps the 64 bytes of a `palim_rtc146818` in a file of 512 bytes with a check byte, in place of the batteries. It works through the chip's guest port. A file is loaded when it is mounted and written one to two seconds after the last change. With `BOARD_TIME` the clock also takes the time that the board sends |
| `palim_battery_media` | Adds that file to the byte port of the disk images, as unit 3 behind the disks |
| `palim_time_packet` | Gives the time that a MiSTer sends its cores to `palim_battery_rtc`, byte by byte |

Clock helpers, all for a 48 MHz system clock: `palim_uart_clock48` and
`palim_rtc_clock48` generate the enables the UART and the clock chip need.

Amstrad keyboard and mouse:

| Module | What it does |
| --- | --- |
| `palim_amstrad_xt_keyboard` | Behaves like the keyboard of the Amstrad PC1512 and PC1640, including the joystick and mouse buttons that travel over the same cable |
| `palim_amstrad_xt_keyboard_rx` | The motherboard side: receives the keyboard's serial data |
| `palim_amstrad_xt_mouse` | The two position counters of the Amstrad mouse port |

The keyboard module imitates what the keyboard does. It does not run the
original keyboard firmware, and it does not speak PS/2: your core has to
translate from whatever input device it has. This project is not affiliated
with or endorsed by Amstrad, Olivetti or IBM, and "Intel", "NEC", "National",
"Motorola", "Texas Instruments", "Western Digital" and "Conner" part numbers are used only to say which chips the modules are compatible
with.

## Using it in a core

`rtl/native.f` lists the seven basic modules, `rtl/pit.f` adds the timer, and
`rtl/all.f` lists everything. `component.json` groups the files by function if
you want to pick them one by one.

Several modules expect an exact 48 MHz clock, as noted above; `palim_wd37c65`
takes its clock frequency as the parameter `CLOCK_HZ`. Your core
provides the address decoding, the reset, the wiring between interrupt and DMA
controllers, and any clock-domain crossing.

[docs/interface.md](docs/interface.md) describes the signals of each module.
[docs/pic8259.md](docs/pic8259.md) covers the interrupt controller and its cascade mode,
[docs/dma8237.md](docs/dma8237.md) the DMA controller and the AT DMA pair,
[docs/pit.md](docs/pit.md) the 8253 timer,
[docs/pit8254.md](docs/pit8254.md) the 8254 timer,
[docs/ata_disk.md](docs/ata_disk.md) the ATA hard disk,
[docs/game_adapter.md](docs/game_adapter.md) the game control adapter and the NE558,
[docs/ns16450.md](docs/ns16450.md) the NS16450 UART,
[docs/printer_adapter.md](docs/printer_adapter.md) the printer adapter,
[docs/vl16c451.md](docs/vl16c451.md) the VL16C451 UART and printer port,
[docs/ds1287.md](docs/ds1287.md) the DS1287 real-time clock,
[docs/mpu401_uart.md](docs/mpu401_uart.md) the MPU-401 in UART mode,
[docs/mcs51.md](docs/mcs51.md) the 8051 microcontroller,
[docs/fdc.md](docs/fdc.md) the floppy controller,
[docs/wd37c65.md](docs/wd37c65.md) the WD37C65B,
[docs/battery_file.md](docs/battery_file.md) the settings file of a clock chip and
[docs/rtc-fdc.md](docs/rtc-fdc.md) the clock chip and the seek-delay helper.

## Testing

You need Python 3.10 or later, Verilator 5, a C++20 compiler and GNU make.
Development is done on Windows with MSYS2 UCRT64; other platforms should work
but are not tested. No BIOS, font or disk image is needed.

```sh
python tools/run_tests.py --all --output build/all
python tools/run_tests.py --suite pit --output build/pit
python tools/run_tests.py --negative pic-EOI --output build/negative-pic
```

`python tools/check_lint.py` lints every synthesizable module with Verilator
`-Wall` and fails on any warning. The test benches are not linted.

The first `run_tests` command runs every test suite and the second only one. The third
breaks the design on purpose and checks that the tests notice; `component.json`
lists all of these negative controls. Each `--output` directory has to
be new and inside `build/`. Use `--verilator-root` if Verilator is not on your
PATH.

## What is and is not covered

- The chips are modelled as software sees them in a PC. Modes a PC never uses
  are mostly missing, and the tables above say which.
- Undefined or invalid programming of the timer is not guaranteed to match any
  particular chip revision.
- Some choices about how inputs are sampled are FPGA design decisions, not
  measurements of the original hardware.
- Sharing these modules does not make two machines the same: each core still
  has its own motherboard logic, video and firmware.
- Everything is simulation. Fitting, timing and testing on a board are the job
  of the core that uses the modules.

[docs/release-review.md](docs/release-review.md) lists the findings of an
earlier review.

## License

Copyright (c) 2026 rtzor (Palimbit).

palimPCPeripherals is released under the
[GNU General Public License, version 3 or later](LICENSE)
(GPL-3.0-or-later). That is the only license it is offered under.

In practice: if you distribute an FPGA core that includes these modules, the
core has to be distributed with its source under compatible terms.

The repository contains no BIOS, keyboard firmware, fonts or disk images.
[NOTICE.md](NOTICE.md) has the details.

## Project history and records

Until 19 November 2026 the three Amstrad modules were called `amstrad_xt_*`.
They gained the `palim_` prefix before the first release, and there is no
compatibility alias. The files under `sim/reference/` are frozen copies of
older versions, used only to check that newer ones behave the same; they keep
their original names.

The project keeps a record of where every file came from:
[ORIGIN.json](ORIGIN.json) and the files in `verification/`. Records and
evidence written before the rename still use the old names; that is
intentional. These commands check the trail:

```sh
python tools/check_release.py
python tools/rename_record.py
```

They verify file inventories and hashes. They say nothing about whether the
modules work.

Development happens in a private repository, `palimPCPeripherals-dev`. The
repository `palimPCPeripherals` receives the versions that are released.
