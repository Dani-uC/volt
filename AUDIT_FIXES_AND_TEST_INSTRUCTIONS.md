# VoltSim audit corrections — 20 November 2026

## Source basis

This package combines:
- The 12-file UI source archive uploaded as `voltsimdirectory.zip`.
- The latest retrieved Category 7–9 engine replacement archive, including `component.dart`, `mna_solver.dart`, and `circuit_isolate.dart`.
- The complete `netlist_builder.dart` and `sim_controller.dart` source pasted by the user.

The user confirmed that the project had not changed since their 299-test passing baseline. That is the reported pre-edit baseline. This environment did not contain the Dart or Flutter SDK, so the modified sources and tests could not be executed here. Do not interpret this package as having passed the test suite.

## Main corrections

### Component integration and geometry
- Potentiometer is now a true three-terminal device: A, Wiper, B.
- Palette Zener engine key is corrected to `zener`.
- BJT palette terminals now follow C-B-E.
- MOSFET palette terminals now follow D-G-S.
- PNP footprint is corrected to 4x4 and its pins remain inside the footprint.
- BJT base lead now reaches the palette pin.
- PNP emitter arrow points inward; NPN points outward.
- Ground footprint is corrected to 2x2.
- Pin-position, canvas-symbol and label transforms now consistently use clockwise quarter-turns.
- `ComponentDef` asserts positive finite footprints and in-footprint, non-empty pin lists.

### Engine and numerical corrections
- Boolean transistor flags accept actual booleans and legacy numeric 0/1 values.
- Exponential-device Jacobians now use the derivative of the clamped exponential, which is zero outside the unclamped interval.
- Varistor Jacobian is zero outside its clamped sinh interval.
- TRIAC main-current stamping includes the gate-control derivative.
- Schmitt-trigger latch state is evaluated without mutation during Newton iterations and committed only after a successful DC/transient solution.
- Zener terminal-current extraction now uses the model's piecewise current function; the old extraction added a spurious reverse-branch current when breakdown was inactive.
- SPDT/DPDT positions accept integral numeric values such as `1.0`, matching the properties panel's double parsing.

### Netlist and controller
- Invalid wire endpoints and self-wires are rejected instead of creating phantom nodes.
- Ground symbols are required to have exactly one pin.
- Engine labels with leading/trailing whitespace are reported.
- A shared 93-key engine terminal-count map is used for factory node-count validation and palette integration tests.
- Circuit loading now returns a request-correlated success/failure acknowledgement.
- The controller waits for successful loading before resuming. The worker still preserves its previous valid circuit after a failed replacement, but the controller cannot accidentally restart that old circuit as the new board.
- Controller rebuild generations prevent stale asynchronous loads from resuming.
- Transient-step errors clear stale snapshots and scope history.
- Live R/V/I updates are only sent when the worker is known to contain the current board and the value is valid; otherwise the controller requests a rebuild.
- Parameter tracking detects boolean changes and parameter additions/removals.
- CCCS/CCVS properties expose a voltage-source selector for their controlling branch.
- Boolean parameters are editable from switches in the properties panel.

## Tests included or updated

Updated:
- `test/mna_solver_test.dart`
- `test/circuit_isolate_test.dart`

Added:
- `test/component_palette_integration_test.dart`
- `test/component_geometry_test.dart`
- `test/netlist_builder_test.dart`
- `test/sim_controller_test.dart`

Also included from the retrieved engine source archive:
- `test/advanced_analog_building_blocks_test.dart`
- `test/electromechanical_specialized_components_test.dart`

The 93 engine factory keys are shared by the 96 catalogue variants because NPN/PNP BJT, N/P MOSFET and N/P JFET variants use common factories with polarity parameters. This package now restores the full 96-entry catalogue in the nine agreed category groups. Ground remains an additional one-pin utility symbol outside the 96 entries. The single catalogue entry named `Transformer` is retained; no additional `Ideal transformer` catalogue item was introduced.

## Visual feedback additions

- LED colour swatches tint the symbol; simulated forward current controls its glow intensity.
- DC/AC motor symbols show a rotating rotor only while simulation is running and motor current is measurable. Their electrical models remain static equivalents, so the rotor is visual feedback rather than a physical RPM model.
- Parts drawer categories match the nine catalogue groups and remain collapsible.

## Test procedure

Merge this package into the project root. Preserve any other test files in the existing project; the test directory here contains the engine tests retrieved with the source archive and the new/updated VoltSim regression tests.

Run:

```bash
flutter analyze
flutter test test/component_palette_integration_test.dart
flutter test test/component_geometry_test.dart
flutter test test/netlist_builder_test.dart
flutter test test/sim_controller_test.dart
flutter test test/mna_solver_test.dart
flutter test test/circuit_isolate_test.dart
flutter test
```

The full `flutter test` run should include all tests already present in the user's project, including any tests not included in this source-subtree package.

## Deliberate model limitations retained

These were not changed because they are model-scope choices rather than confirmed implementation defects:
- BJT uses simplified Ebers–Moll.
- MOSFET/JFET/IGBT use educational square-law approximations.
- Transformer is ideal and omits magnetising/leakage inductance and winding resistance.
- Op-amp rails are configured output limits rather than connected supply terminals.
- Several Category 7–9 blocks are static or quasi-static equivalents, not complete SPICE macro-models.
- PLL and 555 are educational equivalents, not complete dynamic implementations.

Numerical risks still requiring dedicated stress tests:
- Scale-aware near-singular matrix detection.
- Damping strategy for branch-current Newton updates.
- Transient op-amp gain continuation after an established operating point.
- Convergence around the hard Zener/DIAC breakover transitions.
