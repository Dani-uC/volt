import 'dart:math' as math;
import 'dart:ui' show Offset, Rect;

import '../voltSim/desktop/pcb_export.dart';
import 'pcb_footprints.dart';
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
  });

  final String ref;
  final String value;
  final String type;
  final Footprint footprint;
  double x;
  double y;

  /// Degrees clockwise: 0, 90, 180 or 270.
  int rotation;

  Offset _turn(double px, double py) {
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

/// The board: outline size, placed parts and which pad is on which net.
class PcbLayout {
  PcbLayout({this.width = 60, this.height = 40});

  double width;
  double height;
  final List<PlacedPart> parts = [];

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
    final h = <Object>[width, height];
    for (final p in parts) {
      h..add(p.ref)..add(p.x)..add(p.y)..add(p.rotation);
    }
    for (final t in tracks) {
      h..add(t.id)..add(t.layer)..add(t.width);
      for (final q in t.points) {
        h..add(q.dx)..add(q.dy);
      }
    }
    for (final v in vias) {
      h..add(v.id)..add(v.x)..add(v.y);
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
        ref: p.ref,
        value: p.value,
        type: p.component.def.type,
        footprint: fp,
        x: (k?['x'] is num) ? (k!['x'] as num).toDouble() : 0,
        y: (k?['y'] is num) ? (k!['y'] as num).toDouble() : 0,
        rotation: (k?['rot'] is num) ? ((k!['rot'] as num).round() ~/ 90 * 90) % 360 : 0,
      );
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
        if (t != null && liveNets.contains(t.net)) {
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
    final next = saved?['nextId'];
    layout._nextId = math.max(top + 1, next is num ? next.toInt() : 1);
    return layout;
  }

  Map<String, dynamic> toJson() => {
    'format': 'voltsim-pcb',
    'version': 1,
    'width': width,
    'height': height,
    'parts': [
      for (final p in parts)
        {'ref': p.ref, 'x': p.x, 'y': p.y, 'rot': p.rotation},
    ],
    'tracks': [for (final t in tracks) t.toJson()],
    'vias': [for (final v in vias) v.toJson()],
    'nextId': _nextId,
  };

  // ------------------------------------------------------------------
  // automatic placement
  // ------------------------------------------------------------------

  /// Puts every part in tidy rows (board grows taller if it must).
  void placeAll() => _shelfPlace(List.of(parts));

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
    final board = Rect.fromLTWH(0, 0, width, height);
    for (var i = 0; i < parts.length; i++) {
      final a = parts[i].bounds;
      if (a.left < board.left ||
          a.top < board.top ||
          a.right > board.right ||
          a.bottom > board.bottom) {
        bad.add(parts[i].ref);
      }
      for (var j = i + 1; j < parts.length; j++) {
        if (a.overlaps(parts[j].bounds)) {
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
    final r = partsBounds();
    final dx = margin - r.left, dy = margin - r.top;
    for (final p in parts) {
      p.x += dx;
      p.y += dy;
    }
    width = math.max(10, (r.width + 2 * margin).ceilToDouble());
    height = math.max(10, (r.height + 2 * margin).ceilToDouble());
  }
}
