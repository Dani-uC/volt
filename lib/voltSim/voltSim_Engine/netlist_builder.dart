import '../circuit_model.dart';
import 'circuit_isolate.dart' show ComponentSpec;

/// Result of flattening a CircuitBoard into what LoadCircuitCmd needs.
class Netlist {
  Netlist(this.nodeCount, this.components, this.pinNode, this.errors);

  final int nodeCount;
  final List<ComponentSpec> components;

  /// Node index for every pin on the board (ground pins map to 0).
  /// Used by painters to look up voltages: sim.voltageAtPin(ref).
  final Map<PinRef, int> pinNode;

  /// Human-readable problems that would stop the sim from running
  /// (no ground, floating pins, duplicate labels). Empty == OK to run.
  final List<String> errors;
}

/// Converts your canvas graph (placed components + wires) into the
/// engine's netlist format.
///
/// How node numbering works:
///  - Every pin starts as its own electrical node.
///  - Each Wire merges the two pins it connects into the same node
///    (union-find / disjoint-set).
///  - Any pin touching a Ground component's pin gets forced to node 0.
///  - Remaining node groups are numbered 1..nodeCount in a stable order.
Netlist buildNetlist(CircuitBoard board) {
  final parent = <PinRef, PinRef>{};

  PinRef find(PinRef p) {
    var root = p;
    while (parent[root] != null && parent[root] != root) {
      root = parent[root]!;
    }
    // path compression
    var cur = p;
    while (parent[cur] != null && parent[cur] != root) {
      final next = parent[cur]!;
      parent[cur] = root;
      cur = next;
    }
    return root;
  }

  void union(PinRef a, PinRef b) {
    parent.putIfAbsent(a, () => a);
    parent.putIfAbsent(b, () => b);
    final ra = find(a);
    final rb = find(b);
    if (ra != rb) parent[rb] = ra;
  }

  // Register every pin of every component as its own node initially.
  for (final c in board.components.values) {
    for (var i = 0; i < c.def.pins.length; i++) {
      final ref = PinRef(c.id, i);
      parent.putIfAbsent(ref, () => ref);
    }
  }

  // Merge nodes joined by wires.
  for (final w in board.wires.values) {
    union(w.fromRef, w.toRef);
  }

  // Any ground component's pin(s) force their whole net to node 0.
 PinRef? groundRoot;

for (final c in board.components.values) {
  if (!c.def.isGround) continue;

  final ref = PinRef(c.id, 0);
  final root = find(ref);

  if (groundRoot == null) {
    groundRoot = root;
  } else if (root != groundRoot) {
    parent[root] = groundRoot;
  }
}

  // Assign sequential node numbers to every remaining root (ground's
  // root, if any, is node 0 and excluded from the numbering below).
  final nodeNumber = <PinRef, int>{};
  var next = 1;
  if (groundRoot != null) nodeNumber[find(groundRoot)] = 0;
  for (final ref in parent.keys) {
    final root = find(ref);
    if (nodeNumber.containsKey(root)) continue;
    nodeNumber[root] = next++;
  }

  int nodeOf(PinRef ref) => nodeNumber[find(ref)]!;

  // Build engine specs + the pin -> node lookup for the UI.
  final specs = <ComponentSpec>[];
  final pinNode = <PinRef, int>{};
  for (final c in board.components.values) {
    final nodes = [
      for (var i = 0; i < c.def.pins.length; i++) nodeOf(PinRef(c.id, i)),
    ];
    for (var i = 0; i < nodes.length; i++) {
      pinNode[PinRef(c.id, i)] = nodes[i];
    }
    if (c.def.isGround || c.def.engineType == null) continue;
    specs.add(ComponentSpec(c.def.engineType!, c.label, nodes, c.params));
  }

  // Validation: catch things that would make the MNA matrix singular
  // or make labels collide, before anything reaches the solver.
  final errors = <String>[];

  if (groundRoot == null) {
    errors.add('Add a ground to the circuit.');
  } else if (!specs.any((s) => s.nodes.contains(0))) {
    errors.add('Ground is not connected to any component.');
  }

  final wired = <PinRef>{
    for (final w in board.wires.values) ...[w.fromRef, w.toRef],
  };
  for (final c in board.components.values) {
    if (c.def.isGround) continue;
    for (var i = 0; i < c.def.pins.length; i++) {
      if (!wired.contains(PinRef(c.id, i))) {
        errors.add('${c.label}: pin ${i + 1} is not connected.');
      }
    }
  }

  final seenLabels = <String>{};
  for (final s in specs) {
    if (!seenLabels.add(s.label)) {
      errors.add('Duplicate component label "${s.label}".');
    }
  }

  return Netlist(next - 1, specs, pinNode, errors);
}