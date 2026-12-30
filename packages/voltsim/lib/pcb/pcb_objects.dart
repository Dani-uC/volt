import 'dart:math' as math;
import 'dart:ui' show Offset, Rect;

/// Free objects the user places on the board: mounting holes, text, drawings,
/// keep-out areas and dimensions.

enum GraphicLayer { topSilk, bottomSilk, document }

enum GraphicKind { line, rect, circle, arc }

double? _num(Object? v) => v is num && v.isFinite ? v.toDouble() : null;

List<Offset> pointsFromJson(Object? v) => [
  if (v is List)
    for (final p in v)
      if (p is List && p.length >= 2 && _num(p[0]) != null && _num(p[1]) != null)
        Offset(_num(p[0])!, _num(p[1])!),
];

List<List<double>> pointsToJson(List<Offset> pts) => [
  for (final p in pts) [p.dx, p.dy],
];

/// Anything the user can place, move, copy and delete.
sealed class BoardItem {
  BoardItem(this.id);
  int id;
  bool locked = false;

  /// Board-space box, for selecting.
  Rect get bounds;

  void move(Offset d);
  Map<String, dynamic> toJson();

  /// A copy with a new [id].
  BoardItem copy(int id);

  Map<String, dynamic> _base(String type) => {'type': type, 'id': id, if (locked) 'locked': true};

  static BoardItem? fromJson(Object? v) {
    if (v is! Map) return null;
    final id = v['id'];
    if (id is! num) return null;
    final pts = pointsFromJson(v['pts']);
    final x = _num(v['x']), y = _num(v['y']);
    BoardItem? item;
    switch (v['type']) {
      case 'hole':
        final d = _num(v['d']);
        if (x != null && y != null && d != null && d > 0) {
          item = PcbHole(id.toInt(), Offset(x, y), d);
        }
      case 'text':
        final t = v['text'];
        if (x != null && y != null && t is String) {
          item = PcbText(
            id.toInt(),
            Offset(x, y),
            t,
            height: _num(v['h']) ?? 1.5,
            layer: _layer(v['layer']),
            rotation: (_num(v['rot']) ?? 0).round(),
          );
        }
      case 'graphic':
        final kind = GraphicKind.values.where((k) => k.name == v['kind']).firstOrNull;
        if (kind != null && pts.length >= (kind == GraphicKind.arc ? 3 : 2)) {
          item = PcbGraphic(id.toInt(), kind, pts, layer: _layer(v['layer']), width: _num(v['w']) ?? 0.15);
        }
      case 'keepout':
        if (pts.length >= 3) item = PcbKeepout(id.toInt(), pts);
      case 'dimension':
        if (pts.length >= 2) item = PcbDimension(id.toInt(), pts[0], pts[1]);
    }
    item?.locked = v['locked'] == true;
    return item;
  }

  static GraphicLayer _layer(Object? v) =>
      GraphicLayer.values.firstWhere((l) => l.name == v, orElse: () => GraphicLayer.topSilk);
}

/// A drilled hole without copper (for screws).
class PcbHole extends BoardItem {
  PcbHole(super.id, this.at, this.diameter);
  Offset at;
  double diameter;

  @override
  Rect get bounds => Rect.fromCircle(center: at, radius: diameter / 2);
  @override
  void move(Offset d) => at += d;
  @override
  Map<String, dynamic> toJson() => {..._base('hole'), 'x': at.dx, 'y': at.dy, 'd': diameter};
  @override
  PcbHole copy(int id) => PcbHole(id, at, diameter);
}

class PcbText extends BoardItem {
  PcbText(super.id, this.at, this.text, {this.height = 1.5, this.layer = GraphicLayer.topSilk, this.rotation = 0});
  Offset at;
  String text;
  double height;
  GraphicLayer layer;

  /// 0, 90, 180 or 270.
  int rotation;

  @override
  Rect get bounds {
    final w = math.max(1, text.length * 3 - 1) * height / 4;
    final turned = (rotation ~/ 90).isOdd;
    return Rect.fromCenter(center: at, width: turned ? height : w, height: turned ? w : height);
  }

  @override
  void move(Offset d) => at += d;
  @override
  Map<String, dynamic> toJson() => {
    ..._base('text'),
    'x': at.dx,
    'y': at.dy,
    'text': text,
    'h': height,
    'layer': layer.name,
    'rot': rotation,
  };
  @override
  PcbText copy(int id) => PcbText(id, at, text, height: height, layer: layer, rotation: rotation);
}

