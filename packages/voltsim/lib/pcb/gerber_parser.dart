import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Color, Offset, Rect;

/// Clean-room RS-274X Gerber, Excellon drill, and ZIP reader for VoltSim.

class ZipReader {
  ZipReader._();

  static int _u16(Uint8List b, int o) => b[o] | (b[o + 1] << 8);
  static int _u32(Uint8List b, int o) =>
      b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | (b[o + 3] << 24);

  /// Extracts regular files from a ZIP archive (supports Stored & Deflate).
  static Map<String, Uint8List> extract(Uint8List data) {
    final out = <String, Uint8List>{};
    var eocd = -1;
    final minOff = math.max(0, data.length - 65557);
    for (var i = data.length - 22; i >= minOff; i--) {
      if (data[i] == 0x50 &&
          data[i + 1] == 0x4B &&
          data[i + 2] == 0x05 &&
          data[i + 3] == 0x06) {
        eocd = i;
        break;
      }
    }

    if (eocd >= 0) {
      final count = _u16(data, eocd + 10);
      var cd = _u32(data, eocd + 16);
      for (var i = 0; i < count && cd + 46 <= data.length; i++) {
        if (_u32(data, cd) != 0x02014B50) break;
        final method = _u16(data, cd + 10);
        final compSize = _u32(data, cd + 20);
        final nameLen = _u16(data, cd + 28);
        final extraLen = _u16(data, cd + 30);
        final cmtLen = _u16(data, cd + 32);
        final localOff = _u32(data, cd + 42);
        final name = utf8.decode(
          data.sublist(cd + 46, cd + 46 + nameLen),
          allowMalformed: true,
        );
        cd += 46 + nameLen + extraLen + cmtLen;

        if (name.endsWith('/') || name.startsWith('__MACOSX/')) continue;
        if (localOff + 30 > data.length || _u32(data, localOff) != 0x04034B50) {
          continue;
        }
        final lNameLen = _u16(data, localOff + 26);
        final lExtraLen = _u16(data, localOff + 28);
        final start = localOff + 30 + lNameLen + lExtraLen;
        if (start + compSize > data.length) continue;
        final decoded = _decompress(method, data.sublist(start, start + compSize));
        if (decoded != null) out[name] = decoded;
      }
      return out;
    }

    var off = 0;
    while (off + 30 <= data.length && _u32(data, off) == 0x04034B50) {
      final method = _u16(data, off + 8);
      final compSize = _u32(data, off + 18);
      final nameLen = _u16(data, off + 26);
      final extraLen = _u16(data, off + 28);
      final name = utf8.decode(
        data.sublist(off + 30, off + 30 + nameLen),
        allowMalformed: true,
      );
      final start = off + 30 + nameLen + extraLen;
      if (start + compSize > data.length) break;
      if (!name.endsWith('/') && !name.startsWith('__MACOSX/')) {
        final decoded = _decompress(method, data.sublist(start, start + compSize));
        if (decoded != null) out[name] = decoded;
      }
      off = start + compSize;
    }
    return out;
  }

  static Uint8List? _decompress(int method, Uint8List payload) {
    if (method == 0) return payload;
    if (method == 8) {
      return Uint8List.fromList(ZLibDecoder(raw: true).convert(payload));
    }
    return null;
  }
}

enum GerberKind {
  topCopper('Top Copper', Color(0xFFFF3B3B)),
  bottomCopper('Bottom Copper', Color(0xFF3A7BFF)),
  innerCopper('Inner Copper', Color(0xFFFF9F1C)),
  topMask('Top Soldermask', Color(0xFF2EC4B6)),
  bottomMask('Bottom Soldermask', Color(0xFF6C63FF)),
  topSilk('Top Silkscreen', Color(0xFFFFD166)),
  bottomSilk('Bottom Silkscreen', Color(0xFF8AC926)),
  topPaste('Top Paste', Color(0xFFBDB2FF)),
  bottomPaste('Bottom Paste', Color(0xFF9BF6FF)),
  outline('Board Outline', Color(0xFFFF4DFF)),
  drill('Drill (PTH/NPTH)', Color(0xFFE0E0E0)),
  other('Other Layer', Color(0xFFA0AABB));

