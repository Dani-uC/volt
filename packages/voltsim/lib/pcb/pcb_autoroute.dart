import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Offset, Rect;

import 'pcb_drc.dart';
import 'pcb_layout.dart';
import 'pcb_pour.dart';
import 'pcb_routing.dart';

class AutoRouteResult {
  const AutoRouteResult(this.routed, this.failed);

  /// Connections that got copper, and those no path was found for.
  final int routed, failed;
}

/// A multi-layer maze router (through vias). Each missing connection is searched on a fine
/// grid that keeps the board's clearance from everything on other nets, so
/// what it draws passes the rule check. Existing copper is left alone.
class AutoRouter {
  AutoRouter(this.layout, {this.trackWidth = 0.4, this.viaDiameter = 0.8, this.viaDrill = 0.4})
    : cell = math.max(0.2, math.sqrt(layout.width * layout.height / 90000));

  final PcbLayout layout;
  final double trackWidth, viaDiameter, viaDrill;
  final double cell;

  late final int nx = (layout.width / cell).ceil() + 1;
  late final int ny = (layout.height / cell).ceil() + 1;

  static const _viaCost = 12.0;

  AutoRouteResult run() {
    var routed = 0;
    final failed = <String>{};
    var failures = 0;
    while (true) {
      // Shortest connections first; recomputed after every new track.
      final wires = PcbDrc.airWires(layout).where((w) => !failed.contains(_key(w))).toList()
        ..sort((a, b) => (a.a - a.b).distanceSquared.compareTo((b.a - b.b).distanceSquared));
      if (wires.isEmpty) break;
      final w = wires.first;
      final wanted = layout.netWidths[w.net] ?? trackWidth;
      var ok = _connectSafely(w, wanted);
      // A thinner track often gets through where a wide one cannot.
      if (!ok && wanted > layout.rules.minTrackWidth) ok = _connectSafely(w, layout.rules.minTrackWidth);
      if (ok && PcbDrc.airWires(layout).every((x) => _key(x) != _key(w))) {
        routed++;
      } else {
        failed.add(_key(w));
        failures++;
      }
    }
    return AutoRouteResult(routed, failures);
  }

  /// Routes, then measures the result exactly. The grid only samples points,
  /// so a path can cut a corner by a few hundredths of a millimetre; if it
  /// does, it is removed and searched again with a wider berth.
  bool _connectSafely(AirWire w, double width) {
    for (final slack in [0.01, cell * 0.36]) {
      final tracks = layout.tracks.length, vias = layout.vias.length;
      _slack = slack;
      if (!_connect(w, width)) return false;
      if (_clean(w.net, tracks, vias)) return true;
      layout.tracks.length = tracks;
      layout.vias.length = vias;
    }
    return false;
  }

  /// True when the copper added after [tracks] and [vias] keeps its distance.
  bool _clean(String net, int tracks, int vias) {
    final ids = {
      for (final t in layout.tracks.skip(tracks)) 'Track ${t.id}',
      for (final v in layout.vias.skip(vias)) 'Via ${v.id}',
    };
    final items = PcbDrc.items(layout);
    for (final a in items) {
      if (!ids.contains(a.label)) continue;
      for (final b in items) {
        if (b.net != net && a.mask & b.mask != 0 && a.shape.gapTo(b.shape) < layout.rules.clearance - 1e-9) {
          return false;
        }
      }
    }
    return true;
  }

  double _slack = 0.01;

  static String _key(AirWire w) => '${w.net}:${w.a}:${w.b}';

  Offset _centre(int x, int y) => Offset(x * cell, y * cell);

  /// Marks every cell within [reach] of [shape].
  void _mark(Uint8List grid, CopperShape shape, double reach) {
    final r = shape.bounds.inflate(reach);
    _visit(r, (i, c) {
      if (PourFiller.gap(shape, c) < reach) grid[i] = 1;
    });
  }

  void _visit(Rect r, void Function(int index, Offset centre) f) {
    final x0 = math.max(0, (r.left / cell).floor()), x1 = math.min(nx - 1, (r.right / cell).ceil());
    final y0 = math.max(0, (r.top / cell).floor()), y1 = math.min(ny - 1, (r.bottom / cell).ceil());
    for (var y = y0; y <= y1; y++) {
      for (var x = x0; x <= x1; x++) {
        f(y * nx + x, _centre(x, y));
      }
    }
  }

