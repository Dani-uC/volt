import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:material_ui/material_ui.dart';
import '../screens/public_profile_screen.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../theme/app_theme.dart';
import 'community_models.dart';
import 'community_repository.dart';

/// Blue "verified" tick shown next to verified instructors.
class VerifiedBadge extends StatelessWidget {
  final double size;
  const VerifiedBadge({super.key, this.size = 16});

  @override
  Widget build(BuildContext context) => Tooltip(
        message: 'Verified Instructor',
        child: Icon(Icons.verified_rounded, size: size, color: AppColors.blue),
      );
}

/// Avatar with graceful fallbacks (anonymous mask, initial letter).
class UserAvatar extends StatelessWidget {
  final String name;
  final String? url;
  final bool anonymous;
  final double radius;

  /// When set (and the author is not anonymous), tapping the avatar opens
  /// that user's profile.
  final String? userId;

  const UserAvatar({
    super.key,
    required this.name,
    this.url,
    this.anonymous = false,
    this.radius = 18,
    this.userId,
  });

  @override
  Widget build(BuildContext context) {
    final hasUrl = !anonymous && url != null && url!.isNotEmpty;
    final avatar = _avatar(hasUrl);
    final id = userId;
    if (anonymous || id == null || id.isEmpty) return avatar;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => PublicProfileScreen(userId: id, nameHint: name),
        ),
      ),
      child: avatar,
    );
  }

  Widget _avatar(bool hasUrl) {
    return CircleAvatar(
      radius: radius,
      backgroundColor: AppColors.accentTint,
      foregroundImage: hasUrl ? CachedNetworkImageProvider(url!) : null,
      child: anonymous
          ? Icon(Icons.visibility_off_rounded,
              size: radius, color: AppColors.textSecondary)
          : Text(
              name.isEmpty ? '?' : String.fromCharCode(name.runes.first).toUpperCase(),
              style: TextStyle(
                color: AppColors.accent,
                fontWeight: FontWeight.w800,
                fontSize: radius * 0.9,
              ),
            ),
    );
  }
}

/// Small rounded tag (course, lesson, post type...).
class TagPill extends StatelessWidget {
  final String label;
  final IconData? icon;
  final Color color;
  final Color? background;

  const TagPill({
    super.key,
    required this.label,
    this.icon,
    this.color = AppColors.textSecondary,
    this.background,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: background ?? AppColors.surfaceHighest,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 13, color: color),
            const SizedBox(width: 4),
          ],
          Flexible(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: color,
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Wraps a picked value so "cancelled" and "picked null" can be told apart.
class Picked<T> {
  final T value;
  const Picked(this.value);
}

/// Bottom-sheet list picker. Returns null if dismissed.
Future<Picked<T>?> showPickerSheet<T>(
  BuildContext context, {
  required String title,
  required List<(String, T)> options,
  T? selected,
}) {
  return showModalBottomSheet<Picked<T>>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.surface,
    builder: (ctx) => SafeArea(
      child: ConstrainedBox(
        constraints:
            BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.7),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(title,
                    style: Theme.of(ctx).textTheme.titleMedium),
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final (label, value) in options)
                    ListTile(
                      title: Text(label),
                      trailing: value == selected
                          ? const Icon(Icons.check_rounded,
                              color: AppColors.accent)
                          : null,
                      onTap: () => Navigator.of(ctx).pop(Picked<T>(value)),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// A tappable field-looking row used with [showPickerSheet].
class PickerField extends StatelessWidget {
  final String label;
  final String value;
  final VoidCallback? onTap;

  const PickerField({
    super.key,
    required this.label,
    required this.value,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: panelDecoration(radius: 14),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: Theme.of(context).textTheme.labelSmall),
                  const SizedBox(height: 3),
                  Text(
                    value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 14.5, fontWeight: FontWeight.w600),
                  ),
                ],
              ),
            ),
            const Icon(Icons.expand_more_rounded,
                color: AppColors.textMuted),
          ],
        ),
      ),
    );
  }
}

void showSnack(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

String friendlyError(Object e) {
  debugPrint('Volt error: $e'); // the real cause, visible in the debug console
  final s = e.toString();
  if (e is PostModerationException) return e.message;
  if (e is StateError) return e.message;
  if (e is FormatException) return e.message;
  if (e is PostgrestException) {
    final m = e.message.toLowerCase();
    if (e.code == '42501' || m.contains('row-level security')) {
      return "You can't post in this course space yet. Open a lesson in the "
          'course first, then try again.';
    }
    if (m.contains('lesson does not belong')) {
      return 'That lesson is not part of this course. Pick another lesson, '
          'or none.';
    }
    if (e.code == '23514') {
      return 'Check the title (3 to 140 characters) and the text length, '
          'then try again.';
    }
    if (e.code == '23503') {
      return 'This course or lesson no longer exists. Pull to refresh.';
    }
    if (e.code == 'PGRST301' || m.contains('jwt')) {
      return 'Your session expired. Please sign in again.';
    }
  }
  if (s.contains('SocketException') || s.contains('ClientException')) {
    return 'No connection. Check your internet and try again.';
  }
  return 'Something went wrong. Please try again.';
}

// ---------------------------------------------------------------------
// Report / block dialogs (App Store + Play Store UGC requirements)
// ---------------------------------------------------------------------

const _reportReasons = [
  'Spam or advertising',
  'Harassment or hate',
  'Inappropriate or unsafe content',
  'Misinformation',
  'Other',
];

/// Asks for a reason, files the report. Returns true if a report was sent.
Future<bool> showReportDialog(
  BuildContext context, {
  required String targetType,
  required String targetId,
}) async {
  String reason = _reportReasons.first;
  final details = TextEditingController();
  final send = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => AlertDialog(
        backgroundColor: AppColors.surfaceElevated,
        title: Text('Report this $targetType'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final r in _reportReasons)
                    ChoiceChip(
                      label: Text(r),
                      selected: reason == r,
                      onSelected: (_) => setState(() => reason = r),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              TextField(
                controller: details,
                maxLength: 300,
                maxLines: 3,
                decoration:
                    const InputDecoration(hintText: 'Details (optional)'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Report',
                style: TextStyle(color: AppColors.danger)),
          ),
        ],
      ),
    ),
  );
  final extra = details.text.trim();
  details.dispose();
  if (send != true) return false;
  if (!context.mounted) return false;
  try {
    await CommunityRepository.report(
      targetType: targetType,
      targetId: targetId,
      reason: extra.isEmpty ? reason : '$reason: $extra',
    );
    if (context.mounted) {
      showSnack(context, 'Thanks. We will review this report.');
    }
    return true;
  } catch (e) {
    if (context.mounted) showSnack(context, friendlyError(e));
    return false;
  }
}

/// Confirms blocking. Returns true if the user confirmed (caller blocks).
Future<bool> confirmBlockDialog(BuildContext context, String name) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: AppColors.surfaceElevated,
      title: const Text('Block this user?'),
      content: Text(
        'You will no longer see posts or replies from $name. '
        'You can\'t undo this from the app yet.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child:
              const Text('Block', style: TextStyle(color: AppColors.danger)),
        ),
      ],
    ),
  );
  return ok == true;
}

Future<bool> confirmDialog(
  BuildContext context, {
  required String title,
  required String message,
  String confirmLabel = 'Confirm',
  bool destructive = false,
}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: AppColors.surfaceElevated,
      title: Text(title),
      content: Text(message),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: Text(
            confirmLabel,
            style: TextStyle(
              color: destructive ? AppColors.danger : AppColors.accent,
            ),
          ),
        ),
      ],
    ),
  );
  return ok == true;
}
