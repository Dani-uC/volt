import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';
import '../widget/async_states.dart';
import 'community_models.dart';
import 'community_repository.dart';
import 'community_widgets.dart';
import 'image_tools.dart';

/// "Apply to Become a Verified Instructor": the form, and the status of an
/// existing application (Pending Review / Approved / Rejected + notes).
class InstructorApplicationScreen extends StatefulWidget {
  const InstructorApplicationScreen({super.key});

  @override
  State<InstructorApplicationScreen> createState() =>
      _InstructorApplicationScreenState();
}

class _InstructorApplicationScreenState
    extends State<InstructorApplicationScreen> {
  late Future<InstructorApplication?> _future =
      CommunityRepository.fetchMyApplication();

  void _reload() => setState(
      () => _future = CommunityRepository.fetchMyApplication());

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Verified Instructor')),
      body: FutureBuilder<InstructorApplication?>(
        future: _future,
        builder: (context, snap) {
          if (snap.hasError) return ErrorView(onRetry: _reload);
          if (snap.connectionState != ConnectionState.done) {
            return const LoadingView();
          }
          final app = snap.data;
          // New applicants and rejected ones (re-apply) see the form.
          if (app == null || app.status == ApplicationStatus.rejected) {
            return _ApplicationForm(previous: app, onSubmitted: _reload);
          }
          return _StatusView(app: app);
        },
      ),
    );
  }
}

class _StatusView extends StatelessWidget {
  final InstructorApplication app;
  const _StatusView({required this.app});

  @override
  Widget build(BuildContext context) {
    final approved = app.status == ApplicationStatus.approved;
    final color = approved ? AppColors.accent : AppColors.amber;
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Container(
          padding: const EdgeInsets.all(20),
          decoration: panelDecoration(
            color: AppColors.surfaceElevated,
            radius: 24,
            borderColor: color,
          ),
          child: Column(
            children: [
              Icon(
                approved ? Icons.verified_rounded : Icons.hourglass_top_rounded,
                size: 54,
                color: color,
              ),
              const SizedBox(height: 12),
              Text(
                approved ? 'Approved' : 'Pending Review',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              Text(
                approved
                    ? 'You are a Verified Instructor. Your badge and '
                        'professional title now appear on your posts and replies, '
                        'and you can accept answers.'
                    : 'Thanks! We are checking your credentials. This can '
                        'take a few days. You will see the result here.',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        _ReadOnlyRow('Name', app.fullLegalName),
        _ReadOnlyRow('Title', app.professionalTitle),
        _ReadOnlyRow('Link', app.linkedinOrPortfolioUrl),
        if ((app.reviewerNotes ?? '').isNotEmpty)
          _ReadOnlyRow('Reviewer notes', app.reviewerNotes!),
      ],
    );
  }
}

class _ReadOnlyRow extends StatelessWidget {
  final String label;
  final String value;
  const _ReadOnlyRow(this.label, this.value);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(14),
        decoration: panelDecoration(radius: 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label.toUpperCase(),
                style: Theme.of(context).textTheme.labelSmall),
            const SizedBox(height: 4),
            Text(value, style: const TextStyle(fontSize: 14.5)),
          ],
        ),
      ),
    );
  }
}

class _ApplicationForm extends StatefulWidget {
  final InstructorApplication? previous; // rejected application, if any
  final VoidCallback onSubmitted;
  const _ApplicationForm({this.previous, required this.onSubmitted});

  @override
  State<_ApplicationForm> createState() => _ApplicationFormState();
}

class _ApplicationFormState extends State<_ApplicationForm> {
  late final _name =
      TextEditingController(text: widget.previous?.fullLegalName ?? '');
  late final _title =
      TextEditingController(text: widget.previous?.professionalTitle ?? '');
  late final _url = TextEditingController(
      text: widget.previous?.linkedinOrPortfolioUrl ?? '');

