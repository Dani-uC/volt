import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import 'circuit_model.dart';
import 'voltSim_Engine/sim_controller.dart';

// ====================================================================
// WIRE PAINTER
//
// Orthogonal wire router + voltage coloring.
//
//  - Every pin gets an outward EXIT DIRECTION (derived from where it
//    sits relative to its component's center), and every wire starts
//    and ends with a one-cell stub in that direction.
//  - A wire's own components are solid obstacles (body only), so wires
//    can never cut through the parts they connect.
//  - Obstacle footprints are rotation-aware.
//  - Candidate routes (straight / L / Z) are scored by turn count,
//    then length, then symmetry; A* (binary heap) is the fallback.
// ====================================================================

class WirePainter extends CustomPainter {
  WirePainter({
    required this.board,
    required this.cellSize,
    this.sim,
    this.routeCache,
  }) : super(repaint: sim);

  final CircuitBoard board;
  final double cellSize;
  final SimController? sim;

  /// Owned by the canvas; cleared whenever the board changes.
  final Map<Object, Path>? routeCache;

  static const _idle = Color(0xFF5B93FF);
  static const _zero = Color(0xFF4A5A70);
  static const _positive = Color(0xFFFF7A3D);
  static const _negative = Color(0xFF35C7FF);

  static const _turnPenalty = 8.0;
  static const _maxIterations = 30000;
  static const _searchPadding = 5;

  // Direction indices: 0 right, 1 left, 2 down, 3 up. d ^ 1 is the opposite.
  static const _dx = [1, -1, 0, 0];
  static const _dy = [0, 0, 1, -1];

  // ---------------------------------------------------------------
  // COLOR
  // ---------------------------------------------------------------

  Color _colorForVoltage(double v, double vMax) {
    if (vMax < 1e-9) return _zero;
    final t = (v / vMax).clamp(-1.0, 1.0).toDouble();
    if (t.abs() < 1e-3) return _zero;
    final k = math.max(t.abs(), 0.15); // small voltages stay visibly tinted
    return Color.lerp(_zero, t > 0 ? _positive : _negative, k)!;
  }

  // ---------------------------------------------------------------
  // PAINT
  // ---------------------------------------------------------------

  @override
  void paint(Canvas canvas, Size size) {
    final snap = sim?.snapshot;

    var vMax = 0.0;
    if (snap != null) {
      for (final v in snap.nodeVoltages) {
        if (v.abs() > vMax) vMax = v.abs();
      }
    }

    final wirePaint = Paint()
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    _Obstacles? obstacles; // built lazily, at most once per paint

    for (final entry in board.wires.entries) {
      final wire = entry.value;

      var path = routeCache?[entry.key];
      if (path == null) {
        obstacles ??= _Obstacles.build(board);
        path = _routeWire(wire.fromRef, wire.toRef, obstacles);
        routeCache?[entry.key] = path;
      }

      if (snap == null) {
        wirePaint.color = _idle;
      } else {
        final v = sim!.voltageAtPin(wire.fromRef);
        wirePaint.color = v == null ? _idle : _colorForVoltage(v, vMax);
      }

      canvas.drawPath(path, wirePaint);
    }
  }

  // ==============================================================
  // ROUTE ONE WIRE
  // ==============================================================

