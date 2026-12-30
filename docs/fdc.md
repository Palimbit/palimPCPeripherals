# Floppy disk controller

`palim_fdc765` behaves like the µPD765A floppy controller of a PC, working on
sector images. It is one controller for drives A and B.

## What it models

- The command set of the chip at the level a BIOS and DOS use it: READ, WRITE,
  READ/WRITE DELETED, READ ID, FORMAT, SCAN, SEEK, RECALIBRATE, SPECIFY and
  the two SENSE commands, with DMA or without it.
- Seek times that follow the step rate set with SPECIFY. The arithmetic is in
  `palim_fdc765_seek_delay`.
- READY polling: when a drive becomes ready or stops being ready while the
  controller is idle, it raises the attention interrupt, as the chip does.
- Media of 512-byte sectors. Drive A: 40 cylinders, one or two sides, 8 or 9
  sectors per track, or one side with 10; or, as an 80-cylinder drive, two
  sides and 9 sectors. Drive B, when enabled: 80 cylinders, two sides, 9
  sectors, or 40 cylinders with `b_40_cylinders`.

How it follows the NEC µPD765A data sheet (1982 catalog edition) where this
matters to software:

- **Side.** HD, bit 2 of the second command byte, selects the side of the disk,
  as pin 27 does. The H byte is only compared with the ID, like C, R and N
  (p.471). The sector images have no ID of their own, so the ID of a sector on
  side HD always has H = HD, and a command whose H differs from HD ends with No
  Data (ST0 40h, ST1 04h) and moves no data. FORMAT writes the side HD selects
  and is refused in the same way if an ID it is given names another side, a
  track the image could not hold.
- **SCAN.** The sector is compared byte by byte and FFh, from the disk or from
  the host, always meets the condition (p.472). SCAN LOW OR EQUAL is met if no
  byte of the disk is higher, SCAN HIGH OR EQUAL if none is lower. ST2: SH only
  when all bytes are equal, SN when the condition is not met (p.473, Table 4).
- **Drive busy bits.** MSR bits 0-3 are set by a SEEK or RECALIBRATE and stay
  until SENSE INTERRUPT STATUS reads its end (p.473). A reset clears them.
- **RECALIBRATE** gives up after 77 step pulses without TRACK 0 (p.474): from
  cylinder 78 or 79 of an 80-cylinder drive it ends with ST0 70h plus the
  unit, and a second one reaches cylinder 0.
- **EOT.** A transfer ends after the sector whose number is equal to EOT
  (p.467). An EOT lower than R is therefore never reached: the transfer goes on
  until TC, or until the sector after the last one of the track is not found
  (ST0 40h, ST1 04h). MS-DOS FORMAT verifies a track with EOT = 0 and TC.
  Readings, where the sheet is silent: after TC the result ID is then R + 1, the
  "less than EOT" row of Table 2 (p.471), and MT does not change to side 1. SCAN
  with STP = 2 also ends on the sector before EOT with SN; the sheet only says
  that skipping EOT is an abnormal termination (p.473). READ A TRACK counts
  sectors up to EOT (p.471), which this model does not follow; with EOT lower
  than R it is still refused.

It does not model flux, the data separator or copy protection, and it does not
read or write image files: your core supplies the sectors.

## Settings

| Parameter | Meaning |
| --- | --- |
| `ENABLE_B` | 1 adds drive B. With 0 its logic is not built |
| `A_CYLINDERS` | Cylinders of drive A: 40 (the default) for a 5.25 inch drive, 80 for a 3.5 inch 720 KiB one |
| `MEDIA_TIMEOUT_CLOCKS` | How many clocks the controller waits for a sector byte before reporting an error |

The inputs `a_8spt`, `a_10spt` and `a_single_sided` describe the disk in drive
A. They are inputs because a disk can be changed while the machine runs.

## Ports

- `io_*`: the three registers of the controller (digital output register,
  main status and data), as a ready/valid request with a reply.
- `irq6`, `drq2`, `tc`, `dma_*`, `dma_complete`: the interrupt and the DMA
  channel. Your core connects them to the interrupt and DMA controllers.
- `media_*`: one request per byte of a sector, by drive, sector number and
  offset. A write can mark the sector as deleted.
- `drive_ready`, `media_present`, `write_protected` and the `_b` versions:
  the state of each drive.
- `motion_*`: when each drive starts to move and at what step rate. They exist
  so that a drive sound model can follow the heads. Leave them unconnected if
  you do not use one; the synthesis tool then removes that logic. With `fast`
  at 1, `motion_started` still pulses once per SEEK or RECALIBRATE, but
  `motion_active` lasts at most one controller microsecond, so a sound model
  that counts step periods while it is high hears no steps.
- `fast`: 0 keeps the chip's timing. 1 removes the mechanical delays: a
  SEEK or RECALIBRATE ends at the next controller microsecond instead of
  after its step time, and each data byte is offered as soon as the previous
  one is done instead of once per byte time (32 µs at 250 kbit/s). Commands,
  result bytes, status values, interrupts and DMA requests are the same and
  in the same order. The reset and READY polling times, the overrun limit and
  the backend time-out are kept. It can change at any time; a seek or byte
  wait already counting then ends early. Tie it to 0 if your core has no
  such option.
- `no_drive`: bit 0 for drive A, bit 1 for drive B. 1 means no drive on the
  cable for that unit, so its TRACK 00 line never becomes active, as on a
  machine sold with one drive. RECALIBRATE on that unit then issues 77 step
  pulses and ends with SE and EC set (ST0 70h plus the unit), SENSE DRIVE
  STATUS shows TRACK 0 clear, and SEEK ends normally because the chip does not
  look at TRACK 00 for it. READY is not touched: drive it with `drive_ready`
  or `drive_b_ready` as the machine wires it. 0, also when the input is left
  unconnected, is a fitted drive and changes nothing. With `fast` at 1 the 77
  steps take no time, as every step does.
