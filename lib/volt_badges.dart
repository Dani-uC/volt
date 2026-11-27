// Volt achievement badges — CustomPainter implementation.
// Standalone test:  flutter run -t lib/volt_badges.dart
// In the app:       VoltBadgeView(badge: voltBadges.first, size: 96, earned: true)
// No external packages required.

import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';

void main() => runApp(const VoltBadgeDemo());

// ───────────────────────── Data model ─────────────────────────

enum Rarity { bronze, silver, gold, platinum }

enum BadgeCategory { learning, analog, digital, practical, community, secret }

enum Glyph {
  bolt, bulb, book, stack, cap, caps, grid, trophy, resistor, diode, transistor,
  opamp, wave, omega, binary, boolean, gate, nand, adder, flipflop, counter,
  memory, chip, circuit, magnifier, scope, gear, sun, flame, calendar, target,
  heart, bubble, pillars, star, flask, moon, atom, crown,
}

class VoltBadge {
  const VoltBadge(this.id, this.name, this.rarity, this.category, this.glyph,
      this.rule, this.description,
      {this.label, this.hidden = false});
  final String id, name, rule, description;
  final Rarity rarity;
  final BadgeCategory category;
  final Glyph glyph;
  final String? label; // number drawn on flame / calendar glyphs
  final bool hidden; // secret badge: concealed until earned
}

const _l = BadgeCategory.learning, _a = BadgeCategory.analog,
    _d = BadgeCategory.digital, _p = BadgeCategory.practical,
    _c = BadgeCategory.community, _s = BadgeCategory.secret;
const _br = Rarity.bronze, _si = Rarity.silver, _go = Rarity.gold, _pl = Rarity.platinum;

