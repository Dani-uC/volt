import 'package:material_ui/material_ui.dart';

import '../host/platform.dart';
import 'circuit_file_io.dart' show pickCircuitFileWithPath, readCircuitFileAtPath;
import 'desktop/workspace.dart';
import 'voltsim_screen.dart';

/// Hosts VoltSim's three modes.
///
///  * Analog: the circuit solver.
///  * Digital: the event-driven logic simulator.
///  * Mixed: analog and logic parts (and mixed-signal parts such as
///    microcontrollers) on one board. Desktop only.
///
/// Every open circuit is its own screen with its own board and state (an
/// IndexedStack), so switching tabs never loses anything. A running
/// simulation is paused when you switch away from it.
///
/// On the desktop each mode can hold several circuits (editor tabs). The
/// phone keeps one circuit per mode, as before.
class SimulatorShell extends StatefulWidget {
  const SimulatorShell({
    super.key,
    this.initialMode = SimulatorMode.analog,
    this.initialCircuitJson,
    this.initialCloudId,
    this.initialCircuitName,
    this.initialPath,
  });

  final SimulatorMode initialMode;

  /// Circuit to open straight away (in [initialMode]'s simulator).
  final String? initialCircuitJson;
  final String? initialCloudId;
  final String? initialCircuitName;
  final String? initialPath;

  @override
  State<SimulatorShell> createState() => _SimulatorShellState();
}

class _SimulatorShellState extends State<SimulatorShell> {
  /// Mixed exists on desktop only.
  List<SimulatorMode> get _modes => [
    SimulatorMode.analog,
    SimulatorMode.digital,
    if (isDesktopPlatform) SimulatorMode.circuit,
  ];

  final DocsController _docs = DocsController();
  int _nextId = 1;
  final Map<int, String?> _cloudIds = {};
  final Map<SimulatorMode, int> _lastOfMode = {};

  bool get _multi => isDesktopPlatform;

  @override
  void initState() {
    super.initState();
    WorkspaceSettings.instance.load();
    _docs
      ..onNew = _newDoc
      ..onSelect = _select
      ..onClose = _close
      ..onOpenPath = _openPath
      ..onOpenDialog = _openDialog;
    final first = _modes.contains(widget.initialMode)
        ? widget.initialMode
        : SimulatorMode.analog;
    final id = _add(
      first,
      name: widget.initialCircuitName == null
          ? null
          : circuitNameOfPath(widget.initialCircuitName!),
      path: widget.initialPath,
      json: widget.initialCircuitJson,
      cloudId: widget.initialCloudId,
    );
    _docs.activeId = id;
    _lastOfMode[first] = id;
  }

  @override
  void dispose() {
    _docs.dispose();
    super.dispose();
  }

  int _add(
    SimulatorMode mode, {
    String? name,
    String? path,
    String? json,
    String? cloudId,
  }) {
    final id = _nextId++;
    _docs.docs.add(
      OpenDoc(
        id: id,
        mode: mode,
        name: name == null || name.isEmpty ? _untitled(mode) : name,
        path: path,
        json: json,
      ),
    );
    _cloudIds[id] = cloudId;
    return id;
  }

  String _untitled(SimulatorMode mode) {
    final taken = _docs.docs.map((d) => d.name).toSet();
    if (!taken.contains('Untitled circuit')) return 'Untitled circuit';
    var i = 2;
    while (taken.contains('Untitled circuit $i')) {
      i++;
    }
    return 'Untitled circuit $i';
  }

  void _activate(int id) {
    final d = _docs.byId(id);
    if (d == null) return;
    setState(() {
      _docs.activeId = id;
      _lastOfMode[d.mode] = id;
    });
    _docs.changed();
  }

  void _select(int id) => _activate(id);

  void _newDoc(SimulatorMode mode) {
    if (!_modes.contains(mode)) return;
    setState(() {
      final id = _add(mode);
      _docs.activeId = id;
      _lastOfMode[mode] = id;
    });
    _docs.changed();
  }

