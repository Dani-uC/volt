import 'package:material_ui/material_ui.dart';

import 'digital_colors.dart';
import 'digital_netlist.dart';
import 'digital_sim_controller.dart';
import 'engine/logic.dart';

String formatNs(num ns) {
  final a = ns.abs();
  if (a >= 1e9) return '${(ns / 1e9).toStringAsFixed(3)} s';
  if (a >= 1e6) return '${(ns / 1e6).toStringAsFixed(3)} ms';
  if (a >= 1e3) return '${(ns / 1e3).toStringAsFixed(3)} µs';
  return '${ns.toStringAsFixed(0)} ns';
}

/// Timing-diagram panel for the digital simulator (the counterpart of the
/// analog simulator's oscilloscope panel).
class LogicAnalyzerPanel extends StatefulWidget {
  const LogicAnalyzerPanel({
    super.key,
    required this.sim,
    this.docked = false,
  });

  final LogicSource sim;

  /// Desktop: fill the bottom panel instead of floating over the canvas.
  final bool docked;

  @override
  State<LogicAnalyzerPanel> createState() => _LogicAnalyzerPanelState();
}

class _LogicAnalyzerPanelState extends State<LogicAnalyzerPanel> {
  static const _panel = Color(0xE61A1F29);
  static const _text = Color(0xFFE7ECF2);
  static const _dim = Color(0xFF7C8798);
  static const _phosphor = Color(0xFF46F0A0);
  static const _maxRows = 10;

  bool _expanded = true;
  Offset _offset = const Offset(8, 8);

