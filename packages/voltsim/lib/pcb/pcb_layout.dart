import 'dart:math' as math;
import 'dart:ui' show Offset, Rect;

import '../voltSim/desktop/pcb_export.dart';
import 'pcb_footprints.dart';
import 'pcb_objects.dart';
import 'pcb_routing.dart';

/// One part sitting on the board. Positions are in millimetres, y down,
/// measured from the board's top-left corner.
class PlacedPart {
  PlacedPart({
    required this.ref,
    required this.value,
    required this.type,
    required this.footprint,
    required this.x,
    required this.y,
    this.rotation = 0,
    this.side = kTopLayer,
    this.locked = false,
  }) : defaultFootprint = footprint;

  final String ref;
  final String value;
  final String type;
  Footprint footprint;

  /// The footprint the circuit asked for.
  final Footprint defaultFootprint;

  /// [kTopLayer] or [kBottomLayer]. A bottom-side part is mirrored.
  int side;
  bool locked;
  double x;
  double y;

  /// Degrees clockwise: 0, 90, 180 or 270.
  int rotation;

  Offset _turn(double px, double py) {
    if (side == kBottomLayer) px = -px;
    switch (((rotation % 360) + 360) % 360) {
      case 90:
        return Offset(-py, px);
      case 180:
        return Offset(-px, -py);
      case 270:
        return Offset(py, -px);
      default:
        return Offset(px, py);
    }
  }

  /// Where a pad centre lies on the board.
  Offset padPosition(PcbPad p) {
    final r = _turn(p.x, p.y);
    return Offset(x + r.dx, y + r.dy);
  }

  /// Keep-out rectangle on the board (turned with the part).
  Rect get bounds {
    final quarter = (rotation ~/ 90).isOdd;
    final hw = quarter ? footprint.halfH : footprint.halfW;
    final hh = quarter ? footprint.halfW : footprint.halfH;
    return Rect.fromLTRB(x - hw, y - hh, x + hw, y + hh);
  }

  void rotate90() => rotation = (rotation + 90) % 360;

  Offset turnPoint(double px, double py) => _turn(px, py);
}

/// The outline of the board.
enum BoardShape { rectangle, rounded, circle, custom }

/// The board: outline size, placed parts and which pad is on which net.
class PcbLayout {
  PcbLayout({this.width = 60, this.height = 40});

  double width;
  double height;
  final List<PlacedPart> parts = [];

  BoardShape shape = BoardShape.rectangle;

  /// Corners of a [BoardShape.custom] board.
  final List<Offset> customOutline = [];

  /// Copper pours, filled in the order they were added.
  final List<PcbPour> pours = [];

  /// Holes, text, drawings, keep-outs and dimensions.
  final List<BoardItem> items = [];

  Iterable<PcbHole> get holes => items.whereType<PcbHole>();
  Iterable<PcbKeepout> get keepouts => items.whereType<PcbKeepout>();

  /// Number of copper layers: 2, 4, 6 or 8.
  int copperLayers = 2;

  /// Top first, bottom last.
  List<int> get stack => layerStack(copperLayers);

  /// Changes the layer count. Tracks and pours on layers that no longer
  /// exist are removed.
  void setCopperLayers(int count) {
    copperLayers = count.clamp(2, kMaxLayers);
    tracks.removeWhere((t) => t.layer >= copperLayers);
    pours.removeWhere((q) => q.layer >= copperLayers);
  }

  /// Manufacturing limits for this board.
  DesignRules rules = const DesignRules();

  /// Preferred track width per net (mm).
  final Map<String, double> netWidths = {};

  /// Smooth the joint where a track meets a pad or via.
  bool teardrops = false;

  /// The point shown as 0,0 in the editor.
  Offset canvasOrigin = Offset.zero;

