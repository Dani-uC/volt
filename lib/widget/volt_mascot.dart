import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';

/// Expressions the mascot can show. Changing [VoltMascot.emotion] morphs
/// smoothly from the current face to the new one.
enum VoltEmotion {
  happy,
  excited,
  curious,
  thinking,
  surprised,
  sleepy,
  sad,
  wink,
  engineering,
}

class VoltMascot extends StatefulWidget {
  final double size;
  final VoltEmotion emotion;

  const VoltMascot({
    super.key,
    this.size = 140,
    this.emotion = VoltEmotion.happy,
  });

  @override
  State<VoltMascot> createState() => _VoltMascotState();
}

class _VoltMascotState extends State<VoltMascot>
    with TickerProviderStateMixin {
  late final AnimationController _loop;
  late final AnimationController _trans;
  late _Face _from;
  late _Face _to;

  @override
  void initState() {
    super.initState();

    _loop = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3600),
    )..repeat();

    _trans = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 420),
      value: 1,
    );

    _to = _Face.of(widget.emotion);
    _from = _to;
  }

  @override
  void didUpdateWidget(VoltMascot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.emotion != widget.emotion) {
      // Start the new morph from whatever face is currently on screen.
      final k = Curves.easeInOutCubic.transform(_trans.value);
      _from = _Face.lerp(_from, _to, k);
      _to = _Face.of(widget.emotion);
      _trans.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _loop.dispose();
    _trans.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: widget.size,
      height: widget.size * 1.18,
      child: CustomPaint(
        painter: _MascotPainter(
          loop: _loop,
          transition: _trans.drive(CurveTween(curve: Curves.easeInOutCubic)),
          from: _from,
          to: _to,
        ),
      ),
    );
  }
}

// ============================================================
// FACE SPECS
//
// Every emotion is just a set of numbers. The painter blends
// two specs by a 0..1 factor, which is what makes transitions
// smooth instead of snapping.
// ============================================================

enum _Sym { none, sparkles, question, exclaim, zzz, dots, tear, gear }

class _Face {
  final Color accent;

  // Eyes: "happy arc" (^) and "open eye" are cross-faded.
  final double arcL, arcR;
  final double openL, openR;
  final double lidL, lidR; // top lid cover 0..1
  final double sadLid; // outer lid droop
  final double lidDrift; // slow lid movement (sleepy)
  final double lookX, lookY;

  // Brows.
  final double browA, browLiftL, browLiftR, browTilt;

  // Mouth.
  final double mouthW, mouthCurve, mouthOpen, mouthY, mouthSkew;

  // Body language.
  final double headTilt, headDy, sway;
  final double bobA, bobB; // float amplitude at 1x and 2x per loop
  final double handUp; // 1 = thumbs-up, 0 = arm resting
  final double energy; // glow strength
  final double outfit; // 0..1 engineering gear (hard hat, vest, wrench)
  final _Sym symbol;

  const _Face({
    required this.accent,
    this.arcL = 0,
    this.arcR = 0,
    this.openL = 0,
    this.openR = 0,
    this.lidL = 0,
    this.lidR = 0,
    this.sadLid = 0,
    this.lidDrift = 0,
    this.lookX = 0,
    this.lookY = 0,
    this.browA = 0,
    this.browLiftL = 0,
    this.browLiftR = 0,
    this.browTilt = 0,
    this.mouthW = 10,
    this.mouthCurve = 12,
    this.mouthOpen = 0,
    this.mouthY = 73,
    this.mouthSkew = 0,
    this.headTilt = 0,
    this.headDy = 0,
    this.sway = 0.03,
    this.bobA = 2.0,
    this.bobB = 0,
    this.handUp = 0,
    this.energy = 1,
    this.outfit = 0,
    this.symbol = _Sym.none,
  });

  static const _happy = _Face(
    accent: Color(0xFF4DF5A8),
    arcL: 1,
    arcR: 1,
    handUp: 1,
    symbol: _Sym.sparkles,
  );

  static const _excited = _Face(
    accent: Color(0xFF6BFFB6),
    openL: 1.1,
    openR: 1.1,
    browA: 1,
    browLiftL: 3,
    browLiftR: 3,
    mouthW: 11,
    mouthCurve: 8,
    mouthOpen: 8,
    mouthY: 72,
    sway: 0.05,
    bobA: 0.6,
    bobB: 2.6,
    handUp: 1,
    energy: 1.25,
    symbol: _Sym.sparkles,
  );

  static const _curious = _Face(
    accent: Color(0xFF5CCBFF),
    openL: 0.9,
    openR: 1.1,
    lookX: 3,
    lookY: -1,
    browA: 1,
    browLiftL: 0.5,
    browLiftR: 5,
    mouthW: 5,
    mouthCurve: 3,
    mouthY: 77,
    mouthSkew: 2,
    headTilt: 0.12,
    sway: 0.015,
    bobA: 1.4,
    symbol: _Sym.question,
  );

  static const _thinking = _Face(
    accent: Color(0xFFFFC857),
    openL: 1,
    openR: 1,
    lookX: 4,
    lookY: -4,
    browA: 1,
    browLiftL: -1.5,
    browLiftR: 3,
    browTilt: -1.2,
    mouthW: 5,
    mouthCurve: -1,
    mouthY: 78,
    mouthSkew: 2.5,
    headTilt: -0.07,
    sway: 0.02,
    bobA: 1.2,
    symbol: _Sym.dots,
  );

  static const _surprised = _Face(
    accent: Color(0xFFBDF2FF),
    openL: 1.25,
    openR: 1.25,
    browA: 1,
    browLiftL: 6,
    browLiftR: 6,
    mouthW: 4.5,
    mouthCurve: -4,
    mouthOpen: 11,
    mouthY: 74,
    headDy: -1.5,
    sway: 0,
    bobA: 0.6,
    energy: 1.3,
    symbol: _Sym.exclaim,
  );

  static const _sleepy = _Face(
    accent: Color(0xFF7FA8E8),
    openL: 1,
    openR: 1,
    lidL: 0.6,
    lidR: 0.6,
    sadLid: 0.2,
    lidDrift: 0.25,
    lookY: 3,
    mouthW: 4,
    mouthCurve: 0,
    mouthOpen: 3,
    mouthY: 78,
    headTilt: 0.14,
    headDy: 3.5,
    sway: 0.01,
    bobA: 1.0,
    energy: 0.35,
    symbol: _Sym.zzz,
  );

  static const _sad = _Face(
    accent: Color(0xFF7AA2F7),
    openL: 0.95,
    openR: 0.95,
    lidL: 0.15,
    lidR: 0.15,
    sadLid: 1,
    lookY: 3,
    browA: 1,
    browLiftL: 1,
    browLiftR: 1,
    browTilt: 3,
    mouthW: 8,
    mouthCurve: -8,
    mouthY: 80,
    headTilt: -0.08,
    headDy: 2.5,
    sway: 0.01,
    bobA: 0.7,
    energy: 0.6,
    symbol: _Sym.tear,
  );

  static const _wink = _Face(
    accent: Color(0xFF4DF5A8),
    openL: 1,
    arcR: 1,
    mouthSkew: 2.5,
    headTilt: 0.06,
    handUp: 1,
    symbol: _Sym.sparkles,
  );

