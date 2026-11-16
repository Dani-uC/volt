import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import '../theme/app_theme.dart';

enum NodeState { done, current, locked }

class _LessonNode {
  final String title;
  final IconData icon;
  final NodeState state;
  final String symbol;
  const _LessonNode(this.title, this.icon, this.state, this.symbol);
}

const _nodes = [
  _LessonNode('Voltage & Current', Icons.bolt_rounded, NodeState.done, 'V'),
  _LessonNode("Ohm's Law", Icons.functions_rounded, NodeState.done, 'Ω'),
  _LessonNode('Series Circuits', Icons.timeline_rounded, NodeState.done, 'R'),
  _LessonNode('Parallel Circuits', Icons.account_tree_rounded, NodeState.current, '∥'),
  _LessonNode('Capacitors', Icons.battery_charging_full_rounded, NodeState.locked, 'C'),
  _LessonNode('Diodes & Rectifiers', Icons.change_history_rounded, NodeState.locked, 'D'),
  _LessonNode('Logic Gates', Icons.memory_rounded, NodeState.locked, '∧'),
];

const double _nodeSize = 72;
const double _rowHeight = 112;

class PathScreen extends StatelessWidget {
  const PathScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return CustomScrollView(
      slivers: [
        SliverAppBar(
          pinned: true,
          title: const Text('Learning path'),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: 16),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                decoration: BoxDecoration(
                  color: AppColors.surfaceElevated,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: AppColors.border),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.local_fire_department_rounded,
                        size: 16, color: AppColors.amber),
                    SizedBox(width: 5),
                    Text('12 day streak',
                        style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12)),
                  ],
                ),
              ),
            ),
          ],
        ),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 6, 20, 20),
            child: _ProgressCard(),
          ),
        ),
        SliverToBoxAdapter(child: _ZigzagPath(nodes: _nodes)),
        const SliverToBoxAdapter(child: SizedBox(height: 28)),
      ],
    );
  }
}

class _ProgressCard extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: panelDecoration(
        color: AppColors.surfaceElevated,
        radius: 22,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 46,
                height: 46,
                decoration: const BoxDecoration(
                  color: AppColors.accentTint,
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.bolt_rounded,
                    color: AppColors.accent, size: 24),
              ),
              const SizedBox(width: 13),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('DC Fundamentals',
                        style: TextStyle(
                            fontWeight: FontWeight.w800, fontSize: 16)),
                    SizedBox(height: 3),
                    Text('4 of 7 lessons complete',
                        style: TextStyle(
                            color: AppColors.textSecondary, fontSize: 12)),
                  ],
                ),
              ),
              const Text('57%',
                  style: TextStyle(
                      color: AppColors.accent,
                      fontWeight: FontWeight.w800,
                      fontSize: 14)),
            ],
          ),
          const SizedBox(height: 15),
          ClipRRect(
            borderRadius: BorderRadius.circular(99),
            child: const LinearProgressIndicator(
              value: 4 / 7,
              minHeight: 7,
              backgroundColor: AppColors.border,
              valueColor: AlwaysStoppedAnimation(AppColors.accent),
            ),
          ),
        ],
      ),
    );
  }
}

class _ZigzagPath extends StatelessWidget {
  final List<_LessonNode> nodes;
  const _ZigzagPath({required this.nodes});

