import 'dart:convert';

import 'package:voltsim/voltSim/circuit_model.dart';
import 'package:voltsim/digitalSim/digital_palette.dart' show kDigitalPalette;
import 'package:voltsim/voltSim/circuit_serializer.dart';

/// Loads a lesson's stored circuit (the standard `voltsim-circuit` JSON map,
/// as produced by [circuitToJson]) into [board].
///
/// Returns an empty list on success, or a list with one human-readable
/// problem if the circuit couldn't be read (the board is left untouched).
List<String> loadCircuitMap(
  CircuitBoard board,
  Map<String, dynamic> json, {
  bool digital = false,
}) {
  try {
    // A circuit file says which simulator it was built for; the digital one
    // needs the digital parts catalogue.
    final isDigital = digital || json['simulator'] == kSimulatorDigital;
    final doc = decodeCircuit(
      jsonEncode({...json, if (isDigital) 'simulator': kSimulatorDigital}),
      catalogue: isDigital ? kDigitalPalette : null,
      simulator: isDigital ? kSimulatorDigital : kSimulatorAnalog,
    );
    board.loadCircuit(
      newComponents: doc.components,
      newWires: doc.wires,
      nextId: doc.nextId,
    );
    return const [];
  } on CircuitFormatException catch (e) {
    return [e.message];
  }
}

/// Number of components in a stored circuit map (0 if it is empty/invalid).
int circuitComponentCount(Map<String, dynamic> json) {
  final c = json['components'];
  return c is List ? c.length : 0;
}
