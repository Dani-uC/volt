/// Plain data classes for the Community feature.

enum FeedSort { myCourses, unanswered, topHelpful, space, saved }

enum PostType { question, discussion, note, milestone }

PostType postTypeFromString(String? s) => PostType.values.firstWhere(
      (t) => t.name == s,
      orElse: () => PostType.discussion,
    );

extension PostTypeLabel on PostType {
  String get label => switch (this) {
        PostType.question => 'Question',
        PostType.discussion => 'Discussion',
        PostType.note => 'Note',
        PostType.milestone => 'Milestone',
      };
}

/// Only an https URL ending in .gif is accepted as a clip.
String? _clipUrl(dynamic v) {
  if (v is! String) return null;
  final u = Uri.tryParse(v);
  if (u == null || u.scheme != 'https') return null;
  return u.path.toLowerCase().endsWith('.gif') ? v : null;
}

DateTime _date(dynamic v) =>
    v is String ? DateTime.parse(v).toLocal() : DateTime.now();

/// "5m", "3h", "2d", "4w" style age.
String timeAgo(DateTime t) {
  final d = DateTime.now().difference(t);
  if (d.inMinutes < 1) return 'now';
  if (d.inMinutes < 60) return '${d.inMinutes}m';
  if (d.inHours < 24) return '${d.inHours}h';
  if (d.inDays < 7) return '${d.inDays}d';
  if (d.inDays < 60) return '${d.inDays ~/ 7}w';
  return '${d.inDays ~/ 30}mo';
}

/// Which part of a picture the feed card shows. Fractions (0..1) of the FULL
/// image; the full picture is always kept and opens uncropped.
/// [ar] is the picture's own width / height, so the card can place the crop
/// without loading the image first.
class PostCrop {
  final double x, y, w, h, ar;
  const PostCrop({
    required this.x,
    required this.y,
    required this.w,
    required this.h,
    required this.ar,
  });

  Map<String, dynamic> toJson() => {'x': x, 'y': y, 'w': w, 'h': h, 'ar': ar};

  /// Null for anything missing or implausible, so a bad row can never break a card.
  static PostCrop? tryParse(dynamic v) {
    if (v is! Map) return null;
    double? n(String k) => (v[k] is num) ? (v[k] as num).toDouble() : null;
    final x = n('x'), y = n('y'), w = n('w'), h = n('h'), ar = n('ar');
    if (x == null || y == null || w == null || h == null || ar == null) {
      return null;
    }
    final ok = [x, y, w, h, ar].every((e) => e.isFinite) &&
        x >= 0 && y >= 0 && w >= 0.05 && h >= 0.05 &&
        x + w <= 1.001 && y + h <= 1.001 &&
        ar >= 0.2 && ar <= 5;
    return ok ? PostCrop(x: x, y: y, w: w, h: h, ar: ar) : null;
  }
}

/// A lesson, module or course a learner shares to the community.
/// Posts only carry the reference; the title comes from the database.
class SharedProgress {
  final String kind; // 'lesson' | 'module' | 'course'
  final String refId;
  final String title;
  final String? subtitle;
  const SharedProgress({
    required this.kind,
    required this.refId,
    required this.title,
    this.subtitle,
  });

  static SharedProgress? fromMap(Map<String, dynamic> m) {
    final kind = m['share_kind'] as String?;
    final ref = m['share_ref'] as String?;
    final title = m['share_title'] as String?;
    if (kind == null || ref == null || title == null || title.trim().isEmpty) {
      return null;
    }
    var sub = (m['share_subtitle'] as String?)?.trim();
    if (sub == '1 lessons') sub = '1 lesson';
    return SharedProgress(
      kind: kind,
      refId: ref,
      title: title.trim(),
      subtitle: (sub == null || sub.isEmpty) ? null : sub,
    );
  }
}

/// What the composer needs to start a "share my progress" post.
class ShareDraft {
  final String kind; // 'lesson' | 'module' | 'course'
  final String refId;
  final String title;
  final String? subtitle;
  final String suggestedTitle;
  final String suggestedBody;
  const ShareDraft({
    required this.kind,
    required this.refId,
    required this.title,
    this.subtitle,
    required this.suggestedTitle,
    required this.suggestedBody,
  });
}

