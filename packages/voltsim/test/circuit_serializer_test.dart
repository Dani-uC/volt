import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:voltsim/voltSim/circuit_model.dart';
import 'package:voltsim/voltSim/circuit_serializer.dart';
import 'package:voltsim/voltSim/component_palette.dart';

ComponentDef _def(String type) =>
    kComponentPalette.firstWhere((d) => d.type == type);

CircuitBoard _sampleBoard() {
  final board = CircuitBoard();
  final v = board.addComponent(_def('DC voltage source'), const Offset(10, 12));
  final r = board.addComponent(_def('Resistor'), const Offset(22.5, 12));
  final g = board.addComponent(_def('Ground'), const Offset(16, 20));
  board.components[r]!
    ..rotationQuarterTurns = 1
    ..params['ohms'] = 4700.0
    ..label = 'Rload';
  board.addWire(PinRef(v, 0), PinRef(r, 0));
  board.addWire(PinRef(r, 1), PinRef(g, 0));
  board.addWire(PinRef(g, 0), PinRef(v, 1));
  return board;
}

void main() {
  test('round trip keeps positions, rotations, labels, params and wires', () {
    final original = _sampleBoard();
    final json = encodeCircuit(original);
    final doc = decodeCircuit(json);

    final copy = CircuitBoard()
      ..loadCircuit(
        newComponents: doc.components,
        newWires: doc.wires,
        nextId: doc.nextId,
      );

    expect(copy.components.keys.toList(), original.components.keys.toList());
    for (final entry in original.components.entries) {
      final a = entry.value;
      final b = copy.components[entry.key]!;
      expect(b.def.type, a.def.type);
      expect(b.gridPosition, a.gridPosition);
      expect(b.rotationQuarterTurns, a.rotationQuarterTurns % 4);
      expect(b.label, a.label);
      expect(b.params, a.params);
      for (var i = 0; i < a.def.pins.length; i++) {
        expect(b.pinWorldPosition(i), a.pinWorldPosition(i));
      }
    }
    expect(copy.wires.keys.toList(), original.wires.keys.toList());
    for (final entry in original.wires.entries) {
      final b = copy.wires[entry.key]!;
      expect(b.fromRef, entry.value.fromRef);
      expect(b.toRef, entry.value.toRef);
    }
    // Saving the loaded circuit again gives byte-identical JSON.
    expect(encodeCircuit(copy), json);
  });

  test('new parts added after loading get fresh ids', () {
    final doc = decodeCircuit(encodeCircuit(_sampleBoard()));
    final board = CircuitBoard()
      ..loadCircuit(
        newComponents: doc.components,
        newWires: doc.wires,
        nextId: doc.nextId,
      );
    final id = board.addComponent(_def('Resistor'), const Offset(40, 40));
    expect(doc.components.any((c) => c.id == id), isFalse);
  });

  test('non-finite parameters survive', () {
    final board = _sampleBoard();
    final id = board.components.keys.first;
    board.components[id]!.params['weird'] = double.infinity;
    final doc = decodeCircuit(encodeCircuit(board));
    expect(
      doc.components.firstWhere((c) => c.id == id).params['weird'],
      double.infinity,
    );
  });

  test('rejects bad input with readable messages', () {
    expect(() => decodeCircuit(''), throwsA(isA<CircuitFormatException>()));
    expect(() => decodeCircuit('{nope'), throwsA(isA<CircuitFormatException>()));
    expect(() => decodeCircuit('{"a":1}'), throwsA(isA<CircuitFormatException>()));

    final map = circuitToJson(_sampleBoard());
    (map['wires'] as List).add({
      'id': 'wX',
      'from': {'component': 'missing', 'pin': 0},
      'to': {'component': 'c0', 'pin': 0},
    });
    expect(
      () => decodeCircuit(jsonEncode(map)),
      throwsA(isA<CircuitFormatException>()),
    );

    final map2 = circuitToJson(_sampleBoard());
    (map2['components'] as List).first['type'] = 'Flux capacitor';
    expect(
      () => decodeCircuit(jsonEncode(map2)),
      throwsA(isA<CircuitFormatException>()),
    );
  });

  test('simulator tag: analog files stay untagged, mismatches are rejected', () {
    final board = _sampleBoard();
    expect(circuitToJson(board).containsKey('simulator'), isFalse);

    final digital = encodeCircuit(board, simulator: kSimulatorDigital);
    expect(
      () => decodeCircuit(digital),
      throwsA(isA<CircuitFormatException>()),
    );
    expect(
      decodeCircuit(digital, simulator: kSimulatorDigital).simulator,
      kSimulatorDigital,
    );
    expect(
      () => decodeCircuit(encodeCircuit(board), simulator: kSimulatorDigital),
      throwsA(isA<CircuitFormatException>()),
    );
  });
}
