# VoltSim transient energy-state fix

This patch preserves capacitor voltage and inductor current when a circuit is rebuilt after a topology change (for example, opening a switch). The worker snapshots energy-storage state by component label, builds and solves the replacement circuit, then restores matching capacitor/inductor state before transient stepping.

A newly loaded circuit still starts its simulation clock at zero. New capacitors and inductors initialize from the new circuit's DC operating point; matching existing storage elements retain their previous transient state.

The SPDT/DPDT integral-double test continues to load both circuits sequentially in one worker, so it also checks the replacement path. The SPDT fixture's node count is corrected from 2 to 3 to match its three non-ground terminals.

## Apply

From the VoltSim project root, extract this archive with overwrite enabled, then run:

```bash
dart format lib/voltSim/voltSim_Engine/component.dart lib/voltSim/voltSim_Engine/circuit_isolate.dart test/circuit_isolate_test.dart
flutter test test/circuit_isolate_test.dart
flutter test
```

The capacitor and inductor tests specifically check energy retention after a topology rebuild. A capacitor needs a remaining discharge path; an inductor needs a remaining current path (such as a freewheel/load path). An ideal inductor opened with no path can produce a high voltage and should not be expected to deliver ordinary load current.
