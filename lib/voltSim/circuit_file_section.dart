import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../community/community_models.dart' show PostType;
import '../community/image_tools.dart' show compressCircuitPicture;
import '../community/shared_circuit.dart';
import '../community/volt_composer_sheet.dart';
import 'canvas_capture.dart';
import 'circuit_cloud.dart';
import 'circuit_crop_screen.dart';
import 'circuit_file_io.dart';
import 'circuit_model.dart';
import 'circuit_serializer.dart';
import 'local_circuits.dart';
import 'sound_service.dart';

/// Where the circuit currently on a board was opened from / last saved to,
/// so "Save changes" can write back to it. Kept per board (not in the
/// widget) because the settings drawer is rebuilt every time it opens.
class _CircuitSource {
  _CircuitSource({required this.cloudId, required this.name});
  final String cloudId;
  String name;
}

final Expando<_CircuitSource> _sources = Expando<_CircuitSource>('source');

/// Remember that [board]'s circuit came from the cloud circuit [cloudId], so
/// "Save changes" writes back to it (used when the lab screen opens one).
void rememberCircuitSource(CircuitBoard board, String cloudId, String name) {
  _sources[board] = _CircuitSource(cloudId: cloudId, name: name);
}

/// The cloud circuit [board] was opened from / saved to: (id, name).
(String, String)? circuitSourceOf(CircuitBoard board) {
  final s = _sources[board];
  return s == null ? null : (s.cloudId, s.name);
}

/// Save / open the circuit as a JSON file, or copy / paste it as JSON text,
/// or keep it in the cloud. A circuit opened from (or saved to) the cloud is
/// remembered, so edits can be saved back with one tap.
class CircuitFileSection extends StatefulWidget {
  const CircuitFileSection({
    super.key,
    required this.board,
    required this.onLoaded,
    this.simulator = kSimulatorAnalog,
    this.catalogue,
  });

  final CircuitBoard board;

  /// Called after a circuit has replaced the board; [center] is the middle
  /// of the loaded circuit in grid units (null if it was empty).
  final void Function(Offset? center) onLoaded;

  /// Which simulator this board belongs to; tagged into saved circuits and
  /// checked when loading.
  final String simulator;

  /// Parts that may be loaded (defaults to the analog palette).
  final List<ComponentDef>? catalogue;

  static const _border = Color(0xFF232A35);
  static const _text = Color(0xFFE7ECF2);
  static const _textDim = Color(0xFF7C8798);
  static const _phosphor = Color(0xFF46F0A0);

  @override
  State<CircuitFileSection> createState() => _CircuitFileSectionState();
}

class _CircuitFileSectionState extends State<CircuitFileSection> {
  CircuitBoard get board => widget.board;

  /// The remembered source, or null when there is none or the canvas has
  /// since been cleared.
  _CircuitSource? get _source =>
      board.components.isEmpty ? null : _sources[board];

