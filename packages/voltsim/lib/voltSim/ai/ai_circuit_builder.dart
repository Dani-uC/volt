import 'dart:convert';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../digitalSim/digital_palette.dart' show kDigitalPalette;
import '../../ic/custom_ic.dart';
import '../circuit_model.dart';
import '../circuit_serializer.dart';
import '../component_palette.dart';
import '../voltSim_Engine/netlist_builder.dart' show buildNetlist;
import 'schematic_layout.dart';

/// What the assistant wants to do with the canvas.
enum AiAction { none, replaceCircuit, modifyCircuit }

AiAction aiActionFromString(String? s) => switch (s) {
  'replace_circuit' => AiAction.replaceCircuit,
  'modify_circuit' => AiAction.modifyCircuit,
  _ => AiAction.none,
};

/// A human-readable summary of how a proposal differs from the canvas.
class CircuitDiff {
  const CircuitDiff({
    required this.added,
    required this.removed,
    required this.changed,
    required this.wiresBefore,
    required this.wiresAfter,
  });

  final List<String> added; // "R2 (Resistor)"
  final List<String> removed;
  final List<String> changed; // "R1: ohms 1000 → 2200"
  final int wiresBefore;
  final int wiresAfter;

  bool get isEmpty =>
      added.isEmpty &&
      removed.isEmpty &&
      changed.isEmpty &&
      wiresBefore == wiresAfter;
}

/// A circuit that passed every check and is ready to be applied.
class AiBuildResult {
  const AiBuildResult({
    required this.document,
    required this.warnings,
    required this.diff,
    this.description = '',
    this.replaces = true,
  });

  final CircuitDocument document;

  /// Text label put on the canvas beside the circuit (may be empty).
  final String description;

  /// The result replaces the whole circuit (so the old labels go too).
  final bool replaces;

  /// Non-fatal findings (unconnected pins, relabelled duplicates, netlist
  /// issues the engine would also report).
  final List<String> warnings;
  final CircuitDiff diff;
}

/// Validates AI-generated circuit JSON against the real loader and prepares
/// it for the board. The board is NEVER touched here: [prepare] is pure, and
/// [apply] mutates in exactly one undoable step.
///
/// Layers of defence, in order:
///  1. strict AI checks (unknown parameter keys, label rules),
///  2. layout normalisation (the model's coordinates are only hints),
///  3. [decodeCircuit], the authoritative loader validation,
///  4. a clean schematic layout + re-wiring ([SchematicLayout]),
///  5. a dry-run [buildNetlist] on a scratch board.
class AiCircuitBuilder {
  const AiCircuitBuilder._();

  static const double _gap = 5.0; // clear cells between parts (room for wires)
  static const double _wrapWidth = 110.0;
  static const double _origin = 8.0;

