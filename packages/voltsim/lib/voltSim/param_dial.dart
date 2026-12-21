// param_dial.dart
//
// A circular slider shown over the canvas so one parameter of a component can
// be turned while the circuit runs. The panel is hidden meanwhile, so the
// whole circuit stays visible.

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'unit_prefix.dart';

/// Rounds [v] to three significant digits (4.2317k -> 4.23k).
double _round3(double v) {
  if (v == 0 || !v.isFinite) return v;
  final mag = math.pow(10.0, (math.log(v.abs()) / math.ln10).floor() - 2);
  return (v / mag).roundToDouble() * mag;
}

class ParamDial extends StatefulWidget {
  const ParamDial({
    super.key,
    required this.title,
    required this.paramName,
    required this.unit,
    required this.value,
    required this.onChanged,
    required this.onDone,
    this.onDragStart,
    this.onMove,
    this.onLockChanged,
    this.initialLocked = false,
    this.linear = false,
  });

  final String title;
  final String paramName;
  final String unit;

  /// Value when the dial opened. The knob spans 1/100x .. 100x of it
  /// (logarithmic), or 0..1 when [linear] (ratios such as position).
  final double value;
  final bool linear;

  final ValueChanged<double> onChanged;
  final VoidCallback? onDragStart;

  /// Called with the drag delta when the title bar is dragged, so the host
  /// can move the floating dial.
  final ValueChanged<Offset>? onMove;
  final VoidCallback onDone;

  /// Reports the lock state. A locked dial cannot be dragged or turned, and
  /// the host keeps it open while other parts are selected.
  final ValueChanged<bool>? onLockChanged;
  final bool initialLocked;

  @override
  State<ParamDial> createState() => _ParamDialState();
}

class _ParamDialState extends State<ParamDial> {
  static const double _sweep = 270.0; // degrees
  static const double _startDeg = 135.0; // bottom-left, clockwise

  late double _lo;
  late double _hi;
  late bool _logScale;
  late double _fraction;
  late double _value;
  bool _dragging = false;
  bool _locked = false;

  @override
  void initState() {
    super.initState();
    _value = widget.value;
    _locked = widget.initialLocked;
    if (widget.linear) {
      _logScale = false;
      _lo = 0.0;
      _hi = 1.0;
    } else if (widget.value > 0) {
      _logScale = true;
      _lo = widget.value / 100.0;
      _hi = widget.value * 100.0;
    } else {
      _logScale = false;
      final span = math.max(1.0, widget.value.abs() * 2);
      _lo = widget.value < 0 ? -span : 0.0;
      _hi = widget.value < 0 ? 0.0 : span * 10;
    }
    _fraction = _fractionOf(_value);
  }

  double _fractionOf(double v) {
    final f = _logScale
        ? (math.log(v.clamp(_lo, _hi)) - math.log(_lo)) /
              (math.log(_hi) - math.log(_lo))
        : (v - _lo) / (_hi - _lo);
    return f.clamp(0.0, 1.0).toDouble();
  }

  double _valueOf(double f) {
    final v = _logScale
        ? math.exp(math.log(_lo) + f * (math.log(_hi) - math.log(_lo)))
        : _lo + f * (_hi - _lo);
    return widget.linear ? (v * 100).roundToDouble() / 100 : _round3(v);
  }

  void _setFromPointer(Offset local, Size size) {
    final c = size.center(Offset.zero);
    var deg = math.atan2(local.dy - c.dy, local.dx - c.dx) * 180 / math.pi;
    var a = (deg - _startDeg) % 360;
    if (a < 0) a += 360;
    double f;
    if (a <= _sweep) {
      f = a / _sweep;
      // Do not jump across the gap between the two ends of the dial.
      if ((f - _fraction).abs() > 0.6) f = _fraction > 0.5 ? 1.0 : 0.0;
    } else {
      f = (a - _sweep) < (360 - a) ? 1.0 : 0.0;
    }
    final v = _valueOf(f);
    setState(() {
      _fraction = f;
      _value = v;
    });
    widget.onChanged(v);
  }

