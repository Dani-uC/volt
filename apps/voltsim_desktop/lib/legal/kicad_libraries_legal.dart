import 'dart:io';

/// Resolves the on-disk paths of the bundled KiCad component libraries and
/// legal documents installed alongside the VoltSim Desktop executable.
class KicadLibraryPaths {
  KicadLibraryPaths._({
    required this.kicadRoot,
    required this.thirdPartyLicensesFile,
    required this.eulaFile,
  });

  final Directory? kicadRoot;
  final File? thirdPartyLicensesFile;
  final File? eulaFile;

  Directory? get symbolsDir => _subdir('kicad-symbols');
  Directory? get footprintsDir => _subdir('kicad-footprints');
  Directory? get packages3dDir => _subdir('kicad-packages3D');

  Directory? _subdir(String name) {
    final root = kicadRoot;
    if (root == null) return null;
    final dir = Directory('${root.path}${Platform.pathSeparator}$name');
    return dir.existsSync() ? dir : null;
  }

  static KicadLibraryPaths resolve() {
    final exeDir = File(Platform.resolvedExecutable).parent;
    final sep = Platform.pathSeparator;

    final candidateRoots = <Directory>[
      Directory('${exeDir.path}${sep}libraries${sep}kicad'),
      Directory(
        '${exeDir.parent.path}${sep}Resources${sep}libraries${sep}kicad',
      ),
      Directory('${Directory.current.path}${sep}libraries${sep}kicad'),
    ];

    Directory? foundRoot;
    for (final dir in candidateRoots) {
      if (dir.existsSync()) {
        foundRoot = dir;
        break;
      }
    }

    File? findLegal(String filename) {
      final candidates = <File>[
        File('${exeDir.path}$sep$filename'),
        File('${exeDir.parent.path}${sep}Resources$sep$filename'),
        File('${Directory.current.path}${sep}legal$sep$filename'),
      ];
      for (final f in candidates) {
        if (f.existsSync()) return f;
      }
      return null;
    }

    return KicadLibraryPaths._(
      kicadRoot: foundRoot,
      thirdPartyLicensesFile: findLegal('THIRD_PARTY_LICENSES.txt'),
      eulaFile: findLegal('EULA.txt'),
    );
  }

  static Future<void> openFolder(Directory dir) async {
    if (!dir.existsSync()) return;
    if (Platform.isLinux) {
      await Process.start('xdg-open', [dir.path]);
    } else if (Platform.isWindows) {
      await Process.start('explorer', [dir.path]);
    } else if (Platform.isMacOS) {
      await Process.start('open', [dir.path]);
    }
  }
}
