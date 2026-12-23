import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../voltSim/circuit_model.dart';
import 'digital_colors.dart';
import 'engine/digital_parts_info.dart';

/// Draws a digital part (gate, flip-flop, display, ...) in grid
/// coordinates, like the analog symbol painter does for analog parts.
///
/// [levels] gives the logic level of each pin (0, 1, 2 = unknown,
/// 3 = floating, -1 = unconnected) so leads, LEDs and displays reflect the
/// running simulation. [rotationQuarterTurns] lets text stay upright when the
/// component itself is rotated.
void paintDigitalSymbol({
  required Canvas canvas,
  required Size size,
  required ComponentDef def,
  required Color stroke,
  required double strokeWidth,
  List<int>? levels,
  int rotationQuarterTurns = 0,
}) {
  if (def.size.width <= 0 || def.size.height <= 0) return;
  _DigitalPen(
    canvas: canvas,
    size: size,
    def: def,
    stroke: stroke,
    strokeWidth: strokeWidth,
    levels: levels,
    turns: rotationQuarterTurns,
  ).paint();
}

const Map<String, String> _shortTitles = {
  'Multiplexer 2:1': 'MUX 2:1',
  'Multiplexer 4:1': 'MUX 4:1',
  'Demultiplexer 1:2': 'DEMUX 1:2',
  'Demultiplexer 1:4': 'DEMUX 1:4',
  'Decoder 2-to-4': 'DEC 2:4',
  'Decoder 3-to-8': 'DEC 3:8',
  'Priority encoder 4-to-2': 'ENC 4:2',
  'Half adder': 'HALF ADD',
  'Full adder': 'FULL ADD',
  '4-bit adder': 'ADD4',
  '4-bit comparator': 'CMP4',
  'BCD to 7-segment': 'BCD-7SEG',
  'SR latch': 'SR LATCH',
  'D latch': 'D LATCH',
  'D flip-flop': 'D FF',
  'JK flip-flop': 'JK FF',
  'T flip-flop': 'T FF',
  '4-bit register': 'REG4',
  '4-bit shift register': 'SHIFT4',
  '4-bit counter': 'CTR4',
  'ROM 16x4': 'ROM 16x4',
  'RAM 16x4': 'RAM 16x4',
  'Hex display': 'HEX',
  '4-bit input (0-15)': 'IN 0-F',
};

class _DigitalPen {
  _DigitalPen({
    required this.canvas,
    required this.size,
    required this.def,
    required this.stroke,
    required this.strokeWidth,
    required this.levels,
    required this.turns,
  }) : sx = size.width / def.size.width,
       sy = size.height / def.size.height;

  final Canvas canvas;
  final Size size;
  final ComponentDef def;
  final Color stroke;
  final double strokeWidth;
  final List<int>? levels;
  final int turns;
  final double sx;
  final double sy;

  Offset p(double x, double y) => Offset(x * sx, y * sy);

  int level(int pin) {
    final l = levels;
    if (l == null || pin < 0 || pin >= l.length) return -1;
    return l[pin];
  }

  late final Paint _line = Paint()
    ..color = stroke
    ..style = PaintingStyle.stroke
    ..strokeWidth = strokeWidth
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;

  /// A lead wire coloured by the logic level on [pin].
  void lead(int pin, double x1, double y1, double x2, double y2) {
    final paint = Paint()
      ..color = logicLevelColor(level(pin), stroke)
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth + 0.4
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(p(x1, y1), p(x2, y2), paint);
  }

