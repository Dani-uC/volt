part of '../pcb_editor_screen.dart';

void _drawLabel(Canvas canvas, String s, Offset centre, Color color, double size, {bool bold = false}) {
  final tp = TextPainter(
    text: TextSpan(
      text: s,
      style: TextStyle(
        color: color,
        fontSize: size,
        fontFamily: 'monospace',
        fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
      ),
    ),
    textDirection: TextDirection.ltr,
  )..layout();
  tp.paint(canvas, centre - Offset(tp.width / 2, tp.height / 2));
}

/// Draws the board. Shapes are drawn in board millimetres under a canvas
/// transform; labels, markers and rulers in screen pixels.
class _PcbPainter extends CustomPainter {
  _PcbPainter(this.s, this.layout);

  final _PcbEditorScreenState s;
  final PcbLayout layout;

  /// One screen pixel, in mm.
  double get px => 1 / s._scale;

  Paint _fill(Color c) => Paint()..color = c;
  Paint _pen(Color c, double width) => Paint()
    ..color = c
    ..style = PaintingStyle.stroke
    ..strokeWidth = width
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;

  Path _poly(List<Offset> pts, {bool close = false}) {
    final path = Path()..addPolygon(pts, close);
    return path;
  }

  bool _on(_Show v) => !s._hidden.contains(v);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, _fill(_Colors.canvas));
    if (s._view == _LayerView.split && !s._preview) {
      _paintSplit(canvas, size);
      return;
    }
    if (s._showGrid && !s._preview) _grid(canvas, size);

    canvas.save();
    canvas.translate(s._origin.dx, s._origin.dy);
    canvas.scale(s._scale);
    if (s._flipped) {
      canvas.translate(layout.width, 0);
      canvas.scale(-1, 1);
    }
    if (s._preview) {
      _preview(canvas);
      canvas.restore();
    } else {
      _board(canvas);
      canvas.restore();
      _overlay(canvas);
    }
    _rulers(canvas, size);
  }

  /// Layers from the back to the front: the active layer is drawn last.
  List<int> get _order {
    var stack = layout.stack.reversed.toList();
    if (s._flipped) stack = stack.reversed.toList();
    stack
      ..remove(s._layer)
      ..add(s._layer);
    return stack.where(s._layerShown).toList();
  }

  double _strength(int layer) => switch (s._view) {
    _LayerView.focus => layer == s._layer ? 1 : 0.18,
    // Slightly see-through so copper stacked underneath still shows.
    _ => layer == s._layer ? 0.92 : 0.6,
  };

  Color _copperColour(int layer, String net, [double alpha = 1]) {
    var c = _Colors.layer(layer);
    var a = _strength(layer) * alpha;
    final hi = s._highlight;
    if (hi != null) {
      if (net == hi) {
        c = Color.lerp(c, Colors.white, 0.45)!;
        a = alpha;
      } else {
        a *= 0.2;
      }
    }
    return c.withValues(alpha: a);
  }

  void _board(Canvas canvas) {
    final fills = s._drag != null ? const <PourFill>[] : PourFiller.fill(layout);
    final tears = s._drag != null ? const <Teardrop>[] : PcbTools.teardrops(layout);
    for (final z in _order) {
      _copperLayer(canvas, z, fills, tears);
    }
    for (final q in layout.pours) {
      if (!s._layerShown(q.layer)) continue;
      canvas.drawPath(
        _poly(q.points.isEmpty ? layout.outline : q.points, close: true),
        _pen(_Colors.layer(q.layer).withValues(alpha: _strength(q.layer) * 0.7), px),
      );
    }
    for (final p in layout.parts) {
      _part(canvas, p);
    }
    if (_on(_Show.pads)) {
      for (final v in layout.vias) {
        canvas.drawCircle(v.at, v.diameter / 2, _fill(_Colors.multi));
        canvas.drawCircle(v.at, v.diameter / 2 - math.min(0.1, v.diameter / 8), _pen(_viaRing(v), 2 * px));
        canvas.drawCircle(v.at, v.drill / 2, _fill(_Colors.hole));
      }
    }
    if (_on(_Show.bottomSilk)) _silk(canvas, kBottomLayer, _Colors.bottomSilk);
    if (_on(_Show.topSilk)) _silk(canvas, kTopLayer, _Colors.topSilk);
    _items(canvas);
    canvas.drawPath(_poly(layout.outline, close: true), _pen(_Colors.outline, math.max(0.12, 1.5 * px)));
  }

  Color _viaRing(PcbVia v) => v.net == s._highlight ? Colors.white : const Color(0xFF777777);

  void _copperLayer(Canvas canvas, int z, List<PourFill> fills, List<Teardrop> tears) {
    for (final f in fills) {
      if (f.pour.layer != z) continue;
      final path = Path();
      for (final r in f.rects) {
        path.addRect(r);
      }
      final chosen = s._selection.contains((_Kind.pour, f.pour.id));
      canvas.drawPath(
        path,
        _fill(_copperColour(z, f.pour.net, chosen ? 0.7 : 0.38))..isAntiAlias = false,
      );
    }
    for (final t in layout.tracks) {
      if (t.layer != z) continue;
      canvas.drawPath(_poly(t.points), _pen(_copperColour(z, t.net), t.width));
    }
    for (final d in tears) {
      if (d.layer != z) continue;
      canvas.drawPath(_poly(d.points, close: true), _fill(_Colors.layer(z).withValues(alpha: _strength(z))));
    }
  }

  void _pad(Canvas canvas, PlacedPart p, PcbPad pad, Paint paint) {
    final c = p.padPosition(pad);
    final quarter = (p.rotation ~/ 90).isOdd;
    final w = quarter ? pad.h : pad.w, h = quarter ? pad.w : pad.h;
    final r = Rect.fromCenter(center: c, width: w, height: h);
    switch (pad.shape) {
      case PadShape.circle:
        canvas.drawCircle(c, math.min(w, h) / 2, paint);
      case PadShape.rect:
        canvas.drawRect(r, paint);
      case PadShape.oval:
        canvas.drawRRect(RRect.fromRectAndRadius(r, Radius.circular(math.min(w, h) / 2)), paint);
    }
  }

  void _part(Canvas canvas, PlacedPart p) {
    if (_on(_Show.courtyard)) {
      canvas.drawRect(p.bounds, _pen(const Color(0x44FFFFFF), px));
    }
    for (final pad in p.footprint.pads) {
      if (pad.isThrough ? !_on(_Show.pads) : !s._layerShown(p.side)) continue;
      final net = layout.padNet['${p.ref}/${pad.number}'] ?? '';
      var colour = pad.isThrough ? _Colors.multi : _copperColour(p.side, net);
      if (pad.isThrough && s._highlight != null) {
        colour = net == s._highlight ? Colors.white : colour.withValues(alpha: 0.3);
      }
      _pad(canvas, p, pad, _fill(colour));
      if (pad.isThrough) canvas.drawCircle(p.padPosition(pad), pad.drill / 2, _fill(_Colors.hole));
    }
  }

  /// Exactly the strokes that go into the silkscreen Gerber.
  void _silk(Canvas canvas, int side, Color colour) {
    final dim = s._view == _LayerView.solo && s._layer != side ? 0.25 : 1.0;
    for (final (pts, width) in GerberExport.silkStrokes(layout, side)) {
      canvas.drawPath(_poly(pts), _pen(colour.withValues(alpha: dim), math.max(width, px)));
    }
  }

  void _items(Canvas canvas) {
    for (final i in layout.items) {
      switch (i) {
        case PcbHole():
          canvas.drawCircle(i.at, i.diameter / 2, _fill(_Colors.hole));
          canvas.drawCircle(i.at, i.diameter / 2, _pen(_Colors.multi, 1.5 * px));
        case PcbKeepout():
          if (!_on(_Show.keepout)) continue;
          final path = _poly(i.points, close: true);
          canvas.drawPath(path, _fill(_Colors.keepout.withValues(alpha: 0.12)));
          canvas.save();
          canvas.clipPath(path);
          final b = i.bounds;
          for (var x = b.left - b.height; x < b.right; x += math.max(1.0, 8 * px)) {
            canvas.drawLine(Offset(x, b.bottom), Offset(x + b.height, b.top), _pen(_Colors.keepout, px));
          }
          canvas.restore();
          canvas.drawPath(path, _pen(_Colors.keepout, 1.5 * px));
        case PcbGraphic():
          // Silk drawings are painted with the silkscreen.
          if (i.layer == GraphicLayer.document && _on(_Show.document)) {
            canvas.drawPath(_poly(i.path), _pen(_Colors.document, math.max(i.width, px)));
          }
        case PcbText():
          if (i.layer == GraphicLayer.document && _on(_Show.document)) {
            for (final line in GerberExport.textLines(i.text, i.at, i.height)) {
              canvas.drawPath(
                _poly([for (final q in line) GerberExport.turnText(q, i.at, i.rotation, false)]),
                _pen(_Colors.document, math.max(i.height * 0.1, px)),
              );
            }
          }
        case PcbDimension():
          if (!_on(_Show.document)) continue;
          final d = i.b - i.a;
          if (d.distance < 1e-6) continue;
          final n = Offset(-d.dy, d.dx) / d.distance * 0.8;
          final pen = _pen(_Colors.document, px);
          canvas.drawLine(i.a, i.b, pen);
          canvas.drawLine(i.a - n, i.a + n, pen);
          canvas.drawLine(i.b - n, i.b + n, pen);
      }
    }
  }

  void _overlay(Canvas canvas) {
    Offset at(Offset w) => s._toScreen(w);
    Rect box(Rect r) => Rect.fromPoints(at(r.topLeft), at(r.bottomRight));
    final bad = layout.problemRefs();

    // Ratlines.
    if (_on(_Show.ratlines)) {
      for (final w in PcbDrc.airWires(layout)) {
        final hot = w.net == s._highlight || s._route?.net == w.net;
        canvas.drawLine(at(w.a), at(w.b), _pen(hot ? Colors.white : _Colors.ratline, hot ? 1.6 : 1));
      }
    }

    // Names.
    for (final p in layout.parts) {
      if (bad.contains(p.ref)) canvas.drawRect(box(p.bounds), _fill(const Color(0x40FF4D4D)));
      if (!_on(_Show.netNames) || s._scale < 14) continue;
      for (final pad in p.footprint.pads) {
        final net = layout.padNet['${p.ref}/${pad.number}'];
        final wide = math.min(pad.w, pad.h) * s._scale;
        if (wide < 13) continue;
        final label = net == null || wide < 26 ? pad.number : '${pad.number}\n$net';
        _drawLabel(canvas, label, at(p.padPosition(pad)), Colors.black, 9, bold: true);
      }
    }
    if (_on(_Show.netNames)) {
      for (final t in layout.tracks) {
        if (!s._layerShown(t.layer) || t.width * s._scale < 11) continue;
        for (var i = 1; i < t.points.length; i++) {
          if ((t.points[i] - t.points[i - 1]).distance * s._scale < 60) continue;
          _drawLabel(canvas, t.net, at((t.points[i] + t.points[i - 1]) / 2), Colors.white, 9);
          break;
        }
      }
    }
    if (_on(_Show.document)) {
      for (final d in layout.items.whereType<PcbDimension>()) {
        _drawLabel(canvas, s._fmtU(d.length), at((d.a + d.b) / 2) - const Offset(0, 9), _Colors.document, 11);
      }
    }

    // Selection.
    final sel = _pen(_Colors.select, 1.5);
    void handles(List<Offset> pts) {
      for (final p in pts) {
        canvas.drawRect(Rect.fromCenter(center: at(p), width: 7, height: 7), _fill(_Colors.select));
      }
    }

    for (final p in layout.parts) {
      if (s._selection.contains((_Kind.part, p.ref))) {
        canvas.drawRect(box(p.bounds), _fill(const Color(0x224CC9F0)));
        canvas.drawRect(box(p.bounds), sel);
      }
      if (p.locked) _drawLabel(canvas, '🔒', at(p.bounds.topRight), Colors.white, 10);
    }
    for (final t in layout.tracks) {
      if (!s._selection.contains((_Kind.track, t.id))) continue;
      canvas.drawPath(_poly([for (final p in t.points) at(p)]), _pen(_Colors.select, 1.2));
      if (s._selection.length == 1) handles(t.points);
    }
    for (final v in layout.vias) {
      if (s._selection.contains((_Kind.via, v.id))) {
        canvas.drawCircle(at(v.at), v.diameter / 2 * s._scale + 3, sel);
      }
    }
    for (final q in layout.pours) {
      if (!s._selection.contains((_Kind.pour, q.id))) continue;
      final pts = q.points.isEmpty ? layout.outline : q.points;
      canvas.drawPath(_poly([for (final p in pts) at(p)], close: true), sel);
      if (s._selection.length == 1) handles(q.points);
    }
    for (final i in layout.items) {
      if (!s._selection.contains((_Kind.item, i.id))) continue;
      canvas.drawRect(box(i.bounds).inflate(4), sel);
      if (s._selection.length == 1) {
        if (i is PcbGraphic) handles(i.points);
        if (i is PcbKeepout) handles(i.points);
      }
    }

    _drafts(canvas);

    // Rule-check markers.
    for (final i in s._issues) {
      final col = i.kind == 'unrouted' ? const Color(0xFFFFD84D) : const Color(0xFFFF4D4D);
      final r = math.max(9.0, 0.9 * s._scale);
      canvas.drawCircle(at(i.at), r, _fill(col.withAlpha(40)));
      canvas.drawCircle(at(i.at), r, _pen(col, 2));
    }
    final jm = s._jumpMark;
    if (jm != null) canvas.drawCircle(at(jm), math.max(14.0, 1.4 * s._scale), _pen(Colors.white, 1.5));

    final o = at(layout.canvasOrigin);
    canvas.drawCircle(o, 5, _pen(const Color(0xFF888888), 1));
    canvas.drawLine(o.translate(-9, 0), o.translate(9, 0), _pen(const Color(0xFF888888), 1));
    canvas.drawLine(o.translate(0, -9), o.translate(0, 9), _pen(const Color(0xFF888888), 1));
  }

  /// Things still being drawn: the track, shapes, measure and crosshair.
  void _drafts(Canvas canvas) {
    Offset at(Offset w) => s._toScreen(w);
    Path path(List<Offset> pts) => _poly([for (final p in pts) at(p)]);
    final snapped = s._snap(s._cursorWorld);
    var cross = snapped;

    final r = s._route;
    if (r != null) {
      final probe = s._probe(s._cursorWorld);
      cross = probe.p;
      final next = [r.points.last, ...cornerPoints(r.points.last, probe.p, flip: s._elbowFlip, mode: s._corner)];
      final blocked = probe.block != null || s._violates(next, r.net, r.layer, r.width);
      final colour = blocked ? const Color(0xFFFFFFFF) : _Colors.layer(r.layer);
      final w = math.max(1.5, r.width * s._scale);
      canvas.drawPath(path(r.points), _pen(_Colors.layer(r.layer), w));
      canvas.drawPath(path(next), _pen(colour.withValues(alpha: blocked ? 0.55 : 0.75), w));
      // The clearance halo, so tight spots are visible while routing.
      final halo = (r.width + 2 * layout.rules.clearance) * s._scale;
      canvas.drawPath(path(next), _pen((blocked ? Colors.red : Colors.white).withValues(alpha: 0.14), halo));
      var length = 0.0;
      final whole = [...r.points, ...next.skip(1)];
      for (var i = 1; i < whole.length; i++) {
        length += (whole[i] - whole[i - 1]).distance;
      }
      _drawLabel(canvas, '${r.net}  ${s._fmtU(length)}', at(probe.p) + const Offset(0, -18), Colors.white, 11);
    }

    final draft = s._draw;
    if (draft.isNotEmpty) {
      final pts = switch (s._tool) {
        _Tool.rect => PcbGraphic(0, GraphicKind.rect, [draft.first, snapped]).path,
        _Tool.circle => PcbGraphic(0, GraphicKind.circle, [draft.first, snapped]).path,
        _Tool.arc when draft.length == 2 => arcThrough(draft[0], snapped, draft[1]),
        _ => [...draft, snapped],
      };
      canvas.drawPath(path(pts), _pen(_PcbEditorScreenState._accent, 1.5));
      for (final q in draft) {
        canvas.drawCircle(at(q), 3.5, _fill(_PcbEditorScreenState._accent));
      }
    }

    final a = s._measureA;
    if (s._tool == _Tool.measure && a != null) {
      final b = s._measureB ?? snapped;
      canvas.drawLine(at(a), at(b), _pen(const Color(0xFF00FFAA), 1.4));
      final d = b - a;
      _drawLabel(
        canvas,
        '${s._fmtU(d.distance)}  (dx ${s._fmt(d.dx.abs())}, dy ${s._fmt(d.dy.abs())})',
        at((a + b) / 2) - const Offset(0, 12),
        const Color(0xFF00FFAA),
        12,
        bold: true,
      );
    }

    final band = s._band;
    if (band != null) {
      final rect = Rect.fromPoints(at(band.topLeft), at(band.bottomRight));
      final colour = s._bandCrossing ? const Color(0xFF66CC33) : const Color(0xFF4CC9F0);
      canvas.drawRect(rect, _fill(colour.withAlpha(30)));
      canvas.drawRect(rect, _pen(colour, 1));
    }

    if (s._tool != _Tool.select && s._tool != _Tool.pan) {
      final c = at(cross);
      final pen = _pen(const Color(0x88FFFFFF), 1);
      canvas.drawLine(Offset(c.dx, 0), Offset(c.dx, s._viewSize.height), pen);
      canvas.drawLine(Offset(0, c.dy), Offset(s._viewSize.width, c.dy), pen);
    }
  }

  /// Every copper layer in its own panel, in its own colour.
  void _paintSplit(Canvas canvas, Size size) {
    final stack = layout.stack;
    final cols = stack.length <= 2 ? stack.length : (stack.length <= 4 ? 2 : (stack.length <= 6 ? 3 : 4));
    final rows = (stack.length / cols).ceil();
    final cw = size.width / cols, ch = size.height / rows;
    final scale = math.max(0.5, math.min((cw - 24) / layout.width, (ch - 44) / layout.height));
    final fills = PourFiller.fill(layout);
    final tears = PcbTools.teardrops(layout);
    for (var i = 0; i < stack.length; i++) {
      final z = stack[i];
      final cell = Rect.fromLTWH((i % cols) * cw, (i ~/ cols) * ch, cw, ch);
      _drawLabel(canvas, layerName(z), Offset(cell.center.dx, cell.top + 16), _Colors.layer(z), 13, bold: true);
      canvas.save();
      canvas.clipRect(cell);
      canvas.translate(cell.center.dx - layout.width * scale / 2, cell.center.dy + 10 - layout.height * scale / 2);
      canvas.scale(scale);
      final colour = _Colors.layer(z);
      canvas.drawPath(_poly(layout.outline, close: true), _fill(const Color(0xFF0C0C0C)));
      for (final f in fills) {
        if (f.pour.layer != z) continue;
        final path = Path();
        for (final r in f.rects) {
          path.addRect(r);
        }
        canvas.drawPath(path, _fill(colour.withValues(alpha: 0.45))..isAntiAlias = false);
      }
      for (final t in layout.tracks) {
        if (t.layer == z) canvas.drawPath(_poly(t.points), _pen(colour, t.width));
      }
      for (final d in tears) {
        if (d.layer == z) canvas.drawPath(_poly(d.points, close: true), _fill(colour));
      }
      for (final p in layout.parts) {
        for (final pad in p.footprint.pads) {
          if (!pad.isThrough && p.side != z) continue;
          _pad(canvas, p, pad, _fill(colour));
          if (pad.isThrough) canvas.drawCircle(p.padPosition(pad), pad.drill / 2, _fill(_Colors.hole));
        }
      }
      for (final v in layout.vias) {
        canvas.drawCircle(v.at, v.diameter / 2, _fill(colour));
        canvas.drawCircle(v.at, v.drill / 2, _fill(_Colors.hole));
      }
      for (final h in layout.holes) {
        canvas.drawCircle(h.at, h.diameter / 2, _pen(_Colors.multi, 1 / scale));
      }
      canvas.drawPath(_poly(layout.outline, close: true), _pen(_Colors.outline, 1.2 / scale));
      canvas.restore();
    }
  }

  /// The finished board as manufactured, seen from the chosen side.
  void _preview(Canvas canvas) {
    final side = s._flipped ? kBottomLayer : kTopLayer;
    final edge = _poly(layout.outline, close: true);
    canvas.drawPath(edge, _fill(const Color(0xFF0E5A36)));
    const underMask = Color(0xFF17794A), gold = Color(0xFFD8B04A);
    for (final f in PourFiller.fill(layout)) {
      if (f.pour.layer != side) continue;
      final path = Path();
      for (final r in f.rects) {
        path.addRect(r);
      }
      canvas.drawPath(path, _fill(underMask)..isAntiAlias = false);
    }
    for (final t in layout.tracks) {
      if (t.layer == side) canvas.drawPath(_poly(t.points), _pen(const Color(0xFF1F8F58), t.width));
    }
    for (final d in PcbTools.teardrops(layout)) {
      if (d.layer == side) canvas.drawPath(_poly(d.points, close: true), _fill(const Color(0xFF1F8F58)));
    }
    for (final v in layout.vias) {
      canvas.drawCircle(v.at, v.diameter / 2, _fill(underMask));
      canvas.drawCircle(v.at, v.drill / 2, _fill(_Colors.hole));
    }
    for (final p in layout.parts) {
      for (final pad in p.footprint.pads) {
        if (!pad.isThrough && p.side != side) continue;
        _pad(canvas, p, pad, _fill(gold));
        if (pad.isThrough) canvas.drawCircle(p.padPosition(pad), pad.drill / 2, _fill(_Colors.hole));
      }
    }
    _silk(canvas, side, const Color(0xFFF4F4F4));
    for (final h in layout.holes) {
      canvas.drawCircle(h.at, h.diameter / 2, _fill(_Colors.canvas));
    }
    canvas.drawPath(edge, _pen(const Color(0xFF9C8A52), 2 * px));
  }

  /// Lines over the whole view, anchored on the canvas origin. When zoomed
  /// out, lines are skipped so they never get closer than 8 pixels.
  void _grid(Canvas canvas, Size size) {
    var step = s._grid;
    if (step <= 0) return;
    while (step * s._scale < 8) {
      step *= 2;
    }
    final minor = Paint()..color = const Color(0x16FFFFFF);
    final major = Paint()..color = const Color(0x33FFFFFF);
    final o = s._toScreen(layout.canvasOrigin);
    final gap = step * s._scale;
    for (var i = (-o.dx / gap).ceil(); o.dx + i * gap <= size.width; i++) {
      canvas.drawLine(Offset(o.dx + i * gap, 0), Offset(o.dx + i * gap, size.height), i % 10 == 0 ? major : minor);
    }
    for (var i = (-o.dy / gap).ceil(); o.dy + i * gap <= size.height; i++) {
      canvas.drawLine(Offset(0, o.dy + i * gap), Offset(size.width, o.dy + i * gap), i % 10 == 0 ? major : minor);
    }
  }

  void _rulers(Canvas canvas, Size size) {
    const h = _PcbEditorScreenState._ruler;
    final bg = _fill(const Color(0xF2151A22));
    canvas.drawRect(Rect.fromLTWH(0, 0, size.width, h), bg);
    canvas.drawRect(Rect.fromLTWH(0, 0, h, size.height), bg);
    final unit = s._mil ? 0.0254 : 1.0;
    // A round step that leaves at least 60 pixels between numbers.
    var step = 1.0;
    final perUnit = unit * s._scale;
    for (var mag = 0.1; step * perUnit < 60 || mag == 0.1; mag *= 10) {
      for (final m in const [1.0, 2.0, 5.0]) {
        step = m * mag;
        if (step * perUnit >= 60) break;
      }
      if (step * perUnit >= 60) break;
    }
    final o = s._toScreen(layout.canvasOrigin);
    final pen = _pen(const Color(0xFF5A6578), 1);
    final gap = step * perUnit;
    String n(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(1);
    for (var i = ((h - o.dx) / gap).ceil(); o.dx + i * gap <= size.width; i++) {
      final x = o.dx + i * gap;
      canvas.drawLine(Offset(x, h - 6), Offset(x, h), pen);
      _drawLabel(canvas, n(i * step * (s._flipped ? -1 : 1)), Offset(x, 8), _PcbEditorScreenState._dim, 9);
    }
    for (var i = ((h - o.dy) / gap).ceil(); o.dy + i * gap <= size.height; i++) {
      final y = o.dy + i * gap;
      canvas.drawLine(Offset(h - 6, y), Offset(h, y), pen);
      canvas.save();
      canvas.translate(8, y);
      canvas.rotate(-math.pi / 2);
      _drawLabel(canvas, n(i * step), Offset.zero, _PcbEditorScreenState._dim, 9);
      canvas.restore();
    }
    canvas.drawRect(const Rect.fromLTWH(0, 0, h, h), _fill(const Color(0xFF151A22)));
    _drawLabel(canvas, s._unit, const Offset(h / 2, h / 2), _PcbEditorScreenState._dim, 9);
  }

  @override
  bool shouldRepaint(covariant _PcbPainter old) => true;
}

