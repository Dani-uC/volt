import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../circuit_file_io.dart' show kCircuitFileExtension;
import '../voltsim_screen.dart' show SimulatorMode;

/// The folder VoltSim saves circuits to by default (desktop only). Like a
/// code editor's workspace: Save writes there without asking, and the Files
/// side bar lists what is in it. The user can point it anywhere.
class WorkspaceSettings extends ChangeNotifier {
  WorkspaceSettings._();
  static final WorkspaceSettings instance = WorkspaceSettings._();

  static const _key = 'voltsim.workspaceDir';

  String? _dir;
  bool _loaded = false;

  /// The configured folder (never null once [load] finished).
  String get dir => _dir ?? _defaultDir();

  static String _defaultDir() {
    final env = Platform.environment;
    final home = env['HOME'] ?? env['USERPROFILE'] ?? Directory.current.path;
    return '$home${Platform.pathSeparator}VoltSim';
  }

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final p = await SharedPreferences.getInstance();
      _dir = p.getString(_key);
    } catch (_) {}
    notifyListeners();
  }

  Future<void> setDir(String path) async {
    final clean = path.trim();
    if (clean.isEmpty) return;
    _dir = clean;
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(_key, clean);
    } catch (_) {}
    notifyListeners();
  }

  /// Folder picker. Returns the chosen path or null.
  Future<String?> pickFolder() async {
    try {
      final dynamic r = await FilePicker.getDirectoryPath();
      if (r == null) return null;
      return r is Uri ? r.toFilePath() : r.toString();
    } catch (_) {
      return null;
    }
  }

  Future<Directory> ensureDir() async {
    final d = Directory(dir);
    if (!await d.exists()) await d.create(recursive: true);
    return d;
  }

  /// Circuit files in the workspace folder, newest first.
  Future<List<File>> listCircuits() async {
    final d = Directory(dir);
    if (!await d.exists()) return const [];
    final files = <File>[];
    await for (final e in d.list(followLinks: false)) {
      if (e is! File) continue;
      final n = e.path.toLowerCase();
      if (n.endsWith('.$kCircuitFileExtension') || n.endsWith('.json')) {
        files.add(e);
      }
    }
    files.sort((a, b) {
      try {
        return b.lastModifiedSync().compareTo(a.lastModifiedSync());
      } catch (_) {
        return 0;
      }
    });
    return files;
  }

  /// A path in the workspace for [name] that does not overwrite anything.
  Future<String> freePathFor(String name) async {
    await ensureDir();
    final base = safeFileName(name);
    var candidate = '$dir${Platform.pathSeparator}$base.$kCircuitFileExtension';
    var i = 2;
    while (await File(candidate).exists()) {
      candidate = '$dir${Platform.pathSeparator}$base $i.$kCircuitFileExtension';
      i++;
    }
    return candidate;
  }
}

/// Letters, digits, spaces and `. _ -` only; the rest becomes a space.
String safeFileName(String name) {
  var n = name.replaceAll(RegExp(r'[^\p{L}\p{N} ._-]', unicode: true), ' ');
  n = n.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (n.toLowerCase().endsWith('.$kCircuitFileExtension')) {
    n = n.substring(0, n.length - kCircuitFileExtension.length - 1).trim();
  }
  return n.isEmpty ? 'Untitled circuit' : n;
}

/// File name without folder or extension.
String circuitNameOfPath(String path) {
  final cut = path.lastIndexOf(RegExp(r'[/\\]'));
  var n = cut >= 0 ? path.substring(cut + 1) : path;
  final dot = n.lastIndexOf('.');
  if (dot > 0) n = n.substring(0, dot);
  return n;
}

/// One open circuit (an editor tab).
class OpenDoc {
  OpenDoc({
    required this.id,
    required this.mode,
    required this.name,
    this.path,
    this.json,
  });

  final int id;
  final SimulatorMode mode;
  String name;

  /// Where it is saved (null = never saved).
  String? path;
  bool dirty = false;

  /// Text to load when the tab is first built.
  final String? json;
}

/// The list of open circuits, shared by the shell (which builds a screen per
/// document) and the workbench (tabs, Files side bar). The shell fills in
/// the callbacks.
class DocsController extends ChangeNotifier {
  final List<OpenDoc> docs = [];
  int? activeId;

  void Function(SimulatorMode mode)? onNew;
  void Function(int id)? onSelect;
  void Function(int id)? onClose;
  void Function(String path)? onOpenPath;
  VoidCallback? onOpenDialog;

  OpenDoc? get active {
    for (final d in docs) {
      if (d.id == activeId) return d;
    }
    return null;
  }

  OpenDoc? byId(int id) {
    for (final d in docs) {
      if (d.id == id) return d;
    }
    return null;
  }

  Iterable<OpenDoc> ofMode(SimulatorMode m) => docs.where((d) => d.mode == m);

  void changed() => notifyListeners();

  void update(int id, {String? name, String? path, bool? dirty}) {
    final d = byId(id);
    if (d == null) return;
    var changed = false;
    if (name != null && name != d.name) {
      d.name = name;
      changed = true;
    }
    if (path != null && path != d.path) {
      d.path = path;
      changed = true;
    }
    if (dirty != null && dirty != d.dirty) {
      d.dirty = dirty;
      changed = true;
    }
    if (changed) notifyListeners();
  }
}
