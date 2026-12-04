import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:material_ui/material_ui.dart';

/// Gives widgets inside a VoltSim screen (the settings drawer's "Share to
/// community") access to the canvas so they can take a picture of it.
/// One scope per screen, so two VoltSim screens on the
/// stack never share a GlobalKey.
class CanvasCaptureScope extends InheritedWidget {
  const CanvasCaptureScope({
    super.key,
    required this.boundaryKey,
    required this.closeDrawers,
    required super.child,
  });

  /// Key of the RepaintBoundary wrapped around the circuit canvas.
  final GlobalKey boundaryKey;

  /// Slides the parts/settings drawers away before the picture is taken.
  final VoidCallback closeDrawers;

  static CanvasCaptureScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<CanvasCaptureScope>();

  @override
  bool updateShouldNotify(CanvasCaptureScope old) =>
      old.boundaryKey != boundaryKey;
}

RenderRepaintBoundary? _boundary(GlobalKey key) {
  final ro = key.currentContext?.findRenderObject();
  return ro is RenderRepaintBoundary ? ro : null;
}

/// A sharp PNG of the canvas as it is on screen now.
Future<Uint8List?> captureCanvasPng(GlobalKey key, {double? pixelRatio}) async {
  final b = _boundary(key);
  if (b == null || !b.hasSize) return null;
  final ratio = pixelRatio ??
      WidgetsBinding.instance.platformDispatcher.views.first.devicePixelRatio;
  final image = await b.toImage(pixelRatio: ratio);
  try {
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    return data?.buffer.asUint8List();
  } finally {
    image.dispose();
  }
}
