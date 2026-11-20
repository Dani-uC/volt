# VoltSim op-amp snapshot test fixture fix

The op-amp snapshot test used nodes 1, 2, and 3 while declaring a circuit node count of 2. It also did not await `loadCircuit`, so a rejected load could leave the test waiting for a simulation snapshot that would never arrive.

The test now declares `nodeCount: 3`, awaits the load result, and asserts that loading succeeded before starting the simulation. This is a test-fixture correction; it does not change the op-amp model or capacitor/inductor transient-state logic.

Apply from the VoltSim project root:

```bash
unzip -o ~/Downloads/VoltSim_opamp_snapshot_test_fix_2026-11-20.zip -d .
dart format test/circuit_isolate_test.dart
flutter test test/circuit_isolate_test.dart --plain-name "op-amp snapshots expose three terminal currents"
flutter test test/circuit_isolate_test.dart
```
