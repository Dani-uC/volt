import 'dart:math' as math;
import 'dart:ui' show Offset, Rect;

import 'pcb_footprints.dart';
import 'pcb_layout.dart';
import 'pcb_objects.dart';
import 'pcb_pour.dart';
import 'pcb_routing.dart';
import 'pcb_tools.dart';

/// One output file: a name and its text.
class FabFile {
  const FabFile(this.name, this.text);
  final String name;
  final String text;
}

/// Writes the files a board maker wants for a 2-layer board: Gerber (RS-274X
/// with X2 attributes) for copper, solder mask, silkscreen and the board
/// outline, plus an Excellon drill file. Pure Dart, so it can be tested.
///
/// All coordinates are millimetres with the origin at the board's bottom-left
/// corner and y pointing up, which is what fabs expect. The editor works
/// with y pointing down, so every y is flipped on the way out.
class GerberExport {
  GerberExport._();

  /// Mask openings are this much bigger than the pad on every side (mm).
  static const maskMargin = 0.05;

  /// Silkscreen line width (mm).
  static const silkWidth = 0.15;

  /// Designator text height (mm).
  static const textHeight = 1.0;

  static List<FabFile> build(PcbLayout l, String stem) {
    bool smdOn(int side) => l.parts.any((p) => p.side == side && p.footprint.hasSmdPads);
    return [
      FabFile('$stem-F_Cu.gtl', _copper(l, kTopLayer)),
      FabFile('$stem-B_Cu.gbl', _copper(l, kBottomLayer)),
      FabFile('$stem-F_Mask.gts', _mask(l, kTopLayer)),
      FabFile('$stem-B_Mask.gbs', _mask(l, kBottomLayer)),
      FabFile('$stem-F_Silkscreen.gto', _silk(l, kTopLayer)),
      FabFile('$stem-Edge_Cuts.gm1', _outline(l)),
      FabFile('$stem-PTH.drl', drill(l)),
      // Only written when there is something on them.
      for (var z = 2; z < l.copperLayers; z++)
        FabFile('$stem-In${z - 1}_Cu.g$z', _copper(l, z)),
      if (silkStrokes(l, kBottomLayer).isNotEmpty)
        FabFile('$stem-B_Silkscreen.gbo', _silk(l, kBottomLayer)),
      if (smdOn(kTopLayer)) FabFile('$stem-F_Paste.gtp', _paste(l, kTopLayer)),
      if (smdOn(kBottomLayer)) FabFile('$stem-B_Paste.gbp', _paste(l, kBottomLayer)),
      if (l.holes.isNotEmpty) FabFile('$stem-NPTH.drl', drill(l, plated: false)),
    ];
  }

  /// Whether a pad has copper on [layer].
  static bool _padOn(PlacedPart part, PcbPad pad, int layer) => pad.isThrough || part.side == layer;


  static String _paste(PcbLayout l, int layer) {
    final g = _Gerber(l.height, layer == kTopLayer ? 'Paste,Top' : 'Paste,Bot', 'Positive');
    for (final part in l.parts) {
      for (final pad in part.footprint.pads) {
        if (!pad.isThrough && part.side == layer) g.flashPad(part, pad, 0);
      }
    }
    return g.finish();
  }

  /// Everything printed on one side: (polyline, width) in board mm.
  static List<(List<Offset>, double)> silkStrokes(PcbLayout l, int side) {
    final out = <(List<Offset>, double)>[];
    final mirror = side == kBottomLayer;
    void words(String text, Offset at, double height, int rotation) {
      for (final line in textLines(text, at, height)) {
        out.add((
          [for (final p in line) turnText(p, at, rotation, mirror)],
          math.max(silkWidth, height * 0.1),
        ));
      }
    }

    for (final p in l.parts) {
      if (p.side != side) continue;
      for (final s in p.footprint.lines) {
        final a = p.turnPoint(s.x1, s.y1), b = p.turnPoint(s.x2, s.y2);
        out.add(([Offset(p.x + a.dx, p.y + a.dy), Offset(p.x + b.dx, p.y + b.dy)], silkWidth));
      }
      for (final c in p.footprint.circles) {
        final m = p.turnPoint(c.cx, c.cy);
        final centre = Offset(p.x + m.dx, p.y + m.dy);
        out.add((
          [
            for (var i = 0; i <= 32; i++)
              centre + Offset(math.cos(i * math.pi / 16), math.sin(i * math.pi / 16)) * c.r,
          ],
          silkWidth,
        ));
      }
      // Designator above the part, kept on the board.
      words(p.ref, Offset(p.x, math.max(textHeight, p.bounds.top - 0.9)), textHeight, 0);
    }
    final layer = mirror ? GraphicLayer.bottomSilk : GraphicLayer.topSilk;
    for (final i in l.items) {
      if (i is PcbGraphic && i.layer == layer) out.add((i.path, i.width));
      if (i is PcbText && i.layer == layer) words(i.text, i.at, i.height, i.rotation);
    }
    return out;
  }