  const GerberKind(this.label, this.defaultColor);
  final String label;
  final Color defaultColor;
}

enum ApertureShape { circle, rect, obround, polygon }

class GerberAperture {
  const GerberAperture({
    required this.shape,
    required this.w,
    required this.h,
  });
  final ApertureShape shape;
  final double w;
  final double h;
}

class GerberStroke {
  const GerberStroke(this.a, this.b, this.width, {this.dark = true});
  final Offset a;
  final Offset b;
  final double width;
  final bool dark;
}

class GerberFlash {
  const GerberFlash(this.at, this.aperture, {this.dark = true});
  final Offset at;
  final GerberAperture aperture;
  final bool dark;
}

class GerberRegion {
  const GerberRegion(this.points, {this.dark = true});
  final List<Offset> points;
  final bool dark;
}

class DrillHole {
  const DrillHole(this.at, this.diameter);
  final Offset at;
  final double diameter;
}

class GerberLayer {
  GerberLayer({
    required this.name,
    required this.kind,
    required this.strokes,
    required this.flashes,
    required this.regions,
    required this.holes,
    required this.bounds,
    this.visible = true,
  });

  final String name;
  final GerberKind kind;
  final List<GerberStroke> strokes;
  final List<GerberFlash> flashes;
  final List<GerberRegion> regions;
  final List<DrillHole> holes;
  final Rect bounds;
  bool visible;
}

class GerberBoard {
  GerberBoard({
    required this.title,
    required this.layers,
    required this.bounds,
  });

  final String title;
  final List<GerberLayer> layers;
  final Rect bounds;

  double get width => math.max(1.0, bounds.width);
  double get height => math.max(1.0, bounds.height);

  /// Converts parsed Gerber layers into VoltRenderer scene JSON (bare board).
  String to3dSceneJson() {
    final w = width;
    final h = height;
    final ox = bounds.left;
    final oy = bounds.top;

    Offset toScene(Offset p) => Offset(p.dx - ox, h - (p.dy - oy));

    Map<String, Object> emptyLayer() => {
      'caps': <List<double>>[],
      'rects': <List<double>>[],
      'pour': <List<double>>[],
    };

    void addLayerShapes(Map<String, Object> target, GerberLayer layer) {
      final caps = target['caps'] as List<List<double>>;
      final rects = target['rects'] as List<List<double>>;
      for (final s in layer.strokes) {
        if (!s.dark) continue;
        final a = toScene(s.a);
        final b = toScene(s.b);
        caps.add([a.dx, a.dy, b.dx, b.dy, math.max(0.02, s.width * 0.5)]);
      }
      for (final f in layer.flashes) {
        if (!f.dark) continue;
        final p = toScene(f.at);
        final ap = f.aperture;
        if (ap.shape == ApertureShape.rect) {
          rects.add([
            p.dx - ap.w * 0.5,
            p.dy - ap.h * 0.5,
            p.dx + ap.w * 0.5,
            p.dy + ap.h * 0.5,
          ]);
        } else if (ap.shape == ApertureShape.obround && (ap.w - ap.h).abs() > 1e-4) {
          if (ap.w > ap.h) {
            final r = ap.h * 0.5;
            final dx = ap.w * 0.5 - r;
            caps.add([p.dx - dx, p.dy, p.dx + dx, p.dy, r]);
          } else {
            final r = ap.w * 0.5;
            final dy = ap.h * 0.5 - r;
            caps.add([p.dx, p.dy - dy, p.dx, p.dy + dy, r]);
          }
        } else {
          caps.add([p.dx, p.dy, p.dx, p.dy, math.max(0.02, ap.w * 0.5)]);
        }
      }
      for (final r in layer.regions) {
        if (!r.dark || r.points.length < 3) continue;
        final pts = [for (final p in r.points) toScene(p)];
        var minY = pts.first.dy, maxY = pts.first.dy;
        for (final p in pts) {
          if (p.dy < minY) minY = p.dy;
          if (p.dy > maxY) maxY = p.dy;
        }
        const step = 0.2;
        for (var y = minY + step * 0.5; y <= maxY; y += step) {
          final xs = <double>[];
          for (var i = 0; i < pts.length; i++) {
            final a = pts[i];
            final b = pts[(i + 1) % pts.length];
            if ((a.dy <= y && b.dy > y) || (b.dy <= y && a.dy > y)) {
              xs.add(a.dx + (y - a.dy) * (b.dx - a.dx) / (b.dy - a.dy));
            }
          }
          xs.sort();
          for (var i = 0; i + 1 < xs.length; i += 2) {
            caps.add([xs[i], y, xs[i + 1], y, step * 0.55]);
          }
        }
      }
    }

    final cuTop = emptyLayer();
    final cuBot = emptyLayer();
    final openTop = emptyLayer();
    final openBot = emptyLayer();
    final silk = emptyLayer();
    final holes = <List<double>>[];
    final outlinePts = <List<double>>[];

    for (final l in layers) {
      switch (l.kind) {
        case GerberKind.topCopper:
          addLayerShapes(cuTop, l);
          break;
        case GerberKind.bottomCopper:
          addLayerShapes(cuBot, l);
          break;
        case GerberKind.topMask:
          addLayerShapes(openTop, l);
          break;
        case GerberKind.bottomMask:
          addLayerShapes(openBot, l);
          break;
        case GerberKind.topSilk:
          addLayerShapes(silk, l);
          break;
        case GerberKind.drill:
          for (final d in l.holes) {
            final p = toScene(d.at);
            holes.add([p.dx, p.dy, d.diameter]);
          }
          break;
        case GerberKind.outline:
          if (outlinePts.isEmpty && l.strokes.isNotEmpty) {
            outlinePts.addAll(_chainOutline(l.strokes, toScene));
          }
          break;
        default:
          break;
      }
    }

    return jsonEncode({
      'outline': outlinePts,
      'w': w.clamp(2.0, 1999.0),
      'h': h.clamp(2.0, 1999.0),
      't': 1.6,
      'cu_top': cuTop,
      'cu_bot': cuBot,
      'open_top': openTop,
      'open_bot': openBot,
      'silk': silk,
      'holes': holes,
      'parts': const <Object>[],
    });
  }

