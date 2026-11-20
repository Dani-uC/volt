# VoltSim source update — 20 November 2026

This archive contains the reconstructed VoltSim source subtree (`lib/voltSim` and `test`) from the user's saved source archives. Merge it into the existing Flutter project; it is not a complete project root.

## Completed in this source update

- Restored the original **96-component catalogue**, in its nine agreed categories and original order: 12 passive, 12 independent sources, 9 diodes/semiconductors, 10 transistors, 4 controlled sources, 8 op-amps/comparators, 9 electromechanical/magnetic, 11 specialized analog, and 21 advanced analog entries.
- Preserved the single catalogue entry named `Transformer`; no separate `Ideal transformer` entry was added. Ground remains an additional utility symbol outside the 96 catalogue entries.
- Mapped all 96 catalogue entries to the engine's 93 registered engine types. The three shared engine types are the NPN/PNP BJT pair, N/P MOSFET pair, and N/P JFET pair.
- Rebuilt the Parts drawer into the nine catalogue categories plus Ground, all collapsible, with category counts.
- Added DC and AC motor rotor animation. It starts only while simulation is running and a measurable motor current is present. The engine's DC/AC motor implementations remain static electrical equivalents; the rotor motion is visual feedback, not a physical RPM/torque model.
- Added LED body tint and optical glow driven by simulated LED current; the six colour swatches map to the LED model's colour index.
- Added a control-source selector for CCCS/CCVS, so a controlling voltage source can be selected rather than leaving an unusable free-text field.
- Made boolean component parameters editable with switches; extended engineering-unit suffixes and numeric adjustment support.
- Component voltage measurement now uses collector-emitter / drain-source terminal pairs for transistor families and A-B for potentiometers.
- Automatic type-based reference designators and duplicate numbering remain in place; motor labels share the `M` family, sources use `V`/`I`, and transistors retain type-derived labels such as `NPN_BJT1`.
- Preserved the 1 mΩ wire-resistor model, per-wire current lookup and current labels, component/wire measurement panels, and geometry correction.

## Important validation limitation

The reconstruction environment does not contain Flutter or Dart, so `dart format`, `flutter analyze`, and `flutter test` could not be run here. The source has been statically checked for balanced delimiters and the palette-to-engine terminal mapping was cross-checked against all 93 registered engine types, but that is not a substitute for compiling and running the app.

The saved archives also do not contain the complete Flutter project root: `pubspec.yaml`, `lib/main.dart`, all assets, and platform folders (`android`, `ios`, etc.) are absent. Existing local-only files and changes on the user's laptop cannot be included. Do not overwrite the whole project with this archive.

## Merge and verify

Extract the archive to a temporary folder, then from the existing project root copy the `lib/voltSim` and `test` subtrees into place. Keep the existing project root, `pubspec.yaml`, assets, platform folders, and unrelated files.

Run:

```bash
flutter pub get
dart format lib/voltSim test/component_palette_integration_test.dart
flutter analyze
flutter test test/component_palette_integration_test.dart
flutter test test/component_geometry_test.dart
flutter test test/netlist_builder_test.dart
flutter test test/sim_controller_test.dart
flutter test
```

The previously reported 251-test pass was from the user's earlier local source state, before these reconstructed UI and 1 mΩ wire-model edits. It does not validate this archive.