  static const _engineering = _Face(
    accent: Color(0xFF2FD6E8),
    openL: 0.95,
    openR: 0.95,
    lookY: 1.5,
    browA: 1,
    browTilt: -2.5,
    mouthW: 6.5,
    mouthCurve: 5,
    mouthY: 77,
    mouthSkew: 1.5,
    headTilt: 0.03,
    sway: 0.02,
    bobA: 1.4,
    energy: 1.1,
    outfit: 1,
    symbol: _Sym.gear,
  );

  static _Face of(VoltEmotion e) {
    switch (e) {
      case VoltEmotion.happy:
        return _happy;
      case VoltEmotion.excited:
        return _excited;
      case VoltEmotion.curious:
        return _curious;
      case VoltEmotion.thinking:
        return _thinking;
      case VoltEmotion.surprised:
        return _surprised;
      case VoltEmotion.sleepy:
        return _sleepy;
      case VoltEmotion.sad:
        return _sad;
      case VoltEmotion.wink:
        return _wink;
      case VoltEmotion.engineering:
        return _engineering;
    }
  }

  static _Face lerp(_Face a, _Face b, double k) {
    double l(double x, double y) => x + (y - x) * k;
    return _Face(
      accent: Color.lerp(a.accent, b.accent, k)!,
      arcL: l(a.arcL, b.arcL),
      arcR: l(a.arcR, b.arcR),
      openL: l(a.openL, b.openL),
      openR: l(a.openR, b.openR),
      lidL: l(a.lidL, b.lidL),
      lidR: l(a.lidR, b.lidR),
      sadLid: l(a.sadLid, b.sadLid),
      lidDrift: l(a.lidDrift, b.lidDrift),
      lookX: l(a.lookX, b.lookX),
      lookY: l(a.lookY, b.lookY),
      browA: l(a.browA, b.browA),
      browLiftL: l(a.browLiftL, b.browLiftL),
      browLiftR: l(a.browLiftR, b.browLiftR),
      browTilt: l(a.browTilt, b.browTilt),
      mouthW: l(a.mouthW, b.mouthW),
      mouthCurve: l(a.mouthCurve, b.mouthCurve),
      mouthOpen: l(a.mouthOpen, b.mouthOpen),
      mouthY: l(a.mouthY, b.mouthY),
      mouthSkew: l(a.mouthSkew, b.mouthSkew),
      headTilt: l(a.headTilt, b.headTilt),
      headDy: l(a.headDy, b.headDy),
      sway: l(a.sway, b.sway),
      bobA: l(a.bobA, b.bobA),
      bobB: l(a.bobB, b.bobB),
      handUp: l(a.handUp, b.handUp),
      energy: l(a.energy, b.energy),
      outfit: l(a.outfit, b.outfit),
      symbol: b.symbol,
    );
  }
}

// ============================================================
// VOLT MASCOT PAINTER
//
// Light source: top-left. Soft contact shadows, edge vignettes
// and a cool rim light on the lower-right give the materials
// depth. The rim, eyes, antenna and ear-cup rings all follow the
// emotion's accent colour; the chest V stays brand green.
// ============================================================

class _MascotPainter extends CustomPainter {
  final Animation<double> loop;
  final Animation<double> transition;
  final _Face from;
  final _Face to;

  _MascotPainter({
    required this.loop,
    required this.transition,
    required this.from,
    required this.to,
  }) : super(repaint: Listenable.merge([loop, transition]));

  static const green = Color(0xFF4DF5A8);
  static const _graphite = Color(0xFF1B2843);

  static const _silverColors = [
    Color(0xFFFFFFFF),
    Color(0xFFDCE5F3),
    Color(0xFFA7B8D2),
    Color(0xFF75899F),
  ];
  static const _silverStops = [0.0, 0.3, 0.7, 1.0];

  // Per-frame state, set at the start of paint().
  late _Face _f;
  double _k = 1;
  double _t = 0;

  Color get _accent => _f.accent;

  @override
  void paint(Canvas canvas, Size size) {
    const designWidth = 160.0;
    const designHeight = 190.0;

    final scale = math.min(
      size.width / designWidth,
      size.height / designHeight,
    );

    canvas.save();
    canvas.translate(
      (size.width - designWidth * scale) / 2,
      (size.height - designHeight * scale) / 2,
    );
    canvas.scale(scale);

    _k = transition.value;
    _f = _Face.lerp(from, to, _k);
    _t = loop.value;

    final t = _t;
    final f = _f;
    const twoPi = math.pi * 2;

    final floatY = math.sin(t * twoPi) * f.bobA + math.sin(t * twoPi * 2) * f.bobB;
    final tilt = f.headTilt + math.sin(t * twoPi) * f.sway;
    final glow = (0.6 + 0.4 * math.sin(t * twoPi * 2)) * f.energy;

    double blinkAt(double c) => math.max(0.0, 1.0 - (t - c).abs() / 0.025);
    final blink = math.max(blinkAt(0.72), blinkAt(0.27));

    final pop = math.max(0.0, math.sin(t * twoPi * 2));

    _drawShadow(canvas, floatY);

    canvas.translate(0, floatY);

    _drawBody(canvas, glow, t);
    _drawLeftArm(canvas);
    _drawRightArm(canvas);
    _drawShoulders(canvas);

    // Head pivots around the neck.
    canvas.save();
    canvas.translate(0, f.headDy);
    canvas.translate(80, 112);
    canvas.rotate(tilt);
    canvas.translate(-80, -112);
    _drawAntenna(canvas, t, glow);
    _drawHead(canvas, blink);
    canvas.restore();

    _drawHand(canvas, pop);
    _drawSymbols(canvas);

    canvas.restore();
  }

  // ----------------------------------------------------------
  // HELPERS
  // ----------------------------------------------------------

  Color _lighten(Color c, double a) => Color.lerp(c, Colors.white, a)!;
  Color _darken(Color c, double a) => Color.lerp(c, Colors.black, a)!;

  double _symAlpha(_Sym s) {
    var a = 0.0;
    if (from.symbol == s) a += 1 - _k;
    if (to.symbol == s) a += _k;
    return a;
  }

  Shader _silver(
    Rect r, {
    Alignment begin = Alignment.topLeft,
    Alignment end = Alignment.bottomRight,
  }) {
    return LinearGradient(
      begin: begin,
      end: end,
      colors: _silverColors,
      stops: _silverStops,
    ).createShader(r);
  }

