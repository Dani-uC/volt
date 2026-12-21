import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

import '../../ic/custom_ic.dart';
import '../circuit_file_io.dart' show kCircuitFileExtension;
import 'workspace.dart';

/// Reads and writes custom ICs (.voltic) in the workspace's ICs folder.
class IcStore {
  IcStore._();

  static Future<Directory> dir() async {
    await WorkspaceSettings.instance.load();
    final d = Directory(
      '${WorkspaceSettings.instance.dir}${Platform.pathSeparator}ICs',
    );
    if (!await d.exists()) await d.create(recursive: true);
    return d;
  }

  static String _fileName(String name) => '$name.$kIcFileExtension';

  /// Loads every IC in the folder into the library. Bad files are skipped.
  static Future<void> loadAll() async {
    try {
      final d = await dir();
      final found = <CustomIc>[];
      await for (final e in d.list(followLinks: false)) {
        if (e is! File || !e.path.toLowerCase().endsWith('.$kIcFileExtension')) {
          continue;
        }
        try {
          found.add(CustomIc.decode(await e.readAsString()));
        } catch (_) {}
      }
      CustomIcLibrary.instance.putAll(found);
    } catch (_) {}
  }

  static Future<String> save(CustomIc ic) async {
    final d = await dir();
    final path = '${d.path}${Platform.pathSeparator}${_fileName(ic.name)}';
    await File(path).writeAsString(ic.encode(), flush: true);
    CustomIcLibrary.instance.put(ic);
    return path;
  }

  static Future<void> delete(CustomIc ic) async {
    final d = await dir();
    final f = File('${d.path}${Platform.pathSeparator}${_fileName(ic.name)}');
    if (await f.exists()) await f.delete();
    CustomIcLibrary.instance.remove(ic.name);
  }

  /// "Import IC...": pick a .voltic file, copy it into the folder, add it.
  static Future<CustomIc?> importFile() async {
    final file = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: const [kIcFileExtension, 'json'],
    );
    final path = file?.path;
    if (file == null || path == null) return null;
    final ic = CustomIc.decode(
      utf8.decode(await File(path).readAsBytes(), allowMalformed: true),
    );
    await save(ic);
    return ic;
  }

  /// "Export IC...": asks where to write the .voltic file. Returns the path.
  static Future<String?> export(CustomIc ic) async {
    final bytes = Uint8List.fromList(utf8.encode(ic.encode()));
    final result = await FilePicker.saveFile(
      dialogTitle: 'Export IC',
      fileName: _fileName(ic.name),
      bytes: bytes,
    );
    if (result == null || result.scheme != 'file') return null;
    var path = result.toFilePath();
    if (!path.toLowerCase().endsWith('.$kIcFileExtension')) {
      path = '$path.$kIcFileExtension';
    }
    await File(path).writeAsBytes(bytes, flush: true);
    return path;
  }

  /// Writes the IC's circuit as a normal circuit file so it can be opened in
  /// a tab and edited. Saving it again as an IC with the same name replaces
  /// the IC. Returns the file's path.
  static Future<String> writeSource(CustomIc ic) async {
    final d = await dir();
    final path =
        '${d.path}${Platform.pathSeparator}${ic.name} (source).$kCircuitFileExtension';
    await File(path).writeAsString(
      const JsonEncoder.withIndent('  ').convert(ic.circuit),
      flush: true,
    );
    return path;
  }
}