  static List<List<double>> _chainOutline(
    List<GerberStroke> strokes,
    Offset Function(Offset) toScene,
  ) {
    if (strokes.isEmpty) return const [];
    final remaining = List<GerberStroke>.from(strokes);
    final first = remaining.removeAt(0);
    final poly = <Offset>[toScene(first.a), toScene(first.b)];
    while (remaining.isNotEmpty) {
      final last = poly.last;
      var bestIdx = -1;
      var bestDist = 0.05;
      var reverse = false;
      for (var i = 0; i < remaining.length; i++) {
        final sa = toScene(remaining[i].a);
        final sb = toScene(remaining[i].b);
        final da = (sa - last).distance;
        final db = (sb - last).distance;
        if (da < bestDist) {
          bestDist = da;
          bestIdx = i;
          reverse = false;
        }
        if (db < bestDist) {
          bestDist = db;
          bestIdx = i;
          reverse = true;
        }
      }
      if (bestIdx < 0) break;
      final seg = remaining.removeAt(bestIdx);
      poly.add(toScene(reverse ? seg.a : seg.b));
    }
    if (poly.length > 2 && (poly.first - poly.last).distance < 0.05) {
      poly.removeLast();
    }
    return poly.length >= 3 ? [for (final p in poly) [p.dx, p.dy]] : const [];
  }
}

class GerberParser {
  GerberParser._();

