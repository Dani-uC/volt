import 'dart:math' as math;
import 'dart:ui' show Offset;

import 'pcb_drc.dart';
import 'pcb_layout.dart';
import 'pcb_pour.dart';
import 'pcb_routing.dart';

/// The drop-shaped bit of copper that strengthens a track-to-pad joint.
class Teardrop {
  const Teardrop(this.layer, this.points);
  final int layer;
  final List<Offset> points;
}

class PcbTools {
  PcbTools._();

  static PcbLayout? _cacheLayout;
  static int _cacheSig = 0;
  static List<Teardrop> _cache = const [];

  /// Teardrops for every track end on a pad or via, where there is room.
  static List<Teardrop> teardrops(PcbLayout l) {
    if (!l.teardrops) return const [];
    final sig = l.signature;
    if (identical(_cacheLayout, l) && _cacheSig == sig) return _cache;
    final items = PcbDrc.items(l);
    final out = <Teardrop>[];
    for (final t in l.tracks) {
      final mask = layerBit(t.layer);
      for (final atStart in const [true, false]) {
        final end = atStart ? t.start : t.end;
        final run = atStart ? t.points : t.points.reversed.toList();
        for (final it in items) {
          if (it.kind == CopperKind.track || it.net != t.net || it.mask & mask == 0) continue;
          final box = it.shape.bounds;
          if ((box.center - end).distance > 0.01) continue;
          final size = math.min(box.width, box.height);
          if (size <= t.width * 1.2) break;
          final seg = _along(run, size) - end;
          final len = seg.distance;
          if (len <= size * 0.55) break;
          final dir = seg / len;
          final side = Offset(-dir.dy, dir.dx);
          final base = end + dir * (size * 0.2);
          final pts = [
            base + side * (size * 0.4),
            end + dir * len + side * (t.width / 2),
            end + dir * len - side * (t.width / 2),
            base - side * (size * 0.4),
          ];
          if (_clear(pts, t.net, mask, items, l.rules.clearance)) out.add(Teardrop(t.layer, pts));
          break;
        }
      }
    }
    _cacheLayout = l;
    _cacheSig = sig;
    return _cache = out;
  }

  /// The point [distance] along the polyline, or its far end.
  static Offset _along(List<Offset> pts, double distance) {
    var left = distance;
    for (var i = 1; i < pts.length; i++) {
      final seg = pts[i] - pts[i - 1];
      if (seg.distance >= left) return pts[i - 1] + seg * (left / seg.distance);
      left -= seg.distance;
    }
    return pts.last;
  }

  static bool _clear(List<Offset> pts, String net, int mask, List<CopperItem> items, double clearance) {
    for (var i = 0; i < pts.length; i++) {
      final edge = CopperShape.capsule(pts[i], pts[(i + 1) % pts.length], 0);
      for (final it in items) {
        if (it.net != net && it.mask & mask != 0 && it.shape.gapTo(edge) < clearance) return false;
      }
    }
    return true;
  }

  /// Adds vias on a grid wherever [net] is poured on two or more layers,
  /// tying them together. Returns how many were added.
  static int stitch(PcbLayout l, String net, {double spacing = 3, double diameter = 0.8, double drill = 0.4}) {
    final fills = PourFiller.fill(l).where((f) => f.pour.net == net).toList();
    bool poured(int layer, Offset p) =>
        fills.any((f) => f.pour.layer == layer && f.rects.any((r) => r.inflate(1e-6).contains(p)));
    final r = diameter / 2;
    final probes = [Offset.zero, Offset(r, 0), Offset(-r, 0), Offset(0, r), Offset(0, -r)];
    final items = PcbDrc.items(l);
    final spots = <Offset>[];
    for (var y = spacing / 2; y < l.height; y += spacing) {
      for (var x = spacing / 2; x < l.width; x += spacing) {
        final at = Offset(x, y);
        final layers = l.stack.where((z) => probes.every((d) => poured(z, at + d))).length;
        if (layers < 2) continue;
        final shape = CopperShape.capsule(at, at, r);
        // A via goes through every layer: stay off pads, vias and holes (even
        // of the same net) and off other nets' tracks on any layer.
        if (items.any(
          (i) => (i.kind != CopperKind.track || i.net != net) && i.shape.gapTo(shape) < l.rules.clearance,
        )) {
          continue;
        }
        if (l.holes.any((h) => (h.at - at).distance < h.diameter / 2 + r + l.rules.clearance)) continue;
        spots.add(at);
      }
    }
    for (final s in spots) {
      l.vias.add(PcbVia(id: l.newId(), x: s.dx, y: s.dy, net: net, diameter: diameter, drill: drill));
    }
    return spots.length;
  }
}
