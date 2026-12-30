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
