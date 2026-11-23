import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'circuit_cloud.dart';
import 'circuit_file_io.dart';
import 'circuit_model.dart';
import 'circuit_serializer.dart';

/// Save / open the circuit as a JSON file, or copy / paste it as JSON text.
class CircuitFileSection extends StatelessWidget {
  const CircuitFileSection({
    super.key,
    required this.board,
    required this.onLoaded,
  });

  final CircuitBoard board;

  /// Called after a circuit has replaced the board; [center] is the middle
  /// of the loaded circuit in grid units (null if it was empty).
  final void Function(Offset? center) onLoaded;

  static const _border = Color(0xFF232A35);
  static const _text = Color(0xFFE7ECF2);
  static const _phosphor = Color(0xFF46F0A0);

  void _toast(BuildContext context, String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  String _fileName() {
    final t = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    return 'voltsim_circuit_${t.year}${two(t.month)}${two(t.day)}_'
        '${two(t.hour)}${two(t.minute)}${two(t.second)}.json';
  }

  /// Parses [text] and, if it is a valid circuit, replaces the board.
  bool _load(BuildContext context, String text) {
    try {
      final doc = decodeCircuit(text);
      board.loadCircuit(
        newComponents: doc.components,
        newWires: doc.wires,
        nextId: doc.nextId,
      );
      onLoaded(doc.center);
      _toast(
        context,
        'Circuit loaded: ${doc.components.length} parts, '
        '${doc.wires.length} wires. Undo restores your previous circuit.',
      );
      return true;
    } on CircuitFormatException catch (e) {
      _toast(context, "Couldn't load circuit: ${e.message}");
    } catch (_) {
      _toast(context, "Couldn't load circuit: the data is damaged.");
    }
    return false;
  }

  Future<void> _saveFile(BuildContext context) async {
    if (board.components.isEmpty) {
      _toast(context, 'The canvas is empty — nothing to save.');
      return;
    }
    try {
      final saved = await saveCircuitFile(
        encodeCircuit(board),
        fileName: _fileName(),
      );
      if (context.mounted && saved != null) {
        _toast(context, 'Saved $saved');
      }
    } catch (_) {
      if (context.mounted) _toast(context, "Couldn't save the file.");
    }
  }

  Future<void> _openFile(BuildContext context) async {
    try {
      final text = await pickCircuitFile();
      if (text == null || !context.mounted) return;
      _load(context, text);
    } catch (_) {
      if (context.mounted) _toast(context, "Couldn't read that file.");
    }
  }

  Future<void> _copy(BuildContext context) async {
    if (board.components.isEmpty) {
      _toast(context, 'The canvas is empty — nothing to copy.');
      return;
    }
    await Clipboard.setData(ClipboardData(text: encodeCircuit(board)));
    if (context.mounted) _toast(context, 'Circuit JSON copied to clipboard.');
  }

  Future<void> _paste(BuildContext context) async {
    final clip = await Clipboard.getData(Clipboard.kTextPlain);
    if (!context.mounted) return;
    final text = await showDialog<String>(
      context: context,
      builder: (_) => _PasteDialog(initialText: clip?.text ?? ''),
    );
    if (text == null || !context.mounted) return;
    _load(context, text);
  }

  Future<void> _saveCloud(BuildContext context) async {
    final blocked = CloudCircuits.unavailableReason;
    if (blocked != null) {
      _toast(context, blocked);
      return;
    }
    if (board.components.isEmpty) {
      _toast(context, 'The canvas is empty — nothing to save.');
      return;
    }
    final name = await showDialog<String>(
      context: context,
      builder: (_) => const _NameDialog(),
    );
    if (name == null || !context.mounted) return;
    try {
      final replaced = await CloudCircuits.save(name, board);
      if (context.mounted) {
        _toast(
          context,
          replaced
              ? 'Updated "$name" in the cloud.'
              : 'Saved "$name" to the cloud.',
        );
      }
    } catch (e) {
      if (context.mounted) _toast(context, CloudCircuits.describeError(e));
    }
  }

  Future<void> _openCloud(BuildContext context) async {
    final blocked = CloudCircuits.unavailableReason;
    if (blocked != null) {
      _toast(context, blocked);
      return;
    }
    final id = await showDialog<String>(
      context: context,
      builder: (_) => const _CloudListDialog(),
    );
    if (id == null || !context.mounted) return;
    try {
      final text = await CloudCircuits.loadJson(id);
      if (!context.mounted) return;
      _load(context, text);
    } catch (e) {
      if (context.mounted) _toast(context, CloudCircuits.describeError(e));
    }
  }

  Widget _button(IconData icon, String label, VoidCallback onPressed) {
    return OutlinedButton.icon(
      onPressed: onPressed,
      icon: Icon(icon, size: 18, color: _phosphor),
      label: Text(label, style: const TextStyle(color: _text, fontSize: 13)),
      style: OutlinedButton.styleFrom(
        side: const BorderSide(color: _border),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        _button(Icons.save_alt, 'Save file', () => _saveFile(context)),
        _button(Icons.folder_open, 'Open file', () => _openFile(context)),
        _button(Icons.copy, 'Copy JSON', () => _copy(context)),
        _button(Icons.paste, 'Paste JSON', () => _paste(context)),
        _button(
          Icons.cloud_upload_outlined,
          'Save to cloud',
          () => _saveCloud(context),
        ),
        _button(
          Icons.cloud_download_outlined,
          'My cloud circuits',
          () => _openCloud(context),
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
  const _NameDialog();

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  final TextEditingController _controller = TextEditingController(
    text: 'My circuit',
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
                  onTap: () => Navigator.pop(context, c.id),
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
