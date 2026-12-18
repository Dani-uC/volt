import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' show Offset, Rect;

import 'package:flutter_test/flutter_test.dart';

import 'package:voltsim/voltSim/ai/ai_catalogue.dart';
import 'package:voltsim/voltSim/ai/ai_circuit_builder.dart';
import 'package:voltsim/voltSim/circuit_model.dart';
import 'package:voltsim/voltSim/circuit_serializer.dart';
import 'package:voltsim/voltSim/component_palette.dart';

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

Map<String, dynamic> _switchCircuit() => {
  'format': 'voltsim-circuit',
  'version': 1,
  'components': [
    {'id': 'c0', 'type': 'DC voltage source', 'x': 1, 'y': 1, 'label': 'V1', 'params': {'volts': 9}},
    {'id': 'c1', 'type': 'Resistor', 'x': 1, 'y': 1, 'label': 'RB', 'params': {'ohms': 10000}},
    {'id': 'c2', 'type': 'NPN BJT', 'x': 1, 'y': 1, 'label': 'Q1', 'params': {}},
    {'id': 'c3', 'type': 'Resistor', 'x': 1, 'y': 1, 'label': 'RL', 'params': {'ohms': 470}},
    {'id': 'c4', 'type': 'LED', 'x': 1, 'y': 1, 'label': 'LED1', 'params': {}},
    {'id': 'c5', 'type': 'Ground', 'x': 1, 'y': 1, 'label': 'GND1', 'params': {}},
  ],
  'wires': [
    // deliberately long, criss-crossing order
    {'id': 'w0', 'from': {'component': 'c5', 'pin': 0}, 'to': {'component': 'c2', 'pin': 2}},
    {'id': 'w1', 'from': {'component': 'c0', 'pin': 0}, 'to': {'component': 'c1', 'pin': 0}},
    {'id': 'w2', 'from': {'component': 'c1', 'pin': 1}, 'to': {'component': 'c2', 'pin': 1}},
    {'id': 'w3', 'from': {'component': 'c3', 'pin': 0}, 'to': {'component': 'c1', 'pin': 0}},
    {'id': 'w4', 'from': {'component': 'c3', 'pin': 1}, 'to': {'component': 'c4', 'pin': 0}},
    {'id': 'w5', 'from': {'component': 'c4', 'pin': 1}, 'to': {'component': 'c2', 'pin': 0}},
    {'id': 'w6', 'from': {'component': 'c0', 'pin': 1}, 'to': {'component': 'c5', 'pin': 0}},
  ],
};

/// Pins grouped into nets, as sets of "id:pin" strings. Every Ground symbol
/// is the same 0 V node, so all ground pins count as one net. Pins of parts
/// not in [only] (when given) are left out.
Set<Set<String>> _nets(Iterable<PlacedComponent> parts, Iterable<Wire> wires,
    {Set<String>? only}) {
  final parent = <String, String>{};
  String find(String x) {
    while (parent[x] != x) {
      x = parent[x]!;
    }
    return x;
  }

  for (final p in parts) {
    for (var i = 0; i < p.def.pins.length; i++) {
      parent['${p.id}:$i'] = '${p.id}:$i';
    }
  }
  for (final w in wires) {
    final a = find('${w.fromRef.componentId}:${w.fromRef.pinIndex}');
    final b = find('${w.toRef.componentId}:${w.toRef.pinIndex}');
    if (a != b) parent[a] = b;
  }
  final grounds = [
    for (final p in parts)
      if (p.def.isGround) '${p.id}:0',
  ];
  for (final g in grounds.skip(1)) {
    final a = find(g), b = find(grounds.first);
    if (a != b) parent[a] = b;
  }
  final groups = <String, Set<String>>{};
  for (final k in parent.keys) {
    if (only != null && !only.contains(k.split(':').first)) continue;
    (groups[find(k)] ??= {}).add(k);
  }
  return {
    for (final g in groups.values)
      if (g.length > 1) g,
  };
}

Rect _rect(PlacedComponent c) {
  final odd = c.rotationQuarterTurns.isOdd;
  final w = odd ? c.def.size.height : c.def.size.width;
  final h = odd ? c.def.size.width : c.def.size.height;
  final centre =
      c.gridPosition + Offset(c.def.size.width / 2, c.def.size.height / 2);
  return Rect.fromCenter(center: centre, width: w, height: h);
}

void _expectTidy(AiBuildResult r, Map<String, dynamic> json) {
  final doc = r.document;
  // same electrical connections as the model's wiring
  final original = decodeCircuit(
    jsonEncode(json),
    catalogue: kComponentPalette,
    simulator: kSimulatorAnalog,
  );
  expect(
    _nets(doc.components, doc.wires,
        only: {for (final c in original.components) c.id}),
    _nets(original.components, original.wires),
  );
  // a tree per net (one per Ground symbol on the ground net): never more
  // wires than needed
  final grounds = doc.components.where((c) => c.def.isGround).length;
  final pins = _nets(doc.components, doc.wires)
      .fold<int>(0, (n, g) => n + g.length - 1);
  expect(doc.wires.length, pins - math.max(0, grounds - 1));
  // nothing overlaps
  final rects = doc.components.map(_rect).toList();
  for (var i = 0; i < rects.length; i++) {
    for (var j = i + 1; j < rects.length; j++) {
      expect(rects[i].deflate(0.01).overlaps(rects[j].deflate(0.01)), isFalse,
          reason: '${doc.components[i].label} overlaps ${doc.components[j].label}');
    }
  }
  // Ground stands upright, below the supply
  for (final g in doc.components.where((c) => c.def.isGround)) {
    expect(g.rotationQuarterTurns, 0);
  }
}

