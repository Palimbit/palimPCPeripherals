# Contributing to palimPCPeripherals

The modules here are shared by several machines, so each one has to stay
independent of any particular motherboard. They all carry the `palim_` prefix.
The Amstrad keyboard and mouse keep the name of the machine because they are
specific to it.

After a change of logic, run the suite of the module, its negative controls
and the lint check. The README has the commands under
[Testing](README.md#testing). The files under `sim/reference` are frozen
copies that the current modules are compared with, so their logic is not
edited. If a change touches a file listed in `verification/`, its record has
to follow; the hashes there are what `tools/check_release.py` checks.

Keep simulation, fit and timing, and tests on a physical board as separate
claims. Everything is GPL-3.0-or-later, copyright rtzor (Palimbit). BIOS
images, the firmware of keyboard controllers, fonts and disk images stay out
of the repository.