  /// Throws [CircuitFormatException] with a user-safe message when the
  /// circuit cannot be used.
  static AiBuildResult prepare({
    required Map<String, dynamic> circuitJson,
    required CircuitBoard board,
    required bool digital,
    bool mixed = false,
    required AiAction action,
    String description = '',
  }) {
    final catalogue = digital ? kDigitalPalette : kComponentPalette;
    final defs = <String, ComponentDef>{
      for (final d in catalogue) d.type: d,
      if (mixed) ...{
        for (final d in kDigitalPalette)
          serializedTypeName(d, mixed: true): d,
        kIcPortType: kIcPortDef,
        for (final ic in CustomIcLibrary.instance.all) ic.type: ic.def,
      },
    };

    final rawComponents = circuitJson['components'];
    final rawWires = circuitJson['wires'] ?? const [];
    if (rawComponents is! List || rawWires is! List) {
      throw CircuitFormatException('The AI answer was not a circuit.');
    }
    if (rawComponents.isEmpty) {
      throw CircuitFormatException('The AI circuit has no components.');
    }

    final warnings = <String>[];

    // ---- 1. strict checks + working copies ------------------------------
    final comps = <_Draft>[];
    final seenLabels = <String>{};
    for (var i = 0; i < rawComponents.length; i++) {
      final raw = rawComponents[i];
      if (raw is! Map) {
        throw CircuitFormatException('Component #${i + 1} is not an object.');
      }
      final id = raw['id'];
      final type = raw['type'];
      final def = type is String ? defs[type] : null;
      if (id is! String || def == null) {
        throw CircuitFormatException(
          'Unknown component type "$type" — it is not available in this simulator.',
        );
      }
      final params = raw['params'];
      if (params != null && params is! Map) {
        throw CircuitFormatException('"$id" has invalid parameters.');
      }
      if (params is Map) {
        for (final key in params.keys) {
          if (!def.defaultParams.containsKey(key.toString())) {
            throw CircuitFormatException(
              'The AI used a parameter "$key" that ${def.type} does not have.',
            );
          }
        }
      }
      var label = raw['label'] is String ? (raw['label'] as String).trim() : '';
      if (label.isEmpty) label = id;
      if (!seenLabels.add(label)) {
        var n = 2;
        while (seenLabels.contains('$label$n')) {
          n++;
        }
        warnings.add('Renamed duplicate label "$label" to "$label$n".');
        label = '$label$n';
        seenLabels.add(label);
      }
      comps.add(
        _Draft(
          id: id,
          def: def,
          label: label,
          x: (raw['x'] is num) ? (raw['x'] as num).toDouble() : 0,
          y: (raw['y'] is num) ? (raw['y'] as num).toDouble() : 0,
          rotation: def.defaultRotationQuarterTurns,
          params: <String, dynamic>{
            if (params is Map)
              for (final e in params.entries)
                e.key.toString(): _coerce(
                  def.defaultParams[e.key.toString()],
                  e.value,
                ),
          },
        ),
      );
    }

    // ---- 2. layout ------------------------------------------------------
    // Parts that already exist unchanged on the canvas keep their place when
    // the assistant is modifying; everything else is laid out from the
    // netlist (left-to-right BFS), because model coordinates are unreliable.
    final fixed = <String>{};
    if (action == AiAction.modifyCircuit) {
      for (final d in comps) {
        final existing = board.components[d.id];
        if (existing != null && existing.def.type == d.def.type) {
          d.x = existing.gridPosition.dx;
          d.y = existing.gridPosition.dy;
          d.rotation = existing.rotationQuarterTurns % 4;
          d.flipped = existing.flipped;
          fixed.add(d.id);
        }
      }
    }
    // Simple packing first: it is the fallback if the schematic layout
    // below cannot fit the circuit.
    CircuitFormatException? packingError;
    try {
      _layout(comps, rawWires, fixed);
    } on CircuitFormatException catch (e) {
      packingError = e;
      for (final d in comps) {
        if (fixed.contains(d.id)) continue;
        d.x = d.x.clamp(1.0, CircuitBoard.gridExtent - 12).roundToDouble();
        d.y = d.y.clamp(1.0, CircuitBoard.gridExtent - 12).roundToDouble();
      }
    }

    // ---- 3. authoritative validation ------------------------------------
    var maxId = -1;
    for (final e in [
      ...comps.map((c) => c.id),
      ...rawWires.map((w) => w is Map ? '${w['id']}' : ''),
    ]) {
      final n = e.length > 1 ? int.tryParse(e.substring(1)) : null;
      if (n != null && n > maxId) maxId = n;
    }
    final normalised = <String, dynamic>{
      'format': kCircuitFormat,
      'version': kCircuitFormatVersion,
      if (digital) 'simulator': kSimulatorDigital,
      if (mixed) 'simulator': kSimulatorMixed,
      'nextId': maxId + 1,
      'components': [
        for (final d in comps)
          <String, dynamic>{
            'id': d.id,
            'type': serializedTypeName(d.def, mixed: mixed),
            'x': d.x,
            'y': d.y,
            'rotation': d.rotation,
            if (d.flipped) 'flipped': true,
            'label': d.label,
            'params': d.params,
          },
      ],
      'wires': rawWires,
    };

    CircuitDocument doc;
    try {
      doc = decodeCircuit(
        jsonEncode(normalised),
        catalogue: catalogue,
        simulator: mixed
            ? kSimulatorMixed
            : (digital ? kSimulatorDigital : kSimulatorAnalog),
      );
    } on CircuitFormatException {
      rethrow;
    } catch (_) {
      throw CircuitFormatException('The AI circuit could not be read.');
    }

    // ---- 4. schematic layout + tidy wiring ------------------------------
    doc = _tidy(doc, fixed, digital, packingError);

    // ---- 5. dry run on a scratch board ----------------------------------
    if (!digital) {
      final scratch = CircuitBoard()
        ..loadCircuit(
          newComponents: doc.components,
          newWires: doc.wires,
          nextId: doc.nextId,
        );
      final netBoard = mixed ? flattenCustomIcs(scratch) : scratch;
      for (final e in buildNetlist(netBoard).errors) {
        warnings.add(e);
      }
      final hasGround = doc.components.any((c) => c.def.isGround);
      if (!hasGround) {
        warnings.add('No Ground symbol: add one so the simulator has a 0 V reference.');
      }
    }

    return AiBuildResult(
      document: doc,
      warnings: warnings,
      diff: _diff(board, doc),
      description: description.trim(),
      replaces: action == AiAction.replaceCircuit,
    );
  }

