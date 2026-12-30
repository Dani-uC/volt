import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show Offset, Rect;

import 'pcb_footprints.dart';

// =====================================================================
// Data models for KiCad schematic symbols (.kicad_sym) & library index
// =====================================================================

class KicadSymPin {
  const KicadSymPin({
    required this.number,
    required this.name,
    required this.x,
    required this.y,
    required this.angle,
    required this.length,
    required this.electricalType,
    required this.shape,
  });

  final String number;
  final String name;
  final double x;
  final double y;
  final double angle; // 0=right, 90=up, 180=left, 270=down (KiCad y-up)
  final double length;
  final String electricalType;
  final String shape;
}

sealed class KicadSymGraphic {
  const KicadSymGraphic();
}

class KicadSymRect extends KicadSymGraphic {
  const KicadSymRect(this.x1, this.y1, this.x2, this.y2);
  final double x1, y1, x2, y2;
}

class KicadSymPolyline extends KicadSymGraphic {
  const KicadSymPolyline(this.points);
  final List<Offset> points;
}

class KicadSymCircle extends KicadSymGraphic {
  const KicadSymCircle(this.cx, this.cy, this.radius);
  final double cx, cy, radius;
}

class KicadSymArc extends KicadSymGraphic {
  const KicadSymArc(this.start, this.mid, this.end);
  final Offset start, mid, end;
}

class KicadSymbol {
  const KicadSymbol({
    required this.library,
    required this.name,
    required this.referencePrefix,
    required this.value,
    required this.defaultFootprint,
    required this.datasheet,
    required this.description,
    required this.keywords,
    required this.graphics,
    required this.pins,
    required this.bounds,
  });

  final String library;
  final String name;
  final String referencePrefix;
  final String value;
  final String defaultFootprint;
  final String datasheet;
  final String description;
  final String keywords;
  final List<KicadSymGraphic> graphics;
  final List<KicadSymPin> pins;
  final Rect bounds;

  String get fullName => '$library:$name';
}

class KicadFootprintEntry {
  const KicadFootprintEntry({
    required this.library,
    required this.name,
    required this.file,
  });

  final String library;
  final String name;
  final File file;

  String get fullName => '$library:$name';
}

class KicadSymbolLibEntry {
  const KicadSymbolLibEntry({required this.name, required this.file});
  final String name;
  final File file;
}

// =====================================================================
// Clean-room S-expression tokenizer & tree parser
// =====================================================================

class _Sexpr {
  static List<String> tokenize(String src) {
    final tokens = <String>[];
    var i = 0;
    final n = src.length;
    while (i < n) {
      final c = src.codeUnitAt(i);
      if (c <= 32) {
        i++;
        continue;
      }
      if (c == 40 || c == 41) {
        tokens.add(src[i]);
        i++;
        continue;
      }
      if (c == 34) {
        i++;
        final sb = StringBuffer();
        while (i < n) {
          final ch = src.codeUnitAt(i);
          if (ch == 92 && i + 1 < n) {
            sb.write(src[i + 1]);
            i += 2;
          } else if (ch == 34) {
            i++;
            break;
          } else {
            sb.writeCharCode(ch);
            i++;
          }
        }
        tokens.add(sb.toString());
        continue;
      }
      final start = i;
      while (i < n) {
        final ch = src.codeUnitAt(i);
        if (ch <= 32 || ch == 40 || ch == 41) break;
        i++;
      }
      tokens.add(src.substring(start, i));
    }
    return tokens;
  }

  static List<dynamic> parse(String src) {
    final stack = <List<dynamic>>[<dynamic>[]];
    for (final tok in tokenize(src)) {
      if (tok == '(') {
        final list = <dynamic>[];
        stack.last.add(list);
        stack.add(list);
      } else if (tok == ')') {
        if (stack.length > 1) stack.removeLast();
      } else {
        stack.last.add(tok);
      }
    }
    return stack.first;
  }

  static String str(dynamic v) => v is String ? v : '';
  static double? dbl(dynamic v) => v is String ? double.tryParse(v) : null;

  static List<dynamic>? sub(List<dynamic> list, String tag) {
    for (final e in list) {
      if (e is List && e.isNotEmpty && e.first == tag) return e;
    }
    return null;
  }