  Path _routeWire(PinRef from, PinRef to, _Obstacles obs) {
    final aPos = board.pinWorldPosition(from);
    final bPos = board.pinWorldPosition(to);
    final aNode = _nodeOf(aPos);
    final bNode = _nodeOf(bPos);

    if (aNode == bNode) return _toPath([aNode, bNode], aPos, bPos);

    final aDir = _exitDirection(from, aPos);
    final bDir = _exitDirection(to, bPos);
    final aStub = _GridNode(aNode.x + _dx[aDir], aNode.y + _dy[aDir]);
    final bStub = _GridNode(bNode.x + _dx[bDir], bNode.y + _dy[bDir]);

    bool blocked(int x, int y) =>
        obs.blocked(x, y, from.componentId, to.componentId);

    // ------------------------------------------------------------
    // Cheap candidates between the two stubs
    // ------------------------------------------------------------
    final candidates = <List<_GridNode>>[];

    void tryCandidate(List<_GridNode> pts) {
      if (_polylineClear(pts, blocked, aStub, bStub)) candidates.add(pts);
    }

    final mx = (aStub.x + bStub.x) ~/ 2;
    final my = (aStub.y + bStub.y) ~/ 2;

    tryCandidate([aStub, bStub]); // straight (only valid if aligned)
    tryCandidate([aStub, _GridNode(bStub.x, aStub.y), bStub]); // L, H first
    tryCandidate([aStub, _GridNode(aStub.x, bStub.y), bStub]); // L, V first
    tryCandidate([
      aStub,
      _GridNode(mx, aStub.y),
      _GridNode(mx, bStub.y),
      bStub,
    ]); // Z, vertical in the middle column
    tryCandidate([
      aStub,
      _GridNode(aStub.x, my),
      _GridNode(bStub.x, my),
      bStub,
    ]); // Z, horizontal in the middle row

    List<_GridNode>? best;
    var bestScore = double.infinity;
    for (final core in candidates) {
      final full = _simplify([aNode, aStub, ...core, bStub, bNode]);
      final s = _score(full);
      if (s < bestScore) {
        bestScore = s;
        best = full;
      }
    }
    if (best != null) return _toPath(best, aPos, bPos);

    // ------------------------------------------------------------
    // A* around obstacles
    // ------------------------------------------------------------
    final route = _aStar(aStub, aDir, bStub, bDir ^ 1, blocked, obs);
    if (route != null) {
      return _toPath(
        _simplify([aNode, aStub, ...route, bStub, bNode]),
        aPos,
        bPos,
      );
    }

    // ------------------------------------------------------------
    // No route found: draw a plain L so the connection is still
    // visible (it may cross parts). Hook a debug warning in here.
    // ------------------------------------------------------------
    return _toPath(
      _simplify([aNode, aStub, _GridNode(bStub.x, aStub.y), bStub, bNode]),
      aPos,
      bPos,
    );
  }

  // ==============================================================
  // PIN HELPERS
  // ==============================================================

  _GridNode _nodeOf(Offset p) => _GridNode(p.dx.round(), p.dy.round());

  /// Outward direction of a pin: the axis along which it is farthest from
  /// its component's center. The center is rotation-invariant (the canvas
  /// rotates each part about its center), so this works for any rotation
  /// as long as pinWorldPosition is rotation-aware.
  int _exitDirection(PinRef ref, Offset pinPos) {
    final c = board.components[ref.componentId];
    if (c == null) return 0;
    final cx = c.gridPosition.dx + c.def.size.width / 2;
    final cy = c.gridPosition.dy + c.def.size.height / 2;
    final dx = pinPos.dx - cx;
    final dy = pinPos.dy - cy;
    if (dx.abs() >= dy.abs()) return dx >= 0 ? 0 : 1;
    return dy >= 0 ? 2 : 3;
  }

  // ==============================================================
  // SEGMENT / POLYLINE CHECKS
  // ==============================================================

  bool _polylineClear(
    List<_GridNode> pts,
    bool Function(int, int) blocked,
    _GridNode exemptA,
    _GridNode exemptB,
  ) {
    for (var i = 0; i < pts.length - 1; i++) {
      if (!_segmentClear(pts[i], pts[i + 1], blocked, exemptA, exemptB)) {
        return false;
      }
    }
    return true;
  }

  bool _segmentClear(
    _GridNode a,
    _GridNode b,
    bool Function(int, int) blocked,
    _GridNode exemptA,
    _GridNode exemptB,
  ) {
    if (a.x != b.x && a.y != b.y) return false; // must be axis-aligned

    final x0 = math.min(a.x, b.x);
    final x1 = math.max(a.x, b.x);
    final y0 = math.min(a.y, b.y);
    final y1 = math.max(a.y, b.y);

    for (var x = x0; x <= x1; x++) {
      for (var y = y0; y <= y1; y++) {
        final n = _GridNode(x, y);
        if (n == exemptA || n == exemptB) continue; // the stubs themselves
        if (blocked(x, y)) return false;
      }
    }
    return true;
  }

  // ==============================================================
  // SCORING + SIMPLIFICATION
  // ==============================================================

  /// Lower is better: turns dominate, then length, then a tiny preference
  /// for balanced first/last segments (centers Z-routes between parts).
  double _score(List<_GridNode> pts) {
    if (pts.length < 2) return 0;
    var length = 0;
    for (var i = 0; i < pts.length - 1; i++) {
      length += _manhattan(pts[i], pts[i + 1]);
    }
    final turns = pts.length - 2;
    final first = _manhattan(pts[0], pts[1]);
    final last = _manhattan(pts[pts.length - 2], pts.last);
    return turns * 1000.0 + length + 0.01 * (first - last).abs();
  }

