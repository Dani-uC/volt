import 'dart:math' as math;
import 'dart:ui' show Offset, Rect;

/// Copper layers. 0 is the top and 1 the bottom; 2 and up are the inner
/// layers, counted downwards. (Bottom stays 1 so older boards still load.)
const int kTopLayer = 0;
const int kBottomLayer = 1;
const int kMaxLayers = 8;

/// The layer indices of an [count]-layer board, from top to bottom.
List<int> layerStack(int count) => [kTopLayer, for (var i = 2; i < count; i++) i, kBottomLayer];

String layerName(int layer) => switch (layer) {
  kTopLayer => 'Top',
  kBottomLayer => 'Bottom',
  _ => 'Inner ${layer - 1}',
};

int layerBit(int layer) => 1 << layer;

/// Bit masks used for "which layers does this copper sit on".
const int kTopMask = 1;
const int kBottomMask = 2;

/// Manufacturing limits the design-rule check uses (millimetres).
/// The defaults are comfortable for cheap 2-layer boards from JLCPCB, PCBWay
/// and similar makers (their hard limits are tighter, so these leave room).
class DesignRules {
  const DesignRules({
    this.clearance = 0.2,
    this.minTrackWidth = 0.2,
    this.minDrill = 0.3,
    this.minAnnularRing = 0.15,
    this.edgeClearance = 0.3,
  });

  static DesignRules fromJson(Object? v) {
    const d = DesignRules();
    if (v is! Map) return d;
    double read(String k, double fallback) {
      final x = v[k];
      return x is num && x.isFinite && x > 0 ? x.toDouble() : fallback;
    }

    return DesignRules(
      clearance: read('clearance', d.clearance),
      minTrackWidth: read('minTrack', d.minTrackWidth),
      minDrill: read('minDrill', d.minDrill),
      minAnnularRing: read('minRing', d.minAnnularRing),
      edgeClearance: read('edge', d.edgeClearance),
    );
  }

  Map<String, dynamic> toJson() => {
    'clearance': clearance,
    'minTrack': minTrackWidth,
    'minDrill': minDrill,
    'minRing': minAnnularRing,
    'edge': edgeClearance,
  };

  /// Smallest gap between copper of different nets.
  final double clearance;
  final double minTrackWidth;
  final double minDrill;

  /// (via diameter - drill) / 2.
  final double minAnnularRing;

  /// Copper must stay this far from the board edge.
  final double edgeClearance;
}

/// A run of copper on one layer: a polyline with a width.
class PcbTrack {
  PcbTrack({
    required this.id,
    required this.layer,
    required this.width,
    required this.net,
    required List<Offset> points,
  }) : points = List.of(points);

  final int id;
  int layer;
  double width;
  final String net;
  final List<Offset> points;

  Offset get start => points.first;
  Offset get end => points.last;

  double get length {
    var sum = 0.0;
    for (var i = 1; i < points.length; i++) {
      sum += (points[i] - points[i - 1]).distance;
    }
    return sum;
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'layer': layer,
    'w': width,
    'net': net,
    'pts': [
      for (final p in points) [p.dx, p.dy],
    ],
  };

  static PcbTrack? fromJson(Object? v) {
    if (v is! Map) return null;
    final id = v['id'];
    final net = v['net'];
    final pts = v['pts'];
    if (id is! num || net is! String || pts is! List) return null;
    final points = <Offset>[];
    for (final p in pts) {
      if (p is List && p.length >= 2 && p[0] is num && p[1] is num) {
        final x = (p[0] as num).toDouble(), y = (p[1] as num).toDouble();
        if (x.isFinite && y.isFinite) points.add(Offset(x, y));
      }
    }
    if (points.length < 2) return null;
    final layer = layerFromJson(v['layer']);
    final w = v['w'] is num ? (v['w'] as num).toDouble() : 0.4;
    return PcbTrack(
      id: id.toInt(),
      layer: layer,
      width: w.isFinite && w > 0 ? w : 0.4,
      net: net,
      points: points,
    );
  }

