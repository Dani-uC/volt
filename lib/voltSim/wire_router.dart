import 'package:material_ui/material_ui.dart';
import 'circuit_model.dart';

// ====================================================================
// WIRE PAINTER
//
// Split out of circuit_canvas.dart so the A*/routing logic can be
// revisited independently of canvas rendering and gesture handling.
// Public (no leading underscore) since circuit_canvas.dart now
// imports and uses it from outside this file; everything else below
// (GridNode, RouteKey, RouteState, Bounds) is an internal
// implementation detail of the router and stays private to this file.
// ====================================================================

class WirePainter extends CustomPainter {
  WirePainter({
    required this.board,
    required this.cellSize,
  });

  final CircuitBoard board;
  final double cellSize;

  // ---------------------------------------------------------------
  // PAINT
  // ---------------------------------------------------------------

  @override
  void paint(
    Canvas canvas,
    Size size,
  ) {
    final wirePaint = Paint()
      ..color = const Color(0xFF5B93FF)
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    for (final wire in board.wires.values) {
      final start = board.pinWorldPosition(wire.fromRef);
      final end = board.pinWorldPosition(wire.toRef);

      final path = _buildWirePath(
        start,
        end,
        wire.fromRef,
        wire.toRef,
      );

      canvas.drawPath(path, wirePaint);
    }
  }

  // ==============================================================
  // MAIN ROUTER
  // ==============================================================

  Path _buildWirePath(
    Offset start,
    Offset end,
    PinRef startPin,
    PinRef endPin,
  ) {
    final startNode = _GridNode(start.dx.round(), start.dy.round());
    final endNode = _GridNode(end.dx.round(), end.dy.round());

    final obstacles = _buildObstacleSet(startPin, endPin);

    // ------------------------------------------------------------
    // STRAIGHT HORIZONTAL
    // ------------------------------------------------------------

    if (startNode.y == endNode.y &&
        _segmentIsClear(startNode, endNode, obstacles)) {
      return _nodesToPath([startNode, endNode]);
    }

    // ------------------------------------------------------------
    // STRAIGHT VERTICAL
    // ------------------------------------------------------------

    if (startNode.x == endNode.x &&
        _segmentIsClear(startNode, endNode, obstacles)) {
      return _nodesToPath([startNode, endNode]);
    }

    // ------------------------------------------------------------
    // ONE-ELBOW ROUTES
    // ------------------------------------------------------------

    final horizontalFirst = _GridNode(endNode.x, startNode.y);
    final verticalFirst = _GridNode(startNode.x, endNode.y);

    final candidates = <List<_GridNode>>[];

    // Horizontal → vertical
    if (_polylineIsClear(
      [startNode, horizontalFirst, endNode],
      obstacles,
    )) {
      candidates.add([startNode, horizontalFirst, endNode]);
    }

    // Vertical → horizontal
    if (_polylineIsClear(
      [startNode, verticalFirst, endNode],
      obstacles,
    )) {
      candidates.add([startNode, verticalFirst, endNode]);
    }

    if (candidates.isNotEmpty) {
      return _nodesToPath(_bestSimpleRoute(candidates));
    }

    // ------------------------------------------------------------
    // OBSTACLE PRESENT — use A*.
    // ------------------------------------------------------------

    final route = _aStar(startNode, endNode, obstacles);

    if (route != null) {
      final simplified = _simplifyPath(route);
      return _nodesToPath(simplified);
    }

    // ------------------------------------------------------------
    // VERY RARE FALLBACK
    // ------------------------------------------------------------

    return _nodesToPath([startNode, horizontalFirst, endNode]);
  }

  // ==============================================================
  // OBSTACLE MAP
  // ==============================================================

  Set<_GridNode> _buildObstacleSet(
    PinRef startPin,
    PinRef endPin,
  ) {
    final obstacles = <_GridNode>{};

    for (final component in board.components.values) {
      // The components containing the two endpoint pins are NOT
      // obstacles — the wire is allowed to originate/terminate there.
      if (component.id == startPin.componentId ||
          component.id == endPin.componentId) {
        continue;
      }

      final left = component.gridPosition.dx.round();
      final top = component.gridPosition.dy.round();
      final width = component.def.size.width.round();
      final height = component.def.size.height.round();
      final right = left + width;
      final bottom = top + height;

      // One-cell clearance so a wire doesn't visually scrape a
      // component it isn't connected to.
      const clearance = 1;

      for (var x = left - clearance; x <= right + clearance; x++) {
        for (var y = top - clearance; y <= bottom + clearance; y++) {
          obstacles.add(_GridNode(x, y));
        }
      }
    }

    return obstacles;
  }

