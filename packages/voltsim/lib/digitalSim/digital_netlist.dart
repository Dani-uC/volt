import '../voltSim/circuit_model.dart';
import 'engine/digital_build.dart';
import 'engine/digital_parts_info.dart';

/// A named signal (one electrical net) for the logic analyzer.
class DigitalSignal {
  const DigitalSignal(this.net, this.name, {this.isClock = false});

  final int net;

  /// Readable name such as `FF1.Q` (the first output driving the net).
  final String name;
  final bool isClock;
}

/// A board flattened for the digital engine.
class DigitalNetlist {
  DigitalNetlist({
    required this.netCount,
    required this.specs,
    required this.pinNet,
    required this.signals,
    required this.errors,
  });

  final int netCount;
  final List<DigitalSpec> specs;

  /// Net of every connected pin (unconnected pins are absent).
  final Map<PinRef, int> pinNet;
  final List<DigitalSignal> signals;
  final List<String> errors;
}

/// Flattens a canvas board into nets and part specs. Pins joined by wires
/// become one net (digital wires are ideal); pins with no wire are left
/// unconnected (-1) rather than becoming single-pin nets.
DigitalNetlist buildDigitalNetlist(CircuitBoard board) {
  final errors = <String>[];
  final parent = <PinRef, PinRef>{};

  PinRef find(PinRef pin) {
    var root = pin;
    while (parent[root] != root) {
      root = parent[root]!;
    }
    var cur = pin;
    while (parent[cur] != root) {
      final next = parent[cur]!;
      parent[cur] = root;
      cur = next;
    }
    return root;
  }

  bool validPin(PinRef r) {
    final c = board.components[r.componentId];
    return c != null && r.pinIndex >= 0 && r.pinIndex < c.def.pins.length;
  }

  final components = <PlacedComponent>[];
  final seenLabels = <String>{};
  for (final c in board.components.values) {
    if (c.def.isJunction) {
      // A wire junction only joins wires; it is not a part.
      parent[PinRef(c.id, 0)] = PinRef(c.id, 0);
      continue;
    }
    final type = c.def.engineType;
    if (type == null || !kDigitalPartByEngineType.containsKey(type)) {
      errors.add(
        '${c.label}: "${c.def.type}" is not a digital part and cannot be '
        'simulated here.',
      );
      continue;
    }
    if (c.label.trim().isEmpty) {
      errors.add('Components must have a non-empty label.');
    } else if (c.label != c.label.trim()) {
      errors.add('${c.label}: remove leading or trailing label spaces.');
    }
    if (!seenLabels.add(c.label)) {
      errors.add('Duplicate component label "${c.label}".');
    }
    components.add(c);
    for (var i = 0; i < c.def.pins.length; i++) {
      final ref = PinRef(c.id, i);
      parent[ref] = ref;
    }
  }

  final wired = <PinRef>{};
  for (final w in board.wires.values) {
    if (!validPin(w.fromRef) || !validPin(w.toRef)) {
      errors.add('Wire ${w.id} references an unknown pin.');
      continue;
    }
    if (!parent.containsKey(w.fromRef) || !parent.containsKey(w.toRef)) {
      continue; // wire to a component that already reported an error
    }
    if (w.fromRef == w.toRef) {
      errors.add('Wire ${w.id} connects a pin to itself.');
      continue;
    }
    wired
      ..add(w.fromRef)
      ..add(w.toRef);
    final a = find(w.fromRef), b = find(w.toRef);
    if (a != b) parent[b] = a;
  }

  // Number the nets that contain at least one wired pin.
  final netOfRoot = <PinRef, int>{};
  final pinNet = <PinRef, int>{};
  for (final c in components) {
    for (var i = 0; i < c.def.pins.length; i++) {
      final ref = PinRef(c.id, i);
      if (!wired.contains(ref)) continue;
      final root = find(ref);
      pinNet[ref] = netOfRoot.putIfAbsent(root, () => netOfRoot.length);
    }
  }

  final specs = <DigitalSpec>[];
  for (final c in components) {
    specs.add(
      DigitalSpec(c.def.engineType!, c.label, [
        for (var i = 0; i < c.def.pins.length; i++)
          pinNet[PinRef(c.id, i)] ?? -1,
      ], Map<String, dynamic>.of(c.params)),
    );
  }

  final signals = nameDigitalSignals(components, pinNet, netOfRoot.length);

  return DigitalNetlist(
    netCount: netOfRoot.length,
    specs: specs,
    pinNet: pinNet,
    signals: signals,
    errors: errors,
  );
}

/// The part table row that matches this placed component's pin layout
/// (gates exist in 2-, 3- and 4-input variants under one engine type).
DigitalPartInfo _infoFor(PlacedComponent c) {
  for (final p in kDigitalParts) {
    if (p.type == c.def.type) return p;
  }
  return kDigitalPartByEngineType[c.def.engineType!]!;
}

/// Pin names of [c] in pin order (e.g. `[D, CLK, PRE, CLR, Q, QN]`).
List<String> digitalPinNames(PlacedComponent c) => _infoFor(c).pinNames;

int _outputCountFor(PlacedComponent c, DigitalPartInfo _) =>
    _infoFor(c).outputs.length;


/// Indexes of the pins of [c] that are outputs (they come last).
List<int> digitalOutputPins(PlacedComponent c) {
  final outs = _outputCountFor(c, _infoFor(c));
  final n = c.def.pins.length;
  return [for (var i = n - outs; i < n; i++) i];
}

/// Names every net after the first output pin that drives it (else its first
/// pin), so the analyzer shows "FF1.Q" rather than "net 7".
List<DigitalSignal> nameDigitalSignals(
  List<PlacedComponent> components,
  Map<PinRef, int> pinNet,
  int netCount,
) {
  final names = <int, String>{};
  final clockNets = <int>{};
  final drivenBy = <int, String>{};
  for (final c in components) {
    final info = kDigitalPartByEngineType[c.def.engineType!]!;
    // Gates share one engine type across variants; use this part's own pins.
    final pinNames = digitalPinNames(c);
    for (var i = 0; i < c.def.pins.length; i++) {
      final net = pinNet[PinRef(c.id, i)];
      if (net == null) continue;
      final isOut = i >= c.def.pins.length - _outputCountFor(c, info);
      final name = '${c.label}.${pinNames[i]}';
      if (isOut && !drivenBy.containsKey(net)) {
        drivenBy[net] = name;
        if (c.def.engineType == 'dgClock') clockNets.add(net);
      }
      names.putIfAbsent(net, () => name);
    }
  }
  return [
    for (var n = 0; n < netCount; n++)
      DigitalSignal(
        n,
        drivenBy[n] ?? names[n] ?? 'net$n',
        isClock: clockNets.contains(n),
      ),
  ];
}
