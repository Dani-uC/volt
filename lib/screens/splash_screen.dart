import 'package:material_ui/material_ui.dart';
import '../theme/app_theme.dart';
import '../widgets/volt_wordmark.dart';

/// Opening animation: the V of the logo appears enlarged, settles to size
/// while "OLT" slides out to spell VOLT, then a shimmer sweeps across it.
class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key, required this.onDone});
  final VoidCallback onDone;

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 3400),
  );

  @override
  void initState() {
    super.initState();
    _c.forward().whenComplete(() {
      if (mounted) widget.onDone();
    });
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  static double _span(double t, double a, double b, Curve curve) =>
      curve.transform(((t - a) / (b - a)).clamp(0.0, 1.0));

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: Center(
        child: AnimatedBuilder(
          animation: _c,
          builder: (context, _) {
            final t = _c.value;
            // 0 - 0.2   V fades/grows in, big
            // 0.2 - 0.4 hold
            // 0.4 - 0.7 V shrinks to size while OLT reveals
            // 0.72 - 1  shimmer sweeps over the finished word
            final appear = _span(t, 0.0, 0.2, Curves.easeOut);
            final settle = _span(t, 0.4, 0.7, Curves.easeInOutCubic);
            final sweep = t < 0.72 ? null : _span(t, 0.72, 1.0, Curves.easeInOut);
            return Opacity(
              opacity: appear,
              child: Transform.scale(
                scale: 0.85 + 0.15 * appear,
                child: VoltWordmark(
                  height: 56,
                  markScale: 1.0 + 2.2 * (1 - settle),
                  textReveal: settle,
                  shimmer: sweep,
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
