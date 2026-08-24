import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'circuit_model.dart';

/// Draws circuit symbols directly onto Flutter's canvas.
///
/// The geometry is expressed in the component's grid coordinates, so the
/// symbol scales with the component footprint instead of being rasterized
/// from an SVG asset. This keeps symbols crisp while InteractiveViewer
/// zooms the circuit canvas.
class CircuitSymbolPainter extends CustomPainter {
  const CircuitSymbolPainter({
    required this.definition,
    this.rotationQuarterTurns = 0,
    this.strokeColor = const Color(0xFFB8C4D0),
    this.strokeWidth = 1.8,
  });

  /// Component definition to draw. This makes the painter usable both
  /// for placed components on the circuit canvas and directly in the palette.
  final ComponentDef definition;

  /// Number of clockwise 90-degree rotations.
  final int rotationQuarterTurns;
  final Color strokeColor;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final def = definition;
    final quarterTurns = ((rotationQuarterTurns % 4) + 4) % 4;
    final baseWidth = def.size.width;
    final baseHeight = def.size.height;
    final rotated = quarterTurns.isOdd;
    final w = rotated ? baseHeight : baseWidth;
    final h = rotated ? baseWidth : baseHeight;

    if (w <= 0 || h <= 0) return;

    final sx = size.width / w;
    final sy = size.height / h;

    Offset p(double x, double y) {
      double rx = x;
      double ry = y;

      // Rotate around the definition's center before mapping to the
      // painter's available size. Rotation is useful for the canvas,
      // while palette entries normally use the default 0 degrees.
      final cx = baseWidth / 2;
      final cy = baseHeight / 2;
      var dx = x - cx;
      var dy = y - cy;

      for (var i = 0; i < quarterTurns; i++) {
        final nextX = -dy;
        final nextY = dx;
        dx = nextX;
        dy = nextY;
      }

      rx = dx + (rotated ? baseHeight : baseWidth) / 2;
      ry = dy + (rotated ? baseWidth : baseHeight) / 2;

      return Offset(rx * sx, ry * sy);
    }

    final paint = Paint()
      ..color = strokeColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final fillPaint = Paint()
      ..color = strokeColor
      ..style = PaintingStyle.fill;

    void line(double x1, double y1, double x2, double y2) {
      canvas.drawLine(p(x1, y1), p(x2, y2), paint);
    }