  /// Cells a track (or via) of the given radius must not be centred on.
  Uint8List _blocked(List<CopperItem> items, String net, int mask, double radius) {
    final rules = layout.rules;
    final grid = Uint8List(nx * ny);
    final outline = layout.outline;
    for (var y = 0; y < ny; y++) {
      for (var x = 0; x < nx; x++) {
        if (!pointInPolygon(_centre(x, y), outline)) grid[y * nx + x] = 1;
      }
    }
    final edge = rules.edgeClearance + radius + _slack;
    for (var i = 0; i < outline.length; i++) {
      _mark(grid, CopperShape.capsule(outline[i], outline[(i + 1) % outline.length], 0), edge);
    }
    final keep = rules.clearance + radius + _slack;
    for (final it in items) {
      if (it.net != net && it.mask & mask != 0) _mark(grid, it.shape, keep);
    }
    for (final h in layout.holes) {
      _mark(grid, CopperShape.capsule(h.at, h.at, h.diameter / 2), keep);
    }
    for (final k in layout.keepouts) {
      _visit(k.bounds.inflate(radius), (i, c) {
        if (pointInPolygon(c, k.points)) grid[i] = 1;
      });
      for (var i = 0; i < k.points.length; i++) {
        _mark(grid, CopperShape.capsule(k.points[i], k.points[(i + 1) % k.points.length], 0), radius + 0.01);
      }
    }
    return grid;
  }

  bool _connect(AirWire wire, double width) {
    final items = PcbDrc.items(layout);
    final group = PcbDrc.groups(items, PourFiller.fill(layout));

    int? groupAt(Offset p) {
      for (var i = 0; i < items.length; i++) {
        if (items[i].kind == CopperKind.pad && items[i].net == wire.net && PourFiller.gap(items[i].shape, p) <= 1e-6) {
          return group[i];
        }
      }
      return null;
    }

    final from = groupAt(wire.a), to = groupAt(wire.b);
    if (from == null || to == null || from == to) return false;

    final n = nx * ny;
    final stack = layout.stack;
    final count = stack.length;
    final blocked = [
      for (var z = 0; z < count; z++) _blocked(items, wire.net, layerBit(z), width / 2),
    ];
    // A via goes through the whole board, so it must fit on every layer. No
    // vias in or against our own pads either: solder would run down them.
    final viaBlocked = Uint8List(n);
    for (var z = 0; z < count; z++) {
      final grid = _blocked(items, wire.net, layerBit(z), viaDiameter / 2);
      for (var i = 0; i < n; i++) {
        viaBlocked[i] |= grid[i];
      }
    }
    for (final it in items) {
      if (it.kind != CopperKind.track) _mark(viaBlocked, it.shape, viaDiameter / 2 + 0.05);
    }

    final goal = Uint8List(count * n);
    final cost = Float64List(count * n)..fillRange(0, count * n, double.infinity);
    final parent = Int32List(count * n)..fillRange(0, count * n, -1);
    final heap = _Heap();
    final target = wire.b;

    double guess(int x, int y) {
      final dx = (x - target.dx / cell).abs(), dy = (y - target.dy / cell).abs();
      // Octile distance, less a margin for the size of the goal copper.
      return math.max(0.0, math.max(dx, dy) + 0.414 * math.min(dx, dy) - 3 / cell);
    }

    for (var i = 0; i < items.length; i++) {
      if (items[i].net != wire.net) continue;
      final g = group[i];
      if (g != from && g != to) continue;
      for (var layer = 0; layer < count; layer++) {
        if (items[i].mask & layerBit(layer) == 0) continue;
        _visit(items[i].shape.bounds, (c, centre) {
          if (PourFiller.gap(items[i].shape, centre) > 1e-6 || blocked[layer][c] == 1) return;
          final s = layer * n + c;
          if (g == to) {
            goal[s] = 1;
          } else {
            cost[s] = 0;
            heap.add(guess(c % nx, c ~/ nx), s);
          }
        });
      }
    }

    const steps = [(1, 0), (-1, 0), (0, 1), (0, -1), (1, 1), (1, -1), (-1, 1), (-1, -1)];
    final done = Uint8List(count * n);
    var found = -1;
    while (heap.isNotEmpty) {
      final s = heap.pop();
      if (done[s] == 1) continue;
      done[s] = 1;
      if (goal[s] == 1) {
        found = s;
        break;
      }
      final layer = s ~/ n, c = s % n, x = c % nx, y = c ~/ nx;
      void relax(int next, double step, int ax, int ay) {
        final d = cost[s] + step;
        if (d < cost[next]) {
          cost[next] = d;
          parent[next] = s;
          heap.add(d + guess(ax, ay), next);
        }
      }

      final back = parent[s];
      for (final (dx, dy) in steps) {
        final ax = x + dx, ay = y + dy;
        if (ax < 0 || ay < 0 || ax >= nx || ay >= ny) continue;
        final a = ay * nx + ax;
        if (blocked[layer][a] == 1) continue;
        // A small price for turning keeps tracks straight.
        var turn = 0.0;
        if (back >= 0 && back ~/ n == layer) {
          final b = back % n;
          if (x - b % nx != dx || y - b ~/ nx != dy) turn = 0.2;
        }
        relax(layer * n + a, (dx != 0 && dy != 0 ? math.sqrt2 : 1.0) + turn, ax, ay);
      }
      if (viaBlocked[c] == 0) {
        for (var z = 0; z < count; z++) {
          if (z != layer && blocked[z][c] == 0) relax(z * n + c, _viaCost, x, y);
        }
      }
    }
    if (found < 0) return false;

    final path = <int>[];
    for (var s = found; s >= 0; s = parent[s]) {
      path.add(s);
    }
    _draw(path.reversed.toList(), wire, width, items);
    return true;
  }