  static List<List<dynamic>> subs(List<dynamic> list, String tag) => [
    for (final e in list)
      if (e is List && e.isNotEmpty && e.first == tag) e,
  ];

  static (double, double, double) at(List<dynamic> list) {
    final s = sub(list, 'at');
    if (s == null || s.length < 3) return (0, 0, 0);
    return (
      dbl(s[1]) ?? 0,
      dbl(s[2]) ?? 0,
      s.length >= 4 ? (dbl(s[3]) ?? 0) : 0,
    );
  }

  static Offset? xy(List<dynamic> list, String tag) {
    final s = sub(list, tag);
    if (s == null || s.length < 3) return null;
    final x = dbl(s[1]);
    final y = dbl(s[2]);
    return (x != null && y != null) ? Offset(x, y) : null;
  }
}

// =====================================================================
// Clean-room KiCad Footprint Parser (.kicad_mod)
// =====================================================================

class KicadFootprintParser {
  KicadFootprintParser._();

  static Footprint parse(String source, {String category = 'KiCad', String? overrideName}) {
    final root = _Sexpr.parse(source);
    final node = root.firstWhere(
      (e) => e is List && e.isNotEmpty && (e.first == 'footprint' || e.first == 'module'),
      orElse: () => throw const FormatException('Not a valid .kicad_mod footprint'),
    ) as List<dynamic>;

    final rawName = node.length > 1 ? _Sexpr.str(node[1]) : 'Footprint';
    final fpName = overrideName ?? rawName;

    final pads = <PcbPad>[];
    final silkLines = <SilkLine>[];
    final fabLines = <SilkLine>[];
    final silkCircles = <SilkCircle>[];
    final fabCircles = <SilkCircle>[];

    for (final sub in node.skip(2)) {
      if (sub is! List || sub.isEmpty) continue;
      final tag = sub.first;

      if (tag == 'fp_line') {
        final layer = _Sexpr.str(_Sexpr.sub(sub, 'layer')?[1]);
        final st = _Sexpr.xy(sub, 'start');
        final en = _Sexpr.xy(sub, 'end');
        if (st != null && en != null) {
          final line = SilkLine(st.dx, st.dy, en.dx, en.dy);
          if (layer.contains('Silk')) {
            silkLines.add(line);
          } else if (layer.contains('Fab') || layer.contains('CrtYd')) {
            fabLines.add(line);
          }
        }
      } else if (tag == 'fp_rect') {
        final layer = _Sexpr.str(_Sexpr.sub(sub, 'layer')?[1]);
        final st = _Sexpr.xy(sub, 'start');
        final en = _Sexpr.xy(sub, 'end');
        if (st != null && en != null) {
          final rect = [
            SilkLine(st.dx, st.dy, en.dx, st.dy),
            SilkLine(en.dx, st.dy, en.dx, en.dy),
            SilkLine(en.dx, en.dy, st.dx, en.dy),
            SilkLine(st.dx, en.dy, st.dx, st.dy),
          ];
          if (layer.contains('Silk')) {
            silkLines.addAll(rect);
          } else if (layer.contains('Fab') || layer.contains('CrtYd')) {
            fabLines.addAll(rect);
          }
        }
      } else if (tag == 'fp_circle') {
        final layer = _Sexpr.str(_Sexpr.sub(sub, 'layer')?[1]);
        final ce = _Sexpr.xy(sub, 'center');
        final en = _Sexpr.xy(sub, 'end');
        if (ce != null && en != null) {
          final c = SilkCircle(ce.dx, ce.dy, (en - ce).distance);
          if (layer.contains('Silk')) {
            silkCircles.add(c);
          } else if (layer.contains('Fab')) {
            fabCircles.add(c);
          }
        }
      } else if (tag == 'fp_arc') {
        final layer = _Sexpr.str(_Sexpr.sub(sub, 'layer')?[1]);
        final st = _Sexpr.xy(sub, 'start');
        final mid = _Sexpr.xy(sub, 'mid');
        final en = _Sexpr.xy(sub, 'end');
        if (st != null && mid != null && en != null && (layer.contains('Silk') || layer.contains('Fab'))) {
          final target = layer.contains('Silk') ? silkLines : fabLines;
          target.add(SilkLine(st.dx, st.dy, mid.dx, mid.dy));
          target.add(SilkLine(mid.dx, mid.dy, en.dx, en.dy));
        }
      } else if (tag == 'pad' && sub.length >= 4) {
        final pNum = _Sexpr.str(sub[1]);
        final pType = _Sexpr.str(sub[2]);
        final pShapeStr = _Sexpr.str(sub[3]);
        if (pType == 'np_thru_hole') continue;

        final pat = _Sexpr.at(sub);
        final size = _Sexpr.xy(sub, 'size') ?? const Offset(1.2, 1.2);
        final drillNode = _Sexpr.sub(sub, 'drill');
        var drill = 0.0;
        if (drillNode != null) {
          for (final e in drillNode.skip(1)) {
            final d = _Sexpr.dbl(e);
            if (d != null && d > 0) {
              drill = d;
              break;
            }
          }
        }

        final rotMod = ((pat.$3.round() % 180) + 180) % 180;
        final swap = rotMod > 45 && rotMod < 135;
        final pw = swap ? size.dy : size.dx;
        final ph = swap ? size.dx : size.dy;
        final shape = switch (pShapeStr) {
          'rect' || 'roundrect' => PadShape.rect,
          'oval' => PadShape.oval,
          _ => PadShape.circle,
        };

        pads.add(
          PcbPad(
            pNum.isEmpty ? '${pads.length + 1}' : pNum,
            pat.$1,
            pat.$2,
            pw,
            ph,
            pType == 'thru_hole' ? (drill > 0 ? drill : 0.8) : 0.0,
            shape,
          ),
        );
      }
    }

    final lines = silkLines.isNotEmpty ? silkLines : fabLines;
    final circles = silkCircles.isNotEmpty ? silkCircles : fabCircles;

    var hw = 1.0, hh = 1.0;
    for (final p in pads) {
      hw = math.max(hw, p.x.abs() + p.w * 0.5 + 0.35);
      hh = math.max(hh, p.y.abs() + p.h * 0.5 + 0.35);
    }
    for (final l in lines) {
      hw = math.max(hw, math.max(l.x1.abs(), l.x2.abs()) + 0.25);
      hh = math.max(hh, math.max(l.y1.abs(), l.y2.abs()) + 0.25);
    }
    for (final c in circles) {
      hw = math.max(hw, c.cx.abs() + c.r + 0.25);
      hh = math.max(hh, c.cy.abs() + c.r + 0.25);
    }

    return Footprint(
      name: fpName,
      category: category,
      pads: pads,
      lines: lines,
      circles: circles,
      halfW: hw,
      halfH: hh,
    );
  }
}