class VoltPost {
  final String id;
  final String spaceId;
  final String courseId;
  final String courseTitle;
  final int? lessonId;
  final String? lessonTitle;
  final PostType postType;
  final String title;
  final String body;
  final List<String> mediaUrls;
  final bool isAnonymous;
  final bool isSolved;
  final int upvotes;
  final int comments;
  final DateTime lastActivityAt;
  final DateTime createdAt;

  /// Null for anonymous posts (masked by the database view).
  final String? authorId;
  final bool isMine;
  final String authorName;
  final String? avatarUrl;
  final bool authorIsVerifiedPro;
  final String? authorProfessionalTitle;
  final bool hasUpvoted;

  /// 'published' | 'pending_review' (see supabase/ai_moderation_and_assistant.sql).
  /// Only the author ever sees a pending post in the feed.
  final String moderationStatus;

  /// 'core_technical' | 'culture_adjacent' | null (older posts).
  final String? moderationTier;

  /// One entry per image (null = show the centre). See [PostCrop].
  final List<PostCrop?> mediaCrops;

  /// Short animated GIF of a shared circuit running. When set, it plays in
  /// place of the first picture (which is its still poster frame).
  final String? mediaClip;

  /// Set when the post shares a completed lesson, module or course.
  final SharedProgress? shared;

  /// True when the signed-in user saved this post.
  final bool isBookmarked;

  bool get isPendingReview => moderationStatus == 'pending_review';
  bool get isCultureAdjacent => moderationTier == 'culture_adjacent';

  const VoltPost({
    required this.id,
    required this.spaceId,
    required this.courseId,
    required this.courseTitle,
    this.lessonId,
    this.lessonTitle,
    required this.postType,
    required this.title,
    required this.body,
    this.mediaUrls = const [],
    this.isAnonymous = false,
    this.isSolved = false,
    this.upvotes = 0,
    this.comments = 0,
    required this.lastActivityAt,
    required this.createdAt,
    this.authorId,
    this.isMine = false,
    required this.authorName,
    this.avatarUrl,
    this.authorIsVerifiedPro = false,
    this.authorProfessionalTitle,
    this.hasUpvoted = false,
    this.moderationStatus = 'published',
    this.moderationTier,
    this.mediaCrops = const [],
    this.mediaClip,
    this.shared,
    this.isBookmarked = false,
  });

  factory VoltPost.fromMap(Map<String, dynamic> m) => VoltPost(
        id: m['id'] as String,
        spaceId: m['space_id'] as String,
        courseId: m['course_id'] as String,
        courseTitle: (m['course_title'] as String?) ?? '',
        lessonId: (m['lesson_id'] as num?)?.toInt(),
        lessonTitle: m['lesson_title'] as String?,
        postType: postTypeFromString(m['post_type'] as String?),
        title: (m['title'] as String?) ?? '',
        body: (m['body'] as String?) ?? '',
        mediaUrls: [
          for (final u in (m['media_urls'] as List?) ?? const []) u as String,
        ],
        isAnonymous: m['is_anonymous'] == true,
        isSolved: m['is_solved'] == true,
        upvotes: (m['upvotes_count'] as num?)?.toInt() ?? 0,
        comments: (m['comments_count'] as num?)?.toInt() ?? 0,
        lastActivityAt: _date(m['last_activity_at']),
        createdAt: _date(m['created_at']),
        authorId: m['author_id'] as String?,
        isMine: m['is_mine'] == true,
        authorName: (m['author_name'] as String?) ?? 'Learner',
        avatarUrl: m['avatar_url'] as String?,
        authorIsVerifiedPro: m['author_is_verified_pro'] == true,
        authorProfessionalTitle: m['author_professional_title'] as String?,
        hasUpvoted: m['has_upvoted'] == true,
        moderationStatus: (m['moderation_status'] as String?) ?? 'published',
        moderationTier: m['moderation_tier'] as String?,
        mediaCrops: [
          for (final c in (m['media_crops'] as List?) ?? const [])
            PostCrop.tryParse(c),
        ],
        mediaClip: _clipUrl(m['media_clip']),
        shared: SharedProgress.fromMap(m),
        isBookmarked: m['bookmarked_at'] != null,
      );

