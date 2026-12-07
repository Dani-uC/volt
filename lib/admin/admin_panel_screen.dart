import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../community/community_constants.dart';
import '../community/community_models.dart';
import '../community/community_repository.dart';
import '../community/community_widgets.dart';
import '../notifications/notification_service.dart';
import '../theme/app_theme.dart';
import '../widget/async_states.dart';

/// Owner-only admin panel: instructor applications + content reports.
/// Visible only when the signed-in email is the owner's; every query is also
/// refused by the database (`is_owner()`) for anyone else.
class AdminPanelScreen extends StatelessWidget {
  const AdminPanelScreen({super.key});

  @override
  Widget build(BuildContext context) {
    if (!CommunityRepository.isOwner) {
      return Scaffold(
        appBar: AppBar(title: const Text('Admin Panel')),
        body: const Center(child: Text('Not authorized.')),
      );
    }
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Admin Panel'),
          bottom: const TabBar(
            tabs: [
              Tab(text: 'Instructor Applications'),
              Tab(text: 'Content Reports'),
              Tab(text: 'Notify Users'),
            ],
          ),
        ),
        body: const TabBarView(
          children: [
            _ApplicationsTab(),
            _ReportsTab(),
            _NotifyTab(),
          ],
        ),
      ),
    );
  }
}

// =====================================================================
// Notify users: reminders and encouragement sent to everyone
// =====================================================================

class _NotifyTab extends StatefulWidget {
  const _NotifyTab();

  @override
  State<_NotifyTab> createState() => _NotifyTabState();
}

class _NotifyTabState extends State<_NotifyTab>
    with AutomaticKeepAliveClientMixin {
  final _title = TextEditingController();
  final _body = TextEditingController();
  final _svc = AppNotifications.instance;
  bool _sending = false;
  List<Announcement> _recent = const [];

  static const _templates = [
    ('Keep your streak going ⚡', 'A short lesson today keeps your streak alive. You can do it!'),
    ('New lessons are live', 'Fresh lessons just landed in Volt. Come and try them.'),
    ('You are doing great', 'Every circuit you build makes you a better engineer. Keep going!'),
  ];

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _loadRecent();
  }

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  Future<void> _loadRecent() async {
    try {
      final l = await _svc.fetchAnnouncements(limit: 20);
      if (mounted) setState(() => _recent = l);
    } catch (_) {}
  }

  void _toast(String m) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  Future<void> _send() async {
    final t = _title.text.trim(), b = _body.text.trim();
    if (t.isEmpty || b.isEmpty) {
      _toast('Add a title and a message.');
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Send to all users?'),
        content: Text('"$t"\n\n$b'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Send'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _sending = true);
    try {
      await _svc.send(title: t, body: b);
      _title.clear();
      _body.clear();
      _toast('Sent to all users.');
      await _loadRecent();
    } catch (_) {
      _toast("Couldn't send. Run volt_announcements.sql and check your connection.");
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _remove(Announcement a) async {
    try {
      await _svc.delete(a.id);
      await _loadRecent();
    } catch (_) {
      _toast("Couldn't delete that message.");
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          'Users see this in Settings > Notifications, and as a phone '
          'notification if they have Volt open.',
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final t in _templates)
              ActionChip(
                label: Text(t.$1, overflow: TextOverflow.ellipsis),
                onPressed: () => setState(() {
                  _title.text = t.$1;
                  _body.text = t.$2;
                }),
              ),
          ],
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _title,
          maxLength: 80,
          decoration: const InputDecoration(labelText: 'Title'),
        ),
        TextField(
          controller: _body,
          maxLength: 400,
          maxLines: 4,
          decoration: const InputDecoration(labelText: 'Message'),
        ),
        const SizedBox(height: 8),
        FilledButton.icon(
          onPressed: _sending ? null : _send,
          icon: const Icon(Icons.send_rounded),
          label: Text(_sending ? 'Sending...' : 'Send to all users'),
        ),
        const SizedBox(height: 24),
        Text('SENT', style: Theme.of(context).textTheme.labelSmall),
        const SizedBox(height: 8),
        if (_recent.isEmpty) const Text('Nothing sent yet.'),
        for (final a in _recent)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(a.title),
            subtitle: Text(a.body, maxLines: 2, overflow: TextOverflow.ellipsis),
            trailing: IconButton(
              tooltip: 'Delete',
              icon: const Icon(Icons.delete_outline),
              onPressed: () => _remove(a),
            ),
          ),
      ],
    );
  }
}

// =====================================================================
// Applications
// =====================================================================

class _ApplicationsTab extends StatefulWidget {
  const _ApplicationsTab();

  @override
  State<_ApplicationsTab> createState() => _ApplicationsTabState();
}

