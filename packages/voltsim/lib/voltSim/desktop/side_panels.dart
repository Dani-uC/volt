import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../host/platform.dart' show wbKeys;
import '../../host/voltsim_host.dart';
import '../circuit_file_io.dart' show readCircuitFileAtPath;
import '../circuit_file_section.dart' show CircuitFileSection;
import '../circuit_model.dart';
import 'workbench.dart' show kWbBorder, kWbDim, kWbText, kWbGreen, kWbAccent;
import 'workspace.dart';

const _head = TextStyle(
  color: kWbDim,
  fontSize: 11,
  letterSpacing: 0.8,
  fontWeight: FontWeight.w700,
);

Widget _sectionHeader(String text, {List<Widget> actions = const []}) {
  return Padding(
    padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
    child: Row(
      children: [
        Expanded(child: Text(text, style: _head)),
        ...actions,
      ],
    ),
  );
}

Widget _smallButton(IconData icon, String tip, VoidCallback onTap) {
  return IconButton(
    tooltip: tip,
    icon: Icon(icon, size: 16, color: kWbDim),
    visualDensity: VisualDensity.compact,
    constraints: const BoxConstraints.tightFor(width: 26, height: 26),
    padding: EdgeInsets.zero,
    onPressed: onTap,
  );
}

/// Files side bar: the open circuits, then the files in the workspace
/// folder, then cloud / saved circuits.
class FilesPanel extends StatefulWidget {
  const FilesPanel({
    super.key,
    required this.docs,
    required this.board,
    required this.simulator,
    required this.onCircuitLoaded,
    required this.modeLabel,
  });

  final DocsController docs;
  final CircuitBoard board;
  final String simulator;
  final void Function(Offset? center) onCircuitLoaded;
  final String Function(OpenDoc doc) modeLabel;

  @override
  State<FilesPanel> createState() => _FilesPanelState();
}

class _FilesPanelState extends State<FilesPanel> {
  final WorkspaceSettings _ws = WorkspaceSettings.instance;
  List<File> _files = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _ws.addListener(_refresh);
    widget.docs.addListener(_refresh);
    _ws.load().then((_) => _refresh());
  }

  @override
  void dispose() {
    _ws.removeListener(_refresh);
    widget.docs.removeListener(_refresh);
    super.dispose();
  }

  Future<void> _refresh() async {
    final list = await _ws.listCircuits();
    if (!mounted) return;
    setState(() {
      _files = list;
      _loading = false;
    });
  }

  Future<void> _changeFolder() async {
    final picked = await _ws.pickFolder();
    if (picked != null) await _ws.setDir(picked);
  }

  @override
  Widget build(BuildContext context) {
    final docs = widget.docs;
    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        _sectionHeader(
          'OPEN CIRCUITS',
          actions: [
            _smallButton(Icons.note_add_outlined, wbKeys('New circuit (Ctrl+N)'), () {
              final a = docs.active;
              if (a != null) docs.onNew?.call(a.mode);
            }),
            _smallButton(
              Icons.folder_open,
              wbKeys('Open file... (Ctrl+O)'),
              () => docs.onOpenDialog?.call(),
            ),
          ],
        ),
        ListenableBuilder(
          listenable: docs,
          builder: (context, _) => Column(
            children: [
              for (final d in docs.docs)
                _row(
                  icon: Icons.description_outlined,
                  title: d.name,
                  subtitle: widget.modeLabel(d),
                  selected: d.id == docs.activeId,
                  dirty: d.dirty,
                  onTap: () => docs.onSelect?.call(d.id),
                  onClose: () => docs.onClose?.call(d.id),
                ),
            ],
          ),
        ),
        _sectionHeader(
          'WORKSPACE',
          actions: [
            _smallButton(Icons.refresh, 'Refresh', _refresh),
            _smallButton(
              Icons.drive_file_move_outline,
              'Choose workspace folder...',
              _changeFolder,
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 12, 6),
          child: Text(
            _ws.dir,
            style: const TextStyle(color: kWbDim, fontSize: 11.5),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (_loading)
          const Padding(
            padding: EdgeInsets.all(16),
            child: LinearProgressIndicator(minHeight: 2),
          )
        else if (_files.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Text(
              wbKeys('No circuits in this folder yet. Save one with Ctrl+S.'),
              style: const TextStyle(color: kWbDim, fontSize: 12.5, height: 1.4),
            ),
          )
        else
          for (final f in _files)
            _row(
              icon: Icons.insert_drive_file_outlined,
              title: circuitNameOfPath(f.path),
              subtitle: f.path.toLowerCase().endsWith('.json') ? '.json' : null,
              selected: docs.docs.any((d) => d.path == f.path),
              onTap: () => docs.onOpenPath?.call(f.path),
            ),
        _sectionHeader('CLOUD AND SAVED CIRCUITS'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: CircuitFileSection(
            board: widget.board,
            onLoaded: widget.onCircuitLoaded,
            simulator: widget.simulator,
          ),
        ),
      ],
    );
  }

  Widget _row({
    required IconData icon,
    required String title,
    String? subtitle,
    bool selected = false,
    bool dirty = false,
    required VoidCallback onTap,
    VoidCallback? onClose,
  }) {
    return InkWell(
      onTap: onTap,
      child: Container(
        color: selected ? const Color(0x225B93FF) : null,
        padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
        child: Row(
          children: [
            Icon(icon, size: 16, color: selected ? kWbAccent : kWbDim),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: kWbText, fontSize: 13),
              ),
            ),
            if (subtitle != null)
              Text(
                subtitle,
                style: const TextStyle(color: kWbDim, fontSize: 11),
              ),
            if (dirty)
              const Padding(
                padding: EdgeInsets.only(left: 6),
                child: Icon(Icons.circle, size: 8, color: kWbText),
              ),
            if (onClose != null)
              _smallButton(Icons.close, 'Close', onClose),
          ],
        ),
      ),
    );
  }
}

