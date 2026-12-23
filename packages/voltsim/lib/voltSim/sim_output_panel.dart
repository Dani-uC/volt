import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'voltSim_Engine/scope_trace.dart';
import 'voltSim_Engine/sim_controller.dart';

/// Colours for the (up to five) scope channels, indexed by
/// [ScopeTrace.colorSlot].
const List<Color> kScopeTraceColors = <Color>[
  Color(0xFF46F0A0), // phosphor green
  Color(0xFFFFD84D), // yellow
  Color(0xFF4DD0FF), // cyan
  Color(0xFFFF6BD6), // magenta
  Color(0xFFFF9A4D), // orange
];

Color _traceColor(ScopeTrace trace) =>
    kScopeTraceColors[trace.colorSlot % kScopeTraceColors.length];

/// Floating monitor: node voltages, component currents and an oscilloscope.
///
/// Folding:
///   * header chevron  - collapse everything except the title bar;
///   * header scope button - hide the node-voltage / current readouts and
///     enlarge the oscilloscope across the screen (and back again).
///
/// The panel floats: drag it by its title bar. Holding a component or
/// wire on the canvas adds it to the scope (see [SimOutputPanelState.revealScope]).
class SimOutputPanel extends StatefulWidget {
  const SimOutputPanel({
    super.key,
    required this.sim,
    this.docked = false,
    this.readoutsOnly = false,
  });
  final SimController sim;

  /// Desktop: fill the bottom panel (the oscilloscope) instead of floating
  /// over the canvas.
  final bool docked;

  /// Docked only: show node voltages and currents instead of the scope.
  final bool readoutsOnly;

  @override
  State<SimOutputPanel> createState() => SimOutputPanelState();
}

class SimOutputPanelState extends State<SimOutputPanel> {
  static const _panel = Color(0xF21A1F29);
  static const _text = Color(0xFFE7ECF2);
  static const _dim = Color(0xFF7C8798);
  static const _line = Color(0xFF2E3744);
  static const _phosphor = Color(0xFF46F0A0);

  /// Wall-clock seconds of history shown when the time base is on Auto.
  static const double _autoWallSeconds = 4.0;

  static const double _compactWidth = 220;
  static const double _margin = 8;

  /// Remembered vertical scale per channel, so auto-range doesn't jitter.
  final Map<int, _AxisView> _viewCache = {};

  /// True: every channel with the same unit shares one V/div and centre, so
  /// a small wave looks small next to a big one. False: each channel fits
  /// the screen on its own (old behaviour).
  bool _sharedScale = true;

  /// Scales the user set by hand (V/div and position) per channel.
  final Map<int, _AxisView> _manual = {};

  /// What the painter showed last time, per channel (the buttons start from
  /// it).
  final Map<int, _AxisView> _shown = {};

  static double _step125(double v, int dir) {
    const seq = [1.0, 2.0, 5.0];
    final e = (math.log(v) / math.ln10).floor();
    final m = v / math.pow(10, e);
    var i = 0;
    var best = double.infinity;
    for (var k = 0; k < 3; k++) {
      final d = (math.log(seq[k]) - math.log(m)).abs();
      if (d < best) {
        best = d;
        i = k;
      }
    }
    var n = i + dir;
    var exp = e;
    if (n > 2) {
      n = 0;
      exp++;
    }
    if (n < 0) {
      n = 2;
      exp--;
    }
    return seq[n] * math.pow(10, exp).toDouble();
  }

  /// dir > 0: more units per division (trace gets smaller).
  void _adjustVdiv(SimController sim, int dir) {
    final t = _selectedTrace(sim);
    final cur = t == null ? null : (_manual[t.id] ?? _shown[t.id]);
    if (t == null || cur == null) return;
    setState(() => _manual[t.id] = _AxisView(_step125(cur.vdiv, dir), cur.center));
  }

  /// dir > 0 moves the trace up the screen.
  void _moveTrace(SimController sim, int dir) {
    final t = _selectedTrace(sim);
    final cur = t == null ? null : (_manual[t.id] ?? _shown[t.id]);
    if (t == null || cur == null) return;
    setState(
      () => _manual[t.id] = _AxisView(cur.vdiv, cur.center - dir * cur.vdiv * 0.5),
    );
  }

  void _autoScale(SimController sim) {
    final t = _selectedTrace(sim);
    if (t == null) return;
    setState(() {
      _manual.remove(t.id);
      _viewCache.remove(t.id);
    });
  }

  bool _collapsed = false;
  bool _showReadouts = true;
  bool _nodesOpen = true;
  bool _currentsOpen = true;
  bool _powerOpen = true;
  Offset _offset = const Offset(_margin, _margin);

  bool get _allSectionsClosed => !_nodesOpen && !_currentsOpen && !_powerOpen;

  int? _selectedTraceId;
  double? _timePerDiv; // null = Auto
  bool _hold = false;
  double _holdEnd = 0.0;
  double? _cursorX;

  /// Called by the screen when something is held for 1 s on the canvas:
  /// unfold the monitor and show the enlarged oscilloscope.
  void revealScope() {
    setState(() {
      _collapsed = false;
      _showReadouts = false;
    });
  }

  // ------------------------------------------------------------------
  // helpers
  // ------------------------------------------------------------------

  double _effectiveTimePerDiv(SimController sim) =>
      _timePerDiv ??
      niceCeil125(
        math.max(1e-10, _autoWallSeconds * sim.timeScale / 10.0),
      ).clamp(kTimePerDivSteps.first, kTimePerDivSteps.last).toDouble();

