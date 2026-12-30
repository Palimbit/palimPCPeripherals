# Real-time clock and FDC seek helper

`palim_rtc146818` is the Hitachi HD146818 real-time clock with the fixed
32.768 kHz time base of the Amstrad PC1512 and PC1640: time, calendar with leap
years, alarm, periodic interrupt, daylight saving and 50 bytes of CMOS memory.
The battery-backed state is set at FPGA configuration, not by a system reset;
the core saves and reloads it through the seed port (`seed_*`, `image_data`) or
with [`palim_battery_rtc`](battery_file.md) through the guest port.
`seed_preserve_calendar` selects how a calendar load treats the daylight-saving
state: 0 clears it on every seed write, 1 keeps it. Motherboard interrupt
wiring, reset, configuration and calendar loading stay in the core.

`TIME_BASE_SELECT` decides what a write of register A does when its bits DV2-0
do not select the 32.768 kHz base. With 0, the default, it is refused: `error`
is set and the register keeps its value, the contract of the Amstrad cores.
With 1 the register is stored, as the Motorola MC146818A data sheet
(ADI1026R3, p.13) has it: 000 and 001 put the first seven or five divider
stages back in the chain, so with this crystal the clock runs 128 or 32 times
slow, and rates 1 and 2 use the taps of table 5; 11x holds the divider in
reset; the three test patterns 011, 100 and 101 stop it, a reading, because
the sheet does not say what they do. UIP keeps its place in the chain. The
suite `rtc-time-base` checks these.

A bus reset clears the interrupt enables, SQWE and the flags (the RESET pin).
Whether a board wires that pin to its bus reset is the core's to decide:
`bus_reset` and `system_reset` are separate inputs.

`palim_rtc_clock48` makes the 32.768 kHz enable from a 48 MHz clock, exact on
average and independent of the CPU and SDRAM clocks.

`palim_fdc765_seek_delay` is the seek time of the floppy controller in
microseconds: the number of steps times (16 - SRT) times 2 ms, the uPD765A step
rate at 250 kbit/s. It is combinational and adds no state or cycle; it does not
know the drive geometry, the image format or any BIOS policy.

`verification/rtc-fdc-intake-20261112.json` records the hash of every source
these modules came from. The simulation and fit results recorded there are
evidence for that earlier branch, not a qualification of every core that uses
the modules.