  Widget _iconButton(IconData icon, String tooltip, VoidCallback onPressed) {
    return IconButton(
      tooltip: tooltip,
      icon: Icon(icon),
      iconSize: 20,
      color: _text,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 34, height: 34),
      visualDensity: VisualDensity.compact,
      onPressed: onPressed,
    );
  }

  Widget _chip(DigitalSignal signal, bool selected) {
    return GestureDetector(
      onTap: () => widget.sim.logicToggleWatch(signal.net),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(
          color: selected ? const Color(0x3346F0A0) : const Color(0x22FFFFFF),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: selected ? _phosphor : const Color(0x33FFFFFF),
          ),
        ),
        child: Text(
          signal.name,
          style: TextStyle(
            fontSize: 10.5,
            fontFamily: 'monospace',
            color: selected ? _phosphor : _dim,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.docked) {
      return SingleChildScrollView(
        padding: const EdgeInsets.all(8),
        child: _panelBody(),
      );
    }
    // Floats over the canvas: drag it by its title bar. Only the panel itself
    // takes touches, the empty space stays click-through.
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxW = constraints.maxWidth.isFinite ? constraints.maxWidth : 800.0;
        final maxH = constraints.maxHeight.isFinite ? constraints.maxHeight : 600.0;
        // Keep the right-hand 72px free for the AI button.
        final width = (maxW - 8 - 72).clamp(200.0, 440.0).toDouble();
        final left = _offset.dx.clamp(0.0, (maxW - width).clamp(0.0, maxW)).toDouble();
        final top = _offset.dy.clamp(0.0, (maxH - 48).clamp(0.0, maxH)).toDouble();
        return Stack(
          children: [
            Positioned(left: left, top: top, width: width, child: _panelBody()),
          ],
        );
      },
    );
  }

  Widget _panelBody() {
    return ListenableBuilder(
      listenable: widget.sim,
      builder: (context, _) {
        final sim = widget.sim;
        final shown = sim.logicSignals
            .where((s) => sim.logicWatched.contains(s.net))
            .take(_maxRows)
            .toList();

        return Material(
          color: _panel,
          elevation: 8,
          borderRadius: BorderRadius.circular(10),
          clipBehavior: Clip.antiAlias,
          child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onDoubleTap: () => setState(() => _expanded = !_expanded),
                onPanUpdate: (d) => setState(() => _offset += d.delta),
                child: Row(
                  children: [
                    const Icon(Icons.drag_indicator, size: 16, color: _dim),
                    const SizedBox(width: 2),
                    const Text(
                      'Logic analyzer',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: _text,
                      ),
                    ),
                    const Spacer(),
                    Text(
                      formatNs(sim.logicTimeNs),
                      style: const TextStyle(
                        fontSize: 11,
                        fontFamily: 'monospace',
                        color: _phosphor,
                      ),
                    ),
                    const SizedBox(width: 6),
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => setState(() => _expanded = !_expanded),
                      child: Padding(
                        padding: const EdgeInsets.all(4),
                        child: Icon(
                          _expanded ? Icons.expand_less : Icons.expand_more,
                          size: 18,
                          color: _dim,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (_expanded) ...[
                const SizedBox(height: 4),
                Row(
                  children: [
                    if (sim.logicSupportsStepping)
                      _iconButton(
                        Icons.skip_next,
                        'Step to next event',
                        sim.logicStepOnce,
                      ),
                    _iconButton(
                      Icons.zoom_in,
                      'Zoom in (shorter window)',
                      sim.logicZoomIn,
                    ),
                    _iconButton(
                      Icons.zoom_out,
                      'Zoom out (longer window)',
                      sim.logicZoomOut,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'window ${formatNs(sim.logicWindowNs)}',
                        style: const TextStyle(fontSize: 10.5, color: _dim),
                      ),
                    ),
                  ],
                ),
                for (final e in sim.logicErrors.take(3))
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      e,
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: Color(0xFFFF6B6B),
                      ),
                    ),
                  ),
                if (sim.logicEngineError != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      sim.logicEngineError!,
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: Color(0xFFFF6B6B),
                      ),
                    ),
                  ),
                if (sim.logicSignals.isEmpty && sim.logicErrors.isEmpty)
                  const Padding(
                    padding: EdgeInsets.only(top: 6),
                    child: Text(
                      'Connect parts with wires to see signals here.',
                      style: TextStyle(fontSize: 11.5, color: _dim),
                    ),
                  )
                else if (sim.logicSignals.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 62),
                    child: SingleChildScrollView(
                      child: Wrap(
                        spacing: 4,
                        runSpacing: 4,
                        children: [
                          for (final s in sim.logicSignals.take(40))
                            _chip(s, sim.logicWatched.contains(s.net)),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (shown.isNotEmpty)
                    SizedBox(
                      height: shown.length * _WaveformPainter.rowHeight + 8,
                      width: double.infinity,
                      child: CustomPaint(
                        painter: _WaveformPainter(
                          sim: sim,
                          rows: shown,
                          nowNs: sim.logicTimeNs,
                          windowNs: sim.logicWindowNs,
                        ),
                      ),
                    ),
                ],
              ],
            ],
          ),
          ),
        );
      },
    );
  }
}

class _WaveformPainter extends CustomPainter {
  _WaveformPainter({
    required this.sim,
    required this.rows,
    required this.nowNs,
    required this.windowNs,
  });

  final LogicSource sim;
  final List<DigitalSignal> rows;
  final int nowNs;
  final double windowNs;

  static const double rowHeight = 24;
  static const double _labelWidth = 74;

