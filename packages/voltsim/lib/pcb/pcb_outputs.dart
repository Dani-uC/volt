import 'dart:math' as math;
import 'dart:ui' show Offset;

import 'pcb_footprints.dart';
import 'pcb_gerber.dart';
import 'pcb_layout.dart';
import 'pcb_objects.dart';
import 'pcb_pour.dart';
import 'pcb_routing.dart';
import 'pcb_tools.dart';

/// Assembly and drawing exports: BOM, pick-and-place list and an SVG picture.
class PcbOutputs {
  PcbOutputs._();

  static String _csv(String s) => s.contains(RegExp('[",\n]')) ? '"${s.replaceAll('"', '""')}"' : s;

  /// JLCPCB-style bill of materials for the footprints actually on the board.
  static String bom(PcbLayout l) {
    final groups = <(String, String), List<String>>{};
    for (final p in l.parts) {
      groups.putIfAbsent((p.value, p.footprint.name), () => []).add(p.ref);
    }
    final b = StringBuffer('Comment,Designator,Footprint,Quantity,LCSC Part #\n');
    for (final e in groups.entries) {
      b.writeln('${_csv(e.key.$1)},${_csv(e.value.join(','))},${_csv(e.key.$2)},${e.value.length},');
    }
    return b.toString();
  }

  /// Centroid (pick-and-place) file. Same frame as the Gerbers: origin at
  /// the bottom-left corner, y up. Surface-mount parts only.
  static String placement(PcbLayout l) {
    final b = StringBuffer('Designator,Mid X,Mid Y,Layer,Rotation\n');
    for (final p in l.parts) {
      if (!p.footprint.hasSmdPads) continue;
      // The editor turns clockwise; assembly files count anti-clockwise.
      var rot = (360 - p.rotation) % 360;
      if (p.side == kBottomLayer) rot = (p.rotation + 180) % 360;
      b.writeln(
        '${_csv(p.ref)},${p.x.toStringAsFixed(3)}mm,${(l.height - p.y).toStringAsFixed(3)}mm,'
        '${p.side == kBottomLayer ? 'Bottom' : 'Top'},$rot',
      );
    }
    return b.toString();
  }

  /// The board as seen from one side, drawn at true size.
  static String svg(PcbLayout l, {int side = kTopLayer}) {
    String n(double v) => v.toStringAsFixed(3);
    String pts(List<Offset> p) => p.map((q) => '${n(q.dx)},${n(q.dy)}').join(' ');
    final b = StringBuffer()
      ..writeln(
        '<svg xmlns="http://www.w3.org/2000/svg" width="${n(l.width)}mm" height="${n(l.height)}mm" '
        'viewBox="0 0 ${n(l.width)} ${n(l.height)}">',
      );
    if (side == kBottomLayer) b.writeln('<g transform="translate(${n(l.width)} 0) scale(-1 1)">');
    void line(List<Offset> p, double w, String colour) => b.writeln(
      '<polyline points="${pts(p)}" fill="none" stroke="$colour" stroke-width="${n(w)}" '
      'stroke-linecap="round" stroke-linejoin="round"/>',
    );
    void dot(Offset c, double r, String colour) =>
        b.writeln('<circle cx="${n(c.dx)}" cy="${n(c.dy)}" r="${n(r)}" fill="$colour"/>');

    b.writeln('<polygon points="${pts(l.outline)}" fill="#0e5a36"/>');
    const copper = '#1f8f58', gold = '#d8b04a', white = '#f4f4f4', hole = '#111111';
    for (final f in PourFiller.fill(l)) {
      if (f.pour.layer != side) continue;
      for (final r in f.rects) {
        b.writeln(
          '<rect x="${n(r.left)}" y="${n(r.top)}" width="${n(r.width)}" height="${n(r.height)}" fill="#17794a"/>',
        );
      }
    }
    for (final t in l.tracks) {
      if (t.layer == side) line(t.points, t.width, copper);
    }
    for (final d in PcbTools.teardrops(l)) {
      if (d.layer == side) b.writeln('<polygon points="${pts(d.points)}" fill="$copper"/>');
    }
    for (final v in l.vias) {
      dot(v.at, v.diameter / 2, copper);
      dot(v.at, v.drill / 2, hole);
    }
    for (final part in l.parts) {
      for (final pad in part.footprint.pads) {
        if (!pad.isThrough && part.side != side) continue;
        final c = part.padPosition(pad);
        final quarter = (part.rotation ~/ 90).isOdd;
        final w = quarter ? pad.h : pad.w, h = quarter ? pad.w : pad.h;
        if (pad.shape == PadShape.circle) {
          dot(c, math.min(w, h) / 2, gold);
        } else {
          final radius = pad.shape == PadShape.oval ? math.min(w, h) / 2 : 0.0;
          b.writeln(
            '<rect x="${n(c.dx - w / 2)}" y="${n(c.dy - h / 2)}" width="${n(w)}" height="${n(h)}" '
            'rx="${n(radius)}" fill="$gold"/>',
          );
        }
        if (pad.isThrough) dot(c, pad.drill / 2, hole);
      }
    }
    for (final stroke in GerberExport.silkStrokes(l, side)) {
      line(stroke.$1, stroke.$2, white);
    }
    for (final h in l.items.whereType<PcbHole>()) {
      dot(h.at, h.diameter / 2, hole);
    }
    if (side == kBottomLayer) b.writeln('</g>');
    b.writeln('</svg>');
    return b.toString();
  }
}