  /// Drops repeated points and points that lie on a straight line between
  /// their neighbours, so a track keeps only its real corners.
  static List<Offset> simplify(List<Offset> raw) {
    final pts = <Offset>[];
    for (final p in raw) {
      if (pts.isEmpty || (p - pts.last).distance > 1e-6) pts.add(p);
    }
    if (pts.length < 3) return pts;
    final out = <Offset>[pts.first];
    for (var i = 1; i < pts.length - 1; i++) {
      final a = out.last, b = pts[i], c = pts[i + 1];
      final cross = (b.dx - a.dx) * (c.dy - b.dy) - (b.dy - a.dy) * (c.dx - b.dx);
      final dot = (b.dx - a.dx) * (c.dx - b.dx) + (b.dy - a.dy) * (c.dy - b.dy);
      if (cross.abs() < 1e-9 && dot > 0) continue;
      out.add(b);
    }
    out.add(pts.last);
    return out;
  }
}

/// A plated hole joining the two layers.
class PcbVia {
  PcbVia({
    required this.id,
    required this.x,
    required this.y,
    required this.net,
    this.diameter = 0.8,
    this.drill = 0.4,
  });

  final int id;
  double x, y;
  final String net;
  final double diameter;
  final double drill;

  Offset get at => Offset(x, y);

  Map<String, dynamic> toJson() => {
    'id': id,
    'x': x,
    'y': y,
    'net': net,
    'dia': diameter,
    'drill': drill,
  };

  static PcbVia? fromJson(Object? v) {
    if (v is! Map) return null;
    final id = v['id'], x = v['x'], y = v['y'], net = v['net'];
    if (id is! num || x is! num || y is! num || net is! String) return null;
    if (!x.isFinite || !y.isFinite) return null;
    final dia = v['dia'] is num ? (v['dia'] as num).toDouble() : 0.8;
    final drill = v['drill'] is num ? (v['drill'] as num).toDouble() : 0.4;
    return PcbVia(
      id: id.toInt(),
      x: x.toDouble(),
      y: y.toDouble(),
      net: net,
      diameter: dia.isFinite && dia > 0 ? dia : 0.8,
      drill: drill.isFinite && drill > 0 ? drill : 0.4,
    );
  }
}

/// A copper pour: an area on one layer filled with a net's copper, keeping
/// clear of everything else.
class PcbPour {
  PcbPour({required this.id, required this.layer, required this.net, List<Offset> points = const []})
    : points = List.of(points);

  final int id;
  final int layer;
  final String net;

  /// Corners of the area. Empty means the whole board.
  final List<Offset> points;

  Map<String, dynamic> toJson() => {
    'id': id,
    'layer': layer,
    'net': net,
    'pts': [
      for (final p in points) [p.dx, p.dy],
    ],
  };

  static PcbPour? fromJson(Object? v) {
    if (v is! Map) return null;
    final id = v['id'], net = v['net'], pts = v['pts'];
    if (id is! num || net is! String || pts is! List) return null;
    final points = <Offset>[
      for (final p in pts)
        if (p is List && p.length >= 2 && p[0] is num && p[1] is num)
          Offset((p[0] as num).toDouble(), (p[1] as num).toDouble()),
    ];
    if (points.isNotEmpty && points.length < 3) return null;
    return PcbPour(
      id: id.toInt(),
      layer: layerFromJson(v['layer']),
      net: net,
      points: points,
    );
  }
}

int layerFromJson(Object? v) => v is int && v >= 0 && v < kMaxLayers ? v : kTopLayer;

/// How a new track turns between two clicks.
enum CornerMode { diagonal, square, free }

/// The points after [a] on the way to [c]. [flip] puts the other piece first.
List<Offset> cornerPoints(Offset a, Offset c, {bool flip = false, CornerMode mode = CornerMode.diagonal}) {
  final dx = c.dx - a.dx, dy = c.dy - a.dy;
  final adx = dx.abs(), ady = dy.abs();
  if (mode == CornerMode.free || adx < 1e-6 || ady < 1e-6) return [c];
  if (mode == CornerMode.square) {
    return [flip ? Offset(a.dx, c.dy) : Offset(c.dx, a.dy), c];
  }
  if ((adx - ady).abs() < 1e-6) return [c];
  final sx = dx.sign, sy = dy.sign;
  final Offset mid;
  if (!flip) {
    mid = adx > ady ? Offset(a.dx + sx * (adx - ady), a.dy) : Offset(a.dx, a.dy + sy * (ady - adx));
  } else {
    final diag = math.min(adx, ady);
    mid = Offset(a.dx + sx * diag, a.dy + sy * diag);
  }
  return [mid, c];
}