  /// Text anchored at grid point (x, y). [align]: -1 left, 0 centre, 1 right.
  void text(
    String s,
    double x,
    double y, {
    double cells = 0.5,
    Color? color,
    bool bold = false,
    int align = 0,
  }) {
    final tp = TextPainter(
      text: TextSpan(
        text: s,
        style: TextStyle(
          color: color ?? stroke,
          fontSize: (cells * sx).clamp(6.0, 60.0).toDouble(),
          fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
          fontFamily: 'monospace',
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final dx = align == 0 ? -tp.width / 2 : (align < 0 ? 0.0 : -tp.width);
    final anchor = p(x, y);
    final q = turns % 4;
    if (q == 0) {
      tp.paint(canvas, anchor + Offset(dx, -tp.height / 2));
      return;
    }
    canvas.save();
    canvas.translate(anchor.dx, anchor.dy);
    if (align == 0 && cells >= 0.9) {
      // Big centred readouts (hex digit, constant) always stay upright.
      canvas.rotate(-q * math.pi / 2);
      tp.paint(canvas, Offset(dx, -tp.height / 2));
    } else if (q == 2) {
      // Upside-down part: turn the text back up and mirror its alignment so
      // it still runs inward from the pin, into the body.
      canvas.rotate(math.pi);
      final mdx = align == 0 ? -tp.width / 2 : (align < 0 ? -tp.width : 0.0);
      tp.paint(canvas, Offset(mdx, -tp.height / 2));
    } else {
      // Quarter turns: titles and pin names turn with the body and read
      // along its edges, like a printed chip, instead of sticking out.
      tp.paint(canvas, Offset(dx, -tp.height / 2));
    }
    canvas.restore();
  }

  void circle(double x, double y, double r, Paint paint) =>
      canvas.drawCircle(p(x, y), r * sx, paint);

  Paint fill(Color c) => Paint()
    ..color = c
    ..style = PaintingStyle.fill;

  void paint() {
    switch (def.engineType) {
      case 'dgAnd':
      case 'dgNand':
      case 'dgOr':
      case 'dgNor':
      case 'dgXor':
      case 'dgXnor':
        _gate(def.engineType!);
      case 'dgNot':
      case 'dgBuffer':
      case 'dgDelay':
        _triangle();
      case 'dgTristate':
        _tristate();
      case 'dgToggle':
        _toggle();
      case 'dgClock':
        _clock();
      case 'dgConst0':
        _constant('0', kLogicLow);
      case 'dgConst1':
        _constant('1', kLogicHigh);
      case 'dgPullUp':
        _constant('PU', kLogicHigh);
      case 'dgPullDown':
        _constant('PD', kLogicLow);
      case 'dgLed':
        _led();
      case 'dgSevenSeg':
        _sevenSegment();
      case 'dgMcu':
        _mcu();
      case 'dgCpu':
        _cpu();
      case 'dgKeypad':
        _keypad();
      case 'dgLcd16x4':
        _lcd();
      default:
        _block();
    }
  }

  // ---- gates ------------------------------------------------------------
  void _gate(String type) {
    final h = def.size.height;
    final w = def.size.width;
    final cy = h / 2;
    final y0 = 1.0, y1 = h - 1.0;
    final inverted = type == 'dgNand' || type == 'dgNor' || type == 'dgXnor';
    final andShape = type == 'dgAnd' || type == 'dgNand';
    final xorShape = type == 'dgXor' || type == 'dgXnor';
    final nIn = def.pins.length - 1;

    final body = Path();
    if (andShape) {
      body
        ..moveTo(p(1, y0).dx, p(1, y0).dy)
        ..lineTo(p(2.6, y0).dx, p(2.6, y0).dy)
        ..cubicTo(
          p(5.133, y0).dx,
          p(5.133, y0).dy,
          p(5.133, y1).dx,
          p(5.133, y1).dy,
          p(2.6, y1).dx,
          p(2.6, y1).dy,
        )
        ..lineTo(p(1, y1).dx, p(1, y1).dy)
        ..close();
    } else {
      final span = y1 - y0;
      body
        ..moveTo(p(1, y0).dx, p(1, y0).dy)
        ..cubicTo(
          p(2.8, y0).dx,
          p(2.8, y0).dy,
          p(3.9, y0 + 0.28 * span).dx,
          p(3.9, y0 + 0.28 * span).dy,
          p(4.5, cy).dx,
          p(4.5, cy).dy,
        )
        ..cubicTo(
          p(3.9, y1 - 0.28 * span).dx,
          p(3.9, y1 - 0.28 * span).dy,
          p(2.8, y1).dx,
          p(2.8, y1).dy,
          p(1, y1).dx,
          p(1, y1).dy,
        )
        ..quadraticBezierTo(
          p(2.1, cy).dx,
          p(2.1, cy).dy,
          p(1, y0).dx,
          p(1, y0).dy,
        )
        ..close();
    }
    canvas.drawPath(body, _line);

    if (xorShape) {
      final extra = Path()
        ..moveTo(p(0.55, y0).dx, p(0.55, y0).dy)
        ..quadraticBezierTo(
          p(1.65, cy).dx,
          p(1.65, cy).dy,
          p(0.55, y1).dx,
          p(0.55, y1).dy,
        );
      canvas.drawPath(extra, _line);
    }

    for (var i = 0; i < nIn; i++) {
      final py = def.pins[i].dy;
      var xEnd = 1.0;
      if (!andShape) {
        final t = ((py - y1) / (y0 - y1)).clamp(0.0, 1.0).toDouble();
        xEnd = 1 + 2.2 * t * (1 - t);
        if (xorShape) xEnd -= 0.45;
      }
      lead(i, 0, py, xEnd, py);
    }

    final out = def.pins.length - 1;
    final oy = def.pins[out].dy;
    if (inverted) {
      circle(4.8, cy, 0.3, _line);
      lead(out, 5.1, oy, w, oy);
    } else {
      lead(out, 4.5, oy, w, oy);
    }
  }

  void _triangle() {
    final h = def.size.height;
    final w = def.size.width;
    final cy = h / 2;
    final inverted = def.engineType == 'dgNot';
    final body = Path()
      ..moveTo(p(1, 1).dx, p(1, 1).dy)
      ..lineTo(p(4.2, cy).dx, p(4.2, cy).dy)
      ..lineTo(p(1, h - 1).dx, p(1, h - 1).dy)
      ..close();
    canvas.drawPath(body, _line);
    lead(0, 0, def.pins[0].dy, 1, def.pins[0].dy);
    final out = def.pins.length - 1;
    final oy = def.pins[out].dy;
    if (inverted) {
      circle(4.5, cy, 0.3, _line);
      lead(out, 4.8, oy, w, oy);
    } else {
      lead(out, 4.2, oy, w, oy);
    }
    if (def.engineType == 'dgDelay') {
      text('dly', 2.0, cy, cells: 0.4);
    }
  }

  void _tristate() {
    final h = def.size.height;
    final w = def.size.width;
    final cy = h / 2;
    final body = Path()
      ..moveTo(p(1, 1).dx, p(1, 1).dy)
      ..lineTo(p(4.5, cy).dx, p(4.5, cy).dy)
      ..lineTo(p(1, h - 1).dx, p(1, h - 1).dy)
      ..close();
    canvas.drawPath(body, _line);
    lead(0, 0, def.pins[0].dy, 1, def.pins[0].dy);
    lead(1, 0, def.pins[1].dy, 1, def.pins[1].dy);
    text('EN', 1.9, def.pins[1].dy, cells: 0.38);
    lead(2, 4.5, def.pins[2].dy, w, def.pins[2].dy);
  }

  // ---- sources ------------------------------------------------------------
  void _toggle() {
    final body = RRect.fromRectAndRadius(
      Rect.fromLTRB(
        p(0.4, 0.3).dx,
        p(0.4, 0.3).dy,
        p(3.2, 1.7).dx,
        p(3.2, 1.7).dy,
      ),
      Radius.circular(0.4 * sx),
    );
    canvas.drawRRect(body, _line);
    final lv = level(0);
    final on = lv == 1;
    final unknown = lv != 0 && lv != 1;
    final knobX = unknown ? 1.8 : (on ? 2.55 : 1.05);
    final color = unknown ? kLogicFloating : (on ? kLogicHigh : kLogicLow);
    circle(knobX, 1.0, 0.45, fill(color));
    lead(0, 3.2, 1, 4, 1);
  }

  void _clock() {
    final body = RRect.fromRectAndRadius(
      Rect.fromLTRB(p(0.5, 0.6).dx, p(0.5, 0.6).dy, p(5, 3.4).dx, p(5, 3.4).dy),
      Radius.circular(0.3 * sx),
    );
    canvas.drawRRect(body, _line);
    const pts = [
      [1.0, 2.9],
      [1.0, 2.0],
      [2.0, 2.0],
      [2.0, 2.9],
      [3.0, 2.9],
      [3.0, 2.0],
      [4.0, 2.0],
      [4.0, 2.9],
    ];
    final wave = Path()
      ..moveTo(p(pts[0][0], pts[0][1]).dx, p(pts[0][0], pts[0][1]).dy);
    for (var i = 1; i < pts.length; i++) {
      wave.lineTo(p(pts[i][0], pts[i][1]).dx, p(pts[i][0], pts[i][1]).dy);
    }
    canvas.drawPath(wave, _line);
    text('CLK', 2.75, 1.15, cells: 0.45, bold: true);
    lead(0, 5, 2, 6, 2);
  }

  void _constant(String label, Color color) {
    final body = RRect.fromRectAndRadius(
      Rect.fromLTRB(
        p(0.2, 0.4).dx,
        p(0.2, 0.4).dy,
        p(1.4, 1.6).dx,
        p(1.4, 1.6).dy,
      ),
      Radius.circular(0.2 * sx),
    );
    canvas.drawRRect(body, _line);
    text(
      label,
      0.8,
      1.0,
      cells: label.length > 1 ? 0.5 : 0.8,
      bold: true,
      color: color,
    );
    lead(0, 1.4, 1, 2, 1);
  }

  // ---- outputs ------------------------------------------------------------
  void _led() {
    lead(0, 0, 1, 1.4, 1);
    final lv = level(0);
    const cx = 2.2, cy = 1.0;
    final extra = levels;
    if (extra != null && extra.length > def.pins.length) {
      // PWM duty (see SimController.pinLevelsFor): steady, dimmed glow.
      final duty = ((extra.last - 10) / 100.0).clamp(0.0, 1.0);
      final b = math.sqrt(duty);
      const red = Color(0xFFFF4545);
      circle(cx, cy, 1.25, fill(Color.fromRGBO(255, 69, 69, 0.2 * b)));
      circle(cx, cy, 1.0, fill(Color.fromRGBO(255, 69, 69, 0.33 * b)));
      circle(
        cx,
        cy,
        0.7,
        fill(Color.lerp(const Color(0xFF3A2327), red, b)!),
      );
      circle(cx, cy, 0.7, _line);
      return;
    }
    Color fillColor;
    switch (lv) {
      case 1:
        fillColor = const Color(0xFFFF4545);
        circle(cx, cy, 1.25, fill(const Color(0x33FF4545)));
        circle(cx, cy, 1.0, fill(const Color(0x55FF4545)));
      case 2:
        fillColor = const Color(0xFFFFA500);
      default:
        fillColor = const Color(0xFF3A2327);
    }
    circle(cx, cy, 0.7, fill(fillColor));
    circle(cx, cy, 0.7, _line);
  }

  void _sevenSegment() {
    final body = RRect.fromRectAndRadius(
      Rect.fromLTRB(p(0.5, 1).dx, p(0.5, 1).dy, p(7.5, 7).dx, p(7.5, 7).dy),
      Radius.circular(0.3 * sx),
    );
    canvas.drawRRect(body, _line);

    const names = ['a', 'b', 'c', 'd', 'e', 'f', 'g', 'dp'];
    for (var i = 0; i < 8; i++) {
      final px = def.pins[i].dx;
      final top = i < 4;
      lead(i, px, top ? 0 : 8, px, top ? 1 : 7);
      text(names[i], px, top ? 1.4 : 6.6, cells: 0.38);
    }

    Paint seg(int pin) => Paint()
      ..color = level(pin) == 1
          ? const Color(0xFFFF4545)
          : (level(pin) == 2
                ? const Color(0xFFFFA500)
                : const Color(0x33FF4545))
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.5 * sx
      ..strokeCap = StrokeCap.round;

    void s(int pin, double x1, double y1, double x2, double y2) =>
        canvas.drawLine(p(x1, y1), p(x2, y2), seg(pin));

    s(0, 2.7, 2.3, 5.3, 2.3); // a
    s(1, 5.6, 2.6, 5.6, 3.8); // b
    s(2, 5.6, 4.2, 5.6, 5.4); // c
    s(3, 2.7, 5.7, 5.3, 5.7); // d
    s(4, 2.4, 4.2, 2.4, 5.4); // e
    s(5, 2.4, 2.6, 2.4, 3.8); // f
    s(6, 2.7, 4.0, 5.3, 4.0); // g
    circle(
      6.5,
      5.8,
      0.28,
      fill(
        level(7) == 1
            ? const Color(0xFFFF4545)
            : (level(7) == 2
                  ? const Color(0xFFFFA500)
                  : const Color(0x33FF4545)),
      ),
    );
  }

  // ---- microcontroller board ----------------------------------------------
  void _mcu() {
    final w = def.size.width;
    final h = def.size.height;
    final info = _info();
    final body = RRect.fromRectAndRadius(
      Rect.fromLTRB(
        p(1, 0.5).dx,
        p(1, 0.5).dy,
        p(w - 1, h - 0.5).dx,
        p(w - 1, h - 0.5).dy,
      ),
      Radius.circular(0.4 * sx),
    );
    canvas.drawRRect(body, fill(const Color(0x22000000)));
    canvas.drawRRect(body, _line);

    text('MCU', w / 2, 2.2, cells: 1.0, bold: true);
    text('Arduino-style', w / 2, 3.8, cells: 0.4);
    text('</>', w / 2, h / 2 + 1.0, cells: 1.6, bold: true, color: kLogicHigh);

    final names = info?.pinNames ?? const <String>[];
    for (var i = 0; i < def.pins.length; i++) {
      final left = i < 11;
      final py = def.pins[i].dy;
      if (left) {
        lead(i, 0, py, 1, py);
        text(i < names.length ? names[i] : '', 1.3, py, cells: 0.5, align: -1);
      } else {
        lead(i, w - 1, py, w, py);
        text(i < names.length ? names[i] : '', w - 1.3, py, cells: 0.5, align: 1);
      }
    }
  }

  void _cpu() {
    final w = def.size.width;
    final h = def.size.height;
    final info = _info();
    final body = RRect.fromRectAndRadius(
      Rect.fromLTRB(
        p(1, 0.5).dx,
        p(1, 0.5).dy,
        p(w - 1, h - 0.5).dx,
        p(w - 1, h - 0.5).dy,
      ),
      Radius.circular(0.4 * sx),
    );
    canvas.drawRRect(body, fill(const Color(0x22000000)));
    canvas.drawRRect(body, _line);

    text('VS8', w / 2, h / 2 - 1.0, cells: 1.2, bold: true);
    text('8-bit CPU', w / 2, h / 2 + 0.4, cells: 0.45);
    text('ASM', w / 2, h / 2 + 1.8, cells: 0.9, bold: true, color: kLogicHigh);

    final names = info?.pinNames ?? const <String>[];
    for (var i = 0; i < def.pins.length; i++) {
      final left = i < 9;
      final py = def.pins[i].dy;
      final label = i < names.length ? names[i] : '';
      if (left) {
        lead(i, 0, py, 1, py);
        text(label, 1.3, py, cells: 0.5, align: -1);
      } else {
        lead(i, w - 1, py, w, py);
        text(label, w - 1.3, py, cells: 0.5, align: 1);
      }
    }
  }

  /// 4x4 keypad. Held keys arrive as one extra entry after the pin levels.
  void _keypad() {
    final w = def.size.width;
    final h = def.size.height;
    final info = _info();
    final lv = levels;
    final mask = (lv != null && lv.length > def.pins.length) ? lv.last : 0;
    final body = RRect.fromRectAndRadius(
      Rect.fromLTRB(
        p(1, 0.5).dx,
        p(1, 0.5).dy,
        p(w - 1, h - 0.5).dx,
        p(w - 1, h - 0.5).dy,
      ),
      Radius.circular(0.3 * sx),
    );
    canvas.drawRRect(body, fill(const Color(0x22000000)));
    canvas.drawRRect(body, _line);
    const keys = '123A456B789C*0#D';
    for (var r = 0; r < 4; r++) {
      for (var c = 0; c < 4; c++) {
        final x = 1.55 + c * 2.35;
        final y = 1.2 + r * 2.4;
        final down = (mask >> (r * 4 + c)) & 1 == 1;
        final rect = RRect.fromRectAndRadius(
          Rect.fromPoints(p(x, y), p(x + 2.1, y + 2.1)),
          Radius.circular(0.3 * sx),
        );
        canvas.drawRRect(
          rect,
          fill(down ? kLogicHigh : const Color(0x33FFFFFF)),
        );
        canvas.drawRRect(rect, _line);
        text(
          keys[r * 4 + c],
          x + 1.05,
          y + 1.05,
          cells: 1.0,
          bold: true,
          color: down ? const Color(0xFF10151C) : null,
        );
      }
    }
    final names = info?.pinNames ?? const <String>[];
    for (var i = 0; i < def.pins.length; i++) {
      final left = i < 4;
      final py = def.pins[i].dy;
      if (left) {
        lead(i, 0, py, 1, py);
      } else {
        lead(i, w - 1, py, w, py);
      }
      if (i < names.length) {
        text(names[i], left ? 0.6 : w - 0.6, py - 0.95, cells: 0.4);
      }
    }
  }

  /// 16x4 character LCD. The screen text arrives as extra entries (one
  /// character code each) after the pin levels.
  void _lcd() {
    final w = def.size.width;
    final h = def.size.height;
    final info = _info();
    final body = RRect.fromRectAndRadius(
      Rect.fromLTRB(
        p(1, 0.5).dx,
        p(1, 0.5).dy,
        p(w - 1, h - 0.5).dx,
        p(w - 1, h - 0.5).dy,
      ),
      Radius.circular(0.4 * sx),
    );
    canvas.drawRRect(body, fill(const Color(0xFF16351F)));
    canvas.drawRRect(body, _line);
    final screen = Rect.fromPoints(p(4.2, 1.6), p(w - 1.6, h - 1.6));
    canvas.drawRRect(
      RRect.fromRectAndRadius(screen, Radius.circular(0.2 * sx)),
      fill(const Color(0xFF9CC46A)),
    );
    final lv = levels;
    final base = def.pins.length;
    const ink = Color(0xFF1B2A12);
    final cellW = (w - 1.6 - 4.2) / 16;
    final rowH = (h - 3.2) / 4;
    for (var r = 0; r < 4; r++) {
      for (var c = 0; c < 16; c++) {
        final idx = base + r * 16 + c;
        if (lv == null || idx >= lv.length) continue;
        final code = lv[idx];
        if (code <= 32 || code > 126) continue;
        text(
          String.fromCharCode(code),
          4.2 + (c + 0.5) * cellW,
          1.6 + (r + 0.5) * rowH,
          cells: 1.5,
          bold: true,
          color: ink,
        );
      }
    }
    final names = info?.pinNames ?? const <String>[];
    for (var i = 0; i < def.pins.length; i++) {
      final py = def.pins[i].dy;
      lead(i, 0, py, 1, py);
      if (i < names.length) {
        text(names[i], 1.3, py, cells: 0.42, align: -1, color: const Color(0xFFB8D8A8));
      }
    }
  }

  // ---- generic logic block ----------------------------------------------
  DigitalPartInfo? _info() {
    for (final info in kDigitalParts) {
      if (info.type == def.type) return info;
    }
    return null;
  }

  String _hexOf(Iterable<int> pinIndexes) {
    var v = 0, bit = 0;
    for (final i in pinIndexes) {
      final l = level(i);
      if (l != 0 && l != 1) return '?';
      if (l == 1) v |= 1 << bit;
      bit++;
    }
    return v.toRadixString(16).toUpperCase();
  }

  void _block() {
    final w = def.size.width;
    final h = def.size.height;
    final info = _info();
    final body = RRect.fromRectAndRadius(
      Rect.fromLTRB(
        p(1, 0.5).dx,
        p(1, 0.5).dy,
        p(w - 1, h - 0.5).dx,
        p(w - 1, h - 0.5).dy,
      ),
      Radius.circular(0.3 * sx),
    );
    canvas.drawRRect(body, _line);

    final title = _shortTitles[def.type] ?? def.type.toUpperCase();
    text(
      title.length > 10 ? title.substring(0, 10) : title,
      w / 2,
      1.0,
      cells: 0.42,
      bold: true,
    );

    final nIn = info?.inputs.length ?? 0;
    for (var i = 0; i < def.pins.length; i++) {
      final isOut = i >= nIn;
      final py = def.pins[i].dy;
      if (isOut) {
        lead(i, w - 1, py, w, py);
      } else {
        lead(i, 0, py, 1, py);
      }
      final name = info == null ? '' : info.pinNames[i];
      if (name == 'CLK') {
        // Edge-triggered clock marker.
        final tri = Path()
          ..moveTo(p(1, py - 0.3).dx, p(1, py - 0.3).dy)
          ..lineTo(p(1.45, py).dx, p(1.45, py).dy)
          ..lineTo(p(1, py + 0.3).dx, p(1, py + 0.3).dy);
        canvas.drawPath(tri, _line);
        text(name, 1.7, py, cells: 0.4, align: -1);
      } else if (isOut) {
        text(name, w - 1.25, py, cells: 0.42, align: 1);
      } else {
        text(name, 1.25, py, cells: 0.42, align: -1);
      }
    }

    // Big readout for the 4-bit input and the hex display.
    if (def.engineType == 'dgInput4') {
      text(
        _hexOf([0, 1, 2, 3]),
        w / 2,
        h / 2,
        cells: 1.6,
        bold: true,
        color: kLogicHigh,
      );
    } else if (def.engineType == 'dgHexDisplay') {
      text(
        _hexOf([0, 1, 2, 3]),
        w / 2,
        h / 2,
        cells: 2.4,
        bold: true,
        color: const Color(0xFFFF4545),
      );
    }
  }
}
