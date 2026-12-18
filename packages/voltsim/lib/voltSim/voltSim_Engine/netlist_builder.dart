import '../component_limits.dart';
import '../circuit_model.dart';
import 'circuit_isolate.dart' show ComponentSpec;
import '../../digitalSim/digital_netlist.dart'
    show DigitalSignal, digitalOutputPins, nameDigitalSignals;
import '../../digitalSim/engine/digital_build.dart' show DigitalSpec;
import '../../digitalSim/engine/digital_parts_info.dart'
    show kDigitalPartByEngineType;
import 'mixed_signal.dart';

/// Result of flattening a CircuitBoard into what LoadCircuitCmd needs.
class Netlist {
  Netlist(
    this.nodeCount,
    this.components,
    this.pinNode,
    this.errors, {
    this.wireLabelById = const {},
    this.monitorNodeIds = const [],
    this.monitorNetPins = const {},
    this.mixed,
    this.digitalSignals = const [],
    this.digitalPinNet = const {},
    this.analogPartCount = 0,
  });

  /// Digital parts and the bridges that join them to the analog side; null
  /// when the board has no digital parts.
  final MixedSetup? mixed;

  /// Named digital nets, for the logic analyzer.
  final List<DigitalSignal> digitalSignals;

  /// Digital net of every wired digital pin.
  final Map<PinRef, int> digitalPinNet;

  /// Number of analog parts (wires and grounds not counted). Zero means a
  /// purely digital board that the digital engine can run on its own.
  final int analogPartCount;

  final int nodeCount;
  final List<ComponentSpec> components;
  final Map<PinRef, int> pinNode;
  final List<String> errors;
  final Map<String, String> wireLabelById;

  /// Raw solver node IDs representing user-visible electrical junctions.
  /// Pins joined by canvas wires are collapsed to one monitor entry even
  /// though each physical wire remains a 1 mOhm branch in the solver.
  final List<int> monitorNodeIds;

  /// For each entry of [monitorNodeIds], the component pins that belong to
  /// that electrical net (wire endpoints are NOT listed: a net is described
  /// purely by the component terminals it joins).
  final Map<int, List<PinRef>> monitorNetPins;
}