const voltBadges = <VoltBadge>[
  // Learning
  VoltBadge('first_spark', 'First Spark', _br, _l, Glyph.bolt, 'Complete your first lesson.', 'The start of your Volt learning journey.'),
  VoltBadge('curious_mind', 'Curious Mind', _br, _l, Glyph.bulb, 'Complete 5 lessons.', 'Rewards early exploration.'),
  VoltBadge('knowledge_seeker', 'Knowledge Seeker', _si, _l, Glyph.book, 'Complete 20 lessons.', 'Sustained progress across topics.'),
  VoltBadge('dedicated_learner', 'Dedicated Learner', _si, _l, Glyph.trophy, 'Complete 50 lessons.', 'Consistent effort and commitment.'),
  VoltBadge('bookworm', 'Bookworm', _go, _l, Glyph.stack, 'Complete 100 lessons.', 'Substantial course content completed.'),
  VoltBadge('module_master', 'Module Master', _br, _l, Glyph.grid, 'Complete your first module.', 'A full unit of related lessons.'),
  VoltBadge('course_graduate', 'Course Graduate', _go, _l, Glyph.cap, 'Complete an entire course.', 'All required modules and lessons in one course.'),
  VoltBadge('double_graduate', 'Double Graduate', _pl, _l, Glyph.caps, 'Complete both Analog Electronics and Digital Electronics.', 'Both flagship courses completed.'),
  // Analog
  VoltBadge('resistance_rookie', 'Resistance Rookie', _br, _a, Glyph.resistor, 'Complete the Passive Electronic Components module.', 'Resistors, capacitors, inductors and energy storage.'),
  VoltBadge('diode_specialist', 'Diode Specialist', _si, _a, Glyph.diode, 'Complete the Diodes and Their Applications module and pass its assessment.', 'PN junctions, rectification, Zener, LEDs, clipping and clamping.'),
  VoltBadge('transistor_tactician', 'Transistor Tactician', _go, _a, Glyph.transistor, 'Complete the Transistors module and pass its assessment.', 'BJTs, MOSFETs, JFETs, biasing, switching and amplification.'),
  VoltBadge('op_amp_architect', 'Op-Amp Architect', _go, _a, Glyph.opamp, 'Complete the Operational Amplifiers module and pass its assessment.', 'Amplifier configurations, comparators and Schmitt triggers.'),
  VoltBadge('waveform_wizard', 'Waveform Wizard', _pl, _a, Glyph.wave, 'Complete the Oscillators and Waveform Generators module and pass its assessment.', 'RC, LC and crystal oscillators, multivibrators.'),
  VoltBadge('analog_virtuoso', 'Analog Virtuoso', _pl, _a, Glyph.omega, 'Complete the entire Analog Electronics course.', 'The flagship analog award.'),
  // Digital
  VoltBadge('binary_beginner', 'Binary Beginner', _br, _d, Glyph.binary, 'Complete the number-system lessons in the introductory digital module.', 'Binary, decimal, octal, hex, bits, bytes and logic levels.'),
  VoltBadge('boolean_brain', 'Boolean Brain', _si, _d, Glyph.boolean, 'Pass the Boolean Algebra module assessment.', 'Boolean laws, De Morgan, simplification and K-maps.'),
  VoltBadge('logic_legend', 'Logic Legend', _si, _d, Glyph.nand, 'Complete the Logic Gates module and pass its assessment.', 'AND, OR, NOT, NAND, NOR, XOR, XNOR and universal gates.'),
  VoltBadge('gatekeeper', 'Gatekeeper', _si, _d, Glyph.gate, 'Build and successfully test a logic-gate circuit in VoltSim.', 'Practical implementation of a logic function.'),
  VoltBadge('adder_ace', 'Adder Ace', _go, _d, Glyph.adder, 'Design and test a working full adder.', 'Binary addition with sum and carry outputs.'),
  VoltBadge('flip_flop_fanatic', 'Flip-Flop Fanatic', _go, _d, Glyph.flipflop, 'Complete the Sequential Logic module and pass its assessment.', 'Latches, flip-flops, clocks and timing.'),
  VoltBadge('counter_commander', 'Counter Commander', _go, _d, Glyph.counter, 'Build and test a working binary counter in VoltSim.', 'Counting sequences and digital state changes.'),
  VoltBadge('memory_master', 'Memory Master', _go, _d, Glyph.memory, 'Complete the Memory and Data Storage module and pass its assessment.', 'RAM, ROM, Flash and memory organization.'),
  VoltBadge('digital_architect', 'Digital Architect', _pl, _d, Glyph.chip, 'Complete the entire Digital Electronics course.', 'The flagship digital award.'),
  // VoltSim practical
  VoltBadge('circuit_creator', 'Circuit Creator', _br, _p, Glyph.circuit, 'Build and save your first circuit in VoltSim.', 'Your first hands-on circuit.'),
  VoltBadge('circuit_analyst', 'Circuit Analyst', _si, _p, Glyph.magnifier, 'Successfully complete 10 circuit-analysis challenges.', 'Interpreting circuit behaviour and measurements.'),
  VoltBadge('signal_hunter', 'Signal Hunter', _go, _p, Glyph.scope, 'Successfully investigate 5 waveform-based circuit challenges.', 'Time-varying signals and transient behaviour.'),
  VoltBadge('master_builder', 'Master Builder', _pl, _p, Glyph.gear, 'Complete 20 practical circuit challenges.', 'Designing, building, testing and improving circuits.'),
  // Consistency & community
  VoltBadge('early_bird', 'Early Bird', _br, _c, Glyph.sun, 'Complete a lesson before 8:00 a.m. local time.', 'An early learning session.'),
  VoltBadge('three_day_streak', 'Three-Day Streak', _br, _c, Glyph.flame, 'Complete a qualifying activity on 3 consecutive days.', 'A regular study habit.', label: '3'),
  VoltBadge('week_warrior', 'Week Warrior', _si, _c, Glyph.flame, 'Maintain a 7-day learning streak.', 'A full week of consistent learning.', label: '7'),
  VoltBadge('monthly_champion', 'Monthly Champion', _go, _c, Glyph.calendar, 'Maintain a 30-day learning streak.', 'A month of sustained discipline.', label: '30'),
  VoltBadge('perfect_score', 'Perfect Score', _si, _c, Glyph.target, 'Score 100% on an eligible assessment.', 'A flawless assessment result.'),
  VoltBadge('helping_hand', 'Helping Hand', _si, _c, Glyph.heart, 'Have a community reply marked helpful by another learner.', 'Constructive peer support.'),
  VoltBadge('knowledge_sharer', 'Knowledge Sharer', _br, _c, Glyph.bubble, 'Publish your first educational post in the Volt community.', 'A useful explanation, tip or resource.'),
  VoltBadge('community_pillar', 'Community Pillar', _go, _c, Glyph.pillars, 'Receive 50 helpful reactions on eligible contributions.', 'Consistently useful contributions.'),
  // Secret
  VoltBadge('the_perfectionist', 'The Perfectionist', _pl, _s, Glyph.star, 'Score 100% in 5 consecutive eligible assessments.', 'Repeated mastery, not just one perfect result.', hidden: true),
  VoltBadge('the_mad_scientist', 'The Mad Scientist', _go, _s, Glyph.flask, 'Build 50 distinct circuits in VoltSim.', 'Experimentation: distinct saved designs only.', hidden: true),
  VoltBadge('the_innovator', 'The Innovator', _pl, _s, Glyph.atom, 'Complete an advanced circuit-design challenge selected by Volt.', 'Independent design against verifiable criteria.', hidden: true),
  VoltBadge('the_night_engineer', 'The Night Engineer', _si, _s, Glyph.moon, 'Complete a practical challenge between 12:00 a.m. and 4:00 a.m. local time.', 'A playful hidden badge.', hidden: true),
  VoltBadge('the_volt_legend', 'The Volt Legend', _pl, _s, Glyph.crown, 'Complete all lessons, assessments and practical challenges in both flagship courses.', 'Comprehensive completion and practical competence.', hidden: true),
];