  VoltPost copyWith({
    bool? isSolved,
    int? upvotes,
    int? comments,
    bool? hasUpvoted,
    bool? isBookmarked,
  }) =>
      VoltPost(
        id: id,
        spaceId: spaceId,
        courseId: courseId,
        courseTitle: courseTitle,
        lessonId: lessonId,
        lessonTitle: lessonTitle,
        postType: postType,
        title: title,
        body: body,
        mediaUrls: mediaUrls,
        isAnonymous: isAnonymous,
        isSolved: isSolved ?? this.isSolved,
        upvotes: upvotes ?? this.upvotes,
        comments: comments ?? this.comments,
        lastActivityAt: lastActivityAt,
        createdAt: createdAt,
        authorId: authorId,
        isMine: isMine,
        authorName: authorName,
        avatarUrl: avatarUrl,
        authorIsVerifiedPro: authorIsVerifiedPro,
        authorProfessionalTitle: authorProfessionalTitle,
        hasUpvoted: hasUpvoted ?? this.hasUpvoted,
        moderationStatus: moderationStatus,
        moderationTier: moderationTier,
        mediaCrops: mediaCrops,
        mediaClip: mediaClip,
        shared: shared,
        isBookmarked: isBookmarked ?? this.isBookmarked,
      );
}

/// Outcome of submitting a post through the server-side moderation step.
class PostSubmitResult {
  const PostSubmitResult({
    required this.postId,
    required this.pendingReview,
    required this.message,
  });

  final String postId;

  /// True when the post was accepted but is waiting for a human review
  /// (low-confidence verdict, or the AI checker was unavailable).
  final bool pendingReview;

  /// Friendly text to show the author.
  final String message;
}

/// Thrown when a post is not accepted: rejected as off-topic, rate-limited,
/// or the checker could not be reached. [message] is safe to show.
class PostModerationException implements Exception {
  const PostModerationException(
    this.message, {
    this.rejected = false,
    this.retryAfterSeconds,
  });

  final String message;

  /// True for a definitive "off-topic" rejection (the draft should be edited,
  /// not simply re-sent).
  final bool rejected;
  final int? retryAfterSeconds;

  @override
  String toString() => message;
}

class VoltComment {
  final String id;
  final String postId;
  final String? parentId;
  final String body;
  final bool isAcceptedAnswer;
  final DateTime createdAt;
  final String? authorId;
  final bool isMine;
  final bool isPostAuthor;
  final String authorName;
  final String? avatarUrl;
  final bool authorIsVerifiedPro;
  final String? authorProfessionalTitle;

  const VoltComment({
    required this.id,
    required this.postId,
    this.parentId,
    required this.body,
    this.isAcceptedAnswer = false,
    required this.createdAt,
    this.authorId,
    this.isMine = false,
    this.isPostAuthor = false,
    required this.authorName,
    this.avatarUrl,
    this.authorIsVerifiedPro = false,
    this.authorProfessionalTitle,
  });

  factory VoltComment.fromMap(Map<String, dynamic> m) => VoltComment(
        id: m['id'] as String,
        postId: m['post_id'] as String,
        parentId: m['parent_id'] as String?,
        body: (m['body'] as String?) ?? '',
        isAcceptedAnswer: m['is_accepted_answer'] == true,
        createdAt: _date(m['created_at']),
        authorId: m['author_id'] as String?,
        isMine: m['is_mine'] == true,
        isPostAuthor: m['is_post_author'] == true,
        authorName: (m['author_name'] as String?) ?? 'Learner',
        avatarUrl: m['avatar_url'] as String?,
        authorIsVerifiedPro: m['author_is_verified_pro'] == true,
        authorProfessionalTitle: m['author_professional_title'] as String?,
      );