  static GerberBoard parseFiles(Map<String, Uint8List> files, {String title = 'Gerber Board'}) {
    final layers = <GerberLayer>[];
    for (final e in files.entries) {
      final base = e.key.split(RegExp(r'[/\\]')).last;
      final lower = base.toLowerCase();
      if (lower.endsWith('.txt') && !lower.contains('drill') && !lower.contains('pth')) {
        continue;
      }
      if (lower == 'readme.txt' || lower.endsWith('.md') || lower.endsWith('.json')) {
        continue;
      }
      final text = utf8.decode(e.value, allowMalformed: true);
      if (_looksLikeExcellon(lower, text)) {
        final layer = parseExcellon(base, text);
        if (layer.holes.isNotEmpty || layer.strokes.isNotEmpty) layers.add(layer);
      } else if (_looksLikeGerber(lower, text)) {
        final layer = parseGerber(base, text);
        if (layer.strokes.isNotEmpty ||
            layer.flashes.isNotEmpty ||
            layer.regions.isNotEmpty) {
          layers.add(layer);
        }
      }
    }

    layers.sort((a, b) => a.kind.index.compareTo(b.kind.index));

    Rect? boardBounds;
    for (final l in layers) {
      if (l.kind == GerberKind.outline && !l.bounds.isEmpty) {
        boardBounds = boardBounds == null ? l.bounds : boardBounds.expandToInclude(l.bounds);
      }
    }
    if (boardBounds == null) {
      for (final l in layers) {
        if (!l.bounds.isEmpty) {
          boardBounds = boardBounds == null ? l.bounds : boardBounds.expandToInclude(l.bounds);
        }
      }
    }
    boardBounds ??= const Rect.fromLTWH(0, 0, 50, 50);
    return GerberBoard(title: title, layers: layers, bounds: boardBounds);
  }

  static bool _looksLikeExcellon(String lower, String text) {
    if (lower.endsWith('.drl') || lower.endsWith('.xln') || lower.endsWith('.exc')) {
      return true;
    }
    return text.contains('M48') && (text.contains('METRIC') || text.contains('INCH'));
  }

  static bool _looksLikeGerber(String lower, String text) {
    const exts = [
      '.gbr', '.gtl', '.gbl', '.gts', '.gbs', '.gto', '.gbo',
      '.gtp', '.gbp', '.gm1', '.gm2', '.gko', '.gp1', '.gp2',
      '.g1', '.g2', '.g3', '.g4', '.g5', '.g6', '.art', '.pho',
    ];
    if (exts.any(lower.endsWith)) return true;
    return text.contains('%FS') || text.contains('%ADD') || text.contains('M02*');
  }

  static GerberKind detectKind(String name, String text) {
    final upper = text.toUpperCase();
    final fnMatch = RegExp(r'%TF\.FILEFUNCTION,([^%*]+)').firstMatch(upper);
    if (fnMatch != null) {
      final fn = fnMatch.group(1)!;
      if (fn.contains('COPPER') && fn.contains('TOP')) return GerberKind.topCopper;
      if (fn.contains('COPPER') && fn.contains('BOT')) return GerberKind.bottomCopper;
      if (fn.contains('COPPER') && fn.contains('INR')) return GerberKind.innerCopper;
      if (fn.contains('SOLDERMASK') && fn.contains('TOP')) return GerberKind.topMask;
      if (fn.contains('SOLDERMASK') && fn.contains('BOT')) return GerberKind.bottomMask;
      if ((fn.contains('LEGEND') || fn.contains('SILK')) && fn.contains('TOP')) {
        return GerberKind.topSilk;
      }
      if ((fn.contains('LEGEND') || fn.contains('SILK')) && fn.contains('BOT')) {
        return GerberKind.bottomSilk;
      }
      if (fn.contains('PASTE') && fn.contains('TOP')) return GerberKind.topPaste;
      if (fn.contains('PASTE') && fn.contains('BOT')) return GerberKind.bottomPaste;
      if (fn.contains('PROFILE') || fn.contains('OUTLINE')) return GerberKind.outline;
    }
    final l = name.toLowerCase();
    if (l.endsWith('.drl') || l.endsWith('.xln') || l.contains('drill')) {
      return GerberKind.drill;
    }
    if (l.endsWith('.gtl') || l.contains('f_cu') || l.contains('top.')) {
      return GerberKind.topCopper;
    }
    if (l.endsWith('.gbl') || l.contains('b_cu') || l.contains('bot.')) {
      return GerberKind.bottomCopper;
    }
    if (RegExp(r'\.g\d+$').hasMatch(l) || l.contains('in1') || l.contains('in2') || l.contains('inner')) {
      return GerberKind.innerCopper;
    }
    if (l.endsWith('.gts') || l.contains('f_mask') || l.contains('topmask')) {
      return GerberKind.topMask;
    }
    if (l.endsWith('.gbs') || l.contains('b_mask') || l.contains('botmask')) {
      return GerberKind.bottomMask;
    }
    if (l.endsWith('.gto') || l.contains('f_silk') || l.contains('topsilk')) {
      return GerberKind.topSilk;
    }
    if (l.endsWith('.gbo') || l.contains('b_silk') || l.contains('botsilk')) {
      return GerberKind.bottomSilk;
    }
    if (l.endsWith('.gtp') || l.contains('f_paste')) return GerberKind.topPaste;
    if (l.endsWith('.gbp') || l.contains('b_paste')) return GerberKind.bottomPaste;
    if (l.endsWith('.gm1') ||
        l.endsWith('.gm2') ||
        l.endsWith('.gm3') ||
        l.endsWith('.gml') ||
        l.endsWith('.gko') ||
        l.contains('edge_cuts') ||
        l.contains('edge-cuts') ||
        l.contains('edgecuts') ||
        l.contains('outline') ||
        l.contains('profile') ||
        l.contains('mechanical')) {
      return GerberKind.outline;
    }
    return GerberKind.other;
  }

