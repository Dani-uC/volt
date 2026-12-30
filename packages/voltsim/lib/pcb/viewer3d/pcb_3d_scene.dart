import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' show Offset;

import '../pcb_drc.dart';
import '../pcb_gerber.dart';
import '../pcb_layout.dart';
import '../pcb_pour.dart';
import '../pcb_routing.dart';

/// Turns a board layout into the scene description the 3D engine reads:
/// copper, mask openings, silkscreen and holes as flat shapes (millimetres,
/// editor frame with y down), plus the parts with their pad positions.
class Pcb3dScene {
  Pcb3dScene._();

  static const double thickness = 1.6;
  static const double maskMargin = 0.05;
  static const double silkRadius = 0.075;

  static Map<String, List<List<double>>> _shapes() => {
    'caps': <List<double>>[],
    'rects': <List<double>>[],
    'pour': <List<double>>[],
  };

  static void _add(
    Map<String, List<List<double>>> to,
    CopperShape s, {
    double grow = 0,
  }) {
    final box = s.box;
    if (box != null) {
      to['rects']!.add([
        box.left - grow,
        box.top - grow,
        box.right + grow,
        box.bottom + grow,
      ]);
    } else {
      to['caps']!.add([s.a.dx, s.a.dy, s.b.dx, s.b.dy, s.r + grow]);
    }
  }

  static String build(PcbLayout l, {bool showComponents = true}) {
    final cuTop = _shapes(), cuBot = _shapes();
    final openTop = _shapes(), openBot = _shapes();
    final silk = _shapes();
    final holes = <List<double>>[];
    final parts = <Map<String, Object>>[];

    for (final part in l.parts) {
      final pads = <List<double>>[];
      for (final pad in part.footprint.pads) {
        final shape = PcbDrc.padShape(part, pad);
        final at = part.padPosition(pad);
        if (pad.isThrough || part.side != kBottomLayer) {
          _add(cuTop, shape);
          _add(openTop, shape, grow: maskMargin);
        } else {
          _add(cuBot, shape);
          _add(openBot, shape, grow: maskMargin);
        }
        if (pad.isThrough) {
          _add(cuBot, shape);
          _add(openBot, shape, grow: maskMargin);
          holes.add([at.dx, at.dy, pad.drill]);
        }
        pads.add([at.dx, at.dy, pad.drill, pad.w, pad.h]);
      }
      parts.add({
        'ref': part.ref,
        'fp': part.footprint.name,
        'value': part.value,
        'rot': part.rotation,
        'x': part.x,
        'y': part.y,
        'pads': pads,
        'mark': [
          for (final line in GerberExport.textLines(part.value, Offset.zero, 1.0))
            for (var i = 1; i < line.length; i++)
              [line[i - 1].dx, line[i - 1].dy, line[i].dx, line[i].dy],
        ],
      });

      // Silkscreen: part outline and name.
      for (final s in part.footprint.lines) {
        final a = part.turnPoint(s.x1, s.y1), b = part.turnPoint(s.x2, s.y2);
        silk['caps']!.add([
          part.x + a.dx,
          part.y + a.dy,
          part.x + b.dx,
          part.y + b.dy,
          silkRadius,
        ]);
      }
      for (final c in part.footprint.circles) {
        final m = part.turnPoint(c.cx, c.cy);
        final cx = part.x + m.dx, cy = part.y + m.dy;
        const n = 32;
        for (var i = 0; i < n; i++) {
          final a0 = i * 2 * math.pi / n, a1 = (i + 1) * 2 * math.pi / n;
          silk['caps']!.add([
            cx + math.cos(a0) * c.r,
            cy + math.sin(a0) * c.r,
            cx + math.cos(a1) * c.r,
            cy + math.sin(a1) * c.r,
            silkRadius,
          ]);
        }
      }
      final ty = math.max(GerberExport.textHeight, part.bounds.top - 0.9);
      for (final line in GerberExport.textLines(
        part.ref,
        Offset(part.x, ty),
        GerberExport.textHeight,
      )) {
        for (var i = 1; i < line.length; i++) {
          silk['caps']!.add([
            line[i - 1].dx,
            line[i - 1].dy,
            line[i].dx,
            line[i].dy,
            silkRadius,
          ]);
        }
      }
    }

    for (final t in l.tracks) {
      // Inner layers are hidden inside the board.
      if (t.layer > kBottomLayer) continue;
      final target = t.layer == kBottomLayer ? cuBot : cuTop;
      for (var i = 1; i < t.points.length; i++) {
        target['caps']!.add([
          t.points[i - 1].dx,
          t.points[i - 1].dy,
          t.points[i].dx,
          t.points[i].dy,
          t.width / 2,
        ]);
      }
    }
    for (final v in l.vias) {
      final cap = [v.x, v.y, v.x, v.y, v.diameter / 2];
      cuTop['caps']!.add(cap);
      cuBot['caps']!.add(cap);
      holes.add([v.x, v.y, v.drill]);
    }

    for (final f in PourFiller.fill(l)) {
      if (f.pour.layer > kBottomLayer) continue;
      final target = f.pour.layer == kBottomLayer ? cuBot : cuTop;
      for (final r in f.rects) {
        target['pour']!.add([r.left, r.top, r.right, r.bottom]);
      }
    }

    return jsonEncode({
      'outline': [
        for (final p in l.outline) [p.dx, p.dy],
      ],
      'w': l.width,
      'h': l.height,
      't': thickness,
      'cu_top': {...cuTop, 'pour_cell': PourFiller.cellSize(l)},
      'cu_bot': {...cuBot, 'pour_cell': PourFiller.cellSize(l)},
      'open_top': openTop,
      'open_bot': openBot,
      'silk': silk,
      'holes': holes,
      'parts': showComponents ? parts : const <Map<String, Object>>[],
    });
  }
}