// ───────────────────────── Palette ─────────────────────────

class _Pal {
  const _Pal(this.light, this.mid, this.dark, this.glow);
  final Color light, mid, dark, glow;
}

extension RarityX on Rarity {
  String get label => name[0].toUpperCase() + name.substring(1);
  _Pal get pal => switch (this) {
        Rarity.bronze => const _Pal(Color(0xFFF0B27A), Color(0xFFB8672E), Color(0xFF6B3A18), Color(0xFFB8672E)),
        Rarity.silver => const _Pal(Color(0xFFF4F7FB), Color(0xFFA3B4C8), Color(0xFF55677C), Color(0xFFA3B4C8)),
        Rarity.gold => const _Pal(Color(0xFFFFEDA8), Color(0xFFF2B72E), Color(0xFF9A6A0A), Color(0xFFFFC52E)),
        Rarity.platinum => const _Pal(Color(0xFFE8FCFF), Color(0xFF7FE3F5), Color(0xFF3A7FD8), Color(0xFF3DDCFF)),
      };
}

// ───────────────────────── Widget ─────────────────────────

class VoltBadgeView extends StatefulWidget {
  const VoltBadgeView({super.key, required this.badge, this.size = 96, this.earned = true, this.animate = true});
  final VoltBadge badge;
  final double size;
  final bool earned, animate;

  @override
  State<VoltBadgeView> createState() => _VoltBadgeViewState();
}

class _VoltBadgeViewState extends State<VoltBadgeView> with SingleTickerProviderStateMixin {
  late final AnimationController _ctl =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 3200));

  bool get _shimmers => widget.animate && widget.earned && widget.badge.rarity.index >= Rarity.gold.index;

  @override
  void initState() {
    super.initState();
    if (_shimmers) _ctl.repeat();
  }

  @override
  void didUpdateWidget(VoltBadgeView old) {
    super.didUpdateWidget(old);
    _shimmers ? (_ctl.isAnimating ? null : _ctl.repeat()) : _ctl.stop();
  }

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
        label: '${widget.badge.hidden && !widget.earned ? "Secret badge" : widget.badge.name}, '
            '${widget.badge.rarity.label}, ${widget.earned ? "earned" : "locked"}',
        child: RepaintBoundary(
          child: CustomPaint(
            size: Size.square(widget.size),
            painter: BadgePainter(widget.badge, widget.earned, _ctl),
          ),
        ),
      );
}

// ───────────────────────── Painter ─────────────────────────

const _greyscale = ColorFilter.matrix(<double>[
  .26, .5, .09, 0, -10, .26, .5, .09, 0, -10, .26, .5, .09, 0, -10, 0, 0, 0, 1, 0,
]);
const _navy = Color(0xFF0A1530);

Path _poly(int n, double r, [double rot = -math.pi / 2]) {
  final p = Path();
  for (var i = 0; i < n; i++) {
    final a = rot + i * 2 * math.pi / n;
    i == 0 ? p.moveTo(r * math.cos(a), r * math.sin(a)) : p.lineTo(r * math.cos(a), r * math.sin(a));
  }
  return p..close();
}

Path _burst(int n, double r1, double r2) {
  final p = Path();
  for (var i = 0; i < n * 2; i++) {
    final r = i.isEven ? r1 : r2;
    final a = -math.pi / 2 + i * math.pi / n;
    i == 0 ? p.moveTo(r * math.cos(a), r * math.sin(a)) : p.lineTo(r * math.cos(a), r * math.sin(a));
  }
  return p..close();
}

