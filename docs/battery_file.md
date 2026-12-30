# Settings file of a battery-backed clock chip

`palim_battery_rtc` keeps the 64 bytes of a 146818 clock chip in a file of 512
bytes, as the batteries of the machine did. `palim_battery_media` puts that
file on the byte port of the disk images as unit 3, for a core whose floppy and
hard disk use units 0 to 2. The Amstrad PC1512, PC1640 and PC2086 cores use
both.

## Where it goes

The module sits between the machine's bus and the guest port of the chip. It
uses that port as the CPU does: it writes the index, reads or writes the data
and then writes the machine's own index again. So the chip needs no other port
and its module does not change. A read of register C would clear its interrupt
flags, so register D is read in its place and the byte of register C in the
file has no meaning.

| Side | Signals |
| --- | --- |
| Board | `load`: one clock when a file was mounted. `present`: a file is there. `busy`: hold the CPU in reset |
| Machine | `guest_*`: valid/ready requests with one held response, as the chip's own |
| Chip | `rtc_*` to the guest port and `update` from its UIP output. The chip must hold ready low while a response waits |
| File | `file_*`: bytes 0 to 511 of the file. The write at 511 has to reach the card |

`reset` is the power-on reset only. A reset of the machine must not reach it.

## The file

- Byte `64*PLACE + n` is register n of the chip. `PLACE` goes from 0 to 6.
- Byte 511 is a check byte: minus the sum of the 64 bytes, minus one for each.
  A file of zeros is not valid, and neither is the file of a machine with
  another `PLACE`.
- The other bytes are kept as they are.

| Machine | `PLACE` | `STAMP` |
| --- | --- | --- |
| PC1512 | 1 | registers A to D and bytes 14-19 |
| PC1640 | 2 | registers A to D and bytes 14-19 |
| PC2086 | 3 | registers A to D, bytes 14-19 and byte 21 |

## Load

The file is read once to check it and once more to copy it to the chip. A file
with a bad check byte, or a read error in the first pass, changes nothing: the
chip keeps the values that the core gave it. `busy` rises in the clock of
`load` and falls when the last byte is in the chip.

## Save

The file is written when the machine has written a register that is not in
`STAMP` and one whole second of the clock has passed without another such
write. Writing starts just after the clock has advanced, so the date and the
time are read between two updates.

`STAMP` marks what the machine writes by itself while it runs. The Amstrad
BIOSes copy the date and the time to bytes 14-19 every 14 seconds, to know when
the PC was last on; those writes alone do not reach the card.

## Time of the board

With `BOARD_TIME=1` the clock also takes the time that the board gives, for a
MiSTer or a SiDi whose firmware knows it. The parameter is 0 by default, and
then the `time_*` ports do nothing.

- The first whole packet after the core is loaded sets the seconds, minutes,
  hours, day, month, year and day of the week. The later ones are ignored, so
  a time that the user sets in the machine stays.
- From then on a file that is loaded does not set the clock: it gives only the
  other bytes. Without a packet everything works as described above.
- The bytes go in through the guest port, as the file does, and the first one
  waits for a moment without an update. The day of the week goes from 0 for
  Sunday to 1.
- The module never makes the board wait for the file, because on the SiDi both
  come through the same queue. A byte that comes at a bad moment is dropped
  with the rest of its packet; the board repeats the packet until `time_done`.
- The chip has to be in BCD and 24-hour mode, as the Amstrad BIOSes leave it.

`CENTURY=1` is for the PC2086, which keeps the century in byte 20 and the sum
of bytes 14 to 20 in byte 21: the time of the board sets byte 20 to 20h and
corrects byte 21, and so does each load after it. The BIOSes of the PC1512 and
the PC1640 work out the century from the year.

| Board | Source of the packet |
| --- | --- |
| MiSTer | `RTC` of `hps_io`, sent once when the core is loaded; `palim_time_packet` turns it into bytes and repeats them |
| SiDi (MiST firmware) | command 22h, every second, only with a USB clock that the firmware supports |

## Limits

- The packets have no century: it is 20.

- Without the time of the board the clock goes on from the time that was saved.
  The file does not know how long the core was not running.
- A change made less than two seconds before the core is loaded again is lost.
- With the clock stopped (SET bit or divider) nothing is saved until it runs.
- After a write error the file is written again with the next change.

## Tests

The suite `battery-file` runs both modules with `palim_rtc146818` and a model
of the board and of the card: loads, rejected files, read and write errors,
saves, a reload, the stamps, disk traffic with saves in between and the CPU
using the chip during both. Eighteen negative controls break one rule each.

`battery-time` and `battery-time-century` send the packets of both boards with
and without a file, during a load, cut by another file, at every moment around
the change of a year, and with the CPU using the chip. They have eleven
negative controls. Functional simulation only.
