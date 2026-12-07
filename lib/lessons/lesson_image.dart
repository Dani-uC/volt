import 'dart:convert';
import 'dart:typed_data';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';
import 'lesson_models.dart' show kDefaultImageAspect, clampImageAspect;
import 'lesson_ui.dart';

/// Shape of the picture window in a lesson step (width / height). The crop
/// editor in the step editor cuts uploads to exactly this shape, so a cropped
/// picture fills the window with nothing cut off or left empty.
const double kLessonImageAspect = 16 / 10;

/// True when [url] points at an SVG file (ignores any ?query or #fragment).
bool isSvgUrl(String url) {
  final u = Uri.tryParse(url);
  final path = (u?.path ?? url).toLowerCase();
  return path.endsWith('.svg');
}

/// The picture itself, drawn into whatever box it is given: a raster image
/// (cover or contain) or an SVG (always whole, on white so line drawings with
/// a transparent background stay readable).
class LessonPicture extends StatelessWidget {
  const LessonPicture({super.key, required this.url, this.fit = 'cover'});

  final String url;

  /// 'cover' or 'contain'. Ignored for SVG, which is always shown whole.
  final String fit;

  @override
  Widget build(BuildContext context) {
    final broken = const Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.broken_image_outlined, color: AppColors.textMuted),
          SizedBox(height: 6),
          Text(
            'Picture unavailable',
            style: TextStyle(color: AppColors.textMuted, fontSize: 12),
          ),
        ],
      ),
    );
    const loading = Center(child: CircularProgressIndicator());
    if (isSvgUrl(url)) {
      return ColoredBox(
        color: Colors.white,
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: SvgPicture.network(
            url,
            fit: BoxFit.contain,
            width: double.infinity,
            height: double.infinity,
            placeholderBuilder: (_) => loading,
          ),
        ),
      );
    }
    return ColoredBox(
      color: LessonColors.panel,
      child: CachedNetworkImage(
        imageUrl: url,
        fit: fit == 'contain' ? BoxFit.contain : BoxFit.cover,
        width: double.infinity,
        height: double.infinity,
        placeholder: (_, __) => loading,
        errorWidget: (_, __, ___) => broken,
      ),
    );
  }
}

/// A picture inside a lesson step: fills its window edge to edge (no border,
/// no padding) and is not zoomable. The author chooses the window's shape
/// ([aspect], width / height) and whether the picture fills it or is shown
/// whole ([fit]). Used by the player and the admin preview.
class LessonImage extends StatelessWidget {
  const LessonImage({
    super.key,
    required this.url,
    this.caption = '',
    this.aspect = kDefaultImageAspect,
    this.fit = 'cover',
  });

  final String url;
  final String caption;
  final double aspect;
  final String fit;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: AspectRatio(
            aspectRatio: clampImageAspect(aspect),
            child: LessonPicture(url: url, fit: fit),
          ),
        ),
        if (caption.trim().isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            caption,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: AppColors.textSecondary,
              fontSize: 12.5,
              height: 1.4,
            ),
          ),
        ],
      ],
    );
  }
}

/// Largest SVG accepted for a lesson picture.
const int kMaxSvgBytes = 1024 * 1024;

/// Checks that [bytes] are a plain SVG drawing that is safe to host: small
/// enough, really an <svg>, and free of scripts and event handlers. Returns
/// the SVG text; throws a [FormatException] with a message for the author.
String validateSvgBytes(Uint8List bytes) {
  if (bytes.length > kMaxSvgBytes) {
    throw const FormatException(
      'That SVG is over 1 MB. Simplify it or export a smaller one.',
    );
  }
  final text = utf8.decode(bytes, allowMalformed: true);
  final lower = text.toLowerCase();
  if (!RegExp(r'<svg[\s>]').hasMatch(lower)) {
    throw const FormatException('That file is not an SVG drawing.');
  }
  if (lower.contains('<script') ||
      lower.contains('javascript:') ||
      RegExp(r'\son[a-z]+\s*=').hasMatch(lower)) {
    throw const FormatException(
      'SVGs that contain scripts are not allowed. Export a plain drawing.',
    );
  }
  return text;
}

/// Width / height of an SVG, from its viewBox (or width and height), or null
/// when it does not say.
double? svgAspect(String svg) {
  final vb = RegExp(
    r'viewBox\s*=\s*["\x27]\s*(-?[\d.]+)[\s,]+(-?[\d.]+)[\s,]+([\d.]+)[\s,]+([\d.]+)',
    caseSensitive: false,
  ).firstMatch(svg);
  double? w, h;
  if (vb != null) {
    w = double.tryParse(vb.group(3)!);
    h = double.tryParse(vb.group(4)!);
  } else {
    final head = RegExp(r'<svg[^>]*>', caseSensitive: false).firstMatch(svg)?.group(0);
    if (head != null) {
      double? num(String k) {
        final m = RegExp('\\b$k\\s*=\\s*["\\x27]\\s*([\\d.]+)', caseSensitive: false)
            .firstMatch(head);
        return m == null ? null : double.tryParse(m.group(1)!);
      }

      w = num('width');
      h = num('height');
    }
  }
  if (w == null || h == null || w <= 0 || h <= 0) return null;
  return clampImageAspect(w / h);
}