  void _draw(List<int> path, AirWire wire, double width, List<CopperItem> items) {
    final n = nx * ny;
    Offset at(int s) => _centre(s % n % nx, s % n ~/ nx);

    // Run the ends into the middle of the pad they reach.
    Offset? padCentre(int s) {
      final layerMask = layerBit(s ~/ n);
      for (final it in items) {
        if (it.kind != CopperKind.track && it.net == wire.net && it.mask & layerMask != 0) {
          if (PourFiller.gap(it.shape, at(s)) <= 1e-6) return it.shape.bounds.center;
        }
      }
      return null;
    }

    var run = <Offset>[];
    final head = padCentre(path.first);
    if (head != null) run.add(head);
    var layer = path.first ~/ n;
    void flush(int l) {
      final pts = PcbTrack.simplify(run);
      if (pts.length >= 2) {
        layout.tracks.add(PcbTrack(id: layout.newId(), layer: l, width: width, net: wire.net, points: pts));
      }
    }

    for (final s in path) {
      final l = s ~/ n;
      if (l != layer) {
        flush(layer);
        final p = at(s);
        layout.vias.add(
          PcbVia(id: layout.newId(), x: p.dx, y: p.dy, net: wire.net, diameter: viaDiameter, drill: viaDrill),
        );
        run = [p];
        layer = l;
      } else {
        run.add(at(s));
      }
    }
    final tail = padCentre(path.last);
    if (tail != null) run.add(tail);
    flush(layer);
  }
}

/// A binary min-heap of (priority, value).
class _Heap {
  final List<double> _key = [];
  final List<int> _value = [];

  bool get isNotEmpty => _key.isNotEmpty;

  void add(double key, int value) {
    var i = _key.length;
    _key.add(key);
    _value.add(value);
    while (i > 0) {
      final p = (i - 1) >> 1;
      if (_key[p] <= key) break;
      _key[i] = _key[p];
      _value[i] = _value[p];
      i = p;
    }
    _key[i] = key;
    _value[i] = value;
  }

  int pop() {
    final top = _value.first;
    final key = _key.removeLast(), value = _value.removeLast();
    if (_key.isNotEmpty) {
      var i = 0;
      while (true) {
        var c = 2 * i + 1;
        if (c >= _key.length) break;
        if (c + 1 < _key.length && _key[c + 1] < _key[c]) c++;
        if (_key[c] >= key) break;
        _key[i] = _key[c];
        _value[i] = _value[c];
        i = c;
      }
      _key[i] = key;
      _value[i] = value;
    }
    return top;
  }
}
