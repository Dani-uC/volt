import 'dart:typed_data';

import 'package:flutter/painting.dart' show decodeImageFromList;
import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';
import 'community_constants.dart';
import 'community_models.dart';

/// Lets the author choose which part of a picture the feed card shows.
///
/// The picture itself is never cut: this screen only returns a [PostCrop]
/// rectangle. The frame has exactly the shape of the card's picture window
/// ([kPostImageAspect]); drag and pinch the photo underneath it. Pops the
/// crop, or null when cancelled.
class PostImageCropScreen extends StatefulWidget {
  const PostImageCropScreen({super.key, required this.bytes, this.initial});

  final Uint8List bytes;

  /// The crop chosen earlier, so editing starts where the author left off.
  final PostCrop? initial;

  @override
  State<PostImageCropScreen> createState() => _PostImageCropScreenState();
}

class _PostImageCropScreenState extends State<PostImageCropScreen> {
  final _controller = TransformationController();
  int _w = 0;
  int _h = 0;
  String? _error;
  bool _placed = false;
  Size _frame = Size.zero;
  Size _child = Size.zero;

  @override
  void initState() {
    super.initState();
    _decode();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _decode() async {
    try {
      final im = await decodeImageFromList(widget.bytes);
      final w = im.width;
      final h = im.height;
      im.dispose();
      if (mounted) setState(() {
        _w = w;
        _h = h;
      });
    } catch (_) {
      if (mounted) setState(() => _error = "Couldn't read this picture.");
    }
  }

  static double _c(double v, double lo, double hi) =>
      v < lo ? lo : (v > hi ? hi : v);

  /// Puts the photo under the frame: centred, or showing [crop] when given.
  void _place(PostCrop? crop) {
    final fw = _frame.width, fh = _frame.height;
    final cw = _child.width, ch = _child.height;
    var scale = 1.0;
    var tx = (fw - cw) / 2;
    var ty = (fh - ch) / 2;
    if (crop != null) {
      scale = _c(fw / (cw * crop.w), 1.0, 6.0);
      tx = _c(-crop.x * cw * scale, fw - cw * scale, 0);
      ty = _c(-crop.y * ch * scale, fh - ch * scale, 0);
    }
    _controller.value = Matrix4.identity()
      ..setEntry(0, 0, scale)
      ..setEntry(1, 1, scale)
      ..setEntry(0, 3, tx)
      ..setEntry(1, 3, ty);
  }

  void _done() {
    if (_w == 0 || _child.isEmpty) return;
    final inv = Matrix4.inverted(_controller.value);
    final tl = MatrixUtils.transformPoint(inv, Offset.zero);
    final br = MatrixUtils.transformPoint(
      inv,
      Offset(_frame.width, _frame.height),
    );
    final w = _c((br.dx - tl.dx) / _child.width, 0.05, 1.0);
    final h = _c((br.dy - tl.dy) / _child.height, 0.05, 1.0);
    final x = _c(tl.dx / _child.width, 0.0, 1.0 - w);
    final y = _c(tl.dy / _child.height, 0.0, 1.0 - h);
    Navigator.of(context).pop(PostCrop(x: x, y: y, w: w, h: h, ar: _w / _h));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: const Text('Choose the visible part'),
        leading: IconButton(
          icon: const Icon(Icons.close_rounded),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ),
      body: SafeArea(
        child: _error != null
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
            : _w == 0
            ? const Center(child: CircularProgressIndicator())
            : Column(
                children: [
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, c) {
                        var fw = c.maxWidth - 32;
                        var fh = fw / kPostImageAspect;
                        if (fh > c.maxHeight - 16) {
                          fh = c.maxHeight - 16;
                          fw = fh * kPostImageAspect;
                        }
                        // "Cover" size: the photo always fills the frame.
                        final s0 = (fw / _w) > (fh / _h) ? fw / _w : fh / _h;
                        final cw = _w * s0;
                        final ch = _h * s0;
                        _frame = Size(fw, fh);
                        _child = Size(cw, ch);
                        if (!_placed) {
                          _placed = true;
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            if (mounted) _place(widget.initial);
                          });
                        }
                        return Center(
                          child: SizedBox(
                            width: fw,
                            height: fh,
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(14),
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
                                    widget.bytes,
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
                    padding: EdgeInsets.fromLTRB(24, 4, 24, 10),
                    child: Text(
                      'Drag to move and pinch to zoom. The frame is what shows '
                      'in the feed. Everyone can still open the full picture.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.white70, fontSize: 13),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                    child: Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: () => setState(() => _place(null)),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.white,
                              minimumSize: const Size.fromHeight(48),
                            ),
                            child: const Text('RESET'),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: FilledButton(
                            onPressed: _done,
                            style: FilledButton.styleFrom(
                              backgroundColor: AppColors.accent,
                              foregroundColor: AppColors.background,
                              minimumSize: const Size.fromHeight(48),
                            ),
                            child: const Text('DONE'),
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
