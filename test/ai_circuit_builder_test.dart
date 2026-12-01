import 'package:flutter_test/flutter_test.dart';

import '../lib/voltSim/ai/ai_catalogue.dart';
import '../lib/voltSim/ai/ai_circuit_builder.dart';
import '../lib/voltSim/circuit_model.dart';
import '../lib/voltSim/circuit_serializer.dart';
import '../lib/voltSim/component_palette.dart';

Map<String, dynamic> _ledCircuit() => {
  'format': 'voltsim-circuit',
  'version': 1,
  'components': [
    {'id': 'c0', 'type': 'DC voltage source', 'x': 1, 'y': 1, 'rotation': 0, 'label': 'V1', 'params': {'volts': 9}},
    {'id': 'c1', 'type': 'Resistor', 'x': 1, 'y': 1, 'rotation': 0, 'label': 'R1', 'params': {'ohms': 330}},
    {'id': 'c2', 'type': 'LED', 'x': 1, 'y': 1, 'rotation': 0, 'label': 'LED1', 'params': {}},
    {'id': 'c3', 'type': 'Ground', 'x': 1, 'y': 1, 'rotation': 0, 'label': 'GND1', 'params': {}},
  ],
  'wires': [
    {'id': 'w0', 'from': {'component': 'c0', 'pin': 0}, 'to': {'component': 'c1', 'pin': 0}},
    {'id': 'w1', 'from': {'component': 'c1', 'pin': 1}, 'to': {'component': 'c2', 'pin': 0}},
    {'id': 'w2', 'from': {'component': 'c2', 'pin': 1}, 'to': {'component': 'c3', 'pin': 0}},
    {'id': 'w3', 'from': {'component': 'c0', 'pin': 1}, 'to': {'component': 'c3', 'pin': 0}},
  ],
};

AiBuildResult _prepare(Map<String, dynamic> json, CircuitBoard board,
        {AiAction action = AiAction.replaceCircuit}) =>
    AiCircuitBuilder.prepare(
      circuitJson: json,
      board: board,
      digital: false,
      action: action,
    );

void main() {
  test('valid circuit loads; overlapping model coordinates are re-laid out', () {
    final board = CircuitBoard();
    final r = _prepare(_ledCircuit(), board);
    expect(r.document.components.length, 4);
    expect(r.document.wires.length, 4);
    final positions = r.document.components.map((c) => c.gridPosition).toSet();
    expect(positions.length, 4, reason: 'every part gets its own spot');
    // integer params are coerced to the default's numeric kind
    final res = r.document.components.firstWhere((c) => c.label == 'R1');
    expect(res.params['ohms'], isA<double>());
    expect(res.params['ohms'], 330.0);
  });

  test('apply() is a single undo step and the board is untouched by prepare', () {
    final board = CircuitBoard();
    final r = _prepare(_ledCircuit(), board);
    expect(board.components, isEmpty);
    AiCircuitBuilder.apply(board, r);
    expect(board.components.length, 4);
    expect(board.undo(), isTrue);
    expect(board.components, isEmpty);
  });

  test('unknown type, unknown param and bad pin are rejected', () {
    final board = CircuitBoard();
    var j = _ledCircuit();
    (j['components'] as List)[1]['type'] = 'Resistance';
    expect(() => _prepare(j, board), throwsA(isA<CircuitFormatException>()));

    j = _ledCircuit();
    (j['components'] as List)[1]['params'] = {'resistance': 5};
    expect(() => _prepare(j, board), throwsA(isA<CircuitFormatException>()));

    j = _ledCircuit();
    (j['wires'] as List)[0]['to']['pin'] = 9;
    expect(() => _prepare(j, board), throwsA(isA<CircuitFormatException>()));
  });

  test('duplicate labels are renamed with a warning', () {
    final j = _ledCircuit();
    (j['components'] as List)[1]['label'] = 'V1';
    final r = _prepare(j, CircuitBoard());
    expect(r.warnings.any((w) => w.contains('Renamed duplicate')), isTrue);
    expect(r.document.components.map((c) => c.label).toSet().length, 4);
  });

  test('missing ground is reported as a warning, not an error', () {
    final j = _ledCircuit();
    (j['components'] as List).removeLast();
    (j['wires'] as List).removeWhere((w) => w['to']['component'] == 'c3');
    final r = _prepare(j, CircuitBoard());
    expect(r.warnings.any((w) => w.toLowerCase().contains('ground')), isTrue);
  });

  test('modify keeps positions of unchanged parts and reports a diff', () {
    final board = CircuitBoard();
    AiCircuitBuilder.apply(board, _prepare(_ledCircuit(), board));
    final before = board.components['c1']!.gridPosition;

    final j = _ledCircuit();
    (j['components'] as List)[1]['params'] = {'ohms': 1000};
    final r = _prepare(j, board, action: AiAction.modifyCircuit);
    final after =
        r.document.components.firstWhere((c) => c.id == 'c1').gridPosition;
    expect(after, before);
    expect(r.diff.changed.any((c) => c.contains('R1') && c.contains('ohms')), isTrue);
    expect(r.diff.added, isEmpty);
    expect(r.diff.removed, isEmpty);
  });

  test('catalogue: pin roles match every part\'s pin count', () {
    final cat = buildAssistantCatalogue(digital: false);
    expect(cat.length, kComponentPalette.length);
    for (final e in cat) {
      final def = kComponentPalette.firstWhere((d) => d.type == e['type']);
      expect((e['pins'] as List).length, def.pins.length,
          reason: '${def.type} pin roles must match its pin count');
    }
  });
}
