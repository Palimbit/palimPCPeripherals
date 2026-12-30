# Game control adapter and NE558 quad timer

Two files:

- `rtl/chips/palim_ne558.sv`: `palim_ne558`, the NE558 quad timer: four
  edge-triggered monostable timers with t = RC.
- `rtl/chips/palim_game_adapter.sv`: `palim_game_adapter`, the PC game
  control adapter at port 201h: one `palim_ne558` for the four resistive
  inputs, plus four switch inputs.

The adapter is the circuit of the IBM Game Control Adapter, which the
multi-I/O cards of the early 1990s copied as their joystick port. On the IBM
card the only part with state is the NE558; the rest is an address decoder,
an OR gate that makes the FIRE pulse, a bus buffer and resistors. The NE558
is therefore its own component and the adapter is the glue around it.

Sources, by printed page number. None of the documents is in the repository,
and no emulator or other core was used as a source.

- IBM Personal Computer Hardware Reference Library, *Game Control Adapter*,
  6361493 ("GCA" below): description and block diagram (p.1),
  programming considerations (p.3-4), interface and timing equation (p.5),
  joystick wiring (p.6), connector (p.7), logic diagram (p.9).
- IBM Personal Computer *Technical Reference*, 6025005, August 1981 ("TR"):
  the same adapter on p.2-117 to 2-122 and its logic diagram on p.D-49.
- Philips Semiconductors, *NE558 Quad timer*, product specification,
  31 August 1994 ("558"): description and features (p.378), electrical
  characteristics and notes 1-3 (p.379), equivalent circuit (p.380). The
  Fairchild NE558 data sheet (2001) repeats the same notes and t = RC.

## Ports of `palim_game_adapter`

| Port | Dir | Meaning |
| --- | --- | --- |
| `clk`, `reset` | in | Service clock and synchronous reset |
| `valid`, `ready`, `write`, `wdata[7:0]` | | One access to port 201h, already decoded by the board. A write is OUT 201h, a read IN 201h. `wdata` is ignored: any OUT fires the one-shots (GCA p.4) |
| `rsp_valid`, `rsp_ready`, `rdata[7:0]`, `error` | | The held response of each accepted access, as in `palim_pit8254`. A read gives the port; `error` is always 0 |
| `tick` | in | Time base: one service clock wide, `TICK_HZ` times a second |
| `axis_ohms[67:0]` | in | The potentiometer of input n, in ohms, at bits 17n+16..17n: n = 0 A-X, 1 A-Y, 2 B-X, 3 B-Y. 0 to 131071; the documents give 0 to 100 kohm |
| `axis_open[3:0]` | in | Nothing connected to input n |
| `button[3:0]` | in | Switch n pressed: 0 A#1, 1 A#2, 2 B#1, 3 B#2 |
| `oneshot[3:0]` | out | The four one-shot outputs, bits 3-0 of a read |
| `operations[31:0]` | out | Accepted accesses |