// =====================================================================
// Clean-room KiCad Schematic Symbol Parser (.kicad_sym)
// =====================================================================

class _RawSym {
  _RawSym({
    required this.name,
    required this.extendsName,
    required this.props,
    required this.graphics,
    required this.pins,
  });

  final String name;
  final String? extendsName;
  final Map<String, String> props;
  final List<KicadSymGraphic> graphics;
  final List<KicadSymPin> pins;
}

class KicadSymbolParser {
  KicadSymbolParser._();

  static List<KicadSymbol> parseLibrary(String libraryName, String source) {
    final root = _Sexpr.parse(source);
    final libNode = root.firstWhere(
      (e) => e is List && e.isNotEmpty && e.first == 'kicad_symbol_lib',
      orElse: () => throw const FormatException('Not a valid .kicad_sym file'),
    ) as List<dynamic>;

    final rawMap = <String, _RawSym>{};
    for (final item in libNode.skip(1)) {
      if (item is! List || item.isEmpty || item.first != 'symbol') continue;
      final raw = _parseSymbolNode(item);
      rawMap[raw.name] = raw;
    }

    final resolved = <String, KicadSymbol>{};

    KicadSymbol resolve(String name, Set<String> visiting) {
      if (resolved.containsKey(name)) return resolved[name]!;
      final raw = rawMap[name]!;
      KicadSymbol? parent;
      if (raw.extendsName != null &&
          rawMap.containsKey(raw.extendsName) &&
          !visiting.contains(raw.extendsName)) {
        visiting.add(name);
        parent = resolve(raw.extendsName!, visiting);
        visiting.remove(name);
      }

      final props = <String, String>{
        if (parent != null) ...{
          'Reference': parent.referencePrefix,
          'Value': parent.value,
          'Footprint': parent.defaultFootprint,
          'Datasheet': parent.datasheet,
          'ki_description': parent.description,
          'ki_keywords': parent.keywords,
        },
        ...raw.props,
      };
      final graphics = <KicadSymGraphic>[
        if (parent != null && raw.graphics.isEmpty) ...parent.graphics,
        ...raw.graphics,
      ];
      final pins = <KicadSymPin>[
        if (parent != null && raw.pins.isEmpty) ...parent.pins,
        ...raw.pins,
      ];

      final sym = KicadSymbol(
        library: libraryName,
        name: raw.name,
        referencePrefix: props['Reference'] ?? 'U',
        value: props['Value'] ?? raw.name,
        defaultFootprint: props['Footprint'] ?? '',
        datasheet: props['Datasheet'] ?? '',
        description: props['ki_description'] ?? props['Description'] ?? '',
        keywords: props['ki_keywords'] ?? '',
        graphics: graphics,
        pins: pins,
        bounds: _computeBounds(graphics, pins),
      );
      resolved[name] = sym;
      return sym;
    }

    for (final name in rawMap.keys) {
      resolve(name, <String>{});
    }
    return [for (final name in rawMap.keys) resolved[name]!];
  }

