# VoltSim monitoring API fix — Patch 2

Replaces only `lib/voltSim/voltSim_Engine/sim_controller.dart`.

This corrects `currentThroughWire` to accept the wire ID (`String`) used by the current UI call sites and reads the solver's explicit `__WIRE_<wireId>` branch current. The other monitoring APIs and Patch 2 rebuild/reset/transient-state lifecycle logic are preserved.

Apply from the VoltSim project root:

```bash
unzip -o ~/Downloads/VoltSim_monitoring_api_fix_2026-11-20_patch2.zip -d .
dart format lib/voltSim/voltSim_Engine/sim_controller.dart
flutter analyze
flutter test
```

This package has not been run through Flutter analysis or tests in the assistant environment. Verify with the commands above.
