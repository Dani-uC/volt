import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../voltSim/circuit_model.dart';
import 'custom_ic.dart' show kIcTypePrefix;

/// Draws a custom IC as a package: a box with its name and a label next to
/// every pin. Text is turned back against the part's rotation so it stays
/// readable.
void paintIcSymbol({
  required Canvas canvas,
  required Size size,
  required ComponentDef def,
  required Color stroke,
  required double strokeWidth,
  required int rotationQuarterTurns,
}) {
  final s = math.min(size.width / def.size.width, size.height / def.size.height);
  final ox = (size.width - def.size.width * s) / 2;
  final oy = (size.height - def.size.height * s) / 2;
  Offset p(double x, double y) => Offset(ox + x * s, oy + y * s);

  final line = Paint()
    ..color = stroke
    ..style = PaintingStyle.stroke
    ..strokeWidth = strokeWidth
    ..strokeJoin = StrokeJoin.round;
  final body = RRect.fromRectAndRadius(
    Rect.fromPoints(p(0.0, 0.0), p(def.size.width, def.size.height)),
    Radius.circular(s * 0.3),
  );
  canvas.drawRRect(body, Paint()..color = stroke.withValues(alpha: 0.08));
  canvas.drawRRect(body, line);

  final turns = rotationQuarterTurns % 4;

  void text(String t, Offset center, double cells,
      {bool bold = false, double maxWidth = double.infinity, Alignment? at}) {
    final tp = TextPainter(
      text: TextSpan(
        text: t,
        style: TextStyle(
          color: stroke,
          fontSize: math.max(6.0, cells * s),
          fontWeight: bold ? FontWeight.w800 : FontWeight.w500,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: maxWidth);
    canvas.save();
    canvas.translate(center.dx, center.dy);
    var a = at ?? Alignment.center;
    if (turns == 2) {
      // Upside-down part: turn the text back up, mirroring where it hangs.
      canvas.rotate(math.pi);
      a = Alignment(-a.x, -a.y);
    }
    // Quarter turns: the text turns with the body (reads along the chip).
    canvas.translate(
      -tp.width * (a.x + 1) / 2,
      -tp.height * (a.y + 1) / 2,
    );
    tp.paint(canvas, Offset.zero);
    canvas.restore();
  }

  final name = def.type.substring(kIcTypePrefix.length);
  text(name, p(def.size.width / 2, 0.9), 0.85,
      bold: true, maxWidth: (def.size.width - 1) * s);

  final n = def.pins.length;
  for (var i = 0; i < n; i++) {
    final pin = def.pins[i];
    final onLeft = pin.dx <= 0.01;
    final label = i < def.pinNames.length ? def.pinNames[i] : '${i + 1}';
    text(
      label,
      p(onLeft ? pin.dx + 0.35 : pin.dx - 0.35, pin.dy),
      0.7,
      maxWidth: (def.size.width / 2 - 0.5) * s,
      at: onLeft ? Alignment.centerLeft : Alignment.centerRight,
    );
  }
}

/// The "IC pin" marker: a small flag whose name is the part's label.
void paintIcPort({
  required Canvas canvas,
  required Size size,
  required ComponentDef def,
  required Color stroke,
  required double strokeWidth,
}) {
  final s = math.min(size.width / def.size.width, size.height / def.size.height);
  final c = Offset(size.width / 2, size.height / 2);
  final line = Paint()
    ..color = stroke
    ..style = PaintingStyle.stroke
    ..strokeWidth = strokeWidth;
  canvas.drawCircle(c, s * 0.55, line);
  canvas.drawCircle(c, s * 0.18, Paint()..color = stroke);
  canvas.drawLine(c.translate(-s * 0.55, 0), c.translate(-s * 0.95, 0), line);
  canvas.drawLine(c.translate(s * 0.55, 0), c.translate(s * 0.95, 0), line);
}