  void _toast(String message, {ScaffoldMessengerState? via}) {
    if (via == null && !mounted) return;
    (via ?? ScaffoldMessenger.of(context))
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  String _fileName() {
    final t = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    final prefix = widget.simulator == kSimulatorDigital
        ? 'voltsim_digital'
        : 'voltsim_circuit';
    return '${prefix}_${t.year}${two(t.month)}${two(t.day)}_'
        '${two(t.hour)}${two(t.minute)}${two(t.second)}.json';
  }

  /// Parses [text] and, if it is a valid circuit, replaces the board.
  /// [source] (when given) is remembered for "Save changes".
  bool _load(String text, {_CircuitSource? source}) {
    // Loading closes the drawer, which may unmount this widget, so grab the
    // messenger first.
    final messenger = ScaffoldMessenger.of(context);
    try {
      final doc = decodeCircuit(
        text,
        catalogue: widget.catalogue,
        simulator: widget.simulator,
      );
      SoundService.instance.quietly(
        () => board.loadCircuit(
          newComponents: doc.components,
          newWires: doc.wires,
          nextId: doc.nextId,
          notes: doc.notes,
        ),
      );
      SoundService.instance.play(Sfx.load);
      _sources[board] = source;
      widget.onLoaded(doc.center);
      if (mounted) setState(() {});
      _toast(
        'Circuit loaded: ${doc.components.length} parts, '
        '${doc.wires.length} wires. Undo restores your previous circuit.',
        via: messenger,
      );
      return true;
    } on CircuitFormatException catch (e) {
      _toast("Couldn't load circuit: ${e.message}", via: messenger);
    } catch (_) {
      _toast("Couldn't load circuit: the data is damaged.", via: messenger);
    }
    return false;
  }

  Future<void> _saveFile() async {
    if (board.components.isEmpty) {
      _toast('The canvas is empty — nothing to save.');
      return;
    }
    try {
      final json = encodeCircuit(board, simulator: widget.simulator);
      final saved = await saveCircuitFile(json, fileName: _fileName());
      if (saved != null) {
        SoundService.instance.play(Sfx.save);
        // Keep a copy on the device so the lab screen can list it.
        await LocalCircuits.save(
          name: saved.replaceAll(RegExp(r'\.json$'), ''),
          json: json,
          simulator: widget.simulator,
          componentCount: board.components.length,
        );
      }
      if (mounted && saved != null) _toast('Saved $saved (also listed in the lab)');
    } catch (_) {
      if (mounted) _toast("Couldn't save the file.");
    }
  }

  Future<void> _openFile() async {
    try {
      final text = await pickCircuitFile();
      if (text == null || !mounted) return;
      _load(text);
    } catch (_) {
      if (mounted) _toast("Couldn't read that file.");
    }
  }

  Future<void> _copy() async {
    if (board.components.isEmpty) {
      _toast('The canvas is empty — nothing to copy.');
      return;
    }
    await Clipboard.setData(
      ClipboardData(text: encodeCircuit(board, simulator: widget.simulator)),
    );
    if (mounted) _toast('Circuit JSON copied to clipboard.');
  }

  Future<void> _paste() async {
    final clip = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted) return;
    final text = await showDialog<String>(
      context: context,
      builder: (_) => _PasteDialog(initialText: clip?.text ?? ''),
    );
    if (text == null || !mounted) return;
    _load(text);
  }