Parameters: `TICK_HZ` (default 1000000), `SERIES_OHMS` (2200), `CAP_PF`
(10000) and `TIME_CONSTANT_PERMILLE` (1100); see [Timing](#timing).

## Ports of `palim_ne558`

| Port | Dir | Meaning |
| --- | --- | --- |
| `clk`, `reset` | in | Service clock; `reset` puts the model in a known state (all timers idle). It is not the RESET pin |
| `tick` | in | Time base, `TICK_HZ` times a second |
| `reset_pin` | in | RESET (pin 13): 0 is below 0.8 V, which sets the outputs low and inhibits the triggers (558 p.379 note 2) |
| `trigger[3:0]` | in | TRIGGER A-D (pins 3, 6, 11, 14) as logic levels |
| `timing_ohms[71:0]` | in | Timer n: the resistance from VCC to its TIMING pin, in ohms, bits 18n+17..18n |
| `timing_open[3:0]` | in | Timer n has no resistor: its capacitor does not charge |
| `out[3:0]` | out | OUTPUT A-D (pins 1, 7, 10, 16): 1 while timing. The output is open-collector and "normally low sinking current" (558 p.379 note 3); 1 is the level its pull-up gives when the output is off |

Parameters: `TICK_HZ`, `CAP_PF` (the timing capacitor of every timer) and
`TIME_CONSTANT_PERMILLE` (default 1000, t = RC).

## The port

| Item | Behaviour | Source |
| --- | --- | --- |
| Address | 201h, fully decoded with AEN inactive (two 74LS138: A9 high, A8-A1 low, A0 high). The board makes the decode; the adapter receives only accesses to 201h | GCA p.3, p.9; TR p.2-118, p.D-49 |
| OUT 201h | Fires all four one-shots at once. FIRE is CS ORed with IOW (74LS32) to the four TRIGGER pins of the NE558, so the falling edge comes from the write strobe; the data is not used | GCA p.4, p.9 |
| IN 201h | The 74LS244 drives the bus only for a read; D7-D4 the switches, D3-D0 the one-shot outputs | GCA p.3-5; TR p.2-118 |
| Switches | 1 kohm pull-ups (RP1) to +5 V: open reads 1, pressed (to ground) reads 0. Not debounced | GCA p.3, p.5; TR p.2-118, p.2-119 |
| One-shots | "All four one-shot outputs will go true after the fire pulse and will remain high for varying times depending on where each potentiometer is set"; "their digital pulse will all go high simultaneously and will reset independently" | GCA p.4-5; TR p.2-118, p.2-120 |
| Bits | D7 B#2, D6 B#1, D5 A#2, D4 A#1, D3 B-Y, D2 B-X, D1 A-Y, D0 A-X; for paddles D, C, B, A | GCA p.6; TR p.2-120 |
| Potentiometers | 0 to 100 kohm per coordinate, wired from +5 V to the position pin | GCA p.3, p.6 |

Only a write fires the timers: the logic diagram takes FIRE from IOW alone.
GCA p.5 says that "an In from address hex 201 will force the digital pulse to
go high"; the earlier TR p.2-120 has "will show the digital pulse go high".
The model follows the logic diagram and the TR wording: an IN fires nothing.

## Timing

On the adapter each position pin reaches a TIMING pin of the NE558 through a
2.2 kohm resistor (RP2), and each TIMING pin has a 0.01 uF capacitor to
ground (C11-C14) (GCA p.9; TR p.D-49). With a potentiometer of r ohms the
timing resistance is R = r + 2200.

- The 558 data sheet gives "Time period equals RC" (p.378) with the threshold
  at 0.63 VCC (p.379): T = (r + 2200) x 0.01 uF = 22 us + 0.010 us per ohm.
- The adapter documents "Time = 24.2 us + 0.011 (r) us" (GCA p.5; TR
  p.2-119). That is 1.1 x (r + 2200) x 0.01 uF, the factor of a timer whose
  threshold is two thirds of VCC, not 0.63 VCC.

The two differ by 10 %. `palim_game_adapter` follows the adapter's own
document by default (`TIME_CONSTANT_PERMILLE` 1100); a board that wants the
data sheet's value sets 1000. `palim_ne558` on its own defaults to 1000. The
data sheet's initial accuracy is +-2 % typical, 5 % maximum (p.379), so a
real card can be anywhere around either figure; software of the time
calibrates against the centred stick. No card was measured. The "typical
frequency 833 Hz" of the GCA block diagram is a 1.2 ms period, not the 1.124 ms
the formula gives at 100 kohm; the model uses the formula.

| r | GCA formula | 558 t = RC |
| --- | --- | --- |
| 0 | 24.2 us | 22.0 us |
| 50 kohm | 574.2 us | 522.0 us |
| 100 kohm | 1124.2 us | 1022.0 us |

The model keeps the time elapsed since the trigger as a sum of ohms: each
tick adds 1/(`TICK_HZ` x C x K) ohm, K = `TIME_CONSTANT_PERMILLE`/1000, in
fixed point with 20 fraction bits, and the timer ends at the first tick that
brings the sum to R. So the period is K x R x C rounded up to a whole tick,
from the tick after the trigger. With a 1 MHz tick and K = 1.1 a tick is
90.9 ohm, 0.09 % of the 100 kohm range; r = 0 takes 25 ticks and 100 kohm
1125. The resistance is read at every tick: a stick that moves during the
period changes the time accordingly (an approximation of the real RC charge,
which would integrate the changing current).

### Clock enable

`tick` can come from anything that gives `TICK_HZ` pulses a second, for
example one service clock in 48 at 48 MHz (1 MHz, the default), or `tick`
held at 1 with `TICK_HZ` equal to the service clock for the finest
resolution. The constant is computed at elaboration; `TICK_HZ` x `CAP_PF` x
`TIME_CONSTANT_PERMILLE` must stay below 2^55 and give a step below 2^38
(any service clock up to a few GHz with the default capacitor).

## What the NE558 does

| Feature | Behaviour | Source |
| --- | --- | --- |
| Trigger | A falling edge starts a timer, "only after previously being high"; after RESET the trigger must be brought high and then low | 558 p.378; p.379 note 1 |
| Trigger held low | The period does not change: "Output independent of trigger conditions". A trigger that stays low does not start the timer again when it ends | 558 p.378; p.379 note 1 |
| Trigger while timing | Changes nothing: the timer flip-flop is already set (equivalent circuit, p.380). A timer that has ended starts again; the others keep their period | 558 p.378, p.380 |
| Period | K x R x C, K = 1 for the 558 | 558 p.378, p.379 |
| RESET pin | Below 0.8 V: outputs low and triggers inhibited; above 2.4 V: triggers enabled. On the adapter it is tied to +5 V | 558 p.379 note 2; GCA p.9 |
| Output | Open-collector, normally low (sinking); off during timing, so high through its pull-up (RP1 1 kohm on the adapter) | 558 p.379 note 3; GCA p.9 |

## Readings

The documents do not settle these; the model takes the smallest reading.

- **Trigger while timing.** The data sheet does not say in words whether a
  running timer can be retriggered. It calls the timers edge-triggered with
  the output independent of trigger conditions, and its equivalent circuit
  sets a flip-flop; the model ignores the edge while timing. A trigger in the
  same service clock as the end of the period starts the timer again.
- **Joystick not connected.** With no potentiometer the capacitor has no
  charging current, so the one-shot never reaches the threshold: the bit
  reads 1 indefinitely and further OUTs do not change it, while the other
  axes keep working. The threshold and leakage currents (15 nA typical and
  up to 500 nA, 558 p.379) could end it after a long and unpredictable time;
  the model never ends it. The time already elapsed is held while the input
  is open; connecting a stick lets the period finish from there. Software is
  expected to give up after its own time-out.
- **Power-up.** The adapter does not use RESETDRV (GCA p.4); `reset` puts all
  timers idle (bits 3-0 read 0).
- **Propagation delay.** The 558's 1 us propagation delay (p.379) is not
  modelled: the bits read 1 from the access after the OUT.
- **Recovery.** The capacitor discharge after a period is taken as instant.
- **Timer order.** On the IBM card timer A drives D3 and serves position 3,
  timer D drives D0 (GCA p.9). The four timers are identical, so the model
  wires timer n to bit n.

## Board use

The board decodes 201h (the IBM card decodes exactly that address; boards
whose documentation shows a wider range, such as "200-207 Game I/O" in the I/O map of
the IBM 5170 Technical Reference, 6280070, p.1-38, decode that), passes the accesses to `palim_game_adapter` and supplies
`tick`. Reset, the I/O channel and the joystick inputs belong to the board.

Mapping a MiSTer analog axis, a signed value a from -128 to 127 (-128 left or
up), to a potentiometer: `axis_ohms = (a + 128) x 392`, 0 to 99960 ohm,
50176 ohm in the centre. With x = a + 128 (a with its top bit inverted) that
is `{x,8'b0} + {x,7'b0} + {x,3'b0}`. A digital pad can use 0, 50176 and 99960
ohm for its three positions, and a missing pad `axis_open`. The buttons go to
`button`, pressed = 1.

## Not modelled

- Pin timing: the trigger pulse width, the 1 us propagation delay, the
  100 ns output edges, the capacitor discharge time.
- The 558's timing tolerance, drift and the supply voltage dependence
  (p.379); the 51 pF capacitors on the switch inputs.
- Astable operation and the CONTROL VOLTAGE pin of the 558.
- No physical adapter or NE558 was measured. Everything is simulation.

## Tests

| Suite | What it checks |
| --- | --- |
| `ne558` | Built with `TICK_HZ` 48 MHz, 0.01 uF, K = 1: periods for R from 0 to 262143 ohm against t = RC to within one tick; four timers fired together end independently; a trigger while timing does not extend the period, an ended timer restarts at the next edge, a trigger in the clock of the end restarts; a trigger held low neither stretches nor repeats the period, high then low fires; RESET low drops the outputs at once and inhibits triggers, and a trigger already low when RESET rises does not fire; an open timing input holds the output off, keeps it through further triggers, and finishes the period after it is connected or reconnected; no tick, no time |
| `game-adapter` | 48 MHz service clock, 1 MHz tick, defaults: F0h when idle; OUT 201h then one-shot lengths and software-style IN polling against 24.2 us + 0.011 us x r for r from 0 to 131071; four axes at once falling in the order of their resistances; all sixteen switch combinations, active low, not debounced; IN does not fire; a second OUT while timing restarts only the ended axes; written data ignored; an open axis stays 1 for 100 ms and through further OUTs, the others time out, and connecting it ends the bit one period later; the MiSTer mapping over all 256 values, monotonic and on the formula; the held response |

Negative controls (`component.json`) mutate the RTL; each must make its
suite fail with the expected message:

| Control | Mutation |
| --- | --- |
| `ne558-retrigger` | a trigger while timing restarts the period |
| `ne558-trigger-edge` | a trigger held low fires again |
| `ne558-reset-pin` | RESET low does not clear the outputs |
| `ne558-open` | an open timing input times out |
| `ne558-time-constant` | the period is 1.1 RC instead of RC |
| `ne558-tick` | time passes without ticks |
| `game-adapter-series` | no 2.2 kohm series resistor |
| `game-adapter-formula` | the data sheet's K = 1 instead of the adapter's formula |
| `game-adapter-button-polarity` | pressed reads 1 |
| `game-adapter-read-fires` | IN 201h also fires |
| `game-adapter-axis-order` | one-shot bits reversed |
| `game-adapter-button-order` | switch bits reversed |