- `b_40_cylinders`: 0 (also when left unconnected) makes drive B an
  80-cylinder 720 KiB drive, 1 a 40-cylinder 360 KiB one (40 cylinders, two
  sides, 9 sectors, a 368,640-byte image). The sector numbering is the same,
  LBA = (C × 2 + H) × 9 + R − 1, so the 360 KiB image is the first half of
  the 720 KiB layout. A SEEK past the last cylinder is refused as it is for
  80 cylinders (ST0 68h plus the unit) and a read of a cylinder the head
  cannot reach finds no matching ID.
- A SEEK or RECALIBRATE to a unit that is not fitted (1 with `ENABLE_B=0`, 2 and
  3) also ends with ST0 68h plus the unit. It has its own pending status, so it
  leaves a seek of the fitted drives alone; SENSE INTERRUPT STATUS reports
  those first.
- `dor`, `msr`, the counters and `state_probe` are for tests and debugging.

The clock has to be 48 MHz: the seek and polling times are counted from it.
(`palim_fdc765` has no clock parameter.)

## The core

The controller itself is `palim_fdc765_core`, in the same file.
`palim_fdc765` exposes `fast`, `no_drive` and `b_40_cylinders` and ties the
other extension inputs of the core to their neutral values. With those three
at 0 it matches the frozen references of the equivalence suites cycle for
cycle, except in the five points above, which the references do not follow.
When a drive has 80 cylinders the wrapper sets `RECAL_STEPS` to 77.
`b_40_cylinders` sets the last cylinder of drive B without the extended
geometry. `no_drive` drives the core's missing TRACK 00 input, which acts with or without the extended geometry;
without a tracked head (`RECAL_STEPS` 0) a RECALIBRATE on such a unit gives up
after 77 steps.
The other extensions of the core (a timebase that follows the data rate, drive
selection by the command, a DOR load without an io access, per-drive geometry
and medium state, a step limit for RECALIBRATE with a tracked head, ST3 bit 3,
a missing address mark result, a 12-bit LBA, a timer clock enable for clocks
other than 48 MHz) are not used by any module of this component.
Use `palim_fdc765` for a µPD765A.

## Tests

| Suite | What it checks |
| --- | --- |
| `fdc` | Transfers, FORMAT, SCAN, seeks and resets on 8 and 9 sector disks, with the image answering at once and with a delay |
| `fdc-datasheet`, `-80` | The four data sheet points above, with 40 and with 80 cylinders in drive A: SCAN results with FFh masks on both sides, READ, WRITE, FORMAT, READ ID and multi-track on both sides of both drives, H other than HD refused by every data command with no backend request, the drive busy bits, and RECALIBRATE from cylinders 76 to 79 |
| `fdc-eot`, `-b` | EOT = 0 with TC after nine sectors, as FORMAT verifies, for reads and writes, with and without MT, on both sides; every R with EOT from 0 to 255, with and without TC; 8 and 10 sector tracks; SCAN with STP 1 and 2; READ A TRACK; a read without DMA |
| `fdc-args` | Every command byte: how many arguments it takes, what it returns, and a reset at each step |
| `fdc-ready` | The test the PC1512 core had, including the attention interrupt when READY changes |
| `fdc-ten-sectors` | A 10-sector disk in drive A next to a 720 KiB drive B |
| `fdc-80-cylinders` | Drive A as an 80-cylinder drive: both sides up to cylinder 79, the last sector, and cylinder 80 refused |
| `fdc-seek-delay` | The seek time arithmetic against a reference |
| `fdc-fast` | The same seeks, reads, writes, FORMAT, PIO read and overrun with `fast` at 0 and at 1: same result bytes, data and image, far fewer clocks with 1, and the motion outputs back to idle |
| `fdc-no-drive` | `no_drive` with drive B and with drive A missing: RECALIBRATE ends with ST0 71h or 70h after exactly 77 step times (none with `fast`), SENSE DRIVE STATUS shows TRACK 0 clear, SEEK ends normally; the fitted drive next to it and both drives fitted give the usual results |
| `fdc-b-40-cylinders` | Drive B with `b_40_cylinders`: SEEK to 39 and reads at cylinder 39 and 20 with their LBAs (the last sector is LBA 719), SEEK to 40 refused, a read of cylinder 40 finds no ID; at 0, SEEK to 79, LBA 1439 and SEEK to 80 refused |
| `fdc-equivalence`, `-b`, `-80`, `-b80` | This module against a frozen copy of the version before the core split, every output on every cycle, 100 million cycles per configuration. The traffic has no SCAN, no H other than HD, no EOT lower than R and no SEEK beyond 77, and the drive busy bits are not compared: there the copy does not follow the data sheet |
| `fdc-equivalence-split`, `-split-b`, `-split-80`, `-split-b80` | The same against a frozen copy of the version before the timer clock enable (757694d) |

`fdc` and `fdc-args` come from the PC1640 core and `fdc-ready` from the PC1512
core; all of them run against this one module. The disk contents are made up
by the tests.

The 77-step limit is also the one IBM documents for the µPD765 on its diskette
adapter (Technical Reference, Options and Adapters Volume 2, April 1984,
Diskette Adapter p.14, ST0 bit EC: "if the track 0 signal fails to occur
after 77 step pulses (recalibrate command)").

These tests check the behaviour the author implemented from the chip's data
sheet and from what the two BIOSes expect. They are not a comparison against a
real chip.
