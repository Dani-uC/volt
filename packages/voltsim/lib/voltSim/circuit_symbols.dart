import '../ic/custom_ic.dart' show kIcTypePrefix, kIcPortType;
import '../ic/ic_symbol.dart';
import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import 'circuit_model.dart';
import '../digitalSim/digital_palette.dart' show isDigitalDef;
import '../digitalSim/digital_symbols.dart';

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
    this.wiperPosition = 0.5,
    this.pinLevels,
    this.rotationQuarterTurns = 0,
    this.flipped = false,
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

  /// Potentiometer wiper along its track, 0 (terminal A) .. 1 (terminal B).
  final double wiperPosition;

  /// Logic level of every pin (digital parts only): 0, 1, 2 = unknown,
  /// 3 = floating, -1 = unconnected. Null for analog parts.
  final List<int>? pinLevels;

  /// Used by digital symbols to keep text upright in a rotated component.
  final int rotationQuarterTurns;

  /// The widget mirrors the whole symbol when a part is flipped; pin tags
  /// undo that mirror so their letters never read backwards.
  final bool flipped;

  @override
  void paint(Canvas canvas, Size size) {
    final def = definition;

    if (def.size.width <= 0 || def.size.height <= 0) return;

    // Digital parts have their own symbol set.
    if (isDigitalDef(def)) {
      paintDigitalSymbol(
        canvas: canvas,
        size: size,
        def: def,
        stroke: strokeColor,
        strokeWidth: strokeWidth,
        levels: pinLevels,
        rotationQuarterTurns: rotationQuarterTurns,
      );
      return;
    }

    if (def.type.startsWith(kIcTypePrefix)) {
      paintIcSymbol(
        canvas: canvas,
        size: size,
        def: def,
        stroke: strokeColor,
        strokeWidth: strokeWidth,
        rotationQuarterTurns: rotationQuarterTurns,
      );
      return;
    }
    if (def.type == kIcPortType) {
      paintIcPort(
        canvas: canvas,
        size: size,
        def: def,
        stroke: strokeColor,
        strokeWidth: strokeWidth,
      );
      return;
    }

    // One uniform scale (centred) so a symbol is never squashed when it is
    // drawn into a box with a different aspect ratio, e.g. a palette tile.
    final sx = math.min(
      size.width / def.size.width,
      size.height / def.size.height,
    );
    final sy = sx;
    final originX = (size.width - def.size.width * sx) / 2;
    final originY = (size.height - def.size.height * sy) / 2;

    Offset p(double x, double y) {
      return Offset(originX + x * sx, originY + y * sy);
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
      case 'Varistor (MOV)':
        _drawResistor(canvas, line, p, paint);
        break;

      case 'Photoresistor (LDR)':
        _drawLdr(canvas, line, p, paint);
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
        _drawVoltageSource(canvas, line, p, paint, wave: _Wave.none);
        break;

      case 'Current Source':
      case 'DC current source':
        _drawCurrentSource(canvas, line, p, paint, wave: _Wave.none);
        break;

      case 'AC voltage source':
      case 'Sinusoidal voltage source':
        _drawVoltageSource(canvas, line, p, paint, wave: _Wave.sine);
        break;
      case 'Pulse voltage source':
        _drawVoltageSource(canvas, line, p, paint, wave: _Wave.pulse);
        break;
      case 'Square-wave voltage source':
        _drawVoltageSource(canvas, line, p, paint, wave: _Wave.square);
        break;
      case 'PWM voltage source':
        _drawVoltageSource(canvas, line, p, paint, wave: _Wave.pulse);
        break;
      case 'Triangle-wave source':
        _drawVoltageSource(canvas, line, p, paint, wave: _Wave.triangle);
        break;
      case 'Sawtooth-wave source':
        _drawVoltageSource(canvas, line, p, paint, wave: _Wave.sawtooth);
        break;

      case 'AC current source':
      case 'Sinusoidal current source':
        _drawCurrentSource(canvas, line, p, paint, wave: _Wave.sine);
        break;
      case 'Pulse current source':
        _drawCurrentSource(canvas, line, p, paint, wave: _Wave.pulse);
        break;
      case 'Square-wave current source':
        _drawCurrentSource(canvas, line, p, paint, wave: _Wave.square);
        break;

      case 'Ground':
        _drawGround(canvas, line, p);
        break;

      case 'Text label':
        final tp = TextPainter(
          text: TextSpan(
            text: 'Aa',
            style: TextStyle(
              color: strokeColor,
              fontSize: sx * 1.6,
              fontWeight: FontWeight.w700,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(
          canvas,
          Offset(
            originX + (def.size.width * sx - tp.width) / 2,
            originY + (def.size.height * sy - tp.height) / 2,
          ),
        );
        break;

      case 'Inductor':
        _drawInductor(canvas, line, p, paint);
        break;

      case 'Zener diode':
      case 'TVS diode':
        _drawZenerDiode(canvas, line, p, paint);
        break;

      case 'PN junction diode':
        _drawBasicDiode(canvas, line, p, paint);
        break;
      case 'Schottky diode':
        _drawBasicDiode(canvas, line, p, paint, bar: _DiodeBar.schottky);
        break;
      case 'Tunnel diode':
        _drawBasicDiode(canvas, line, p, paint, bar: _DiodeBar.tunnel);
        break;
      case 'Photodiode':
        _drawBasicDiode(canvas, line, p, paint);
        _drawLightArrows(canvas, p, paint, incoming: true);
        break;
      case 'DIAC':
        _drawDiac(canvas, line, p, paint);
        break;
      case 'TRIAC':
        _drawTriac(canvas, line, p, paint);
        break;

      case 'NPN BJT':
        _drawBjt(canvas, line, p, paint, fillPaint, pnp: false);
        _pinTag(canvas, p, 'C', 3.55, 0.4);
        _pinTag(canvas, p, 'E', 3.55, 3.6);
        _pinTag(canvas, p, 'B', 0.5, 1.55);
        break;
      case 'Phototransistor':
        _drawBjt(canvas, line, p, paint, fillPaint, pnp: false);
        _pinTag(canvas, p, 'C', 3.55, 0.4);
        _pinTag(canvas, p, 'E', 3.55, 3.6);
        _pinTag(canvas, p, 'B', 0.5, 1.55);
        _drawLightArrows(canvas, p, paint, incoming: true, at: const Offset(0.05, 0.0));
        break;

      case 'PNP BJT':
        _drawBjt(canvas, line, p, paint, fillPaint, pnp: true);
        _pinTag(canvas, p, 'C', 3.55, 0.4);
        _pinTag(canvas, p, 'E', 3.55, 3.6);
        _pinTag(canvas, p, 'B', 0.5, 1.55);
        break;

      case 'N-channel MOSFET':
      case 'Enhancement-mode MOSFET':
        _drawMosfet(canvas, line, p, paint, fillPaint, pChannel: false);
        _pinTag(canvas, p, 'D', 3.45, 0.4);
        _pinTag(canvas, p, 'S', 3.45, 3.6);
        _pinTag(canvas, p, 'G', 0.5, 1.55);
        break;
      case 'P-channel MOSFET':
        _drawMosfet(canvas, line, p, paint, fillPaint, pChannel: true);
        _pinTag(canvas, p, 'D', 3.45, 0.4);
        _pinTag(canvas, p, 'S', 3.45, 3.6);
        _pinTag(canvas, p, 'G', 0.5, 1.55);
        break;
      case 'Depletion-mode MOSFET':
        _drawMosfet(canvas, line, p, paint, fillPaint,
            pChannel: false, depletion: true);
        _pinTag(canvas, p, 'D', 3.45, 0.4);
        _pinTag(canvas, p, 'S', 3.45, 3.6);
        _pinTag(canvas, p, 'G', 0.5, 1.55);
        break;
      case 'N-channel JFET':
        _drawJfet(canvas, line, p, paint, fillPaint, pChannel: false);
        _pinTag(canvas, p, 'D', 3.45, 0.4);
        _pinTag(canvas, p, 'S', 3.45, 3.6);
        _pinTag(canvas, p, 'G', 0.5, 1.55);
        break;
      case 'P-channel JFET':
        _drawJfet(canvas, line, p, paint, fillPaint, pChannel: true);
        _pinTag(canvas, p, 'D', 3.45, 0.4);
        _pinTag(canvas, p, 'S', 3.45, 3.6);
        _pinTag(canvas, p, 'G', 0.5, 1.55);
        break;
      case 'IGBT':
        _drawIgbt(canvas, line, p, paint, fillPaint);
        _pinTag(canvas, p, 'C', 3.45, 0.4);
        _pinTag(canvas, p, 'E', 3.45, 3.6);
        _pinTag(canvas, p, 'G', 0.5, 1.55);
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

      case 'Transformer':
        _drawTransformer(canvas, line, p, paint, core: true);
        break;
      case 'Coupled inductors':
        _drawTransformer(canvas, line, p, paint, core: false);
        break;
      case 'VCVS':
      case 'CCVS':
        _drawControlledSource(canvas, line, p, paint, voltage: true,
            fourTerminal: def.pins.length == 4);
        break;
      case 'VCCS':
      case 'CCCS':
        _drawControlledSource(canvas, line, p, paint, voltage: false,
            fourTerminal: def.pins.length == 4);
        break;
      case 'Relay':
        _drawRelay(canvas, line, p, paint);
        break;
      case 'Electromagnetic coil':
        _drawInductor(canvas, line, p, paint);
        break;
      case 'Solenoid':
      case 'Electromagnetic actuator':
        _drawInductor(canvas, line, p, paint);
        // Plunger / armature bar under the winding.
        line(1.2, 1.75, 4.8, 1.75);
        line(1.2, 1.75, 1.2, 1.55);
        line(4.8, 1.75, 4.8, 1.55);
        break;
      case 'Magnetic core with saturation':
      case 'Saturable reactor':
        _drawInductor(canvas, line, p, paint);
        line(1.0, 1.62, 5.0, 1.62);
        line(1.0, 1.78, 5.0, 1.78);
        if (def.type == 'Saturable reactor') {
          line(1.2, 1.95, 4.8, 0.2);
        }
        break;
      case 'Generator equivalent model':
        _drawCircleWithLabel(canvas, line, p, paint, 'G');
        break;
      case 'Fuse':
        line(0, 1, 1.6, 1);
        line(4.4, 1, 6, 1);
        canvas.drawRect(Rect.fromPoints(p(1.6, .55), p(4.4, 1.45)), paint);
        line(1.6, 1, 4.4, 1);
        break;
      case 'Battery model':
        _drawCell(canvas, line, p, paint, cells: 2);
        break;
      case 'Electrochemical cell model':
        _drawCell(canvas, line, p, paint, cells: 1);
        break;
      case 'Photovoltaic model':
        _drawCell(canvas, line, p, paint, cells: 1);
        _drawLightArrows(canvas, p, paint, incoming: true);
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
      case 'Powered op-amp':
        _drawOpAmp(canvas, line, p, paint);
        // Supply leads: V+ from the top pin, V- from the bottom pin.
        line(2, 0, 2, 1.125);
        line(2, 4, 2, 2.875);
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
        final words = (_blockLabels[def.type] ?? def.type)
            .replaceAll(RegExp(r'[^A-Za-z0-9]+'), ' ')
            .trim()
            .split(RegExp(r'\s+'));
        final abbreviation = _blockLabels.containsKey(def.type)
            ? _blockLabels[def.type]!
            : words.length == 1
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

  /// Light-dependent resistor: a resistor body with two arrows pointing at it
  /// (the light). Kept inside the 6 x 2 footprint.
  void _drawLdr(
    Canvas canvas,
    void Function(double, double, double, double) line,
    Offset Function(double, double) p,
    Paint paint,
  ) {
    line(0, 1, 1.2, 1);
    canvas.drawRect(Rect.fromPoints(p(1.2, 0.72), p(4.8, 1.32)), paint);
    line(4.8, 1, 6, 1);
    for (final x in const [1.7, 2.7]) {
      line(x, 0.05, x + 0.62, 0.62);
      final head = Path()
        ..moveTo(p(x + 0.2, 0.55).dx, p(x + 0.2, 0.55).dy)
        ..lineTo(p(x + 0.62, 0.62).dx, p(x + 0.62, 0.62).dy)
        ..lineTo(p(x + 0.5, 0.2).dx, p(x + 0.5, 0.2).dy);
      canvas.drawPath(head, paint);
    }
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
    // The wiper terminal stays at (3, 0); the arrow slides along the track
    // to match the wiper position, joined to the terminal by a dog-leg lead.
    final wx = 1.5 + wiperPosition.clamp(0.0, 1.0).toDouble() * 3.0;
    line(3, 0, 3, 0.4);
    if (wx != 3.0) line(3, 0.4, wx, 0.4);
    line(wx, 0.4, wx, 1.05);
    final arrow = Path()
      ..moveTo(p(wx - 0.32, 0.72).dx, p(wx - 0.32, 0.72).dy)
      ..lineTo(p(wx, 1.18).dx, p(wx, 1.18).dy)
      ..lineTo(p(wx + 0.32, 0.72).dx, p(wx + 0.32, 0.72).dy);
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
    // Glow strength follows the current linearly: a trickle gives a faint
    // glow, the full rated current the full one.

    // The unpowered LED is colourless: only its normal symbol outline remains.
    // When forward current is present, build a bright multi-layer glow. The
    // blurred layers intentionally extend beyond the diode triangle.
    if (intensity > 0.001) {
      final outerGlow = Paint()
        ..color = ledColor.withValues(alpha: 0.05 + intensity * 0.75)
        ..maskFilter = MaskFilter.blur(
          BlurStyle.normal,
          cell * (0.45 + intensity * 0.95),
        );
      canvas.drawCircle(center, cell * (0.8 + intensity * 0.9), outerGlow);

      final innerGlow = Paint()
        ..color = ledColor.withValues(alpha: 0.08 + intensity * 0.88)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, cell * 0.58);
      canvas.drawCircle(center, cell * (0.7 + intensity * 0.4), innerGlow);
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
        ..color = ledColor.withValues(alpha: 0.12 + intensity * 0.82);
      canvas.drawPath(triangle, fill);
    }
    canvas.drawPath(triangle, paint);
    line(3.75, .25, 3.75, 1.75);

    // Light rays brighten and extend outside the triangle only while on.
    if (intensity > 0.001) {
      final rayGlow = Paint()
        ..color = ledColor.withValues(alpha: 0.1 + intensity * 0.7)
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

  /// Voltage source: circle, lead on the left is the positive terminal
  /// (pin 0). DC shows +/- inside; waveform sources show the waveform inside
  /// and a "+" beside the positive lead.
  void _drawVoltageSource(
    Canvas canvas,
    void Function(double, double, double, double) line,
    Offset Function(double, double) p,
    Paint paint, {
    required _Wave wave,
  }) {
    line(0, 1, 2.2, 1);
    line(3.8, 1, 6, 1);

    // Use the smaller pixel scale so the source stays circular even if the
    // component is laid out with slightly non-square constraints.
    final radius = math.min(
      0.8 * (p(1, 0).dx - p(0, 0).dx),
      0.8 * (p(0, 1).dy - p(0, 0).dy),
    );
    canvas.drawCircle(p(3, 1), radius, paint);

    if (wave == _Wave.none) {
      _plus(line, 2.62, 1, .1);
      line(3.28, 1, 3.48, 1); // minus
    } else {
      _drawWave(
        canvas,
        p,
        paint,
        wave,
        centerY: 1.0,
        halfHeight: .22,
        halfWidth: .4,
      );
      _plus(line, 1.75, .6, .1);
    }
  }

  /// Current source: circle with an arrow pointing from pin 0 towards pin 1
  /// (the direction the source drives current into the circuit).
  void _drawCurrentSource(
    Canvas canvas,
    void Function(double, double, double, double) line,
    Offset Function(double, double) p,
    Paint paint, {
    required _Wave wave,
  }) {
    line(0, 1, 2.2, 1);
    line(3.8, 1, 6, 1);
    final radius = math.min(
      0.8 * (p(1, 0).dx - p(0, 0).dx),
      0.8 * (p(0, 1).dy - p(0, 0).dy),
    );
    canvas.drawCircle(p(3, 1), radius, paint);
    final y = wave == _Wave.none ? 1.0 : 1.32;
    final x0 = wave == _Wave.none ? 2.6 : 2.68;
    final x1 = wave == _Wave.none ? 3.4 : 3.32;
    line(x0, y, x1, y);
    line(x1, y, x1 - .16, y - .13);
    line(x1, y, x1 - .16, y + .13);
    if (wave != _Wave.none) {
      _drawWave(
        canvas,
        p,
        paint,
        wave,
        centerY: .72,
        halfHeight: .12,
        halfWidth: .32,
      );
    }
  }

  void _plus(
    void Function(double, double, double, double) line,
    double cx,
    double cy,
    double r,
  ) {
    line(cx - r, cy, cx + r, cy);
    line(cx, cy - r, cx, cy + r);
  }

  void _drawWave(
    Canvas canvas,
    Offset Function(double, double) p,
    Paint paint,
    _Wave wave, {
    required double centerY,
    required double halfHeight,
    double halfWidth = .5,
  }) {
    final x0 = 3 - halfWidth;
    final x1 = 3 + halfWidth;
    final h = halfHeight;
    final path = Path();
    void moveTo(double x, double y) => path.moveTo(p(x, y).dx, p(x, y).dy);
    void lineTo(double x, double y) => path.lineTo(p(x, y).dx, p(x, y).dy);
    switch (wave) {
      case _Wave.sine:
        const n = 24;
        for (var i = 0; i <= n; i++) {
          final t = i / n;
          final x = x0 + (x1 - x0) * t;
          final y = centerY - h * math.sin(t * 2 * math.pi);
          if (i == 0) {
            moveTo(x, y);
          } else {
            lineTo(x, y);
          }
        }
        break;
      case _Wave.square:
        final mid = (x0 + x1) / 2;
        moveTo(x0, centerY + h);
        lineTo(x0, centerY - h);
        lineTo(mid, centerY - h);
        lineTo(mid, centerY + h);
        lineTo(x1, centerY + h);
        lineTo(x1, centerY - h);
        break;
      case _Wave.pulse:
        final w = (x1 - x0) / 4;
        moveTo(x0, centerY + h);
        lineTo(x0 + w, centerY + h);
        lineTo(x0 + w, centerY - h);
        lineTo(x0 + 2 * w, centerY - h);
        lineTo(x0 + 2 * w, centerY + h);
        lineTo(x1, centerY + h);
        break;
      case _Wave.triangle:
        final w = (x1 - x0) / 4;
        moveTo(x0, centerY);
        lineTo(x0 + w, centerY - h);
        lineTo(x0 + 3 * w, centerY + h);
        lineTo(x1, centerY);
        break;
      case _Wave.sawtooth:
        final w = (x1 - x0) / 2;
        moveTo(x0, centerY + h);
        lineTo(x0 + w, centerY - h);
        lineTo(x0 + w, centerY + h);
        lineTo(x1, centerY - h);
        lineTo(x1, centerY + h);
        break;
      case _Wave.none:
        return;
    }
    canvas.drawPath(path, paint);
  }

  void _drawText(Canvas canvas, String text, Offset center, double fontSize) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: strokeColor,
          fontSize: fontSize,
          fontWeight: FontWeight.w700,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, center - Offset(tp.width / 2, tp.height / 2));
  }

  void _drawCircleWithLabel(
    Canvas canvas,
    void Function(double, double, double, double) line,
    Offset Function(double, double) p,
    Paint paint,
    String label,
  ) {
    line(0, 1, 2.2, 1);
    line(3.8, 1, 6, 1);
    final radius = math.min(
      0.8 * (p(1, 0).dx - p(0, 0).dx),
      0.8 * (p(0, 1).dy - p(0, 0).dy),
    );
    canvas.drawCircle(p(3, 1), radius, paint);
    _drawText(canvas, label, p(3, 1), radius * 1.1);
  }

  /// Battery / cell: long plate = positive (pin 0, left), short = negative.
  void _drawCell(
    Canvas canvas,
    void Function(double, double, double, double) line,
    Offset Function(double, double) p,
    Paint paint, {
    required int cells,
  }) {
    final gap = .5;
    final total = cells * gap + (cells - 1) * .3;
    var x = 3 - total / 2;
    line(0, 1, x, 1);
    for (var i = 0; i < cells; i++) {
      line(x, .35, x, 1.65); // long (+)
      x += gap;
      line(x, .62, x, 1.38); // short (-)
      if (i < cells - 1) x += .3;
    }
    line(x, 1, 6, 1);
    _plus(line, 3 - total / 2 - .3, .5, .11);
  }

  void _drawLightArrows(
    Canvas canvas,
    Offset Function(double, double) p,
    Paint paint, {
    required bool incoming,
    Offset at = const Offset(0.9, 0.0),
  }) {
    for (var i = 0; i < 2; i++) {
      final start = Offset(at.dx + i * .55, at.dy);
      final end = Offset(start.dx + .45, start.dy + .45);
      final a = p(start.dx, start.dy);
      final b = p(end.dx, end.dy);
      final from = incoming ? a : b;
      final to = incoming ? b : a;
      canvas.drawLine(from, to, paint);
      final dir = (to - from);
      final len = dir.distance;
      if (len == 0) continue;
      final u = dir / len;
      final n = Offset(-u.dy, u.dx);
      final head = len * .35;
      canvas.drawLine(to, to - u * head + n * head * .6, paint);
      canvas.drawLine(to, to - u * head - n * head * .6, paint);
    }
  }

  void _drawDiac(
    Canvas canvas,
    void Function(double, double, double, double) line,
    Offset Function(double, double) p,
    Paint paint,
  ) {
    line(0, 1, 2.0, 1);
    line(4.0, 1, 6, 1);
    line(2.0, .25, 2.0, 1.75);
    line(4.0, .25, 4.0, 1.75);
    final t1 = Path()
      ..moveTo(p(2.0, .3).dx, p(2.0, .3).dy)
      ..lineTo(p(2.0, .95).dx, p(2.0, .95).dy)
      ..lineTo(p(4.0, .62).dx, p(4.0, .62).dy)
      ..close();
    final t2 = Path()
      ..moveTo(p(4.0, 1.7).dx, p(4.0, 1.7).dy)
      ..lineTo(p(4.0, 1.05).dx, p(4.0, 1.05).dy)
      ..lineTo(p(2.0, 1.38).dx, p(2.0, 1.38).dy)
      ..close();
    canvas.drawPath(t1, paint);
    canvas.drawPath(t2, paint);
  }

  /// TRIAC on a 4 x 4 footprint: MT1 bottom, MT2 top, gate on the left.
  void _drawTriac(
    Canvas canvas,
    void Function(double, double, double, double) line,
    Offset Function(double, double) p,
    Paint paint,
  ) {
    line(2, 0, 2, .8);
    line(2, 3.2, 2, 4);
    line(1.1, .8, 2.9, .8);
    line(1.1, 3.2, 2.9, 3.2);
    final up = Path()
      ..moveTo(p(1.2, 2.0).dx, p(1.2, 2.0).dy)
      ..lineTo(p(2.8, 2.0).dx, p(2.8, 2.0).dy)
      ..lineTo(p(2.0, .85).dx, p(2.0, .85).dy)
      ..close();
    final down = Path()
      ..moveTo(p(1.2, 2.1).dx, p(1.2, 2.1).dy)
      ..lineTo(p(2.8, 2.1).dx, p(2.8, 2.1).dy)
      ..lineTo(p(2.0, 3.15).dx, p(2.0, 3.15).dy)
      ..close();
    canvas.drawPath(up, paint);
    canvas.drawPath(down, paint);
    line(0, 3, 1.0, 3);
    line(1.0, 3, 1.35, 2.6);
  }

  /// Two coils with an optional core, on a 6 x 4 footprint:
  /// primary (pins 0,1) on the left, secondary (pins 2,3) on the right.
  void _drawTransformer(
    Canvas canvas,
    void Function(double, double, double, double) line,
    Offset Function(double, double) p,
    Paint paint, {
    required bool core,
  }) {
    void coil(double x, bool bulgeLeft) {
      line(bulgeLeft ? 0 : 6, 0, x, 0);
      line(x, 0, x, .5);
      line(x, 3.5, x, 4);
      line(bulgeLeft ? 0 : 6, 4, x, 4);
      for (var i = 0; i < 3; i++) {
        final cy = 1.0 + i;
        canvas.drawArc(
          Rect.fromPoints(p(x - .5, cy - .5), p(x + .5, cy + .5)),
          -math.pi / 2,
          bulgeLeft ? -math.pi : math.pi,
          false,
          paint,
        );
      }
    }

    coil(2.2, true);
    coil(3.8, false);
    if (core) {
      line(2.85, .4, 2.85, 3.6);
      line(3.15, .4, 3.15, 3.6);
    } else {
      line(2.75, .4, 2.75, 3.6);
      line(3.25, .4, 3.25, 3.6);
    }
    // Polarity dots.
    final dot = Paint()
      ..color = strokeColor
      ..style = PaintingStyle.fill;
    canvas.drawCircle(p(1.5, .22), 2.0, dot);
    canvas.drawCircle(p(4.5, .22), 2.0, dot);
  }

  /// Diamond controlled source. Output pins (0,1) are on the right, control
  /// pins on the left (4-terminal) or implied (2-terminal CCxS).
  void _drawControlledSource(
    Canvas canvas,
    void Function(double, double, double, double) line,
    Offset Function(double, double) p,
    Paint paint, {
    required bool voltage,
    required bool fourTerminal,
  }) {
    if (fourTerminal) {
      // 6 x 4: out+ (6,0), out- (6,4), ctrl+ (0,0), ctrl- (0,4)
      line(6, 0, 4, 0);
      line(4, 0, 4, .7);
      line(6, 4, 4, 4);
      line(4, 4, 4, 3.3);
      line(0, 0, 1.2, 0);
      line(0, 4, 1.2, 4);
      line(1.2, 0, 1.2, 1.0);
      line(1.2, 4, 1.2, 3.0);
      _plus(line, 1.55, .55, .1);
      line(1.45, 3.45, 1.65, 3.45);
      _drawDiamondBody(canvas, p, paint, 4, 2, voltage);
    } else {
      // 6 x 2: pins (0,1), (6,1)
      line(0, 1, 2.0, 1);
      line(4.0, 1, 6, 1);
      final d = Path()
        ..moveTo(p(3, .1).dx, p(3, .1).dy)
        ..lineTo(p(4.0, 1).dx, p(4.0, 1).dy)
        ..lineTo(p(3, 1.9).dx, p(3, 1.9).dy)
        ..lineTo(p(2.0, 1).dx, p(2.0, 1).dy)
        ..close();
      canvas.drawPath(d, paint);
      if (voltage) {
        _plus(line, 2.55, 1, .1);
        line(3.35, 1, 3.55, 1);
      } else {
        line(2.6, 1, 3.5, 1);
        line(3.5, 1, 3.3, .85);
        line(3.5, 1, 3.3, 1.15);
      }
    }
  }

  void _drawDiamondBody(
    Canvas canvas,
    Offset Function(double, double) p,
    Paint paint,
    double cx,
    double cy,
    bool voltage,
  ) {
    final d = Path()
      ..moveTo(p(cx, cy - 1.3).dx, p(cx, cy - 1.3).dy)
      ..lineTo(p(cx + 1.3, cy).dx, p(cx + 1.3, cy).dy)
      ..lineTo(p(cx, cy + 1.3).dx, p(cx, cy + 1.3).dy)
      ..lineTo(p(cx - 1.3, cy).dx, p(cx - 1.3, cy).dy)
      ..close();
    canvas.drawPath(d, paint);
    void ln(double x1, double y1, double x2, double y2) =>
        canvas.drawLine(p(x1, y1), p(x2, y2), paint);
    if (voltage) {
      ln(cx - .15, cy - .6, cx + .15, cy - .6);
      ln(cx, cy - .75, cx, cy - .45);
      ln(cx - .15, cy + .6, cx + .15, cy + .6);
    } else {
      // Current flows into out+ (top): arrow up.
      ln(cx, cy + .55, cx, cy - .55);
      ln(cx, cy - .55, cx - .18, cy - .3);
      ln(cx, cy - .55, cx + .18, cy - .3);
    }
  }

  /// Relay: coil box (pins 0,1) on the left, a contact (pins 2,3) on the
  /// right, linked by a dashed line.
  void _drawRelay(
    Canvas canvas,
    void Function(double, double, double, double) line,
    Offset Function(double, double) p,
    Paint paint,
  ) {
    line(0, 0, 1.3, 0);
    line(1.3, 0, 1.3, .6);
    line(1.3, 3.4, 1.3, 4);
    line(0, 4, 1.3, 4);
    canvas.drawRect(Rect.fromPoints(p(.8, .6), p(1.8, 3.4)), paint);

    line(6, 0, 4.7, 0);
    line(4.7, 0, 4.7, .9);
    line(6, 4, 4.7, 4);
    line(4.7, 4, 4.7, 3.1);
    _contactDot(canvas, p(4.7, .9), paint..style = PaintingStyle.stroke);
    _contactDot(
      canvas,
      p(4.7, 3.1),
      Paint()
        ..color = strokeColor
        ..style = PaintingStyle.fill,
    );
    if (switchClosed) {
      line(4.7, .9, 4.7, 3.1);
    } else {
      line(4.7, .9, 4.0, 2.7);
    }

    final dash = Paint()
      ..color = strokeColor.withValues(alpha: 0.7)
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth * .7;
    for (var x = 1.9; x < 3.9; x += .4) {
      canvas.drawLine(p(x, 2), p(x + .2, 2), dash);
    }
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
    Paint paint, {
    _DiodeBar bar = _DiodeBar.plain,
  }) {
    line(0, 1, 2.15, 1);
    line(3.85, 1, 6, 1);
    final triangle = Path()
      ..moveTo(p(2.15, .25).dx, p(2.15, .25).dy)
      ..lineTo(p(2.15, 1.75).dx, p(2.15, 1.75).dy)
      ..lineTo(p(3.85, 1).dx, p(3.85, 1).dy)
      ..close();
    canvas.drawPath(triangle, paint);
    line(3.85, .25, 3.85, 1.75);
    switch (bar) {
      case _DiodeBar.schottky:
        // S-shaped cathode ends.
        line(3.85, .25, 4.15, .25);
        line(4.15, .25, 4.15, .45);
        line(3.85, 1.75, 3.55, 1.75);
        line(3.55, 1.75, 3.55, 1.55);
        break;
      case _DiodeBar.tunnel:
        // Both ends of the cathode bar bend the same way.
        line(3.85, .25, 4.15, .25);
        line(3.85, 1.75, 4.15, 1.75);
        break;
      case _DiodeBar.plain:
        break;
    }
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

  /// Filled arrowhead with its tip at [tip] pointing along [dir] (unit grid
  /// coordinates).
  void _arrowHead(
    Canvas canvas,
    Offset Function(double, double) p,
    Paint fill,
    Offset tip,
    Offset dir, {
    double length = .5,
    double halfWidth = .2,
  }) {
    final d = dir / dir.distance;
    final n = Offset(-d.dy, d.dx);
    final back = tip - d * length;
    final a = back + n * halfWidth;
    final b = back - n * halfWidth;
    final path = Path()
      ..moveTo(p(tip.dx, tip.dy).dx, p(tip.dx, tip.dy).dy)
      ..lineTo(p(a.dx, a.dy).dx, p(a.dx, a.dy).dy)
      ..lineTo(p(b.dx, b.dy).dx, p(b.dx, b.dy).dy)
      ..close();
    canvas.drawPath(path, fill);
  }

  /// Pin letter (C/B/E, D/G/S) beside a transistor terminal. Drawn upright
  /// whatever the part's rotation, so it always reads left-to-right.
  void _pinTag(
    Canvas canvas,
    Offset Function(double, double) p,
    String text,
    double gx,
    double gy,
  ) {
    final cell = (p(1, 0) - p(0, 0)).dx;
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: const Color(0xFFFFC857),
          fontSize: (cell * 0.62).clamp(6.0, 13.0),
          fontWeight: FontWeight.w800,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final c = p(gx, gy);
    canvas.save();
    canvas.translate(c.dx, c.dy);
    if (flipped) canvas.scale(-1, 1);
    canvas.rotate(-rotationQuarterTurns * math.pi / 2);
    tp.paint(canvas, Offset(-tp.width / 2, -tp.height / 2));
    canvas.restore();
  }

  /// Circle-less BJT on a 4 x 4 footprint:
  /// collector (3,0), base (0,2), emitter (3,4).
  ///
  /// A base plate with angled collector / emitter legs that run straight to
  /// the pin column and then drop vertically to the pins (no horizontal
  /// bend at the end). The emitter arrow points away from the base for NPN
  /// and toward it for PNP.
  void _drawBjt(
    Canvas canvas,
    void Function(double, double, double, double) line,
    Offset Function(double, double) p,
    Paint paint,
    Paint fillPaint, {
    required bool pnp,
  }) {
    const plateX = 1.7;
    const colX = 3.0;
    // Base lead and plate.
    line(0, 2, plateX, 2);
    line(plateX, 1.25, plateX, 2.75);

    // Collector: plate -> pin column -> up to the pin.
    line(plateX, 1.68, colX, 1.08);
    line(colX, 1.08, colX, 0);

    // Emitter: plate -> pin column -> down to the pin.
    line(plateX, 2.32, colX, 2.92);
    line(colX, 2.92, colX, 4);

    const dir = Offset(colX - plateX, 0.6);
    if (pnp) {
      _arrowHead(
        canvas,
        p,
        fillPaint,
        const Offset(plateX + 0.12, 2.32 + 0.048),
        -dir,
        length: .75,
        halfWidth: .22,
      );
    } else {
      _arrowHead(
        canvas,
        p,
        fillPaint,
        const Offset(colX, 2.92),
        dir,
        length: .75,
        halfWidth: .22,
      );
    }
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

  /// Common FET leads on a 4 x 4 footprint: gate (0,2), drain (4,0),
  /// source (4,4).
  void _fetLeads(
    void Function(double, double, double, double) line, {
    required double channelX,
    required double drainY,
    required double sourceY,
  }) {
    // Straight across to the pin column, then straight to the pin.
    line(channelX, drainY, 4, drainY);
    line(4, drainY, 4, 0);
    line(channelX, sourceY, 4, sourceY);
    line(4, sourceY, 4, 4);
  }

  /// Insulated-gate FET (enhancement = broken channel, depletion = solid).
  void _drawMosfet(
    Canvas canvas,
    void Function(double, double, double, double) line,
    Offset Function(double, double) p,
    Paint paint,
    Paint fillPaint, {
    required bool pChannel,
    bool depletion = false,
  }) {
    line(0, 2, 1.8, 2);
    line(1.8, .8, 1.8, 3.2); // gate plate
    if (depletion) {
      line(2.4, .7, 2.4, 3.3);
    } else {
      line(2.4, .7, 2.4, 1.3);
      line(2.4, 1.7, 2.4, 2.3);
      line(2.4, 2.7, 2.4, 3.3);
    }
    _fetLeads(line, channelX: 2.4, drainY: 1.0, sourceY: 3.0);
    // Short body stub carrying the polarity arrow (N: pointing at the
    // channel, P: pointing away from it).
    line(2.4, 2, 3.1, 2);
    if (pChannel) {
      _arrowHead(canvas, p, fillPaint, const Offset(3.1, 2), const Offset(1, 0),
          length: .4, halfWidth: .16);
    } else {
      _arrowHead(canvas, p, fillPaint, const Offset(2.4, 2), const Offset(-1, 0),
          length: .4, halfWidth: .16);
    }
  }

  /// Junction FET: solid channel, gate arrow (N: toward the channel).
  void _drawJfet(
    Canvas canvas,
    void Function(double, double, double, double) line,
    Offset Function(double, double) p,
    Paint paint,
    Paint fillPaint, {
    required bool pChannel,
  }) {
    line(0, 2, 2.4, 2);
    line(2.4, .7, 2.4, 3.3);
    _fetLeads(line, channelX: 2.4, drainY: 1.0, sourceY: 3.0);
    if (pChannel) {
      _arrowHead(canvas, p, fillPaint, const Offset(1.3, 2), const Offset(-1, 0),
          length: .45, halfWidth: .18);
    } else {
      _arrowHead(canvas, p, fillPaint, const Offset(2.4, 2), const Offset(1, 0),
          length: .45, halfWidth: .18);
    }
  }

  /// IGBT: insulated gate on the left, collector plate with an emitter arrow.
  void _drawIgbt(
    Canvas canvas,
    void Function(double, double, double, double) line,
    Offset Function(double, double) p,
    Paint paint,
    Paint fillPaint,
  ) {
    line(0, 2, 1.7, 2);
    line(1.7, .8, 1.7, 3.2); // gate plate
    line(2.3, .8, 2.3, 3.2); // collector-emitter plate
    line(2.3, 1.1, 4, 1.1);
    line(4, 1.1, 4, 0);
    line(2.3, 2.9, 4, 2.9);
    line(4, 2.9, 4, 4);
    _arrowHead(canvas, p, fillPaint, const Offset(3.4, 2.9), const Offset(1, 0),
        length: .45, halfWidth: .17);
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
        oldDelegate.switchPosition != switchPosition ||
        oldDelegate.wiperPosition != wiperPosition ||
        oldDelegate.rotationQuarterTurns != rotationQuarterTurns ||
        oldDelegate.flipped != flipped ||
        !_sameLevels(oldDelegate.pinLevels, pinLevels);
  }

  static bool _sameLevels(List<int>? a, List<int>? b) {
    if (identical(a, b)) return true;
    if (a == null || b == null || a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}


enum _Wave { none, sine, square, pulse, triangle, sawtooth }

enum _DiodeBar { plain, schottky, tunnel }

/// Short block-diagram captions for IC-style parts that have no
/// schematic glyph of their own.
const Map<String, String> _blockLabels = {
  '555 timer': '555',
  'Voltage regulator': 'REG',
  'Adjustable voltage regulator': 'ADJ',
  'Differential amplifier': 'DIFF',
  'Instrumentation amplifier': 'INA',
  'Current mirror': 'CM',
  'Voltage reference': 'VREF',
  'Oscillator': 'OSC',
  'Active low-pass filter': 'LPF',
  'Active high-pass filter': 'HPF',
  'Band-pass filter': 'BPF',
  'Band-stop filter': 'BSF',
  'Integrator': '\u222B',
  'Differentiator': 'd/dt',
  'Rectifier': 'RECT',
  'Clipper': 'CLIP',
  'Clamper': 'CLMP',
  'Peak detector': 'PEAK',
  'Sample-and-hold circuit': 'S/H',
  'Charge pump': 'CP',
  'Phase-locked loop (PLL)': 'PLL',
};
