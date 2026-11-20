# VoltSim reset + controller load lifecycle fix (Patch 2)

This patch continues from `VoltSim_reset_clears_capacitor_state_2026-11-20_patch1.zip`.

## Fixes

- Keeps the explicit-reset behaviour: capacitors and inductors start with zero stored energy after `SimController.reset(board)`.
- Ordinary topology rebuilds continue to preserve capacitor voltage and inductor current by component label.
- Fixes a controller lifecycle regression: `SimController.rebuild()` now waits for the worker's `CircuitLoadResultEvent` before resuming a previously running simulation.
- A failed replacement load no longer restarts the worker's previous circuit as though the replacement succeeded.
- Prevents snapshots queued by the previous circuit from repopulating the monitor while a replacement is loading or after a failed load.
- Tracks rebuild generations so an older asynchronous load completion cannot resume a newer rebuild.
- A user Stop during a pending load cancels the deferred automatic resume.

## Replace

Extract this archive from the project root. It contains complete replacements for:

- `lib/voltSim/voltSim_Engine/component.dart`
- `lib/voltSim/voltSim_Engine/circuit_isolate.dart`
- `lib/voltSim/voltSim_Engine/sim_controller.dart`

It also includes the current reset regression test as `test_circuit_isolate_test.dart` for reference. The archive does not overwrite the test file automatically; the patch carries forward the same reset/isolate test version from Patch 1.

## Verify

```bash
dart format \
  lib/voltSim/voltSim_Engine/component.dart \
  lib/voltSim/voltSim_Engine/circuit_isolate.dart \
  lib/voltSim/voltSim_Engine/sim_controller.dart \
  test/circuit_isolate_test.dart

flutter test test/circuit_isolate_test.dart
flutter test test/sim_controller_test.dart
flutter test
```

Expected: the reset/isolate tests pass, and `controller resumes only after a successful replacement load` no longer observes a snapshot from the previous circuit after a failed replacement. The package was structurally checked here, but Flutter/Dart tests could not be run in this environment; verify with the commands above before treating it as passed.
