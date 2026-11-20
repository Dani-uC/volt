# VoltSim explicit reset clears stored energy

## Behaviour

- Ordinary topology rebuilds (for example, flipping a switch) continue to preserve capacitor voltage and inductor current by component label.
- Explicit `SimController.reset(board)` now reloads the circuit with `preserveTransientState: false`.
- On explicit reset, every capacitor's stored voltage/current is initialized to zero and every inductor's stored current is initialized to zero, even if the DC operating point would otherwise initialize a capacitor to a nonzero voltage.
- The simulation clock resets to zero as it already did for every circuit load.

## Files

- `lib/voltSim/voltSim_Engine/circuit_isolate.dart`
- `lib/voltSim/voltSim_Engine/sim_controller.dart`
- `test/circuit_isolate_test.dart`

## Verification

Run formatting and tests:

```bash
dart format \
  lib/voltSim/voltSim_Engine/circuit_isolate.dart \
  lib/voltSim/voltSim_Engine/sim_controller.dart \
  test/circuit_isolate_test.dart

flutter test test/circuit_isolate_test.dart
flutter test
```

The new regression test charges a capacitor, explicitly reloads with reset semantics, and verifies that the first transient step starts from zero stored voltage rather than the previously charged state. This archive has not been run with Flutter in its build environment.

The test file is based on the latest op-amp snapshot test fix, so that earlier test correction is retained rather than reverted.
