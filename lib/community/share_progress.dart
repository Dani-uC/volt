import 'package:material_ui/material_ui.dart';

import 'community_models.dart';
import 'community_repository.dart';
import 'community_widgets.dart';
import 'volt_composer_sheet.dart';

String _clip(String s, int max) => s.length <= max ? s : '${s.substring(0, max - 1)}…';

/// Opens the composer, pre-filled, to share something the learner completed.
/// [kind] is 'lesson', 'module' or 'course'; [courseId] decides which
/// community space the post goes to. Returns true when a post was created.
Future<bool> shareProgress(
  BuildContext context, {
  required String kind,
  required String refId,
  required String title,
  String? courseId,
  String? courseTitle,
  int? lessonId,
}) async {
  try {
    var cid = courseId;
    if (cid == null && lessonId != null) {
      cid = await CommunityRepository.fetchCourseIdForLesson(lessonId);
    }
    final space = cid == null
        ? null
        : await CommunityRepository.fetchSpaceForCourse(cid);
    if (!context.mounted) return false;
    if (space == null) {
      showSnack(context, "This course doesn't have a community space yet.");
      return false;
    }

    final course = (courseTitle ?? '').trim().isNotEmpty
        ? courseTitle!.trim()
        : space.name;
    final String headline;
    final String body;
    switch (kind) {
      case 'module':
        headline = 'I finished the module “$title”';
        body = 'Every lesson in “$title” is done, part of $course on Volt.';
      case 'course':
        headline = 'I finished the course “$title”';
        body = 'I just completed every lesson of $title on Volt.';
      default:
        headline = 'I completed “$title”';
        body = 'Just finished the lesson “$title” in $course on Volt.';
    }

    return await VoltComposerSheet.show(
      context,
      space: space,
      lessonId: kind == 'lesson' ? lessonId : null,
      type: PostType.milestone,
      share: ShareDraft(
        kind: kind,
        refId: refId,
        title: title,
        subtitle: kind == 'course' ? null : course,
        suggestedTitle: _clip(headline, 140),
        suggestedBody: body,
      ),
    );
  } catch (e) {
    if (context.mounted) showSnack(context, friendlyError(e));
    return false;
  }
}