  void _stepTimeBase(SimController sim, int direction) {
    final current = _effectiveTimePerDiv(sim);
    var index = 0;
    var best = double.infinity;
    for (var i = 0; i < kTimePerDivSteps.length; i++) {
      final d = (math.log(kTimePerDivSteps[i]) - math.log(current)).abs();
      if (d < best) {
        best = d;
        index = i;
      }
    }
    final next = (index + direction).clamp(0, kTimePerDivSteps.length - 1);
    setState(() => _timePerDiv = kTimePerDivSteps[next.toInt()]);
  }

  ScopeTrace? _selectedTrace(SimController sim) {
    if (sim.traces.isEmpty) return null;
    for (final t in sim.traces) {
      if (t.id == _selectedTraceId) return t;
    }
    return sim.traces.first;
  }

  // ------------------------------------------------------------------
  // build
  // ------------------------------------------------------------------

  Widget _buildDocked() {
    return ListenableBuilder(
      listenable: widget.sim,
      builder: (context, _) {
        final sim = widget.sim;
        return ColoredBox(
          color: const Color(0xFF11151C),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
            child: widget.readoutsOnly
                ? SingleChildScrollView(
                    child: _buildCompactBody(sim, showScope: false),
                  )
                : _buildEnlargedScope(sim),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.docked) return _buildDocked();
    return ListenableBuilder(
      listenable: widget.sim,
      builder: (context, _) {
        return LayoutBuilder(
          builder: (context, constraints) {
            final enlarged = !_collapsed && !_showReadouts;
            final maxW = constraints.maxWidth.isFinite
                ? constraints.maxWidth
                : 800.0;
            final maxH = constraints.maxHeight.isFinite
                ? constraints.maxHeight
                : 600.0;

            final width = enlarged
                ? math.max(240.0, maxW - _margin * 2)
                : math.min(_compactWidth, math.max(120.0, maxW - _margin * 2));
            final double? height = enlarged
                ? (maxH * 0.5)
                      .clamp(260.0, 460.0)
                      .clamp(0.0, math.max(0.0, maxH - _margin * 2))
                      .toDouble()
                : null;

            final left = enlarged
                ? _margin
                : _offset.dx.clamp(0.0, math.max(0.0, maxW - width)).toDouble();
            final topLimit = math.max(0.0, maxH - (height ?? 48.0));
            final top = _offset.dy.clamp(0.0, topLimit).toDouble();

            return Stack(
              children: [
                Positioned(
                  left: left,
                  top: top,
                  width: width,
                  height: height,
                  child: _buildPanel(enlarged),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _buildPanel(bool enlarged) {
    final sim = widget.sim;

    return Material(
      color: _panel,
      elevation: 8,
      borderRadius: BorderRadius.circular(10),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
        child: Column(
          mainAxisSize: enlarged ? MainAxisSize.max : MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildHeader(sim),
            if (!_collapsed) ...[
              const SizedBox(height: 4),
              ..._buildProblems(sim),
              if (enlarged)
                Expanded(child: _buildEnlargedScope(sim))
              else
                _buildCompactBody(sim),
            ],
          ],
        ),
      ),
    );
  }

  // ------------------------------------------------------------------
  // header (drag handle + the two folds)
  // ------------------------------------------------------------------

  Widget _buildHeader(SimController sim) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onPanUpdate: (details) => setState(() => _offset += details.delta),
      onDoubleTap: () => setState(() => _collapsed = !_collapsed),
      child: Row(
        children: [
          const Icon(Icons.drag_indicator, size: 16, color: _dim),
          const SizedBox(width: 2),
          const Expanded(
            child: Text(
              'Monitor',
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: _text,
                fontWeight: FontWeight.w700,
                fontSize: 13,
              ),
            ),
          ),
          if (!_collapsed)
            _TinyIconButton(
              icon: _showReadouts ? Icons.show_chart : Icons.list_alt,
              tooltip: _showReadouts
                  ? 'Enlarge oscilloscope (hide readouts)'
                  : 'Show node voltages & currents',
              active: !_showReadouts,
              onPressed: () => setState(() => _showReadouts = !_showReadouts),
            ),
          if (!_collapsed && _showReadouts)
            _TinyIconButton(
              icon: _allSectionsClosed ? Icons.unfold_more : Icons.unfold_less,
              tooltip: _allSectionsClosed
                  ? 'Show node & current sections'
                  : 'Fold node & current sections',
              onPressed: () => setState(() {
                final open = _allSectionsClosed;
                _nodesOpen = open;
                _currentsOpen = open;
                _powerOpen = open;
              }),
            ),
          _TinyIconButton(
            icon: _collapsed ? Icons.expand_more : Icons.expand_less,
            tooltip: _collapsed ? 'Unfold monitor' : 'Fold monitor',
            onPressed: () => setState(() => _collapsed = !_collapsed),
          ),
        ],
      ),
    );
  }

  List<Widget> _buildProblems(SimController sim) {
    return [
      for (final e in sim.errors)
        Padding(
          padding: const EdgeInsets.only(bottom: 2),
          child: Text(
            e,
            style: const TextStyle(color: Color(0xFFFFB454), fontSize: 12),
          ),
        ),
      if (sim.engineError != null)
        Text(
          sim.engineError!,
          style: const TextStyle(color: Color(0xFFFF6B6B), fontSize: 12),
        ),
    ];
  }

  // ------------------------------------------------------------------
  // compact body: mini scope + node voltages + currents
  // ------------------------------------------------------------------

  Widget _buildCompactBody(SimController sim, {bool showScope = true}) {
    final snap = sim.snapshot;
    final nets = sim.monitorNets;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (sim.errors.isEmpty && snap == null)
          const Text(
            'Press Run to start the simulation.',
            style: TextStyle(color: _dim, fontSize: 12),
          ),

        // Mini scope (not shown in the desktop Readouts tab).
        if (showScope)
        SizedBox(
          height: 90,
          width: double.infinity,
          child: sim.traces.isEmpty
              ? DecoratedBox(
                  decoration: BoxDecoration(
                    color: const Color(0xFF0B0E13),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: const Center(
                    child: Padding(
                      padding: EdgeInsets.all(8),
                      child: Text(
                        'Hold a part or wire for 1 s to plot it',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: _dim, fontSize: 11),
                      ),
                    ),
                  ),
                )
              : GestureDetector(
                  onTap: revealScope,
                  child: CustomPaint(
                    painter: _ScopePainter(
                      traces: List<ScopeTrace>.of(sim.traces),
                      names: {for (final t in sim.traces) t.id: sim.traceName(t)},
                      selectedId: _selectedTrace(sim)?.id,
                      tEnd: _hold ? _holdEnd : sim.scopeTime,
                      window: _effectiveTimePerDiv(sim) * 10.0,
                      compact: true,
                      viewCache: _viewCache,
                      sharedScale: _sharedScale,
                      manual: _manual,
                      shown: _shown,
                    ),
                  ),
                ),
        ),

        if (snap != null) ...[
          const SizedBox(height: 8),
          _sectionHeader(
            'Node voltages',
            _nodesOpen,
            () => setState(() => _nodesOpen = !_nodesOpen),
          ),
          if (_nodesOpen && nets.isEmpty)
            const Text(
              'No measurable nodes.',
              style: TextStyle(color: _dim, fontSize: 12),
            ),
          if (_nodesOpen)
          for (final net in nets)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 1),
              child: Row(
                children: [
                  Text(
                    net.name,
                    style: const TextStyle(
                      color: _text,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      fontFamily: 'monospace',
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      net.pinNames.join(' '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: _dim, fontSize: 10),
                    ),
                  ),
                  Text(
                    formatEngineering(
                      sim.voltageAtNodeId(net.nodeId) ?? 0.0,
                      'V',
                    ),
                    style: const TextStyle(
                      color: _text,
                      fontSize: 12,
                      fontFamily: 'monospace',
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 6),
          _sectionHeader(
            'Currents',
            _currentsOpen,
            () => setState(() => _currentsOpen = !_currentsOpen),
          ),
          if (_currentsOpen)
          for (final e in sim.componentCurrentEntries)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 1),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      e.key,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: _text,
                        fontSize: 12,
                        fontFamily: 'monospace',
                      ),
                    ),
                  ),
                  Text(
                    formatEngineering(e.value, 'A'),
                    style: const TextStyle(
                      color: _text,
                      fontSize: 12,
                      fontFamily: 'monospace',
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 6),
          _sectionHeader(
            'Power',
            _powerOpen,
            () => setState(() => _powerOpen = !_powerOpen),
          ),
          if (_powerOpen) ..._powerRows(sim),
        ],
      ],
    );
  }

  List<Widget> _powerRows(SimController sim) {
    final entries = sim.componentPowerEntries;
    var absorbed = 0.0;
    var delivered = 0.0;
    for (final e in entries) {
      if (e.value > 0) {
        absorbed += e.value;
      } else {
        delivered -= e.value;
      }
    }
    Widget row(String name, double w, {bool bold = false}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: Row(
        children: [
          Expanded(
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: _text,
                fontSize: 12,
                fontFamily: 'monospace',
                fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
              ),
            ),
          ),
          Text(
            formatEngineering(w, 'W'),
            style: TextStyle(
              color: _text,
              fontSize: 12,
              fontFamily: 'monospace',
              fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
            ),
          ),
        ],
      ),
    );
    return [
      for (final e in entries)
        if (e.value.abs() >= 1e-12) row(e.key, e.value),
      if (entries.isNotEmpty) row('Total absorbed', absorbed, bold: true),
      if (entries.isNotEmpty) row('Total supplied', delivered, bold: true),
    ];
  }