  /// The board edge as a closed polygon.
  List<Offset> get outline {
    final w = width, h = height;
    switch (shape) {
      case BoardShape.custom:
        if (customOutline.length >= 3) return customOutline;
      case BoardShape.circle:
        return [
          for (var i = 0; i < 64; i++)
            Offset(
              w / 2 + w / 2 * math.cos(i * math.pi / 32),
              h / 2 + h / 2 * math.sin(i * math.pi / 32),
            ),
        ];
      case BoardShape.rounded:
        final r = math.min(3.0, math.min(w, h) / 4);
        List<Offset> arc(double cx, double cy, int quarter) => [
          for (var i = 0; i <= 8; i++)
            Offset(
              cx + r * math.cos((quarter + i / 8) * math.pi / 2),
              cy + r * math.sin((quarter + i / 8) * math.pi / 2),
            ),
        ];
        return [
          ...arc(w - r, h - r, 0),
          ...arc(r, h - r, 1),
          ...arc(r, r, 2),
          ...arc(w - r, r, 3),
        ];
      case BoardShape.rectangle:
        break;
    }
    return [Offset.zero, Offset(w, 0), Offset(w, h), Offset(0, h)];
  }

  /// True when the whole of [r] is on the board.
  bool containsRect(Rect r) {
    final o = outline;
    final c = r.deflate(1e-6);
    for (final p in [c.topLeft, c.topRight, c.bottomRight, c.bottomLeft]) {
      if (!pointInPolygon(p, o)) return false;
    }
    for (var i = 0; i < o.length; i++) {
      if (distSegRect(o[i], o[(i + 1) % o.length], c) == 0) return false;
    }
    return true;
  }

  /// Makes [points] the board edge. Everything is shifted if needed so that
  /// no corner has a negative position.
  void setCustomOutline(List<Offset> points) {
    if (points.length < 3) return;
    var minX = points.first.dx, minY = points.first.dy;
    for (final p in points) {
      minX = math.min(minX, p.dx);
      minY = math.min(minY, p.dy);
    }
    final d = Offset(math.max(0.0, -minX), math.max(0.0, -minY));
    if (d != Offset.zero) _translate(d);
    customOutline
      ..clear()
      ..addAll([for (final p in points) p + d]);
    shape = BoardShape.custom;
    width = customOutline.map((p) => p.dx).reduce(math.max);
    height = customOutline.map((p) => p.dy).reduce(math.max);
  }

  void _translate(Offset d) {
    for (final p in parts) {
      p.x += d.dx;
      p.y += d.dy;
    }
    for (final t in tracks) {
      for (var i = 0; i < t.points.length; i++) {
        t.points[i] += d;
      }
    }
    for (final v in vias) {
      v.x += d.dx;
      v.y += d.dy;
    }
    for (final q in pours) {
      for (var i = 0; i < q.points.length; i++) {
        q.points[i] += d;
      }
    }
    for (final i in items) {
      i.move(d);
    }
    canvasOrigin += d;
  }

  /// Copper tracks and vias drawn by the user.
  final List<PcbTrack> tracks = [];
  final List<PcbVia> vias = [];
  int _nextId = 1;

  /// A fresh id for a track or via.
  int newId() => _nextId++;

  /// Removes every track and via.
  void clearRouting() {
    tracks.clear();
    vias.clear();
  }

  /// Changes whenever a part, track or via moves or changes, so results that
  /// depend on them can be reused until then.
  int get signature {
    final h = <Object>[width, height, shape.index];
    for (final p in customOutline) {
      h..add(p.dx)..add(p.dy);
    }
    for (final q in pours) {
      h..add(q.id)..add(q.layer)..add(q.net);
      for (final p in q.points) {
        h..add(p.dx)..add(p.dy);
      }
    }
    for (final p in parts) {
      h..add(p.ref)..add(p.x)..add(p.y)..add(p.rotation)..add(p.side)..add(p.footprint.name);
    }
    for (final i in items) {
      if (i is PcbHole) h..add(i.at)..add(i.diameter);
      if (i is PcbKeepout) h.addAll(i.points);
    }
    h
      ..add(teardrops)
      ..add(copperLayers)
      ..add(rules.clearance)
      ..add(rules.edgeClearance);
    for (final t in tracks) {
      h..add(t.id)..add(t.layer)..add(t.width);
      for (final q in t.points) {
        h..add(q.dx)..add(q.dy);
      }
    }
    for (final v in vias) {
      h..add(v.id)..add(v.x)..add(v.y)..add(v.diameter)..add(v.drill);
    }
    return Object.hashAll(h);
  }

