import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import 'circuit_model.dart';
import '../digitalSim/digital_palette.dart' show isDigitalDef, kDigitalPalette;
import 'component_palette.dart';
import '../ic/custom_ic.dart'
    show CustomIcLibrary, kIcPortDef, kIcPortType;

/// Marker and version written into every saved circuit.
const String kCircuitFormat = 'voltsim-circuit';
const int kCircuitFormatVersion = 1;

/// Simulator tags. Files without a tag are analog (every older save).
const String kSimulatorAnalog = 'analog';
const String kSimulatorDigital = 'digital';

/// The merged simulator: analog and logic parts on one board.
const String kSimulatorMixed = 'circuit';

/// Name a part is saved under. Logic parts of a merged circuit carry a
/// "(logic)" suffix because a few share a name with an analog part (LED).
String serializedTypeName(ComponentDef def, {required bool mixed}) =>
    mixed && isDigitalDef(def) ? '${def.type} (logic)' : def.type;

/// Thrown by [decodeCircuit] with a message that is safe to show to the user.
class CircuitFormatException implements Exception {
  CircuitFormatException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// A circuit read from JSON, ready to be handed to [CircuitBoard.loadCircuit].
class CircuitDocument {
  CircuitDocument({
    required this.components,
    required this.wires,
    required this.nextId,
    this.simulator = kSimulatorAnalog,
    this.notes,
  });

  /// Text labels in the file. null = not specified (leave the board's own
  /// labels alone); a list, even an empty one, replaces them.
  final List<CircuitNote>? notes;

  /// Which simulator the circuit was built for ('analog' or 'digital').
  final String simulator;
  final List<PlacedComponent> components;
  final List<Wire> wires;
  final int nextId;

