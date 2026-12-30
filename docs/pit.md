# Optional optimized 8253 PIT

## Interfaces and clocks

`palim_pit_channel` preserves the qualified PC1512 channel interface: service
clock/reset, explicit rise/fall enables, gate, control/write/read count strobes,
8-bit data/rdata, output, 16-bit count and bad_count observer. It implements
modes 0–5 (6/7 aliases), binary/BCD, latch/read/write byte phases and GATE.
The selected 1/2/3-step borrow chain preserves the previous raw invalid-BCD
behavior. bad_count reports invalid BCD and divide-by-one periodic programming.
Coincidences violating Intel setup/hold are outside this functional contract.

`palim_pit8253` groups three counters. Its service clock is exactly 48 MHz,
independent of CPU and SDRAM clocks. The phase accumulator toggles the PIT clock
with increment 715909 and modulus 14400000 (falling-edge average 1193181.666… Hz).
It retains a separate request valid/ready and held response valid/ready, byte
address 0–3, data/error and operations observer. gate2 controls channel 2; the
other gates are tied high. `out[0]` is routed to the parent PIC and `out[1]` to
refresh by the parent. `tick` follows falling PIT edges. This is an 8253
functional profile, not 8254 readback or a silicon timing certification.

Address decoding, motherboard reset, speaker, PIC/DMA wiring and system control
remain outside the component. sim/fixtures/pc1512_system_control.sv is test only.

## Source and compatibility

Extracted from PC1512's adopted 2026-11-12 optimized working snapshot. ORIGIN.json
records both original and shared hashes and the arithmetic study revision.
Only pc1512_pit_channel/pc1512_pit8253 identifiers become palim_pit_channel/
palim_pit8253; all other source bytes are retained; the license header became GPL-3.0-or-later on 2026-11-19. Parents may
generate mechanically checked compatibility views by reversing these names.
PC1512 does this to preserve hierarchy and fitter inputs exactly; those views
are not independent implementations.

## Validation boundaries

The standalone directed test covers 120 cases, 164677 checks, modes, binary/BCD,
latches, GATE, response stalls and test-fixture speaker/system-port integration.
Compiled latch and gate faults must fail their independent expectations.
The PC1512 origin also has an exhaustive arithmetic comparison and whole-core
simulation; retain their dated evidence rather than counting them as fresh
PC1640 validation. Full-core fit/timing and physical testing belong to each
consumer. No BIOS, disks, fonts or third-party simulator binaries are shipped.