  static GerberLayer parseExcellon(String name, String text) {
    final holes = <DrillHole>[];
    final strokes = <GerberStroke>[];
    final tools = <int, double>{};
    var toMm = 1.0;
    var leadingZeroSuppress = true;
    var decDigits = 3;
    var activeTool = 0;
    var inHeader = false;
    var lastPos = Offset.zero;

    for (final raw in const LineSplitter().convert(text)) {
      var line = raw.trim();
      if (line.isEmpty) continue;
      if (line.startsWith(';')) {
        final fmt = RegExp(r'FORMAT=\{(\d+):(\d+)').firstMatch(line);
        if (fmt != null) decDigits = int.parse(fmt.group(2)!);
        continue;
      }
      if (line.contains(';')) line = line.split(';').first.trim();
      if (line.isEmpty) continue;

      final up = line.toUpperCase();
      if (up == 'M48') {
        inHeader = true;
        continue;
      }
      if (up == '%' || up == 'M95') {
        inHeader = false;
        continue;
      }
      if (up.startsWith('METRIC') || up == 'M71') {
        toMm = 1.0;
        decDigits = 3;
        if (up.contains('LZ')) leadingZeroSuppress = false;
        if (up.contains('TZ')) leadingZeroSuppress = true;
        continue;
      }
      if (up.startsWith('INCH') || up == 'M72') {
        toMm = 25.4;
        decDigits = 4;
        if (up.contains('LZ')) leadingZeroSuppress = false;
        if (up.contains('TZ')) leadingZeroSuppress = true;
        continue;
      }

      final toolDef = RegExp(r'^T0*(\d+)C([0-9.]+)').firstMatch(up);
      if (toolDef != null) {
        tools[int.parse(toolDef.group(1)!)] = double.parse(toolDef.group(2)!) * toMm;
        continue;
      }
      if (inHeader) continue;

      final toolSel = RegExp(r'^T0*(\d+)$').firstMatch(up);
      if (toolSel != null) {
        activeTool = int.parse(toolSel.group(1)!);
        continue;
      }

      if (up.contains('G85')) {
        final parts = up.split('G85');
        final p1 = _parseExCoord(parts[0], lastPos, decDigits, leadingZeroSuppress, toMm);
        final p2 = _parseExCoord(parts[1], p1, decDigits, leadingZeroSuppress, toMm);
        final dia = tools[activeTool] ?? 0.8;
        strokes.add(GerberStroke(p1, p2, dia));
        lastPos = p2;
        continue;
      }

      if (up.startsWith('X') || up.startsWith('Y')) {
        final p = _parseExCoord(up, lastPos, decDigits, leadingZeroSuppress, toMm);
        final dia = tools[activeTool] ?? 0.8;
        holes.add(DrillHole(p, dia));
        lastPos = p;
      }
    }

    return GerberLayer(
      name: name,
      kind: GerberKind.drill,
      strokes: strokes,
      flashes: const [],
      regions: const [],
      holes: holes,
      bounds: _computeBounds(strokes, const [], const [], holes),
    );
  }

