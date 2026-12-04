import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../data/volt_repository.dart';
import 'community_constants.dart';
import 'community_models.dart';
import 'image_tools.dart' show sniffMime;

/// All Supabase reads/writes for Community, instructor verification and the
/// owner's admin panel. Same style as [VoltRepository]: static methods, and an
/// in-memory fallback when the offline dev session is active.
class CommunityRepository {
  const CommunityRepository._();

  static bool get _dev => DevSession.active.value;

  static String get _uid {
    final id = VoltRepository.currentUserId;
    if (id == null) throw StateError('Not signed in.');
    return id;
  }

  // ------------------------------------------------------------------
  // viewer / owner
  // ------------------------------------------------------------------

  /// True only when the signed-in account's email is [kOwnerEmail]. This
  /// decides whether the Admin Panel entry is shown; the database enforces
  /// the same rule with `is_owner()` on every admin query.
  static bool get isOwner {
    if (_dev) return false;
    final email = supabase.auth.currentUser?.email;
    return email != null && email.toLowerCase() == kOwnerEmail.toLowerCase();
  }

  static Future<CommunityViewer> fetchViewer() async {
    if (_dev) {
      return const CommunityViewer(role: 'instructor', isVerifiedPro: true);
    }
    final uid = VoltRepository.currentUserId;
    if (uid == null) return const CommunityViewer();
    try {
      final row = await supabase
          .from('profiles')
          .select('role, is_verified_pro')
          .eq('id', uid)
          .maybeSingle();
      return CommunityViewer(
        role: (row?['role'] as String?) ?? 'student',
        isVerifiedPro: row?['is_verified_pro'] == true,
        isOwner: isOwner,
      );
    } catch (_) {
      return CommunityViewer(isOwner: isOwner); // columns not migrated yet
    }
  }

  // ------------------------------------------------------------------
  // spaces & lessons
  // ------------------------------------------------------------------

  static Future<List<CourseSpace>> fetchSpaces() async {
    if (_dev) return _Dev.spaces;
    final rows = await supabase
        .from('volt_spaces')
        .select('id, course_id, name, description')
        .order('name');
    final enrolledRows = await supabase
        .from('enrollments')
        .select('course_id')
        .eq('user_id', _uid);
    final enrolled = {for (final r in enrolledRows) r['course_id'] as String};
    return [
      for (final r in rows)
        CourseSpace(
          id: r['id'] as String,
          courseId: r['course_id'] as String,
          name: (r['name'] as String?) ?? '',
          description: (r['description'] as String?) ?? '',
          enrolled: enrolled.contains(r['course_id'] as String),
        ),
    ];
  }

  static Future<CourseSpace?> fetchSpaceForCourse(String courseId) async {
    final all = await fetchSpaces();
    for (final s in all) {
      if (s.courseId == courseId) return s;
    }
    return null;
  }

  static Future<List<SpaceLesson>> fetchCourseLessons(String courseId) async {
    if (_dev) {
      final rows = await VoltRepository.fetchLessons();
      return [for (final r in rows) SpaceLesson(r.id, r.title, r.position)];
    }
    final rows = await supabase
        .from('lessons')
        .select('id, title, position')
        .eq('course_id', courseId)
        .eq('published', true)
        .order('position');
    return [
      for (final r in rows)
        SpaceLesson(
          (r['id'] as num).toInt(),
          r['title'] as String,
          (r['position'] as num).toInt(),
        ),
    ];
  }

  /// Which course a lesson belongs to (for the lesson screen's deep link).
  static Future<String?> fetchCourseIdForLesson(int lessonId) async {
    if (_dev) return _Dev.courseId;
    final row = await supabase
        .from('lessons')
        .select('course_id')
        .eq('id', lessonId)
        .maybeSingle();
    return row?['course_id'] as String?;
  }

  // ------------------------------------------------------------------
  // feed
  // ------------------------------------------------------------------

  static const pageSize = 20;