  /// Drops duplicate points and points in the middle of straight runs.
  List<_GridNode> _simplify(List<_GridNode> pts) {
    final dedup = <_GridNode>[];
    for (final p in pts) {
      if (dedup.isEmpty || dedup.last != p) dedup.add(p);
    }
    if (dedup.length <= 2) return dedup;

    final out = <_GridNode>[dedup.first];
    for (var i = 1; i < dedup.length - 1; i++) {
      final prev = out.last;
      final cur = dedup[i];
      final next = dedup[i + 1];
      final collinear = (prev.x == cur.x && cur.x == next.x) ||
          (prev.y == cur.y && cur.y == next.y);
      if (!collinear) out.add(cur);
    }
    out.add(dedup.last);
    return out;
  }

  int _manhattan(_GridNode a, _GridNode b) =>
      (a.x - b.x).abs() + (a.y - b.y).abs();

  // ==============================================================
  // A*  (binary heap, turn penalty, stale-entry skipping)
  // ==============================================================

  List<_GridNode>? _aStar(
    _GridNode start,
    int startDir, // direction of travel leaving the start stub
    _GridNode goal,
    int goalDir, // direction of travel that enters the goal stub "cleanly"
    bool Function(int, int) blocked,
    _Obstacles obs,
  ) {
    if (start == goal) return [start];

    final minX = math.min(math.min(start.x, goal.x), obs.minX) - _searchPadding;
    final maxX = math.max(math.max(start.x, goal.x), obs.maxX) + _searchPadding;
    final minY = math.min(math.min(start.y, goal.y), obs.minY) - _searchPadding;
    final maxY = math.max(math.max(start.y, goal.y), obs.maxY) + _searchPadding;

    final startKey = _RouteKey(start.x, start.y, startDir);
    final bestCost = <_RouteKey, double>{startKey: 0};
    final cameFrom = <_RouteKey, _RouteKey>{};

    final open = _Heap()
      ..add(_RouteState(startKey, 0, _manhattan(start, goal).toDouble()));

    var iterations = 0;
    while (!open.isEmpty && iterations < _maxIterations) {
      iterations++;

      final current = open.removeFirst();
      final key = current.key;

      // Stale entry: a cheaper path to this state was already found.
      if (current.cost > (bestCost[key] ?? double.infinity)) continue;

      if (key.x == goal.x && key.y == goal.y) {
        return _reconstruct(cameFrom, key);
      }

      for (var d = 0; d < 4; d++) {
        if (d == (key.dir ^ 1)) continue; // never reverse

        final nx = key.x + _dx[d];
        final ny = key.y + _dy[d];

        if (nx < minX || nx > maxX || ny < minY || ny > maxY) continue;

        final isGoal = nx == goal.x && ny == goal.y;
        if (!isGoal && blocked(nx, ny)) continue;

        var step = 1.0;
        if (d != key.dir) step += _turnPenalty;
        // Entering the goal stub in the wrong direction forces one more
        // turn onto the final stub-to-pin segment.
        if (isGoal && d != goalDir) step += _turnPenalty;

        final nextKey = _RouteKey(nx, ny, d);
        final newCost = current.cost + step;
        if (newCost < (bestCost[nextKey] ?? double.infinity)) {
          bestCost[nextKey] = newCost;
          cameFrom[nextKey] = key;
          final h = (nx - goal.x).abs() + (ny - goal.y).abs();
          open.add(_RouteState(nextKey, newCost, newCost + h));
        }
      }
    }
    return null;
  }

  List<_GridNode> _reconstruct(
    Map<_RouteKey, _RouteKey> cameFrom,
    _RouteKey end,
  ) {
    final out = <_GridNode>[_GridNode(end.x, end.y)];
    var cur = end;
    while (cameFrom.containsKey(cur)) {
      cur = cameFrom[cur]!;
      out.add(_GridNode(cur.x, cur.y));
    }
    return out.reversed.toList();
  }

  // ==============================================================
  // GRID NODES -> FLUTTER PATH
  // ==============================================================

  /// The first and last points use the EXACT pin positions, so a wire
  /// always touches its pin dot even when a part is off-grid.
  Path _toPath(List<_GridNode> nodes, Offset aPos, Offset bPos) {
    final pts = <Offset>[
      for (final n in nodes) Offset(n.x * cellSize, n.y * cellSize),
    ];
    if (pts.length < 2) {
      pts
        ..clear()
        ..add(aPos * cellSize)
        ..add(bPos * cellSize);
    } else {
      pts[0] = aPos * cellSize;
      pts[pts.length - 1] = bPos * cellSize;
    }

    final path = Path()..moveTo(pts.first.dx, pts.first.dy);
    for (var i = 1; i < pts.length; i++) {
      path.lineTo(pts[i].dx, pts[i].dy);
    }
    return path;
  }