  static Offset _parseExCoord(
    String s,
    Offset prev,
    int dec,
    bool tz,
    double toMm,
  ) {
    double parseNum(String token, double fallback) {
      if (token.isEmpty) return fallback;
      if (token.contains('.')) return double.parse(token) * toMm;
      final neg = token.startsWith('-');
      var digits = token.replaceAll(RegExp(r'^[+-]'), '');
      final scale = math.pow(10, dec).toDouble();
      if (!tz && digits.length < 6) {
        digits = digits.padRight(dec + 3, '0');
      }
      final val = (double.tryParse(digits) ?? 0) / scale * toMm;
      return neg ? -val : val;
    }

    final xm = RegExp(r'X([+-]?[0-9.]+)').firstMatch(s);
    final ym = RegExp(r'Y([+-]?[0-9.]+)').firstMatch(s);
    return Offset(
      xm == null ? prev.dx : parseNum(xm.group(1)!, prev.dx),
      ym == null ? prev.dy : parseNum(ym.group(1)!, prev.dy),
    );
  }

  static GerberLayer parseGerber(String name, String text) {
    final kind = detectKind(name, text);
    final apertures = <int, GerberAperture>{};
    final strokes = <GerberStroke>[];
    final flashes = <GerberFlash>[];
    final regions = <GerberRegion>[];

    var toMm = 1.0;
    var decX = 6, decY = 6;
    var intX = 3, intY = 3;
    var leadingZeroSuppress = true;
    var incremental = false;
    var dark = true;
    var interpMode = 1;
    var multiQuad = true;
    var inRegion = false;
    var regionPts = <Offset>[];
    var activeAperture = 10;
    var cur = Offset.zero;

    double parseCoord(String raw, int intDigits, int decDigits) {
      if (raw.contains('.')) return double.parse(raw) * toMm;
      final neg = raw.startsWith('-');
      var digits = raw.replaceAll(RegExp(r'^[+-]'), '');
      if (!leadingZeroSuppress) {
        digits = digits.padRight(intDigits + decDigits, '0');
      }
      final v = (double.tryParse(digits) ?? 0.0) / math.pow(10, decDigits) * toMm;
      return neg ? -v : v;
    }

    final clean = text.replaceAll('\r', '').replaceAll('\n', '');
    var pos = 0;
    final len = clean.length;

    while (pos < len) {
      while (pos < len && (clean[pos] == ' ' || clean[pos] == '\t' || clean[pos] == '*')) {
        pos++;
      }
      if (pos >= len) break;

      if (clean[pos] == '%') {
        final endPct = clean.indexOf('%', pos + 1);
        final param = endPct < 0
            ? clean.substring(pos + 1)
            : clean.substring(pos + 1, endPct);
        pos = endPct < 0 ? len : endPct + 1;
        for (final sub in param.split('*')) {
          final p = sub.trim();
          if (p.isEmpty) continue;
          if (p == 'MOIN') {
            toMm = 25.4;
          } else if (p == 'MOMM') {
            toMm = 1.0;
          } else if (p == 'LPD') {
            dark = true;
          } else if (p == 'LPC') {
            dark = false;
          } else if (p.startsWith('FS')) {
            leadingZeroSuppress = !p.contains('T');
            incremental = p.contains('I');
            final fm = RegExp(r'X(\d)(\d)Y(\d)(\d)').firstMatch(p);
            if (fm != null) {
              intX = int.parse(fm.group(1)!);
              decX = int.parse(fm.group(2)!);
              intY = int.parse(fm.group(3)!);
              decY = int.parse(fm.group(4)!);
            }
          } else if (p.startsWith('ADD')) {
            final am = RegExp(r'^ADD(\d+)([A-Za-z_][A-Za-z0-9_]*),?(.*)$').firstMatch(p);
            if (am != null) {
              final code = int.parse(am.group(1)!);
              final type = am.group(2)!;
              final args = am.group(3)!.split('X').map((e) => double.tryParse(e) ?? 0).toList();
              final a0 = (args.isNotEmpty ? args[0] : 0.2) * toMm;
              final a1 = (args.length > 1 ? args[1] : a0) * toMm;
              if (type == 'C') {
                apertures[code] = GerberAperture(shape: ApertureShape.circle, w: a0, h: a0);
              } else if (type == 'R') {
                apertures[code] = GerberAperture(shape: ApertureShape.rect, w: a0, h: a1);
              } else if (type == 'O') {
                apertures[code] = GerberAperture(shape: ApertureShape.obround, w: a0, h: a1);
              } else if (type == 'P') {
                apertures[code] = GerberAperture(shape: ApertureShape.polygon, w: a0, h: a0);
              } else {
                final size = a0 > 0 ? a0 : 0.4 * toMm;
                apertures[code] = GerberAperture(shape: ApertureShape.circle, w: size, h: size);
              }
            }
          }
        }
        continue;
      }

      final star = clean.indexOf('*', pos);
      var cmd = (star < 0 ? clean.substring(pos) : clean.substring(pos, star)).trim();
      pos = star < 0 ? len : star + 1;
      if (cmd.isEmpty) continue;

      if (cmd.startsWith('G04')) continue;
      if (cmd == 'M02') break;

      if (cmd.contains('G36')) {
        inRegion = true;
        regionPts = <Offset>[];
        continue;
      }
      if (cmd.contains('G37')) {
        if (inRegion && regionPts.length >= 3) {
          regions.add(GerberRegion(regionPts, dark: dark));
        }
        inRegion = false;
        regionPts = <Offset>[];
        continue;
      }
      if (cmd.contains('G74')) {
        multiQuad = false;
        cmd = cmd.replaceAll('G74', '');
      }
      if (cmd.contains('G75')) {
        multiQuad = true;
        cmd = cmd.replaceAll('G75', '');
      }
      if (cmd.contains('G70')) {
        toMm = 25.4;
        cmd = cmd.replaceAll('G70', '');
      }
      if (cmd.contains('G71')) {
        toMm = 1.0;
        cmd = cmd.replaceAll('G71', '');
      }

      final gMatch = RegExp(r'G0?([123])(?=\D|$)').firstMatch(cmd);
      if (gMatch != null) {
        interpMode = int.parse(gMatch.group(1)!);
      }

      final dSel = RegExp(r'^(?:G54)?D0*([1-9]\d+)$').firstMatch(cmd);
      if (dSel != null && !cmd.contains('X') && !cmd.contains('Y')) {
        activeAperture = int.parse(dSel.group(1)!);
        continue;
      }

      final xm = RegExp(r'X([+-]?[0-9.]+)').firstMatch(cmd);
      final ym = RegExp(r'Y([+-]?[0-9.]+)').firstMatch(cmd);
      final im = RegExp(r'I([+-]?[0-9.]+)').firstMatch(cmd);
      final jm = RegExp(r'J([+-]?[0-9.]+)').firstMatch(cmd);
      final dm = RegExp(r'D0?([123])$').firstMatch(cmd);

      if (xm == null && ym == null && dm == null) continue;

      final nx = xm == null
          ? cur.dx
          : (incremental ? cur.dx : 0.0) + parseCoord(xm.group(1)!, intX, decX);
      final ny = ym == null
          ? cur.dy
          : (incremental ? cur.dy : 0.0) + parseCoord(ym.group(1)!, intY, decY);
      final next = Offset(nx, ny);
      final dOp = dm == null ? 1 : int.parse(dm.group(1)!);

      final ap = apertures[activeAperture] ??
          const GerberAperture(shape: ApertureShape.circle, w: 0.2, h: 0.2);

      if (dOp == 2) {
        if (inRegion) {
          if (regionPts.length >= 3) {
            regions.add(GerberRegion(regionPts, dark: dark));
          }
          regionPts = <Offset>[next];
        }
      } else if (dOp == 3) {
        flashes.add(GerberFlash(next, ap, dark: dark));
      } else if (dOp == 1) {
        if (interpMode == 1 || (im == null && jm == null)) {
          if (inRegion) {
            if (regionPts.isEmpty) regionPts.add(cur);
            regionPts.add(next);
          } else {
            strokes.add(GerberStroke(cur, next, ap.w, dark: dark));
          }
        } else {
          final ioff = im == null ? 0.0 : parseCoord(im.group(1)!, intX, decX);
          final joff = jm == null ? 0.0 : parseCoord(jm.group(1)!, intY, decY);
          final arcPts = _arcPoints(
            cur,
            next,
            Offset(cur.dx + ioff, cur.dy + joff),
            cw: interpMode == 2,
            multiQuad: multiQuad,
          );
          if (inRegion) {
            if (regionPts.isEmpty) regionPts.add(arcPts.first);
            regionPts.addAll(arcPts.skip(1));
          } else {
            for (var k = 1; k < arcPts.length; k++) {
              strokes.add(GerberStroke(arcPts[k - 1], arcPts[k], ap.w, dark: dark));
            }
          }
        }
      }
      cur = next;
    }

    if (inRegion && regionPts.length >= 3) {
      regions.add(GerberRegion(regionPts, dark: dark));
    }

    return GerberLayer(
      name: name,
      kind: kind,
      strokes: strokes,
      flashes: flashes,
      regions: regions,
      holes: const [],
      bounds: _computeBounds(strokes, flashes, regions, const []),
    );
  }