  /// Deterministic SQL feeds (see volt_feed_view):
  ///  * myCourses:  enrolled courses, last_activity_at DESC
  ///  * unanswered: question AND NOT solved, created_at DESC
  ///  * topHelpful: gravity-decay hot_score DESC
  ///  * space:      one course space, optional lesson filter
  static Future<List<VoltPost>> fetchFeed({
    required FeedSort sort,
    String? courseId,
    int? lessonId,
    int offset = 0,
  }) async {
    if (_dev) return _Dev.feed(sort, courseId, lessonId);

    var q = supabase.from('volt_feed_view').select();
    if (courseId != null) q = q.eq('course_id', courseId);
    if (lessonId != null) q = q.eq('lesson_id', lessonId);

    final String orderBy;
    switch (sort) {
      case FeedSort.myCourses:
        q = q.eq('is_enrolled', true);
        orderBy = 'last_activity_at';
      case FeedSort.unanswered:
        q = q.eq('post_type', 'question').eq('is_solved', false);
        orderBy = 'created_at';
      case FeedSort.topHelpful:
        orderBy = 'hot_score';
      case FeedSort.space:
        orderBy = 'last_activity_at';
      case FeedSort.saved:
        q = q.not('bookmarked_at', 'is', null);
        orderBy = 'bookmarked_at';
    }
    final rows = await q
        .order(orderBy, ascending: false)
        .range(offset, offset + pageSize - 1);
    return rows.map(VoltPost.fromMap).toList();
  }

  static Future<VoltPost?> fetchPost(String id) async {
    if (_dev) {
      for (final p in _Dev.posts) {
        if (p.id == id) return p;
      }
      return null;
    }
    final row = await supabase
        .from('volt_feed_view')
        .select()
        .eq('id', id)
        .maybeSingle();
    return row == null ? null : VoltPost.fromMap(row);
  }

  static Future<List<VoltComment>> fetchComments(String postId) async {
    if (_dev) {
      return _Dev.comments.where((c) => c.postId == postId).toList();
    }
    final rows = await supabase
        .from('volt_comments_view')
        .select()
        .eq('post_id', postId)
        .order('created_at');
    return rows.map(VoltComment.fromMap).toList();
  }

  // ------------------------------------------------------------------
  // writes: posts, comments, upvotes
  // ------------------------------------------------------------------

  static Future<void> setUpvote(String postId, {required bool on}) async {
    if (_dev) return;
    if (on) {
      try {
        await supabase.from('volt_upvotes').insert({'post_id': postId});
      } on PostgrestException catch (e) {
        if (e.code != '23505') rethrow; // already upvoted: fine
      }
    } else {
      await supabase
          .from('volt_upvotes')
          .delete()
          .eq('post_id', postId)
          .eq('user_id', _uid);
    }
  }

  /// Saves / un-saves a post for the signed-in user (private to them).
  static Future<void> setBookmark(String postId, {required bool on}) async {
    if (_dev) {
      _Dev._replace(postId, (p) => p.copyWith(isBookmarked: on));
      return;
    }
    if (on) {
      try {
        await supabase.from('volt_bookmarks').insert({'post_id': postId});
      } on PostgrestException catch (e) {
        if (e.code != '23505') rethrow; // already saved: fine
      }
    } else {
      await supabase
          .from('volt_bookmarks')
          .delete()
          .eq('post_id', postId)
          .eq('user_id', _uid);
    }
  }