Path _shape(Rarity r) => switch (r) {
      Rarity.bronze => (Path()..addOval(Rect.fromCircle(center: Offset.zero, radius: .86))),
      Rarity.silver => _poly(6, .9),
      Rarity.gold => _poly(8, .9, -math.pi / 2 + math.pi / 8),
      Rarity.platinum => _burst(12, .92, .8),
    };

class BadgePainter extends CustomPainter {
  BadgePainter(this.b, this.earned, this.shimmer) : super(repaint: shimmer);
  final VoltBadge b;
  final bool earned;
  final Animation<double>? shimmer;

  @override
  void paint(Canvas c, Size size) {
    final r = size.shortestSide / 2;
    final pal = b.rarity.pal;
    final box = const Rect.fromLTWH(-1, -1, 2, 2);
    final shape = _shape(b.rarity);
    final hidden = b.hidden && !earned;

    c.translate(size.width / 2, size.height / 2);
    c.scale(r);

    if (earned && b.rarity.index >= Rarity.gold.index) {
      c.drawPath(
        shape,
        Paint()
          ..color = pal.glow.withOpacity(b.rarity == Rarity.platinum ? .55 : .35)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, .1),
      );
    }

    if (!earned) c.saveLayer(box, Paint()..colorFilter = _greyscale);

    // Metallic rim
    c.drawPath(
      shape,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [pal.light, pal.mid, pal.dark, pal.mid],
        ).createShader(box),
    );

    // Navy face
    final inner = shape.transform(Matrix4.diagonal3Values(.84, .84, 1).storage);
    c.drawPath(
      inner,
      Paint()..shader = const RadialGradient(colors: [Color(0xFF1B3366), _navy]).createShader(box),
    );
    c.drawPath(inner, Paint()..style = PaintingStyle.stroke..strokeWidth = .02..color = pal.dark);

    // Circuit traces, seeded per badge so each one is unique but stable
    c.save();
    c.clipPath(inner);
    final rnd = math.Random(b.id.codeUnits.fold<int>(7, (h, u) => (h * 31 + u) & 0x7fffffff));
    final tp = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = .022
      ..strokeCap = StrokeCap.round
      ..color = pal.mid.withOpacity(.4);
    final dot = Paint()..color = pal.mid.withOpacity(.6);
    for (var i = 0; i < 8; i++) {
      final a = i * math.pi / 4 + (rnd.nextDouble() - .5) * .3;
      final d = Offset(math.cos(a), math.sin(a));
      final p0 = d * .82, p1 = d * (.6 + rnd.nextDouble() * .06);
      final a2 = a + (rnd.nextBool() ? .6 : -.6);
      final p2 = p1 + Offset(math.cos(a2), math.sin(a2)) * .09;
      c.drawLine(p0, p1, tp);
      c.drawLine(p1, p2, tp);
      c.drawCircle(p2, .028, dot);
    }
    c.restore();
    c.drawCircle(Offset.zero, .58, Paint()..style = PaintingStyle.stroke..strokeWidth = .014..color = pal.mid.withOpacity(.45));

    // Glyph
    final accent = b.rarity == Rarity.platinum ? const Color(0xFF9DEBFF) : pal.light;
    c.save();
    c.scale(.4);
    final k = r * .4; // pixels per glyph unit (for crisp text)
    if (hidden) {
      _txt(c, '?', 1.6, accent, k);
    } else {
      _drawGlyph(c, b.glyph, accent, k, b.label);
    }
    c.restore();

    if (!earned) {
      c.restore(); // end greyscale layer
      _lock(c);
    }

    // Shimmer sweep (gold / platinum, earned)
    if (shimmer != null && earned && b.rarity.index >= Rarity.gold.index) {
      c.save();
      c.clipPath(shape);
      c.rotate(.6);
      c.translate(-2 + shimmer!.value * 4, 0);
      const band = Rect.fromLTWH(-.18, -2, .36, 4);
      c.drawRect(
        band,
        Paint()..shader = const LinearGradient(colors: [Color(0x00FFFFFF), Color(0x66FFFFFF), Color(0x00FFFFFF)]).createShader(band),
      );
      c.restore();
    }
  }

  void _lock(Canvas c) {
    c.save();
    c.translate(.58, .58);
    c.drawCircle(Offset.zero, .25, Paint()..color = _navy);
    c.drawCircle(Offset.zero, .25, Paint()..style = PaintingStyle.stroke..strokeWidth = .03..color = const Color(0xFF8A99B0));
    final s = Paint()..style = PaintingStyle.stroke..strokeWidth = .04..color = const Color(0xFFC5D0E0);
    c.drawArc(Rect.fromCenter(center: const Offset(0, -.04), width: .16, height: .16), math.pi, math.pi, false, s);
    c.drawRRect(RRect.fromRectAndRadius(Rect.fromCenter(center: const Offset(0, .05), width: .22, height: .15), const Radius.circular(.025)), Paint()..color = const Color(0xFFC5D0E0));
    c.restore();
  }

  @override
  bool shouldRepaint(BadgePainter o) => o.b != b || o.earned != earned;
}