  static List<Offset> _arcPoints(
    Offset a,
    Offset b,
    Offset center, {
    required bool cw,
    required bool multiQuad,
  }) {
    final r = (a - center).distance;
    if (r < 1e-6) return [a, b];
    final a0 = math.atan2(a.dy - center.dy, a.dx - center.dx);
    final a1 = math.atan2(b.dy - center.dy, b.dx - center.dx);
    var sweep = a1 - a0;
    if (cw) {
      if (sweep >= 0) sweep -= 2 * math.pi;
      if (sweep == 0 && multiQuad && (a - b).distance < 1e-4) sweep = -2 * math.pi;
    } else {
      if (sweep <= 0) sweep += 2 * math.pi;
      if (sweep == 0 && multiQuad && (a - b).distance < 1e-4) sweep = 2 * math.pi;
    }
    final steps = math.max(8, (sweep.abs() * r / 0.25).ceil().clamp(8, 128));
    return [
      a,
      for (var k = 1; k < steps; k++)
        Offset(
          center.dx + math.cos(a0 + sweep * k / steps) * r,
          center.dy + math.sin(a0 + sweep * k / steps) * r,
        ),
      b,
    ];
  }

  static Rect _computeBounds(
    List<GerberStroke> strokes,
    List<GerberFlash> flashes,
    List<GerberRegion> regions,
    List<DrillHole> holes,
  ) {
    var minX = double.infinity, minY = double.infinity;
    var maxX = -double.infinity, maxY = -double.infinity;
    void addPt(double x, double y, double pad) {
      if (x - pad < minX) minX = x - pad;
      if (y - pad < minY) minY = y - pad;
      if (x + pad > maxX) maxX = x + pad;
      if (y + pad > maxY) maxY = y + pad;
    }

    for (final s in strokes) {
      final p = s.width * 0.5;
      addPt(s.a.dx, s.a.dy, p);
      addPt(s.b.dx, s.b.dy, p);
    }
    for (final f in flashes) {
      addPt(f.at.dx, f.at.dy, math.max(f.aperture.w, f.aperture.h) * 0.5);
    }
    for (final r in regions) {
      for (final p in r.points) {
        addPt(p.dx, p.dy, 0);
      }
    }
    for (final h in holes) {
      addPt(h.at.dx, h.at.dy, h.diameter * 0.5);
    }
    if (!minX.isFinite) return Rect.zero;
    return Rect.fromLTRB(minX, minY, maxX, maxY);
  }
}
