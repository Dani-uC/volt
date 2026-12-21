// Custom ICs ("modules"): a circuit saved as one reusable part.
//
// How it works
//   * In a Mixed circuit the user places "IC pin" parts. Each one becomes a
//     pin of the IC; its label is the pin name.
//   * "Save as IC" stores the whole circuit (a [CustomIc]) in a .voltic file
//     inside the workspace's ICs folder.
//   * An IC then appears in the parts drawer as a package with those pins.
//   * When the simulation starts, [flattenCustomIcs] replaces every placed IC
//     by a copy of its inner parts and wires (and, inside, joins the IC pins to
//     its "IC pin" parts), so the engines never need to know about ICs.

import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../voltSim/circuit_model.dart';
import '../voltSim/circuit_serializer.dart';
import '../voltSim/component_palette.dart' show kJunctionComponent;

const String kIcTypePrefix = 'IC: ';
const String kIcPortType = 'IC pin';
const String kIcFileExtension = 'voltic';
const String kIcFormat = 'voltsim-ic';

/// The "IC pin" part: marks where the outside world connects to the IC.
final ComponentDef kIcPortDef = ComponentDef(
  type: kIcPortType,
  size: const Size(2, 2),
  pins: const [Offset(1, 1)],
  defaultRotationQuarterTurns: 0,
);

bool isIcInstance(ComponentDef def) => def.type.startsWith(kIcTypePrefix);

class CustomIcException implements Exception {
  CustomIcException(this.message);
  final String message;
  @override
  String toString() => message;
}

class CustomIc {
  CustomIc({
    required this.name,
    required this.description,
    required this.circuit,
    required this.pinNames,
    required this.pinPortIds,
  });

  final String name;
  final String description;

  /// The circuit, as made by [circuitToJson] (Mixed).
  final Map<String, dynamic> circuit;

  /// Pin names in package order (first half left side, rest right side).
  final List<String> pinNames;

  /// Id of the inner "IC pin" part behind each package pin.
  final List<String> pinPortIds;

  String get type => '$kIcTypePrefix$name';

  late final ComponentDef def = _buildDef();

  CircuitDocument? _doc;
  CircuitDocument get document =>
      _doc ??= decodeCircuit(jsonEncode(circuit), simulator: kSimulatorMixed);

  int get partCount => (circuit['components'] as List).length - pinNames.length;

  ComponentDef _buildDef() {
    final n = pinNames.length;
    final left = (n + 1) ~/ 2;
    final rows = left < 1 ? 1 : left;
    const width = 8.0;
    final height = 2.0 * (rows + 1);
    final pins = <Offset>[
      for (var i = 0; i < n; i++)
        i < left
            ? Offset(0, 2.0 * (i + 1))
            : Offset(width, 2.0 * (i - left + 1)),
    ];
    return ComponentDef(
      type: type,
      size: Size(width, height),
      pins: pins,
      pinNames: pinNames,
      defaultRotationQuarterTurns: 0,
    );
  }

  /// Builds an IC from the circuit on [board]. Throws [CustomIcException]
  /// with a readable message when the circuit cannot become an IC.
  static CustomIc fromBoard(
    String name,
    String description,
    CircuitBoard board,
  ) {
    final clean = name.trim();
    if (clean.isEmpty) throw CustomIcException('Give the IC a name.');
    if (RegExp(r'[\\/:*?"<>|]').hasMatch(clean)) {
      throw CustomIcException('The name cannot contain \\ / : * ? " < > |');
    }
    final ports = board.components.values
        .where((c) => c.def.type == kIcPortType)
        .toList()
      ..sort((a, b) {
        final dy = a.gridPosition.dy.compareTo(b.gridPosition.dy);
        return dy != 0 ? dy : a.gridPosition.dx.compareTo(b.gridPosition.dx);
      });
    if (ports.length < 2) {
      throw CustomIcException(
        'Place at least two "IC pin" parts (they become the IC\'s pins).',
      );
    }
    final names = <String>{};
    for (final p in ports) {
      final l = p.label.trim();
      if (l.isEmpty || !names.add(l)) {
        throw CustomIcException(
          'Every IC pin needs its own name (rename "${p.label}").',
        );
      }
    }
    if (board.components.values.any((c) => c.def.type == '$kIcTypePrefix$clean')) {
      throw CustomIcException('An IC cannot contain a copy of itself.');
    }
    return CustomIc(
      name: clean,
      description: description.trim(),
      circuit: circuitToJson(board, simulator: kSimulatorMixed, includeNotes: false),
      pinNames: [for (final p in ports) p.label.trim()],
      pinPortIds: [for (final p in ports) p.id],
    );
  }