/// Converts the canvas graph into engine nodes and component specifications.
/// Invalid wire references are reported and excluded rather than creating
/// phantom electrical nodes in the generated netlist.
Netlist buildNetlist(CircuitBoard board) {
  final errors = <String>[];
  final parent = <PinRef, PinRef>{};

  bool isValidPin(PinRef ref) {
    final component = board.components[ref.componentId];
    return component != null &&
        ref.pinIndex >= 0 &&
        ref.pinIndex < component.def.pins.length;
  }

  String describePin(PinRef ref) => '${ref.componentId}.pin${ref.pinIndex + 1}';

  PinRef find(PinRef pin) {
    var root = pin;
    while (parent[root] != null && parent[root] != root) {
      root = parent[root]!;
    }
    var current = pin;
    while (parent[current] != null && parent[current] != root) {
      final next = parent[current]!;
      parent[current] = root;
      current = next;
    }
    return root;
  }

  // Register only actual component pins.
  for (final component in board.components.values) {
    if (component.def.pins.isEmpty) {
      errors.add('${component.label}: component has no electrical pins.');
    }
    for (var index = 0; index < component.def.pins.length; index++) {
      final ref = PinRef(component.id, index);
      parent[ref] = ref;
    }
    if (component.def.isGround && component.def.pins.length != 1) {
      errors.add('${component.label}: ground must have exactly one pin.');
    }
    if (!component.def.isGround && component.def.engineType != null) {
      if (component.label.trim().isEmpty) {
        errors.add('Engine components must have a non-empty label.');
      } else if (component.label != component.label.trim()) {
        errors.add(
          '${component.label}: remove leading or trailing label spaces.',
        );
      }
    }
  }

  // Validate before unioning. Invalid references must not become phantom pins.
  final validWires = <Wire>[];
  for (final wire in board.wires.values) {
    final fromValid = isValidPin(wire.fromRef);
    final toValid = isValidPin(wire.toRef);
    if (!fromValid || !toValid) {
      final fromDescription = fromValid
          ? describePin(wire.fromRef)
          : 'invalid ${describePin(wire.fromRef)}';
      final toDescription = toValid
          ? describePin(wire.toRef)
          : 'invalid ${describePin(wire.toRef)}';
      errors.add(
        'Wire ${wire.id} references an unknown pin '
        '($fromDescription to $toDescription).',
      );
      continue;
    }
    if (wire.fromRef == wire.toRef) {
      errors.add('Wire ${wire.id} connects a pin to itself.');
      continue;
    }
    validWires.add(wire);
  }

  // Merge every ground pin into one common reference node.
  PinRef? groundRoot;
  for (final component in board.components.values) {
    if (!component.def.isGround || component.def.pins.isEmpty) continue;
    final root = find(PinRef(component.id, 0));
    if (groundRoot == null) {
      groundRoot = root;
    } else {
      final currentGroundRoot = find(groundRoot);
      final otherRoot = find(root);
      if (currentGroundRoot != otherRoot) parent[otherRoot] = currentGroundRoot;
      groundRoot = currentGroundRoot;
    }
  }

  // Electrical nets (wires joined, grounds joined). Used only to tell which
  // nets are purely digital: those get no analog node at all.
  bool isDigitalPart(PlacedComponent c) =>
      c.def.engineType != null &&
      kDigitalPartByEngineType.containsKey(c.def.engineType);
  final elec = <PinRef, PinRef>{for (final ref in parent.keys) ref: ref};
  PinRef efind(PinRef pin) {
    var root = pin;
    while (elec[root] != root) {
      root = elec[root]!;
    }
    var current = pin;
    while (elec[current] != root) {
      final nxt = elec[current]!;
      elec[current] = root;
      current = nxt;
    }
    return root;
  }

  void eunion(PinRef a, PinRef b) {
    final ra = efind(a), rb = efind(b);
    if (ra != rb) elec[rb] = ra;
  }

  for (final wire in validWires) {
    eunion(wire.fromRef, wire.toRef);
  }
  PinRef? firstGroundPin;
  for (final c in board.components.values.where((c) => c.def.isGround)) {
    if (c.def.pins.isEmpty) continue;
    final g = PinRef(c.id, 0);
    if (firstGroundPin == null) {
      firstGroundPin = g;
    } else {
      eunion(firstGroundPin, g);
    }
  }
  final netHasDigital = <PinRef>{};
  final netHasAnalog = <PinRef>{};
  for (final c in board.components.values) {
    final digital = isDigitalPart(c);
    final analog = !digital && (c.def.isGround || c.def.engineType != null);
    for (var i = 0; i < c.def.pins.length; i++) {
      final root = efind(PinRef(c.id, i));
      if (digital) netHasDigital.add(root);
      if (analog) netHasAnalog.add(root);
    }
  }
  bool digitalOnly(PinRef ref) {
    final root = efind(ref);
    return netHasDigital.contains(root) && !netHasAnalog.contains(root);
  }

  final nodeNumber = <PinRef, int>{};
  var next = 1;
  if (groundRoot != null) nodeNumber[find(groundRoot)] = 0;
  for (final ref in parent.keys) {
    if (digitalOnly(ref)) continue;
    final root = find(ref);
    if (nodeNumber.containsKey(root)) continue;
    nodeNumber[root] = next++;
  }

  int nodeOf(PinRef ref) => nodeNumber[find(ref)]!;

  final specs = <ComponentSpec>[];
  final pinNode = <PinRef, int>{};
  final digitalParts = <PlacedComponent>[];
  var analogPartCount = 0;
  for (final component in board.components.values) {
    final nodes = [
      for (var index = 0; index < component.def.pins.length; index++)
        digitalOnly(PinRef(component.id, index))
            ? -1
            : nodeOf(PinRef(component.id, index)),
    ];
    for (var index = 0; index < nodes.length; index++) {
      if (nodes[index] >= 0) {
        pinNode[PinRef(component.id, index)] = nodes[index];
      }
    }
    if (isDigitalPart(component)) {
      digitalParts.add(component);
      continue;
    }
    if (component.def.isGround || component.def.engineType == null) continue;
    analogPartCount++;
    // A destroyed part (see component_limits.dart) is an open circuit.
    final destroyed = isBlown(component) && canBlow(component.def.engineType);
    specs.add(
      ComponentSpec(
        destroyed ? 'resistor' : component.def.engineType!,
        component.label,
        nodes,
        destroyed
            ? const <String, dynamic>{'ohms': 1e9}
            : {
                for (final e in component.params.entries)
                  if (!kLimitParamKeys.contains(e.key)) e.key: e.value,
              },
      ),
    );
  }

  // Every canvas wire is represented by a small, explicit resistor so
  // the engine can report its individual branch current. The 1 mOhm value
  // is intentionally small but non-zero; wire endpoints are therefore not
  // unioned into one ideal node.
  final wireLabelById = <String, String>{};
  final usedLabels = <String>{for (final spec in specs) spec.label};
  for (final wire in validWires) {
    if (digitalOnly(wire.fromRef)) continue; // purely digital wire
    var label = '__WIRE_${wire.id}';
    var suffix = 2;
    while (!usedLabels.add(label)) {
      label = '__WIRE_${wire.id}_$suffix';
      suffix++;
    }
    wireLabelById[wire.id] = label;
    specs.add(
      ComponentSpec(
        'resistor',
        label,
        [nodeOf(wire.fromRef), nodeOf(wire.toRef)],
        const {'ohms': 0.001},
      ),
    );
  }

  if (analogPartCount > 0) {
    if (groundRoot == null) {
      errors.add('Add a ground to the circuit.');
    } else if (!specs.any((spec) => spec.nodes.contains(0))) {
      errors.add('Ground is not connected to any component.');
    }
  }

  // Build a separate, ideal-connectivity view for the monitor. The solver
  // keeps wire endpoints separate so it can calculate the 1 mOhm wire drop
  // and current, but the monitor should show one logical node per connected
  // wire junction rather than exposing every internal wire endpoint.
  final displayParent = <PinRef, PinRef>{
    for (final ref in parent.keys) ref: ref,
  };

  PinRef displayFind(PinRef pin) {
    var root = pin;
    while (displayParent[root] != root) {
      root = displayParent[root]!;
    }
    var current = pin;
    while (displayParent[current] != root) {
      final next = displayParent[current]!;
      displayParent[current] = root;
      current = next;
    }
    return root;
  }

  void displayUnion(PinRef a, PinRef b) {
    final rootA = displayFind(a);
    final rootB = displayFind(b);
    if (rootA != rootB) displayParent[rootB] = rootA;
  }

  for (final wire in validWires) {
    displayUnion(wire.fromRef, wire.toRef);
  }

  PinRef? firstDisplayGround;
  for (final component in board.components.values.where(
    (c) => c.def.isGround,
  )) {
    if (component.def.pins.isEmpty) continue;
    final groundPin = PinRef(component.id, 0);
    if (firstDisplayGround == null) {
      firstDisplayGround = groundPin;
    } else {
      displayUnion(firstDisplayGround, groundPin);
    }
  }

  final displayGroups = <PinRef, List<PinRef>>{};
  for (final ref in displayParent.keys) {
    displayGroups.putIfAbsent(displayFind(ref), () => <PinRef>[]).add(ref);
  }

  final monitorNodeIds = <int>[];
  final monitorNetPins = <int, List<PinRef>>{};
  final seenMonitorNodes = <int>{};
  for (final group in displayGroups.values) {
    final containsGround = group.any(
      (ref) => board.components[ref.componentId]?.def.isGround == true,
    );
    if (containsGround) continue;

    final representative = group.first;
    final node = pinNode[representative];
    if (node != null && node > 0 && seenMonitorNodes.add(node)) {
      monitorNodeIds.add(node);
      monitorNetPins[node] = List<PinRef>.unmodifiable(group);
    }
  }

  final wiredPins = <PinRef>{
    for (final wire in validWires) ...[wire.fromRef, wire.toRef],
  };
  // Throw terminals of SPDT / DPDT switches may legitimately be left
  // unwired (the switch then behaves as an on/off or break-before-make
  // contact); the engine connects every throw through a finite resistance,
  // so a floating throw never makes the matrix singular.
  bool isOptionalPin(PlacedComponent component, int index) {
    switch (component.def.engineType) {
      case 'spdtSwitch':
        return index == 1 || index == 2;
      case 'dpdtSwitch':
        return index == 1 || index == 2 || index == 4 || index == 5;
      default:
        return false;
    }
  }

  for (final component in board.components.values) {
    if (component.def.isGround || isDigitalPart(component)) continue;
    for (var index = 0; index < component.def.pins.length; index++) {
      if (isOptionalPin(component, index)) continue;
      if (!wiredPins.contains(PinRef(component.id, index))) {
        errors.add('${component.label}: pin ${index + 1} is not connected.');
      }
    }
  }

  final seenLabels = <String>{};
  for (final spec in specs) {
    if (!seenLabels.add(spec.label)) {
      errors.add('Duplicate component label "${spec.label}".');
    }
  }
  for (final part in digitalParts) {
    if (!seenLabels.add(part.label)) {
      errors.add('Duplicate component label "${part.label}".');
    }
  }

  // Digital half: number the digital nets, then add one bridge per net that
  // also touches analog pins.
  MixedSetup? mixed;
  var digitalSignals = const <DigitalSignal>[];
  final digitalPinNet = <PinRef, int>{};
  if (digitalParts.isNotEmpty) {
    final netOfRoot = <PinRef, int>{};
    for (final part in digitalParts) {
      for (var i = 0; i < part.def.pins.length; i++) {
        final ref = PinRef(part.id, i);
        if (!wiredPins.contains(ref)) continue;
        digitalPinNet[ref] = netOfRoot.putIfAbsent(
          efind(ref),
          () => netOfRoot.length,
        );
      }
    }
    final bridgeNode = <int, int>{};
    final drivenNets = <int>{};
    for (final part in digitalParts) {
      final outputs = digitalOutputPins(part);
      for (var i = 0; i < part.def.pins.length; i++) {
        final ref = PinRef(part.id, i);
        final net = digitalPinNet[ref];
        final node = pinNode[ref];
        if (net == null || node == null) continue; // not wired / digital-only
        bridgeNode.putIfAbsent(net, () => node);
        if (outputs.contains(i)) drivenNets.add(net);
      }
    }
    mixed = MixedSetup(
      digitalNetCount: netOfRoot.length,
      digital: [
        for (final part in digitalParts)
          DigitalSpec(part.def.engineType!, part.label, [
            for (var i = 0; i < part.def.pins.length; i++)
              digitalPinNet[PinRef(part.id, i)] ?? -1,
          ], Map<String, dynamic>.of(part.params)),
      ],
      bridges: [
        for (final entry in bridgeNode.entries)
          BridgeSpec(
            node: entry.value,
            digitalNet: entry.key,
            drives: drivenNets.contains(entry.key),
          ),
      ],
    );
    digitalSignals = nameDigitalSignals(
      digitalParts,
      digitalPinNet,
      netOfRoot.length,
    );
  }

  return Netlist(
    next - 1,
    specs,
    pinNode,
    errors,
    wireLabelById: wireLabelById,
    monitorNodeIds: monitorNodeIds,
    monitorNetPins: monitorNetPins,
    mixed: mixed,
    digitalSignals: digitalSignals,
    digitalPinNet: digitalPinNet,
    analogPartCount: analogPartCount,
  );
}