    switch (def.type) {
      case 'Resistor':
        _drawResistor(canvas, line, p, paint);
        break;

      case 'Capacitor':
        _drawCapacitor(canvas, line, p);
        break;

      case 'LED':
        _drawLed(canvas, line, p, paint);
        break;

      case 'Voltage Source':
        _drawVoltageSource(canvas, line, p, paint);
        break;

      case 'Ground':
        _drawGround(canvas, line, p);
        break;

      case 'Inductor':
        _drawInductor(canvas, line, p, paint);
        break;

      case 'ZenerDiode':
        _drawZenerDiode(canvas, line, p, paint);
        break;

      case 'BJT':
        _drawBjt(canvas, line, p, paint, fillPaint);
        break;

      case 'MOSFET':
        _drawMosfet(canvas, line, p, paint);
        break;

      default:
        // Unknown palette symbols get a simple placeholder box rather than
        // silently disappearing.
        canvas.drawRect(
          Rect.fromLTWH(2, 2, math.max(0, size.width - 4), math.max(0, size.height - 4)),
          paint,
        );
        break;
    }
  }

  void _drawResistor(
    Canvas canvas,
    void Function(double, double, double, double) line,
    Offset Function(double, double) p,
    Paint paint,
  ) {
    line(0, 1, 1.2, 1);

    final path = Path()..moveTo(p(1.2, 1).dx, p(1.2, 1).dy);
    path
      ..lineTo(p(1.55, .45).dx, p(1.55, .45).dy)
      ..lineTo(p(2.05, 1.55).dx, p(2.05, 1.55).dy)
      ..lineTo(p(2.55, .45).dx, p(2.55, .45).dy)
      ..lineTo(p(3.05, 1.55).dx, p(3.05, 1.55).dy)
      ..lineTo(p(3.55, .45).dx, p(3.55, .45).dy)
      ..lineTo(p(4.05, 1.55).dx, p(4.05, 1.55).dy)
      ..lineTo(p(4.45, 1).dx, p(4.45, 1).dy);
    canvas.drawPath(path, paint);
    line(4.45, 1, 6, 1);
  }

  void _drawCapacitor(
    Canvas canvas,
    void Function(double, double, double, double) line,
    Offset Function(double, double) p,
  ) {
    line(0, 1, 2.35, 1);
    line(2.35, 0.3, 2.35, 1.7);
    line(3.65, 0.3, 3.65, 1.7);
    line(3.65, 1, 6, 1);
  }

  void _drawLed(
    Canvas canvas,
    void Function(double, double, double, double) line,
    Offset Function(double, double) p,
    Paint paint,
  ) {
    line(0, 1, 2.1, 1);
    line(3.9, 1, 6, 1);

    final triangle = Path()
      ..moveTo(p(2.15, .25).dx, p(2.15, .25).dy)
      ..lineTo(p(2.15, 1.75).dx, p(2.15, 1.75).dy)
      ..lineTo(p(3.75, 1).dx, p(3.75, 1).dy)
      ..close();
    canvas.drawPath(triangle, paint);

    line(3.75, .25, 3.75, 1.75);

    // Light rays.
    line(2.9, .2, 2.45, -.35);
    line(3.35, .2, 3.0, -.4);
  }

  void _drawVoltageSource(
    Canvas canvas,
    void Function(double, double, double, double) line,
    Offset Function(double, double) p,
    Paint paint,
  ) {
    line(0, 1, 2.15, 1);
    line(3.85, 1, 6, 1);

    // Use the smaller pixel scale so the source stays circular even if the
    // component is laid out with slightly non-square constraints.
    final radius = math.min(
      0.72 * (p(1, 0).dx - p(0, 0).dx),
      0.72 * (p(0, 1).dy - p(0, 0).dy),
    );
    canvas.drawCircle(p(3, 1), radius, paint);

    line(3, .48, 3, .82);
    line(2.83, .65, 3.17, .65);
    line(3, 1.18, 3, 1.52);
  }

  void _drawGround(
    Canvas canvas,
    void Function(double, double, double, double) line,
    Offset Function(double, double) p,
  ) {
    line(1, 0, 1, .55);
    line(.35, .55, 1.65, .55);
    line(.55, .95, 1.45, .95);
    line(.78, 1.35, 1.22, 1.35);
  }

  void _drawInductor(
    Canvas canvas,
    void Function(double, double, double, double) line,
    Offset Function(double, double) p,
    Paint paint,
  ) {
    line(0, 1, 1.0, 1);

    final path = Path()..moveTo(p(1, 1).dx, p(1, 1).dy);
    const turns = 4;
    const start = 1.0;
    const end = 5.0;
    const step = (end - start) / turns;
    for (var i = 0; i < turns; i++) {
      final x0 = start + i * step;
      final x1 = x0 + step;
      final mid = (x0 + x1) / 2;
      path.quadraticBezierTo(
        p(mid, .05).dx,
        p(mid, .05).dy,
        p(x1, 1).dx,
        p(x1, 1).dy,
      );
    }
    canvas.drawPath(path, paint);
    line(5, 1, 6, 1);
  }

  void _drawZenerDiode(
    Canvas canvas,
    void Function(double, double, double, double) line,
    Offset Function(double, double) p,
    Paint paint,
  ) {
    line(0, 1, 2.15, 1);
    line(3.85, 1, 6, 1);

    final triangle = Path()
      ..moveTo(p(2.15, .25).dx, p(2.15, .25).dy)
      ..lineTo(p(2.15, 1.75).dx, p(2.15, 1.75).dy)
      ..lineTo(p(3.85, 1).dx, p(3.85, 1).dy)
      ..close();
    canvas.drawPath(triangle, paint);

    // Zener cathode: angled ends instead of a plain bar.
    line(3.85, .3, 3.85, 1.7);
    line(3.85, .3, 3.55, .52);
    line(3.85, 1.7, 4.15, 1.48);
  }

  void _drawBjt(
    Canvas canvas,
    void Function(double, double, double, double) line,
    Offset Function(double, double) p,
    Paint paint,
    Paint fillPaint,
  ) {
    // Base.
    line(1.15, 2, 2.05, 2);
    line(2.05, .8, 2.05, 3.2);

    // Collector and emitter.
    line(2.05, 1.05, 3.25, .35);
    line(3.25, .35, 4, 0);
    line(2.05, 2.95, 3.25, 3.65);
    line(3.25, 3.65, 4, 4);

    // Emitter arrow.
    final arrow = Path()
      ..moveTo(p(3.15, 3.25).dx, p(3.15, 3.25).dy)
      ..lineTo(p(3.65, 3.55).dx, p(3.65, 3.55).dy)
      ..lineTo(p(3.38, 3.0).dx, p(3.38, 3.0).dy)
      ..close();
    canvas.drawPath(arrow, fillPaint);
  }

  void _drawMosfet(
    Canvas canvas,
    void Function(double, double, double, double) line,
    Offset Function(double, double) p,
    Paint paint,
  ) {
    // Gate lead and gate plate.
    line(0, 2, 2.1, 2);
    line(2.1, .75, 2.1, 3.25);

    // Channel.
    line(3.1, .65, 3.1, 3.35);
    line(2.7, .95, 2.7, 3.05);

    // Drain/source leads to the right-side pins.
    line(3.1, .65, 4.45, 0);
    line(4.45, 0, 6, 0);
    line(3.1, 3.35, 4.45, 4);
    line(4.45, 4, 6, 4);

    // Body connection marker.
    line(2.7, 2, 3.1, 2);
  }

  @override
  bool shouldRepaint(covariant CircuitSymbolPainter oldDelegate) {
    return oldDelegate.definition != definition ||
        oldDelegate.rotationQuarterTurns != rotationQuarterTurns ||
        oldDelegate.strokeColor != strokeColor ||
        oldDelegate.strokeWidth != strokeWidth;
  }
}