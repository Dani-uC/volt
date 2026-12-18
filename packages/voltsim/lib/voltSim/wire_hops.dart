import 'dart:math' as math;
import 'dart:ui' show Offset, Path, Rect;

// ====================================================================
// WIRE HOPS
//
// Pure geometry for the "line hop" notation: where two wires that are
// NOT electrically connected cross, one of them is drawn with a small
// semicircular bump so the crossing is not mistaken for a junction.
//
// Everything here is cosmetic. Hit-testing and routing keep using the
// original polylines; only the painted path is built with hops.
// ====================================================================

/// One routed wire as seen by the hop finder.
class HopWire {
  const HopWire({required this.id, required this.net, required this.points});

  /// Unique, stable wire id (used for deterministic tie-breaking).
  final String id;

  /// Electrical net key. Wires with equal [net] never hop each other.
  final Object net;

  /// Routed polyline in canvas pixels.
  final List<Offset> points;
}

/// A hop on one segment of a wire.
class WireHop {
  const WireHop({
    required this.segment,
    required this.point,
    required this.distance,
  });

  /// Index of the segment: it runs from points[segment] to points[segment+1].
  final int segment;

  /// Crossing point (centre of the bump).
  final Offset point;

  /// Distance of [point] from the segment start.
  final double distance;
}

/// Finds all hops. The result maps wire id -> hops of that wire, sorted by
/// (segment, distance). Wires without hops are absent from the map.
///
/// Rules:
///  - only wires on different nets are considered;
///  - only proper crossings count: a crossing closer than [minGap] to an
///    end of either segment is ignored (touching ends, T-junctions, corners);
///  - parallel / collinear segments never cross;
///  - the more horizontal segment hops; on a tie the wire with the smaller
///    id hops. The rule depends only on geometry and ids, so it is stable
///    while parts are dragged;
///  - hops on one segment that would overlap (closer than 2 * [radius])
///    are dropped, keeping the first one along the segment.
Map<String, List<WireHop>> computeWireHops(
  List<HopWire> wires, {
  required double radius,
  double? minGap,
}) {
  final gap = minGap ?? radius + 1.0;
  final result = <String, List<WireHop>>{};

  for (var i = 0; i < wires.length; i++) {
    final a = wires[i];
    for (var j = i + 1; j < wires.length; j++) {
      final b = wires[j];
      if (a.net == b.net) continue;
      if (!_boxesOverlap(a.points, b.points)) continue;

      for (var sa = 0; sa + 1 < a.points.length; sa++) {
        final a0 = a.points[sa];
        final a1 = a.points[sa + 1];
        for (var sb = 0; sb + 1 < b.points.length; sb++) {
          final b0 = b.points[sb];
          final b1 = b.points[sb + 1];

          final hit = _crossing(a0, a1, b0, b1, gap);
          if (hit == null) continue;

          final aHops = _aHops(a, a0, a1, b, b0, b1);
          final hopper = aHops ? a : b;
          final segment = aHops ? sa : sb;
          final start = aHops ? a0 : b0;
          result
              .putIfAbsent(hopper.id, () => <WireHop>[])
              .add(
                WireHop(
                  segment: segment,
                  point: hit,
                  distance: (hit - start).distance,
                ),
              );
        }
      }
    }
  }

  // Sort and drop overlapping hops.
  for (final id in result.keys.toList()) {
    final hops = result[id]!;
    hops.sort((p, q) {
      final c = p.segment.compareTo(q.segment);
      return c != 0 ? c : p.distance.compareTo(q.distance);
    });
    final kept = <WireHop>[];
    for (final h in hops) {
      if (kept.isNotEmpty &&
          kept.last.segment == h.segment &&
          h.distance - kept.last.distance < 2 * radius) {
        continue;
      }
      kept.add(h);
    }
    result[id] = kept;
  }
  return result;
}

/// True when the first wire hops over the second.
bool _aHops(
  HopWire a,
  Offset a0,
  Offset a1,
  HopWire b,
  Offset b0,
  Offset b1,
) {
  final ha = _horizontality(a0, a1);
  final hb = _horizontality(b0, b1);
  if ((ha - hb).abs() > 1e-9) return ha > hb;
  return a.id.compareTo(b.id) <= 0;
}

/// 1 for a horizontal segment, 0 for a vertical one.
double _horizontality(Offset p, Offset q) {
  final dx = (q.dx - p.dx).abs();
  final dy = (q.dy - p.dy).abs();
  final len = dx + dy;
  return len == 0 ? 0.0 : dx / len;
}

bool _boxesOverlap(List<Offset> a, List<Offset> b) {
  if (a.isEmpty || b.isEmpty) return false;
  double minX(List<Offset> l) => l.map((o) => o.dx).reduce(math.min);
  double maxX(List<Offset> l) => l.map((o) => o.dx).reduce(math.max);
  double minY(List<Offset> l) => l.map((o) => o.dy).reduce(math.min);
  double maxY(List<Offset> l) => l.map((o) => o.dy).reduce(math.max);
  return minX(a) <= maxX(b) &&
      minX(b) <= maxX(a) &&
      minY(a) <= maxY(b) &&
      minY(b) <= maxY(a);
}

/// Proper crossing of segments p0-p1 and q0-q1, or null. Crossings closer
/// than [gap] to any of the four ends are rejected.
Offset? _crossing(Offset p0, Offset p1, Offset q0, Offset q1, double gap) {
  final r = p1 - p0;
  final s = q1 - q0;
  final lenR = r.distance;
  final lenS = s.distance;
  if (lenR < 1e-9 || lenS < 1e-9) return null;

  final denom = r.dx * s.dy - r.dy * s.dx;
  // Parallel (or nearly so): no single crossing point.
  if (denom.abs() < 1e-9 * lenR * lenS) return null;

  final d = q0 - p0;
  final t = (d.dx * s.dy - d.dy * s.dx) / denom; // along p
  final u = (d.dx * r.dy - d.dy * r.dx) / denom; // along q

  if (t * lenR < gap || (1 - t) * lenR < gap) return null;
  if (u * lenS < gap || (1 - u) * lenS < gap) return null;

  return Offset(p0.dx + r.dx * t, p0.dy + r.dy * t);
}

/// Builds a drawable path for [points] with semicircular bumps of [radius]
/// at [hops] (as returned by [computeWireHops] for the same polyline).
Path buildHopPath(List<Offset> points, List<WireHop> hops, double radius) {
  final path = Path();
  if (points.isEmpty) return path;
  path.moveTo(points.first.dx, points.first.dy);

  for (var i = 1; i < points.length; i++) {
    final from = points[i - 1];
    final to = points[i];
    final delta = to - from;
    final len = delta.distance;

    if (len > 1e-9) {
      final dir = Offset(delta.dx / len, delta.dy / len);
      // Bump side: towards the top of the screen (or right for verticals).
      var normal = Offset(-dir.dy, dir.dx);
      if (normal.dy > 1e-9 || (normal.dy.abs() <= 1e-9 && normal.dx < 0)) {
        normal = -normal;
      }
      for (final hop in hops) {
        if (hop.segment != i - 1) continue;
        final start = hop.point - dir * radius;
        final cross = (-dir.dx) * normal.dy - (-dir.dy) * normal.dx;
        final startAngle = math.atan2(-dir.dy, -dir.dx);
        final sweep = cross > 0 ? math.pi : -math.pi;
        path.lineTo(start.dx, start.dy);
        path.arcTo(
          Rect.fromCircle(center: hop.point, radius: radius),
          startAngle,
          sweep,
          false,
        );
      }
    }
    path.lineTo(to.dx, to.dy);
  }
  return path;
}
