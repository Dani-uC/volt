import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';

/// File extension for saved circuits (both the phone and the desktop app).
/// Older files saved as `.json` still open: the content is the same.
const String kCircuitFileExtension = 'voltsim';

/// Lets the user choose where to save [json]. Returns the file name that was
/// saved, or null if they cancelled.
Future<String?> saveCircuitFile(String json, {required String fileName}) async {
  final bytes = Uint8List.fromList(utf8.encode(json));
  final result = await FilePicker.saveFile(
    dialogTitle: 'Save circuit',
    fileName: fileName,
    bytes: bytes,
  );
  if (result == null) return null;

  // Desktop pickers only return the chosen path; write the file ourselves.
  // Linux and Windows dialogs do not add an extension, so make sure the file
  // ends in .voltsim (a name the user typed with .json is respected).
  if (_isDesktop && result.scheme == 'file') {
    var path = result.toFilePath();
    final lower = path.toLowerCase();
    if (!lower.endsWith('.$kCircuitFileExtension') && !lower.endsWith('.json')) {
      path = '$path.$kCircuitFileExtension';
    }
    await File(path).writeAsBytes(bytes, flush: true);
    return _chosenName(Uri.file(path)) ?? fileName;
  }
  // Return the name the user actually chose in the save dialog (they may have
  // renamed the suggested one), not the generated suggestion.
  return _chosenName(result) ?? fileName;
}

String? _chosenName(Uri uri) {
  try {
    var raw = uri.scheme == 'file' ? uri.toFilePath() : uri.path;
    raw = Uri.decodeComponent(raw);
    // Android content URIs look like .../document/primary:Download/name.json
    final cut = raw.lastIndexOf(RegExp(r'[/\\:]'));
    final name = (cut >= 0 ? raw.substring(cut + 1) : raw).trim();
    if (name.isEmpty || RegExp(r'^\d+$').hasMatch(name)) return null;
    return name;
  } catch (_) {
    return null;
  }
}

/// Lets the user pick a circuit file and returns its text, or null if they
/// cancelled.
Future<String?> pickCircuitFile() async {
  // Desktop dialogs can filter by extension. Android pickers cannot filter on
  // an unknown extension like .voltsim, so the phone shows every file.
  final file = _isDesktop
      ? await FilePicker.pickFile(
          type: FileType.custom,
          allowedExtensions: const [kCircuitFileExtension, 'json'],
        )
      : await FilePicker.pickFile();
  if (file == null) return null;
  final bytes = await file.readAsBytes();
  return utf8.decode(bytes, allowMalformed: true);
}

/// Reads a circuit file from [path] (used when the desktop app is started by
/// double-clicking a .voltsim file). Returns null when it is not a circuit
/// file or cannot be read.
Future<String?> readCircuitFileAtPath(String path) async {
  final lower = path.toLowerCase();
  if (!lower.endsWith('.$kCircuitFileExtension') && !lower.endsWith('.json')) {
    return null;
  }
  try {
    return utf8.decode(await File(path).readAsBytes(), allowMalformed: true);
  } catch (_) {
    return null;
  }
}

bool get _isDesktop =>
    !kIsWeb && (Platform.isLinux || Platform.isWindows || Platform.isMacOS);

/// Desktop "Save As": asks where to save and returns the full path written,
/// or null if the user cancelled.
Future<String?> saveCircuitFileAs(String json, {required String fileName}) async {
  final bytes = Uint8List.fromList(utf8.encode(json));
  final result = await FilePicker.saveFile(
    dialogTitle: 'Save circuit as',
    fileName: fileName,
    bytes: bytes,
  );
  if (result == null || result.scheme != 'file') return null;
  var path = result.toFilePath();
  final lower = path.toLowerCase();
  if (!lower.endsWith('.$kCircuitFileExtension') && !lower.endsWith('.json')) {
    path = '$path.$kCircuitFileExtension';
  }
  await File(path).writeAsBytes(bytes, flush: true);
  return path;
}

/// Desktop "Open": the chosen file's path and text, or null if cancelled.
Future<({String path, String text})?> pickCircuitFileWithPath() async {
  final file = await FilePicker.pickFile(
    type: FileType.custom,
    allowedExtensions: const [kCircuitFileExtension, 'json'],
  );
  final path = file?.path;
  if (file == null || path == null) return null;
  final text = utf8.decode(await File(path).readAsBytes(), allowMalformed: true);
  return (path: path, text: text);
}
