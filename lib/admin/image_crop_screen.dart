import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';

import '../community/image_tools.dart' show sniffMime;
import '../lessons/lesson_image.dart' show kLessonImageAspect;
import '../theme/app_theme.dart';

/// Small image editor for lesson pictures. The frame has exactly the shape of
/// the lesson's picture window ([kLessonImageAspect]); the author drags and
/// pinches the photo underneath it and taps DONE. Pops the cropped JPEG bytes
/// (or null when cancelled).
class ImageCropScreen extends StatefulWidget {
  const ImageCropScreen({
    super.key,
    required this.bytes,
    this.aspect = kLessonImageAspect,
  });

  final Uint8List bytes;

  /// Shape of the crop frame (width / height): the lesson's picture window.
  final double aspect;

  @override
  State<ImageCropScreen> createState() => _ImageCropScreenState();
}

class _Norm {
  final Uint8List bytes;
  final int w;
  final int h;
  const _Norm(this.bytes, this.w, this.h);
}

/// Decodes, applies the EXIF rotation, flattens transparency and caps the size
/// so what is shown on screen and what is cropped are the same pixels.
_Norm _normalize(Uint8List input) {
  final mime = sniffMime(input);
  if (mime == null || mime == 'application/pdf') {
    throw const FormatException('Only JPEG, PNG or WebP images are allowed.');
  }
  var im = img.decodeImage(input);
  if (im == null) throw const FormatException('Could not read this image.');
  im = img.bakeOrientation(im);
  const maxSide = 2400;
  if (im.width > maxSide || im.height > maxSide) {
    im = im.width >= im.height
        ? img.copyResize(im, width: maxSide)
        : img.copyResize(im, height: maxSide);
  }
  if (im.hasAlpha) {
    final bg = img.Image(width: im.width, height: im.height);
    img.fill(bg, color: img.ColorRgb8(255, 255, 255));
    img.compositeImage(bg, im);
    im = bg;
  }
  return _Norm(
    Uint8List.fromList(img.encodeJpg(im, quality: 95)),
    im.width,
    im.height,
  );
}

class _CropArgs {
  final Uint8List bytes;
  final int x, y, w, h;
  const _CropArgs(this.bytes, this.x, this.y, this.w, this.h);
}

Uint8List _crop(_CropArgs a) {
  final im = img.decodeJpg(a.bytes);
  if (im == null) throw const FormatException('Could not read this image.');
  final out = img.copyCrop(im, x: a.x, y: a.y, width: a.w, height: a.h);
  return Uint8List.fromList(img.encodeJpg(out, quality: 92));
}

class _ImageCropScreenState extends State<ImageCropScreen> {
  final _controller = TransformationController();
  _Norm? _img;
  String? _error;
  bool _saving = false;
  bool _placed = false;

  // Set by the layout pass; used to turn the on-screen frame into pixels.
  Size _frame = Size.zero;
  Size _child = Size.zero;

  @override
  void initState() {
    super.initState();
    compute(_normalize, widget.bytes).then((n) {
      if (mounted) setState(() => _img = n);
    }).catchError((Object e) {
      if (mounted) {
        setState(() => _error = e is FormatException ? e.message : '$e');
      }
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _done() async {
    final n = _img;
    if (n == null || _saving || _child.isEmpty) return;
    setState(() => _saving = true);
    try {
      final inv = Matrix4.inverted(_controller.value);
      final tl = MatrixUtils.transformPoint(inv, Offset.zero);
      final br = MatrixUtils.transformPoint(
        inv,
        Offset(_frame.width, _frame.height),
      );
      final k = n.w / _child.width;
      final x = (tl.dx * k).round().clamp(0, n.w - 1);
      final y = (tl.dy * k).round().clamp(0, n.h - 1);
      final w = ((br.dx - tl.dx) * k).round().clamp(1, n.w - x);
      final h = ((br.dy - tl.dy) * k).round().clamp(1, n.h - y);
      final out = await compute(_crop, _CropArgs(n.bytes, x, y, w, h));
      if (mounted) Navigator.of(context).pop(out);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = "Couldn't crop this picture.";
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final n = _img;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: const Text('Crop picture'),
        leading: IconButton(
          icon: const Icon(Icons.close_rounded),
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
        ),
      ),
      body: SafeArea(
        child: _error != null && n == null
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    _error!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white70),
                  ),
                ),
              )
            : n == null
            ? const Center(child: CircularProgressIndicator())
            : Column(
                children: [
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, c) {
                        var fw = c.maxWidth - 32;
                        var fh = fw / widget.aspect;
                        if (fh > c.maxHeight - 16) {
                          fh = c.maxHeight - 16;
                          fw = fh * widget.aspect;
                        }
                        // "Cover" size: the photo always fills the frame.
                        final s0 = (fw / n.w) > (fh / n.h)
                            ? fw / n.w
                            : fh / n.h;
                        final cw = n.w * s0;
                        final ch = n.h * s0;
                        _frame = Size(fw, fh);
                        _child = Size(cw, ch);
                        if (!_placed) {
                          _placed = true;
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            if (!mounted) return;
                            _controller.value = Matrix4.identity()
                              ..setEntry(0, 3, (fw - cw) / 2)
                              ..setEntry(1, 3, (fh - ch) / 2);
                          });
                        }
                        return Center(
                          child: SizedBox(
                            width: fw,
                            height: fh,
                            child: ClipRect(
                              child: InteractiveViewer(
                                transformationController: _controller,
                                constrained: false,
                                minScale: 1,
                                maxScale: 6,
                                boundaryMargin: EdgeInsets.zero,
                                child: SizedBox(
                                  width: cw,
                                  height: ch,
                                  child: Image.memory(
                                    n.bytes,
                                    fit: BoxFit.fill,
                                    gaplessPlayback: true,
                                    filterQuality: FilterQuality.medium,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  const Padding(
                    padding: EdgeInsets.fromLTRB(24, 4, 24, 8),
                    child: Text(
                      'Drag to move and pinch to zoom. The frame is exactly '
                      'what learners will see.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.white70, fontSize: 13),
                    ),
                  ),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Text(
                        _error!,
                        style: const TextStyle(color: AppColors.amber),
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                    child: Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: _saving
                                ? null
                                : () => Navigator.of(context).pop(),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.white,
                              minimumSize: const Size.fromHeight(48),
                            ),
                            child: const Text('CANCEL'),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: FilledButton(
                            onPressed: _saving ? null : _done,
                            style: FilledButton.styleFrom(
                              backgroundColor: AppColors.accent,
                              foregroundColor: AppColors.background,
                              minimumSize: const Size.fromHeight(48),
                            ),
                            child: _saving
                                ? const SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2.5,
                                    ),
                                  )
                                : const Text('DONE'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}