  Uint8List? _doc;
  String? _docMime;
  bool _busy = false; // picking / compressing
  bool _submitting = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _title.dispose();
    _url.dispose();
    super.dispose();
  }

  Future<void> _pickPhoto() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final raw = await pickRawImage();
      if (raw == null) return;
      // Keep IDs readable: wider and a bigger budget than community photos.
      final small = await compressImage(
        raw,
        maxWidth: 1800,
        targetBytes: 1500 * 1024,
      );
      if (!mounted) return;
      setState(() {
        _doc = small;
        _docMime = 'image/jpeg';
      });
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickPdf() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final file = await FilePicker.pickFile();
      if (file == null) return;
      final bytes = await file.readAsBytes();
      final mime = sniffMime(bytes);
      if (mime == null) {
        throw const FormatException(
            'Please choose a PDF or an image (JPEG, PNG, WebP).');
      }
      if (mime == 'application/pdf') {
        if (bytes.length > 10 * 1024 * 1024) {
          throw const FormatException('That PDF is over 10 MB.');
        }
        if (!mounted) return;
        setState(() {
          _doc = bytes;
          _docMime = mime;
        });
      } else {
        final small = await compressImage(
          bytes,
          maxWidth: 1800,
          targetBytes: 1500 * 1024,
        );
        if (!mounted) return;
        setState(() {
          _doc = small;
          _docMime = 'image/jpeg';
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String? _validate() {
    if (_name.text.trim().length < 2) return 'Enter your full legal name.';
    if (_title.text.trim().length < 2) return 'Enter your professional title.';
    final uri = Uri.tryParse(_normalizedUrl());
    if (uri == null || !uri.hasAuthority || !uri.host.contains('.')) {
      return 'Enter a valid LinkedIn or portfolio link.';
    }
    if (_doc == null) return 'Attach an ID or certificate (image or PDF).';
    return null;
  }

  String _normalizedUrl() {
    final t = _url.text.trim();
    if (t.isEmpty) return t;
    return t.startsWith('http://') || t.startsWith('https://')
        ? t
        : 'https://$t';
  }

  Future<void> _submit() async {
    final problem = _validate();
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      await CommunityRepository.submitApplication(
        fullLegalName: _name.text.trim(),
        professionalTitle: _title.text.trim(),
        linkedinOrPortfolioUrl: _normalizedUrl(),
        docBytes: _doc!,
        docMime: _docMime!,
      );
      if (mounted) widget.onSubmitted();
    } catch (e) {
      if (mounted) {
        setState(() {
          _submitting = false;
          _error = friendlyError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final prev = widget.previous;
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
      children: [
        if (prev != null)
          Container(
            margin: const EdgeInsets.only(bottom: 16),
            padding: const EdgeInsets.all(14),
            decoration: panelDecoration(
              radius: 16,
              borderColor: AppColors.danger,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Icon(Icons.cancel_rounded,
                        color: AppColors.danger, size: 20),
                    SizedBox(width: 8),
                    Text('Application rejected',
                        style: TextStyle(
                            fontWeight: FontWeight.w800,
                            color: AppColors.danger)),
                  ],
                ),
                if ((prev.reviewerNotes ?? '').isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(prev.reviewerNotes!, style: theme.textTheme.bodyLarge),
                ],
                const SizedBox(height: 8),
                Text('You can fix the details below and apply again.',
                    style: theme.textTheme.bodyMedium),
              ],
            ),
          ),
        Text(
          'Verified instructors get a badge, show their professional title '
          'on posts and replies, and can accept answers. Your documents are '
          'stored privately and only the Volt owner can open them.',
          style: theme.textTheme.bodyMedium,
        ),
        const SizedBox(height: 18),
        TextField(
          controller: _name,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(labelText: 'Full legal name'),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _title,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(
            labelText: 'Professional title',
            hintText: 'e.g. Electrical Engineer, Embedded Systems Lead',
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _url,
          keyboardType: TextInputType.url,
          autocorrect: false,
          decoration: const InputDecoration(
            labelText: 'LinkedIn or portfolio URL',
            hintText: 'linkedin.com/in/your-name',
          ),
        ),
        const SizedBox(height: 18),
        Text('ID OR CERTIFICATE', style: theme.textTheme.labelSmall),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: panelDecoration(radius: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_doc != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Row(
                    children: [
                      if (_docMime == 'application/pdf')
                        const Icon(Icons.picture_as_pdf_rounded,
                            size: 44, color: AppColors.danger)
                      else
                        ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: Image.memory(_doc!,
                              width: 56, height: 56, fit: BoxFit.cover),
                        ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          '${_docMime == 'application/pdf' ? 'PDF' : 'Image'} · '
                          '${(_doc!.length / 1024).round()} KB attached',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Remove',
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () => setState(() {
                          _doc = null;
                          _docMime = null;
                        }),
                      ),
                    ],
                  ),
                ),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _busy || _submitting ? null : _pickPhoto,
                      icon: const Icon(Icons.image_outlined),
                      label: const Text('Photo'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _busy || _submitting ? null : _pickPdf,
                      icon: const Icon(Icons.attach_file_rounded),
                      label: const Text('PDF / file'),
                    ),
                  ),
                ],
              ),
              if (_busy)
                const Padding(
                  padding: EdgeInsets.only(top: 12),
                  child: LinearProgressIndicator(),
                ),
            ],
          ),
        ),
        if (_error != null) ...[
          const SizedBox(height: 12),
          Text(_error!, style: const TextStyle(color: AppColors.danger)),
        ],
        const SizedBox(height: 20),
        _submitting
            ? const SizedBox(
                height: 52,
                child: Center(child: CircularProgressIndicator()),
              )
            : VoltButton(
                label: prev == null ? 'Submit application' : 'Apply again',
                icon: Icons.verified_outlined,
                onPressed: _busy ? null : _submit,
              ),
      ],
    );
  }
}