  /// Replaces the board with [result] as ONE undoable step (board.undo()
  /// restores the previous circuit).
  static void apply(CircuitBoard board, AiBuildResult result) {
    final doc = result.document;
    board.beginHistoryTransaction(); // circuit + label = one undo step
    try {
      board.loadCircuit(
        newComponents: doc.components,
        newWires: doc.wires,
        nextId: doc.nextId,
        // A rebuilt circuit starts with a clean slate of labels; an edit
        // keeps the user's own.
        notes: result.replaces ? const <CircuitNote>[] : null,
      );
      final text = result.description;
      if (text.isNotEmpty && board.components.isNotEmpty) {
        final id = board.addNote(Offset.zero, text: text);
        board.moveNote(id, describeSpot(board, text));
        board.updateNote(id, size: 0);
      }
    } finally {
      board.endHistoryTransaction();
    }
  }

  /// Where the description label goes: just above the circuit, left-aligned
  /// with it (or below, when there is no room above). Returns the label's
  /// top-left corner in grid units.
  static Offset describeSpot(CircuitBoard board, String text) {
    var minX = double.infinity, minY = double.infinity, maxY = -double.infinity;
    for (final c in board.components.values) {
      final s = c.def.size;
      final turned = c.rotationQuarterTurns.isOdd;
      final w = turned ? s.height : s.width;
      final h = turned ? s.width : s.height;
      final cx = c.gridPosition.dx + s.width / 2;
      final cy = c.gridPosition.dy + s.height / 2;
      minX = math.min(minX, cx - w / 2);
      minY = math.min(minY, cy - h / 2);
      maxY = math.max(maxY, cy + h / 2);
    }
    // ~60 characters per line at the small font, ~0.85 cell per line.
    final lines = (text.length / 55).ceil() + text.split('\n').length - 1;
    final height = lines * 0.85 + 2.5;
    final x = minX.clamp(0.0, CircuitBoard.gridExtent - 22).toDouble();
    final above = minY - height - 1.5;
    if (above >= 0) return Offset(x, above);
    return Offset(x, math.min(maxY + 2, CircuitBoard.gridExtent - 4));
  }

  // ---------------------------------------------------------------------
  // layout
  // ---------------------------------------------------------------------

  /// Re-lays out [doc] as a readable schematic and re-wires each net along
  /// short runs. Connectivity is unchanged. Falls back to the packed layout
  /// (already in [doc]) if the schematic would not fit.
  static CircuitDocument _tidy(
    CircuitDocument doc,
    Set<String> fixed,
    bool digital,
    CircuitFormatException? packingError,
  ) {
    final before = {
      for (final c in doc.components)
        c.id: (c.gridPosition, c.rotationQuarterTurns),
    };
    try {
      final added = <PlacedComponent>[];
      final wires = SchematicLayout.run(
        parts: doc.components,
        wires: doc.wires,
        fixed: fixed,
        digital: digital,
        addedParts: added,
      );
      final components = [...doc.components, ...added];
      var next = doc.nextId;
      for (final id in [
        ...components.map((c) => c.id),
        ...wires.map((w) => w.id),
      ]) {
        final n = id.length > 1 ? int.tryParse(id.substring(1)) : null;
        if (n != null && n >= next) next = n + 1;
      }
      return CircuitDocument(
        components: components,
        wires: wires,
        nextId: next,
        simulator: doc.simulator,
      );
    } on StateError {
      if (packingError != null) throw packingError;
      for (final c in doc.components) {
        final b = before[c.id]!;
        c.gridPosition = b.$1;
        c.rotationQuarterTurns = b.$2;
      }
      return doc;
    }
  }

  /// The UI reads many parameters as double, but JSON writes 1000.0 as 1000
  /// and a model may do the same. Match the default's numeric kind.
  static dynamic _coerce(dynamic fallback, dynamic value) {
    if (value is num && fallback is double) return value.toDouble();
    if (value is num && fallback is int && value == value.roundToDouble()) {
      return value.toInt();
    }
    return value;
  }

  static Size _extent(ComponentDef def, int rotation) => rotation.isOdd
      ? Size(def.size.height, def.size.width)
      : def.size;

  /// Occupied rectangle for an anchor-based position (see CircuitBoard).
  static Rect _bounds(_Draft d) {
    final e = _extent(d.def, d.rotation);
    final centre = Offset(
      d.x + d.def.size.width / 2,
      d.y + d.def.size.height / 2,
    );
    return Rect.fromCenter(center: centre, width: e.width, height: e.height);
  }

