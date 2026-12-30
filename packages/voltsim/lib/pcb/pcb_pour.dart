import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Offset, Rect;

import 'pcb_drc.dart';
import 'pcb_layout.dart';
import 'pcb_routing.dart';

/// The copper one pour really puts on the board.
class PourFill {
  const PourFill(this.pour, this.rects, this.islands);
  final PcbPour pour;

  /// Filled area as non-overlapping rectangles (board mm).
  final List<Rect> rects;

  /// For each separate piece of the fill, the indices (into the copper items)
  /// of the pads, tracks and vias of its net that it joins.
  final List<List<int>> islands;
}

/// Fills pours on a fine grid. The screen, rule check, Gerber files and 3D view
/// all use this one result, so they always agree.
class PourFiller {
  PourFiller._();

  /// Gap cut around a same-net pad, bridged by four spokes so that the pad
  /// can still be soldered.
  static const thermalGap = 0.3;
  static const spokeHalfWidth = 0.25;

  /// Grid step (mm) pours are filled on for this board.
  static double cellSize(PcbLayout l) => math.max(0.1, math.sqrt(l.width * l.height / 800000));

  static PcbLayout? _cacheLayout;
  static int _cacheSig = 0;
  static List<PourFill> _cache = const [];

  static List<PourFill> fill(PcbLayout l, [DesignRules? custom]) {
    final rules = custom ?? l.rules;
    if (l.pours.isEmpty) return const [];
    final sig = l.signature;
    if (identical(_cacheLayout, l) && _cacheSig == sig) return _cache;
    final items = PcbDrc.items(l);
    final outline = l.outline;
    final cell = cellSize(l);
    final nx = (l.width / cell).ceil(), ny = (l.height / cell).ceil();
    // Which pour (index + 1) already owns each cell, per layer.
    final owners = [for (var i = 0; i < l.copperLayers; i++) Int32List(nx * ny)];
    final out = <PourFill>[];

    for (var k = 0; k < l.pours.length; k++) {
      final pour = l.pours[k];
      final layerMask = layerBit(pour.layer);
      final owner = owners[pour.layer];
      final on = Uint8List(nx * ny);

      // 1. Inside both the board and the pour area.
      final area = pour.points.isEmpty ? outline : pour.points;
      for (var y = 0; y < ny; y++) {
        final cy = (y + 0.5) * cell;
        final board = _spans(outline, cy);
        final own = _spans(area, cy);
        for (var i = 0; i + 1 < board.length; i += 2) {
          for (var j = 0; j + 1 < own.length; j += 2) {
            final a = math.max(board[i], own[j]), b = math.min(board[i + 1], own[j + 1]);
            final x0 = math.max(0, (a / cell - 0.5).ceil());
            final x1 = math.min(nx - 1, (b / cell - 0.5).floor());
            for (var x = x0; x <= x1; x++) {
              on[y * nx + x] = 1;
            }
          }
        }
      }

      void visit(Rect r, void Function(int index, Offset centre) f) {
        final x0 = math.max(0, (r.left / cell).floor()), x1 = math.min(nx - 1, (r.right / cell).floor());
        final y0 = math.max(0, (r.top / cell).floor()), y1 = math.min(ny - 1, (r.bottom / cell).floor());
        for (var y = y0; y <= y1; y++) {
          for (var x = x0; x <= x1; x++) {
            f(y * nx + x, Offset((x + 0.5) * cell, (y + 0.5) * cell));
          }
        }
      }

      // A cell's corner is at most this far from its centre.
      final half = cell * 0.71;

      // 2. Keep back from the board edge.
      final edge = rules.edgeClearance + half;
      for (var i = 0; i < outline.length; i++) {
        final a = outline[i], b = outline[(i + 1) % outline.length];
        visit(Rect.fromPoints(a, b).inflate(edge), (n, c) {
          if (distPointSeg(c, a, b) < edge) on[n] = 0;
        });
      }

      // Holes and keep-out areas stay empty.
      for (final h in l.holes) {
        final reach = h.diameter / 2 + rules.clearance + half;
        visit(Rect.fromCircle(center: h.at, radius: reach), (n, c) {
          if ((c - h.at).distance < reach) on[n] = 0;
        });
      }
      for (final k in l.keepouts) {
        visit(k.bounds.inflate(half), (n, c) {
          if (pointInPolygon(c, k.points)) on[n] = 0;
        });
      }

      // 3. Keep clear of other nets; cut thermal gaps round our own pads.
      final keep = rules.clearance + half;
      for (final it in items) {
        if (it.mask & layerMask == 0) continue;
        if (it.net != pour.net) {
          visit(it.shape.bounds.inflate(keep), (n, c) {
            if (gap(it.shape, c) < keep) on[n] = 0;
          });
        } else if (it.kind == CopperKind.pad) {
          final mid = it.shape.bounds.center;
          visit(it.shape.bounds.inflate(thermalGap), (n, c) {
            final d = gap(it.shape, c);
            if (d > 0 && d < thermalGap &&
                (c.dx - mid.dx).abs() > spokeHalfWidth &&
                (c.dy - mid.dy).abs() > spokeHalfWidth) {
              on[n] = 0;
            }
          });
        }
      }

      // 4. Keep clear of earlier pours of other nets.
      final reach = (keep / cell).ceil();
      for (var y = 0; y < ny; y++) {
        for (var x = 0; x < nx; x++) {
          final o = owner[y * nx + x];
          if (o == 0 || l.pours[o - 1].net == pour.net) continue;
          for (var dy = -reach; dy <= reach; dy++) {
            for (var dx = -reach; dx <= reach; dx++) {
              final px = x + dx, py = y + dy;
              if (px < 0 || py < 0 || px >= nx || py >= ny) continue;
              if (math.sqrt(dx * dx + dy * dy) * cell < keep) on[py * nx + px] = 0;
            }
          }
        }
      }

      // 5. Split into connected pieces.
      final label = Int32List(nx * ny);
      var count = 0;
      final stack = <int>[];
      for (var s = 0; s < on.length; s++) {
        if (on[s] == 0 || label[s] != 0) continue;
        label[s] = ++count;
        stack.add(s);
        while (stack.isNotEmpty) {
          final n = stack.removeLast();
          final x = n % nx;
          void add(int m) {
            if (on[m] == 1 && label[m] == 0) {
              label[m] = count;
              stack.add(m);
            }
          }

          if (x > 0) add(n - 1);
          if (x < nx - 1) add(n + 1);
          if (n >= nx) add(n - nx);
          if (n + nx < on.length) add(n + nx);
        }
      }

      // 6. Pieces that reach nothing on the net are dropped.
      final joins = List.generate(count + 1, (_) => <int>{});
      for (var i = 0; i < items.length; i++) {
        final it = items[i];
        if (it.net != pour.net || it.mask & layerMask == 0) continue;
        visit(it.shape.bounds.inflate(cell), (n, c) {
          if (label[n] != 0 && gap(it.shape, c) <= half) joins[label[n]].add(i);
        });
      }
      for (var n = 0; n < on.length; n++) {
        if (on[n] == 1 && joins[label[n]].isEmpty) on[n] = 0;
        if (on[n] == 1) owner[n] = k + 1;
      }

      out.add(PourFill(pour, _rects(on, nx, ny, cell), [
        for (final j in joins)
          if (j.isNotEmpty) j.toList(),
      ]));
    }
    _cacheLayout = l;
    _cacheSig = sig;
    _cache = out;
    return out;
  }