  String _text(double v) => widget.unit.isEmpty
      ? formatMantissa(v)
      : formatWithPrefix(v, widget.unit);

  @override
  Widget build(BuildContext context) {
    const size = Size(168, 168);
    return Material(
      color: const Color(0xFF11161D),
      elevation: 10,
      borderRadius: BorderRadius.circular(22),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onPanUpdate: (d) {
                // Locking freezes the value; the dial can still be moved.
                widget.onMove?.call(d.delta);
              },
              child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.drag_indicator,
                  size: 16,
                  color: Color(0xFF7C8798),
                ),
                Text(
                  '${widget.title} · ${widget.paramName}',
                  style: const TextStyle(
                    color: Color(0xFF7C8798),
                    fontSize: 12,
                  ),
                ),
                const SizedBox(width: 6),
                InkResponse(
                  onTap: () {
                    setState(() => _locked = !_locked);
                    widget.onLockChanged?.call(_locked);
                  },
                  radius: 16,
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Icon(
                      _locked ? Icons.lock_rounded : Icons.lock_open_rounded,
                      size: 18,
                      color: _locked
                          ? const Color(0xFFFFB454)
                          : const Color(0xFF7C8798),
                    ),
                  ),
                ),
                InkResponse(
                  onTap: widget.onDone,
                  radius: 18,
                  child: const Padding(
                    padding: EdgeInsets.all(4),
                    child: Icon(
                      Icons.check_circle_rounded,
                      color: Color(0xFF46F0A0),
                      size: 24,
                    ),
                  ),
                ),
              ],
            ),
            ),
            const SizedBox(height: 6),
            SizedBox(
              width: size.width,
              height: size.height,
              child: AbsorbPointer(
                absorbing: _locked,
                child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanStart: (d) {
                  if (_locked) return;
                  _dragging = true;
                  widget.onDragStart?.call();
                  _setFromPointer(d.localPosition, size);
                },
                onPanUpdate: (d) {
                  if (!_locked) _setFromPointer(d.localPosition, size);
                },
                onPanEnd: (_) => _dragging = false,
                onTapDown: (d) {
                  if (_locked) return;
                  widget.onDragStart?.call();
                  _setFromPointer(d.localPosition, size);
                },
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    CustomPaint(
                      size: size,
                      painter: _DialPainter(_fraction, _dragging),
                    ),
                    Text(
                      _text(_value),
                      style: const TextStyle(
                        color: Color(0xFFE7ECF2),
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        fontFamily: 'monospace',
                      ),
                    ),
                  ],
                ),
              ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DialPainter extends CustomPainter {
  _DialPainter(this.fraction, this.active);
  final double fraction;
  final bool active;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2 - 14;
    const start = 135 * math.pi / 180;
    const sweep = 270 * math.pi / 180;
    final rect = Rect.fromCircle(center: c, radius: r);

    final track = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 12
      ..strokeCap = StrokeCap.round
      ..color = const Color(0xFF232A35);
    canvas.drawArc(rect, start, sweep, false, track);

    final fill = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 12
      ..strokeCap = StrokeCap.round
      ..color = const Color(0xFF46F0A0);
    canvas.drawArc(rect, start, sweep * fraction, false, fill);

    final a = start + sweep * fraction;
    final knob = c + Offset(math.cos(a), math.sin(a)) * r;
    canvas.drawCircle(
      knob,
      active ? 13 : 11,
      Paint()..color = const Color(0xFFE7ECF2),
    );
    canvas.drawCircle(knob, 5, Paint()..color = const Color(0xFF11161D));
  }

  @override
  bool shouldRepaint(_DialPainter old) =>
      old.fraction != fraction || old.active != active;
}