  // ==============================================================
  // SEGMENT CHECK
  // ==============================================================

  bool _segmentIsClear(
    _GridNode a,
    _GridNode b,
    Set<_GridNode> obstacles,
  ) {
    if (a.x == b.x) {
      final minY = a.y < b.y ? a.y : b.y;
      final maxY = a.y > b.y ? a.y : b.y;

      for (var y = minY; y <= maxY; y++) {
        if (obstacles.contains(_GridNode(a.x, y))) return false;
      }
      return true;
    }

    if (a.y == b.y) {
      final minX = a.x < b.x ? a.x : b.x;
      final maxX = a.x > b.x ? a.x : b.x;

      for (var x = minX; x <= maxX; x++) {
        if (obstacles.contains(_GridNode(x, a.y))) return false;
      }
      return true;
    }

    return false;
  }

  bool _polylineIsClear(
    List<_GridNode> points,
    Set<_GridNode> obstacles,
  ) {
    for (var i = 0; i < points.length - 1; i++) {
      if (!_segmentIsClear(points[i], points[i + 1], obstacles)) {
        return false;
      }
    }
    return true;
  }

  // ==============================================================
  // A*
  // ==============================================================

  List<_GridNode>? _aStar(
    _GridNode start,
    _GridNode goal,
    Set<_GridNode> obstacles,
  ) {
    final open = <_RouteState>[];
    final bestCost = <_RouteKey, double>{};
    final cameFrom = <_RouteKey, _RouteKey>{};

    const startDirection = 4; // no direction yet
    final startKey = _RouteKey(start.x, start.y, startDirection);

    bestCost[startKey] = 0;
    open.add(
      _RouteState(
        key: startKey,
        priority: _manhattan(start, goal).toDouble(),
      ),
    );

    // Search boundary — no need to search the whole 4000x4000 canvas.
    final obstacleBounds = _calculateObstacleBounds(obstacles);

    final minX = _min(start.x, goal.x, obstacleBounds.minX);
    final maxX = _max(start.x, goal.x, obstacleBounds.maxX);
    final minY = _min(start.y, goal.y, obstacleBounds.minY);
    final maxY = _max(start.y, goal.y, obstacleBounds.maxY);

    const boundaryPadding = 5;
    final searchMinX = minX - boundaryPadding;
    final searchMaxX = maxX + boundaryPadding;
    final searchMinY = minY - boundaryPadding;
    final searchMaxY = maxY + boundaryPadding;

    var iterations = 0;
    const maxIterations = 30000;

    while (open.isNotEmpty && iterations < maxIterations) {
      iterations++;

      open.sort((a, b) => a.priority.compareTo(b.priority));
      final current = open.removeAt(0);
      final currentKey = current.key;
      final currentNode = _GridNode(currentKey.x, currentKey.y);

      if (currentNode == goal) {
        return _reconstructRoute(cameFrom, currentKey);
      }

      const directions = [0, 1, 2, 3]; // right, left, down, up

      for (final direction in directions) {
        final neighbor = _move(currentNode, direction);

        if (neighbor.x < searchMinX ||
            neighbor.x > searchMaxX ||
            neighbor.y < searchMinY ||
            neighbor.y > searchMaxY) {
          continue;
        }

        if (neighbor != goal &&
            neighbor != start &&
            obstacles.contains(neighbor)) {
          continue;
        }

        var movementCost = 1.0;

        // Strongly discourage elbows.
        if (currentKey.direction != 4 && currentKey.direction != direction) {
          movementCost += 8.0;
        }

        final neighborKey = _RouteKey(neighbor.x, neighbor.y, direction);
        final newCost =
            (bestCost[currentKey] ?? double.infinity) + movementCost;
        final oldCost = bestCost[neighborKey] ?? double.infinity;

        if (newCost < oldCost) {
          bestCost[neighborKey] = newCost;
          cameFrom[neighborKey] = currentKey;

          final heuristic = _manhattan(neighbor, goal).toDouble();
          open.add(
            _RouteState(key: neighborKey, priority: newCost + heuristic),
          );
        }
      }
    }

    return null;
  }

  // ==============================================================
  // A* HELPERS
  // ==============================================================

