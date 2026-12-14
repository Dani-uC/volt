import 'package:material_ui/material_ui.dart';

/// The Volt logo mark (the V with the pulse line) followed by "OLT", so the
/// two read as the word VOLT.
class VoltWordmark extends StatelessWidget {
  const VoltWordmark({
    super.key,
    this.height = 40,
    this.textReveal = 1.0,
    this.markScale = 1.0,
    this.shimmer,
  });

  /// Height of the V mark in logical pixels.
  final double height;

  /// 0 = only the V, 1 = the full word. In between "OLT" is revealed from the
  /// left while the V slides over to make room.
  final double textReveal;

  /// Extra scale on the V alone (the splash starts it enlarged).
  final double markScale;

  /// 0..1 position of the light sweep across the logo, or null for none.
  final double? shimmer;

  static const assetPath = 'assets/images/volt_mark.png';

  @override
  Widget build(BuildContext context) {
    final fontSize = height * 1.18;
    Widget word = Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Transform.scale(
          scale: markScale,
          child: Image.asset(
            assetPath,
            height: height,
            filterQuality: FilterQuality.high,
          ),
        ),
        ClipRect(
          child: Align(
            alignment: Alignment.centerLeft,
            widthFactor: textReveal.clamp(0.0, 1.0),
            child: Opacity(
              opacity: textReveal.clamp(0.0, 1.0),
              child: Padding(
                padding: EdgeInsets.only(left: height * 0.08),
                child: Text(
                  'OLT',
                  style: TextStyle(
                    color: const Color(0xFFEAF2FB),
                    fontSize: fontSize,
                    height: 1.0,
                    fontWeight: FontWeight.w800,
                    letterSpacing: height * 0.06,
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
    final s = shimmer;
    if (s != null) {
      word = ShaderMask(
        blendMode: BlendMode.srcATop,
        shaderCallback: (bounds) => LinearGradient(
          colors: const [
            Color(0x00FFFFFF),
            Color(0xB3FFFFFF),
            Color(0x00FFFFFF),
          ],
          stops: const [0.0, 0.5, 1.0],
          transform: _SlideTransform(s),
        ).createShader(bounds),
        child: word,
      );
    }
    return word;
  }
}

/// Moves a gradient band across its bounds: 0 = fully left of them, 1 = fully
/// right of them.
class _SlideTransform extends GradientTransform {
  const _SlideTransform(this.t);
  final double t;

  @override
  Matrix4? transform(Rect bounds, {TextDirection? textDirection}) {
    final dx = bounds.width * (t * 2 - 1);
    return Matrix4.translationValues(dx, 0, 0);
  }
}
