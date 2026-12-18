#!/usr/bin/env bash
# Run from the root of your volt project, with this zip's contents already
# extracted over it. Removes the OLD copies that moved into packages/voltsim.
set -e
rm -rf lib/voltSim lib/digitalSim lib/main_desktop.dart
for t in advanced_analog_building_blocks ai_circuit_builder circuit_board_collision circuit_board_history circuit_isolate circuit_notes circuit_serializer colpitts_matrix_diagnostic colpitts_oscillator component_geometry component_limits component_palette_integration digital_engine digital_sim electromechanical_specialized_components ldr live_analog_electromech live_opamp mna_solver netlist_builder scope_trace sim_controller spice_convergence unit_prefix wire_hops; do
  rm -f "test/${t}_test.dart"
done
echo "Old copies removed. Now: flutter pub get && (cd packages/voltsim && flutter pub get && flutter gen-l10n) && flutter analyze"