/// Settings tab block: where circuits are saved.
class WorkspaceSection extends StatefulWidget {
  const WorkspaceSection({super.key});

  @override
  State<WorkspaceSection> createState() => _WorkspaceSectionState();
}

class _WorkspaceSectionState extends State<WorkspaceSection> {
  final WorkspaceSettings _ws = WorkspaceSettings.instance;
  late final TextEditingController _text = TextEditingController(text: _ws.dir);

  @override
  void initState() {
    super.initState();
    _ws.addListener(_sync);
    _ws.load();
  }

  void _sync() {
    if (_text.text != _ws.dir) _text.text = _ws.dir;
  }

  @override
  void dispose() {
    _ws.removeListener(_sync);
    _text.dispose();
    super.dispose();
  }

  Future<void> _browse() async {
    final p = await _ws.pickFolder();
    if (p != null) await _ws.setDir(p);
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('SAVE FOLDER', style: _head),
          const SizedBox(height: 8),
          Text(
            wbKeys('Save (Ctrl+S) writes new circuits here. The Files tab lists '
                'what is inside.'),
            style: const TextStyle(color: kWbDim, fontSize: 12, height: 1.4),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _text,
            style: const TextStyle(color: kWbText, fontSize: 13),
            decoration: InputDecoration(
              isDense: true,
              border: const OutlineInputBorder(),
              enabledBorder: const OutlineInputBorder(
                borderSide: BorderSide(color: kWbBorder),
              ),
              suffixIcon: IconButton(
                tooltip: 'Browse...',
                icon: const Icon(Icons.folder_open, size: 18),
                onPressed: _browse,
              ),
            ),
            onSubmitted: (v) => _ws.setDir(v),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              TextButton(
                onPressed: () => _ws.setDir(_text.text),
                child: const Text('Use this folder'),
              ),
              const SizedBox(width: 8),
              TextButton(
                onPressed: () async {
                  await _ws.ensureDir();
                },
                child: const Text('Create it'),
              ),
            ],
          ),
          const Divider(height: 24, color: kWbBorder),
        ],
      ),
    );
  }
}

/// Account side bar.
class AccountPanel extends StatelessWidget {
  const AccountPanel({super.key});

  @override
  Widget build(BuildContext context) {
    final host = VoltSimHost.isInstalled ? VoltSimHost.instance : null;
    final label = host?.accountLabel?.call();
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Row(
          children: [
            const CircleAvatar(
              radius: 22,
              backgroundColor: Color(0x3346F0A0),
              child: Icon(Icons.person_outline, color: kWbGreen),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label == null || label.isEmpty ? 'Signed in' : label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: kWbText, fontSize: 14),
                  ),
                  const SizedBox(height: 2),
                  const Text(
                    'Works offline after the first sign-in',
                    style: TextStyle(color: kWbDim, fontSize: 11.5),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 20),
        if (host?.onAccount != null)
          OutlinedButton.icon(
            onPressed: () => host!.onAccount!(context),
            icon: const Icon(Icons.logout, size: 16),
            label: const Text('Account and sign out'),
          ),
        const SizedBox(height: 12),
        const Text(
          'AI credits and cloud saves use your account. They need an '
          'internet connection; simulating does not.',
          style: TextStyle(color: kWbDim, fontSize: 12, height: 1.45),
        ),
      ],
    );
  }
}

/// Used by the shell to read a circuit file's simulator tag.
Future<String?> circuitTagOfFile(String path) async {
  final text = await readCircuitFileAtPath(path);
  if (text == null) return null;
  final m = RegExp(r'"simulator"\s*:\s*"(\w+)"').firstMatch(text);
  return m?.group(1);
}