  /// Attaches the crop rectangles and/or the shared lesson/module/course to a
  /// post that was just created. Only a reference is stored for shares; the
  /// database checks the author really completed it. Returns false when it
  /// could not be saved (the post itself is already live either way).
  static Future<bool> savePostExtras(
    String postId, {
    List<PostCrop?> crops = const [],
    ShareDraft? share,
  }) async {
    final hasCrop = crops.any((c) => c != null);
    if (!hasCrop && share == null) return true;
    if (_dev) return true;
    try {
      await supabase.from('volt_post_extras').insert({
        'post_id': postId,
        if (hasCrop) 'media_crops': [for (final c in crops) c?.toJson()],
        if (share != null) 'share_kind': share.kind,
        if (share != null) 'share_ref': share.refId,
      });
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Compresses nothing itself: pass bytes already run through
  /// `compressImage`. Returns the public URL.
  static Future<String> uploadPostImage(Uint8List jpegBytes) async {
    if (_dev) return 'https://picsum.photos/seed/${_Dev.nextId()}/800/600';
    // Photos are JPEG; canvas pictures may stay PNG to keep lines sharp.
    final isPng = sniffMime(jpegBytes) == 'image/png';
    final name =
        '${DateTime.now().microsecondsSinceEpoch}_${math.Random().nextInt(1 << 32)}.${isPng ? 'png' : 'jpg'}';
    final path = '$_uid/$name';
    await supabase.storage.from(kAttachmentsBucket).uploadBinary(
          path,
          jpegBytes,
          fileOptions: FileOptions(
            contentType: isPng ? 'image/png' : 'image/jpeg',
            cacheControl: '31536000', // files never change: cache for a year
          ),
        );
    return supabase.storage.from(kAttachmentsBucket).getPublicUrl(path);
  }

  /// Creates a post through the `moderate-post` Edge Function (Gemini checks
  /// the text and images server-side; clients can no longer insert into
  /// `volt_posts` directly). Throws [PostModerationException] when the post is
  /// rejected, rate-limited, or the checker can't be reached.
  static Future<PostSubmitResult> createPost({
    required CourseSpace space,
    int? lessonId,
    String? lessonTitle,
    required PostType type,
    required String title,
    required String body,
    required List<String> mediaUrls,
    required bool anonymous,
  }) async {
    if (_dev) {
      final now = DateTime.now();
      final id = _Dev.nextId();
      _Dev.posts.insert(
        0,
        VoltPost(
          id: id,
          spaceId: space.id,
          courseId: space.courseId,
          courseTitle: space.name,
          lessonId: lessonId,
          lessonTitle: lessonTitle,
          postType: type,
          title: title,
          body: body,
          mediaUrls: mediaUrls,
          isAnonymous: anonymous,
          lastActivityAt: now,
          createdAt: now,
          authorId: anonymous ? null : DevSession.userId,
          isMine: true,
          authorName: anonymous ? 'Anonymous Student' : 'Daniel',
        ),
      );
      return PostSubmitResult(
        postId: id,
        pendingReview: false,
        message: 'Posted!',
      );
    }
    // Posting needs course membership (the moderation function refuses
    // non-members). Join automatically if the student is not enrolled yet.
    await _ensureEnrolled(space);
    final payload = {
      'space_id': space.id,
      'lesson_id': lessonId,
      'post_type': type.name,
      'title': title,
      'body': body,
      'media_urls': mediaUrls,
      'is_anonymous': anonymous,
    };

    // The Edge Function retries Gemini itself. One client-side retry covers
    // a cold start / dropped connection without ever double-posting: the
    // function only inserts after a successful verdict.
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final res = await supabase.functions
            .invoke('moderate-post', body: payload)
            .timeout(const Duration(seconds: 60));
        final data = res.data;
        if (data is Map && data['post_id'] is String) {
          return PostSubmitResult(
            postId: data['post_id'] as String,
            pendingReview: data['status'] == 'pending_review',
            message: (data['message'] as String?) ?? 'Posted!',
          );
        }
        throw const PostModerationException(
          'Something went wrong. Please try again.',
        );
      } on FunctionException catch (e) {
        final details = e.details;
        final map = details is Map ? details : const {};
        final message = (map['message'] ?? map['error']) as String?;
        final retry = (map['retry_after'] as num?)?.toInt();
        switch (e.status) {
          case 422:
            throw PostModerationException(
              message ?? "This post doesn't look related to electronics.",
              rejected: true,
            );
          case 429:
            throw PostModerationException(
              message ?? 'Please wait a moment and try again.',
              retryAfterSeconds: retry,
            );
          case 403:
            throw PostModerationException(
              message ?? 'Join this course space before posting.',
            );
          case 400:
            throw PostModerationException(
              message ?? 'Please check your post and try again.',
            );
          default:
            if (attempt == 0 && e.status >= 500) {
              await Future<void>.delayed(const Duration(seconds: 2));
              continue;
            }
            throw PostModerationException(
              message ?? 'Could not post right now. Please try again.',
            );
        }
      } on TimeoutException {
        throw const PostModerationException(
          'That took too long. Please check your connection and try again.',
        );
      }
    }
    throw const PostModerationException(
      'Could not post right now. Please try again.',
    );
  }