// ───────────────────────── Glyphs (unit box −1…1) ─────────────────────────

void _txt(Canvas c, String t, double size, Color col, double k, [Offset o = Offset.zero]) {
  final tp = TextPainter(
    text: TextSpan(text: t, style: TextStyle(color: col, fontSize: size * k, fontWeight: FontWeight.w900, height: 1)),
    textDirection: TextDirection.ltr,
  )..layout();
  c.save();
  c.translate(o.dx, o.dy);
  c.scale(1 / k);
  tp.paint(c, Offset(-tp.width / 2, -tp.height / 2));
  c.restore();
}

Path _pts(List<double> v, {bool close = false}) {
  final p = Path()..moveTo(v[0], v[1]);
  for (var i = 2; i < v.length; i += 2) {
    p.lineTo(v[i], v[i + 1]);
  }
  return close ? (p..close()) : p;
}

void _drawGlyph(Canvas c, Glyph g, Color col, double k, String? label) {
  final s = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = .15
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round
    ..color = col;
  final f = Paint()..color = col;
  void line(double a, double b, double x, double y) => c.drawLine(Offset(a, b), Offset(x, y), s);
  RRect rr(double l, double t, double w, double h, [double r = .12]) => RRect.fromRectAndRadius(Rect.fromLTWH(l, t, w, h), Radius.circular(r));

  switch (g) {
    case Glyph.bolt:
      c.drawPath(_pts([.2, -1, -.55, .15, -.05, .15, -.2, 1, .55, -.2, .05, -.2], close: true), f);
    case Glyph.bulb:
      c.drawCircle(const Offset(0, -.2), .55, s);
      line(-.25, .62, .25, .62);
      line(-.17, .88, .17, .88);
      c.drawPath(_pts([-.18, .1, 0, -.15, .18, .1]), s..strokeWidth = .1);
    case Glyph.book:
      for (final m in [-1.0, 1.0]) {
        c.drawPath(
          Path()
            ..moveTo(0, -.5)
            ..quadraticBezierTo(m * .45, -.78, m * .92, -.55)
            ..lineTo(m * .92, .5)
            ..quadraticBezierTo(m * .45, .3, 0, .6)
            ..close(),
          s,
        );
      }
    case Glyph.stack:
      c.drawRRect(rr(-.8, -.85, 1.5, .5), s);
      c.drawRRect(rr(-.65, -.25, 1.5, .5), s);
      c.drawRRect(rr(-.8, .35, 1.5, .5), s);
    case Glyph.cap:
      _cap(c, s, f);
    case Glyph.caps:
      c.save();
      c.translate(-.3, -.3);
      c.scale(.65);
      _cap(c, s..strokeWidth = .2, f);
      c.restore();
      c.save();
      c.translate(.3, .4);
      c.scale(.65);
      _cap(c, s, f);
      c.restore();
    case Glyph.grid:
      c.drawRRect(rr(-.85, -.85, .75, .75), f);
      c.drawRRect(rr(.1, -.85, .75, .75), s);
      c.drawRRect(rr(-.85, .1, .75, .75), s);
      c.drawRRect(rr(.1, .1, .75, .75), s);
    case Glyph.trophy:
      c.drawPath(
        Path()
          ..moveTo(-.55, -.8)
          ..lineTo(.55, -.8)
          ..lineTo(.55, -.1)
          ..quadraticBezierTo(.55, .45, 0, .45)
          ..quadraticBezierTo(-.55, .45, -.55, -.1)
          ..close(),
        s,
      );
      c.drawArc(Rect.fromCircle(center: const Offset(-.6, -.35), radius: .3), math.pi / 2, math.pi, false, s);
      c.drawArc(Rect.fromCircle(center: const Offset(.6, -.35), radius: .3), -math.pi / 2, math.pi, false, s);
      line(0, .45, 0, .75);
      line(-.4, .85, .4, .85);
    case Glyph.resistor:
      c.drawPath(_pts([-1, 0, -.6, 0, -.45, -.5, -.15, .5, .15, -.5, .45, .5, .6, 0, 1, 0]), s);
    case Glyph.diode:
      c.drawPath(_pts([-.45, -.55, -.45, .55, .45, 0], close: true), s);
      line(.45, -.6, .45, .6);
      line(-1, 0, -.45, 0);
      line(.45, 0, 1, 0);
    case Glyph.transistor:
      c.drawCircle(Offset.zero, .8, s..strokeWidth = .1);
      s.strokeWidth = .13;
      line(-.2, -.45, -.2, .45);
      line(-.8, 0, -.2, 0);
      line(-.2, -.15, .35, -.5);
      line(-.2, .15, .35, .5);
      c.drawPath(_pts([.1, .5, .35, .5, .27, .27]), s..strokeWidth = .09);
    case Glyph.opamp:
      c.drawPath(_pts([-.8, -.85, -.8, .85, .95, 0], close: true), s);
      line(-.6, -.4, -.3, -.4);
      line(-.6, .4, -.3, .4);
      line(-.45, .27, -.45, .53);
    case Glyph.wave:
      c.drawPath(
        Path()
          ..moveTo(-1, 0)
          ..cubicTo(-.7, -1, -.3, -1, 0, 0)
          ..cubicTo(.3, 1, .7, 1, 1, 0),
        s,
      );
    case Glyph.omega:
      _txt(c, 'Ω', 1.7, col, k);
    case Glyph.binary:
      _txt(c, '01', 1.25, col, k);
    case Glyph.boolean:
      _txt(c, 'A·B', 1.0, col, k);
    case Glyph.gate:
    case Glyph.nand:
      c.drawPath(
        Path()
          ..moveTo(-.6, -.6)
          ..lineTo(0, -.6)
          ..arcToPoint(const Offset(0, .6), radius: const Radius.circular(.6))
          ..lineTo(-.6, .6)
          ..close(),
        s,
      );
      line(-1, -.28, -.6, -.28);
      line(-1, .28, -.6, .28);
      if (g == Glyph.nand) {
        c.drawCircle(const Offset(.72, 0), .12, s..strokeWidth = .09);
        line(.84, 0, 1, 0);
      } else {
        line(.6, 0, 1, 0);
      }
    case Glyph.adder:
      c.drawCircle(Offset.zero, .85, s);
      line(-.45, 0, .45, 0);
      line(0, -.45, 0, .45);
    case Glyph.flipflop:
      c.drawRRect(rr(-.6, -.75, 1.2, 1.5), s);
      c.drawPath(_pts([-.6, .25, -.3, .45, -.6, .65]), s..strokeWidth = .1);
      for (final y in [-.4, .4]) {
        line(-1, y, -.6, y);
        line(.6, y, 1, y);
      }
    case Glyph.counter:
      c.drawPath(_pts([-.9, .8, -.5, .8, -.5, .35, -.1, .35, -.1, -.1, .3, -.1, .3, -.55, .75, -.55]), s);
      c.drawPath(_pts([.5, -.85, .8, -.55, .5, -.25]), s..strokeWidth = .1);
    case Glyph.memory:
      c.drawRRect(rr(-.85, -.55, 1.7, 1.0), s);
      c.drawRRect(rr(-.45, -.25, .9, .4, .05), s..strokeWidth = .09);
      for (var i = 0; i < 5; i++) {
        line(-.64 + i * .32, .45, -.64 + i * .32, .8);
      }
    case Glyph.chip:
      c.drawRRect(rr(-.55, -.55, 1.1, 1.1), s);
      c.drawRect(Rect.fromCenter(center: Offset.zero, width: .4, height: .4), f);
      for (final p in [-.3, .3]) {
        line(p, -.55, p, -.9);
        line(p, .55, p, .9);
        line(-.55, p, -.9, p);
        line(.55, p, .9, p);
      }
    case Glyph.circuit:
      c.drawPath(_pts([-.8, .5, -.2, .5, .2, -.4, .8, -.4]), s);
      for (final o in const [Offset(-.8, .5), Offset(.8, -.4), Offset(.2, .75)]) {
        c.drawCircle(o, .16, f);
      }
      line(.2, .75, .2, .15);
    case Glyph.magnifier:
      c.drawCircle(const Offset(-.2, -.2), .55, s);
      line(.2, .2, .8, .8);
      c.drawPath(_pts([-.45, -.15, -.3, -.4, -.1, -.1, .05, -.3]), s..strokeWidth = .07);
    case Glyph.scope:
      c.drawRRect(rr(-.9, -.7, 1.8, 1.4), s);
      c.drawPath(
        Path()
          ..moveTo(-.6, 0)
          ..cubicTo(-.4, -.6, -.2, -.6, 0, 0)
          ..cubicTo(.2, .6, .4, .6, .6, 0),
        s..strokeWidth = .1,
      );
    case Glyph.gear:
      c.drawCircle(Offset.zero, .45, s);
      for (var i = 0; i < 8; i++) {
        final a = i * math.pi / 4;
        line(.62 * math.cos(a), .62 * math.sin(a), .88 * math.cos(a), .88 * math.sin(a));
      }
      c.drawCircle(Offset.zero, .15, f);
    case Glyph.sun:
      c.drawArc(Rect.fromCircle(center: const Offset(0, .3), radius: .45), math.pi, math.pi, true, f);
      for (var i = 0; i < 5; i++) {
        final a = math.pi + (i + .5) * math.pi / 5 - .0;
        line(.6 * math.cos(a), .3 + .6 * math.sin(a), .92 * math.cos(a), .3 + .92 * math.sin(a));
      }
      line(-.95, .65, .95, .65);
    case Glyph.flame:
      c.drawPath(
        Path()
          ..moveTo(0, -1)
          ..cubicTo(.3, -.5, .75, -.2, .65, .35)
          ..cubicTo(.6, .8, .25, 1, 0, 1)
          ..cubicTo(-.3, 1, -.7, .8, -.65, .3)
          ..cubicTo(-.6, -.1, -.3, -.3, -.25, -.6)
          ..cubicTo(-.1, -.4, -.05, -.7, 0, -1)
          ..close(),
        f,
      );
      if (label != null) _txt(c, label, .8, _navy, k, const Offset(0, .38));
    case Glyph.calendar:
      c.drawRRect(rr(-.85, -.7, 1.7, 1.5), s);
      line(-.85, -.25, .85, -.25);
      line(-.4, -.95, -.4, -.5);
      line(.4, -.95, .4, -.5);
      if (label != null) _txt(c, label, .75, col, k, const Offset(0, .33));
    case Glyph.target:
      c.drawCircle(Offset.zero, .85, s..strokeWidth = .11);
      c.drawCircle(Offset.zero, .5, s);
      c.drawCircle(Offset.zero, .17, f);
    case Glyph.heart:
      c.drawPath(
        Path()
          ..moveTo(0, .85)
          ..cubicTo(-1.1, .05, -.75, -.85, 0, -.35)
          ..cubicTo(.75, -.85, 1.1, .05, 0, .85)
          ..close(),
        f,
      );
    case Glyph.bubble:
      c.drawPath(
        Path()
          ..addRRect(rr(-.9, -.75, 1.8, 1.2, .3))
          ..moveTo(-.3, .45)
          ..lineTo(-.45, .9)
          ..lineTo(.1, .45),
        s,
      );
      for (final x in [-.4, 0.0, .4]) {
        c.drawCircle(Offset(x, -.15), .08, f);
      }
    case Glyph.pillars:
      line(-.9, -.65, .9, -.65);
      line(-.9, .8, .9, .8);
      for (final x in [-.55, 0.0, .55]) {
        line(x, -.4, x, .55);
      }
    case Glyph.star:
      final p = Path();
      for (var i = 0; i < 10; i++) {
        final rad = i.isEven ? .95 : .4;
        final a = -math.pi / 2 + i * math.pi / 5;
        i == 0 ? p.moveTo(rad * math.cos(a), rad * math.sin(a)) : p.lineTo(rad * math.cos(a), rad * math.sin(a));
      }
      c.drawPath(p..close(), f);
    case Glyph.flask:
      c.drawPath(_pts([-.2, -.9, -.2, -.2, -.8, .7, -.65, .9, .65, .9, .8, .7, .2, -.2, .2, -.9]), s);
      line(-.32, -.9, .32, -.9);
      line(-.5, .35, .5, .35);
    case Glyph.moon:
      c.drawPath(
        Path.combine(
          PathOperation.difference,
          Path()..addOval(Rect.fromCircle(center: Offset.zero, radius: .85)),
          Path()..addOval(Rect.fromCircle(center: const Offset(.4, -.25), radius: .68)),
        ),
        f,
      );
    case Glyph.atom:
      s.strokeWidth = .09;
      for (var i = 0; i < 3; i++) {
        c.save();
        c.rotate(i * math.pi / 3);
        c.drawOval(const Rect.fromLTWH(-.95, -.35, 1.9, .7), s);
        c.restore();
      }
      c.drawCircle(Offset.zero, .17, f);
    case Glyph.crown:
      c.drawPath(_pts([-.85, .5, -.95, -.55, -.4, -.05, 0, -.8, .4, -.05, .95, -.55, .85, .5], close: true), f);
      c.drawRect(const Rect.fromLTWH(-.85, .62, 1.7, .2), f);
  }
}

