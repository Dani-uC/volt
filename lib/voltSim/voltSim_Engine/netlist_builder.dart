import '../component_limits.dart';
import '../circuit_model.dart';
import 'circuit_isolate.dart' show ComponentSpec;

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
  });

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

  final nodeNumber = <PinRef, int>{};
  var next = 1;
  if (groundRoot != null) nodeNumber[find(groundRoot)] = 0;
  for (final ref in parent.keys) {
    final root = find(ref);
    if (nodeNumber.containsKey(root)) continue;
    nodeNumber[root] = next++;
  }

  int nodeOf(PinRef ref) => nodeNumber[find(ref)]!;

  final specs = <ComponentSpec>[];
  final pinNode = <PinRef, int>{};
  for (final component in board.components.values) {
    final nodes = [
      for (var index = 0; index < component.def.pins.length; index++)
        nodeOf(PinRef(component.id, index)),
    ];
    for (var index = 0; index < nodes.length; index++) {
      pinNode[PinRef(component.id, index)] = nodes[index];
    }
    if (component.def.isGround || component.def.engineType == null) continue;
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

  if (groundRoot == null) {
    errors.add('Add a ground to the circuit.');
  } else if (!specs.any((spec) => spec.nodes.contains(0))) {
    errors.add('Ground is not connected to any component.');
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
    if (component.def.isGround) continue;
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

  return Netlist(
    next - 1,
    specs,
    pinNode,
    errors,
    wireLabelById: wireLabelById,
    monitorNodeIds: monitorNodeIds,
    monitorNetPins: monitorNetPins,
  );
}