  void _sphere(Canvas canvas, Offset c, double r) {
    canvas.drawCircle(
      c.translate(0.8, 2),
      r,
      Paint()
        ..color = Colors.black.withValues(alpha: 0.35)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.5),
    );
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..shader = const RadialGradient(
          center: Alignment(-0.4, -0.5),
          radius: 1.1,
          colors: [
            Colors.white,
            Color(0xFFC3D0E6),
            Color(0xFF7B8FAE),
          ],
          stops: [0.0, 0.5, 1.0],
        ).createShader(Rect.fromCircle(center: c, radius: r)),
    );
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.8
        ..color = const Color(0xFF4B5F80).withValues(alpha: 0.6),
    );
  }

  void _limb(Canvas canvas, Path path, double w) {
    final bounds = path.getBounds().inflate(w);

    // Contact shadow.
    canvas.save();
    canvas.translate(0, 2);
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = w + 3
        ..strokeCap = StrokeCap.round
        ..color = Colors.black.withValues(alpha: 0.3)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.5),
    );
    canvas.restore();

    // Dark inner structure visible as an outline.
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = w + 2
        ..strokeCap = StrokeCap.round
        ..color = _graphite,
    );

    // Silver shell.
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = w
        ..strokeCap = StrokeCap.round
        ..shader = _silver(bounds),
    );

    // Soft specular.
    canvas.save();
    canvas.translate(-1.6, -1.6);
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = w * 0.26
        ..strokeCap = StrokeCap.round
        ..color = Colors.white.withValues(alpha: 0.5)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1),
    );
    canvas.restore();
  }

  // ----------------------------------------------------------
  // SHADOW
  // ----------------------------------------------------------

  void _drawShadow(Canvas canvas, double floatY) {
    final rect = Rect.fromCenter(
      center: const Offset(80, 179),
      width: 92 - floatY * 2.5,
      height: 11,
    );
    canvas.drawOval(
      rect,
      Paint()
        ..shader = RadialGradient(
          colors: [
            Colors.black.withValues(alpha: 0.4),
            Colors.transparent,
          ],
        ).createShader(rect),
    );
  }

  // ----------------------------------------------------------
  // BODY
  // ----------------------------------------------------------

  void _drawBody(Canvas canvas, double glow, double t) {
    // Neck with segment lines.
    final neck = RRect.fromRectAndRadius(
      const Rect.fromLTWH(70, 103, 20, 15),
      const Radius.circular(4),
    );
    canvas.drawRRect(neck, Paint()..color = const Color(0xFF223250));
    final seam = Paint()
      ..color = Colors.white.withValues(alpha: 0.12)
      ..strokeWidth = 1;
    canvas.drawLine(const Offset(71, 108), const Offset(89, 108), seam);
    canvas.drawLine(const Offset(71, 112.5), const Offset(89, 112.5), seam);

    // Torso.
    final torso = RRect.fromRectAndCorners(
      const Rect.fromLTWH(50, 114, 60, 58),
      topLeft: const Radius.circular(24),
      topRight: const Radius.circular(24),
      bottomLeft: const Radius.circular(16),
      bottomRight: const Radius.circular(16),
    );

    canvas.drawRRect(
      torso.shift(const Offset(0, 3)),
      Paint()
        ..color = Colors.black.withValues(alpha: 0.4)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
    );

    canvas.drawRRect(
      torso,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF34466A), Color(0xFF15213A), Color(0xFF0B1426)],
          stops: [0.0, 0.55, 1.0],
        ).createShader(const Rect.fromLTWH(50, 114, 60, 58)),
    );

    // Metal rim on the torso.
    canvas.drawRRect(
      torso.deflate(0.6),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..shader = _silver(const Rect.fromLTWH(50, 114, 60, 58))
        ..color = Colors.white,
    );

    // Recessed chest plate.
    final plate = RRect.fromRectAndRadius(
      const Rect.fromLTWH(60, 122, 40, 40),
      const Radius.circular(14),
    );
    canvas.drawRRect(
      plate,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF0B1426), Color(0xFF16233C)],
        ).createShader(const Rect.fromLTWH(60, 122, 40, 40)),
    );
    canvas.drawRRect(
      plate,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.9
        ..color = Colors.white.withValues(alpha: 0.12),
    );

    _drawEmblem(canvas, glow, t);

    // Status LEDs.
    for (final dx in const [-11.0, 11.0]) {
      canvas.drawCircle(
        Offset(80 + dx, 153),
        1.5,
        Paint()..color = green.withValues(alpha: (0.35 + 0.5 * glow).clamp(0.0, 1.0)),
      );
    }

    _drawVest(canvas);

    // Lower panel seam.
    canvas.drawLine(
      const Offset(60, 165),
      const Offset(100, 165),
      Paint()
        ..color = Colors.white.withValues(alpha: 0.08)
        ..strokeWidth = 1,
    );
  }

  // ----------------------------------------------------------
  // ENGINEERING GEAR: hi-vis vest
  // Orange vest with reflective tape; the chest window keeps the
  // V emblem visible.
  // ----------------------------------------------------------

  void _drawVest(Canvas canvas) {
    final o = _f.outfit;
    if (o < 0.01) return;

    final torso = RRect.fromRectAndCorners(
      const Rect.fromLTWH(50, 114, 60, 58),
      topLeft: const Radius.circular(24),
      topRight: const Radius.circular(24),
      bottomLeft: const Radius.circular(16),
      bottomRight: const Radius.circular(16),
    );
    final window = RRect.fromRectAndRadius(
      const Rect.fromLTWH(58.5, 120.5, 43, 43),
      const Radius.circular(15),
    );

    final vest = Path()
      ..fillType = PathFillType.evenOdd
      ..addRRect(torso)
      ..addRRect(window);

    canvas.saveLayer(
      const Rect.fromLTWH(40, 105, 80, 75),
      Paint()..color = Colors.white.withValues(alpha: o),
    );

    // Fabric.
    canvas.drawPath(
      vest,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFFFA64D), Color(0xFFFF6B00), Color(0xFFC94700)],
          stops: [0.0, 0.5, 1.0],
        ).createShader(torso.outerRect),
    );

    canvas.save();
    canvas.clipPath(vest);

    // Shading at the outer edge and around the chest window.
    canvas.drawRRect(
      torso,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 8
        ..color = const Color(0xFF7A2A00).withValues(alpha: 0.35)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
    );
    canvas.drawRRect(
      window,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5
        ..color = Colors.black.withValues(alpha: 0.4)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
    );

    // Reflective tape: two vertical bands and one around the waist.
    const tape = [
      Rect.fromLTWH(52.4, 120, 3.8, 46),
      Rect.fromLTWH(103.8, 120, 3.8, 46),
      Rect.fromLTWH(48, 164.6, 64, 3.6),
    ];
    for (final r in tape) {
      canvas.drawRect(
        r,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFFF7FAFF), Color(0xFFB9C6DA)],
          ).createShader(r),
      );
      canvas.drawRect(
        r,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.6
          ..color = const Color(0xFF5A2A10).withValues(alpha: 0.35),
      );
    }

    canvas.restore();

    // Window rim.
    canvas.drawRRect(
      window,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.8
        ..color = const Color(0xFFFFC38A).withValues(alpha: 0.55),
    );

    canvas.restore();
  }

  // ----------------------------------------------------------
  // CHEST EMBLEM
  // Faceted split-V: left facet catches the light, right facet
  // sits in shade. A thin echo outline, a soft bloom and an
  // occasional light sweep keep it refined rather than loud.
  // ----------------------------------------------------------

  void _drawEmblem(Canvas canvas, double glow, double t) {
    final left = Path()
      ..moveTo(65, 131)
      ..lineTo(74, 131)
      ..lineTo(80, 146)
      ..lineTo(80, 156)
      ..close();

    final right = Path()
      ..moveTo(95, 131)
      ..lineTo(86, 131)
      ..lineTo(80, 146)
      ..lineTo(80, 156)
      ..close();

    final whole = Path()
      ..addPath(left, Offset.zero)
      ..addPath(right, Offset.zero);

    // Soft bloom.
    canvas.drawPath(
      whole,
      Paint()
        ..color = green.withValues(alpha: (0.5 * glow).clamp(0.0, 1.0))
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
    );

    // Thin echo outline around the V.
    const pivot = Offset(80, 143.5);
    const echo = 1.2;
    canvas.save();
    canvas.translate(pivot.dx, pivot.dy);
    canvas.scale(echo);
    canvas.translate(-pivot.dx, -pivot.dy);
    canvas.drawPath(
      whole,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.8 / echo
        ..strokeJoin = StrokeJoin.round
        ..color = const Color(0xFFB8C8E0).withValues(alpha: 0.35),
    );
    canvas.restore();

    const bounds = Rect.fromLTWH(65, 131, 30, 25);

    // Lit facet.
    canvas.drawPath(
      left,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFC9FFE3), green, Color(0xFF22C98A)],
          stops: [0.0, 0.5, 1.0],
        ).createShader(bounds),
    );

    // Shaded facet.
    canvas.drawPath(
      right,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topRight,
          end: Alignment.bottomLeft,
          colors: [Color(0xFF2FDB98), Color(0xFF14A06E), Color(0xFF0C6F4E)],
          stops: [0.0, 0.55, 1.0],
        ).createShader(bounds),
    );

    // Crease where the facets meet.
    canvas.drawLine(
      const Offset(80, 146),
      const Offset(80, 156),
      Paint()
        ..color = const Color(0xFF053A29).withValues(alpha: 0.55)
        ..strokeWidth = 0.9,
    );

    // Top-edge highlight.
    canvas.drawLine(
      const Offset(65.6, 131.4),
      const Offset(73.4, 131.4),
      Paint()
        ..color = Colors.white.withValues(alpha: 0.8)
        ..strokeWidth = 0.9
        ..strokeCap = StrokeCap.round,
    );

    // Light sweep, once per loop.
    final s = ((t - 0.25) / 0.3).clamp(0.0, 1.0);
    if (s > 0.0 && s < 1.0) {
      final x = 55 + s * 50;
      final band = Path()
        ..moveTo(x, 128)
        ..lineTo(x + 7, 128)
        ..lineTo(x - 3, 158)
        ..lineTo(x - 10, 158)
        ..close();

      canvas.save();
      canvas.clipPath(whole);
      canvas.drawPath(
        band,
        Paint()..color = Colors.white.withValues(alpha: 0.55 * math.sin(math.pi * s)),
      );
      canvas.restore();
    }
  }

  // ----------------------------------------------------------
  // ARMS
  // ----------------------------------------------------------

  void _drawShoulders(Canvas canvas) {
    _sphere(canvas, const Offset(49, 129), 11);
    _sphere(canvas, const Offset(111, 129), 11);
  }

  void _drawLeftArm(Canvas canvas) {
    final arm = Path()
      ..moveTo(49, 130)
      ..quadraticBezierTo(33, 140, 38, 156);

    _limb(canvas, arm, 11);
    _drawWrench(canvas);
    _restingFist(canvas, const Offset(39, 162));
  }

  // ----------------------------------------------------------
  // ENGINEERING GEAR: wrench held in the left fist
  // ----------------------------------------------------------

  void _drawWrench(Canvas canvas) {
    final o = _f.outfit;
    if (o < 0.01) return;

    final twirl = math.sin(_t * math.pi * 4) * 0.05;

    canvas.saveLayer(
      const Rect.fromLTWH(0, 100, 90, 90),
      Paint()..color = Colors.white.withValues(alpha: o),
    );
    canvas.translate(41, 161);
    canvas.rotate(-0.55 + twirl);

    final handle = RRect.fromRectAndRadius(
      const Rect.fromLTWH(-3.4, -27, 6.8, 38),
      const Radius.circular(3.4),
    );
    final head = Path.combine(
      PathOperation.difference,
      Path()..addOval(const Rect.fromLTWH(-8, -39, 16, 16)),
      Path()..addRect(const Rect.fromLTWH(-3.2, -42, 6.4, 10)),
    );

    final shadow = Paint()
      ..color = Colors.black.withValues(alpha: 0.35)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2);
    canvas.save();
    canvas.translate(1, 2);
    canvas.drawRRect(handle, shadow);
    canvas.drawPath(head, shadow);
    canvas.restore();

    final metal = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.centerLeft,
        end: Alignment.centerRight,
        colors: [Color(0xFFF4F8FF), Color(0xFFAFC0D8), Color(0xFF6F84A6)],
      ).createShader(const Rect.fromLTWH(-8, -40, 16, 52));
    final edge = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.9
      ..strokeJoin = StrokeJoin.round
      ..color = const Color(0xFF3A4C6B).withValues(alpha: 0.8);

    canvas.drawRRect(handle, metal);
    canvas.drawRRect(handle, edge);
    canvas.drawPath(head, metal);
    canvas.drawPath(head, edge);

    canvas.restore();
  }

  void _restingFist(Canvas canvas, Offset c) {
    _sphere(canvas, c, 10.5);

    canvas.drawArc(
      Rect.fromCircle(center: c, radius: 6.5),
      0.4,
      1.6,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.9
        ..color = const Color(0xFF4B5F80).withValues(alpha: 0.55),
    );
  }

  // The right arm blends between a raised thumbs-up pose and a
  // relaxed pose at the side, driven by the emotion's handUp value.
  Offset get _armEnd => Offset.lerp(
        const Offset(122, 156),
        const Offset(136, 118),
        _f.handUp,
      )!;

  void _drawRightArm(Canvas canvas) {
    final up = _f.handUp;
    final end = _armEnd;
    final ctrl = Offset.lerp(const Offset(128, 141), const Offset(133, 134), up)!;

    final arm = Path()
      ..moveTo(111, 130)
      ..quadraticBezierTo(ctrl.dx, ctrl.dy, end.dx, end.dy);

    _limb(canvas, arm, 11);

    final a = 1 - up;
    if (a > 0.01) {
      canvas.saveLayer(null, Paint()..color = Colors.white.withValues(alpha: a));
      _restingFist(canvas, end + const Offset(-1, 6));
      canvas.restore();
    }
  }

  // ----------------------------------------------------------
  // THUMBS-UP HAND (drawn in front of the head)
  // ----------------------------------------------------------

  void _drawHand(Canvas canvas, double pop) {
    final up = _f.handUp;
    if (up < 0.01) return;

    final end = _armEnd;
    const upEnd = Offset(136, 118);
    const wrist = Offset(136, 121);

    canvas.saveLayer(null, Paint()..color = Colors.white.withValues(alpha: up));

    canvas.translate(end.dx - upEnd.dx, end.dy - upEnd.dy);
    canvas.translate(0, -pop * 2.5 * up);
    canvas.translate(wrist.dx, wrist.dy);
    canvas.rotate(-pop * 0.05 * up);
    canvas.translate(-wrist.dx, -wrist.dy);

    // Wrist cuff.
    final cuff = RRect.fromRectAndRadius(
      Rect.fromCenter(center: const Offset(136, 121), width: 16, height: 6),
      const Radius.circular(3),
    );
    canvas.drawRRect(cuff, Paint()..color = _graphite);
    canvas.drawRRect(
      cuff.deflate(1),
      Paint()..shader = _silver(cuff.outerRect),
    );

    const handGrad = LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [Colors.white, Color(0xFFD3DEEF), Color(0xFF8BA0C1)],
      stops: [0.0, 0.5, 1.0],
    );
    final outline = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.9
      ..color = const Color(0xFF4B5F80).withValues(alpha: 0.6);

    // Thumb.
    final thumb = RRect.fromRectAndRadius(
      const Rect.fromLTWH(125, 77, 12, 30),
      const Radius.circular(6),
    );
    canvas.drawRRect(
      thumb.shift(const Offset(0.8, 1.5)),
      Paint()
        ..color = Colors.black.withValues(alpha: 0.3)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2),
    );
    canvas.drawRRect(
      thumb,
      Paint()..shader = handGrad.createShader(thumb.outerRect),
    );
    canvas.drawRRect(thumb, outline);

    // Fist base.
    final fist = RRect.fromRectAndRadius(
      const Rect.fromLTWH(122, 95, 28, 25),
      const Radius.circular(9),
    );
    canvas.drawRRect(
      fist.shift(const Offset(0.8, 1.8)),
      Paint()
        ..color = Colors.black.withValues(alpha: 0.3)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2),
    );
    canvas.drawRRect(
      fist,
      Paint()..shader = handGrad.createShader(fist.outerRect),
    );
    canvas.drawRRect(fist, outline);

    // Curled fingers.
    for (int i = 0; i < 4; i++) {
      final f = RRect.fromRectAndRadius(
        Rect.fromLTWH(131, 96.5 + i * 5.7, 18, 5.6),
        const Radius.circular(2.8),
      );
      canvas.drawRRect(
        f,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFFF4F8FF), Color(0xFFB4C4DD)],
          ).createShader(f.outerRect),
      );
      canvas.drawRRect(f, outline..strokeWidth = 0.7);
    }

    canvas.restore();
  }

  // ----------------------------------------------------------
  // HEAD
  // ----------------------------------------------------------

  void _drawHead(Canvas canvas, double blink) {
    final shell = RRect.fromRectAndRadius(
      const Rect.fromLTWH(24, 16, 108, 92),
      const Radius.circular(44),
    );

    // Far ear cup sits behind the shell.
    _drawEarCup(canvas, const Offset(133, 64), shaded: true);

    // Drop shadow onto body.
    canvas.drawRRect(
      shell.shift(const Offset(0, 5)),
      Paint()
        ..color = Colors.black.withValues(alpha: 0.4)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
    );

    // Shell.
    canvas.drawRRect(
      shell,
      Paint()..shader = _silver(shell.outerRect),
    );

    // Edge vignette, so the shell reads as a curved surface.
    canvas.save();
    canvas.clipRRect(shell);
    canvas.drawRRect(
      shell,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 10
        ..color = const Color(0xFF203050).withValues(alpha: 0.28)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
    );
    canvas.restore();

    // Cool rim light, lower right (takes the emotion's colour).
    canvas.drawArc(
      const Rect.fromLTWH(25, 17, 106, 90),
      0.15,
      1.2,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round
        ..color = _accent.withValues(alpha: 0.35)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.5),
    );

    // Top-left specular.
    canvas.drawArc(
      const Rect.fromLTWH(30, 21, 96, 80),
      3.55,
      1.3,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round
        ..color = Colors.white.withValues(alpha: 0.85)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.2),
    );

    _drawVisor(canvas, blink);

    _drawHat(canvas);

    // Near ear cup in front.
    _drawEarCup(canvas, const Offset(23, 65), shaded: false);
  }

  void _drawVisor(Canvas canvas, double blink) {
    const rect = Rect.fromLTWH(33, 27, 90, 66);
    final visor = RRect.fromRectAndRadius(rect, const Radius.circular(30));

    // Dark bezel around the glass.
    canvas.drawRRect(
      visor.inflate(1.8),
      Paint()..color = const Color(0xFF3A4C6B).withValues(alpha: 0.7),
    );

    // Glass.
    canvas.drawRRect(
      visor,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF1B2A44), Color(0xFF050B18)],
        ).createShader(rect),
    );

    canvas.save();
    canvas.clipRRect(visor);

    // Ambient glow cast by the expression.
    canvas.drawCircle(
      const Offset(78, 66),
      42,
      Paint()
        ..shader = RadialGradient(
          colors: [
            _accent.withValues(alpha: 0.10),
            Colors.transparent,
          ],
        ).createShader(
          Rect.fromCircle(center: const Offset(78, 66), radius: 42),
        ),
    );

    // Diagonal glass reflection.
    final reflection = Path()
      ..moveTo(40, 27)
      ..lineTo(66, 27)
      ..lineTo(44, 93)
      ..lineTo(33, 93)
      ..close();
    canvas.drawPath(
      reflection,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Colors.white.withValues(alpha: 0.10),
            Colors.white.withValues(alpha: 0.0),
          ],
        ).createShader(rect),
    );

    canvas.restore();

    // Inner bevel.
    canvas.drawRRect(
      visor,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = Colors.white.withValues(alpha: 0.12),
    );

    _drawFace(canvas, blink);
  }

  // ----------------------------------------------------------
  // FACE
  // ----------------------------------------------------------

  // ----------------------------------------------------------
  // ENGINEERING GEAR: hard hat
  // Drops onto the head when engineering mode starts.
  // ----------------------------------------------------------

  void _drawHat(Canvas canvas) {
    final o = _f.outfit;
    if (o < 0.01) return;

    canvas.saveLayer(
      const Rect.fromLTWH(-20, -60, 200, 140),
      Paint()..color = Colors.white.withValues(alpha: (o * 3).clamp(0.0, 1.0)),
    );
    canvas.translate(0, -(1 - o) * 34);

    final dome = Path()
      ..moveTo(26, 37)
      ..cubicTo(26, 12, 50, 5, 78, 5)
      ..cubicTo(106, 5, 130, 12, 130, 37)
      ..close();

    final brim = RRect.fromRectAndRadius(
      const Rect.fromLTWH(21, 32, 114, 9),
      const Radius.circular(4.5),
    );

    // Shadow the brim casts onto the visor.
    canvas.drawRRect(
      brim.shift(const Offset(0, 4)),
      Paint()
        ..color = Colors.black.withValues(alpha: 0.45)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3.5),
    );

    // Dome.
    canvas.drawPath(
      dome,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color(0xFFFFF3A6),
            Color(0xFFFFC82A),
            Color(0xFFE59A06),
            Color(0xFFB87400),
          ],
          stops: [0.0, 0.35, 0.75, 1.0],
        ).createShader(dome.getBounds()),
    );

    canvas.save();
    canvas.clipPath(dome);

    // Edge shading so the dome reads as curved.
    canvas.drawPath(
      dome,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 10
        ..color = const Color(0xFF7A4A00).withValues(alpha: 0.35)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
    );

    // Centre ridge.
    const ridge = Rect.fromLTWH(70, 4, 16, 32);
    canvas.drawRect(
      ridge,
      Paint()
        ..shader = const LinearGradient(
          colors: [Color(0xFFE29B08), Color(0xFFFFE27A), Color(0xFFE29B08)],
        ).createShader(ridge),
    );
    final ridgeEdge = Paint()
      ..color = const Color(0xFF7A4A00).withValues(alpha: 0.35)
      ..strokeWidth = 0.8;
    canvas.drawLine(const Offset(70, 5), const Offset(70, 34), ridgeEdge);
    canvas.drawLine(const Offset(86, 5), const Offset(86, 34), ridgeEdge);

    // Side ribs.
    final rib = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.1
      ..color = const Color(0xFF7A4A00).withValues(alpha: 0.25);
    canvas.drawPath(
      Path()
        ..moveTo(55, 8)
        ..quadraticBezierTo(50, 22, 50, 34),
      rib,
    );
    canvas.drawPath(
      Path()
        ..moveTo(101, 8)
        ..quadraticBezierTo(106, 22, 106, 34),
      rib,
    );

    // Specular.
    canvas.drawArc(
      const Rect.fromLTWH(30, 8, 96, 60),
      3.5,
      1.15,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round
        ..color = Colors.white.withValues(alpha: 0.8)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.5),
    );

    canvas.restore();

    // Brim.
    canvas.drawRRect(
      brim,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFFFFD84A), Color(0xFFD98E04)],
        ).createShader(brim.outerRect),
    );
    canvas.drawRRect(
      brim,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.8
        ..color = const Color(0xFF7A4A00).withValues(alpha: 0.5),
    );
    canvas.drawLine(
      const Offset(28, 33.6),
      const Offset(128, 33.6),
      Paint()
        ..color = Colors.white.withValues(alpha: 0.45)
        ..strokeWidth = 1
        ..strokeCap = StrokeCap.round,
    );

    // Small badge with a mini V.
    final badge = RRect.fromRectAndRadius(
      const Rect.fromLTWH(70, 15, 16, 11),
      const Radius.circular(3),
    );
    canvas.drawRRect(badge, Paint()..color = _graphite);
    canvas.drawRRect(
      badge,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.8
        ..color = const Color(0xFFB8C8E0).withValues(alpha: 0.6),
    );
    canvas.drawPath(
      Path()
        ..moveTo(74, 18)
        ..lineTo(76.8, 18)
        ..lineTo(78, 21.2)
        ..lineTo(79.2, 18)
        ..lineTo(82, 18)
        ..lineTo(78.8, 24)
        ..lineTo(77.2, 24)
        ..close(),
      Paint()..color = green,
    );

    canvas.restore();
  }

  void _drawFace(Canvas canvas, double blink) {
    _drawEyes(canvas, blink);
    _drawBrows(canvas);
    _drawMouth(canvas);
    _drawTear(canvas);
  }

  void _drawEyes(Canvas canvas, double blink) {
    final f = _f;
    final acc = _accent;

    for (final side in const [-1.0, 1.0]) {
      final isL = side < 0;
      final cx = 78.0 + side * 21;

      final arc = isL ? f.arcL : f.arcR;
      final open = isL ? f.openL : f.openR;

      // ---- Happy arc (^) ----
      if (arc > 0.01) {
        final h = 8.5 * (1 - blink * 0.85);
        final rect = Rect.fromCenter(
          center: Offset(cx + f.lookX * 0.5, 63 + f.lookY * 0.5),
          width: 17,
          height: math.max(1.0, h * 2),
        );

        canvas.drawArc(
          rect,
          math.pi,
          math.pi,
          false,
          Paint()
            ..color = acc.withValues(alpha: 0.55 * arc.clamp(0.0, 1.0))
            ..style = PaintingStyle.stroke
            ..strokeWidth = 6.5
            ..strokeCap = StrokeCap.round
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3.2),
        );
        canvas.drawArc(
          rect,
          math.pi,
          math.pi,
          false,
          Paint()
            ..color = acc.withValues(alpha: arc.clamp(0.0, 1.0))
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3.2
            ..strokeCap = StrokeCap.round,
        );
      }

      // ---- Open eye ----
      if (open > 0.01) {
        final oa = open.clamp(0.0, 1.0);
        final w = 12.0 * (0.6 + 0.4 * open);
        final hFull = 17.0 * open;
        final h = math.max(1.2, hFull * (1 - blink * 0.9));
        final c = Offset(cx + f.lookX, 63 + f.lookY);
        final eyeRect = Rect.fromCenter(center: c, width: w, height: h);

        final lid = ((isL ? f.lidL : f.lidR) +
                f.lidDrift *
                    (0.5 + 0.5 * math.sin(_t * math.pi * 2 - math.pi / 2)))
            .clamp(0.0, 0.95);

        canvas.save();

        if (lid > 0.001 || f.sadLid > 0.001) {
          final top = c.dy - hFull / 2;
          final yBase = top + lid * hFull;
          // Outer end of the lid droops, inner end lifts (sad / sleepy).
          final yOuter = yBase + f.sadLid * 6;
          final yInner = yBase - f.sadLid * 3;
          final xo = c.dx + side * 14;
          final xi = c.dx - side * 14;

          final clip = Path()
            ..moveTo(xi, yInner)
            ..lineTo(xo, yOuter)
            ..lineTo(xo, c.dy + 30)
            ..lineTo(xi, c.dy + 30)
            ..close();
          canvas.clipPath(clip);
        }

        // Bloom.
        canvas.drawOval(
          eyeRect.inflate(1.5),
          Paint()
            ..color = acc.withValues(alpha: 0.5 * oa)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3.5),
        );

        // Eye body.
        canvas.drawOval(
          eyeRect,
          Paint()
            ..shader = RadialGradient(
              center: const Alignment(-0.3, -0.4),
              radius: 0.9,
              colors: [
                _lighten(acc, 0.7).withValues(alpha: oa),
                acc.withValues(alpha: oa),
                _darken(acc, 0.3).withValues(alpha: oa),
              ],
              stops: const [0.0, 0.45, 1.0],
            ).createShader(eyeRect),
        );

        // Catch-light.
        canvas.drawOval(
          Rect.fromCenter(
            center: Offset(c.dx - w * 0.2, c.dy - h * 0.24),
            width: w * 0.3,
            height: math.max(0.8, h * 0.2),
          ),
          Paint()..color = Colors.white.withValues(alpha: 0.85 * oa),
        );

        canvas.restore();
      }
    }
  }

  void _drawBrows(Canvas canvas) {
    final f = _f;
    if (f.browA < 0.01) return;

    for (final side in const [-1.0, 1.0]) {
      final isL = side < 0;
      final cx = 78.0 + side * 21;
      final lift = isL ? f.browLiftL : f.browLiftR;
      final y = 46.0 - lift;

      final outer = Offset(cx + side * 7, y);
      final inner = Offset(cx - side * 7, y - f.browTilt);
      final mid = Offset((outer.dx + inner.dx) / 2, (outer.dy + inner.dy) / 2 - 1.2);

      final path = Path()
        ..moveTo(outer.dx, outer.dy)
        ..quadraticBezierTo(mid.dx, mid.dy, inner.dx, inner.dy);

      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4.5
          ..strokeCap = StrokeCap.round
          ..color = _accent.withValues(alpha: 0.45 * f.browA.clamp(0.0, 1.0))
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.5),
      );
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.2
          ..strokeCap = StrokeCap.round
          ..color = _accent.withValues(alpha: 0.9 * f.browA.clamp(0.0, 1.0)),
      );
    }
  }

  void _drawMouth(Canvas canvas) {
    final f = _f;
    const cx = 78.0;
    final cy = f.mouthY;
    final w = f.mouthW;

    final left = Offset(cx - w, cy);
    final right = Offset(cx + w, cy - f.mouthSkew);
    final topCtrl = Offset(cx, cy + f.mouthCurve - f.mouthSkew / 2);

    final top = Path()
      ..moveTo(left.dx, left.dy)
      ..quadraticBezierTo(topCtrl.dx, topCtrl.dy, right.dx, right.dy);

    final openA = (f.mouthOpen / 3).clamp(0.0, 1.0);

    if (openA > 0.01) {
      final bot = f.mouthCurve * 0.5 + f.mouthOpen;
      final yCtrl = cy + bot - f.mouthSkew / 2;

      final shape = Path.from(top)
        ..cubicTo(cx + w * 1.25, yCtrl, cx - w * 1.25, yCtrl, left.dx, left.dy)
        ..close();

      // Dark cavity.
      canvas.drawPath(
        shape,
        Paint()..color = _darken(_accent, 0.72).withValues(alpha: 0.95 * openA),
      );

      canvas.drawPath(
        shape,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.6
          ..strokeJoin = StrokeJoin.round
          ..color = _accent.withValues(alpha: openA),
      );
    }

    // Soft bloom + line along the top lip (the whole mouth when closed).
    canvas.drawPath(
      top,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5.5
        ..strokeCap = StrokeCap.round
        ..color = _accent.withValues(alpha: 0.5)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
    );
    canvas.drawPath(
      top,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.8
        ..strokeCap = StrokeCap.round
        ..color = _accent,
    );
  }

  void _drawTear(Canvas canvas) {
    final a = _symAlpha(_Sym.tear);
    if (a < 0.01) return;

    // Two tears per loop, sliding down the visor.
    final p = (_t * 2) % 1.0;
    final y = 71 + p * 14;
    final alpha = a * math.sin(math.pi * p);

    final drop = Path()
      ..moveTo(48, y - 4)
      ..quadraticBezierTo(51.2, y + 1, 48, y + 3)
      ..quadraticBezierTo(44.8, y + 1, 48, y - 4)
      ..close();

    canvas.drawPath(
      drop,
      Paint()
        ..color = _accent.withValues(alpha: 0.5 * alpha)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2),
    );
    canvas.drawPath(
      drop,
      Paint()..color = _lighten(_accent, 0.5).withValues(alpha: alpha),
    );
  }

  void _drawEarCup(Canvas canvas, Offset c, {required bool shaded}) {
    final outer = RRect.fromRectAndRadius(
      Rect.fromCenter(center: c, width: 17, height: 34),
      const Radius.circular(8.5),
    );

    canvas.drawRRect(
      outer.shift(const Offset(0.8, 2)),
      Paint()
        ..color = Colors.black.withValues(alpha: 0.35)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.5),
    );

    canvas.drawRRect(
      outer,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: shaded
              ? const [Color(0xFFB9C7DE), Color(0xFF6F84A6), Color(0xFF3A4D6E)]
              : const [Color(0xFFFFFFFF), Color(0xFFB0C0D9), Color(0xFF5E7295)],
        ).createShader(outer.outerRect),
    );

    // Inner speaker pad.
    final inner = RRect.fromRectAndRadius(
      Rect.fromCenter(center: c, width: 10, height: 24),
      const Radius.circular(5),
    );
    canvas.drawRRect(inner, Paint()..color = const Color(0xFF14233D));

    // Accent ring.
    canvas.drawRRect(
      inner.deflate(1.4),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = _accent.withValues(alpha: shaded ? 0.4 : 0.8),
    );

    // Highlight.
    canvas.drawLine(
      Offset(c.dx - 5.5, c.dy - 10),
      Offset(c.dx - 5.5, c.dy + 2),
      Paint()
        ..color = Colors.white.withValues(alpha: shaded ? 0.25 : 0.6)
        ..strokeWidth = 1.3
        ..strokeCap = StrokeCap.round,
    );
  }

  // ----------------------------------------------------------
  // ANTENNA
  // ----------------------------------------------------------

  void _drawAntenna(Canvas canvas, double t, double glow) {
    final sway = math.sin(t * math.pi * 2 + 0.6) * 1.8;
    final o = _f.outfit;
    final base = Offset(96, 18 - 10 * o);
    final tip = Offset(104 + sway, base.dy - (14 - 5 * o));

    // Collar.
    final collar = RRect.fromRectAndRadius(
      Rect.fromLTWH(91, 14 - 10 * o, 10, 5),
      const Radius.circular(2.5),
    );
    canvas.drawRRect(collar, Paint()..shader = _silver(collar.outerRect));

    // Stalk.
    canvas.drawLine(
      base,
      tip,
      Paint()
        ..color = const Color(0xFF8FA6C4)
        ..strokeWidth = 2.2
        ..strokeCap = StrokeCap.round,
    );

    // Beacon.
    canvas.drawCircle(
      tip,
      8,
      Paint()
        ..color = _accent.withValues(alpha: (0.45 * glow).clamp(0.0, 1.0))
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
    );
    canvas.drawCircle(
      tip,
      3.8,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-0.3, -0.3),
          colors: [_lighten(_accent, 0.8), _accent],
        ).createShader(Rect.fromCircle(center: tip, radius: 3.8)),
    );
  }

  // ----------------------------------------------------------
  // FLOATING SYMBOLS (sparkles, ?, !, Zzz, thinking dots)
  // ----------------------------------------------------------

  void _drawSymbols(Canvas canvas) {
    final sp = _symAlpha(_Sym.sparkles);
    if (sp > 0.01) _drawSparkles(canvas, sp);

    final q = _symAlpha(_Sym.question);
    if (q > 0.01) _drawQuestion(canvas, q);

    final e = _symAlpha(_Sym.exclaim);
    if (e > 0.01) _drawExclaim(canvas, e);

    final z = _symAlpha(_Sym.zzz);
    if (z > 0.01) _drawZzz(canvas, z);

    final d = _symAlpha(_Sym.dots);
    if (d > 0.01) _drawDots(canvas, d);

    final g = _symAlpha(_Sym.gear);
    if (g > 0.01) _drawGears(canvas, g);
  }

  void _strokeGlow(Canvas canvas, Path path, double a, double width) {
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = width + 3
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = _accent.withValues(alpha: 0.45 * a)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.5),
    );
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = _accent.withValues(alpha: a),
    );
  }

  void _drawSparkles(Canvas canvas, double alpha) {
    final burst = math.max(0.0, math.sin(_t * math.pi * 4)) * alpha;
    if (burst <= 0.02) return;

    const origin = Offset(135, 46);
    const angles = [-112.0, -62.0, -12.0];
    const lengths = [11.0, 14.0, 9.0];

    for (int i = 0; i < angles.length; i++) {
      final a = angles[i] * math.pi / 180;
      final dir = Offset(math.cos(a), math.sin(a));
      final r0 = 8 + burst * 2;
      final r1 = r0 + lengths[i] * burst;

      final p0 = origin + dir * r0;
      final p1 = origin + dir * r1;

      canvas.drawLine(
        p0,
        p1,
        Paint()
          ..color = _accent.withValues(alpha: 0.5 * burst)
          ..strokeWidth = 4.5
          ..strokeCap = StrokeCap.round
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.5),
      );
      canvas.drawLine(
        p0,
        p1,
        Paint()
          ..color = _accent.withValues(alpha: burst)
          ..strokeWidth = 1.8
          ..strokeCap = StrokeCap.round,
      );
    }
  }

  void _drawQuestion(Canvas canvas, double a) {
    final bob = math.sin(_t * math.pi * 4) * 1.5;

    canvas.save();
    canvas.translate(138, 34 + bob);
    canvas.scale(1.25);
    canvas.rotate(0.12);

    final q = Path()
      ..moveTo(-5, -5)
      ..cubicTo(-5, -13, 6, -13, 6, -6)
      ..cubicTo(6, -1, 0, -1, 0, 4);

    _strokeGlow(canvas, q, a, 2.4);

    canvas.drawCircle(
      const Offset(0, 9.5),
      1.9,
      Paint()..color = _accent.withValues(alpha: a),
    );
    canvas.restore();
  }

  void _drawExclaim(Canvas canvas, double a) {
    final wobble = math.sin(_t * math.pi * 4) * 0.12;

    canvas.save();
    canvas.translate(138, 36);
    canvas.rotate(wobble);
    canvas.scale(1.2);

    final line = Path()
      ..moveTo(0, -11)
      ..lineTo(0, 2);

    _strokeGlow(canvas, line, a, 3.2);

    canvas.drawCircle(
      const Offset(0, 8.5),
      2.0,
      Paint()..color = _accent.withValues(alpha: a),
    );
    canvas.restore();
  }

  void _drawZzz(Canvas canvas, double a) {
    for (int i = 0; i < 3; i++) {
      final p = (_t + i / 3) % 1.0;
      final x = 118 + p * 22;
      final y = 46 - p * 30;
      final s = 4 + p * 5;
      final alpha = a * math.sin(math.pi * p);

      final z = Path()
        ..moveTo(x, y)
        ..lineTo(x + s, y)
        ..lineTo(x, y + s)
        ..lineTo(x + s, y + s);

      _strokeGlow(canvas, z, alpha, 1.5 + p);
    }
  }

  Path _gearPath(Offset c, double rIn, double rOut, int teeth, double rot) {
    final p = Path();
    final step = 2 * math.pi / teeth;
    const offs = [-0.30, -0.16, 0.16, 0.30];
    final radii = [rIn, rOut, rOut, rIn];
    var first = true;

    for (int i = 0; i < teeth; i++) {
      final a = rot + i * step;
      for (int j = 0; j < 4; j++) {
        final ang = a + offs[j] * step;
        final pt = Offset(
          c.dx + math.cos(ang) * radii[j],
          c.dy + math.sin(ang) * radii[j],
        );
        if (first) {
          p.moveTo(pt.dx, pt.dy);
          first = false;
        } else {
          p.lineTo(pt.dx, pt.dy);
        }
      }
    }
    p.close();
    p.addOval(Rect.fromCircle(center: c, radius: rIn * 0.38));
    return p;
  }

  void _drawGears(Canvas canvas, double a) {
    const cA = Offset(146, 40);
    final cB = cA + Offset(math.cos(-2.18), math.sin(-2.18)) * 12.1;

    final rotA = _t * math.pi * 2;
    final rotB = -rotA * 8 / 6 + math.pi / 6;

    final gearA = _gearPath(cA, 6, 8.4, 8, rotA);
    final gearB = _gearPath(cB, 4, 5.8, 6, rotB);

    for (final g in [gearA, gearB]) {
      canvas.drawPath(
        g,
        Paint()..color = _accent.withValues(alpha: 0.12 * a),
      );
      _strokeGlow(canvas, g, a, 1.3);
    }
  }

  void _drawDots(Canvas canvas, double a) {
    for (int i = 0; i < 3; i++) {
      final v = 0.5 + 0.5 * math.sin(_t * math.pi * 4 - i * 1.3);
      final c = Offset(127.0 + i * 9, 30);
      final r = 2.0 + 1.4 * v;
      final alpha = a * (0.35 + 0.65 * v);

      canvas.drawCircle(
        c,
        r + 2,
        Paint()
          ..color = _accent.withValues(alpha: 0.4 * alpha)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.5),
      );
      canvas.drawCircle(
        c,
        r,
        Paint()..color = _accent.withValues(alpha: alpha),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _MascotPainter oldDelegate) {
    return !identical(oldDelegate.from, from) ||
        !identical(oldDelegate.to, to) ||
        oldDelegate.loop != loop ||
        oldDelegate.transition != transition;
  }
}