  static Future<void> _ensureEnrolled(CourseSpace space) async {
    if (_dev || space.enrolled) return;
    try {
      await supabase
          .from('enrollments')
          .insert({'user_id': _uid, 'course_id': space.courseId});
    } catch (_) {
      // Already enrolled, or the trigger will enrol on insert: either is fine.
    }
  }

  static Future<void> addComment({
    required String postId,
    required String body,
    String? parentId,
  }) async {
    if (_dev) {
      _Dev.comments.add(VoltComment(
        id: _Dev.nextId(),
        postId: postId,
        parentId: parentId,
        body: body,
        createdAt: DateTime.now(),
        authorId: DevSession.userId,
        isMine: true,
        authorName: 'Daniel',
      ));
      _Dev.bumpComments(postId, 1);
      return;
    }
    await supabase.from('volt_comments').insert({
      'post_id': postId,
      if (parentId != null) 'parent_id': parentId,
      'body': body,
    });
  }

  /// Verified instructors only (enforced in the database).
  static Future<void> setAcceptedAnswer(
    String commentId, {
    required bool accepted,
  }) async {
    if (_dev) {
      final i = _Dev.comments.indexWhere((c) => c.id == commentId);
      if (i < 0) return;
      final postId = _Dev.comments[i].postId;
      for (var k = 0; k < _Dev.comments.length; k++) {
        final c = _Dev.comments[k];
        if (c.postId == postId) {
          _Dev.comments[k] =
              c.copyWith(isAcceptedAnswer: accepted && c.id == commentId);
        }
      }
      _Dev.setSolved(postId, accepted);
      return;
    }
    await supabase.rpc('volt_set_accepted_answer', params: {
      'p_comment_id': commentId,
      'p_accepted': accepted,
    });
  }

  static Future<void> deletePost(String id) async {
    if (_dev) {
      _Dev.posts.removeWhere((p) => p.id == id);
      return;
    }
    await supabase.from('volt_posts').delete().eq('id', id);
  }

  static Future<void> deleteComment(String id) async {
    if (_dev) {
      final i = _Dev.comments.indexWhere((c) => c.id == id);
      if (i >= 0) {
        _Dev.bumpComments(_Dev.comments[i].postId, -1);
        _Dev.comments.removeAt(i);
      }
      return;
    }
    await supabase.from('volt_comments').delete().eq('id', id);
  }

  // ------------------------------------------------------------------
  // safety: report + block
  // ------------------------------------------------------------------

  static Future<void> report({
    required String targetType, // post | comment | user
    required String targetId,
    required String reason,
  }) async {
    if (_dev) return;
    try {
      await supabase.from('volt_reports').insert({
        'target_type': targetType,
        'target_id': targetId,
        'reason': reason,
      });
    } on PostgrestException catch (e) {
      if (e.code != '23505') rethrow; // already reported: fine
    }
  }

  /// Blocks the author of a post without revealing them (anonymous posts).
  static Future<void> blockPostAuthor(String postId) async {
    if (_dev) {
      _Dev.posts.removeWhere((p) => p.id == postId);
      return;
    }
    await supabase.rpc('volt_block_post_author', params: {'p_post_id': postId});
  }

  static Future<void> blockCommentAuthor(String commentId) async {
    if (_dev) {
      _Dev.comments.removeWhere((c) => c.id == commentId);
      return;
    }
    await supabase
        .rpc('volt_block_comment_author', params: {'p_comment_id': commentId});
  }

  // ------------------------------------------------------------------
  // instructor verification (user side)
  // ------------------------------------------------------------------

  static Future<InstructorApplication?> fetchMyApplication() async {
    if (_dev) return _Dev.application;
    final row = await supabase
        .from('instructor_applications')
        .select()
        .eq('user_id', _uid)
        .maybeSingle();
    return row == null ? null : InstructorApplication.fromMap(row);
  }