/// A drawing. line: a polyline. rect: two opposite corners. circle: centre
/// and a point on it. arc: start, a point on the arc, end.
class PcbGraphic extends BoardItem {
  PcbGraphic(super.id, this.kind, List<Offset> points, {this.layer = GraphicLayer.topSilk, this.width = 0.15})
    : points = List.of(points);
  final GraphicKind kind;
  final List<Offset> points;
  GraphicLayer layer;
  double width;

  /// The line to draw.
  List<Offset> get path {
    switch (kind) {
      case GraphicKind.line:
        return points;
      case GraphicKind.rect:
        final r = Rect.fromPoints(points[0], points[1]);
        return [r.topLeft, r.topRight, r.bottomRight, r.bottomLeft, r.topLeft];
      case GraphicKind.circle:
        final r = (points[1] - points[0]).distance;
        return [
          for (var i = 0; i <= 64; i++)
            points[0] + Offset(math.cos(i * math.pi / 32), math.sin(i * math.pi / 32)) * r,
        ];
      case GraphicKind.arc:
        return arcThrough(points[0], points[1], points[2]);
    }
  }

  @override
  Rect get bounds {
    final p = path;
    var r = Rect.fromPoints(p.first, p.first);
    for (final q in p) {
      r = r.expandToInclude(Rect.fromPoints(q, q));
    }
    return r;
  }

  @override
  void move(Offset d) {
    for (var i = 0; i < points.length; i++) {
      points[i] += d;
    }
  }

  @override
  Map<String, dynamic> toJson() => {
    ..._base('graphic'),
    'kind': kind.name,
    'layer': layer.name,
    'w': width,
    'pts': pointsToJson(points),
  };
  @override
  PcbGraphic copy(int id) => PcbGraphic(id, kind, points, layer: layer, width: width);
}

/// Points along the arc from [a] to [c] that passes through [b]. Falls back
/// to straight lines when the three are in line.
List<Offset> arcThrough(Offset a, Offset b, Offset c) {
  final d = 2 * (a.dx * (b.dy - c.dy) + b.dx * (c.dy - a.dy) + c.dx * (a.dy - b.dy));
  if (d.abs() < 1e-9) return [a, b, c];
  final a2 = a.distanceSquared, b2 = b.distanceSquared, c2 = c.distanceSquared;
  final centre = Offset(
    (a2 * (b.dy - c.dy) + b2 * (c.dy - a.dy) + c2 * (a.dy - b.dy)) / d,
    (a2 * (c.dx - b.dx) + b2 * (a.dx - c.dx) + c2 * (b.dx - a.dx)) / d,
  );
  final r = (a - centre).distance;
  double angle(Offset p) => math.atan2(p.dy - centre.dy, p.dx - centre.dx);
  double turn(double from, double to) => (to - from) % (2 * math.pi);
  final a0 = angle(a);
  var sweep = turn(a0, angle(c));
  if (turn(a0, angle(b)) > sweep) sweep -= 2 * math.pi;
  final n = math.max(8, (sweep.abs() / (math.pi / 32)).ceil());
  return [
    for (var i = 0; i <= n; i++)
      centre + Offset(math.cos(a0 + sweep * i / n), math.sin(a0 + sweep * i / n)) * r,
  ];
}

/// An area where no track, via or poured copper may go.
class PcbKeepout extends BoardItem {
  PcbKeepout(super.id, List<Offset> points) : points = List.of(points);
  final List<Offset> points;

  @override
  Rect get bounds {
    var r = Rect.fromPoints(points.first, points.first);
    for (final q in points) {
      r = r.expandToInclude(Rect.fromPoints(q, q));
    }
    return r;
  }

  @override
  void move(Offset d) {
    for (var i = 0; i < points.length; i++) {
      points[i] += d;
    }
  }

  @override
  Map<String, dynamic> toJson() => {..._base('keepout'), 'pts': pointsToJson(points)};
  @override
  PcbKeepout copy(int id) => PcbKeepout(id, points);
}

/// A measured distance drawn on the document layer.
class PcbDimension extends BoardItem {
  PcbDimension(super.id, this.a, this.b);
  Offset a, b;

  double get length => (b - a).distance;

  @override
  Rect get bounds => Rect.fromPoints(a, b).inflate(0.5);
  @override
  void move(Offset d) {
    a += d;
    b += d;
  }

  @override
  Map<String, dynamic> toJson() => {..._base('dimension'), 'pts': pointsToJson([a, b])};
  @override
  PcbDimension copy(int id) => PcbDimension(id, a, b);
}