  /// Turns (and mirrors, for the bottom side) a point of a text around [at].
  static Offset turnText(Offset p, Offset at, int rotation, bool mirror) {
    var d = p - at;
    if (mirror) d = Offset(-d.dx, d.dy);
    final r = switch (rotation % 360) {
      90 => Offset(-d.dy, d.dx),
      180 => -d,
      270 => Offset(d.dy, -d.dx),
      _ => d,
    };
    return at + r;
  }

  // ------------------------------------------------------------------
  // layers
  // ------------------------------------------------------------------

  static String _copper(PcbLayout l, int layer) {
    final g = _Gerber(
      l.height,
      switch (layer) {
        kTopLayer => 'Copper,L1,Top',
        kBottomLayer => 'Copper,L${l.copperLayers},Bot',
        _ => 'Copper,L$layer,Inr',
      },
      'Positive',
    );
    for (final f in PourFiller.fill(l)) {
      if (f.pour.layer != layer) continue;
      for (final r in f.rects) {
        g.region(r);
      }
    }
    for (final part in l.parts) {
      for (final pad in part.footprint.pads) {
        if (!_padOn(part, pad, layer)) continue;
        g.flashPad(part, pad, 0);
      }
    }
    for (final v in l.vias) {
      g.flash('C,${_f(v.diameter)}', v.at);
    }
    for (final d in PcbTools.teardrops(l)) {
      if (d.layer == layer) g.polygon(d.points);
    }
    for (final t in l.tracks) {
      if (t.layer != layer) continue;
      g.stroke('C,${_f(t.width)}', t.points);
    }
    return g.finish();
  }

  static String _mask(PcbLayout l, int layer) {
    // In a mask file the drawn shapes are the openings in the green coating.
    final g = _Gerber(
      l.height,
      layer == kTopLayer ? 'Soldermask,Top' : 'Soldermask,Bot',
      'Negative',
    );
    for (final part in l.parts) {
      for (final pad in part.footprint.pads) {
        if (!_padOn(part, pad, layer)) continue;
        g.flashPad(part, pad, maskMargin);
      }
    }
    // Vias are left covered (tented), so they have no opening.
    return g.finish();
  }

  static String _silk(PcbLayout l, int side) {
    final g = _Gerber(l.height, side == kTopLayer ? 'Legend,Top' : 'Legend,Bot', 'Positive');
    for (final (points, width) in silkStrokes(l, side)) {
      g.stroke('C,${_f(width)}', points);
    }
    return g.finish();
  }

  static String _outline(PcbLayout l) {
    final g = _Gerber(l.height, 'Profile,NP', 'Positive');
    final o = l.outline;
    g.stroke('C,0.100000', [...o, o.first]);
    return g.finish();
  }

  // ------------------------------------------------------------------
  // drill file (Excellon)
  // ------------------------------------------------------------------

  static String drill(PcbLayout l, {bool plated = true}) {
    final holes = <int, List<Offset>>{}; // diameter in microns -> positions
    void add(double d, Offset at) {
      if (d <= 0) return;
      holes.putIfAbsent((d * 1000).round(), () => []).add(at);
    }

    if (plated) {
      for (final part in l.parts) {
        for (final pad in part.footprint.pads) {
          add(pad.drill, part.padPosition(pad));
        }
      }
      for (final v in l.vias) {
        add(v.drill, v.at);
      }
    } else {
      for (final h in l.holes) {
        add(h.diameter, h.at);
      }
    }
    final sizes = holes.keys.toList()..sort();
    final b = StringBuffer()
      ..writeln('M48')
      ..writeln('; DRILL file generated by VoltSim Desktop')
      ..writeln('; #@! TF.GenerationSoftware,VoltSim,VoltSim Desktop')
      ..writeln('; #@! TF.FileFunction,${plated ? 'Plated,1,${l.copperLayers},PTH' : 'NonPlated,1,${l.copperLayers},NPTH'}')
      ..writeln('; FORMAT={-:-/ absolute / metric / decimal}')
      ..writeln('FMAT,2')
      ..writeln('METRIC,TZ');
    for (var i = 0; i < sizes.length; i++) {
      b.writeln('T${i + 1}C${(sizes[i] / 1000).toStringAsFixed(3)}');
    }
    b
      ..writeln('%')
      ..writeln('G90')
      ..writeln('G05');
    for (var i = 0; i < sizes.length; i++) {
      b.writeln('T${i + 1}');
      for (final p in holes[sizes[i]]!) {
        b.writeln('X${_d(p.dx)}Y${_d(l.height - p.dy)}');
      }
    }
    b
      ..writeln('T0')
      ..writeln('M30');
    return b.toString();
  }