  /// Save under a (new) name; an existing name is replaced.
  Future<void> _saveCloud() async {
    final blocked = CloudCircuits.unavailableReason;
    if (blocked != null) {
      _toast(blocked);
      return;
    }
    if (board.components.isEmpty) {
      _toast('The canvas is empty — nothing to save.');
      return;
    }
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _NameDialog(initialName: _source?.name ?? 'My circuit'),
    );
    if (name == null || !mounted) return;
    try {
      final result = await CloudCircuits.save(
        name,
        board,
        simulator: widget.simulator,
      );
      _sources[board] = _CircuitSource(cloudId: result.id, name: name);
      SoundService.instance.play(Sfx.save);
      if (mounted) {
        setState(() {});
        _toast(
          result.replaced
              ? 'Updated "$name" in the cloud.'
              : 'Saved "$name" to the cloud.',
        );
      }
    } catch (e) {
      if (mounted) _toast(CloudCircuits.describeError(e));
    }
  }

  /// Write the current edits back to the circuit that was opened.
  Future<void> _saveChanges() async {
    final source = _source;
    if (source == null) return _saveCloud();
    final blocked = CloudCircuits.unavailableReason;
    if (blocked != null) {
      _toast(blocked);
      return;
    }
    try {
      final ok = await CloudCircuits.update(
        source.cloudId,
        source.name,
        board,
        simulator: widget.simulator,
      );
      if (ok) SoundService.instance.play(Sfx.save);
      if (!mounted) return;
      if (ok) {
        _toast('Saved changes to "${source.name}".');
      } else {
        // The original was deleted elsewhere: fall back to a fresh save.
        _sources[board] = null;
        setState(() {});
        _toast('"${source.name}" no longer exists. Save it again.');
      }
    } catch (e) {
      if (mounted) _toast(CloudCircuits.describeError(e));
    }
  }

  Future<void> _openCloud() async {
    final blocked = CloudCircuits.unavailableReason;
    if (blocked != null) {
      _toast(blocked);
      return;
    }
    final picked = await showDialog<CloudCircuit>(
      context: context,
      builder: (_) => const _CloudListDialog(),
    );
    if (picked == null || !mounted) return;
    try {
      final text = await CloudCircuits.loadJson(picked.id);
      if (!mounted) return;
      _load(
        text,
        source: _CircuitSource(cloudId: picked.id, name: picked.name),
      );
    } catch (e) {
      if (mounted) _toast(CloudCircuits.describeError(e));
    }
  }

  /// Shares the circuit: the learner crops a picture of the canvas (or shares
  /// just the link), then the community composer opens with the picture, the
  /// "Open in VoltSim" link and a description.
  Future<void> _shareToCommunity() async {
    final blocked = SharedCircuits.unavailableReason;
    if (blocked != null) {
      _toast(blocked);
      return;
    }
    if (board.components.isEmpty) {
      _toast('The canvas is empty — nothing to share.');
      return;
    }
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _NameDialog(initialName: _source?.name ?? 'My circuit'),
    );
    if (name == null || !mounted) return;
    final kind = await showModalBottomSheet<_ShareMedia>(
      context: context,
      backgroundColor: const Color(0xFF1A1F29),
      builder: (_) => const _ShareMediaSheet(),
    );
    if (kind == null || !mounted) return;

    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    final scope = CanvasCaptureScope.maybeOf(context);

    // ---- picture first, so a cancelled crop uploads nothing ----
    var images = <Uint8List>[];
    if (kind == _ShareMedia.picture) {
      if (scope == null) {
        _toast("The canvas can't be captured here.", via: messenger);
        return;
      }
      scope.closeDrawers();
      // Let the drawer slide away so the learner sees what is captured.
      await Future<void>.delayed(const Duration(milliseconds: 300));
      final png = await captureCanvasPng(scope.boundaryKey);
      if (png == null || !navigator.mounted) return;
      final cropped = await navigator.push<Uint8List>(
        MaterialPageRoute<Uint8List>(
          fullscreenDialog: true,
          builder: (_) => CircuitCropScreen(png: png),
        ),
      );
      if (cropped == null) return;
      try {
        images = [await compressCircuitPicture(cropped)];
      } catch (e) {
        _toast("Couldn't prepare the picture: $e", via: messenger);
        return;
      }
    }

    String id;
    try {
      id = await SharedCircuits.share(
        board,
        name: name,
        simulator: widget.simulator,
      );
    } catch (e) {
      _toast("Couldn't share the circuit: $e", via: messenger);
      return;
    }
    if (!navigator.mounted) return;
    final posted = await VoltComposerSheet.show(
      navigator.context,
      type: PostType.discussion,
      sharedCircuitId: id,
      initialTitle: name,
      initialBody: 'Here is my circuit. Open it in VoltSim from the post and '
          'run it. What would you improve?',
      initialImages: images,
    );
    if (posted) {
      _toast('Shared with the community.', via: messenger);
    }
  }

  Widget _button(IconData icon, String label, VoidCallback onPressed) {
    return OutlinedButton.icon(
      onPressed: onPressed,
      icon: Icon(icon, size: 18, color: CircuitFileSection._phosphor),
      label: Text(
        label,
        style: const TextStyle(color: CircuitFileSection._text, fontSize: 13),
      ),
      style: OutlinedButton.styleFrom(
        side: const BorderSide(color: CircuitFileSection._border),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final source = _source;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (source != null) ...[
          Text(
            'Editing "${source.name}"',
            style: const TextStyle(
              color: CircuitFileSection._textDim,
              fontSize: 12,
            ),
          ),
          const SizedBox(height: 6),
          FilledButton.icon(
            onPressed: _saveChanges,
            icon: const Icon(Icons.cloud_done_outlined, size: 18),
            label: const Text('Save changes'),
          ),
          const SizedBox(height: 8),
        ],
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _button(Icons.save_alt, 'Save file', _saveFile),
            _button(Icons.folder_open, 'Open file', _openFile),
            _button(Icons.copy, 'Copy JSON', _copy),
            _button(Icons.paste, 'Paste JSON', _paste),
            _button(
              Icons.cloud_upload_outlined,
              source != null ? 'Save as new…' : 'Save to cloud',
              _saveCloud,
            ),
            _button(
              Icons.cloud_download_outlined,
              'My cloud circuits',
              _openCloud,
            ),
            _button(
              Icons.groups_outlined,
              'Share to community',
              _shareToCommunity,
            ),
          ],
        ),
      ],
    );
  }
}

class _PasteDialog extends StatefulWidget {
  const _PasteDialog({required this.initialText});
  final String initialText;

  @override
  State<_PasteDialog> createState() => _PasteDialogState();
}

class _PasteDialogState extends State<_PasteDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialText,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: const Color(0xFF1A1F29),
      title: const Text(
        'Load circuit from JSON',
        style: TextStyle(color: CircuitFileSection._text, fontSize: 16),
      ),
      content: SizedBox(
        width: 320,
        child: TextField(
          controller: _controller,
          maxLines: 10,
          minLines: 6,
          style: const TextStyle(
            color: CircuitFileSection._text,
            fontFamily: 'monospace',
            fontSize: 11,
          ),
          decoration: const InputDecoration(
            hintText: 'Paste circuit JSON here',
            border: OutlineInputBorder(),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, _controller.text),
          child: const Text('Load'),
        ),
      ],
    );
  }
}