  /// Uploads the credential to the private bucket (under `<uid>/`) and
  /// creates the application, or re-submits a rejected one.
  static Future<void> submitApplication({
    required String fullLegalName,
    required String professionalTitle,
    required String linkedinOrPortfolioUrl,
    required Uint8List docBytes,
    required String docMime,
  }) async {
    if (_dev) {
      throw StateError(
        'Applications need a real account. Log out of the offline dev '
        'session and sign in with Supabase.',
      );
    }
    final uid = _uid;
    final ext = switch (docMime) {
      'application/pdf' => 'pdf',
      'image/png' => 'png',
      'image/webp' => 'webp',
      _ => 'jpg',
    };
    final path = '$uid/${DateTime.now().millisecondsSinceEpoch}.$ext';
    await supabase.storage.from(kInstructorDocsBucket).uploadBinary(
          path,
          docBytes,
          fileOptions: FileOptions(contentType: docMime),
        );

    final existing = await supabase
        .from('instructor_applications')
        .select('id, status')
        .eq('user_id', uid)
        .maybeSingle();

    if (existing == null) {
      await supabase.from('instructor_applications').insert({
        'full_legal_name': fullLegalName,
        'professional_title': professionalTitle,
        'linkedin_or_portfolio_url': linkedinOrPortfolioUrl,
        'credential_doc_path': path,
        'user_id': uid,
      });
    } else {
      // RLS only allows this for a rejected application (back to pending).
      await supabase.from('instructor_applications').update({
        'full_legal_name': fullLegalName,
        'professional_title': professionalTitle,
        'linkedin_or_portfolio_url': linkedinOrPortfolioUrl,
        'credential_doc_path': path,
        'status': 'pending',
      }).eq('user_id', uid);
    }
  }

  // ------------------------------------------------------------------
  // admin (owner only; every call is also checked by is_owner() in SQL)
  // ------------------------------------------------------------------

  static Future<List<InstructorApplication>> fetchApplications(
    ApplicationStatus status,
  ) async {
    final rows = await supabase
        .from('instructor_applications')
        .select()
        .eq('status', status.name)
        .order('created_at');
    return rows.map(InstructorApplication.fromMap).toList();
  }

  /// Short-lived link to view a credential in the private bucket.
  static Future<String> signedCredentialUrl(String path) {
    return supabase.storage
        .from(kInstructorDocsBucket)
        .createSignedUrl(path, kSignedUrlSeconds);
  }

  static Future<void> reviewApplication(
    String id, {
    required bool approve,
    String? notes,
  }) async {
    await supabase.rpc('review_instructor_application', params: {
      'p_id': id,
      'p_status': approve ? 'approved' : 'rejected',
      'p_notes': notes,
    });
  }

  static Future<List<ReportItem>> fetchReports() async {
    final rows = await supabase.rpc('volt_admin_reports') as List<dynamic>;
    return [
      for (final r in rows) ReportItem.fromMap(Map<String, dynamic>.from(r as Map)),
    ];
  }

  static Future<void> deleteReportedContent(String reportId) async {
    await supabase
        .rpc('volt_admin_delete_target', params: {'p_report_id': reportId});
  }

  static Future<void> dismissReport(String reportId) async {
    await supabase.from('volt_reports').delete().eq('id', reportId);
  }
}

/// In-memory sample data for the offline dev session.
class _Dev {
  static const courseId = 'dev-course';
  static const spaceId = 'dev-space';
  static int _n = 0;
  static String nextId() => 'dev-${_n++}';

  static InstructorApplication? application;

  static final spaces = <CourseSpace>[
    const CourseSpace(
      id: spaceId,
      courseId: courseId,
      name: 'Volt Fundamentals',
      description: 'Voltage, current, circuits and logic.',
      enrolled: true,
    ),
  ];

  static final _t0 = DateTime.now();