  // ------------------------------------------------------------------
  // stroke font for designators
  // ------------------------------------------------------------------

  /// Polylines (board mm, y down) spelling [text], centred on [centre].
  static List<List<Offset>> textLines(String text, Offset centre, double height) {
    final unit = height / 4;
    final chars = text.toUpperCase().split('');
    final width = (chars.length * 3 - 1) * unit;
    final left = centre.dx - width / 2;
    final base = centre.dy + 2 * unit; // glyph y = 0 sits on this line
    final out = <List<Offset>>[];
    for (var i = 0; i < chars.length; i++) {
      final glyph = _font[chars[i]];
      if (glyph == null) continue;
      for (final stroke in glyph) {
        out.add([
          for (var k = 0; k + 1 < stroke.length; k += 2)
            Offset(left + (i * 3 + stroke[k]) * unit, base - stroke[k + 1] * unit),
        ]);
      }
    }
    return out;
  }

  // Each glyph is a list of strokes; a stroke is x,y,x,y,... on a grid 2 wide
  // and 4 tall (y up).
  static const Map<String, List<List<double>>> _font = {
    '0': [[0, 0, 2, 0, 2, 4, 0, 4, 0, 0]],
    '1': [[0, 3, 1, 4, 1, 0]],
    '2': [[0, 4, 2, 4, 2, 2, 0, 2, 0, 0, 2, 0]],
    '3': [[0, 4, 2, 4, 2, 0, 0, 0], [0, 2, 2, 2]],
    '4': [[0, 4, 0, 2, 2, 2], [2, 4, 2, 0]],
    '5': [[2, 4, 0, 4, 0, 2, 2, 2, 2, 0, 0, 0]],
    '6': [[2, 4, 0, 4, 0, 0, 2, 0, 2, 2, 0, 2]],
    '7': [[0, 4, 2, 4, 2, 0]],
    '8': [[0, 0, 2, 0, 2, 4, 0, 4, 0, 0], [0, 2, 2, 2]],
    '9': [[2, 2, 0, 2, 0, 4, 2, 4, 2, 0, 0, 0]],
    'A': [[0, 0, 0, 4, 2, 4, 2, 0], [0, 2, 2, 2]],
    'B': [[0, 0, 0, 4, 1.6, 4, 2, 3.5, 2, 2.5, 1.6, 2, 0, 2], [1.6, 2, 2, 1.5, 2, 0.5, 1.6, 0, 0, 0]],
    'C': [[2, 4, 0, 4, 0, 0, 2, 0]],
    'D': [[0, 0, 0, 4, 1.4, 4, 2, 3, 2, 1, 1.4, 0, 0, 0]],
    'E': [[2, 4, 0, 4, 0, 0, 2, 0], [0, 2, 1.5, 2]],
    'F': [[2, 4, 0, 4, 0, 0], [0, 2, 1.5, 2]],
    'G': [[2, 4, 0, 4, 0, 0, 2, 0, 2, 2, 1, 2]],
    'H': [[0, 0, 0, 4], [2, 0, 2, 4], [0, 2, 2, 2]],
    'I': [[0, 4, 2, 4], [1, 4, 1, 0], [0, 0, 2, 0]],
    'J': [[2, 4, 2, 0, 0, 0, 0, 1]],
    'K': [[0, 0, 0, 4], [2, 4, 0, 2, 2, 0]],
    'L': [[0, 4, 0, 0, 2, 0]],
    'M': [[0, 0, 0, 4, 1, 2, 2, 4, 2, 0]],
    'N': [[0, 0, 0, 4, 2, 0, 2, 4]],
    'O': [[0, 0, 2, 0, 2, 4, 0, 4, 0, 0]],
    'P': [[0, 0, 0, 4, 2, 4, 2, 2, 0, 2]],
    'Q': [[0, 0, 2, 0, 2, 4, 0, 4, 0, 0], [1, 1, 2, 0]],
    'R': [[0, 0, 0, 4, 2, 4, 2, 2, 0, 2], [1, 2, 2, 0]],
    'S': [[2, 4, 0, 4, 0, 2, 2, 2, 2, 0, 0, 0]],
    'T': [[0, 4, 2, 4], [1, 4, 1, 0]],
    'U': [[0, 4, 0, 0, 2, 0, 2, 4]],
    'V': [[0, 4, 1, 0, 2, 4]],
    'W': [[0, 4, 0.5, 0, 1, 2, 1.5, 0, 2, 4]],
    'X': [[0, 0, 2, 4], [0, 4, 2, 0]],
    'Y': [[0, 4, 1, 2, 2, 4], [1, 2, 1, 0]],
    'Z': [[0, 4, 2, 4, 0, 0, 2, 0]],
    '-': [[0, 2, 2, 2]],
    '+': [[0, 2, 2, 2], [1, 3, 1, 1]],
    '.': [[1, 0, 1, 0.2]],
    '_': [[0, 0, 2, 0]],
  };