/// True when [p] is inside the closed polygon [poly].
bool pointInPolygon(Offset p, List<Offset> poly) {
  var inside = false;
  for (var i = 0, j = poly.length - 1; i < poly.length; j = i++) {
    final a = poly[i], b = poly[j];
    if ((a.dy > p.dy) != (b.dy > p.dy) &&
        p.dx < (b.dx - a.dx) * (p.dy - a.dy) / (b.dy - a.dy) + a.dx) {
      inside = !inside;
    }
  }
  return inside;
}

// ----------------------------------------------------------------------
// geometry
// ----------------------------------------------------------------------

double distPointSeg(Offset p, Offset a, Offset b) {
  final abx = b.dx - a.dx, aby = b.dy - a.dy;
  final len2 = abx * abx + aby * aby;
  if (len2 < 1e-12) return (p - a).distance;
  var t = ((p.dx - a.dx) * abx + (p.dy - a.dy) * aby) / len2;
  t = t.clamp(0.0, 1.0).toDouble();
  return (p - Offset(a.dx + abx * t, a.dy + aby * t)).distance;
}

double _cross(Offset o, Offset a, Offset b) =>
    (a.dx - o.dx) * (b.dy - o.dy) - (a.dy - o.dy) * (b.dx - o.dx);

/// True when the two segments cross each other properly. Segments that only
/// touch are caught by the distance tests (their distance is 0).
bool segsCross(Offset p1, Offset p2, Offset p3, Offset p4) {
  final d1 = _cross(p3, p4, p1), d2 = _cross(p3, p4, p2);
  final d3 = _cross(p1, p2, p3), d4 = _cross(p1, p2, p4);
  return ((d1 > 0 && d2 < 0) || (d1 < 0 && d2 > 0)) &&
      ((d3 > 0 && d4 < 0) || (d3 < 0 && d4 > 0));
}

double distSegSeg(Offset a, Offset b, Offset c, Offset d) {
  if (segsCross(a, b, c, d)) return 0;
  return math.min(
    math.min(distPointSeg(a, c, d), distPointSeg(b, c, d)),
    math.min(distPointSeg(c, a, b), distPointSeg(d, a, b)),
  );
}

double distPointRect(Offset p, Rect r) {
  final dx = math.max(math.max(r.left - p.dx, 0.0), p.dx - r.right);
  final dy = math.max(math.max(r.top - p.dy, 0.0), p.dy - r.bottom);
  return math.sqrt(dx * dx + dy * dy);
}

double distSegRect(Offset a, Offset b, Rect r) {
  if (distPointRect(a, r) == 0 || distPointRect(b, r) == 0) return 0;
  final tl = r.topLeft, tr = r.topRight, br = r.bottomRight, bl = r.bottomLeft;
  if (segsCross(a, b, tl, tr) ||
      segsCross(a, b, tr, br) ||
      segsCross(a, b, br, bl) ||
      segsCross(a, b, bl, tl)) {
    return 0;
  }
  var d = math.min(distPointRect(a, r), distPointRect(b, r));
  for (final c in [tl, tr, br, bl]) {
    d = math.min(d, distPointSeg(c, a, b));
  }
  return d;
}

double distRectRect(Rect a, Rect b) {
  final dx = math.max(math.max(a.left - b.right, b.left - a.right), 0.0);
  final dy = math.max(math.max(a.top - b.bottom, b.top - a.bottom), 0.0);
  return math.sqrt(dx * dx + dy * dy);
}

/// A piece of copper: a "capsule" (a segment with a round radius, used for
/// track segments, vias and round or oval pads) or a plain rectangle.
class CopperShape {
  const CopperShape.capsule(this.a, this.b, this.r) : box = null;
  const CopperShape.rect(Rect this.box) : a = Offset.zero, b = Offset.zero, r = 0;

  final Offset a, b;
  final double r;
  final Rect? box;

  Rect get bounds => box ?? Rect.fromPoints(a, b).inflate(r);

  /// Gap between the edges of two shapes; 0 when they touch or overlap.
  double gapTo(CopperShape o) {
    final ra = box, rb = o.box;
    if (ra != null && rb != null) return distRectRect(ra, rb);
    if (ra != null) return math.max(0.0, distSegRect(o.a, o.b, ra) - o.r);
    if (rb != null) return math.max(0.0, distSegRect(a, b, rb) - r);
    return math.max(0.0, distSegSeg(a, b, o.a, o.b) - r - o.r);
  }
}