  static _RawSym _parseSymbolNode(List<dynamic> node) {
    final name = node.length > 1 ? _Sexpr.str(node[1]) : 'Symbol';
    String? extendsName;
    final props = <String, String>{};
    final graphics = <KicadSymGraphic>[];
    final pins = <KicadSymPin>[];

    void scanBody(List<dynamic> list) {
      for (final sub in list) {
        if (sub is! List || sub.isEmpty) continue;
        final tag = sub.first;
        if (tag == 'extends' && sub.length >= 2) {
          extendsName = _Sexpr.str(sub[1]);
        } else if (tag == 'property' && sub.length >= 3) {
          props[_Sexpr.str(sub[1])] = _Sexpr.str(sub[2]);
        } else if (tag == 'symbol') {
          scanBody(sub.skip(2).toList());
        } else if (tag == 'rectangle') {
          final st = _Sexpr.xy(sub, 'start');
          final en = _Sexpr.xy(sub, 'end');
          if (st != null && en != null) {
            graphics.add(KicadSymRect(st.dx, st.dy, en.dx, en.dy));
          }
        } else if (tag == 'polyline') {
          final ptsNode = _Sexpr.sub(sub, 'pts');
          if (ptsNode != null) {
            final pts = <Offset>[];
            for (final p in ptsNode.skip(1)) {
              if (p is List && p.length >= 3 && p.first == 'xy') {
                final x = _Sexpr.dbl(p[1]);
                final y = _Sexpr.dbl(p[2]);
                if (x != null && y != null) pts.add(Offset(x, y));
              }
            }
            if (pts.length >= 2) graphics.add(KicadSymPolyline(pts));
          }
        } else if (tag == 'circle') {
          final ce = _Sexpr.xy(sub, 'center');
          final r = _Sexpr.dbl(_Sexpr.sub(sub, 'radius')?[1]);
          if (ce != null && r != null) {
            graphics.add(KicadSymCircle(ce.dx, ce.dy, r));
          }
        } else if (tag == 'arc') {
          final st = _Sexpr.xy(sub, 'start');
          final mid = _Sexpr.xy(sub, 'mid');
          final en = _Sexpr.xy(sub, 'end');
          if (st != null && mid != null && en != null) {
            graphics.add(KicadSymArc(st, mid, en));
          }
        } else if (tag == 'pin' && sub.length >= 3) {
          final elec = _Sexpr.str(sub[1]);
          final shape = _Sexpr.str(sub[2]);
          final pat = _Sexpr.at(sub);
          final len = _Sexpr.dbl(_Sexpr.sub(sub, 'length')?[1]) ?? 2.54;
          final pName = _Sexpr.str(_Sexpr.sub(sub, 'name')?[1]);
          final pNum = _Sexpr.str(_Sexpr.sub(sub, 'number')?[1]);
          pins.add(
            KicadSymPin(
              number: pNum,
              name: pName,
              x: pat.$1,
              y: pat.$2,
              angle: pat.$3,
              length: len,
              electricalType: elec,
              shape: shape,
            ),
          );
        }
      }
    }

    scanBody(node.skip(2).toList());
    return _RawSym(
      name: name,
      extendsName: extendsName,
      props: props,
      graphics: graphics,
      pins: pins,
    );
  }