  /// "R1/2" -> net name.
  final Map<String, String> padNet = {};

  /// Net name -> (ref, pad) pairs, only nets with two or more pads.
  final Map<String, List<MapEntry<String, String>>> nets = {};

  PlacedPart? partByRef(String ref) {
    for (final p in parts) {
      if (p.ref == ref) return p;
    }
    return null;
  }

  // ------------------------------------------------------------------
  // building from the circuit
  // ------------------------------------------------------------------

  /// Builds a layout from [design]. [saved] (from [toJson]) restores the
  /// board size and the positions of parts that still exist; the rest are
  /// placed automatically.
  static PcbLayout fromDesign(PcbDesign design, {Map<String, dynamic>? saved}) {
    final layout = PcbLayout();
    final w = saved?['width'];
    final h = saved?['height'];
    if (w is num && w > 5) layout.width = w.toDouble();
    if (h is num && h > 5) layout.height = h.toDouble();

    layout._readShape(saved);

    final extrasTop = layout._readExtras(saved);

    final known = <String, Map<String, dynamic>>{};
    final list = saved?['parts'];
    if (list is List) {
      for (final e in list) {
        if (e is Map && e['ref'] is String) {
          known[e['ref'] as String] = Map<String, dynamic>.from(e);
        }
      }
    }

    final fresh = <PlacedPart>[];
    for (final p in design.parts) {
      final fp = footprintFor(
        p.kicadFootprint,
        padCount: p.component.def.pins.length,
      );
      final k = known[p.ref];
      final part = PlacedPart(
        side: k?['side'] == kBottomLayer ? kBottomLayer : kTopLayer,
        locked: k?['locked'] == true,
        ref: p.ref,
        value: p.value,
        type: p.component.def.type,
        footprint: fp,
        x: (k?['x'] is num) ? (k!['x'] as num).toDouble() : 0,
        y: (k?['y'] is num) ? (k!['y'] as num).toDouble() : 0,
        rotation: (k?['rot'] is num) ? ((k!['rot'] as num).round() ~/ 90 * 90) % 360 : 0,
      );
      layout._applyFootprint(part, k?['fp']);
      layout.parts.add(part);
      if (k == null) fresh.add(part);
    }

    for (final n in design.nets) {
      if (n.nodes.length >= 2) {
        layout.nets[n.name] = List.of(n.nodes);
      }
      for (final e in n.nodes) {
        layout.padNet['${e.key}/${e.value}'] = n.name;
      }
    }

    if (fresh.isNotEmpty) layout._shelfPlace(fresh);

    // Tracks and vias come back only while their net still exists.
    final liveNets = layout.padNet.values.toSet();
    var top = 0;
    final savedTracks = saved?['tracks'];
    if (savedTracks is List) {
      for (final e in savedTracks) {
        final t = PcbTrack.fromJson(e);
        if (t != null && liveNets.contains(t.net) && t.layer < layout.copperLayers) {
          layout.tracks.add(t);
          top = math.max(top, t.id);
        }
      }
    }
    final savedVias = saved?['vias'];
    if (savedVias is List) {
      for (final e in savedVias) {
        final v = PcbVia.fromJson(e);
        if (v != null && liveNets.contains(v.net)) {
          layout.vias.add(v);
          top = math.max(top, v.id);
        }
      }
    }
    final savedPours = saved?['pours'];
    if (savedPours is List) {
      for (final e in savedPours) {
        final q = PcbPour.fromJson(e);
        if (q != null && liveNets.contains(q.net) && q.layer < layout.copperLayers) {
          layout.pours.add(q);
          top = math.max(top, q.id);
        }
      }
    }
    top = math.max(top, extrasTop);
    final next = saved?['nextId'];
    layout._nextId = math.max(top + 1, next is num ? next.toInt() : 1);
    return layout;
  }

  void _applyFootprint(PlacedPart part, Object? name) {
    final fp = name is String ? footprintByName(name) : null;
    final needed = part.defaultFootprint.pads.map((p) => p.number);
    part.footprint = fp != null && fp.covers(needed) ? fp : part.defaultFootprint;
  }

