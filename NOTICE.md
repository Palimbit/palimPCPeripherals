# Source and license notices

Copyright (c) 2026 rtzor (Palimbit). Palimbit maintains this component, which
was extracted from the same author's PC1512 and PC1640 FPGA projects; earlier
private revisions named the holder as "PC1512 FPGA contributors". It is
licensed under GPL-3.0-or-later; the full text is in LICENSE.

No license had been decided during private development. Most files already
carried a GPL-3.0-or-later header; until 19 November 2026 the timer, some
tests and the tools carried a placeholder MIT header that the copyright owner
had not chosen, and an accompanying MIT text. No copy was distributed under
it. On that date the owner set GPL-3.0-or-later for everything, the first and
only license this component has been released under. The placeholder text is
not shipped; dated records and evidence that say "MIT" describe those private
working files, not the current terms.

The modules come from matching PC1512 and PC1640 implementations. ORIGIN.json
keeps the source hashes, branches and base commits of the extraction, and
verification/rtc-fdc-intake-20261112.json those of the later clock-chip and
seek-delay intake. Extraction changed module names, license headers and line
endings, not behaviour.

The floppy controller is the exception: the two projects had copies that had
drifted apart, and `palim_fdc765` joins them. verification/fdc-intake-20261120.json
records both sources and what was taken from each.

`palim_wd37c65` was written for this project from the Western Digital
WD37C65/A/B and WD37C65C data sheets. No other emulator's code was consulted.
The data sheets are not included. verification/wd37c65-20261121.json,
verification/wd37c65-clock-hz-20261122.json,
verification/wd37c65-datasheet-20261124.json,
verification/wd37c65-reset-poll-20261124.json and
verification/wd37c65-dchg-20261125.json record its history.

The cascade mode of `palim_pic8259_core` was written for this project from
the Intel 8259A data sheet (231468-003) and the IBM 5170 Technical Reference;
no other emulator's or core's code was consulted, and the documents are not
included. verification/pic8259-cascade-20261123.json records it.

`palim_dma8237_core` with `PLAIN=1`, `palim_ls612` and `palim_at_dma` were
written for this project from the Intel 8237A data sheet (231466-005) and the
IBM 5170 Technical Reference; no other emulator's or core's code was consulted
for behaviour, and the documents are not included. The 74LS612 data sheet was
not used. verification/dma8237-at-20261123.json records them.

`palim_pit8254` and `palim_pit8254_counter` were written for this project
from the Intel 8254 data sheet (231164-005) and the IBM 5170 Technical
Reference; no other emulator's or core's code was consulted for behaviour, and
the documents are not included. They share no logic with `palim_pit8253`.
verification/pit8254-20261123.json records them.

`palim_ata_disk` was written for this project from the AT Attachment
standard draft X3T10 791D revision 4c (ANSI X3.221) and the Conner
CP30064/CP30084/CP30104 Product Manual (00501-045); no other emulator's or
core's code was consulted for behaviour, and the documents are not included.
verification/ata-disk-20261124.json records it.

`palim_ne558` and `palim_game_adapter` were written for this project from
the NE558 product specification (Philips Semiconductors, 1994), the IBM Game
Control Adapter manual (6361493) and the IBM Personal Computer Technical
Reference (6025005); no other emulator's or core's code was consulted for
behaviour, and the documents are not included. NE558 is a Signetics (Philips)
part number, used only to say which chip the module is compatible with.
verification/game-adapter-20261124.json records them.

`palim_ns16450` and `palim_ns16450_xin` were written for this project from
the National Semiconductor NS16450, INS8250A, NS16C450, INS82C50A data sheet
(Data Communications / Local Area Networks / UARTs Handbook, 1990); no other
emulator's or core's code was consulted for behaviour, and the document is not
included. They share no logic with `palim_uart8250`.
verification/ns16450-20261124.json records them.

`palim_printer_adapter` was written for this project from the IBM Printer
Adapter manual (6361507) and the IBM Personal Computer Technical Reference
(6025005); no other emulator's or core's code was consulted for behaviour, and
the documents are not included.
verification/printer-adapter-20261124.json records it.

`palim_vl16c451` was written for this project from the Silicon Logic
LD1107/16C451 data sheet, a part its maker describes as pin and function
compatible with the VLSI Technology VL16C451, and the Texas Instruments
TL16C451, TL16C452 data sheet (SLLS053C); no other emulator's or core's code
was consulted for behaviour, and the documents are not included. VL16C451,
LD1107 and TL16C451 are part numbers of those companies, used only to say
which chip the module is compatible with.
verification/vl16c451-20261124.json records it.

`palim_ds1287` was written for this project from the Dallas DS1287 data sheet
(first page), the Maxim DS12887 data sheet, which declares that part identical
in form, fit and function to the DS1287 apart from extra RAM, and the Motorola
MC146818A data sheet (ADI1026R3); no other emulator's or core's code was
consulted for behaviour, and the documents are not included. DS1287, DS12887
and MC146818A are part numbers of those companies, used only to say which
chip the module is compatible with.
verification/ds1287-20261126.json records it.
`palim_mpu401_uart` was written for this project from the Roland MPU-401
Technical Reference Manual (version 1.5, 1985) and the MIDI 1.0 Electrical
Specification Update CA-033 (2014); no other emulator's, core's or driver's
code was consulted for behaviour, and the documents are not included. Roland
and MPU-401 are names of their owners, used only to say which interface the
module is compatible with.
verification/mpu401-uart-20261211.json records it.
`palim_isa_mpu401`, the ISA card around it (port decode at 330h or 300h,
DSR* on IRQ 2 of the slot), was written for this project from the same
manual (p.7).

BIOS, keyboard MCU firmware, fonts, disks and third-party simulation binaries
are not included. Intel, NEC, National, Motorola, Western Digital, Texas Instruments, VLSI Technology, Silicon Logic, Conner, IBM, Amstrad and Olivetti names and part
numbers describe what the modules are compatible with. They do not imply
endorsement by those companies or complete fidelity to their silicon.

The files under sim/reference are frozen copies of earlier versions, used only
by equivalence tests. sim/fixtures/pc1512_system_control.sv is a test-only
fixture.

Later changes are recorded in verification/maintenance-20261112.json, and the
rename of the Amstrad modules and the license headers in
verification/rename-20261119.json.
