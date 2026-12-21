import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import 'circuit_model.dart';
import 'sim_display_options.dart';
import 'sim_view.dart';
import 'voltSim_Engine/scope_trace.dart' show formatEngineering;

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
    this.selectedWireId,
    SimDisplayOptions? options,
  }) : options = options ?? SimDisplayOptions.instance,
       super(
         repaint: Listenable.merge(<Listenable?>[
           sim,
           options ?? SimDisplayOptions.instance,
         ]),
       );

  /// Display switches (current dots/values, node voltages). Lesson windows
  /// pass their own so the user's settings stay untouched.
  final SimDisplayOptions options;

  final CircuitBoard board;
  final double cellSize;
  final SimView? sim;
  final String? selectedWireId;

  /// Owned by the canvas; cleared whenever the board changes.
  final Map<Object, Path>? routeCache;

  // Unit grid edges already used by a routed wire -> the net (any pin of it)
  // that owns them. A wire of a DIFFERENT net may cross an owned edge
  // perpendicularly (plain crossing, no dot) but never run along it, so two
  // unrelated wires can no longer merge into one line.
  final Map<int, PinRef> _edgeOwner = {};
  PinRef? _routingNet;
  bool _edgesEnforced = true;

  static int _edgeKey(int ax, int ay, int bx, int by) {
    final x = math.min(ax, bx) + 100000;
    final y = math.min(ay, by) + 100000;
    final o = ay == by ? 0 : 1; // 0 = horizontal, 1 = vertical
    return ((x * 200003) + y) * 2 + o;
  }

  bool _edgeTaken(int ax, int ay, int bx, int by) {
    if (!_edgesEnforced) return false;
    final owner = _edgeOwner[_edgeKey(ax, ay, bx, by)];
    return owner != null && owner != _routingNet;
  }

  void _claim(List<_GridNode> nodes) {
    final net = _routingNet;
    if (net == null) return;
    for (var i = 0; i + 1 < nodes.length; i++) {
      final a = nodes[i];
      final b = nodes[i + 1];
      if (a.x != b.x && a.y != b.y) continue;
      final dx = (b.x - a.x).sign;
      final dy = (b.y - a.y).sign;
      var x = a.x;
      var y = a.y;
      while (x != b.x || y != b.y) {
        _edgeOwner[_edgeKey(x, y, x + dx, y + dy)] = net;
        x += dx;
        y += dy;
      }
    }
  }

  /// Routes every wire in one pass (so each wire sees the edges claimed by
  /// the ones before it) unless all of them are already cached.
  Map<String, Path> _ensureRoutes() {
    final cache = routeCache;
    if (cache != null && board.wires.keys.every((id) => cache[id] != null)) {
      return {for (final id in board.wires.keys) id: cache[id]!};
    }

    final parent = <PinRef, PinRef>{};
    PinRef find(PinRef p) {
      var r = p;
      while (parent[r] != null && parent[r] != r) {
        r = parent[r]!;
      }
      parent[p] = r;
      return r;
    }

    for (final w in board.wires.values) {
      parent.putIfAbsent(w.fromRef, () => w.fromRef);
      parent.putIfAbsent(w.toRef, () => w.toRef);
      final a = find(w.fromRef);
      final b = find(w.toRef);
      if (a != b) parent[a] = b;
    }

    _edgeOwner.clear();
    final obstacles = _Obstacles.build(board);
    final out = <String, Path>{};
    for (final entry in board.wires.entries) {
      _routingNet = find(entry.value.fromRef);
      final path = _routeWire(entry.value.fromRef, entry.value.toRef, obstacles);
      out[entry.key] = path;
      cache?[entry.key] = path;
    }
    _routingNet = null;
    return out;
  }

  static const Color _idle = Color(0xFF59616D);
  static const Color _active = Color(0xFF00E5FF);
  static const Color _selectedWireColor = Color(0xFF46F0A0);

  static const _particleColor = Color(0xFFEAF5FF);
  static const _particleGlow = Color(0xFF55BFFF);

  static const _particleSpacing = 22.2;
  static const _particleRadius = 3.2;

  static const _minSpeed = 160;
  static const _maxSpeed = 700.0;

  static const _currentForMaxSpeed = 0.01;

  /// Routed polyline of each cached route Path (identity keyed), so the hop
  /// finder can work on vertices without touching the route cache's type.
  static final Expando<List<Offset>> _polylines = Expando<List<Offset>>(
    'wirePolyline',
  );

  // Junction dots, rebuilt only when a route path changes.
  List<_Junction>? _junctions;
  Map<String, Path>? _junctionSources;

  static const _turnPenalty = 8.0;
  static const _maxIterations = 60000;
  static const _searchPadding = 5;

  // Direction indices: 0 right, 1 left, 2 down, 3 up. d ^ 1 is the opposite.
  static const _dx = [1, -1, 0, 0];
  static const _dy = [0, 0, 1, -1];

  // ---------------------------------------------------------------
  // COLOR
  // ---------------------------------------------------------------

  Color _colorForVoltage(double voltage, double maxVoltage) {
    if (maxVoltage <= 0 || voltage.abs() < 0.000001) {
      return _idle;
    }

    final intensity = (voltage.abs() / maxVoltage).clamp(0.0, 1.0);

    return Color.lerp(_idle, _active, intensity)!;
  }

  double _speedForCurrent(double current) {
    final magnitude = current.abs();

    if (magnitude < 1e-12) return 0.0;

    final t = (magnitude / _currentForMaxSpeed).clamp(0.0, 1.0);

    return _minSpeed + (_maxSpeed - _minSpeed) * t;
  }

  void _drawCurrentAnimation(
    Canvas canvas,
    Path path,
    double current,
    double simTime,
    double voltageIntensity,
  ) {
    if (current.abs() < 1e-9) return;

    final metrics = path.computeMetrics().toList();

    if (metrics.isEmpty) return;

    final metric = metrics.first;
    final length = metric.length;

    if (length < 4) return;

    final speed = _speedForCurrent(current);

    // The synthetic wire resistor is ordered [fromRef, toRef]. Its positive
    // current is (Vfrom - Vto) / R, so particles move from fromRef to toRef.
    // Negative current means the actual voltage gradient is reversed.
    final reverse = current < 0;

    final travel = simTime * speed;

    // Particle brightness follows voltage intensity.
    final intensity = voltageIntensity.clamp(0.0, 1.0).toDouble();

    final glowPaint = Paint()
      ..color = _particleGlow.withOpacity(0.18 + 0.32 * intensity)
      ..style = PaintingStyle.fill
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4);

    final particlePaint = Paint()
      ..color = _particleColor.withOpacity(0.45 + 0.50 * intensity)
      ..style = PaintingStyle.fill;

    final count = math.max(1, (length / _particleSpacing).floor());

    for (var i = 0; i < count; i++) {
      final base = i * _particleSpacing;

      var distance = (base + travel) % length;

      if (reverse) {
        distance = (length - distance) % length;
      }

      final tangent = metric.getTangentForOffset(distance);

      if (tangent == null) continue;

      final position = tangent.position;

      canvas.drawCircle(position, _particleRadius * 2, glowPaint);
      canvas.drawCircle(position, _particleRadius, particlePaint);
    }
  }

  /// Point halfway along the routed path of [wireId], in canvas pixels.
  Offset? wireMidpoint(String wireId) {
    final wire = board.wires[wireId];
    if (wire == null) return null;
    final path = _ensureRoutes()[wireId];
    if (path == null) return null;
    for (final metric in path.computeMetrics()) {
      final tangent = metric.getTangentForOffset(metric.length / 2);
      if (tangent != null) return tangent.position;
    }
    return null;
  }

  /// Returns the ID of the closest wire near [position].
  /// Uses the actual routed paths, including elbows.
  String? hitTestWire(Offset position, {double tolerance = 12.0}) {
    final routes = _ensureRoutes();

    String? closestWireId;
    var closestDistanceSquared = tolerance * tolerance;

    for (final entry in board.wires.entries) {
      final path = routes[entry.key];
      if (path == null) continue;

      for (final metric in path.computeMetrics()) {
        // Sample the actual path at small intervals.
        for (double distance = 0; distance <= metric.length; distance += 3.0) {
          final tangent = metric.getTangentForOffset(distance);
          if (tangent == null) continue;

          final dx = position.dx - tangent.position.dx;
          final dy = position.dy - tangent.position.dy;

          final distanceSquared = dx * dx + dy * dy;

          if (distanceSquared < closestDistanceSquared) {
            closestDistanceSquared = distanceSquared;
            closestWireId = entry.key;
          }
        }
      }
    }

    return closestWireId;
  }

  void _drawWireCurrentLabel(Canvas canvas, Path path, double current) {
    final metrics = path.computeMetrics().toList();
    if (metrics.isEmpty) return;
    final metric = metrics.first;
    final tangent = metric.getTangentForOffset(metric.length / 2);
    if (tangent == null) return;

    final magnitude = current.abs();
    final value = magnitude >= 1.0
        ? '${current.toStringAsFixed(3)} A'
        : magnitude >= 1e-3
        ? '${(current * 1e3).toStringAsFixed(2)} mA'
        : '${(current * 1e6).toStringAsFixed(2)} µA';
    final textPainter = TextPainter(
      text: TextSpan(
        text: value,
        style: const TextStyle(
          color: Color(0xFFE7ECF2),
          fontSize: 10,
          fontWeight: FontWeight.w600,
          shadows: [Shadow(color: Color(0xCC0B0E13), blurRadius: 3)],
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    // Offset the text slightly above the wire; deliberately no label box.
    textPainter.paint(
      canvas,
      tangent.position +
          Offset(-textPainter.width / 2, -textPainter.height - 5),
    );
  }

  /// Nearest grid point on wire [wireId] to [p] (canvas pixels), in grid
  /// units, or null if the wire is unknown or the nearest point is one of its
  /// own ends (a tap by a pin should not make a junction there).
  Offset? snapToWire(String wireId, Offset p) {
    final route = _ensureRoutes()[wireId];
    final pts = route == null ? null : _polylines[route];
    if (pts == null || pts.length < 2) return null;
    Offset? best;
    var bestDist = double.infinity;
    for (var i = 0; i + 1 < pts.length; i++) {
      final a = pts[i];
      final b = pts[i + 1];
      final horizontal = (a.dy - b.dy).abs() < 0.5;
      final vertical = (a.dx - b.dx).abs() < 0.5;
      if (horizontal == vertical) continue; // diagonal stub: skip
      Offset q;
      if (horizontal) {
        final lo = math.min(a.dx, b.dx), hi = math.max(a.dx, b.dx);
        final x = ((p.dx / cellSize).round() * cellSize)
            .clamp(lo, hi)
            .toDouble();
        q = Offset(x, a.dy);
      } else {
        final lo = math.min(a.dy, b.dy), hi = math.max(a.dy, b.dy);
        final y = ((p.dy / cellSize).round() * cellSize)
            .clamp(lo, hi)
            .toDouble();
        q = Offset(a.dx, y);
      }
      final d = (q - p).distanceSquared;
      if (d < bestDist) {
        bestDist = d;
        best = q;
      }
    }
    if (best == null) return null;
    if ((best - pts.first).distance < cellSize * 0.4 ||
        (best - pts.last).distance < cellSize * 0.4) {
      return null;
    }
    return Offset(
      (best.dx / cellSize).roundToDouble(),
      (best.dy / cellSize).roundToDouble(),
    );
  }

  /// Routed (cached) path of every wire.
  Map<String, Path> _allRoutes() => _ensureRoutes();

  /// Junction dots, one per electrical node where three or more conductors
  /// meet (a wire branching off another, or two wires leaving a pin in
  /// different directions). Wires that only cross get no dot.
  ///
  /// Every wire of one net is merged first: the wires are split into unit
  /// grid edges and identical edges collapse into one, so several wires that
  /// share a stretch of conductor (for example all leaving the same pin) are
  /// one conductor, and the dot lands where they actually diverge, not on
  /// the pin. A component terminal counts as one more conductor at its pin.
  List<_Junction> _junctionsFor(Map<String, Path> routes) {
    final cachedSources = _junctionSources;
    final cached = _junctions;
    if (cachedSources != null && cached != null) {
      var same = cachedSources.length == routes.length;
      if (same) {
        for (final e in routes.entries) {
          if (!identical(cachedSources[e.key], e.value)) {
            same = false;
            break;
          }
        }
      }
      if (same) return cached;
    }

    final parent = <PinRef, PinRef>{};
    PinRef find(PinRef p) {
      var r = p;
      while (parent[r] != null && parent[r] != r) {
        r = parent[r]!;
      }
      parent[p] = r;
      return r;
    }

    for (final w in board.wires.values) {
      parent.putIfAbsent(w.fromRef, () => w.fromRef);
      parent.putIfAbsent(w.toRef, () => w.toRef);
      final a = find(w.fromRef);
      final b = find(w.toRef);
      if (a != b) parent[a] = b;
    }

    // net -> unit edges (as sorted key pairs) and pin nodes.
    final edges = <PinRef, Set<_PtPair>>{};
    final pinNodes = <PinRef, Set<_Pt>>{};
    for (final entry in board.wires.entries) {
      final route = routes[entry.key];
      final pts = route == null ? null : _polylines[route];
      if (pts == null || pts.length < 2) continue;
      final net = find(entry.value.fromRef);
      final set = edges.putIfAbsent(net, () => <_PtPair>{});
      final pins = pinNodes.putIfAbsent(net, () => <_Pt>{});
      pins
        ..add(_Pt.of(pts.first))
        ..add(_Pt.of(pts.last));
      for (var i = 0; i + 1 < pts.length; i++) {
        _addUnitEdges(set, pts[i], pts[i + 1]);
      }
    }

    final out = <_Junction>[];
    for (final e in edges.entries) {
      final degree = <_Pt, int>{};
      for (final pair in e.value) {
        degree[pair.a] = (degree[pair.a] ?? 0) + 1;
        degree[pair.b] = (degree[pair.b] ?? 0) + 1;
      }
      for (final pin in pinNodes[e.key] ?? const <_Pt>{}) {
        degree[pin] = (degree[pin] ?? 0) + 1; // the component's own terminal
      }
      degree.forEach((pt, d) {
        if (d >= 3) out.add(_Junction(Offset(pt.x / 2, pt.y / 2), e.key));
      });
    }

    _junctionSources = Map<String, Path>.of(routes);
    _junctions = out;
    return out;
  }

  /// Splits one polyline segment at every grid line it passes so that wires
  /// sharing a stretch produce identical edges.
  void _addUnitEdges(Set<_PtPair> set, Offset a, Offset b) {
    final horizontal = (a.dy - b.dy).abs() < 0.5;
    final vertical = (a.dx - b.dx).abs() < 0.5;
    final points = <Offset>[a];
    if (horizontal != vertical) {
      final from = horizontal ? a.dx : a.dy;
      final to = horizontal ? b.dx : b.dy;
      final lo = math.min(from, to);
      final hi = math.max(from, to);
      final cuts = <double>[];
      var k = (lo / cellSize).floor() + 1;
      for (; k * cellSize < hi - 0.5; k++) {
        final v = k * cellSize;
        if (v > lo + 0.5) cuts.add(v);
      }
      if (from > to) cuts.sort((x, y) => y.compareTo(x));
      for (final v in cuts) {
        points.add(horizontal ? Offset(v, a.dy) : Offset(a.dx, v));
      }
    }
    points.add(b);
    for (var i = 0; i + 1 < points.length; i++) {
      final p = _Pt.of(points[i]);
      final q = _Pt.of(points[i + 1]);
      if (p == q) continue;
      set.add(_PtPair(p, q));
    }
  }

  void _drawJunctions(Canvas canvas, List<_Junction> junctions, double vMax) {
    final radius = math.max(3.2, cellSize * 0.17);
    final paint = Paint()..style = PaintingStyle.fill;
    final snap = sim?.snapshot;
    for (final j in junctions) {
      final logic = sim?.logicColorAtPin(j.net);
      if (logic != null) {
        paint.color = logic;
      } else {
        final v = snap == null ? null : sim!.voltageAtPin(j.net);
        paint.color = v == null ? _idle : _colorForVoltage(v, vMax);
      }
      canvas.drawCircle(j.position, radius, paint);
    }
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

    final simTime = snap?.simTime ?? 0.0;

    final routes = _allRoutes();
    final junctions = _junctionsFor(routes);

    for (final entry in board.wires.entries) {
      final wire = entry.value;
      final isSelected = wire.id == selectedWireId;

      final path = routes[entry.key]!;

      // Digital mode: colour the wire by the logic level on its net
      // (high / low / unknown / floating) and skip voltage and current
      // visuals, which don't apply to logic signals.
      final logicColor = sim?.logicColorAtPin(wire.fromRef);
      if (logicColor != null) {
        wirePaint.color = isSelected ? _selectedWireColor : logicColor;
        wirePaint.strokeWidth = isSelected ? 2.8 : 2.4;
        canvas.drawPath(path, wirePaint);
        continue;
      }

      // Voltage-based wire coloring.
      // Get voltage once for both wire and particle coloring.
      final voltage = snap == null ? null : sim!.voltageAtPin(wire.fromRef);

      final voltageIntensity = voltage == null || vMax <= 0
          ? 0.0
          : (voltage.abs() / vMax).clamp(0.0, 1.0).toDouble();

      // Voltage-based wire coloring.
      if (isSelected) {
        wirePaint.color = _selectedWireColor;
        wirePaint.strokeWidth = 2.8;
      } else {
        wirePaint.strokeWidth = 2.0;
        wirePaint.color = voltage == null
            ? _idle
            : _colorForVoltage(voltage, vMax);
      }

      canvas.drawPath(path, wirePaint);

      // Current-flow animation.
      final current = sim?.currentThroughWire(wire.id);
      if (current != null && snap != null) {
        final opts = options;
        if (opts.wireCurrentDots) {
          _drawCurrentAnimation(
            canvas,
            path,
            current,
            simTime,
            voltageIntensity,
          );
        }
        if (opts.wireCurrentValues) _drawWireCurrentLabel(canvas, path, current);
      }
    }

    _drawJunctions(canvas, junctions, vMax);

    if (options.nodeVoltages && snap != null) {
      _drawNodeVoltages(canvas);
    }
  }

  /// One voltage label per electrical net (group of wire-connected pins),
  /// drawn next to the first pin of the group.
  void _drawNodeVoltages(Canvas canvas) {
    final s = sim;
    if (s == null || s.isDigital) return;

    // Union-find over pins joined by wires.
    final parent = <PinRef, PinRef>{};
    PinRef find(PinRef p) {
      var r = p;
      while (parent[r] != null && parent[r] != r) {
        r = parent[r]!;
      }
      parent[p] = r;
      return r;
    }

    for (final w in board.wires.values) {
      parent.putIfAbsent(w.fromRef, () => w.fromRef);
      parent.putIfAbsent(w.toRef, () => w.toRef);
      final a = find(w.fromRef);
      final b = find(w.toRef);
      if (a != b) parent[a] = b;
    }

    // Areas a voltage tag must keep clear of: every part's body and the
    // name/value text that hangs below it, plus tags already placed.
    final blocked = <Rect>[];
    for (final c in board.components.values) {
      if (c.def.isJunction) continue;
      final w = c.def.size.width * cellSize;
      final h = c.def.size.height * cellSize;
      final turns = ((c.rotationQuarterTurns % 4) + 4) % 4;
      final cx = (c.gridPosition.dx + c.def.size.width / 2) * cellSize;
      final cy = (c.gridPosition.dy + c.def.size.height / 2) * cellSize;
      final ex = turns.isOdd ? h : w;
      final ey = turns.isOdd ? w : h;
      blocked.add(Rect.fromCenter(center: Offset(cx, cy), width: ex, height: ey));
      // Name and value hang below the symbol in the part's own frame.
      final local = Offset(0, h / 2 + 15);
      final off = switch (turns) {
        1 => Offset(-local.dy, local.dx),
        2 => Offset(-local.dx, -local.dy),
        3 => Offset(local.dy, -local.dx),
        _ => local,
      };
      final textW = math.max(c.label.length * 5.8 + 14, 44.0);
      blocked.add(
        Rect.fromCenter(
          center: Offset(cx, cy) + off,
          width: textW,
          height: 34,
        ),
      );
    }

    for (final n in board.notes.values) {
      final fs = CircuitNote.fontFor(n.size);
      final lines = n.text.isEmpty ? const ['Tap to edit'] : n.text.split('\n');
      final longest = lines.fold<int>(0, (m, l) => math.max(m, l.length));
      blocked.add(
        Rect.fromLTWH(
          n.position.dx * cellSize,
          n.position.dy * cellSize,
          math.min(longest * fs * 0.58 + 16, 420),
          lines.length * fs * 1.25 + 8,
        ),
      );
    }

    final done = <PinRef>{};
    for (final pin in parent.keys.toList()) {
      final root = find(pin);
      if (!done.add(root)) continue;
      final v = s.voltageAtPin(pin);
      if (v == null) continue;
      final pos = board.pinWorldPosition(pin) * cellSize;
      final tp = TextPainter(
        text: TextSpan(
          text: formatEngineering(v, 'V'),
          style: const TextStyle(
            color: Color(0xFF0B0E13),
            fontSize: 10,
            fontWeight: FontWeight.w700,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final bw = tp.width + 8;
      final bh = tp.height + 4;
      final candidates = <Rect>[
        for (final d in const [12.0, 22.0, 34.0]) ...[
          Rect.fromLTWH(pos.dx - bw / 2, pos.dy - bh - d, bw, bh), // above
          Rect.fromLTWH(pos.dx - bw / 2, pos.dy + d, bw, bh), // below
          Rect.fromLTWH(pos.dx + d, pos.dy - bh / 2, bw, bh), // right
          Rect.fromLTWH(pos.dx - bw - d, pos.dy - bh / 2, bw, bh), // left
        ],
      ];
      var chosen = candidates.first;
      var bestHits = 1 << 30;
      for (final cand in candidates) {
        final hits = blocked.where((r) => r.overlaps(cand.inflate(1))).length;
        if (hits == 0) {
          chosen = cand;
          bestHits = 0;
          break;
        }
        if (hits < bestHits) {
          bestHits = hits;
          chosen = cand;
        }
      }
      blocked.add(chosen);
      final rect = RRect.fromRectAndRadius(chosen, const Radius.circular(4));
      canvas.drawRRect(rect, Paint()..color = const Color(0xFFFFD84D));
      tp.paint(canvas, Offset(rect.left + 4, rect.top + 2));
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
    // Tight spot: relax the clearance halo (bodies stay solid) and try
    // again, so wires squeeze between close parts instead of cutting
    // through them. Candidates are retried first because they are tidier.
    // ------------------------------------------------------------
    bool bodyOnly(int x, int y) => obs.blocked(
      x,
      y,
      from.componentId,
      to.componentId,
      haloCounts: false,
    );
    final tight = <List<_GridNode>>[];
    for (final pts in [
      [aStub, bStub],
      [aStub, _GridNode(bStub.x, aStub.y), bStub],
      [aStub, _GridNode(aStub.x, bStub.y), bStub],
      [aStub, _GridNode(mx, aStub.y), _GridNode(mx, bStub.y), bStub],
      [aStub, _GridNode(aStub.x, my), _GridNode(bStub.x, my), bStub],
    ]) {
      if (_polylineClear(pts, bodyOnly, aStub, bStub)) tight.add(pts);
    }
    if (tight.isNotEmpty) {
      List<_GridNode>? pick;
      var pickScore = double.infinity;
      for (final core in tight) {
        final full = _simplify([aNode, aStub, ...core, bStub, bNode]);
        final sc = _score(full);
        if (sc < pickScore) {
          pickScore = sc;
          pick = full;
        }
      }
      return _toPath(pick!, aPos, bPos);
    }
    final tightRoute = _aStar(aStub, aDir, bStub, bDir ^ 1, bodyOnly, obs);
    if (tightRoute != null) {
      return _toPath(
        _simplify([aNode, aStub, ...tightRoute, bStub, bNode]),
        aPos,
        bPos,
      );
    }

    // ------------------------------------------------------------
    // No route that avoids other nets' lines: retry allowing overlap.
    // ------------------------------------------------------------
    if (_edgesEnforced && _routingNet != null) {
      _edgesEnforced = false;
      try {
        return _routeWire(from, to, obs);
      } finally {
        _edgesEnforced = true;
      }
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
    // Never run along a line that belongs to a different net.
    for (var x = x0; x < x1; x++) {
      if (_edgeTaken(x, y0, x + 1, y0)) return false;
    }
    for (var y = y0; y < y1; y++) {
      if (_edgeTaken(x0, y, x0, y + 1)) return false;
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
      final collinear =
          (prev.x == cur.x && cur.x == next.x) ||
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
        if (_edgeTaken(key.x, key.y, nx, ny)) continue;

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
    _claim(nodes);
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
    _polylines[path] = pts;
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
      if (c.def.isJunction) continue; // a junction takes no room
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
          (cells[_GridNode(x, y)] ??= <_Occupant>[]).add(
            _Occupant(c.id, isBody),
          );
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
  bool blocked(
    int x,
    int y,
    String ownA,
    String ownB, {
    bool haloCounts = true,
  }) {
    final occupants = _cells[_GridNode(x, y)];
    if (occupants == null) return false;
    for (final o in occupants) {
      if (!haloCounts && !o.isBody) continue;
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

/// A point on the wire lattice, in half pixels so it can be compared exactly.
class _Pt {
  const _Pt(this.x, this.y);
  factory _Pt.of(Offset o) => _Pt((o.dx * 2).round(), (o.dy * 2).round());

  final int x;
  final int y;

  @override
  bool operator ==(Object other) =>
      other is _Pt && other.x == x && other.y == y;

  @override
  int get hashCode => Object.hash(x, y);
}

/// An undirected edge between two lattice points.
class _PtPair {
  _PtPair(_Pt p, _Pt q)
    : a = (p.x < q.x || (p.x == q.x && p.y <= q.y)) ? p : q,
      b = (p.x < q.x || (p.x == q.x && p.y <= q.y)) ? q : p;

  final _Pt a;
  final _Pt b;

  @override
  bool operator ==(Object other) =>
      other is _PtPair && other.a == a && other.b == b;

  @override
  int get hashCode => Object.hash(a, b);
}

/// Where three or more conductors of one net meet.
class _Junction {
  const _Junction(this.position, this.net);
  final Offset position;
  final PinRef net;
}