  /// Reads items, rules and settings; returns the largest item id.
  int _readExtras(Map<String, dynamic>? saved) {
    var top = 0;
    items.clear();
    final list = saved?['items'];
    if (list is List) {
      for (final e in list) {
        final item = BoardItem.fromJson(e);
        if (item != null) {
          items.add(item);
          top = math.max(top, item.id);
        }
      }
    }
    final n = saved?['layers'];
    copperLayers = n is num ? n.toInt().clamp(2, kMaxLayers) : 2;
    rules = DesignRules.fromJson(saved?['rules']);
    netWidths.clear();
    final widths = saved?['netWidths'];
    if (widths is Map) {
      for (final e in widths.entries) {
        final w = e.value;
        if (w is num && w > 0) netWidths['${e.key}'] = w.toDouble();
      }
    }
    teardrops = saved?['teardrops'] == true;
    final o = pointsFromJson([saved?['origin']]);
    canvasOrigin = o.isEmpty ? Offset.zero : o.first;
    return top;
  }

  void _readShape(Map<String, dynamic>? saved) {
    final s = saved?['shape'];
    shape = BoardShape.values.firstWhere((v) => v.name == s, orElse: () => BoardShape.rectangle);
    customOutline.clear();
    final pts = saved?['outline'];
    if (pts is List) {
      for (final p in pts) {
        if (p is List && p.length >= 2 && p[0] is num && p[1] is num) {
          customOutline.add(Offset((p[0] as num).toDouble(), (p[1] as num).toDouble()));
        }
      }
    }
  }

  /// Puts back a state made by [toJson] of this same board (undo and redo).
  void restore(Map<String, dynamic> saved) {
    width = (saved['width'] as num).toDouble();
    height = (saved['height'] as num).toDouble();
    _readShape(saved);
    for (final e in saved['parts'] as List) {
      final p = partByRef((e as Map)['ref'] as String);
      if (p == null) continue;
      p.x = (e['x'] as num).toDouble();
      p.y = (e['y'] as num).toDouble();
      p.rotation = (e['rot'] as num).toInt();
      p.side = e['side'] == kBottomLayer ? kBottomLayer : kTopLayer;
      p.locked = e['locked'] == true;
      _applyFootprint(p, e['fp']);
    }
    _readExtras(saved);
    tracks
      ..clear()
      ..addAll((saved['tracks'] as List).map(PcbTrack.fromJson).whereType<PcbTrack>());
    vias
      ..clear()
      ..addAll((saved['vias'] as List).map(PcbVia.fromJson).whereType<PcbVia>());
    pours
      ..clear()
      ..addAll((saved['pours'] as List).map(PcbPour.fromJson).whereType<PcbPour>());
  }

  Map<String, dynamic> toJson() => {
    'shape': shape.name,
    'outline': [
      for (final p in customOutline) [p.dx, p.dy],
    ],
    'pours': [for (final q in pours) q.toJson()],
    'format': 'voltsim-pcb',
    'version': 1,
    'width': width,
    'height': height,
    'parts': [
      for (final p in parts)
        {
          'ref': p.ref,
          'x': p.x,
          'y': p.y,
          'rot': p.rotation,
          if (p.side == kBottomLayer) 'side': p.side,
          if (p.locked) 'locked': true,
          if (p.footprint.name != p.defaultFootprint.name) 'fp': p.footprint.name,
        },
    ],
    'tracks': [for (final t in tracks) t.toJson()],
    'vias': [for (final v in vias) v.toJson()],
    'layers': copperLayers,
    'items': [for (final i in items) i.toJson()],
    'rules': rules.toJson(),
    'netWidths': {...netWidths},
    'teardrops': teardrops,
    'origin': [canvasOrigin.dx, canvasOrigin.dy],
    'nextId': _nextId,
  };

  // ------------------------------------------------------------------
  // automatic placement
  // ------------------------------------------------------------------

  /// Puts every part in tidy rows (board grows taller if it must).
  void placeAll() => _shelfPlace([
    for (final p in parts)
      if (!p.locked) p,
  ]);