  static Rect _computeBounds(List<KicadSymGraphic> graphics, List<KicadSymPin> pins) {
    var minX = double.infinity, minY = double.infinity;
    var maxX = -double.infinity, maxY = -double.infinity;
    void add(double x, double y) {
      if (x < minX) minX = x;
      if (y < minY) minY = y;
      if (x > maxX) maxX = x;
      if (y > maxY) maxY = y;
    }

    for (final g in graphics) {
      switch (g) {
        case KicadSymRect(:final x1, :final y1, :final x2, :final y2):
          add(x1, y1);
          add(x2, y2);
        case KicadSymPolyline(:final points):
          for (final p in points) {
            add(p.dx, p.dy);
          }
        case KicadSymCircle(:final cx, :final cy, :final radius):
          add(cx - radius, cy - radius);
          add(cx + radius, cy + radius);
        case KicadSymArc(:final start, :final mid, :final end):
          add(start.dx, start.dy);
          add(mid.dx, mid.dy);
          add(end.dx, end.dy);
      }
    }
    for (final p in pins) {
      add(p.x, p.y);
      final rad = p.angle * math.pi / 180.0;
      add(p.x + math.cos(rad) * p.length, p.y + math.sin(rad) * p.length);
    }
    if (!minX.isFinite) return const Rect.fromLTRB(-5, -5, 5, 5);
    return Rect.fromLTRB(minX - 1.5, minY - 1.5, maxX + 1.5, maxY + 1.5);
  }
}

// =====================================================================
// Engine: Indexing, Caching, and Footprint Resolution
// =====================================================================

class KicadLibraryEngine {
  KicadLibraryEngine._();
  static final KicadLibraryEngine instance = KicadLibraryEngine._();

  Directory? _root;
  bool _indexed = false;
  final List<KicadSymbolLibEntry> _symbolLibs = [];
  final List<KicadFootprintEntry> _footprints = [];
  final Map<String, KicadFootprintEntry> _footprintByFull = {};
  final Map<String, Footprint> _parsedFootprints = {};
  final Map<String, List<KicadSymbol>> _parsedSymbolLibs = {};

  bool _hooked = false;

  void ensureRegistered() {
    if (_hooked) return;
    _hooked = true;
    externalFootprintLookup = (String name) => loadFootprintByFullName(name);
  }

  Directory? get root => _root ??= resolveDefaultRoot();

  void setCustomRoot(Directory dir) {
    _root = dir;
    _indexed = false;
    _symbolLibs.clear();
    _footprints.clear();
    _footprintByFull.clear();
    _parsedFootprints.clear();
    _parsedSymbolLibs.clear();
    ensureRegistered();
  }

  static Directory? resolveDefaultRoot() {
    final env = Platform.environment['KICAD_LIBRARY_DIR'];
    final sep = Platform.pathSeparator;
    final exeDir = File(Platform.resolvedExecutable).parent;

    final candidates = <Directory>[
      if (env != null && env.isNotEmpty) Directory(env),
      Directory('${exeDir.path}${sep}libraries${sep}kicad'),
      Directory('${exeDir.parent.path}${sep}Resources${sep}libraries${sep}kicad'),
      Directory('${Directory.current.path}${sep}libraries${sep}kicad'),
      Directory('${Directory.current.path}${sep}apps${sep}voltsim_desktop${sep}libraries${sep}kicad'),
    ];

    // Walk up parent directories (helpful during `flutter test` from packages/voltsim).
    var d = Directory.current;
    for (var i = 0; i < 6; i++) {
      candidates.add(Directory('${d.path}${sep}apps${sep}voltsim_desktop${sep}libraries${sep}kicad'));
      final up = d.parent;
      if (up.path == d.path) break;
      d = up;
    }

    if (Platform.isLinux) {
      candidates.add(Directory('/usr/share/kicad'));
    } else if (Platform.isWindows) {
      candidates.add(Directory(r'C:\Program Files\KiCad\9.0\share\kicad'));
      candidates.add(Directory(r'C:\Program Files\KiCad\8.0\share\kicad'));
    }

    for (final c in candidates) {
      if (c.existsSync()) return c;
    }
    return null;
  }