  VoltComment copyWith({bool? isAcceptedAnswer}) => VoltComment(
        id: id,
        postId: postId,
        parentId: parentId,
        body: body,
        isAcceptedAnswer: isAcceptedAnswer ?? this.isAcceptedAnswer,
        createdAt: createdAt,
        authorId: authorId,
        isMine: isMine,
        isPostAuthor: isPostAuthor,
        authorName: authorName,
        avatarUrl: avatarUrl,
        authorIsVerifiedPro: authorIsVerifiedPro,
        authorProfessionalTitle: authorProfessionalTitle,
      );
}

/// A course's community space.
class CourseSpace {
  final String id;
  final String courseId;
  final String name;
  final String description;
  final bool enrolled;

  const CourseSpace({
    required this.id,
    required this.courseId,
    required this.name,
    required this.description,
    this.enrolled = false,
  });
}

/// A lesson that can be tagged on a post.
class SpaceLesson {
  final int id;
  final String title;
  final int position;
  const SpaceLesson(this.id, this.title, this.position);
}

/// What the signed-in user may do in the community.
class CommunityViewer {
  final String role; // student | instructor | admin
  final bool isVerifiedPro;
  final bool isOwner;

  const CommunityViewer({
    this.role = 'student',
    this.isVerifiedPro = false,
    this.isOwner = false,
  });

  /// Verified instructors (and admins) can accept answers.
  bool get canAcceptAnswers =>
      (role == 'instructor' && isVerifiedPro) || role == 'admin' || isOwner;
}

enum ApplicationStatus { pending, approved, rejected }

ApplicationStatus applicationStatusFrom(String? s) =>
    ApplicationStatus.values.firstWhere(
      (e) => e.name == s,
      orElse: () => ApplicationStatus.pending,
    );

class InstructorApplication {
  final String id;
  final String userId;
  final String fullLegalName;
  final String professionalTitle;
  final String linkedinOrPortfolioUrl;
  final String credentialDocPath;
  final ApplicationStatus status;
  final String? reviewerNotes;
  final DateTime? reviewedAt;
  final DateTime createdAt;

  const InstructorApplication({
    required this.id,
    required this.userId,
    required this.fullLegalName,
    required this.professionalTitle,
    required this.linkedinOrPortfolioUrl,
    required this.credentialDocPath,
    required this.status,
    this.reviewerNotes,
    this.reviewedAt,
    required this.createdAt,
  });

  factory InstructorApplication.fromMap(Map<String, dynamic> m) =>
      InstructorApplication(
        id: m['id'] as String,
        userId: m['user_id'] as String,
        fullLegalName: (m['full_legal_name'] as String?) ?? '',
        professionalTitle: (m['professional_title'] as String?) ?? '',
        linkedinOrPortfolioUrl:
            (m['linkedin_or_portfolio_url'] as String?) ?? '',
        credentialDocPath: (m['credential_doc_path'] as String?) ?? '',
        status: applicationStatusFrom(m['status'] as String?),
        reviewerNotes: m['reviewer_notes'] as String?,
        reviewedAt:
            m['reviewed_at'] == null ? null : _date(m['reviewed_at']),
        createdAt: _date(m['created_at']),
      );
}

/// One row of the owner's moderation queue.
class ReportItem {
  final String reportId;
  final String targetType; // post | comment | user
  final String targetId;
  final String reason;
  final DateTime createdAt;
  final String reporterName;
  final String? contentTitle;
  final String? contentBody;
  final String? contentAuthorName;
  final bool contentExists;

  const ReportItem({
    required this.reportId,
    required this.targetType,
    required this.targetId,
    required this.reason,
    required this.createdAt,
    required this.reporterName,
    this.contentTitle,
    this.contentBody,
    this.contentAuthorName,
    required this.contentExists,
  });

  factory ReportItem.fromMap(Map<String, dynamic> m) => ReportItem(
        reportId: m['report_id'] as String,
        targetType: m['target_type'] as String,
        targetId: m['target_id'] as String,
        reason: (m['reason'] as String?) ?? '',
        createdAt: _date(m['created_at']),
        reporterName: (m['reporter_name'] as String?) ?? 'unknown',
        contentTitle: m['content_title'] as String?,
        contentBody: m['content_body'] as String?,
        contentAuthorName: m['content_author_name'] as String?,
        contentExists: m['content_exists'] == true,
      );
}
