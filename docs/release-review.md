# Release review — 12 November 2026

Baseline: `d026a8ca52913138a095684e4225034d193a6a6b`.
The review did not change the revision that the machine cores use.

## Findings and corrections

Production RTL is unchanged. Added the UART oscillator-ratio suite across 625 reset phases; clarified module selection, clocks, resets and unsupported chip variants.

## Validation

Seven suites: PIC 67576 cases, DMA 122, UART 145, keyboard 504, mouse 2304, PIT 120 and 976250 UART-clock checks. Eight compiled negatives detected.

[Exact results and hashes](../evidence/review-20261112/summary.json).
Failed baselines and full logs remain in the review build archive. Expected
negative failures are distinct from tool failures; no hardware expectation is
replaced with a DUT-generated answer.

## Fidelity and optimization boundaries

Functional PC/Amstrad profiles, with explicit PIC/DMA/INS8250 limits, keyboard MCU substitute, mouse reset policies and 8253 rather than 8254.

Preserve distinct reset/response behavior; unused observer outputs can be synthesis-pruned. No new runtime saving demonstrated.

No new full-core fit, board timing, commercial BIOS/DOS boot or physical test
is claimed. Changed RTL needs host regression and fit/timing before adoption.
Unchanged logic does not imply every silicon behavior is known. No module is
removed merely to achieve an area target.

## Source-package preparation

README and current interface material are reviewed in English. New tests,
source lists where needed and limitations accompany the code. Historical
intake/provenance records are retained; additive maintenance records bind
changes to baseline/current hashes. Package checks verify file integrity,
local Markdown links, replacement characters and unexpected binary payloads.
Licenses, required reference records and reproducible audio originals are
intentional source-package contents, not temporary waste.

The review did not include a release, an update of the machine cores that use
the component, or any operation on a board (SD copy, JTAG, ARM or flash).
Primary recommendation: **validate further**.