  static void _layout(List<_Draft> comps, List rawWires, Set<String> fixed) {
    final byId = {for (final c in comps) c.id: c};

    // adjacency from wires (ignore malformed entries: decodeCircuit reports them)
    final adj = <String, Set<String>>{for (final c in comps) c.id: <String>{}};
    for (final w in rawWires) {
      if (w is! Map) continue;
      final a = (w['from'] is Map) ? (w['from'] as Map)['component'] : null;
      final b = (w['to'] is Map) ? (w['to'] as Map)['component'] : null;
      if (a is String && b is String && adj.containsKey(a) && adj.containsKey(b)) {
        adj[a]!.add(b);
        adj[b]!.add(a);
      }
    }

    // BFS order, starting from a source (so the signal flows left-to-right).
    bool isSource(_Draft d) {
      final t = d.def.engineType ?? '';
      return t.endsWith('Source') || t == 'battery' || t == 'dgToggle' || t == 'dgClock';
    }

    final order = <_Draft>[];
    final seen = <String>{};
    final starts = [
      ...comps.where(isSource),
      ...comps.where((c) => !isSource(c)),
    ];
    for (final start in starts) {
      if (!seen.add(start.id)) continue;
      final queue = <String>[start.id];
      while (queue.isNotEmpty) {
        final id = queue.removeAt(0);
        order.add(byId[id]!);
        final next = adj[id]!.toList()..sort();
        for (final n in next) {
          if (seen.add(n)) queue.add(n);
        }
      }
    }

    final placed = <Rect>[
      for (final c in comps)
        if (fixed.contains(c.id)) _bounds(c),
    ];
    bool collides(Rect r) {
      final padded = r.inflate(_gap / 2);
      return placed.any((p) => padded.overlaps(p.inflate(_gap / 2)));
    }

    var x = _origin, y = _origin, rowH = 0.0;
    for (final d in order) {
      if (fixed.contains(d.id)) continue;
      final e = _extent(d.def, d.rotation);
      var guard = 0;
      while (true) {
        if (++guard > 20000 || y + e.height > CircuitBoard.gridExtent - 4) {
          throw CircuitFormatException(
            'The circuit is too large to lay out on the canvas.',
          );
        }
        if (x + e.width > _wrapWidth) {
          x = _origin;
          y += rowH + _gap;
          rowH = 0;
          continue;
        }
        final rect = Rect.fromLTWH(x, y, e.width, e.height);
        if (collides(rect)) {
          x += 1;
          continue;
        }
        // Convert the wanted top-left of the rotated rect into the anchor.
        final centre = rect.center;
        d.x = (centre.dx - d.def.size.width / 2).roundToDouble();
        d.y = (centre.dy - d.def.size.height / 2).roundToDouble();
        placed.add(_bounds(d));
        x = rect.right + _gap;
        rowH = math.max(rowH, e.height);
        break;
      }
    }
  }

  // ---------------------------------------------------------------------
  // diff
  // ---------------------------------------------------------------------

  static CircuitDiff _diff(CircuitBoard board, CircuitDocument doc) {
    final before = board.components;
    final after = {for (final c in doc.components) c.id: c};
    final added = <String>[];
    final removed = <String>[];
    final changed = <String>[];

    for (final c in doc.components) {
      final old = before[c.id];
      if (old == null || old.def.type != c.def.type) {
        added.add('${c.label} (${c.def.type})');
        continue;
      }
      if (old.label != c.label) changed.add('${old.label}: renamed to ${c.label}');
      for (final e in c.params.entries) {
        if (old.params[e.key] != e.value) {
          changed.add('${c.label}: ${e.key} ${old.params[e.key]} → ${e.value}');
        }
      }
    }
    for (final c in before.values) {
      final now = after[c.id];
      if (now == null || now.def.type != c.def.type) {
        removed.add('${c.label} (${c.def.type})');
      }
    }
    return CircuitDiff(
      added: added,
      removed: removed,
      changed: changed,
      wiresBefore: board.wires.length,
      wiresAfter: doc.wires.length,
    );
  }
}

class _Draft {
  _Draft({
    required this.id,
    required this.def,
    required this.label,
    required this.x,
    required this.y,
    required this.rotation,
    required this.params,
  });

  final String id;
  final ComponentDef def;
  String label;
  double x;
  double y;
  int rotation;
  bool flipped = false;
  final Map<String, dynamic> params;
}