// ============================================================
// OPTIONAL: quick preview screen to try every emotion.
//
//   home: const VoltMascotPlayground()
// ============================================================

class VoltMascotPlayground extends StatefulWidget {
  const VoltMascotPlayground({super.key});

  @override
  State<VoltMascotPlayground> createState() => _VoltMascotPlaygroundState();
}

class _VoltMascotPlaygroundState extends State<VoltMascotPlayground> {
  VoltEmotion _emotion = VoltEmotion.happy;

  void _step(int delta) {
    const all = VoltEmotion.values;
    setState(() {
      _emotion = all[(_emotion.index + delta) % all.length];
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF070D18),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: Center(
                child: VoltMascot(size: 240, emotion: _emotion),
              ),
            ),

            // Current emotion name.
            Text(
              _emotion.name.toUpperCase(),
              style: const TextStyle(
                color: Color(0xFF4DF5A8),
                fontSize: 13,
                letterSpacing: 3,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 14),

            // Previous / Next buttons cycle through every emotion.
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton.outlined(
                  onPressed: () => _step(-1),
                  icon: const Icon(Icons.chevron_left),
                  color: Colors.white70,
                ),
                const SizedBox(width: 12),
                FilledButton.icon(
                  onPressed: () => _step(1),
                  icon: const Icon(Icons.autorenew),
                  label: const Text('Next emotion'),
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF4DF5A8),
                    foregroundColor: const Color(0xFF07130E),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 22,
                      vertical: 14,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                IconButton.outlined(
                  onPressed: () => _step(1),
                  icon: const Icon(Icons.chevron_right),
                  color: Colors.white70,
                ),
              ],
            ),

            // Or jump straight to one.
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 18, 16, 24),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  for (final e in VoltEmotion.values)
                    ChoiceChip(
                      label: Text(e.name),
                      selected: e == _emotion,
                      onSelected: (_) => setState(() => _emotion = e),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}