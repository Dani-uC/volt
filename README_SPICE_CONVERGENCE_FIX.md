# VoltSim SPICE-style convergence fix — 21 November 2026

Overlay package. Changed/added files only:

- `lib/voltSim/voltSim_Engine/component.dart`  (limiting + gmin on Diode/LED/Schottky, Photodiode, Zener/TVS, BJT/Phototransistor, MOSFET/JFET/IGBT; `ScalableSource`)
- `lib/voltSim/voltSim_Engine/mna_solver.dart` (new Newton loop, gmin/source stepping, timestep cutting, `ConvergenceError`)
- `test/spice_convergence_test.dart` (new, 12 tests)

## Apply (from the project root, e.g. ~/Development/flutter/volt)

```bash
git checkout -b spice-convergence-fix          # optional safety branch
unzip -o voltsim_spice_convergence_fix.zip -d .
dart format lib/voltSim/voltSim_Engine/component.dart lib/voltSim/voltSim_Engine/mna_solver.dart test/spice_convergence_test.dart
flutter test test/spice_convergence_test.dart
flutter test
flutter analyze
```

Roll back with `git checkout -- lib/voltSim/voltSim_Engine test && rm test/spice_convergence_test.dart`
(or `git checkout main` if you used the branch).

## What changed in behaviour

DC solve ladder: limited Newton -> gmin stepping -> source stepping -> original damped Newton.
Transient: limited Newton -> damped Newton -> gmin stepping at that timepoint -> halve dt (up to 10x).
Public API is unchanged (`solveDC(maxIterations, tolerance, maxVoltageStep)` and `step(dt)`).
Failures are `ConvergenceError extends StateError`.

Floating nodes held only by femtoamp leakage now settle via gmin=1e-12 (as in SPICE),
so their voltages can differ slightly from before.

## Verification done (Dart 3.14, engine code only)

242 existing engine tests + 12 new: all pass. ~3,900 random nonlinear DC circuits: old solver failed 19%, new 0%.
396 random transient circuits: old aborted 21%, new 0%; results identical (<1e-4) where both finished.
NOT run here (needs the Flutter SDK): sim_controller_test and the widget/UI tests -- please run `flutter test`.