  static final posts = <VoltPost>[
    VoltPost(
      id: 'dev-p1',
      spaceId: spaceId,
      courseId: courseId,
      courseTitle: 'Volt Fundamentals',
      lessonId: 2,
      lessonTitle: "Ohm's Law",
      postType: PostType.question,
      title: 'Why does current drop when I add a second resistor in series?',
      body: 'I built 9 V with a 330 Ω resistor and measured about 27 mA. '
          'Adding another 330 Ω halves it. Is that expected?',
      upvotes: 4,
      comments: 2,
      isSolved: true,
      lastActivityAt: _t0.subtract(const Duration(hours: 1)),
      createdAt: _t0.subtract(const Duration(hours: 5)),
      authorId: 'dev-4',
      authorName: 'bit_flipper',
    ),
    VoltPost(
      id: 'dev-p2',
      spaceId: spaceId,
      courseId: courseId,
      courseTitle: 'Volt Fundamentals',
      lessonId: 5,
      lessonTitle: 'Capacitors',
      postType: PostType.question,
      title: 'Is a bigger capacitor always better for smoothing?',
      body: 'My rectifier output still ripples a lot.',
      isAnonymous: true,
      upvotes: 1,
      comments: 0,
      lastActivityAt: _t0.subtract(const Duration(minutes: 40)),
      createdAt: _t0.subtract(const Duration(minutes: 40)),
      authorName: 'Anonymous Student',
    ),
    VoltPost(
      id: 'dev-p3',
      spaceId: spaceId,
      courseId: courseId,
      courseTitle: 'Volt Fundamentals',
      postType: PostType.milestone,
      title: 'Finished the Parallel Circuits lesson!',
      body: 'Took me three tries on the last quiz.',
      upvotes: 9,
      comments: 0,
      lastActivityAt: _t0.subtract(const Duration(days: 1)),
      createdAt: _t0.subtract(const Duration(days: 1)),
      authorId: 'dev-2',
      authorName: 'mariana.rf',
    ),
  ];

  static final comments = <VoltComment>[
    VoltComment(
      id: 'dev-c1',
      postId: 'dev-p1',
      body: 'Yes: series resistances add, so I = V / (R1 + R2).',
      isAcceptedAnswer: true,
      createdAt: _t0.subtract(const Duration(hours: 2)),
      authorId: 'dev-9',
      authorName: 'Dr. Amara N.',
      authorIsVerifiedPro: true,
      authorProfessionalTitle: 'Electrical Engineer',
    ),
    VoltComment(
      id: 'dev-c2',
      postId: 'dev-p1',
      parentId: 'dev-c1',
      body: 'That makes sense, thank you!',
      createdAt: _t0.subtract(const Duration(hours: 1)),
      authorId: 'dev-4',
      isPostAuthor: true,
      authorName: 'bit_flipper',
    ),
  ];

  static List<VoltPost> feed(FeedSort sort, String? course, int? lesson) {
    var list = posts.where((p) {
      if (course != null && p.courseId != course) return false;
      if (lesson != null && p.lessonId != lesson) return false;
      if (sort == FeedSort.unanswered) {
        return p.postType == PostType.question && !p.isSolved;
      }
      if (sort == FeedSort.saved) return p.isBookmarked;
      return true;
    }).toList();
    double score(VoltPost p) {
      final hours = DateTime.now().difference(p.createdAt).inMinutes / 60.0;
      return (p.upvotes + p.comments * 2) / math.pow(hours + 2, 1.5);
    }

    switch (sort) {
      case FeedSort.topHelpful:
        list.sort((a, b) => score(b).compareTo(score(a)));
      case FeedSort.unanswered:
        list.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      case FeedSort.myCourses || FeedSort.space || FeedSort.saved:
        list.sort((a, b) => b.lastActivityAt.compareTo(a.lastActivityAt));
    }
    return list;
  }

  static void _replace(String id, VoltPost Function(VoltPost) f) {
    final i = posts.indexWhere((p) => p.id == id);
    if (i >= 0) posts[i] = f(posts[i]);
  }

  static void bumpComments(String postId, int delta) =>
      _replace(postId, (p) => p.copyWith(comments: math.max(0, p.comments + delta)));

  static void setSolved(String postId, bool solved) =>
      _replace(postId, (p) => p.copyWith(isSolved: solved));
}
