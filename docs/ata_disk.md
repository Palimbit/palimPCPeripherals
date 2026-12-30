# ATA hard disk drive

One file: `rtl/chips/palim_ata_disk.sv`, module `palim_ata_disk`.

`palim_ata_disk` is an IDE hard disk as the host sees it through the ATA
task file: the Conner Peripherals CP30104, a 3.5-inch drive of 121.7 formatted
megabytes from 1991, installed as the only drive on the cable. The board
supplies the host adapter (address decode and buffers for 1F0h-1F7h and
3F6h-3F7h) and a sector image.

Sources, and the only ones used:

- *AT Attachment Interface for Disk Drives*, X3T10 working draft 791D
  revision 4c (ANSI X3.221), 1994. Cited as **ATA** with its clause and the
  printed page of its table of contents.
- Conner Peripherals, *CP30064/CP30084/CP30104 Product Manual*, 00501-045,
  revision 1.2, July 1991. Cited as **CP** with its printed page number.

Neither document is in the repository. No emulator or other core was used as a
source.

### Why the CP30104

It is an AT-interface drive of 120 megabytes from 1991, the size and the
period of the IDE disks fitted to ISA 386SX machines in 1992, and its product
manual is complete for the interface: register map, every command with its
code and its task-file results, IDENTIFY words, reset timing and power modes.
It came out before ATA-1 was finished and describes its own task file, which
ATA-1 then standardised; where the two differ the drive's manual decides and
the difference is listed under [Readings](#readings).

## Ports

| Port | Dir | Meaning |
| --- | --- | --- |
| `clk` | in | Clock of the module, `CLOCK_HZ` |
| `reset` | in | Power on: the drive runs its power-on sequence afterwards |
| `host_reset` | in | RESET- asserted (ATA 6.3.14, p.11) |
| `valid`, `ready`, `write`, `cs0`, `cs1`, `address[2:0]`, `wdata[15:0]` | in/out | One register access. `cs0` is CS1FX- (-HOST CS0) and `cs1` is CS3FX- (-HOST CS1), both active high here; `address` is DA2-DA0 (ATA 7.2 table 6, p.13; CP p.23). `ready` is low while a response waits |
| `rsp_valid`, `rsp_ready`, `rdata[15:0]`, `rsp_float`, `rsp_d7_float` | out/in | The held response of every accepted access, reads and writes. `rsp_float`: the drive leaves DD0-DD15 in high impedance for that read. `rsp_d7_float`: it leaves DD7 undriven (drive address register) |
| `iocs16` | out | IOCS16- asserted: the 16-bit data register is addressed and the drive has DRQ (ATA 6.3.11, p.10; CP p.22, p.56). Combinational from `cs0`, `cs1`, `address` |
| `intrq`, `intrq_enable` | out | INTRQ. `intrq_enable` is high when the drive drives the line (Drive 0 selected and nIEN=0); otherwise INTRQ is in high impedance (ATA 6.3.10, p.10; 7.2.6, p.14; CP p.17, p.31) |
| `active` | out | -ACTIVE jumper function: the drive is busy (CP p.18) |
| `media_ready` | in | An image is attached. Without it the drive reports neither ready nor seek complete (CP p.55) |
| `sec_req_*`, `sec_rd_*`, `sec_wr_*`, `sec_done_*` | | The [sector image](#sector-image) |
| `status_probe[7:0]`, `state_probe[4:0]`, `cylinders_probe[17:0]` | out | Status register, controller state and current cylinder count, for tests |

Each access to the data register is one DIOR- or DIOW- strobe and moves one
16-bit word (ATA 6.3.6-6.3.7, p.9; CP p.24: "All transfers are high speed 16
bit I/O operations"). The other registers use bits 7-0 of `wdata` and `rdata`;
`rdata[15:8]` is zero for them.

### Parameters

| Parameter | Default | Meaning |
| --- | --- | --- |
| `CLOCK_HZ` | 48000000 | Clock of the module |
| `POWER_ON_US` | 4000000 | BSY after power on. CP p.55: "anywhere from 4-43 seconds"; the default is the shortest |
| `RESET_US` | 5000 | BSY after SRST or RESET-. CP p.55: "about 4-6 milliseconds" with the disk spinning |
| `BUSY_CLOCKS` | 16 | Clocks of BSY before a command acts; the image adds its own latency |
| `INDEX_WIDTH_US` | 441 | Width of IDX; one fortieth of a revolution, the physical sectors per track of CP p.4 |
| `POWER_DOWN_UNIT_US` | 5000000 | Unit of the auto power-down time, 5 seconds (CP p.49) |
| `SERIAL` | 0 | IDENTIFY words 10-19, 20 characters, first character in bits 159-152 |
| `FIRMWARE` | 0 | IDENTIFY words 23-26, 8 characters |

The products `*_US` times clocks per microsecond must stay below 2^31.

## Sector image

The drive addresses its image by logical block: LBA = (cylinder x heads +
head) x sectors per track + sector - 1 in the current translation (ATA 7.1.2,
p.12), 0 to 237,743 (CP p.4: 237,744 blocks).

1. `sec_req_valid` with `sec_req_write` and `sec_req_lba[27:0]`, accepted by
   `sec_req_ready`.
2. Read: 256 words on `sec_rd_valid`/`sec_rd_ready`/`sec_rd_data`. Write: 256
   words on `sec_wr_valid`/`sec_wr_ready`/`sec_wr_data`. Word n holds byte 2n
   of the sector in bits 7-0 and byte 2n+1 in bits 15-8, the byte order the
   drive stores (CP p.24).
3. One beat on `sec_done_valid`/`sec_done_ready` with `sec_done_error`:

| `sec_done_error` | Read | Write |
| --- | --- | --- |
| 0 | Good | Good |
| 1 | Uncorrectable data error, UNC | Write fault: DWF and ABRT |
| 2 | Corrected, CORR; the transfer goes on | Good |
| 3 | Sector ID not found, IDNF | IDNF |

The drive sends one request at a time and waits for its done beat. The image
may hold any handshake low for as long as it needs.

## Registers

Command block, `cs0` (1F0h-1F7h), and control block, `cs1` (3F6h-3F7h);
ATA 7.2 table 6 (p.13), CP p.23:

| `cs0` `cs1` `address` | Read | Write |
| --- | --- | --- |
| 1 0 0 | Data | Data |
| 1 0 1 | Error | Features (write precomp, CP p.25) |
| 1 0 2 | Sector count | Sector count |
| 1 0 3 | Sector number | Sector number |
| 1 0 4 | Cylinder low | Cylinder low |
| 1 0 5 | Cylinder high, bits 1-0 | Cylinder high |
| 1 0 6 | Drive/head (SDH) | Drive/head |
| 1 0 7 | Status | Command |
| 0 1 6 | Alternate status | Device control |
| 0 1 7 | Drive address, bit 7 floating | - |
| 0 1 0-5, 0 0, 1 1 | High impedance | Ignored |

- Cylinder high keeps the two high order bits (CP p.27); unused read bits read
  0 (CP p.24). Cylinders therefore run to 1023.
- Drive/head: bit 4 is DRV, bits 3-0 the head (ATA 7.2.8, p.15; CP p.27). The
  register keeps all eight bits as written; bit 6 (L in ATA) has no effect, the
  drive addresses by cylinder, head and sector only.
- Status: BSY DRDY DWF DSC DRQ CORR IDX ERR (ATA 7.2.13, p.17; CP p.28-30).
  While BSY is set, a read of any command block register returns the status
  (ATA 7.2.13; CP p.56) and writes to the command block are ignored (CP p.56:
  "the Host can only read the Status Register and Alternate Status Register").
- Alternate status: the status without acknowledging an interrupt (ATA 7.2.1,
  p.14; CP p.30).
- Device control: bit 2 SRST, bit 1 nIEN (ATA 7.2.6, p.14; CP p.30-31).
  Written at any time.
- Drive address: HiZ, nWTG, nHS3-nHS0, nDS1, nDS0 (ATA 7.2.7, p.15; CP
  p.31-32). nWTG is 0 while a sector is being written to the image.
- Error: BBK UNC - IDNF - ABRT TK0NF - (CP p.24-25); after power on, reset and
  EXECUTE DRIVE DIAGNOSTIC it holds the diagnostic code (ATA 7.2.9, p.15).

### Status bits

- BSY: from a command write until the drive is ready for data or done; after
  each sector of a write; during reset and power on (ATA 7.2.13, ATA 10).
- DRDY and DSC: set once power-on is over and an image is attached; they stay
  set in standby (CP p.7, p.29).
- DRQ: a data block is ready to move (ATA 10.1-10.2, p.37-38).
- ERR: the last command ended with an error; cleared by the next command.
- DWF: set by a write fault; the next status read shows the current state,
  clear (ATA 7.2.13).
- CORR: a corrected sector in the current command (ATA 7.2.13).
- IDX: high for `INDEX_WIDTH_US` once per revolution at 3400 RPM (CP p.5),
  while the disk spins: not in standby or sleep, not before ready.

### INTRQ

The drive sets its interrupt (ATA 6.3.10, p.10; ATA 10):

- for each data block of a read, IDENTIFY and READ BUFFER, when DRQ is set;
- for each data block of a write after the first, and at the end of a write,
  WRITE BUFFER and FORMAT TRACK;
- at the end of every command without data, and of every aborted command.

INTRQ is negated by a status read, a command write, SRST and RESET- (ATA
6.3.10). The interrupt stays pending while nIEN=1 or Drive 1 is selected, and
INTRQ follows it again once both are cleared. No interrupt is generated at
the end of a reset (ATA 8.1, p.18; CP p.54).

## Commands

The drive executes the commands of CP p.33-35:

| Code | Command | Behaviour |
| --- | --- | --- |
| 1xh | RECALIBRATE | Cylinder registers 0, error 00h, sector count, sector number and SDH unchanged (CP p.37) |
| 20h, 21h | READ SECTORS (with, without retry) | 1 to 256 sectors, one DRQ block and interrupt each (ATA 9.18, p.31; CP p.38-39) |
| 30h, 31h | WRITE SECTORS | 1 to 256 sectors; DRQ for the first without an interrupt (ATA 9.32, p.36; CP p.39-40) |
| 40h, 41h | READ VERIFY SECTORS | The sectors are read from the image, no DRQ, one interrupt (ATA 9.19, p.31) |
| 50h | FORMAT TRACK | Takes 512 bytes, fills every sector of the logical track with zeroes (CP p.40-42) |
| 7xh | SEEK | IDNF if the cylinder is beyond the translation (CP p.43) |
| 90h | EXECUTE DRIVE DIAGNOSTIC | Whatever DRV says: code 01h, task file to its initial values, interrupt (ATA 9.7, p.23; CP p.43-44) |
| 91h | INITIALIZE DRIVE PARAMETERS | Sectors per track from the sector count, heads from SDH bits 3-0 plus one; no check (ATA 9.12, p.29; CP p.44) |
| C4h | READ MULTIPLE | Blocks of the SET MULTIPLE count, one DRQ and interrupt per block (ATA 9.17, p.30; CP p.45) |
| C5h | WRITE MULTIPLE | The same for writes, no interrupt before the first block (ATA 9.30, p.35; CP p.46) |
| C6h | SET MULTIPLE MODE | 1, 2, 4, 8 or 16; 0 disables; any other count aborts and disables (CP p.47) |
| E0h-E3h, E5h, E6h | Power commands | Standby, idle, standby and idle with auto power-down, check power mode, sleep (CP p.48-50) |
| E4h | READ BUFFER | The 512 bytes of the sector buffer (ATA 9.14, p.30; CP p.50) |
| E8h | WRITE BUFFER | Writes the 512 bytes of the sector buffer (ATA 9.27, p.34; CP p.50) |
| ECh | IDENTIFY DRIVE | See [IDENTIFY](#identify-drive) |
| EFh | Cache on/off (SET FEATURES) | AAh in the features register enables look-ahead reads, 55h disables them, anything else aborts (CP p.52) |

Every other code ends with ERR and ABRT (ATA 9.13, p.29; CP p.35), with an
interrupt and no data: read and write long (22h, 23h, 32h, 33h), read and
write codes with bits 3-2 set (CP p.38-39), NOP (00h), the DMA codes, the
alternate power codes of ATA (94h-99h) and the Conner specific commands F1h,
F2h, F5h and F6h.

A command is accepted with BSY=0 and abandons a data transfer in progress
(ATA 9, p.21). Commands other than 90h and 91h are aborted while DRDY is
clear (ATA 7.2.9, ABRT "due to a drive status error (Not Ready ...)"; ATA
10.3). Only Drive 0 executes commands; with DRV=1 only 90h is executed (ATA
7.1.2, p.12).

### Task file after a data command

After each good sector of a multi-sector command the cylinder, head and sector
registers move to the next sector and the sector count goes down by one; after
the last sector they keep the last sector and the count is zero (CP p.26,
p.38-39; ATA 9.18). On an error they hold the sector in error, and the count
the sectors still to do, that one included (ATA 7.2.11, p.16; CP p.26).

Errors: an uncorrectable read sets DRQ for the flawed sector with ERR and UNC
and ends after it (ATA 9.18; CP p.38). An ID not found ends the command
without data. In READ MULTIPLE an error inside a block is posted at the block,
which holds the sectors read up to the error, and the command ends after it
(ATA 9.17; CP p.45). A write error ends the command at the sector (CP p.40).

### Translation

At power on and after every reset the translation is 762 cylinders, 8 heads
and 39 sectors (CP p.4). INITIALIZE DRIVE PARAMETERS sets any heads and
sectors per track ("universal translate", CP p.4), and the drive counts
237,744 / (heads x sectors) whole cylinders (IDENTIFY word 130). An access is
valid with sector 1 to the sectors per track, head below the heads and
cylinder below that count; otherwise IDNF (CP p.38-39, p.43; ATA 9.12).

### Power

The power-on state is idle (CP p.50). E0h and E2h enter standby, E1h and E3h
idle; E2h and E3h with a sector count other than zero enable the auto
power-down: after that many 5-second units without a command, at least 12 and
at most 220, the drive enters standby (CP p.48-49). E5h puts FFh in the sector
count in idle and 00h in standby. A command that needs the disk leaves
standby. E6h interrupts and enters sleep: commands and task file writes are
ignored until SRST or RESET-, which wake the drive into standby (CP p.7,
p.50).

### Reset

Power on, RESET- and SRST set BSY; SRST holds the drive reset while set (ATA
7.2.6, 8.1; CP p.54). When the reset ends the drive loads the task file with
error 01h, sector count 01h, sector number 01h, cylinders 00h, SDH 00h, goes
back to the default translation, disables multiple mode, enables look-ahead,
disables the auto power-down and clears BSY with DRDY and DSC, without an
interrupt (ATA 8.1, p.18; CP p.54-55). RESET- also clears SRST and nIEN.

## IDENTIFY DRIVE

The drive fills its sector buffer with 256 words, sets DRQ and interrupts (ATA
9.9, p.25; CP p.50). Word layout of CP p.51-52, values from the manual:

| Word | Value | Source |
| --- | --- | --- |
| 0 | 0C5Ah | "A constant 0C5AH" (CP p.51) |
| 1 | 762 | Default logical cylinders (CP p.4) |
| 2 | 0 | Removable cylinders |
| 3 | 8 | Default logical heads (CP p.4) |
| 6 | 39 | Default logical sectors per track (CP p.4) |
| 10-19 | `SERIAL` | Serial number |
| 20 | 3 | "Controller type 0003 dual ported multiple sector buffer with LOOK AHEAD READs" (CP p.51) |
| 21 | 128 | Buffer size 64K (CP p.5) in 512-byte units |
| 22 | 4 | ECC bytes on read and write long: "the four ECC bytes" (CP p.29) |
| 23-26 | `FIRMWARE` | Firmware revision |
| 27-46 | "CP30104" | Model number, left justified, padded with spaces (ATA 9.9.10, p.28) |
| 47 | 16 | Sectors per interrupt on read and write multiple (CP p.47) |
| 48 | 0 | Double word transfers: the interface is 16 bits (CP p.16) |
| 49 | 1 | Assign alternate capable (CP p.41) |
| 128 | 1524 | Native cylinders (CP p.4) |
| 130 | current | Current logical cylinders of the translation |
| 132 | bit 14 | Look-ahead reads enabled |
| others | 0 | Reserved (CP p.51-52) |

Characters are stored two per word, the first in bits 15-8.

## Readings

Where the documents are silent or disagree, the drive does the following.

- Words 4, 5, 7 and 8 (unformatted bytes per track and per sector, gap and
  sync bytes), word 50 ("Modes supported (7 - XT & AT supported)") and words
  129, 131 and 132 bits other than 14: the manual names them without a value
  for this drive or without the packing of the fields. They read 0.
- Character order inside an IDENTIFY word: neither document states it; the
  first character is in bits 15-8.
- Drive 1 absent and selected: status and alternate status read 00h (ATA
  7.2.13 note 6); the data register floats; the other command block registers
  read the values written; a status read with DRV=1 leaves Drive 0's
  interrupt pending.
- A command write with DRV=1 neither executes nor clears Drive 0's interrupt.
- WRITE BUFFER: CP p.50 says the drive interrupts when it sets DRQ, like READ
  BUFFER; ATA 6.3.10 says no interrupt before the first block of a write
  buffer. The drive follows ATA 10.2: DRQ without an interrupt, an interrupt
  at the end.
- Write commands set BSY for `BUSY_CLOCKS` before DRQ (ATA class 2 and 3,
  p.21); CP p.56 says BSY is not set until the buffer is full.
- ID not found on a read: the command ends with ERR and no DRQ.
- FORMAT TRACK fills the logical track of the current translation with zeroes
  and keeps no defect marks; the descriptors of the 512 bytes are taken and not
  used.
- The retry bit of read and write commands has no effect: the image reports
  its errors directly.
- An access in standby leaves standby at once; the spin-up time (CP p.5,
  "3-20 seconds") is not waited.
- Read long returns, according to CP p.29, four ECC bytes, and according to
  CP p.58 seven; the drive aborts read and write long.

## Tests

Two suites, `python tools/run_tests.py --suite ata-disk` and `--suite
ata-disk-timing`:

- `sim/ata_disk_test.cpp` runs `palim_ata_disk` at 8 MHz with short power-on,
  reset and power-down times against an image model in the bench with a
  latency and per-sector faults: power-on and reset values, the cylinder high
  width, SRST and RESET-, every IDENTIFY word, READ and WRITE BUFFER, reads and
  writes of 1, 5, 6 and 256 sectors across head and cylinder boundaries with
  their task-file results, READ VERIFY, a command that abandons a transfer,
  INITIALIZE DRIVE PARAMETERS with 16 x 63, 4 x 17 and 0 sectors and the
  bounds of each, SEEK and RECALIBRATE, SET MULTIPLE with every count, READ
  and WRITE MULTIPLE with partial blocks and 16 blocks of 16, uncorrectable,
  corrected, ID not found and write fault errors, 28 aborted codes, the not
  ready drive, nIEN and the interrupt acknowledge, the absent Drive 1, the
  register map, IOCS16, writes during BSY, SET FEATURES, the power commands
  and auto power-down, sleep, the index period and FORMAT TRACK.
- `sim/ata_disk_timing_test.cpp` runs the default timing parameters at 8 MHz:
  4 s of BSY after power on, 5 ms after SRST, the index period of 3400 RPM and
  its width.

The negative controls whose names start with `ata-` in `component.json` break
the module on purpose; each must be caught. Everything here is simulation.