  Widget _sectionHeader(String title, bool open, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          children: [
            Icon(
              open ? Icons.expand_more : Icons.chevron_right,
              size: 16,
              color: _dim,
            ),
            const SizedBox(width: 2),
            Text(title, style: const TextStyle(color: _dim, fontSize: 11)),
          ],
        ),
      ),
    );
  }

  // ------------------------------------------------------------------
  // enlarged oscilloscope
  // ------------------------------------------------------------------

  Widget _buildEnlargedScope(SimController sim) {
    final selected = _selectedTrace(sim);
    final timePerDiv = _effectiveTimePerDiv(sim);
    final window = timePerDiv * 10.0;
    final tEnd = _hold ? _holdEnd : sim.scopeTime;
    final names = {for (final t in sim.traces) t.id: sim.traceName(t)};

    final stats = selected == null
        ? null
        : computeTraceStats(selected.buffer, tEnd - window, tEnd);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Channel chips.
        SizedBox(
          height: 32,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              for (final t in sim.traces) _buildTraceChip(sim, t, selected),
              if (sim.traces.isEmpty)
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text(
                    'Hold a component or wire on the canvas for 1 s to plot it '
                    '(up to $kMaxScopeTraces channels).',
                    style: TextStyle(color: _dim, fontSize: 11),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 4),

        // Time base / hold / clear / status.
        _buildControlsRow(sim, timePerDiv),
        const SizedBox(height: 4),

        // The screen.
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) {
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: (d) => setState(() => _cursorX = d.localPosition.dx),
                onPanStart: (d) => setState(() => _cursorX = d.localPosition.dx),
                onPanUpdate: (d) =>
                    setState(() => _cursorX = d.localPosition.dx),
                onDoubleTap: () => setState(() => _cursorX = null),
                child: SizedBox(
                  width: box.maxWidth,
                  height: box.maxHeight,
                  child: CustomPaint(
                    painter: _ScopePainter(
                      traces: List<ScopeTrace>.of(sim.traces),
                      names: names,
                      selectedId: selected?.id,
                      tEnd: tEnd,
                      window: window,
                      compact: false,
                      cursorX: _cursorX,
                      viewCache: _viewCache,
                      sharedScale: _sharedScale,
                      manual: _manual,
                      shown: _shown,
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 6),
        _buildStatsRow(selected, stats),
      ],
    );
  }

  Widget _buildTraceChip(
    SimController sim,
    ScopeTrace trace,
    ScopeTrace? selected,
  ) {
    final color = _traceColor(trace);
    final isSelected = selected?.id == trace.id;
    final options = sim.quantityOptionsFor(trace);

    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: Material(
        color: isSelected ? color.withAlpha(40) : const Color(0xFF232A35),
        shape: StadiumBorder(
          side: BorderSide(color: isSelected ? color : _line),
        ),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: () => setState(() => _selectedTraceId = trace.id),
          child: Padding(
            padding: const EdgeInsets.only(left: 10, right: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 9,
                  height: 9,
                  decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                ),
                const SizedBox(width: 6),
                Text(
                  sim.traceName(trace),
                  style: const TextStyle(
                    color: _text,
                    fontSize: 12,
                    fontFamily: 'monospace',
                  ),
                ),
                PopupMenuButton<ScopeQuantity>(
                  tooltip: 'Change measurement',
                  padding: EdgeInsets.zero,
                  color: const Color(0xFF1A1F29),
                  onSelected: (q) => sim.setTraceQuantity(trace.id, q),
                  itemBuilder: (context) => [
                    for (final q in options)
                      PopupMenuItem<ScopeQuantity>(
                        value: q,
                        child: Text(
                          q.description,
                          style: TextStyle(
                            color: q == trace.quantity ? color : _text,
                            fontSize: 13,
                          ),
                        ),
                      ),
                  ],
                  child: const Icon(
                    Icons.arrow_drop_down,
                    size: 20,
                    color: _dim,
                  ),
                ),
                _TinyIconButton(
                  icon: Icons.close,
                  tooltip: 'Remove channel',
                  onPressed: () => sim.removeTrace(trace.id),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildControlsRow(SimController sim, double timePerDiv) {
    final status = sim.running ? 'RUN' : 'STOP';
    final speed = sim.achievedSpeed;
    final speedText = speed > 0
        ? '${_formatSpeed(speed)} (set ${_formatSpeed(sim.timeScale)})'
        : 'set ${_formatSpeed(sim.timeScale)}';

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          _TinyIconButton(
            icon: Icons.zoom_in,
            tooltip: 'Faster time base (zoom in)',
            onPressed: () => _stepTimeBase(sim, -1),
          ),
          InkWell(
            onTap: () => setState(() => _timePerDiv = null),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
              child: Text(
                '${_timePerDiv == null ? 'Auto ' : ''}'
                '${formatSeconds(timePerDiv, digits: 2)}/div',
                style: TextStyle(
                  color: _timePerDiv == null ? _phosphor : _text,
                  fontSize: 12,
                  fontFamily: 'monospace',
                ),
              ),
            ),
          ),
          _TinyIconButton(
            icon: Icons.zoom_out,
            tooltip: 'Slower time base (zoom out)',
            onPressed: () => _stepTimeBase(sim, 1),
          ),
          const SizedBox(width: 6),
          _TinyIconButton(
            icon: _hold ? Icons.play_arrow : Icons.pause_circle_outline,
            tooltip: _hold ? 'Resume display' : 'Hold display',
            active: _hold,
            onPressed: () => setState(() {
              _hold = !_hold;
              _holdEnd = sim.scopeTime;
            }),
          ),
          _TinyIconButton(
            icon: Icons.delete_sweep_outlined,
            tooltip: 'Clear recorded waveforms',
            onPressed: sim.clearScopeData,
          ),
          const SizedBox(width: 6),
          _TinyIconButton(
            icon: Icons.compare_arrows,
            tooltip: _sharedScale
                ? 'Same V/div for all channels: ON (true amplitudes). '
                      'Click for separate auto-scale'
                : 'Separate auto-scale per channel. Click for same V/div',
            active: _sharedScale,
            onPressed: () => setState(() {
              _sharedScale = !_sharedScale;
              _manual.clear();
            }),
          ),
          _TinyIconButton(
            icon: Icons.unfold_less,
            tooltip: 'Selected channel: more per division (smaller trace)',
            onPressed: () => _adjustVdiv(sim, 1),
          ),
          _TinyIconButton(
            icon: Icons.unfold_more,
            tooltip: 'Selected channel: less per division (bigger trace)',
            onPressed: () => _adjustVdiv(sim, -1),
          ),
          _TinyIconButton(
            icon: Icons.arrow_upward,
            tooltip: 'Move selected channel up',
            onPressed: () => _moveTrace(sim, 1),
          ),
          _TinyIconButton(
            icon: Icons.arrow_downward,
            tooltip: 'Move selected channel down',
            onPressed: () => _moveTrace(sim, -1),
          ),
          _TinyIconButton(
            icon: Icons.restart_alt,
            tooltip: 'Auto-scale selected channel',
            onPressed: () => _autoScale(sim),
          ),
          if (_cursorX != null)
            _TinyIconButton(
              icon: Icons.highlight_off,
              tooltip: 'Hide cursor',
              onPressed: () => setState(() => _cursorX = null),
            ),
          const SizedBox(width: 8),
          Text(
            '${_hold ? 'HOLD' : status}  ${speedText}',
            style: TextStyle(
              color: _hold
                  ? const Color(0xFFFFB454)
                  : (sim.running ? _phosphor : _dim),
              fontSize: 11,
              fontFamily: 'monospace',
            ),
          ),
          if (sim.running && sim.stepsPerSecond > 0) ...[
            const SizedBox(width: 8),
            Text(
              'dt ${formatSeconds(sim.effectiveDt, digits: 2)} · '
              '${_formatCount(sim.stepsPerSecond)} steps/s',
              style: const TextStyle(
                color: _dim,
                fontSize: 11,
                fontFamily: 'monospace',
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildStatsRow(ScopeTrace? trace, TraceStats? stats) {
    if (trace == null) return const SizedBox(height: 0);
    final unit = trace.unit;
    final color = _traceColor(trace);

    Widget item(String label, String value) => Padding(
      padding: const EdgeInsets.only(right: 14),
      child: RichText(
        softWrap: false,
        text: TextSpan(
          style: const TextStyle(fontSize: 11, fontFamily: 'monospace'),
          children: [
            TextSpan(
              text: '$label ',
              style: const TextStyle(color: _dim),
            ),
            TextSpan(text: value, style: TextStyle(color: color)),
          ],
        ),
      ),
    );

    if (stats == null) {
      return const Text(
        'Waiting for data…',
        style: TextStyle(color: _dim, fontSize: 11),
      );
    }

    // A wrapping flow: every value keeps its own space and, when the panel
    // is narrow, drops onto the next line instead of overlapping or hiding
    // off the side.
    return Wrap(
      spacing: 0,
      runSpacing: 3,
      children: [
          item('Now', formatEngineering(stats.last, unit)),
          item('Max', formatEngineering(stats.max, unit)),
          item('Min', formatEngineering(stats.min, unit)),
          item('Pk-Pk', formatEngineering(stats.peakToPeak, unit)),
          item('Avg', formatEngineering(stats.mean, unit)),
          item('RMS', formatEngineering(stats.rms, unit)),
          if (stats.frequency != null) item('f', formatHertz(stats.frequency!)),
          if (stats.period != null)
            item('T', formatSeconds(stats.period!)),
          if (stats.duty != null)
            item('Duty', '${(stats.duty! * 100).toStringAsFixed(1)} %'),
      ],
    );
  }

  static String _formatSpeed(double s) {
    if (s >= 100) return '${s.toStringAsFixed(0)}×';
    if (s >= 10) return '${s.toStringAsFixed(1)}×';
    if (s >= 0.1) return '${s.toStringAsFixed(2)}×';
    if (s >= 0.001) return '${s.toStringAsFixed(3)}×';
    return '${s.toStringAsExponential(1)}×';
  }

  static String _formatCount(double n) {
    if (n >= 1e6) return '${(n / 1e6).toStringAsFixed(1)}M';
    if (n >= 1e3) return '${(n / 1e3).toStringAsFixed(1)}k';
    return n.toStringAsFixed(0);
  }
}

// ======================================================================
// Small widgets
// ======================================================================

class _TinyIconButton extends StatelessWidget {
  const _TinyIconButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.active = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkResponse(
        onTap: onPressed,
        radius: 16,
        child: Padding(
          padding: const EdgeInsets.all(5),
          child: Icon(
            icon,
            size: 18,
            color: active
                ? SimOutputPanelState._phosphor
                : SimOutputPanelState._dim,
          ),
        ),
      ),
    );
  }
}

// ======================================================================
// Oscilloscope painter
// ======================================================================

class _AxisView {
  const _AxisView(this.vdiv, this.center);

  /// Units per vertical division.
  final double vdiv;

  /// Value at the screen's vertical centre.
  final double center;
}

class _ScopePainter extends CustomPainter {
  _ScopePainter({
    required this.traces,
    required this.names,
    required this.selectedId,
    required this.tEnd,
    required this.window,
    required this.compact,
    required this.viewCache,
    required this.sharedScale,
    required this.manual,
    required this.shown,
    this.cursorX,
  });

  final bool sharedScale;
  final Map<int, _AxisView> manual;
  final Map<int, _AxisView> shown;

  final List<ScopeTrace> traces;
  final Map<int, String> names;
  final int? selectedId;

  /// Time at the right edge of the screen, and the visible span (seconds).
  final double tEnd;
  final double window;
  final bool compact;
  final double? cursorX;
  final Map<int, _AxisView> viewCache;

  static const _bg = Color(0xFF0B0E13);
  static const _gridMinor = Color(0xFF18202B);
  static const _gridMajor = Color(0xFF263241);
  static const _axisText = Color(0xFF7C8798);

  static const double _leftMargin = 58;
  static const double _rightMargin = 8;
  static const double _topMargin = 6;
  static const double _bottomMargin = 18;
  static const int _hDiv = 10;
  static const int _vDiv = 8;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(6)),
      Paint()..color = _bg,
    );

    final plot = compact
        ? Rect.fromLTWH(0, 0, size.width, size.height)
        : Rect.fromLTRB(
            _leftMargin,
            _topMargin,
            size.width - _rightMargin,
            size.height - _bottomMargin,
          );
    if (plot.width < 20 || plot.height < 20 || window <= 0) return;

    _drawGrid(canvas, plot);

    final t1 = tEnd;
    final t0 = tEnd - window;

    // Per-channel vertical views.
    final views = <int, _AxisView>{};
    if (sharedScale && traces.length > 1) {
      final groups = <String, List<ScopeTrace>>{};
      for (final t in traces) {
        groups.putIfAbsent(t.unit, () => <ScopeTrace>[]).add(t);
      }
      for (final g in groups.values) {
        final v = g.length > 1 ? _sharedViewFor(g, t0, t1) : null;
        for (final t in g) {
          views[t.id] = v ?? _viewFor(t, t0, t1);
        }
      }
    } else {
      for (final t in traces) {
        views[t.id] = _viewFor(t, t0, t1);
      }
    }
    for (final t in traces) {
      final m = manual[t.id];
      if (m != null) views[t.id] = m;
    }
    shown
      ..clear()
      ..addAll(views);

    canvas.save();
    canvas.clipRect(plot);
    for (final trace in traces) {
      final view = views[trace.id]!;
      final path = _buildPath(trace.buffer, t0, t1, plot, view);
      if (path == null) continue;
      final isSelected = trace.id == selectedId;
      final color = _traceColorOf(trace);
      if (!compact) {
        // Soft phosphor glow under the trace.
        canvas.drawPath(
          path,
          Paint()
            ..isAntiAlias = true
            ..color = color.withAlpha(isSelected ? 46 : 30)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 5
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round,
        );
      }
      canvas.drawPath(
        path,
        Paint()
          ..isAntiAlias = true
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = compact ? 1.4 : (isSelected ? 2.0 : 1.5)
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    }
    canvas.restore();

    if (compact) return;

    _drawAxes(canvas, plot, t0, t1, views);
    _drawLegend(canvas, plot, views);
    _drawCursor(canvas, plot, t0, t1);
  }

  Color _traceColorOf(ScopeTrace trace) =>
      kScopeTraceColors[trace.colorSlot % kScopeTraceColors.length];

  // ---- layout helpers -------------------------------------------------

  double _yOf(double v, _AxisView view, Rect plot) {
    final y = plot.center.dy - (v - view.center) / view.vdiv * (plot.height / _vDiv);
    return y.clamp(plot.top - 2000, plot.bottom + 2000).toDouble();
  }

  /// Picks V/div and centre that fit [lo]..[hi], keeping [prev] while the
  /// signal still fits comfortably (like a real scope, no hopping).
  _AxisView _fit(double lo0, double hi0, _AxisView? prev) {
    final range = hi0 - lo0;
    final mid = (hi0 + lo0) / 2.0;
    final magnitude = math.max(hi0.abs(), lo0.abs());
    final isDc = range < 1e-12 || range < magnitude * 0.02;

    double vdiv;
    if (isDc) {
      vdiv = niceCeil125(math.max(magnitude, 1e-9) / 3.0);
    } else {
      // Fit the waveform inside ~6.4 of the 8 vertical divisions.
      vdiv = niceCeil125(range / 6.4);
    }
    final wanted = _AxisView(vdiv, (mid / vdiv).round() * vdiv);

    if (prev != null) {
      final span = prev.vdiv * _vDiv;
      final lo = prev.center - span / 2;
      final hi = prev.center + span / 2;
      final fits = lo0 >= lo + span * 0.04 && hi0 <= hi - span * 0.04;
      final visible = range >= span * 0.12;
      if (fits && (visible || (isDc && wanted.vdiv == prev.vdiv))) {
        return prev;
      }
    }
    return wanted;
  }

  _AxisView _viewFor(ScopeTrace trace, double t0, double t1) {
    final stats = computeTraceStats(trace.buffer, t0, t1);
    if (stats == null) return viewCache[trace.id] ?? const _AxisView(1.0, 0.0);
    final v = _fit(stats.min, stats.max, viewCache[trace.id]);
    viewCache[trace.id] = v;
    return v;
  }

  /// One view for several channels with the same unit, so their heights can
  /// be compared honestly.
  _AxisView? _sharedViewFor(List<ScopeTrace> group, double t0, double t1) {
    var lo = double.infinity, hi = -double.infinity;
    for (final t in group) {
      final s = computeTraceStats(t.buffer, t0, t1);
      if (s == null) continue;
      if (s.min < lo) lo = s.min;
      if (s.max > hi) hi = s.max;
    }
    if (!lo.isFinite || !hi.isFinite) return null;
    final key = group.first.unit == 'A' ? -2 : -1;
    final v = _fit(lo, hi, viewCache[key]);
    viewCache[key] = v;
    return v;
  }

  Path _appendRaw(
    Path path,
    TraceBuffer b,
    int from,
    int end,
    Rect plot,
    _AxisView view,
    double Function(double) xOf,
    double scaleX,
  ) {
    // Newest (raw) part: one line point per sample, or a per-column
    // min/max envelope when there are far more samples than pixels.
    var col = -1000000;
    var lo = 0.0, hi = 0.0, first = 0.0, last = 0.0;
    var loI = 0, hiI = 0;
    var started = false;
    var moved = false;

    void line(double x, double y) {
      if (!moved) {
        path.moveTo(x, y);
        moved = true;
      } else {
        path.lineTo(x, y);
      }
    }

    void emit() {
      final x = plot.left + col.toDouble();
      line(x, _yOf(first, view, plot));
      if (loI <= hiI) {
        line(x, _yOf(lo, view, plot));
        line(x, _yOf(hi, view, plot));
      } else {
        line(x, _yOf(hi, view, plot));
        line(x, _yOf(lo, view, plot));
      }
      line(x, _yOf(last, view, plot));
    }

    for (var i = from; i < end; i++) {
      final c = (xOf(b.timeAt(i)) - plot.left).floor();
      final v = b.valueAt(i);
      if (!started || c != col) {
        if (started) emit();
        started = true;
        col = c;
        first = v;
        last = v;
        lo = v;
        hi = v;
        loI = i;
        hiI = i;
      } else {
        last = v;
        if (v < lo) {
          lo = v;
          loI = i;
        }
        if (v > hi) {
          hi = v;
          hiI = i;
        }
      }
    }
    if (started) emit();
    return path;
  }

  Path? _buildPath(
    TraceBuffer b,
    double t0,
    double t1,
    Rect plot,
    _AxisView view,
  ) {
    if (b.length < 2) return null;
    var start = b.lowerBound(t0);
    if (start > 0) start--; // keep one sample before for edge continuity
    var end = b.lowerBound(t1);
    if (end < b.length) end++;
    if (end - start < 2) return null;

    final scaleX = plot.width / (t1 - t0);
    double xOf(double t) => plot.left + (t - t0) * scaleX;

    final path = Path();
    final count = end - start;

    // Old, thinned history (min/max summaries): when it is denser than the
    // screen, draw a vertical min..max bar per pixel column. Joining those
    // summary points with lines would zig-zag between far-apart extremes and
    // look like garbage on a zoomed-out damped wave.
    final thinEnd = math.min(end, b.thinnedCount);
    var rawFrom = start;
    if (thinEnd - start >= 2) {
      final spanPx = xOf(b.timeAt(thinEnd - 1)) - xOf(b.timeAt(start));
      if (spanPx <= 0 || (thinEnd - start) / spanPx >= 0.7) {
        var col = (xOf(b.timeAt(start)) - plot.left).floor();
        var lo = b.valueAt(start), hi = lo;
        void bar() {
          final x = plot.left + col.toDouble() + 0.5;
          final yLo = _yOf(lo, view, plot);
          final yHi = _yOf(hi, view, plot);
          path.moveTo(x, yLo);
          path.lineTo(x, (yHi - yLo).abs() < 1 ? yLo - 1 : yHi);
        }

        for (var i = start + 1; i < thinEnd; i++) {
          final c = (xOf(b.timeAt(i)) - plot.left).floor();
          final v = b.valueAt(i);
          if (c != col) {
            bar();
            col = c;
            lo = v;
            hi = v;
          } else {
            if (v < lo) lo = v;
            if (v > hi) hi = v;
          }
        }
        bar();
        rawFrom = thinEnd;
        if (end - rawFrom < 1) return path;
        // Continue with the raw samples; keep one summary point for joining.
        rawFrom = thinEnd - 1 >= start ? thinEnd - 1 : thinEnd;
      }
    }
    if (rawFrom > start) {
      return _appendRaw(path, b, rawFrom, end, plot, view, xOf, scaleX);
    }

    if (count <= (plot.width * 2).ceil()) {
      for (var i = start; i < end; i++) {
        final x = xOf(b.timeAt(i));
        final y = _yOf(b.valueAt(i), view, plot);
        if (i == start) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      return path;
    }

    // More samples than pixels: draw a min/max envelope per pixel column so
    // narrow pulses are never lost to decimation.
    var any = false;
    var col = -1000000;
    var cFirst = 0.0, cLast = 0.0, cMin = 0.0, cMax = 0.0;
    var cMinIdx = 0, cMaxIdx = 0;

    void emit() {
      final x = plot.left + col.toDouble();
      final ys = <double>[_yOf(cFirst, view, plot)];
      final yLo = _yOf(cMin, view, plot);
      final yHi = _yOf(cMax, view, plot);
      if (cMinIdx <= cMaxIdx) {
        ys
          ..add(yLo)
          ..add(yHi);
      } else {
        ys
          ..add(yHi)
          ..add(yLo);
      }
      ys.add(_yOf(cLast, view, plot));
      for (final y in ys) {
        if (!any) {
          path.moveTo(x, y);
          any = true;
        } else {
          path.lineTo(x, y);
        }
      }
    }

    var started = false;
    for (var i = start; i < end; i++) {
      final c = (xOf(b.timeAt(i)) - plot.left).floor();
      final v = b.valueAt(i);
      if (!started || c != col) {
        if (started) emit();
        started = true;
        col = c;
        cFirst = v;
        cLast = v;
        cMin = v;
        cMax = v;
        cMinIdx = i;
        cMaxIdx = i;
      } else {
        cLast = v;
        if (v < cMin) {
          cMin = v;
          cMinIdx = i;
        }
        if (v > cMax) {
          cMax = v;
          cMaxIdx = i;
        }
      }
    }
    if (started) emit();
    return any ? path : null;
  }

  // ---- decorations ----------------------------------------------------

  void _drawGrid(Canvas canvas, Rect plot) {
    final minor = Paint()
      ..color = _gridMinor
      ..strokeWidth = 1;
    final major = Paint()
      ..color = _gridMajor
      ..strokeWidth = 1;

    final hDiv = compact ? 5 : _hDiv;
    final vDiv = compact ? 4 : _vDiv;

    for (var i = 0; i <= hDiv; i++) {
      final x = (plot.left + plot.width * i / hDiv).roundToDouble() + 0.5;
      canvas.drawLine(
        Offset(x, plot.top),
        Offset(x, plot.bottom),
        (i == hDiv ~/ 2 && !compact) ? major : minor,
      );
    }
    for (var j = 0; j <= vDiv; j++) {
      final y = (plot.top + plot.height * j / vDiv).roundToDouble() + 0.5;
      canvas.drawLine(
        Offset(plot.left, y),
        Offset(plot.right, y),
        (j == vDiv ~/ 2 && !compact) ? major : minor,
      );
    }

    if (compact) return;

    // Fine tick marks along the centre axes (5 per division).
    final tick = Paint()
      ..color = _gridMajor
      ..strokeWidth = 1;
    final cy = plot.center.dy;
    final cx = plot.center.dx;
    for (var i = 0; i < _hDiv * 5; i++) {
      final x = plot.left + plot.width * i / (_hDiv * 5);
      canvas.drawLine(Offset(x, cy - 2.5), Offset(x, cy + 2.5), tick);
    }
    for (var j = 0; j < _vDiv * 5; j++) {
      final y = plot.top + plot.height * j / (_vDiv * 5);
      canvas.drawLine(Offset(cx - 2.5, y), Offset(cx + 2.5, y), tick);
    }

    // Border.
    canvas.drawRect(
      plot,
      Paint()
        ..color = _gridMajor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
  }

  void _drawAxes(
    Canvas canvas,
    Rect plot,
    double t0,
    double t1,
    Map<int, _AxisView> views,
  ) {
    // Voltage / current axis for the selected channel (left).
    ScopeTrace? selected;
    for (final t in traces) {
      if (t.id == selectedId) selected = t;
    }
    selected ??= traces.isEmpty ? null : traces.first;

    if (selected != null) {
      final view = views[selected.id]!;
      final color = _traceColorOf(selected);
      for (var k = -_vDiv ~/ 2; k <= _vDiv ~/ 2; k++) {
        final value = view.center + k * view.vdiv;
        final y = plot.center.dy - k * (plot.height / _vDiv);
        _drawText(
          canvas,
          formatEngineering(value, selected.unit, digits: 3),
          Offset(plot.left - 10, y - 5),
          color: color.withAlpha(220),
          align: TextAlign.right,
        );
      }
    }

    // Ground (zero) markers for every channel.
    for (final trace in traces) {
      final view = views[trace.id]!;
      final y0 = plot.center.dy -
          (0 - view.center) / view.vdiv * (plot.height / _vDiv);
      if (y0 < plot.top || y0 > plot.bottom) continue;
      final color = _traceColorOf(trace);
      final marker = Path()
        ..moveTo(plot.left - 1, y0)
        ..lineTo(plot.left - 8, y0 - 4)
        ..lineTo(plot.left - 8, y0 + 4)
        ..close();
      canvas.drawPath(marker, Paint()..color = color);
      if (trace.id == selectedId) {
        // Faint dashed zero line for the selected channel.
        final dash = Paint()
          ..color = color.withAlpha(70)
          ..strokeWidth = 1;
        for (var x = plot.left; x < plot.right; x += 8) {
          canvas.drawLine(
            Offset(x, y0),
            Offset(math.min(x + 4, plot.right), y0),
            dash,
          );
        }
      }
    }

    // Time axis, relative to "now" at the right edge.
    for (var k = 0; k <= _hDiv; k += 2) {
      final x = plot.left + plot.width * k / _hDiv;
      final rel = -window * (_hDiv - k) / _hDiv;
      _drawText(
        canvas,
        k == _hDiv ? '0' : formatSeconds(rel, digits: 2),
        Offset(x, plot.bottom + 4),
        color: _axisText,
        align: TextAlign.center,
      );
    }

    // Absolute time of the right edge.
    _drawText(
      canvas,
      '${formatSeconds(window / _hDiv, digits: 3)}/div   '
      't=${formatSeconds(tEnd, digits: 4)}',
      Offset(plot.right - 4, plot.top + 3),
      color: _axisText,
      align: TextAlign.right,
    );
  }

  void _drawLegend(Canvas canvas, Rect plot, Map<int, _AxisView> views) {
    var y = plot.top + 3;
    for (final trace in traces) {
      final view = views[trace.id]!;
      _drawText(
        canvas,
        '${names[trace.id] ?? ''}  '
        '${formatEngineering(view.vdiv, trace.unit, digits: 2)}/div',
        Offset(plot.left + 6, y),
        color: _traceColorOf(trace),
        bold: trace.id == selectedId,
      );
      y += 12;
    }
  }

  void _drawCursor(Canvas canvas, Rect plot, double t0, double t1) {
    final cx = cursorX;
    if (cx == null) return;
    final x = cx.clamp(plot.left, plot.right).toDouble();
    canvas.drawLine(
      Offset(x, plot.top),
      Offset(x, plot.bottom),
      Paint()
        ..color = const Color(0xCCFFFFFF)
        ..strokeWidth = 1,
    );

    final t = t0 + (x - plot.left) / plot.width * window;
    final lines = <MapEntry<String, Color>>[
      MapEntry('t ${formatSeconds(t - t1, digits: 3)}', const Color(0xFFE7ECF2)),
    ];
    for (final trace in traces) {
      final v = trace.buffer.valueAtTime(t);
      lines.add(
        MapEntry(
          '${names[trace.id] ?? ''} ${v == null ? '--' : formatEngineering(v, trace.unit)}',
          _traceColorOf(trace),
        ),
      );
    }

    const lineHeight = 12.0;
    final boxHeight = lines.length * lineHeight + 6;
    var maxTextWidth = 60.0;
    for (final l in lines) {
      maxTextWidth = math.max(maxTextWidth, l.key.length * 5.6);
    }
    final boxWidth = maxTextWidth + 10;
    var boxLeft = x + 8;
    if (boxLeft + boxWidth > plot.right) boxLeft = x - 8 - boxWidth;
    final boxTop = plot.bottom - boxHeight - 4;

    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(boxLeft, boxTop, boxWidth, boxHeight),
        const Radius.circular(4),
      ),
      Paint()..color = const Color(0xE6151A22),
    );
    for (var i = 0; i < lines.length; i++) {
      _drawText(
        canvas,
        lines[i].key,
        Offset(boxLeft + 5, boxTop + 3 + i * lineHeight),
        color: lines[i].value,
      );
    }
  }

  void _drawText(
    Canvas canvas,
    String text,
    Offset offset, {
    Color color = _axisText,
    double size = 9.5,
    TextAlign align = TextAlign.left,
    bool bold = false,
  }) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color,
          fontSize: size,
          fontFamily: 'monospace',
          fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    final dx = align == TextAlign.right
        ? offset.dx - painter.width
        : align == TextAlign.center
        ? offset.dx - painter.width / 2
        : offset.dx;
    painter.paint(canvas, Offset(dx, offset.dy));
  }

  @override
  bool shouldRepaint(covariant _ScopePainter old) => true;
}