  Offset _pointFor(int i, double width) {
    final amplitude = width * 0.24;
    final center = width / 2;
    final wave = math.sin(i * math.pi / 2);
    return Offset(
      center + wave * amplitude,
      _rowHeight * i + _rowHeight / 2,
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final height = _rowHeight * nodes.length;
        final points = [
          for (int i = 0; i < nodes.length; i++) _pointFor(i, width),
        ];

        return SizedBox(
          width: width,
          height: height,
          child: Stack(
            children: [
              Positioned.fill(
                child: _AnimatedPath(points: points),
              ),
              for (int i = 0; i < nodes.length; i++)
                Positioned(
                  left: points[i].dx - _nodeSize / 2,
                  top: points[i].dy - _nodeSize / 2,
                  child: _PathNode(node: nodes[i]),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _DashedPathPainter extends CustomPainter {
  final List<Offset> points;
  final double progress;

  _DashedPathPainter(this.points, this.progress);

  @override
  void paint(Canvas canvas, Size size) {
    if (points.length < 2) return;

    final base = Paint()
      ..color = AppColors.border.withValues(alpha: 0.72)
      ..strokeWidth = 5
      ..strokeCap = StrokeCap.round;

    final completed = Paint()
      ..color = AppColors.accent.withValues(alpha: 0.50)
      ..strokeWidth = 5
      ..strokeCap = StrokeCap.round;

    final flow = Paint()
      ..color = AppColors.accent
      ..strokeWidth = 5
      ..strokeCap = StrokeCap.round;

    for (int i = 0; i < points.length - 1; i++) {
      final a = points[i];
      final b = points[i + 1];

      _drawDashedLine(canvas, a, b, base);

      // Three completed connections lead to the current lesson.
      if (i < 3) {
        _drawDashedLine(canvas, a, b, completed);

        // A moving luminous segment travels along the dotted route.
        final local = (progress + i * 0.21) % 1.0;
        _drawFlow(canvas, a, b, local, flow);
      }
    }
  }

  void _drawDashedLine(Canvas canvas, Offset a, Offset b, Paint paint) {
    const dash = 10.0;
    const gap = 10.0;
    final vector = b - a;
    final total = vector.distance;
    if (total == 0) return;

    final direction = vector / total;
    double distance = 0;

    while (distance < total) {
      final start = a + direction * distance;
      final end = a + direction * math.min(distance + dash, total);
      canvas.drawLine(start, end, paint);
      distance += dash + gap;
    }
  }

  void _drawFlow(
    Canvas canvas,
    Offset a,
    Offset b,
    double t,
    Paint paint,
  ) {
    final vector = b - a;
    final total = vector.distance;
    if (total == 0) return;

    final direction = vector / total;
    const length = 30.0;

    final center = total * t;
    final startDistance = math.max(0.0, center - length / 2);
    final endDistance = math.min(total, center + length / 2);

    canvas.drawLine(
      a + direction * startDistance,
      a + direction * endDistance,
      paint,
    );

    final dot = a + direction * center;
    canvas.drawCircle(dot, 3.2, paint);
  }

  @override
  bool shouldRepaint(covariant _DashedPathPainter oldDelegate) {
    return oldDelegate.progress != progress || oldDelegate.points != points;
  }
}

class _AnimatedPath extends StatefulWidget {
  final List<Offset> points;
  const _AnimatedPath({required this.points});

  @override
  State<_AnimatedPath> createState() => _AnimatedPathState();
}

class _AnimatedPathState extends State<_AnimatedPath>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        return CustomPaint(
          painter: _DashedPathPainter(widget.points, _controller.value),
        );
      },
    );
  }
}

class _PathNode extends StatelessWidget {
  final _LessonNode node;
  const _PathNode({required this.node});

  Color get _color {
    switch (node.state) {
      case NodeState.done: return AppColors.accent;
      case NodeState.current: return AppColors.amber;
      case NodeState.locked: return AppColors.textMuted;
    }
  }

  @override
  Widget build(BuildContext context) {
    final color = _color;
    final locked = node.state == NodeState.locked;
    final current = node.state == NodeState.current;
    final done = node.state == NodeState.done;
    return Semantics(
      label: '${node.title}, ${locked ? "locked" : current ? "current lesson" : "completed"}',
      button: !locked,
      child: Column(children: [
        AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          width: _nodeSize, height: _nodeSize,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: locked ? AppColors.surface : AppColors.background,
            border: Border.all(color: locked ? AppColors.border : color, width: current ? 4 : 3),
            boxShadow: [
              if (done) BoxShadow(color: color.withValues(alpha: 0.18), blurRadius: 18, spreadRadius: 2),
              if (current) BoxShadow(color: color.withValues(alpha: 0.30), blurRadius: 28, spreadRadius: 3),
            ],
          ),
          child: Stack(alignment: Alignment.center, children: [
            if (!locked) Container(
              width: 54, height: 54,
              decoration: BoxDecoration(shape: BoxShape.circle, color: color.withValues(alpha: 0.12)),
            ),
            if (locked) const Icon(Icons.lock_rounded, color: AppColors.textMuted, size: 25)
            else Column(mainAxisSize: MainAxisSize.min, children: [
              Text(node.symbol, style: TextStyle(color: color, fontSize: 21, height: 1, fontWeight: FontWeight.w900, fontFamily: 'serif')),
              const SizedBox(height: 3),
              Icon(node.icon, color: color, size: 15),
            ]),
            if (done) Positioned(
              right: 1, top: 1,
              child: Container(
                width: 20, height: 20,
                decoration: BoxDecoration(color: AppColors.accent, shape: BoxShape.circle, border: Border.all(color: AppColors.background, width: 3)),
                child: const Icon(Icons.check_rounded, color: AppColors.background, size: 12),
              ),
            ),
          ]),
        ),
        const SizedBox(height: 9),
        SizedBox(width: 112, child: Text(node.title, textAlign: TextAlign.center, maxLines: 2,
          style: TextStyle(fontSize: 12, height: 1.2, fontWeight: current ? FontWeight.w800 : FontWeight.w600,
            color: locked ? AppColors.textMuted : AppColors.textPrimary))),
      ]),
    );
  }
}