  _GridNode _move(_GridNode node, int direction) {
    switch (direction) {
      case 0:
        return _GridNode(node.x + 1, node.y);
      case 1:
        return _GridNode(node.x - 1, node.y);
      case 2:
        return _GridNode(node.x, node.y + 1);
      default:
        return _GridNode(node.x, node.y - 1);
    }
  }

  int _manhattan(_GridNode a, _GridNode b) =>
      (a.x - b.x).abs() + (a.y - b.y).abs();

  List<_GridNode> _reconstructRoute(
    Map<_RouteKey, _RouteKey> cameFrom,
    _RouteKey current,
  ) {
    final result = <_GridNode>[_GridNode(current.x, current.y)];

    while (cameFrom.containsKey(current)) {
      current = cameFrom[current]!;
      result.add(_GridNode(current.x, current.y));
    }

    return result.reversed.toList();
  }

  // ==============================================================
  // PATH SIMPLIFICATION
  // ==============================================================

  List<_GridNode> _simplifyPath(List<_GridNode> nodes) {
    if (nodes.length <= 2) return nodes;

    final result = <_GridNode>[nodes.first];
    var previousDirection = _direction(nodes[0], nodes[1]);

    for (var i = 1; i < nodes.length - 1; i++) {
      final direction = _direction(nodes[i], nodes[i + 1]);
      if (direction != previousDirection) {
        result.add(nodes[i]);
        previousDirection = direction;
      }
    }

    result.add(nodes.last);
    return result;
  }

  int _direction(_GridNode a, _GridNode b) => a.x != b.x ? 0 : 1;

  // ==============================================================
  // GRID NODES → FLUTTER PATH
  // ==============================================================

  Path _nodesToPath(List<_GridNode> nodes) {
    final path = Path();
    if (nodes.isEmpty) return path;

    final first = Offset(nodes.first.x * cellSize, nodes.first.y * cellSize);
    path.moveTo(first.dx, first.dy);

    for (var i = 1; i < nodes.length; i++) {
      final point = Offset(nodes[i].x * cellSize, nodes[i].y * cellSize);
      path.lineTo(point.dx, point.dy);
    }

    return path;
  }

  // ==============================================================
  // SIMPLE ROUTE SELECTION
  // ==============================================================

  List<_GridNode> _bestSimpleRoute(List<List<_GridNode>> candidates) {
    candidates.sort(
      (a, b) => _routeLength(a).compareTo(_routeLength(b)),
    );
    return candidates.first;
  }

  int _routeLength(List<_GridNode> nodes) {
    var total = 0;
    for (var i = 0; i < nodes.length - 1; i++) {
      total += _manhattan(nodes[i], nodes[i + 1]);
    }
    return total;
  }

  // ==============================================================
  // OBSTACLE BOUNDS
  // ==============================================================

  _Bounds _calculateObstacleBounds(Set<_GridNode> obstacles) {
    if (obstacles.isEmpty) return const _Bounds(0, 0, 0, 0);

    var minX = obstacles.first.x;
    var maxX = obstacles.first.x;
    var minY = obstacles.first.y;
    var maxY = obstacles.first.y;

    for (final node in obstacles) {
      if (node.x < minX) minX = node.x;
      if (node.x > maxX) maxX = node.x;
      if (node.y < minY) minY = node.y;
      if (node.y > maxY) maxY = node.y;
    }

    return _Bounds(minX, minY, maxX, maxY);
  }

  int _min(int a, int b, int c) => [a, b, c].reduce((x, y) => x < y ? x : y);
  int _max(int a, int b, int c) => [a, b, c].reduce((x, y) => x > y ? x : y);

  @override
  bool shouldRepaint(covariant WirePainter oldDelegate) => true;
}

// ==================================================================
// GRID NODE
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

// ==================================================================
// ROUTING STATE
// ==================================================================

class _RouteKey {
  const _RouteKey(this.x, this.y, this.direction);

  final int x;
  final int y;

  /// 0 = right, 1 = left, 2 = down, 3 = up, 4 = no direction yet
  final int direction;

  @override
  bool operator ==(Object other) =>
      other is _RouteKey &&
      other.x == x &&
      other.y == y &&
      other.direction == direction;

  @override
  int get hashCode => Object.hash(x, y, direction);
}

class _RouteState {
  const _RouteState({required this.key, required this.priority});

  final _RouteKey key;
  final double priority;
}

// ==================================================================
// BOUNDS
// ==================================================================

class _Bounds {
  const _Bounds(this.minX, this.minY, this.maxX, this.maxY);

  final int minX;
  final int minY;
  final int maxX;
  final int maxY;
}
