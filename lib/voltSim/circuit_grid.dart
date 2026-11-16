import 'package:material_ui/material_ui.dart';


class CircuitGrid extends CustomPainter {
  final double gridSize;
  final bool gridType;

  CircuitGrid({
    this.gridSize = 20.0,
    this.gridType = true,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0x09FFFFFF)
      ..strokeWidth = 1.0;

    if (gridType == true) {
      _drawGrid(canvas, size, paint);
    } else {
      _drawDots(canvas, size, paint);
    }
  }

  void _drawGrid(
    Canvas canvas,
    Size size,
    Paint paint,
  ) {
    for (double x = 0; x <= size.width; x += gridSize) {
      canvas.drawLine(
        Offset(x, 0),
        Offset(x, size.height),
        paint,
      );
    }

    for (double y = 0; y <= size.height; y += gridSize) {
      canvas.drawLine(
        Offset(0, y),
        Offset(size.width, y),
        paint,
      );
    }
  }

  void _drawDots(
    Canvas canvas,
    Size size,
    Paint paint,
  ) {
    for (double x = 0; x <= size.width; x += gridSize) {
      for (double y = 0; y <= size.height; y += gridSize) {
        canvas.drawCircle(
          Offset(x, y),
          1.2,
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant CircuitGrid oldDelegate) {
    return oldDelegate.gridSize != gridSize ||
        oldDelegate.gridType != gridType;
  }
}