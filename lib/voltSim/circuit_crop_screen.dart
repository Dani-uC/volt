import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

/// Free-form crop for a picture of the canvas: drag the corners (or the
/// whole frame) around the part of the circuit to share. Pops the cropped
/// PNG bytes, or null when cancelled.
class CircuitCropScreen extends StatefulWidget {
  const CircuitCropScreen({super.key, required this.png});

  final Uint8List png;

  @override
  State<CircuitCropScreen> createState() => _CircuitCropScreenState();
}

enum _Handle { tl, tr, bl, br, move }

class _CircuitCropScreenState extends State<CircuitCropScreen> {
  ui.Image? _image;
  String? _error;
  bool _saving = false;

  /// Crop rectangle in fractions (0..1) of the picture.
  Rect _crop = const Rect.fromLTRB(0.05, 0.05, 0.95, 0.95);
  _Handle? _drag;

  static const double _minFrac = 0.08;
  static const double _touch = 36;

  @override
  void initState() {
    super.initState();
    _decode();
  }

  Future<void> _decode() async {
    try {
      final codec = await ui.instantiateImageCodec(widget.png);
      final frame = await codec.getNextFrame();
      if (mounted) setState(() => _image = frame.image);
    } catch (_) {
      if (mounted) setState(() => _error = "Couldn't read the canvas picture.");
    }
  }

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }

  /// Where the picture sits inside [box] (BoxFit.contain).
  Rect _fitted(Size box) {
    final im = _image!;
    final scale = (box.width / im.width) < (box.height / im.height)
        ? box.width / im.width
        : box.height / im.height;
    final w = im.width * scale, h = im.height * scale;
    return Rect.fromLTWH((box.width - w) / 2, (box.height - h) / 2, w, h);
  }

  Rect _toScreen(Rect pic) => Rect.fromLTRB(
        pic.left + _crop.left * pic.width,
        pic.top + _crop.top * pic.height,
        pic.left + _crop.right * pic.width,
        pic.top + _crop.bottom * pic.height,
      );

  void _start(Offset p, Rect pic) {
    final r = _toScreen(pic);
    bool near(Offset c) => (p - c).distance <= _touch;
    if (near(r.topLeft)) {
      _drag = _Handle.tl;
    } else if (near(r.topRight)) {
      _drag = _Handle.tr;
    } else if (near(r.bottomLeft)) {
      _drag = _Handle.bl;
    } else if (near(r.bottomRight)) {
      _drag = _Handle.br;
    } else if (r.contains(p)) {
      _drag = _Handle.move;
    } else {
      _drag = null;
    }
  }

  void _update(Offset delta, Rect pic) {
    final h = _drag;
    if (h == null) return;
    final dx = delta.dx / pic.width, dy = delta.dy / pic.height;
    var c = _crop;
    switch (h) {
      case _Handle.move:
        final nx = (c.left + dx).clamp(0.0, 1.0 - c.width);
        final ny = (c.top + dy).clamp(0.0, 1.0 - c.height);
        c = Rect.fromLTWH(nx, ny, c.width, c.height);
      case _Handle.tl:
        c = Rect.fromLTRB(
          (c.left + dx).clamp(0.0, c.right - _minFrac),
          (c.top + dy).clamp(0.0, c.bottom - _minFrac),
          c.right,
          c.bottom,
        );
      case _Handle.tr:
        c = Rect.fromLTRB(
          c.left,
          (c.top + dy).clamp(0.0, c.bottom - _minFrac),
          (c.right + dx).clamp(c.left + _minFrac, 1.0),
          c.bottom,
        );
      case _Handle.bl:
        c = Rect.fromLTRB(
          (c.left + dx).clamp(0.0, c.right - _minFrac),
          c.top,
          c.right,
          (c.bottom + dy).clamp(c.top + _minFrac, 1.0),
        );
      case _Handle.br:
        c = Rect.fromLTRB(
          c.left,
          c.top,
          (c.right + dx).clamp(c.left + _minFrac, 1.0),
          (c.bottom + dy).clamp(c.top + _minFrac, 1.0),
        );
    }
    setState(() => _crop = c);
  }

  Future<void> _done() async {
    final im = _image;
    if (im == null || _saving) return;
    setState(() => _saving = true);
    try {
      final src = Rect.fromLTRB(
        (_crop.left * im.width).roundToDouble(),
        (_crop.top * im.height).roundToDouble(),
        (_crop.right * im.width).roundToDouble(),
        (_crop.bottom * im.height).roundToDouble(),
      );
      final rec = ui.PictureRecorder();
      Canvas(rec).drawImageRect(
        im,
        src,
        Rect.fromLTWH(0, 0, src.width, src.height),
        Paint()..filterQuality = FilterQuality.high,
      );
      final out = await rec
          .endRecording()
          .toImage(src.width.toInt(), src.height.toInt());
      final data = await out.toByteData(format: ui.ImageByteFormat.png);
      out.dispose();
      if (!mounted) return;
      Navigator.of(context).pop(data?.buffer.asUint8List());
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = "Couldn't crop the picture.";
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: const Text('Crop your circuit'),
        actions: [
          TextButton(
            onPressed: () => setState(
                () => _crop = const Rect.fromLTRB(0, 0, 1, 1)),
            child: const Text('Full'),
          ),
          TextButton(
            onPressed: _image == null || _saving ? null : _done,
            child: _saving
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('DONE',
                    style: TextStyle(fontWeight: FontWeight.w800)),
          ),
        ],
      ),
      body: _error != null
          ? Center(
              child: Text(_error!,
                  style: const TextStyle(color: Colors.white70)))
          : _image == null
              ? const Center(child: CircularProgressIndicator())
              : Padding(
                  padding: const EdgeInsets.all(20),
                  child: LayoutBuilder(builder: (context, box) {
                    final pic = _fitted(box.biggest);
                    return GestureDetector(
                      onPanStart: (d) => _start(d.localPosition, pic),
                      onPanUpdate: (d) => _update(d.delta, pic),
                      onPanEnd: (_) => _drag = null,
                      child: CustomPaint(
                        size: box.biggest,
                        painter: _CropPainter(
                          image: _image!,
                          pic: pic,
                          crop: _toScreen(pic),
                        ),
                      ),
                    );
                  }),
                ),
      bottomNavigationBar: const SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(20, 8, 20, 12),
          child: Text(
            'Drag the corners around the part of the circuit you want to share.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white70, fontSize: 13),
          ),
        ),
      ),
    );
  }
}

class _CropPainter extends CustomPainter {
  _CropPainter({required this.image, required this.pic, required this.crop});

  final ui.Image image;
  final Rect pic;
  final Rect crop;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawImageRect(
      image,
      Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      pic,
      Paint()..filterQuality = FilterQuality.medium,
    );
    // Dim everything outside the crop.
    final shade = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(pic)
      ..addRect(crop);
    canvas.drawPath(shade, Paint()..color = Colors.black.withValues(alpha: 0.6));
    canvas.drawRect(
      crop,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
    // Corner handles.
    final handle = Paint()
      ..color = const Color(0xFF35D6B0)
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;
    const l = 18.0;
    for (final (c, sx, sy) in [
      (crop.topLeft, 1.0, 1.0),
      (crop.topRight, -1.0, 1.0),
      (crop.bottomLeft, 1.0, -1.0),
      (crop.bottomRight, -1.0, -1.0),
    ]) {
      canvas.drawLine(c, c.translate(l * sx, 0), handle);
      canvas.drawLine(c, c.translate(0, l * sy), handle);
    }
  }

  @override
  bool shouldRepaint(covariant _CropPainter old) =>
      old.crop != crop || old.pic != pic || old.image != image;
}
