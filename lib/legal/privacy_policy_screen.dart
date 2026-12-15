import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../theme/app_theme.dart';
import 'privacy_policy_text.dart';

/// Opens [url] in the browser; returns false when nothing could open it.
Future<bool> openExternal(String url) async {
  try {
    return await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
  } catch (_) {
    return false;
  }
}

/// The privacy policy, readable offline inside the app.
class PrivacyPolicyScreen extends StatelessWidget {
  const PrivacyPolicyScreen({super.key});

  static Future<void> open(BuildContext context) => Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => const PrivacyPolicyScreen()),
      );

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Privacy Policy'),
        actions: [
          IconButton(
            tooltip: 'Open in browser',
            icon: const Icon(Icons.open_in_new_rounded),
            onPressed: () => openExternal(kPolicyUrl),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
        children: [
          Text('Volt Privacy Policy',
              style: text.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text('Effective $kPolicyEffective',
              style: const TextStyle(color: AppColors.textMuted, fontSize: 12.5)),
          const SizedBox(height: 14),
          for (final p in kPolicyIntro) _Rich(p),
          for (final s in kPolicySections) ...[
            const SizedBox(height: 22),
            Text(s.title,
                style: text.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800, color: AppColors.accent)),
            const SizedBox(height: 8),
            for (final b in s.blocks)
              if (b.isList)
                for (final item in b.items)
                  Padding(
                    padding: const EdgeInsets.only(left: 4, bottom: 8),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Padding(
                          padding: EdgeInsets.only(top: 8, right: 10),
                          child: Icon(Icons.circle,
                              size: 5, color: AppColors.textSecondary),
                        ),
                        Expanded(child: _Rich(item, pad: 0)),
                      ],
                    ),
                  )
              else
                _Rich(b.text),
          ],
          const SizedBox(height: 28),
          Center(
            child: TextButton.icon(
              onPressed: () => openExternal(kDeleteAccountUrl),
              icon: const Icon(Icons.delete_outline_rounded),
              label: const Text('Request account deletion'),
              style: TextButton.styleFrom(
                foregroundColor: AppColors.accent,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Text with **bold** runs.
class _Rich extends StatelessWidget {
  const _Rich(this.text, {this.pad = 10});
  final String text;
  final double pad;

  @override
  Widget build(BuildContext context) {
    final spans = <InlineSpan>[];
    final parts = text.split('**');
    for (var i = 0; i < parts.length; i++) {
      if (parts[i].isEmpty) continue;
      spans.add(TextSpan(
        text: parts[i],
        style: i.isOdd ? const TextStyle(fontWeight: FontWeight.w800) : null,
      ));
    }
    return Padding(
      padding: EdgeInsets.only(bottom: pad),
      child: Text.rich(
        TextSpan(children: spans),
        style: const TextStyle(fontSize: 14, height: 1.55),
      ),
    );
  }
}
