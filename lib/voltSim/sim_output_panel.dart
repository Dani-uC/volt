import 'package:material_ui/material_ui.dart';
import 'voltSim_Engine/sim_controller.dart';

class SimOutputPanel extends StatefulWidget {
  const SimOutputPanel({super.key, required this.sim});
  final SimController sim;

  @override
  State<SimOutputPanel> createState() => _SimOutputPanelState();
}

class _SimOutputPanelState extends State<SimOutputPanel> {
  static const _panel = Color(0xE61A1F29);
  static const _text = Color(0xFFE7ECF2);
  static const _dim = Color(0xFF7C8798);
  static const _phosphor = Color(0xFF46F0A0);

  bool _expanded = true;
  int _scopeNode =
      1; // raw solver node ID for the selected logical monitor node

  String _fmt(double v, String unit) {
    final a = v.abs();
    if (a == 0) return '0 $unit';
    if (a >= 1) return '${v.toStringAsFixed(3)} $unit';
    if (a >= 1e-3) return '${(v * 1e3).toStringAsFixed(3)} m$unit';
    if (a >= 1e-6) return '${(v * 1e6).toStringAsFixed(3)} µ$unit';
    return '${(v * 1e9).toStringAsFixed(3)} n$unit';
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.sim,
      builder: (context, _) {
        final sim = widget.sim;
        final snap = sim.snapshot;
        final monitorNodeIds = sim.monitorNodeIds;
        final selectedScopeNode = monitorNodeIds.contains(_scopeNode)
            ? _scopeNode
            : (monitorNodeIds.isNotEmpty ? monitorNodeIds.first : 0);

        return Container(
          decoration: BoxDecoration(
            color: _panel,
            borderRadius: BorderRadius.circular(10),
          ),
          padding: const EdgeInsets.all(10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => setState(() => _expanded = !_expanded),
                child: Row(
                  children: [
                    const Text(
                      'Output',
                      style: TextStyle(
                        color: _text,
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                      ),
                    ),
                    const Spacer(),
                    Icon(
                      _expanded ? Icons.expand_less : Icons.expand_more,
                      color: _dim,
                      size: 20,
                    ),
                  ],
                ),
              ),

              if (_expanded) ...[
                const SizedBox(height: 8),

                // Problems first
                if (sim.errors.isNotEmpty)
                  for (final e in sim.errors)
                    Text(
                      e,
                      style: const TextStyle(
                        color: Color(0xFFFFB454),
                        fontSize: 12,
                      ),
                    ),
                if (sim.engineError != null)
                  Text(
                    sim.engineError!,
                    style: const TextStyle(
                      color: Color(0xFFFF6B6B),
                      fontSize: 12,
                    ),
                  ),

                if (sim.errors.isEmpty && snap == null)
                  const Text(
                    'Press Run to start the simulation.',
                    style: TextStyle(color: _dim, fontSize: 12),
                  ),

                if (snap != null) ...[
                  // Scope
                  if (monitorNodeIds.isNotEmpty) ...[
                    Row(
                      children: [
                        const Text(
                          'Scope  ',
                          style: TextStyle(color: _dim, fontSize: 12),
                        ),
                        DropdownButton<int>(
                          value: selectedScopeNode,
                          dropdownColor: const Color(0xFF1A1F29),
                          isDense: true,
                          underline: const SizedBox.shrink(),
                          style: const TextStyle(
                            color: _phosphor,
                            fontSize: 12,
                          ),
                          items: [
                            for (var i = 0; i < monitorNodeIds.length; i++)
                              DropdownMenuItem(
                                value: monitorNodeIds[i],
                                child: Text('N${i + 1}'),
                              ),
                          ],
                          onChanged: (node) {
                            if (node != null) setState(() => _scopeNode = node);
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    SizedBox(
                      height: 90,
                      width: double.infinity,
                      child: CustomPaint(
                        painter: _ScopePainter(
                          sim.scope[selectedScopeNode] ?? const [],
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],

                  // Logical node voltages: wire endpoints are grouped so the
                  // monitor does not expose the solver's internal wire nodes.
                  const Text(
                    'Node voltages',
                    style: TextStyle(color: _dim, fontSize: 11),
                  ),
                  if (monitorNodeIds.isEmpty)
                    const Text(
                      'No measurable nodes.',
                      style: TextStyle(color: _dim, fontSize: 12),
                    ),
                  for (var i = 0; i < monitorNodeIds.length; i++)
                    Text(
                      'N${i + 1}  ${_fmt(sim.voltageAtNodeId(monitorNodeIds[i]) ?? 0.0, 'V')}',
                      style: const TextStyle(
                        color: _text,
                        fontSize: 12,
                        fontFamily: 'monospace',
                      ),
                    ),
                  const SizedBox(height: 6),

                  // Internal wire branches stay available to the canvas and
                  // selected-wire panel, but are hidden from this component list.
                  const Text(
                    'Currents',
                    style: TextStyle(color: _dim, fontSize: 11),
                  ),
                  for (final e in snap.componentCurrents.entries)
                    if (!e.key.startsWith('__WIRE_'))
                      Text(
                        '${e.key}  ${_fmt(e.value, 'A')}',
                        style: const TextStyle(
                          color: _text,
                          fontSize: 12,
                          fontFamily: 'monospace',
                        ),
                      ),
                ],
              ],
            ],
          ),
        );
      },
    );
  }
}

class _ScopePainter extends CustomPainter {
  _ScopePainter(this.samples);
  final List<double> samples;

  @override
  void paint(Canvas canvas, Size size) {
    final bg = Paint()..color = const Color(0xFF0B0E13);
    canvas.drawRRect(
      RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(6)),
      bg,
    );
    if (samples.length < 2) return;

    var lo = samples.reduce((a, b) => a < b ? a : b);
    var hi = samples.reduce((a, b) => a > b ? a : b);
    if ((hi - lo).abs() < 1e-9) {
      lo -= 0.5;
      hi += 0.5; // flat line: give it some headroom
    }
    final pad = (hi - lo) * 0.1;
    lo -= pad;
    hi += pad;

    double y(double v) => size.height - (v - lo) / (hi - lo) * size.height;

    // zero line
    if (lo < 0 && hi > 0) {
      canvas.drawLine(
        Offset(0, y(0)),
        Offset(size.width, y(0)),
        Paint()
          ..color = const Color(0xFF3A4658)
          ..strokeWidth = 1,
      );
    }

    final path = Path();
    for (var i = 0; i < samples.length; i++) {
      final x = i / (samples.length - 1) * size.width;
      i == 0 ? path.moveTo(x, y(samples[i])) : path.lineTo(x, y(samples[i]));
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = const Color(0xFF46F0A0)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
  }

  @override
  bool shouldRepaint(covariant _ScopePainter old) => true;
}
