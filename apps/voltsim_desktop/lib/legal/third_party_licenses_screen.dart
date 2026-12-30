import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';

import 'kicad_libraries_legal.dart';

class ThirdPartyLicensesScreen extends StatefulWidget {
  const ThirdPartyLicensesScreen({super.key});

  static Future<void> open(BuildContext context) => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => const ThirdPartyLicensesScreen(),
        ),
      );

  @override
  State<ThirdPartyLicensesScreen> createState() =>
      _ThirdPartyLicensesScreenState();
}

class _ThirdPartyLicensesScreenState extends State<ThirdPartyLicensesScreen> {
  late final KicadLibraryPaths _paths = KicadLibraryPaths.resolve();
  String? _noticesText;
  String? _eulaText;

  static const _ok = Color(0xFF46F0A0);
  static const _dim = Color(0xFF7C8798);
  static const _border = Color(0xFF232A35);

  @override
  void initState() {
    super.initState();
    _loadDocs();
  }

  Future<void> _loadDocs() async {
    final notices = await _paths.thirdPartyLicensesFile?.readAsString();
    final eula = await _paths.eulaFile?.readAsString();
    if (!mounted) return;
    setState(() {
      _noticesText = notices;
      _eulaText = eula;
    });
  }

  void _copy(String label, String value) {
    Clipboard.setData(ClipboardData(text: value));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Copied $label to clipboard')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final root = _paths.kicadRoot;

    return Scaffold(
      appBar: AppBar(title: const Text('Third-Party Licenses & EULA')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text(
            'Official KiCad Component Libraries',
            style: theme.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'VoltSim Desktop includes unmodified official KiCad schematic '
            'symbols, PCB footprints, and (where installed) 3D models. These '
            'libraries are licensed by KiCad Contributors under CC BY-SA 4.0 '
            'and are excluded from VoltSim proprietary EULA restrictions.\n\n'
            'KiCad® is a registered trademark of LF Projects, LLC. VoltSim '
            'Desktop is an independent product and is not affiliated with or '
            'endorsed by the KiCad Project.',
          ),
          const SizedBox(height: 16),
          _LinkRow(
            label: 'Upstream Source',
            value: 'https://gitlab.com/kicad/libraries',
            onCopy: () =>
                _copy('source URL', 'https://gitlab.com/kicad/libraries'),
          ),
          _LinkRow(
            label: 'License (CC BY-SA 4.0)',
            value: 'https://creativecommons.org/licenses/by-sa/4.0/',
            onCopy: () => _copy(
              'license URL',
              'https://creativecommons.org/licenses/by-sa/4.0/',
            ),
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              border: Border.all(color: _border),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Bundled Library Status',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                _StatusLine(
                  name: 'kicad-symbols',
                  present: _paths.symbolsDir != null,
                  okColor: _ok,
                  dimColor: _dim,
                ),
                _StatusLine(
                  name: 'kicad-footprints',
                  present: _paths.footprintsDir != null,
                  okColor: _ok,
                  dimColor: _dim,
                ),
                _StatusLine(
                  name: 'kicad-packages3D',
                  present: _paths.packages3dDir != null,
                  okColor: _ok,
                  dimColor: _dim,
                ),
                if (root != null) ...[
                  const SizedBox(height: 8),
                  SelectableText(
                    'Location: ${root.path}',
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 12,
                    ),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: () => KicadLibraryPaths.openFolder(root),
                    icon: const Icon(Icons.folder_open_rounded),
                    label: const Text('Open KiCad Libraries Folder'),
                  ),
                ],
              ],
            ),
          ),
          if (_noticesText != null) ...[
            const SizedBox(height: 20),
            const Text(
              'THIRD_PARTY_LICENSES.txt',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                border: Border.all(color: _border),
                borderRadius: BorderRadius.circular(8),
              ),
              child: SelectableText(
                _noticesText!,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
              ),
            ),
          ],
          if (_eulaText != null) ...[
            const SizedBox(height: 20),
            const Text(
              'VoltSim Desktop EULA (with CC-BY-SA Carve-Out)',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                border: Border.all(color: _border),
                borderRadius: BorderRadius.circular(8),
              ),
              child: SelectableText(
                _eulaText!,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _LinkRow extends StatelessWidget {
  const _LinkRow({
    required this.label,
    required this.value,
    required this.onCopy,
  });

  final String label;
  final String value;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
              SelectableText(
                value,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
              ),
            ],
          ),
        ),
        IconButton(
          tooltip: 'Copy',
          icon: const Icon(Icons.copy_rounded, size: 18),
          onPressed: onCopy,
        ),
      ],
    );
  }
}

class _StatusLine extends StatelessWidget {
  const _StatusLine({
    required this.name,
    required this.present,
    required this.okColor,
    required this.dimColor,
  });

  final String name;
  final bool present;
  final Color okColor;
  final Color dimColor;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(
          present ? Icons.check_circle_outline : Icons.remove_circle_outline,
          size: 16,
          color: present ? okColor : dimColor,
        ),
        const SizedBox(width: 8),
        Text('$name: ${present ? "Installed" : "Not bundled"}'),
      ],
    );
  }
}
