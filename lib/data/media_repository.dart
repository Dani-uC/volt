
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../community/community_constants.dart';
import '../community/image_tools.dart';
import 'volt_repository.dart';

/// Uploads pictures: profile avatars and pictures shown inside lessons.
///
/// Lesson images retain their actual format, including animated WebP.
/// Normal images should already have gone through compressImage.
class MediaRepository {
  const MediaRepository._();

  static String get _uid {
    final id = VoltRepository.currentUserId;
    if (id == null) {
      throw StateError('Please sign in first.');
    }
    return id;
  }

  static String _name(String prefix, [String ext = 'jpg']) =>
      '$prefix${DateTime.now().microsecondsSinceEpoch}_${math.Random().nextInt(1 << 32)}.$ext';

  /// Uploads an image for a lesson step and returns its public URL.
  ///
  /// Supports:
  /// - JPEG
  /// - PNG
  /// - Static WebP
  /// - Animated WebP
  /// - SVG when [svg] is true.
  ///
  /// The MIME type and file extension are determined from the actual bytes.
  static Future<String> uploadLessonImage(
    Uint8List imageBytes, {
    bool svg = false,
  }) async {
    if (DevSession.active.value) {
      return 'https://picsum.photos/seed/${DateTime.now().microsecondsSinceEpoch}/1000/600';
    }

    late final String mime;
    late final String extension;

    if (svg) {
      mime = 'image/svg+xml';
      extension = 'svg';
    } else {
      final detectedMime = sniffMime(imageBytes);

      if (detectedMime == null ||
          !const [
            'image/jpeg',
            'image/png',
            'image/webp',
          ].contains(detectedMime)) {
        throw const FormatException(
          'Unsupported lesson image format.',
        );
      }

      mime = detectedMime;

      extension = switch (mime) {
        'image/jpeg' => 'jpg',
        'image/png' => 'png',
        'image/webp' => 'webp',
        _ => throw const FormatException(
            'Unsupported lesson image format.',
          ),
      };
    }

    final path = '$_uid/${_name('', extension)}';

    await supabase.storage.from(kLessonMediaBucket).uploadBinary(
      path,
      imageBytes,
      fileOptions: FileOptions(
        contentType: mime,
        cacheControl: '31536000',
      ),
    );

    return supabase.storage
        .from(kLessonMediaBucket)
        .getPublicUrl(path);
  }

  /// Uploads a JPEG as the signed-in user's profile picture.
  ///
  /// Avatar handling remains unchanged.
  static Future<String> setAvatar(Uint8List jpegBytes) async {
    if (DevSession.active.value) {
      DevSession.avatarUrl =
          'https://picsum.photos/seed/${DateTime.now().microsecondsSinceEpoch}/400/400';
      return DevSession.avatarUrl!;
    }

    final uid = _uid;
    final path = '$uid/${_name('avatar_')}';

    final bucket = supabase.storage.from(kAttachmentsBucket);

    await bucket.uploadBinary(
      path,
      jpegBytes,
      fileOptions: const FileOptions(
        contentType: 'image/jpeg',
      ),
    );

    final url = bucket.getPublicUrl(path);

    final before = await supabase
        .from('profiles')
        .select('avatar_url')
        .eq('id', uid)
        .maybeSingle();

    await supabase
        .from('profiles')
        .update({'avatar_url': url})
        .eq('id', uid);

    // Tidy up the previous picture (best effort).
    await _removeOldAvatar(before?['avatar_url'] as String?);

    return url;
  }

  /// Clears the profile picture.
  static Future<void> removeAvatar() async {
    if (DevSession.active.value) {
      DevSession.avatarUrl = null;
      return;
    }

    final uid = _uid;

    final before = await supabase
        .from('profiles')
        .select('avatar_url')
        .eq('id', uid)
        .maybeSingle();

    await supabase
        .from('profiles')
        .update({'avatar_url': null})
        .eq('id', uid);

    await _removeOldAvatar(before?['avatar_url'] as String?);
  }

  static Future<void> _removeOldAvatar(String? oldUrl) async {
    if (oldUrl == null) return;

    final marker = '/object/public/$kAttachmentsBucket/';
    final i = oldUrl.indexOf(marker);

    if (i < 0) return;

    final path = Uri.decodeComponent(
      oldUrl.substring(i + marker.length),
    );

    try {
      await supabase.storage
          .from(kAttachmentsBucket)
          .remove([path]);
    } catch (_) {
      // An orphaned file is harmless.
    }
  }
}