class _NameDialog extends StatefulWidget {
  const _NameDialog({required this.initialName});
  final String initialName;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialName,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _controller.text.trim();
    if (name.isEmpty) return;
    Navigator.pop(context, name);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: const Color(0xFF1A1F29),
      title: const Text(
        'Save to cloud',
        style: TextStyle(color: CircuitFileSection._text, fontSize: 16),
      ),
      content: TextField(
        controller: _controller,
        autofocus: true,
        maxLength: 60,
        style: const TextStyle(color: CircuitFileSection._text),
        decoration: const InputDecoration(
          labelText: 'Circuit name',
          helperText: 'Using an existing name replaces that circuit.',
        ),
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        TextButton(onPressed: _submit, child: const Text('Save')),
      ],
    );
  }
}

/// Lists the user's cloud circuits; tapping one pops its id, the bin deletes.
class _CloudListDialog extends StatefulWidget {
  const _CloudListDialog();

  @override
  State<_CloudListDialog> createState() => _CloudListDialogState();
}

class _CloudListDialogState extends State<_CloudListDialog> {
  late Future<List<CloudCircuit>> _future = CloudCircuits.list();

  void _reload() => setState(() => _future = CloudCircuits.list());

  Future<void> _delete(CloudCircuit circuit) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1A1F29),
        title: Text(
          'Delete "${circuit.name}"?',
          style: const TextStyle(color: CircuitFileSection._text, fontSize: 16),
        ),
        content: const Text('This cannot be undone.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    try {
      await CloudCircuits.delete(circuit.id);
      if (mounted) _reload();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(CloudCircuits.describeError(e))),
        );
      }
    }
  }

  String _subtitle(CloudCircuit c) {
    final parts = '${c.componentCount} parts';
    final t = c.updatedAt;
    if (t == null) return parts;
    String two(int v) => v.toString().padLeft(2, '0');
    return '$parts · ${t.year}-${two(t.month)}-${two(t.day)} '
        '${two(t.hour)}:${two(t.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: const Color(0xFF1A1F29),
      title: const Text(
        'My cloud circuits',
        style: TextStyle(color: CircuitFileSection._text, fontSize: 16),
      ),
      content: SizedBox(
        width: 320,
        height: 320,
        child: FutureBuilder<List<CloudCircuit>>(
          future: _future,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snapshot.hasError) {
              return Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      CloudCircuits.describeError(snapshot.error!),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 12),
                    TextButton(onPressed: _reload, child: const Text('Retry')),
                  ],
                ),
              );
            }
            final items = snapshot.data ?? const <CloudCircuit>[];
            if (items.isEmpty) {
              return const Center(child: Text('No saved circuits yet.'));
            }
            return ListView.builder(
              itemCount: items.length,
              itemBuilder: (context, i) {
                final c = items[i];
                return ListTile(
                  title: Text(
                    c.name,
                    style: const TextStyle(color: CircuitFileSection._text),
                  ),
                  subtitle: Text(_subtitle(c)),
                  onTap: () => Navigator.pop(context, c),
                  trailing: IconButton(
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () => _delete(c),
                  ),
                );
              },
            );
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    );
  }
}


enum _ShareMedia { picture, linkOnly }

/// "What goes in the post?" — a cropped picture, or the link only.
class _ShareMediaSheet extends StatelessWidget {
  const _ShareMediaSheet();

  @override
  Widget build(BuildContext context) {
    Widget option(_ShareMedia v, IconData icon, String title, String sub) =>
        ListTile(
          leading: Icon(icon, color: CircuitFileSection._phosphor),
          title: Text(title,
              style: const TextStyle(
                  color: CircuitFileSection._text,
                  fontWeight: FontWeight.w700)),
          subtitle: Text(sub,
              style: const TextStyle(color: CircuitFileSection._textDim)),
          onTap: () => Navigator.of(context).pop(v),
        );
    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 18, 20, 6),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Add to your post',
                style: TextStyle(
                  color: CircuitFileSection._text,
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
          option(_ShareMedia.picture, Icons.crop_rounded, 'Picture',
              'Crop a picture of your circuit on the canvas'),
          option(_ShareMedia.linkOnly, Icons.link_rounded, 'Link only',
              'Just the "Open in VoltSim" link'),
          const SizedBox(height: 8),
        ],
      ),
    );
  }
}
