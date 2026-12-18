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
  if (!kIsWeb &&
      (Platform.isLinux || Platform.isWindows || Platform.isMacOS) &&
      result.scheme == 'file') {
    await File(result.toFilePath()).writeAsBytes(bytes, flush: true);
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
  final file = await FilePicker.pickFile();
  if (file == null) return null;
  final bytes = await file.readAsBytes();
  return utf8.decode(bytes, allowMalformed: true);
}
