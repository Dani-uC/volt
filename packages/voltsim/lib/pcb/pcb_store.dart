import 'dart:convert';
import 'dart:io';

import '../voltSim/desktop/workspace.dart';
import 'pcb_layout.dart';

/// Board files (.voltpcb) live in the workspace folder beside the circuits.
class PcbStore {
  PcbStore._();

  static String _clean(String name) {
    final s = name.replaceAll(RegExp(r'[^A-Za-z0-9 ._-]+'), '_').trim();
    return s.isEmpty ? 'circuit' : s;
  }

  static Future<File> _file(String name) async {
    await WorkspaceSettings.instance.load();
    final d = await WorkspaceSettings.instance.ensureDir();
    return File('${d.path}${Platform.pathSeparator}${_clean(name)}.voltpcb');
  }

  static Future<Map<String, dynamic>?> load(String name) async {
    try {
      final f = await _file(name);
      if (!await f.exists()) return null;
      final v = jsonDecode(await f.readAsString());
      return v is Map<String, dynamic> ? v : null;
    } catch (_) {
      return null;
    }
  }

  /// Returns the path written.
  static Future<String> save(String name, PcbLayout layout) async {
    final f = await _file(name);
    await f.writeAsString(
      const JsonEncoder.withIndent('  ').convert(layout.toJson()),
      flush: true,
    );
    return f.path;
  }
}
