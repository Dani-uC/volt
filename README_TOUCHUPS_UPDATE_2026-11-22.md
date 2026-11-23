# VoltSim touch-ups – 2026-11-22

1. **Switch flip button** now avoids the part's pins *and* its label (the label's real rotated rectangle is computed; the button picks a free side).
2. **Open switches carry no current.** Off resistance is now 1 TΩ in the matrix, and any branch of 1 GΩ or more is reported as exactly 0 A (`kOpenCircuitResistance`).
3. **Scope** is unchanged (your preferred layout). **Hold a part or wire for 2 s** to plot it; moving more than 10 px cancels the hold so dragging is unaffected. **Double-tap does nothing special** (a tap selects and opens the properties panel as before).
   **Smoother simulation**: engine ticks at ~120 Hz in small batches on an absolute timer grid (no drift/burst frames), and the UI is notified at most once per display frame.
4. **Wire routing**: if no route exists with the usual clearance, the router retries with bodies-only obstacles (and a higher search limit) before ever drawing a straight line, so wires no longer cut through parts in tight spots.
5. **Symbols**: transformer, coupled inductors, controlled sources (diamonds), relay, TRIAC, DIAC, Schottky/tunnel/photodiode, coil, solenoid, saturable reactor, magnetic core, fuse, battery, cell, PV cell, generator; block captions for IC-style parts (555, REG, LPF …).
   Independent sources: DC voltage shows **+ / −** (+ on pin 0, the left terminal); AC/sine/square/pulse/triangle/sawtooth sources show the **waveform** with a "+" beside the positive lead; current sources show an arrow from pin 0 toward pin 1 (plus the waveform for AC/pulse/square).
   Transformer, coupled inductors, VCVS, VCCS, relay and TRIAC got new pin layouts (two ports on opposite sides); existing wires keep their pin indices but parts that already have wires may need re-wiring visually.
6. Auth: standard error messages (offline / bad credentials / etc.) and persistent login, including dev mode (previous update).

## Merge note
This build = your current project (including your inductor start-up fix in `circuit_isolate.dart`, kept intact) + all of the above. Added test: "RL current ramps with the L/R time constant".

## 2026-11-23 touch-ups
* Transistor symbols redrawn to standard form: BJT in a circle with an emitter arrow on the emitter line (NPN out / PNP in); MOSFET (enhancement = broken channel, depletion = solid, body arrow N in / P out); JFET with gate arrow; IGBT.
* Independent sources: larger circle, smaller waveform / +/- marks with clearance from the circle.
* Palette tiles no longer squash symbols (uniform scale via FittedBox; the painter itself now scales uniformly).
* Removed "Show grid" / "Snap to grid" from the settings drawer (both always on).
* Title bar: no "VoltSim" title or sim-time chip; the buttons share the whole bar (sim time is still in the info sheet).
* Hold-to-plot is now 1 second.

## Circuit files (JSON)
Settings drawer → **Circuit file**: Save file / Open file (needs `file_picker`, run `flutter pub get`), Copy JSON / Paste JSON (clipboard, no extra package).
Format `voltsim-circuit` v1: every component (id, type, x, y in grid units, rotation 0–3, label, params) and every wire (id, from/to component + pin), plus `nextId`. Wire routes are not stored: they are computed from component positions/rotations, so a loaded circuit looks identical. Loading is one undo step.

## Cloud circuits
Circuit file section → **Save to cloud** / **My cloud circuits**. Uses the existing Supabase `circuits` table (RLS: each user sees only their own); the circuit JSON goes in the `data` column, so cloud and file saves are interchangeable and saved circuits also appear in the Lab screen. Saving under an existing name updates that circuit. Dev-mode / signed-out users get a clear message instead.
