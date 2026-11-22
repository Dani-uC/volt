import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import 'circuit_model.dart';

/// Draws circuit symbols directly onto Flutter's canvas.
///
/// The geometry is expressed in the component's grid coordinates, so the
/// symbol scales with the component footprint instead of being rasterized
/// from an SVG asset. This keeps symbols crisp while InteractiveViewer
/// zooms the circuit canvas.
class CircuitSymbolPainter extends CustomPainter {
  CircuitSymbolPainter({
    required this.definition,
    required this.strokeColor,
    this.strokeWidth = 1.8,
    this.ledColor = const Color(0xFFFF4545),
    this.ledIntensity = 0.0,
    this.rotorPhase = 0.0,
    this.switchClosed = false,
    this.switchPosition = 0,
  });

  /// Component definition to draw. This makes the painter usable both
  /// for placed components on the circuit canvas and directly in the palette.
  final ComponentDef definition;

  Color strokeColor;
  final double strokeWidth;
  final Color ledColor;
  final double ledIntensity;
  final double rotorPhase;

  /// Contact state for SPST / breaker / analog-type switches.
  final bool switchClosed;

  /// Throw selected on SPDT / DPDT switches (0 or 1).
  final int switchPosition;

  @override
  void paint(Canvas canvas, Size size) {
    final def = definition;

    if (def.size.width <= 0 || def.size.height <= 0) return;

    final sx = size.width / def.size.width;
    final sy = size.height / def.size.height;

    Offset p(double x, double y) {
      return Offset(x * sx, y * sy);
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
      case 'Variable resistor (rheostat)':
      case 'Thermistor (NTC)':
      case 'Thermistor (PTC)':
      case 'Photoresistor (LDR)':
      case 'Varistor (MOV)':
        _drawResistor(canvas, line, p, paint);
        break;

      case 'Potentiometer':
        _drawPotentiometer(canvas, line, p, paint);
        break;

      case 'Capacitor':
        _drawCapacitor(canvas, line, p);
        break;

      case 'Crystal resonator':
        _drawCapacitor(canvas, line, p);
        line(2.2, .2, 2.2, 1.8);
        line(3.8, .2, 3.8, 1.8);
        break;

      case 'LED':
        _drawLed(canvas, line, p, paint);
        break;

      case 'DC motor equivalent model':
      case 'AC motor equivalent model':
        _drawMotor(canvas, line, p, paint);
        break;

      case 'Voltage Source':
      case 'DC voltage source':
        _drawVoltageSource(canvas, line, p, paint);
        break;

      case 'Current Source':
      case 'DC current source':
        _drawCurrentSource(canvas, line, p, paint);
        break;

      case 'AC voltage source':
      case 'Pulse voltage source':
      case 'Square-wave voltage source':
      case 'Triangle-wave source':
      case 'Sawtooth-wave source':
      case 'Sinusoidal voltage source':
        _drawVoltageSource(canvas, line, p, paint);
        break;

      case 'AC current source':
      case 'Pulse current source':
      case 'Square-wave current source':
      case 'Sinusoidal current source':
        _drawCurrentSource(canvas, line, p, paint);
        break;

      case 'Ground':
        _drawGround(canvas, line, p);
        break;

      case 'Inductor':
        _drawInductor(canvas, line, p, paint);
        break;

      case 'Zener diode':
      case 'TVS diode':
        _drawZenerDiode(canvas, line, p, paint);
        break;

      case 'PN junction diode':
      case 'Schottky diode':
      case 'Photodiode':
      case 'Tunnel diode':
      case 'DIAC':
        _drawBasicDiode(canvas, line, p, paint);
        break;

      case 'NPN BJT':
      case 'Phototransistor':
        _drawBjt(canvas, line, p, paint, fillPaint, pnp: false);
        break;

      case 'PNP BJT':
        _drawBjt(canvas, line, p, paint, fillPaint, pnp: true);
        break;

      case 'N-channel MOSFET':
      case 'P-channel MOSFET':
      case 'N-channel JFET':
      case 'P-channel JFET':
      case 'IGBT':
      case 'Depletion-mode MOSFET':
      case 'Enhancement-mode MOSFET':
        _drawMosfet(canvas, line, p, paint);
        break;

      case 'SPST switch':
      case 'Circuit breaker':
        _drawSpst(canvas, line, p, fillPaint);
        break;

      case 'Analog switch':
      case 'Voltage-controlled switch':
      case 'Current-controlled switch':
        _drawControlledSwitch(canvas, line, p, fillPaint);
        break;

      case 'SPDT switch':
        _drawThrow(canvas, line, p, fillPaint, poleY: 2, throwTopY: 0, throwBottomY: 4, x0: 1, x1: 3, width: 4);
        break;

      case 'DPDT switch':
        {
        _drawThrow(canvas, line, p, fillPaint, poleY: 1, throwTopY: 0, throwBottomY: 2, x0: 2, x1: 6, width: 8);
        _drawThrow(canvas, line, p, fillPaint, poleY: 5, throwTopY: 4, throwBottomY: 6, x0: 2, x1: 6, width: 8);
        // Dashed mechanical link between the two blades.
        final linkX = 4.0;
        final bladeTopY = switchPosition == 0 ? 0.5 : 1.5;
        final bladeBottomY = switchPosition == 0 ? 4.5 : 5.5;
        final linkPaint = Paint()
          ..color = strokeColor.withAlpha(150)
          ..strokeWidth = 1.0;
        var y = bladeTopY;
        while (y < bladeBottomY) {
          canvas.drawLine(
            p(linkX, y),
            p(linkX, math.min(y + 0.18, bladeBottomY)),
            linkPaint,
          );
          y += 0.36;
        }
        }
        break;

      case 'Ideal op-amp':
      case 'Non-ideal op-amp':
      case 'LM741':
      case 'LM358':
      case 'TL081':
      case 'Rail-to-rail op-amp':
      case 'General-purpose comparator':
      case 'Schmitt trigger':
        _drawOpAmp(canvas, line, p, paint);
        break;

      default:
        // Specialized blocks that do not have a dedicated schematic glyph
        // remain identifiable instead of rendering as an empty rectangle.
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(
              2,
              2,
              math.max(0.0, size.width - 4),
              math.max(0.0, size.height - 4),
            ),
            const Radius.circular(4),
          ),
          paint,
        );
        final words = def.type
            .replaceAll(RegExp(r'[^A-Za-z0-9]+'), ' ')
            .trim()
            .split(RegExp(r'\s+'));
        final abbreviation = words.length == 1
            ? words.first
                  .substring(0, math.min(3, words.first.length))
                  .toUpperCase()
            : words
                  .take(2)
                  .map((word) => word.isEmpty ? '' : word[0].toUpperCase())
                  .join();
        final text = TextPainter(
          text: TextSpan(
            text: abbreviation,
            style: TextStyle(
              color: strokeColor,
              fontSize: math.min(10.0, size.height * 0.32),
              fontWeight: FontWeight.w700,
            ),
          ),
          textDirection: TextDirection.ltr,
          maxLines: 1,
        )..layout(maxWidth: math.max(0.0, size.width - 8));
        text.paint(
          canvas,
          Offset(
            (size.width - text.width) / 2,
            (size.height - text.height) / 2,
          ),
        );
        break;
    }
  }

  void _contactDot(Canvas canvas, Offset center, Paint fill) {
    canvas.drawCircle(center, 2.6, fill);
  }

  /// Two-terminal switch on a 6 x 2 footprint: blade lies flat when closed
  /// and lifts away when open.
  void _drawSpst(
    Canvas canvas,
    void Function(double, double, double, double) line,
    Offset Function(double, double) p,
    Paint fill,
  ) {
    line(0, 1, 1.6, 1);
    line(4.4, 1, 6, 1);
    _contactDot(canvas, p(1.6, 1), fill);
    _contactDot(canvas, p(4.4, 1), fill);
    if (switchClosed) {
      line(1.6, 1, 4.4, 1);
    } else {
      line(1.6, 1, 4.0, 0.15);
    }
  }

  /// Analog / controlled switch on a 6 x 4 footprint: the switched path runs
  /// across the top, the control terminal hangs below.
  void _drawControlledSwitch(
    Canvas canvas,
    void Function(double, double, double, double) line,
    Offset Function(double, double) p,
    Paint fill,
  ) {
    _drawSpst(canvas, line, p, fill);
    line(3, 4, 3, 2.6);
    final arrow = Path()
      ..moveTo(p(2.7, 3.0).dx, p(2.7, 3.0).dy)
      ..lineTo(p(3.0, 2.5).dx, p(3.0, 2.5).dy)
      ..lineTo(p(3.3, 3.0).dx, p(3.3, 3.0).dy);
    canvas.drawPath(arrow, Paint()
      ..color = strokeColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round);
  }

  /// One pole with two throws: lead in from the left at [poleY], leads out
  /// to the right at [throwTopY] / [throwBottomY]; the blade rests on the
  /// throw selected by [switchPosition] (0 = top, 1 = bottom).
  void _drawThrow(
    Canvas canvas,
    void Function(double, double, double, double) line,
    Offset Function(double, double) p,
    Paint fill, {
    required double poleY,
    required double throwTopY,
    required double throwBottomY,
    required double x0,
    required double x1,
    required double width,
  }) {
    line(0, poleY, x0, poleY);
    line(x1, throwTopY, width, throwTopY);
    line(x1, throwBottomY, width, throwBottomY);
    _contactDot(canvas, p(x0, poleY), fill);
    _contactDot(canvas, p(x1, throwTopY), fill);
    _contactDot(canvas, p(x1, throwBottomY), fill);
    final targetY = switchPosition == 0 ? throwTopY : throwBottomY;
    line(x0, poleY, x1, targetY);
  }

  void _drawResistor(
    Canvas canvas,
    void Function(double, double, double, double) line,
    Offset Function(double, double) p,
    Paint paint,
  ) {
    line(0, 1, 1.2, 1);

    final path = Rect.fromPoints(p(1.2, 0.5), p(4.8, 1.5));

    canvas.drawRect(path, paint);
    line(4.8, 1, 6, 1);
  }

  void _drawPotentiometer(
    Canvas canvas,
    void Function(double, double, double, double) line,
    Offset Function(double, double) p,
    Paint paint,
  ) {
    // A and B are the two ends of the resistive track; W is the wiper.
    line(0, 2, 1.2, 2);
    canvas.drawRect(Rect.fromPoints(p(1.2, 1.5), p(4.8, 2.5)), paint);
    line(4.8, 2, 6, 2);
    line(3, 0, 3, 1.05);
    final arrow = Path()
      ..moveTo(p(2.68, 0.72).dx, p(2.68, 0.72).dy)
      ..lineTo(p(3.0, 1.18).dx, p(3.0, 1.18).dy)
      ..lineTo(p(3.32, 0.72).dx, p(3.32, 0.72).dy);
    canvas.drawPath(arrow, paint);
  }

  void _drawCapacitor(
    Canvas canvas,
    void Function(double, double, double, double) line,
    Offset Function(double, double) p,
  ) {
    line(0, 1, 2.5, 1);
    line(2.5, 0, 2.5, 2);
    line(3.5, 0, 3.5, 2);
    line(3.5, 1, 6, 1);
  }

  void _drawLed(
    Canvas canvas,
    void Function(double, double, double, double) line,
    Offset Function(double, double) p,
    Paint paint,
  ) {
    final cell = math.min(p(1, 0).dx - p(0, 0).dx, p(0, 1).dy - p(0, 0).dy);
    final center = p(3.0, 1.0);
    final intensity = ledIntensity.clamp(0.0, 1.0).toDouble();

    // The unpowered LED is colourless: only its normal symbol outline remains.
    // When forward current is present, build a bright multi-layer glow. The
    // blurred layers intentionally extend beyond the diode triangle.
    if (intensity > 0.001) {
      final outerGlow = Paint()
        ..color = ledColor.withValues(alpha: 0.38 + intensity * 0.42)
        ..maskFilter = MaskFilter.blur(
          BlurStyle.normal,
          cell * (0.65 + intensity * 0.75),
        );
      canvas.drawCircle(center, cell * (1.15 + intensity * 0.55), outerGlow);

      final innerGlow = Paint()
        ..color = ledColor.withValues(alpha: 0.62 + intensity * 0.36)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, cell * 0.58);
      canvas.drawCircle(center, cell * (0.82 + intensity * 0.28), innerGlow);
    }

    line(0, 1, 2.1, 1);
    line(3.9, 1, 6, 1);

    final triangle = Path()
      ..moveTo(p(2.15, .25).dx, p(2.15, .25).dy)
      ..lineTo(p(2.15, 1.75).dx, p(2.15, 1.75).dy)
      ..lineTo(p(3.75, 1).dx, p(3.75, 1).dy)
      ..close();

    if (intensity > 0.001) {
      final fill = Paint()
        ..color = ledColor.withValues(alpha: 0.42 + intensity * 0.52);
      canvas.drawPath(triangle, fill);
    }
    canvas.drawPath(triangle, paint);
    line(3.75, .25, 3.75, 1.75);

    // Light rays brighten and extend outside the triangle only while on.
    if (intensity > 0.001) {
      final rayGlow = Paint()
        ..color = ledColor.withValues(alpha: 0.8)
        ..strokeWidth = cell * 0.24
        ..strokeCap = StrokeCap.round
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, cell * 0.35);
      canvas.drawLine(p(2.9, .2), p(2.45, -.35), rayGlow);
      canvas.drawLine(p(3.35, .2), p(3.0, -.4), rayGlow);
    }
    line(2.9, .2, 2.45, -.35);
    line(3.35, .2, 3.0, -.4);
  }

  void _drawMotor(
    Canvas canvas,
    void Function(double, double, double, double) line,
    Offset Function(double, double) p,
    Paint paint,
  ) {
    line(0, 1, 1.65, 1);
    line(4.35, 1, 6, 1);
    final center = p(3, 1);
    final radius = math.min(
      0.82 * (p(1, 0).dx - p(0, 0).dx),
      0.82 * (p(0, 1).dy - p(0, 0).dy),
    );
    canvas.drawCircle(center, radius, paint);
    final rotor = Paint()
      ..color = strokeColor
      ..strokeWidth = strokeWidth * 1.25
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < 3; i++) {
      final a = rotorPhase * math.pi * 2 + i * math.pi * 2 / 3;
      canvas.drawLine(
        center + Offset(math.cos(a) * radius * .18, math.sin(a) * radius * .18),
        center + Offset(math.cos(a) * radius * .78, math.sin(a) * radius * .78),
        rotor,
      );
    }
    canvas.drawCircle(center, radius * .16, Paint()..color = strokeColor);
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

  void _drawCurrentSource(
    Canvas canvas,
    void Function(double, double, double, double) line,
    Offset Function(double, double) p,
    Paint paint,
  ) {
    line(0, 1, 2.15, 1);
    line(3.85, 1, 6, 1);
    final radius = math.min(
      0.72 * (p(1, 0).dx - p(0, 0).dx),
      0.72 * (p(0, 1).dy - p(0, 0).dy),
    );
    canvas.drawCircle(p(3, 1), radius, paint);
    line(3, 1.48, 3, .52);
    line(2.78, .76, 3, .52);
    line(3.22, .76, 3, .52);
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

  void _drawBasicDiode(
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
    line(3.85, .25, 3.85, 1.75);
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
    Paint fillPaint, {
    required bool pnp,
  }) {
    // Base.
    line(0, 2, 2.05, 2);
    line(2.05, .8, 2.05, 3.2);

    // Collector and emitter.
    line(2.05, 1.05, 3.25, .35);
    line(3.25, .35, 4, 0);
    line(2.05, 2.95, 3.25, 3.65);
    line(3.25, 3.65, 4, 4);

    // Emitter arrow.
    final arrow = Path();
    if (pnp) {
      // PNP arrow points inward, toward the base.
      arrow
        ..moveTo(p(3.65, 3.55).dx, p(3.65, 3.55).dy)
        ..lineTo(p(3.15, 3.25).dx, p(3.15, 3.25).dy)
        ..lineTo(p(3.38, 3.0).dx, p(3.38, 3.0).dy)
        ..close();
    } else {
      // NPN arrow points outward, away from the base.
      arrow
        ..moveTo(p(3.15, 3.25).dx, p(3.15, 3.25).dy)
        ..lineTo(p(3.65, 3.55).dx, p(3.65, 3.55).dy)
        ..lineTo(p(3.38, 3.0).dx, p(3.38, 3.0).dy)
        ..close();
    }
    canvas.drawPath(arrow, fillPaint);
  }

  void _drawOpAmp(
    Canvas canvas,
    void Function(double, double, double, double) line,
    Offset Function(double, double) p,
    Paint paint,
  ) {
    line(0, 1, .55, 1);
    line(0, 3, .55, 3);
    line(3.45, 2, 4, 2);
    final triangle = Path()
      ..moveTo(p(.55, .25).dx, p(.55, .25).dy)
      ..lineTo(p(.55, 3.75).dx, p(.55, 3.75).dy)
      ..lineTo(p(3.45, 2).dx, p(3.45, 2).dy)
      ..close();
    canvas.drawPath(triangle, paint);
    line(.78, 1, 1.08, 1);
    line(.93, .85, .93, 1.15);
    line(.78, 3, 1.08, 3);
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
        oldDelegate.strokeColor != strokeColor ||
        oldDelegate.strokeWidth != strokeWidth ||
        oldDelegate.ledColor != ledColor ||
        oldDelegate.ledIntensity != ledIntensity ||
        oldDelegate.rotorPhase != rotorPhase ||
        oldDelegate.switchClosed != switchClosed ||
        oldDelegate.switchPosition != switchPosition;
  }
}