  static String _f(double v) => v.toStringAsFixed(6);
  static String _d(double v) => v.toStringAsFixed(4);
}

/// Builds one Gerber file: collects drawing commands and the apertures
/// (round, square and oval brushes) they use, then writes header + body.
class _Gerber {
  _Gerber(this.height, this.function, this.polarity);

  final double height;
  final String function;
  final String polarity;

  final StringBuffer _body = StringBuffer();
  final Map<String, int> _apertures = {};
  int _next = 10;
  int? _current;

  int _use(String def) {
    final code = _apertures.putIfAbsent(def, () => _next++);
    if (_current != code) {
      _body.writeln('D$code*');
      _current = code;
    }
    return code;
  }

  static String _n(double mm) => (mm * 1e6).round().toString();

  String _at(Offset p) => 'X${_n(p.dx)}Y${_n(height - p.dy)}';

  /// A filled rectangle of copper.
  void region(Rect r) {
    _body
      ..writeln('G36*')
      ..writeln('${_at(r.topLeft)}D02*')
      ..writeln('${_at(r.topRight)}D01*')
      ..writeln('${_at(r.bottomRight)}D01*')
      ..writeln('${_at(r.bottomLeft)}D01*')
      ..writeln('${_at(r.topLeft)}D01*')
      ..writeln('G37*');
  }

  /// A filled polygon of copper.
  void polygon(List<Offset> pts) {
    _body
      ..writeln('G36*')
      ..writeln('${_at(pts.first)}D02*');
    for (final p in [...pts.skip(1), pts.first]) {
      _body.writeln('${_at(p)}D01*');
    }
    _body.writeln('G37*');
  }

  void flash(String def, Offset at) {
    _use(def);
    _body.writeln('${_at(at)}D03*');
  }

  /// Draws a pad as the right brush for its shape, [grow] mm bigger on
  /// every side.
  void flashPad(PlacedPart part, PcbPad pad, double grow) {
    final quarter = (part.rotation ~/ 90).isOdd;
    final w = (quarter ? pad.h : pad.w) + 2 * grow;
    final h = (quarter ? pad.w : pad.h) + 2 * grow;
    final String def;
    switch (pad.shape) {
      case PadShape.circle:
        def = 'C,${GerberExport._f(math.min(w, h))}';
      case PadShape.rect:
        def = 'R,${GerberExport._f(w)}X${GerberExport._f(h)}';
      case PadShape.oval:
        def = 'O,${GerberExport._f(w)}X${GerberExport._f(h)}';
    }
    flash(def, part.padPosition(pad));
  }

  /// A line through [pts] drawn with the round brush [def].
  void stroke(String def, List<Offset> pts) {
    if (pts.length < 2) return;
    _use(def);
    _body.writeln('${_at(pts.first)}D02*');
    for (var i = 1; i < pts.length; i++) {
      if ((pts[i] - pts[i - 1]).distance < 1e-9) continue;
      _body.writeln('${_at(pts[i])}D01*');
    }
  }

  String finish() {
    final b = StringBuffer()
      ..writeln('G04 Generated by VoltSim Desktop*')
      ..writeln('%TF.GenerationSoftware,VoltSim,VoltSim Desktop*%')
      ..writeln('%TF.FileFunction,$function*%')
      ..writeln('%TF.FilePolarity,$polarity*%')
      ..writeln('%FSLAX46Y46*%')
      ..writeln('%MOMM*%');
    final byCode = _apertures.entries.toList()
      ..sort((a, c) => a.value.compareTo(c.value));
    for (final e in byCode) {
      b.writeln('%ADD${e.value}${e.key}*%');
    }
    b
      ..writeln('G01*')
      ..writeln('%LPD*%')
      ..write(_body)
      ..writeln('M02*');
    return b.toString();
  }
}
