import 'circuit_model.dart';
import 'voltSim_Engine/circuit_isolate.dart' show ComponentSpec;

/// Result of flattening a CircuitBoard into what LoadCircuitCmd needs.
class Netlist {
  Netlist(this.nodeCount, this.components);
  final int nodeCount;
  final List<ComponentSpec> components;
}

/// Converts your canvas graph (placed components + wires) into the
/// engine's netlist format. This is the missing link between the UI
/// model (circuit_model.dart) and circuit_isolate.dart's
/// CircuitEngineHandle.loadCircuit().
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
    if (c.def.isGround) {
      final ref = PinRef(c.id, 0);
      groundRoot = groundRoot ?? find(ref);
      if (parent[find(ref)] != groundRoot) {
        parent[find(ref)] = groundRoot;
      }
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

  final specs = <ComponentSpec>[];
  for (final c in board.components.values) {
    if (c.def.isGround || c.def.engineType == null) continue;
    final nodes = [
      for (var i = 0; i < c.def.pins.length; i++) nodeOf(PinRef(c.id, i)),
    ];
    specs.add(ComponentSpec(c.def.engineType!, c.label, nodes, c.params));
  }

  return Netlist(next - 1, specs);
}