  Future<void> _close(int id) async {
    final d = _docs.byId(id);
    if (d == null) return;
    if (d.dirty) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text('Close "${d.name}"?'),
          content: const Text(
            'It has changes that are not saved. Save it first with Ctrl+S, '
            'or close it and lose them.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Keep open'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Close without saving'),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    setState(() {
      final sameMode = _docs.ofMode(d.mode).toList();
      final at = sameMode.indexWhere((x) => x.id == id);
      _docs.docs.removeWhere((x) => x.id == id);
      _cloudIds.remove(id);
      if (_docs.activeId == id) {
        final rest = _docs.ofMode(d.mode).toList();
        if (rest.isNotEmpty) {
          _docs.activeId = rest[at.clamp(0, rest.length - 1)].id;
        } else if (_docs.docs.isNotEmpty) {
          _docs.activeId = _docs.docs.last.id;
        } else {
          // Never leave the window empty.
          final fresh = _add(d.mode);
          _docs.activeId = fresh;
        }
        final a = _docs.active;
        if (a != null) _lastOfMode[a.mode] = a.id;
      }
    });
    _docs.changed();
  }

  /// Mode tab: go to that mode's last circuit, or start one.
  void _selectMode(SimulatorMode mode) {
    if (!_modes.contains(mode)) return;
    final last = _lastOfMode[mode];
    if (last != null && _docs.byId(last) != null) {
      _activate(last);
      return;
    }
    final existing = _docs.ofMode(mode).toList();
    if (existing.isNotEmpty) {
      _activate(existing.first.id);
    } else {
      _newDoc(mode);
    }
  }

  /// Phone toolbar button: flips between analog and digital.
  void _switch() {
    final cur = _docs.active?.mode ?? SimulatorMode.analog;
    _selectMode(
      cur == SimulatorMode.analog ? SimulatorMode.digital : SimulatorMode.analog,
    );
  }

  SimulatorMode _modeOfTag(String? tag) => switch (tag) {
    'digital' => SimulatorMode.digital,
    'circuit' => SimulatorMode.circuit,
    _ => SimulatorMode.analog,
  };

  Future<void> _openDialog() async {
    final r = await pickCircuitFileWithPath();
    if (r == null || !mounted) return;
    _openText(r.path, r.text);
  }

  Future<void> _openPath(String path) async {
    // Already open: just show it.
    for (final d in _docs.docs) {
      if (d.path == path) {
        _activate(d.id);
        return;
      }
    }
    final text = await readCircuitFileAtPath(path);
    if (text == null || !mounted) return;
    _openText(path, text);
  }

  void _openText(String path, String text) {
    for (final d in _docs.docs) {
      if (d.path == path) {
        _activate(d.id);
        return;
      }
    }
    final tag = RegExp(r'"simulator"\s*:\s*"(\w+)"').firstMatch(text)?.group(1);
    var mode = _modeOfTag(tag);
    if (!_modes.contains(mode)) mode = SimulatorMode.analog;
    setState(() {
      final id = _add(mode, name: circuitNameOfPath(path), path: path, json: text);
      _docs.activeId = id;
      _lastOfMode[mode] = id;
    });
    _docs.changed();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _docs,
      builder: (context, _) {
        final list = _docs.docs;
        final idx = list.indexWhere((d) => d.id == _docs.activeId);
        return IndexedStack(
          index: idx < 0 ? 0 : idx,
          children: [
            for (final d in list)
              VoltSimScreen(
                key: ValueKey(d.id),
                mode: d.mode,
                isActive: d.id == _docs.activeId,
                onSwitchSimulator: _switch,
                onSelectMode: _selectMode,
                availableModes: _modes,
                docs: _multi ? _docs : null,
                docId: d.id,
                initialPath: d.path,
                initialCircuitJson: d.json,
                initialCloudId: _cloudIds[d.id],
                initialCircuitName: d.name,
              ),
          ],
        );
      },
    );
  }
}