  /// Centre of all components, in grid units (handy for centring the view).
  Offset? get center {
    if (components.isEmpty) return null;
    var left = double.infinity, top = double.infinity;
    var right = -double.infinity, bottom = -double.infinity;
    for (final c in components) {
      final turns = c.rotationQuarterTurns % 4;
      final w = turns.isOdd ? c.def.size.height : c.def.size.width;
      final h = turns.isOdd ? c.def.size.width : c.def.size.height;
      final cx = c.gridPosition.dx + c.def.size.width / 2;
      final cy = c.gridPosition.dy + c.def.size.height / 2;
      if (cx - w / 2 < left) left = cx - w / 2;
      if (cy - h / 2 < top) top = cy - h / 2;
      if (cx + w / 2 > right) right = cx + w / 2;
      if (cy + h / 2 > bottom) bottom = cy + h / 2;
    }
    return Offset((left + right) / 2, (top + bottom) / 2);
  }
}

// ----------------------------------------------------------------------
// ENCODE
// ----------------------------------------------------------------------

/// Plain JSON-compatible map describing [board] exactly: every component's
/// type, position (grid units), rotation, label and parameters, and every
/// wire's id and pin references. Wire *routes* are not stored: they are
/// computed deterministically from component positions and rotations, so the
/// same data always draws the same wires.
Map<String, dynamic> circuitToJson(
  CircuitBoard board, {
  String simulator = kSimulatorAnalog,

  /// The AI assistant works on parts and wires only, so it gets no labels.
  bool includeNotes = true,
}) {
  return <String, dynamic>{
    'format': kCircuitFormat,
    'version': kCircuitFormatVersion,
    if (simulator != kSimulatorAnalog) 'simulator': simulator,
    'grid': {'cellSize': CircuitBoard.cellSize},
    'nextId': board.nextId,
    'components': [
      for (final c in board.components.values)
        <String, dynamic>{
          'id': c.id,
          'type': serializedTypeName(c.def, mixed: simulator == kSimulatorMixed),
          'x': c.gridPosition.dx,
          'y': c.gridPosition.dy,
          'rotation': c.rotationQuarterTurns % 4,
          if (c.flipped) 'flipped': true,
          'label': c.label,
          'params': _encodeValue(c.params),
        },
    ],
    if (includeNotes && board.notes.isNotEmpty)
      'notes': [
        for (final n in board.notes.values)
          <String, dynamic>{
            'id': n.id,
            'text': n.text,
            'x': n.position.dx,
            'y': n.position.dy,
            if (n.size != 1) 'size': n.size,
          },
      ],
    'wires': [
      for (final w in board.wires.values)
        <String, dynamic>{
          'id': w.id,
          'from': {'component': w.fromRef.componentId, 'pin': w.fromRef.pinIndex},
          'to': {'component': w.toRef.componentId, 'pin': w.toRef.pinIndex},
        },
    ],
  };
}

/// JSON text for [board] (indented by default so the file is readable).
String encodeCircuit(
  CircuitBoard board, {
  bool pretty = true,
  String simulator = kSimulatorAnalog,
}) {
  final map = circuitToJson(board, simulator: simulator);
  return pretty
      ? const JsonEncoder.withIndent('  ').convert(map)
      : jsonEncode(map);
}

dynamic _encodeValue(dynamic v) {
  if (v is double && !v.isFinite) {
    // JSON has no NaN / Infinity, so tag them.
    return {r'$double': v.isNaN ? 'NaN' : (v > 0 ? 'Infinity' : '-Infinity')};
  }
  if (v is Map) {
    return {for (final e in v.entries) e.key.toString(): _encodeValue(e.value)};
  }
  if (v is List) return [for (final e in v) _encodeValue(e)];
  if (v == null || v is num || v is bool || v is String) return v;
  return v.toString();
}

dynamic _decodeValue(dynamic v) {
  if (v is Map) {
    if (v.length == 1 && v[r'$double'] is String) {
      switch (v[r'$double'] as String) {
        case 'NaN':
          return double.nan;
        case 'Infinity':
          return double.infinity;
        case '-Infinity':
          return double.negativeInfinity;
      }
    }
    return {for (final e in v.entries) e.key.toString(): _decodeValue(e.value)};
  }
  if (v is List) return [for (final e in v) _decodeValue(e)];
  return v;
}

// ----------------------------------------------------------------------
// DECODE
// ----------------------------------------------------------------------

/// Parses and validates circuit JSON. Never touches a board; throws
/// [CircuitFormatException] describing the first problem found.
CircuitDocument decodeCircuit(
  String source, {
  List<ComponentDef>? catalogue,
  String simulator = kSimulatorAnalog,
}) {
  final text = source.replaceFirst('\uFEFF', '').trim();
  if (text.isEmpty) throw CircuitFormatException('The text is empty.');

  final dynamic root;
  try {
    root = jsonDecode(text);
  } on FormatException {
    throw CircuitFormatException('This is not valid JSON.');
  }
  if (root is! Map || root['format'] != kCircuitFormat) {
    throw CircuitFormatException('This is not a VoltSim circuit file.');
  }
  final fileSimulator = (root['simulator'] as String?) ?? kSimulatorAnalog;
  // The merged simulator also opens every older analog and digital file.
  final openAsMixed = simulator == kSimulatorMixed &&
      (fileSimulator == kSimulatorAnalog || fileSimulator == kSimulatorDigital);
  if (fileSimulator != simulator && !openAsMixed) {
    throw CircuitFormatException(
      'This is a $fileSimulator circuit. Open it in the '
      '$fileSimulator simulator.',
    );
  }
  final version = root['version'];
  if (version is! int || version < 1 || version > kCircuitFormatVersion) {
    throw CircuitFormatException(
      'Unsupported circuit file version ($version). '
      'Update VoltSim to open this file.',
    );
  }

  final defs = <String, ComponentDef>{};
  if (simulator == kSimulatorMixed) {
    // Old digital files use plain names; analog and merged files use the
    // analog names plus the "(logic)" ones. Digital files go first so the
    // plain name 'LED' means the logic LED in them.
    if (fileSimulator == kSimulatorDigital) {
      for (final d in kDigitalPalette) {
        defs[d.type] = d;
      }
    }
    for (final d in (catalogue ?? kComponentPalette)) {
      defs.putIfAbsent(d.type, () => d);
    }
    for (final d in kDigitalPalette) {
      defs['${d.type} (logic)'] = d;
      defs.putIfAbsent(d.type, () => d);
    }
  } else {
    for (final d in (catalogue ?? kComponentPalette)) {
      defs[d.type] = d;
    }
  }
  defs[kJunctionComponent.type] = kJunctionComponent;
  if (simulator == kSimulatorMixed) {
    defs[kIcPortType] = kIcPortDef;
    for (final ic in CustomIcLibrary.instance.all) {
      defs[ic.type] = ic.def;
    }
  }

  final rawComponents = root['components'];
  final rawWires = root['wires'] ?? const [];
  if (rawComponents is! List) {
    throw CircuitFormatException('The file has no "components" list.');
  }
  if (rawWires is! List) {
    throw CircuitFormatException('"wires" must be a list.');
  }

  const lo = -10.0;
  const hi = CircuitBoard.gridExtent + 10.0;
  final components = <PlacedComponent>[];
  final byId = <String, PlacedComponent>{};
  for (var i = 0; i < rawComponents.length; i++) {
    final raw = rawComponents[i];
    final where = 'Component #${i + 1}';
    if (raw is! Map) throw CircuitFormatException('$where is not an object.');

    final id = raw['id'];
    if (id is! String || id.isEmpty) {
      throw CircuitFormatException('$where has no id.');
    }
    if (byId.containsKey(id)) {
      throw CircuitFormatException('Duplicate component id "$id".');
    }
    final type = raw['type'];
    final def = type is String ? defs[type] : null;
    if (def == null) {
      throw CircuitFormatException(
        'Unknown component type "$type" ($id) — it may come from a newer '
        'version of VoltSim.',
      );
    }
    final x = raw['x'];
    final y = raw['y'];
    if (x is! num || y is! num || !x.isFinite || !y.isFinite) {
      throw CircuitFormatException('"$id" has an invalid position.');
    }
    if (x < lo || y < lo || x > hi || y > hi) {
      throw CircuitFormatException('"$id" is placed outside the canvas.');
    }
    final rotation = raw['rotation'] ?? 0;
    if (rotation is! int) {
      throw CircuitFormatException('"$id" has an invalid rotation.');
    }
    final label = raw['label'];
    final rawParams = raw['params'];
    if (rawParams != null && rawParams is! Map) {
      throw CircuitFormatException('"$id" has invalid parameters.');
    }

    // Saved values win; defaults fill in anything an older file lacks.
    final params = Map<String, dynamic>.of(def.defaultParams);
    if (rawParams is Map) {
      for (final e in rawParams.entries) {
        final key = e.key.toString();
        final value = _decodeValue(e.value);
        final fallback = def.defaultParams[key];
        final sameKind =
            fallback == null ||
            (fallback is num && value is num) ||
            (fallback is bool && value is bool) ||
            (fallback is String && value is String) ||
            (fallback is! num && fallback is! bool && fallback is! String);
        if (!sameKind) {
          throw CircuitFormatException(
            'Parameter "$key" of "$id" has the wrong type.',
          );
        }
        params[key] = value;
      }
    }

    final component = PlacedComponent(
      id: id,
      def: def,
      gridPosition: Offset(x.toDouble(), y.toDouble()),
      rotationQuarterTurns: rotation % 4,
      flipped: raw['flipped'] == true,
      label: label is String && label.isNotEmpty ? label : id,
      params: params,
    );
    components.add(component);
    byId[id] = component;
  }

  PinRef readRef(dynamic raw, String wireId) {
    if (raw is! Map) {
      throw CircuitFormatException('Wire "$wireId" has an invalid end.');
    }
    final componentId = raw['component'];
    final pin = raw['pin'];
    final component = componentId is String ? byId[componentId] : null;
    if (component == null) {
      throw CircuitFormatException(
        'Wire "$wireId" connects to a missing component "$componentId".',
      );
    }
    if (pin is! int || pin < 0 || pin >= component.def.pins.length) {
      throw CircuitFormatException(
        'Wire "$wireId" uses a pin that "$componentId" does not have.',
      );
    }
    return PinRef(componentId as String, pin);
  }

  final wires = <Wire>[];
  final wireIds = <String>{};
  for (var i = 0; i < rawWires.length; i++) {
    final raw = rawWires[i];
    if (raw is! Map) {
      throw CircuitFormatException('Wire #${i + 1} is not an object.');
    }
    final id = raw['id'];
    if (id is! String || id.isEmpty) {
      throw CircuitFormatException('Wire #${i + 1} has no id.');
    }
    if (!wireIds.add(id)) {
      throw CircuitFormatException('Duplicate wire id "$id".');
    }
    final from = readRef(raw['from'], id);
    final to = readRef(raw['to'], id);
    if (from == to) {
      throw CircuitFormatException('Wire "$id" connects a pin to itself.');
    }
    final duplicate = wires.any(
      (w) =>
          (w.fromRef == from && w.toRef == to) ||
          (w.fromRef == to && w.toRef == from),
    );
    if (duplicate) continue; // same connection listed twice: keep the first
    wires.add(Wire(id: id, fromRef: from, toRef: to));
  }

  // Text labels are optional and forgiving: a bad one is skipped, never a
  // reason to refuse the whole file.
  final notes = <CircuitNote>[];
  final rawNotes = root['notes'];
  if (rawNotes is List) {
    final seen = <String>{};
    for (final raw in rawNotes) {
      if (raw is! Map) continue;
      final id = raw['id'];
      final text = raw['text'];
      final x = raw['x'], y = raw['y'];
      if (id is! String || id.isEmpty || !seen.add(id)) continue;
      if (byId.containsKey(id) || wireIds.contains(id)) continue;
      if (text is! String || x is! num || y is! num) continue;
      if (!x.isFinite || !y.isFinite) continue;
      final size = raw['size'];
      notes.add(
        CircuitNote(
          id: id,
          text: text.length > CircuitNote.maxLength
              ? text.substring(0, CircuitNote.maxLength)
              : text,
          position: Offset(
            x.toDouble().clamp(0.0, CircuitBoard.gridExtent - 2).toDouble(),
            y.toDouble().clamp(0.0, CircuitBoard.gridExtent - 2).toDouble(),
          ),
          size: size is int ? size.clamp(0, 2).toInt() : 1,
        ),
      );
    }
  }

  final nextId = root['nextId'];
  return CircuitDocument(
    components: components,
    wires: wires,
    nextId: nextId is int ? nextId : 0,
    simulator: fileSimulator,
    notes: notes,
  );
}