  /// Distance from [p] to the copper of [s]; 0 inside it.
  static double gap(CopperShape s, Offset p) {
    final box = s.box;
    if (box != null) return distPointRect(p, box);
    return math.max(0.0, distPointSeg(p, s.a, s.b) - s.r);
  }

  /// Sorted x positions where the line at height [y] crosses the polygon.
  static List<double> _spans(List<Offset> poly, double y) {
    final xs = <double>[];
    for (var i = 0, j = poly.length - 1; i < poly.length; j = i++) {
      final a = poly[i], b = poly[j];
      if ((a.dy > y) != (b.dy > y)) {
        xs.add(a.dx + (b.dx - a.dx) * (y - a.dy) / (b.dy - a.dy));
      }
    }
    return xs..sort();
  }

  /// Joins filled cells into as few rectangles as is easy: runs along each
  /// row, stacked while the next row has the very same run.
  static List<Rect> _rects(Uint8List on, int nx, int ny, double cell) {
    final done = <Rect>[];
    var open = <int, int>{}; // run key -> first row
    void close(int key, int from, int to) {
      final a = key ~/ (nx + 1), b = key % (nx + 1);
      done.add(Rect.fromLTRB(a * cell, from * cell, b * cell, to * cell));
    }

    for (var y = 0; y <= ny; y++) {
      final next = <int, int>{};
      if (y < ny) {
        var x = 0;
        while (x < nx) {
          if (on[y * nx + x] == 0) {
            x++;
            continue;
          }
          final a = x;
          while (x < nx && on[y * nx + x] == 1) {
            x++;
          }
          final key = a * (nx + 1) + x;
          next[key] = open.remove(key) ?? y;
        }
      }
      open.forEach((key, from) => close(key, from, y));
      open = next;
    }
    return done;
  }
}
