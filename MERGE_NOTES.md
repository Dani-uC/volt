# VoltSim merge: current2 + digital simulator + SPICE engine

Base: VoltSim_current2 (your newest code). Nothing from it was overwritten.

## 1. SPICE engine (applied as-is, it was cleanly based on current2)
- voltSim_Engine/component.dart, mna_solver.dart (trapezoidal C/L, GMIN retry)
- test/mna_solver_test.dart, test/spice_convergence_test.dart
- Also removes the old DEBUG print() traces from the solver.

## 2. Digital simulator (HAND-PORTED, not overlaid)
The digital zip was built on an OLDER snapshot than current2. Overlaying it would
have silently deleted: scope traces + timing controls, monitor nets, circuit file
save/load (loadCircuit), tight-spot wire routing, the new part symbols, switch flip
buttons, hold-to-plot, and the hidden-param logic. Only the digital hooks were ported.

New files (added untouched): lib/digitalSim/**, lib/voltSim/sim_view.dart,
lib/voltSim/simulator_shell.dart, test/digital_engine_test.dart, test/digital_sim_test.dart

Edited files (additive hooks on top of current2):
- sim_controller.dart: `extends SimView` (only change)
- circuit_canvas.dart / wire_router.dart / component_properties_panel.dart: SimController -> SimView,
  logic-level symbols, floating input buttons, logic-coloured wires, pin levels, ns/% units
- circuit_symbols.dart: digital dispatch at the top of paint(); analog drawing untouched
- circuit_model.dart: defaultRotationQuarterTurns (analog default stays 2), digital designators
- parts_drawer.dart: optional `categories` for the digital catalogue
- settings_drawer.dart: accepts analog sim OR a digital speed section
- voltsim_screen.dart: `mode` (analog/digital), logic analyzer in digital mode
- voltsim_toolbar.dart: analog/digital switch button added at the far right
- lab_screen.dart: opens SimulatorShell instead of VoltSimScreen

## Decisions you may want to change
- Toolbar: kept your title-less evenly spaced bar AND the three-dot "Sim info" button;
  the digital switch is an extra 8th button (the digital zip replaced the three-dot).
- Circuit file save/load is hidden in digital mode (the serializer only knows analog parts).
- Scope hold-to-plot and the analog monitor panel are analog-only.

## NOT verified (no Dart/Flutter SDK in the merge environment)
Run, from the project root:
    flutter pub get && flutter analyze && flutter test
Expected: SPICE + digital engine tests pass; fix any analyze errors in the 11 edited files.