void _cap(Canvas c, Paint s, Paint f) {
  c.drawPath(_pts([0, -.65, 1, -.2, 0, .25, -1, -.2], close: true), s);
  c.drawPath(Path()..moveTo(-.5, .05)..lineTo(-.5, .5)..quadraticBezierTo(0, .85, .5, .5)..lineTo(.5, .05), s);
  c.drawLine(const Offset(1, -.2), const Offset(1, .35), s);
}

// ───────────────────────── Test gallery ─────────────────────────

class VoltBadgeDemo extends StatelessWidget {
  const VoltBadgeDemo({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: ThemeData.dark(useMaterial3: true).copyWith(scaffoldBackgroundColor: const Color(0xFF070F22)),
        home: const BadgeGallery(),
      );
}

class BadgeGallery extends StatefulWidget {
  const BadgeGallery({super.key});
  @override
  State<BadgeGallery> createState() => _BadgeGalleryState();
}

class _BadgeGalleryState extends State<BadgeGallery> {
  final Set<String> _earned = {for (final b in voltBadges.take(14)) b.id};
  BadgeCategory? _filter;

  void _open(VoltBadge b) {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF0E1A35),
      builder: (_) => StatefulBuilder(builder: (ctx, set) {
        final got = _earned.contains(b.id);
        final secret = b.hidden && !got;
        return Padding(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            VoltBadgeView(badge: b, size: 180, earned: got),
            const SizedBox(height: 12),
            Text(secret ? 'Secret badge' : b.name, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
            Text('${b.rarity.label} · ${b.category.name}', style: TextStyle(color: b.rarity.pal.mid)),
            const SizedBox(height: 10),
            Text(secret ? 'Keep learning to discover how to earn this one.' : b.rule, textAlign: TextAlign.center),
            if (!secret) ...[
              const SizedBox(height: 4),
              Text(b.description, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white60)),
            ],
            const SizedBox(height: 16),
            FilledButton.tonal(
              onPressed: () {
                setState(() => got ? _earned.remove(b.id) : _earned.add(b.id));
                set(() {});
              },
              child: Text(got ? 'Lock again (test)' : 'Unlock (test)'),
            ),
          ]),
        );
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final list = voltBadges.where((b) => _filter == null || b.category == _filter).toList();
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        title: Text('Badges  ${_earned.length}/${voltBadges.length}'),
        actions: [
          TextButton(onPressed: () => setState(() => _earned.addAll(voltBadges.map((b) => b.id))), child: const Text('Unlock all')),
          TextButton(onPressed: () => setState(_earned.clear), child: const Text('Reset')),
        ],
      ),
      body: Column(children: [
        SizedBox(
          height: 48,
          child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12), children: [
            for (final cat in [null, ...BadgeCategory.values])
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                  label: Text(cat == null ? 'All' : cat.name),
                  selected: _filter == cat,
                  onSelected: (_) => setState(() => _filter = cat),
                ),
              ),
          ]),
        ),
        Expanded(
          child: GridView.builder(
            padding: const EdgeInsets.all(16),
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 140, mainAxisSpacing: 18, crossAxisSpacing: 8, childAspectRatio: .78),
            itemCount: list.length,
            itemBuilder: (_, i) {
              final b = list[i];
              final got = _earned.contains(b.id);
              return InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => _open(b),
                child: Column(children: [
                  VoltBadgeView(badge: b, size: 92, earned: got),
                  const SizedBox(height: 6),
                  Text(b.hidden && !got ? '???' : b.name,
                      maxLines: 2, textAlign: TextAlign.center, overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: got ? Colors.white : Colors.white38)),
                ]),
              );
            },
          ),
        ),
      ]),
    );
  }
}