void main() {
  test('ground is placed upright by default', () {
    expect(kGroundComponent.defaultRotationQuarterTurns, 0);
    final board = CircuitBoard();
    final id = board.addComponent(kGroundComponent, const Offset(20, 20));
    expect(board.components[id]!.rotationQuarterTurns, 0);
  });

  test('LED circuit: schematic layout, same connections, no overlaps', () {
    final r = _prepare(_ledCircuit(), CircuitBoard());
    _expectTidy(r, _ledCircuit());
    final byLabel = {for (final c in r.document.components) c.label: c};
    // supply upright with + on top, LED hanging down to the ground line
    final v1 = byLabel['V1']!;
    expect(v1.pinWorldPosition(0).dy, lessThan(v1.pinWorldPosition(1).dy));
    final led = byLabel['LED1']!;
    expect(led.pinWorldPosition(0).dy, lessThan(led.pinWorldPosition(1).dy));
    expect(led.pinWorldPosition(1).dy, v1.pinWorldPosition(1).dy);
    // R1 runs along the top, left to right
    final r1 = byLabel['R1']!;
    expect(r1.pinWorldPosition(0).dy, r1.pinWorldPosition(1).dy);
    expect(r1.pinWorldPosition(0).dx, lessThan(r1.pinWorldPosition(1).dx));
  });

  test('columns far apart each get their own upright Ground symbol', () {
    final json = _ledCircuit();
    final r = _prepare(json, CircuitBoard());
    _expectTidy(r, json);
    final grounds =
        r.document.components.where((c) => c.def.isGround).toList();
    expect(grounds.length, 2, reason: 'one under V1, one under LED1');
    final byLabel = {for (final c in r.document.components) c.label: c};
    final under = {
      for (final g in grounds) g.pinWorldPosition(0).dx,
    };
    expect(under, contains(byLabel['V1']!.pinWorldPosition(1).dx));
    expect(under, contains(byLabel['LED1']!.pinWorldPosition(1).dx));
    // labels and ids stay unique
    final ids = r.document.components.map((c) => c.id).toList();
    expect(ids.toSet().length, ids.length);
    final labels = r.document.components.map((c) => c.label).toList();
    expect(labels.toSet().length, labels.length);
    expect(r.document.nextId,
        greaterThan(ids.map((i) => int.parse(i.substring(1))).reduce(math.max)));
    // each Ground symbol is wired to the column above it, not to each other
    for (final g in grounds) {
      expect(
        r.document.wires.where((w) =>
            w.fromRef.componentId == g.id || w.toRef.componentId == g.id),
        isNotEmpty,
      );
    }
  });

  test('transistor switch: load and transistor in one column, base fed from the side', () {
    final r = _prepare(_switchCircuit(), CircuitBoard());
    _expectTidy(r, _switchCircuit());
    final byLabel = {for (final c in r.document.components) c.label: c};
    final q = byLabel['Q1']!;
    expect(q.rotationQuarterTurns, 0, reason: 'collector up, emitter down');
    final rl = byLabel['RL']!, led = byLabel['LED1']!;
    final x = q.pinWorldPosition(0).dx;
    expect(rl.pinWorldPosition(0).dx, x);
    expect(led.pinWorldPosition(1).dx, x);
    expect(led.pinWorldPosition(1).dy, lessThan(q.pinWorldPosition(0).dy));
    final rb = byLabel['RB']!;
    expect(rb.pinWorldPosition(1).dy, q.pinWorldPosition(1).dy,
        reason: 'base resistor lines up with the base');
  });

  test('valid circuit loads; overlapping model coordinates are re-laid out', () {
    final board = CircuitBoard();
    final r = _prepare(_ledCircuit(), board);
    // 4 parts + a second Ground symbol under the LED column
    expect(r.document.components.length, 5);
    expect(r.document.wires.length, 4);
    final positions = r.document.components.map((c) => c.gridPosition).toSet();
    expect(positions.length, 5, reason: 'every part gets its own spot');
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
    expect(board.components.length, r.document.components.length);
    expect(board.undo(), isTrue);
    expect(board.components, isEmpty);
  });

  test('apply() with a description adds one text label, undone with the circuit',
      () {
    final board = CircuitBoard();
    final r = AiCircuitBuilder.prepare(
      circuitJson: _ledCircuit(),
      board: board,
      digital: false,
      action: AiAction.replaceCircuit,
      description: 'An LED on 9 V. Press play to light it.',
    );
    AiCircuitBuilder.apply(board, r);
    expect(board.notes.length, 1);
    expect(board.notes.values.first.text, contains('LED on 9 V'));
    expect(board.undo(), isTrue);
    expect(board.components, isEmpty);
    expect(board.notes, isEmpty);
  });

  test('apply() without a description adds no label', () {
    final board = CircuitBoard();
    AiCircuitBuilder.apply(board, _prepare(_ledCircuit(), board));
    expect(board.notes, isEmpty);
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
    expect(r.document.components.map((c) => c.label).toSet().length,
        r.document.components.length);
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

    // the model edits the circuit it was shown (the current board)
    final j = jsonDecode(encodeCircuit(board)) as Map<String, dynamic>;
    final r1 = (j['components'] as List)
        .cast<Map<String, dynamic>>()
        .firstWhere((c) => c['label'] == 'R1');
    r1['params'] = {'ohms': 1000};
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