/// A small picture of a footprint for the picker.
class _FootprintPainter extends CustomPainter {
  const _FootprintPainter(this.f);
  final Footprint f;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = _Colors.canvas);
    final scale = math.min(size.width / (2 * f.halfW), size.height / (2 * f.halfH));
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(scale);
    for (final p in f.pads) {
      final r = Rect.fromCenter(center: Offset(p.x, p.y), width: p.w, height: p.h);
      final paint = Paint()..color = p.isThrough ? _Colors.multi : _Colors.layer(kTopLayer);
      if (p.shape == PadShape.rect) {
        canvas.drawRect(r, paint);
      } else {
        canvas.drawRRect(RRect.fromRectAndRadius(r, Radius.circular(math.min(p.w, p.h) / 2)), paint);
      }
      if (p.isThrough) canvas.drawCircle(Offset(p.x, p.y), p.drill / 2, Paint()..color = _Colors.hole);
    }
    final silk = Paint()
      ..color = _Colors.topSilk
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(0.1, 1 / scale);
    for (final l in f.lines) {
      canvas.drawLine(Offset(l.x1, l.y1), Offset(l.x2, l.y2), silk);
    }
    for (final c in f.circles) {
      canvas.drawCircle(Offset(c.cx, c.cy), c.r, silk);
    }
  }

  @override
  bool shouldRepaint(covariant _FootprintPainter old) => old.f != f;
}