  void ensureIndexed() {
    ensureRegistered();
    if (_indexed) return;
    _indexed = true;
    final r = root;
    if (r == null) return;
    final sep = Platform.pathSeparator;

    final symDir = _firstExisting([
      Directory('${r.path}${sep}kicad-symbols'),
      Directory('${r.path}${sep}symbols'),
    ]);
    if (symDir != null) {
      for (final ent in symDir.listSync(followLinks: false)) {
        if (ent is File && ent.path.toLowerCase().endsWith('.kicad_sym')) {
          final fname = ent.path.split(RegExp(r'[/\\]')).last;
          final libName = fname.substring(0, fname.length - '.kicad_sym'.length);
          _symbolLibs.add(KicadSymbolLibEntry(name: libName, file: ent));
        }
      }
      _symbolLibs.sort((a, b) => a.name.compareTo(b.name));
    }

    final fpDir = _firstExisting([
      Directory('${r.path}${sep}kicad-footprints'),
      Directory('${r.path}${sep}footprints'),
    ]);
    if (fpDir != null) {
      for (final libEnt in fpDir.listSync(followLinks: false)) {
        if (libEnt is Directory && libEnt.path.toLowerCase().endsWith('.pretty')) {
          final libFolder = libEnt.path.split(RegExp(r'[/\\]')).last;
          final libName = libFolder.substring(0, libFolder.length - '.pretty'.length);
          for (final fEnt in libEnt.listSync(followLinks: false)) {
            if (fEnt is File && fEnt.path.toLowerCase().endsWith('.kicad_mod')) {
              final fname = fEnt.path.split(RegExp(r'[/\\]')).last;
              final fpName = fname.substring(0, fname.length - '.kicad_mod'.length);
              final entry = KicadFootprintEntry(
                library: libName,
                name: fpName,
                file: fEnt,
              );
              _footprints.add(entry);
              _footprintByFull[entry.fullName] = entry;
            }
          }
        }
      }
      _footprints.sort((a, b) => a.fullName.compareTo(b.fullName));
    }
  }

  static Directory? _firstExisting(List<Directory> dirs) {
    for (final d in dirs) {
      if (d.existsSync()) return d;
    }
    return null;
  }

  List<KicadSymbolLibEntry> get symbolLibraries {
    ensureIndexed();
    return _symbolLibs;
  }

  List<KicadFootprintEntry> get footprints {
    ensureIndexed();
    return _footprints;
  }

  List<String> get footprintLibraries {
    ensureIndexed();
    final set = <String>{for (final f in _footprints) f.library};
    return set.toList()..sort();
  }

  Footprint? loadFootprint(KicadFootprintEntry entry) {
    final cached = _parsedFootprints[entry.fullName];
    if (cached != null) return cached;
    try {
      final raw = entry.file.readAsStringSync();
      final fp = KicadFootprintParser.parse(
        raw,
        category: entry.library,
        overrideName: entry.fullName,
      );
      _parsedFootprints[entry.fullName] = fp;
      return fp;
    } catch (_) {
      return null;
    }
  }

  Footprint? loadFootprintByFullName(String name) {
    final cached = _parsedFootprints[name];
    if (cached != null) return cached;
    ensureIndexed();
    final exact = _footprintByFull[name];
    if (exact != null) return loadFootprint(exact);
    // Also allow matching short footprint name if unambiguous.
    for (final f in _footprints) {
      if (f.name == name) return loadFootprint(f);
    }
    return null;
  }

  List<KicadSymbol> loadSymbolLibrary(KicadSymbolLibEntry entry) {
    final cached = _parsedSymbolLibs[entry.name];
    if (cached != null) return cached;
    try {
      final raw = entry.file.readAsStringSync();
      final list = KicadSymbolParser.parseLibrary(entry.name, raw);
      _parsedSymbolLibs[entry.name] = list;
      return list;
    } catch (_) {
      return const [];
    }
  }
}