class _ApplicationsTabState extends State<_ApplicationsTab>
    with AutomaticKeepAliveClientMixin {
  late Future<List<InstructorApplication>> _future = _fetch();

  @override
  bool get wantKeepAlive => true;

  Future<List<InstructorApplication>> _fetch() =>
      CommunityRepository.fetchApplications(ApplicationStatus.pending);

  Future<void> _refresh() async {
    final f = _fetch();
    setState(() => _future = f);
    try {
      await f;
    } catch (_) {}
  }

  Future<void> _viewDocument(InstructorApplication app) async {
    try {
      final url =
          await CommunityRepository.signedCredentialUrl(app.credentialDocPath);
      if (!mounted) return;
      final isPdf = app.credentialDocPath.toLowerCase().endsWith('.pdf');
      await showDialog<void>(
        context: context,
        builder: (ctx) => _DocumentDialog(url: url, isPdf: isPdf),
      );
    } catch (e) {
      if (mounted) showSnack(context, 'Could not open the document. ${friendlyError(e)}');
    }
  }

  Future<void> _decide(InstructorApplication app, {required bool approve}) async {
    final notes = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surfaceElevated,
        title: Text(approve ? 'Approve ${app.fullLegalName}?' : 'Reject application?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              approve
                  ? 'They become a Verified Instructor with the title '
                      '"${app.professionalTitle}".'
                  : 'They will see your note and can apply again.',
            ),
            const SizedBox(height: 12),
            TextField(
              controller: notes,
              maxLines: 3,
              maxLength: 500,
              decoration: const InputDecoration(hintText: 'Notes (optional)'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(
              approve ? 'Approve' : 'Reject',
              style: TextStyle(
                color: approve ? AppColors.accent : AppColors.danger,
              ),
            ),
          ),
        ],
      ),
    );
    final text = notes.text.trim();
    // Do NOT dispose the controllers here: showDialog completes while the
    // dialog's closing animation is still running, and its TextFields are still
    // mounted. Disposing now trips Flutter's '_dependents.isEmpty' assertion.
    // Unlisted controllers are simply garbage-collected.
    if (ok != true) return;
    try {
      await CommunityRepository.reviewApplication(
        app.id,
        approve: approve,
        notes: text.isEmpty ? null : text,
      );
      if (mounted) {
        showSnack(context, approve ? 'Approved.' : 'Rejected.');
        _refresh();
      }
    } catch (e) {
      if (mounted) showSnack(context, friendlyError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return FutureBuilder<List<InstructorApplication>>(
      future: _future,
      builder: (context, snap) {
        if (snap.hasError) return ErrorView(onRetry: _refresh);
        if (!snap.hasData) return const LoadingView();
        final apps = snap.data!;
        return RefreshIndicator(
          onRefresh: _refresh,
          child: apps.isEmpty
              ? ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  children: const [
                    SizedBox(height: 80),
                    Icon(Icons.inbox_outlined,
                        size: 44, color: AppColors.textMuted),
                    SizedBox(height: 12),
                    Center(child: Text('No pending applications.')),
                  ],
                )
              : ListView.separated(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.all(16),
                  itemCount: apps.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 12),
                  itemBuilder: (context, i) {
                    final a = apps[i];
                    return Container(
                      padding: const EdgeInsets.all(16),
                      decoration: panelDecoration(radius: 20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(a.fullLegalName,
                              style: Theme.of(context).textTheme.titleMedium),
                          const SizedBox(height: 2),
                          Text(a.professionalTitle,
                              style: const TextStyle(
                                  color: AppColors.blue,
                                  fontWeight: FontWeight.w600)),
                          const SizedBox(height: 8),
                          InkWell(
                            onTap: () => _openLink(context, a.linkedinOrPortfolioUrl),
                            child: Text(
                              a.linkedinOrPortfolioUrl,
                              style: const TextStyle(
                                color: AppColors.accent,
                                decoration: TextDecoration.underline,
                              ),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text('Submitted ${timeAgo(a.createdAt)} ago',
                              style: Theme.of(context).textTheme.labelSmall),
                          const SizedBox(height: 12),
                          OutlinedButton.icon(
                            onPressed: () => _viewDocument(a),
                            icon: const Icon(Icons.badge_outlined),
                            label: const Text('View credential'),
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(
                                child: OutlinedButton(
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: AppColors.danger,
                                  ),
                                  onPressed: () => _decide(a, approve: false),
                                  child: const Text('Reject'),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: FilledButton(
                                  onPressed: () => _decide(a, approve: true),
                                  child: const Text('Approve'),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    );
                  },
                ),
        );
      },
    );
  }
}

Future<void> _openLink(BuildContext context, String url) async {
  final uri = Uri.tryParse(url);
  if (uri == null || (uri.scheme != 'https' && uri.scheme != 'http')) {
    showSnack(context, 'Not a web link.');
    return;
  }
  final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
  if (!ok && context.mounted) showSnack(context, 'Could not open the link.');
}

/// Shows a credential via its short-lived signed URL.
class _DocumentDialog extends StatelessWidget {
  final String url;
  final bool isPdf;
  const _DocumentDialog({required this.url, required this.isPdf});

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: AppColors.surfaceElevated,
      insetPadding: const EdgeInsets.all(16),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Credential', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(
              'This link expires in ${kSignedUrlSeconds ~/ 60} minutes.',
              style: Theme.of(context).textTheme.labelSmall,
            ),
            const SizedBox(height: 12),
            if (!isPdf)
              Flexible(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: InteractiveViewer(
                    child: Image.network(
                      url,
                      fit: BoxFit.contain,
                      loadingBuilder: (c, child, p) => p == null
                          ? child
                          : const SizedBox(
                              height: 160,
                              child: Center(child: CircularProgressIndicator()),
                            ),
                      errorBuilder: (_, __, ___) => const SizedBox(
                        height: 120,
                        child: Center(child: Text('Could not load the image.')),
                      ),
                    ),
                  ),
                ),
              )
            else
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Row(
                  children: [
                    Icon(Icons.picture_as_pdf_rounded,
                        color: AppColors.danger, size: 36),
                    SizedBox(width: 10),
                    Expanded(child: Text('PDF document. Open it to review.')),
                  ],
                ),
              ),
            const SizedBox(height: 12),
            Row(
              children: [
                TextButton(
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: url));
                    if (context.mounted) showSnack(context, 'Link copied.');
                  },
                  child: const Text('Copy link'),
                ),
                TextButton(
                  onPressed: () => _openLink(context, url),
                  child: const Text('Open'),
                ),
                const Spacer(),
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Close'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// =====================================================================
// Reports
// =====================================================================

class _ReportsTab extends StatefulWidget {
  const _ReportsTab();

  @override
  State<_ReportsTab> createState() => _ReportsTabState();
}

class _ReportsTabState extends State<_ReportsTab>
    with AutomaticKeepAliveClientMixin {
  late Future<List<ReportItem>> _future = CommunityRepository.fetchReports();

  @override
  bool get wantKeepAlive => true;

  Future<void> _refresh() async {
    final f = CommunityRepository.fetchReports();
    setState(() => _future = f);
    try {
      await f;
    } catch (_) {}
  }

  Future<void> _delete(ReportItem r) async {
    final ok = await confirmDialog(
      context,
      title: 'Delete this ${r.targetType}?',
      message: 'The content is removed for everyone and all reports about it '
          'are closed.',
      confirmLabel: 'Delete',
      destructive: true,
    );
    if (!ok) return;
    try {
      await CommunityRepository.deleteReportedContent(r.reportId);
      if (mounted) {
        showSnack(context, 'Deleted.');
        _refresh();
      }
    } catch (e) {
      if (mounted) showSnack(context, friendlyError(e));
    }
  }

  Future<void> _dismiss(ReportItem r) async {
    try {
      await CommunityRepository.dismissReport(r.reportId);
      if (mounted) _refresh();
    } catch (e) {
      if (mounted) showSnack(context, friendlyError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return FutureBuilder<List<ReportItem>>(
      future: _future,
      builder: (context, snap) {
        if (snap.hasError) return ErrorView(onRetry: _refresh);
        if (!snap.hasData) return const LoadingView();
        final items = snap.data!;
        return RefreshIndicator(
          onRefresh: _refresh,
          child: items.isEmpty
              ? ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  children: const [
                    SizedBox(height: 80),
                    Icon(Icons.verified_user_outlined,
                        size: 44, color: AppColors.textMuted),
                    SizedBox(height: 12),
                    Center(child: Text('No reports. All clear.')),
                  ],
                )
              : ListView.separated(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.all(16),
                  itemCount: items.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 12),
                  itemBuilder: (context, i) => _ReportCard(
                    item: items[i],
                    onDelete: () => _delete(items[i]),
                    onDismiss: () => _dismiss(items[i]),
                  ),
                ),
        );
      },
    );
  }
}

class _ReportCard extends StatelessWidget {
  final ReportItem item;
  final VoidCallback onDelete;
  final VoidCallback onDismiss;

  const _ReportCard({
    required this.item,
    required this.onDelete,
    required this.onDismiss,
  });

  @override
  Widget build(BuildContext context) {
    final r = item;
    final canDelete = r.contentExists && r.targetType != 'user';
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: panelDecoration(radius: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              TagPill(
                label: r.targetType.toUpperCase(),
                color: AppColors.amber,
                background: const Color(0xFF4A3915),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'by ${r.reporterName} · ${timeAgo(r.createdAt)}',
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelSmall,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text('Reason: ${r.reason}',
              style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.surfaceHighest,
              borderRadius: BorderRadius.circular(12),
            ),
            child: r.contentExists
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Author: ${r.contentAuthorName ?? 'unknown'}',
                          style: Theme.of(context).textTheme.labelSmall),
                      if ((r.contentTitle ?? '').isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(r.contentTitle!,
                            style: Theme.of(context).textTheme.titleMedium),
                      ],
                      if ((r.contentBody ?? '').isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          r.contentBody!,
                          maxLines: 6,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                      if (r.targetType == 'user')
                        const Text('Reported user (no content to delete).'),
                    ],
                  )
                : const Text('This content was already removed.'),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: onDismiss,
                  child: const Text('Dismiss'),
                ),
              ),
              if (canDelete) ...[
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.danger,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: onDelete,
                    child: const Text('Delete content'),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}