  @override
  bool shouldRepaint(covariant WirePainter oldDelegate) => true;
}

// ==================================================================
// OBSTACLES  (built once per paint pass, shared by all wires)
// ==================================================================

class _Occupant {
  const _Occupant(this.id, this.isBody);
  final String id;
  final bool isBody; // false = clearance halo only
}

class _Obstacles {
  _Obstacles._(this._cells, this.minX, this.minY, this.maxX, this.maxY);

  final Map<_GridNode, List<_Occupant>> _cells;
  final int minX, minY, maxX, maxY;

  static const _clearance = 1;

  static _Obstacles build(CircuitBoard board) {
    final cells = <_GridNode, List<_Occupant>>{};
    var minX = 1 << 30;
    var minY = 1 << 30;
    var maxX = -(1 << 30);
    var maxY = -(1 << 30);

    for (final c in board.components.values) {
      final w = c.def.size.width;
      final h = c.def.size.height;

      // Parts rotate about their center, so a 90/270 turn swaps w and h.
      final cx = c.gridPosition.dx + w / 2;
      final cy = c.gridPosition.dy + h / 2;
      final odd = c.rotationQuarterTurns.isOdd;
      final halfW = (odd ? h : w) / 2;
      final halfH = (odd ? w : h) / 2;

      final left = (cx - halfW + 1e-6).floor();
      final right = (cx + halfW - 1e-6).ceil();
      final top = (cy - halfH + 1e-6).floor();
      final bottom = (cy + halfH - 1e-6).ceil();

      for (var x = left - _clearance; x <= right + _clearance; x++) {
        for (var y = top - _clearance; y <= bottom + _clearance; y++) {
          final isBody = x >= left && x <= right && y >= top && y <= bottom;
          (cells[_GridNode(x, y)] ??= <_Occupant>[])
              .add(_Occupant(c.id, isBody));
        }
      }

      minX = math.min(minX, left - _clearance);
      minY = math.min(minY, top - _clearance);
      maxX = math.max(maxX, right + _clearance);
      maxY = math.max(maxY, bottom + _clearance);
    }

    return _Obstacles._(cells, minX, minY, maxX, maxY);
  }

  /// A cell is blocked if any third-party component covers it (body or
  /// halo), or if one of the wire's own two components has its BODY there.
  bool blocked(int x, int y, String ownA, String ownB) {
    final occupants = _cells[_GridNode(x, y)];
    if (occupants == null) return false;
    for (final o in occupants) {
      final own = o.id == ownA || o.id == ownB;
      if (!own || o.isBody) return true;
    }
    return false;
  }
}

// ==================================================================
// SMALL TYPES
// ==================================================================

class _GridNode {
  const _GridNode(this.x, this.y);
  final int x;
  final int y;

  @override
  bool operator ==(Object other) =>
      other is _GridNode && other.x == x && other.y == y;

  @override
  int get hashCode => Object.hash(x, y);
}

class _RouteKey {
  const _RouteKey(this.x, this.y, this.dir);
  final int x;
  final int y;
  final int dir; // 0 right, 1 left, 2 down, 3 up

  @override
  bool operator ==(Object other) =>
      other is _RouteKey && other.x == x && other.y == y && other.dir == dir;

  @override
  int get hashCode => Object.hash(x, y, dir);
}

class _RouteState {
  const _RouteState(this.key, this.cost, this.priority);
  final _RouteKey key;
  final double cost; // g
  final double priority; // g + h
}

/// Minimal binary min-heap on priority (avoids a package:collection dep).
class _Heap {
  final List<_RouteState> _a = [];

  bool get isEmpty => _a.isEmpty;

  void add(_RouteState s) {
    _a.add(s);
    var i = _a.length - 1;
    while (i > 0) {
      final p = (i - 1) >> 1;
      if (_a[p].priority <= _a[i].priority) break;
      final t = _a[p];
      _a[p] = _a[i];
      _a[i] = t;
      i = p;
    }
  }

  _RouteState removeFirst() {
    final top = _a.first;
    final last = _a.removeLast();
    if (_a.isNotEmpty) {
      _a[0] = last;
      var i = 0;
      final n = _a.length;
      while (true) {
        final l = 2 * i + 1;
        final r = l + 1;
        var m = i;
        if (l < n && _a[l].priority < _a[m].priority) m = l;
        if (r < n && _a[r].priority < _a[m].priority) m = r;
        if (m == i) break;
        final t = _a[m];
        _a[m] = _a[i];
        _a[i] = t;
        i = m;
      }
    }
    return top;
  }
}