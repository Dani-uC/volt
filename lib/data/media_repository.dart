import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../community/community_constants.dart';
import 'volt_repository.dart';

/// Uploads pictures: profile avatars and the pictures shown inside lessons.
/// Callers pass bytes that already went through `compressImage`.
class MediaRepository {
  const MediaRepository._();

  static String get _uid {
    final id = VoltRepository.currentUserId;
    if (id == null) throw StateError('Please sign in first.');
    return id;
  }

  static String _name(String prefix, [String ext = 'jpg']) =>
      '$prefix${DateTime.now().microsecondsSinceEpoch}_${math.Random().nextInt(1 << 32)}.$ext';

  /// Uploads a picture for a lesson step and returns its public URL.
  /// Only the owner, admins and verified professionals are allowed to
  /// (enforced by storage policies, see supabase/volt_structure_roles_xp.sql).
  ///
  /// Pass [svg] = true for the bytes of an SVG drawing (stored as
  /// image/svg+xml with a .svg name, which is how the player knows to draw it
  /// as a vector).
  static Future<String> uploadLessonImage(
    Uint8List jpegBytes, {
    bool svg = false,
  }) async {
    if (DevSession.active.value) {
      return 'https://picsum.photos/seed/${DateTime.now().microsecondsSinceEpoch}/1000/600';
    }
    final path = '$_uid/${_name('', svg ? 'svg' : 'jpg')}';
    await supabase.storage.from(kLessonMediaBucket).uploadBinary(
          path,
          jpegBytes,
          fileOptions: FileOptions(
            contentType: svg ? 'image/svg+xml' : 'image/jpeg',
          ),
        );
    return supabase.storage.from(kLessonMediaBucket).getPublicUrl(path);
  }

  /// Uploads [jpegBytes] as the signed-in user's profile picture and saves
  /// its URL on the profile. Returns the new public URL.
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
      fileOptions: const FileOptions(contentType: 'image/jpeg'),
    );
    final url = bucket.getPublicUrl(path);

    final before = await supabase
        .from('profiles')
        .select('avatar_url')
        .eq('id', uid)
        .maybeSingle();
    await supabase.from('profiles').update({'avatar_url': url}).eq('id', uid);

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
    await supabase.from('profiles').update({'avatar_url': null}).eq('id', uid);
    await _removeOldAvatar(before?['avatar_url'] as String?);
  }

  static Future<void> _removeOldAvatar(String? oldUrl) async {
    if (oldUrl == null) return;
    final marker = '/object/public/$kAttachmentsBucket/';
    final i = oldUrl.indexOf(marker);
    if (i < 0) return;
    final path = Uri.decodeComponent(oldUrl.substring(i + marker.length));
    try {
      await supabase.storage.from(kAttachmentsBucket).remove([path]);
    } catch (_) {
      // An orphaned file is harmless.
    }
  }
}