  Map<String, dynamic> toJson() => {
    'format': kIcFormat,
    'version': 1,
    'name': name,
    if (description.isNotEmpty) 'description': description,
    'pins': [
      for (var i = 0; i < pinNames.length; i++)
        {'name': pinNames[i], 'port': pinPortIds[i]},
    ],
    'circuit': circuit,
  };

  String encode() => const JsonEncoder.withIndent('  ').convert(toJson());

  static CustomIc decode(String text) {
    final dynamic root;
    try {
      root = jsonDecode(text.replaceFirst('\uFEFF', '').trim());
    } on FormatException {
      throw CustomIcException('This is not valid JSON.');
    }
    if (root is! Map || root['format'] != kIcFormat) {
      throw CustomIcException('This is not a VoltSim IC file.');
    }
    final name = root['name'];
    final pins = root['pins'];
    final circuit = root['circuit'];
    if (name is! String || name.trim().isEmpty || pins is! List || circuit is! Map) {
      throw CustomIcException('The IC file is incomplete.');
    }
    return CustomIc(
      name: name.trim(),
      description: (root['description'] as String?) ?? '',
      circuit: Map<String, dynamic>.from(circuit),
      pinNames: [for (final p in pins) (p as Map)['name'].toString()],
      pinPortIds: [for (final p in pins) (p as Map)['port'].toString()],
    );
  }
}

/// All ICs the user has (loaded from the ICs folder on desktop).
class CustomIcLibrary extends ChangeNotifier {
  CustomIcLibrary._();
  static final CustomIcLibrary instance = CustomIcLibrary._();

  final Map<String, CustomIc> _byName = {};

  List<CustomIc> get all =>
      _byName.values.toList()..sort((a, b) => a.name.compareTo(b.name));

  CustomIc? byName(String name) => _byName[name];

  ComponentDef? defByType(String type) {
    if (!type.startsWith(kIcTypePrefix)) return null;
    return _byName[type.substring(kIcTypePrefix.length)]?.def;
  }

  void put(CustomIc ic) {
    _byName[ic.name] = ic;
    notifyListeners();
  }

  void putAll(Iterable<CustomIc> ics) {
    for (final ic in ics) {
      _byName[ic.name] = ic;
    }
    notifyListeners();
  }

  void remove(String name) {
    if (_byName.remove(name) != null) notifyListeners();
  }
}

/// Returns [board] itself when it has no ICs, otherwise a copy in which every
/// IC is replaced by its inner parts and wires (recursively).
CircuitBoard flattenCustomIcs(CircuitBoard board) {
  if (!board.components.values.any((c) => isIcInstance(c.def))) return board;
  final lib = CustomIcLibrary.instance;
  final out = CircuitBoard();
  out.components.addAll(board.components);
  out.wires.addAll(board.wires);

  final expanded = <String>{};
  var guard = 0;
  while (guard++ < 12) {
    final instances = [
      for (final c in out.components.values)
        if (isIcInstance(c.def)) c,
    ];
    final pending = [
      for (final c in instances)
        if (!expanded.contains(c.id)) c,
    ];
    if (pending.isEmpty) break;
    for (final inst in pending) {
      expanded.add(inst.id);
      final ic = lib.byName(inst.def.type.substring(kIcTypePrefix.length));
      if (ic == null) continue;
      final CircuitDocument doc;
      try {
        doc = ic.document;
      } catch (_) {
        continue;
      }
      final prefix = '${inst.id}::';
      for (final p in doc.components) {
        if (p.def.type == kIcPortType) {
          out.components['$prefix${p.id}'] = PlacedComponent(
            id: '$prefix${p.id}',
            def: kJunctionComponent,
            gridPosition: Offset.zero,
            rotationQuarterTurns: 0,
            label: '$prefix${p.id}',
          );
        } else {
          out.components['$prefix${p.id}'] = PlacedComponent(
            id: '$prefix${p.id}',
            def: p.def,
            gridPosition: p.gridPosition,
            rotationQuarterTurns: p.rotationQuarterTurns,
            flipped: p.flipped,
            label: '${inst.label}/${p.label}',
            params: Map<String, dynamic>.of(p.params),
          );
        }
      }
      for (final w in doc.wires) {
        out.wires['$prefix${w.id}'] = Wire(
          id: '$prefix${w.id}',
          fromRef: PinRef('$prefix${w.fromRef.componentId}', w.fromRef.pinIndex),
          toRef: PinRef('$prefix${w.toRef.componentId}', w.toRef.pinIndex),
        );
      }
      for (var k = 0; k < ic.pinPortIds.length; k++) {
        out.wires['${prefix}io$k'] = Wire(
          id: '${prefix}io$k',
          fromRef: PinRef(inst.id, k),
          toRef: PinRef('$prefix${ic.pinPortIds[k]}', 0),
        );
      }
    }
  }
  return out;
}