  void _shelfPlace(List<PlacedPart> list) {
    const margin = 4.0;
    const gap = 3.0;
    // Bigger parts first so rows pack neatly.
    final order = List.of(list)
      ..sort((a, b) {
        final c = (b.bounds.height).compareTo(a.bounds.height);
        return c != 0 ? c : a.ref.compareTo(b.ref);
      });
    var x = margin, y = margin, rowH = 0.0;
    for (final p in order) {
      final w = p.bounds.width, h = p.bounds.height;
      if (x + w > width - margin && x > margin) {
        x = margin;
        y += rowH + gap;
        rowH = 0;
      }
      p.x = x + w / 2;
      p.y = y + h / 2;
      x += w + gap;
      if (h > rowH) rowH = h;
    }
    final needed = y + rowH + margin;
    if (needed > height) height = (needed / 5).ceil() * 5.0;
  }

  // ------------------------------------------------------------------
  // geometry helpers
  // ------------------------------------------------------------------

  /// Refs of parts whose keep-out areas overlap another's, or that stick out
  /// of the board.
  Set<String> problemRefs() {
    final bad = <String>{};
    for (var i = 0; i < parts.length; i++) {
      final a = parts[i].bounds;
      if (!containsRect(a)) {
        bad.add(parts[i].ref);
      }
      for (var j = i + 1; j < parts.length; j++) {
        final sameSide = parts[i].side == parts[j].side ||
            parts[i].footprint.hasThroughPads ||
            parts[j].footprint.hasThroughPads;
        if (sameSide && a.overlaps(parts[j].bounds)) {
          bad
            ..add(parts[i].ref)
            ..add(parts[j].ref);
        }
      }
    }
    return bad;
  }

  /// Straight "air wires" joining the pads of each net by a shortest
  /// spanning tree, so the shortest connections show where tracks go.
  List<(Offset, Offset, String)> ratsnest() {
    final lines = <(Offset, Offset, String)>[];
    for (final e in nets.entries) {
      final pts = <Offset>[];
      for (final node in e.value) {
        final part = partByRef(node.key);
        if (part == null) continue;
        for (final pad in part.footprint.pads) {
          if (pad.number == node.value) pts.add(part.padPosition(pad));
        }
      }
      if (pts.length < 2) continue;
      final inTree = <int>{0};
      while (inTree.length < pts.length) {
        var bestA = -1, bestB = -1;
        var best = double.infinity;
        for (final a in inTree) {
          for (var b = 0; b < pts.length; b++) {
            if (inTree.contains(b)) continue;
            final d = (pts[a] - pts[b]).distanceSquared;
            if (d < best) {
              best = d;
              bestA = a;
              bestB = b;
            }
          }
        }
        inTree.add(bestB);
        lines.add((pts[bestA], pts[bestB], e.key));
      }
    }
    return lines;
  }

  /// Shortest total air-wire length in mm (a rough measure of a good layout).
  double ratsnestLength() {
    var sum = 0.0;
    for (final l in ratsnest()) {
      sum += (l.$1 - l.$2).distance;
    }
    return sum;
  }

  /// Rounds [v] to the nearest multiple of [grid].
  static double snap(double v, double grid) =>
      grid <= 0 ? v : (v / grid).roundToDouble() * grid;

  /// Largest board extent needed by the current parts (mm), for "fit board".
  Rect partsBounds() {
    if (parts.isEmpty) return Rect.fromLTWH(0, 0, width, height);
    var r = parts.first.bounds;
    for (final p in parts) {
      r = r.expandToInclude(p.bounds);
    }
    return r;
  }

  /// Minimum board that holds all parts with a [margin] around them.
  void fitBoardToParts({double margin = 4}) {
    if (shape == BoardShape.custom) return; // drawn by hand: leave it
    final r = partsBounds();
    if (shape == BoardShape.circle) {
      final d = (Offset(r.width, r.height).distance + 2 * margin).ceilToDouble();
      _translate(Offset(d / 2, d / 2) - r.center);
      width = height = d;
      return;
    }
    final dx = margin - r.left, dy = margin - r.top;
    _translate(Offset(dx, dy));
    width = math.max(10, (r.width + 2 * margin).ceilToDouble());
    height = math.max(10, (r.height + 2 * margin).ceilToDouble());
  }
}