  @override
  void paint(Canvas canvas, Size size) {
    final plotLeft = _labelWidth;
    final plotRight = size.width - 4;
    final plotWidth = plotRight - plotLeft;
    if (plotWidth <= 10) return;

    final t1 = nowNs.toDouble();
    final t0 = t1 - windowNs;

    // Faint vertical grid: four divisions of the window.
    final grid = Paint()
      ..color = const Color(0x22FFFFFF)
      ..strokeWidth = 1;
    for (var i = 0; i <= 4; i++) {
      final x = plotLeft + plotWidth * i / 4;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), grid);
    }

    double xOf(num t) => plotLeft + ((t - t0) / windowNs) * plotWidth;

    for (var r = 0; r < rows.length; r++) {
      final signal = rows[r];
      final top = 4 + r * rowHeight;
      final yHigh = top + 3;
      final yLow = top + rowHeight - 5;
      final yMid = top + rowHeight / 2 - 1;

      final label = TextPainter(
        text: TextSpan(
          text: signal.name.length > 11
              ? '${signal.name.substring(0, 10)}…'
              : signal.name,
          style: const TextStyle(
            color: Color(0xFFB8C2D0),
            fontSize: 10,
            fontFamily: 'monospace',
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      label.paint(canvas, Offset(0, yMid - label.height / 2));

      double yFor(Logic v) =>
          v == Logic.one ? yHigh : (v == Logic.zero ? yLow : yMid);

      Color colorFor(Logic v) => switch (v) {
        Logic.one => kLogicHigh,
        Logic.zero => kLogicLow,
        Logic.x => kLogicUnknown,
        Logic.z => kLogicFloating,
      };

      void segment(double x1, double x2, Logic v) {
        if (x2 <= x1) return;
        final paint = Paint()
          ..color = colorFor(v)
          ..strokeWidth = 1.8
          ..style = PaintingStyle.stroke;
        if (v == Logic.x) {
          canvas.drawRect(
            Rect.fromLTRB(x1, yHigh, x2, yLow),
            Paint()..color = const Color(0x33FF5252),
          );
        }
        final y = yFor(v);
        canvas.drawLine(Offset(x1, y), Offset(x2, y), paint);
      }

      final points = sim.logicTraces[signal.net];
      if (points == null || points.isEmpty) continue;

      // Level at the left edge of the window.
      Logic? level;
      var start = 0;
      for (var i = 0; i < points.length; i++) {
        if (points[i].timeNs <= t0) {
          level = points[i].value;
          start = i + 1;
        } else {
          break;
        }
      }

      var prevX = plotLeft;
      for (var i = start; i < points.length; i++) {
        final p = points[i];
        final x = xOf(p.timeNs).clamp(plotLeft, plotRight).toDouble();
        if (level != null) {
          segment(prevX, x, level);
          // Vertical edge between the old and new level.
          final edge = Paint()
            ..color = colorFor(p.value)
            ..strokeWidth = 1.8
            ..style = PaintingStyle.stroke;
          canvas.drawLine(
            Offset(x, yFor(level)),
            Offset(x, yFor(p.value)),
            edge,
          );
        }
        level = p.value;
        prevX = x;
      }
      if (level != null) segment(prevX, plotRight, level);
    }
  }

  @override
  bool shouldRepaint(covariant _WaveformPainter old) => true;
}

/// Speed control shown in the settings drawer's "Simulation" section.
class DigitalSpeedSection extends StatelessWidget {
  const DigitalSpeedSection({super.key, required this.sim});

  final DigitalSimController sim;

  static const _textDim = Color(0xFF7C8798);
  static const _phosphor = Color(0xFF46F0A0);

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: sim,
      builder: (context, _) {
        final last = DigitalSimController.speeds.length - 1;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Simulation speed: ${DigitalSimController.speedLabel(sim.speed)}',
              style: const TextStyle(color: _textDim, fontSize: 13),
            ),
            Row(
              children: [
                IconButton.outlined(
                  tooltip: 'Slower',
                  onPressed: sim.speedIndex > 0
                      ? () => sim.setSpeedIndex(sim.speedIndex - 1)
                      : null,
                  icon: const Icon(Icons.remove_rounded),
                ),
                Expanded(
                  child: Center(
                    child: Text(
                      DigitalSimController.speedLabel(sim.speed),
                      style: const TextStyle(
                        color: _phosphor,
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        fontFamily: 'monospace',
                      ),
                    ),
                  ),
                ),
                IconButton.outlined(
                  tooltip: 'Faster',
                  onPressed: sim.speedIndex < last
                      ? () => sim.setSpeedIndex(sim.speedIndex + 1)
                      : null,
                  icon: const Icon(Icons.add_rounded),
                ),
              ],
            ),
            const Text(
              'Simulated time per real second. At 1x a 1 Hz clock blinks '
              'once a second; slow a fast clock down (1/1000x) to watch '
              'each tick, or speed up a slow one.',
              style: TextStyle(color: _textDim, fontSize: 12),
            ),
          ],
        );
      },
    );
  }
}
