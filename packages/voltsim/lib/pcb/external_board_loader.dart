import 'dart:convert';
import 'dart:typed_data';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show Offset, Rect;

import 'package:file_picker/file_picker.dart';

import 'gerber_parser.dart';
import 'pcb_footprints.dart';
import 'pcb_layout.dart';
import 'pcb_objects.dart';
import 'pcb_routing.dart';

class LoadedExternalBoard {
  const LoadedExternalBoard({required this.name, required this.layout});
  final String name;
  final PcbLayout layout;
}

class ExternalBoardLoader {
  ExternalBoardLoader._();

  static Future<LoadedExternalBoard?> pickAndLoad() async {
    final picked = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: const [
        'kicad_pcb', 'voltpcb', 'json',
        'zip', 'gbr', 'gtl', 'gbl', 'gts', 'gbs', 'gto', 'gbo',
        'gtp', 'gbp', 'gm1', 'gko', 'drl', 'xln', 'g1', 'g2', 'g3', 'g4',
      ],
    );
    final path = picked?.path;
    if (path == null) return null;
    final name = path.split(RegExp(r'[/\\]')).last;
    final lower = path.toLowerCase();

    if (lower.endsWith('.kicad_pcb')) {
      final raw = await File(path).readAsString();
      return LoadedExternalBoard(name: name, layout: fromKicadPcb(raw));
    }
    if (lower.endsWith('.voltpcb') || lower.endsWith('.json')) {
      final raw = await File(path).readAsString();
      return LoadedExternalBoard(
        name: name,
        layout: fromVoltPcb(jsonDecode(raw) as Map<String, dynamic>),
      );
    }

    final bytes = await File(path).readAsBytes();
    final files = lower.endsWith('.zip')
        ? ZipReader.extract(bytes)
        : <String, Uint8List>{name: bytes};
    final board = GerberParser.parseFiles(files, title: name);
    if (board.layers.isEmpty) {
      throw const FormatException('No readable Gerber or drill layers found.');
    }
    return LoadedExternalBoard(name: name, layout: fromGerberBoard(board));
  }

  /// Converts a parsed Gerber/Excellon board into a [PcbLayout] for the router screen.
  static PcbLayout fromGerberBoard(GerberBoard board) {
    final w = math.max(10.0, board.width);
    final h = math.max(10.0, board.height);
    final ox = board.bounds.left;
    final oy = board.bounds.top;
    Offset toBoard(Offset p) => Offset(p.dx - ox, h - (p.dy - oy));

    final layout = PcbLayout(width: w, height: h);
    final innerCount =
        board.layers.where((l) => l.kind == GerberKind.innerCopper).length;
    if (innerCount > 0) {
      final total = (2 + innerCount).clamp(2, kMaxLayers);
      layout.setCopperLayers(total.isOdd ? total + 1 : total);
    }

    // Board outline: pick the largest closed loop (handles cutouts/slots too).
    for (final l in board.layers) {
      if (l.kind == GerberKind.outline && l.strokes.isNotEmpty) {
        final segs = <(Offset, Offset)>[
          for (final s in l.strokes) (toBoard(s.a), toBoard(s.b)),
        ];
        final loops = _chainAllLoops(segs);
        List<Offset>? bestPoly;
        var bestArea = -1.0;
        for (final loop in loops) {
          if (loop.length < 3) continue;
          var minX = loop.first.dx, maxX = loop.first.dx;
          var minY = loop.first.dy, maxY = loop.first.dy;
          for (final p in loop) {
            minX = math.min(minX, p.dx);
            maxX = math.max(maxX, p.dx);
            minY = math.min(minY, p.dy);
            maxY = math.max(maxY, p.dy);
          }
          final area = (maxX - minX) * (maxY - minY);
          if (area > bestArea) {
            bestArea = area;
            bestPoly = loop;
          }
        }
        if (bestPoly != null) {
          layout.setCustomOutline(bestPoly);
        }
        break;
      }
    }

    // Collect PTH vs NPTH drill holes.
    final drills = <(Offset, double)>[];
    for (final l in board.layers) {
      if (l.kind == GerberKind.drill) {
        final isNpth = l.name.toLowerCase().contains('npth');
        for (final d in l.holes) {
          final pos = toBoard(d.at);
          if (isNpth) {
            layout.items.add(PcbHole(layout.newId(), pos, d.diameter));
          } else {
            drills.add((pos, d.diameter));
          }
        }
      }
    }
    final usedDrills = List<bool>.filled(drills.length, false);

    double takeMatchingDrill(Offset pos) {
      for (var i = 0; i < drills.length; i++) {
        if (!usedDrills[i] && (drills[i].$1 - pos).distance < 0.15) {
          usedDrills[i] = true;
          return drills[i].$2;
        }
      }
      return 0;
    }

    final topPads = <PcbPad>[];
    final botPads = <PcbPad>[];
    final cx = layout.width / 2;
    final cy = layout.height / 2;
    var innerIdx = 2;

    for (final l in board.layers) {
      int? copperLayer;
      if (l.kind == GerberKind.topCopper) {
        copperLayer = kTopLayer;
      } else if (l.kind == GerberKind.bottomCopper) {
        copperLayer = kBottomLayer;
      } else if (l.kind == GerberKind.innerCopper) {
        copperLayer = (innerIdx++).clamp(2, layout.copperLayers - 1);
      }

      if (copperLayer != null) {
        for (final s in l.strokes) {
          if (!s.dark) continue;
          layout.tracks.add(
            PcbTrack(
              id: layout.newId(),
              layer: copperLayer,
              width: math.max(0.05, s.width),
              net: 'GERBER',
              points: [toBoard(s.a), toBoard(s.b)],
            ),
          );
        }
        for (final r in l.regions) {
          if (!r.dark || r.points.length < 3) continue;
          layout.pours.add(
            PcbPour(
              id: layout.newId(),
              layer: copperLayer,
              net: 'GERBER',
              points: [for (final p in r.points) toBoard(p)],
            ),
          );
        }
        if (copperLayer == kTopLayer || copperLayer == kBottomLayer) {
          for (final f in l.flashes) {
            if (!f.dark) continue;
            final pos = toBoard(f.at);
            final drill = takeMatchingDrill(pos);
            final shape = switch (f.aperture.shape) {
              ApertureShape.rect => PadShape.rect,
              ApertureShape.obround => PadShape.oval,
              _ => PadShape.circle,
            };
            final isBot = copperLayer == kBottomLayer;
            final target = isBot ? botPads : topPads;
            final lx = isBot ? -(pos.dx - cx) : (pos.dx - cx);
            final ly = pos.dy - cy;
            target.add(
              PcbPad(
                '${target.length + 1}',
                lx,
                ly,
                math.max(0.1, f.aperture.w),
                math.max(0.1, f.aperture.h),
                drill,
                shape,
              ),
            );
          }
        }
      } else if (l.kind == GerberKind.topSilk || l.kind == GerberKind.bottomSilk) {
        final gl = l.kind == GerberKind.bottomSilk
            ? GraphicLayer.bottomSilk
            : GraphicLayer.topSilk;
        for (final s in l.strokes) {
          if (!s.dark) continue;
          layout.items.add(
            PcbGraphic(
              layout.newId(),
              GraphicKind.line,
              [toBoard(s.a), toBoard(s.b)],
              layer: gl,
              width: math.max(0.05, s.width),
            ),
          );
        }
      }
    }

    // Remaining unmatched drills become vias.
    for (var i = 0; i < drills.length; i++) {
      if (usedDrills[i]) continue;
      final (pos, dia) = drills[i];
      layout.vias.add(
        PcbVia(
          id: layout.newId(),
          x: pos.dx,
          y: pos.dy,
          net: 'GERBER',
          diameter: dia + 0.4,
          drill: dia,
        ),
      );
    }

    void addPadCarrier(String ref, List<PcbPad> pads, int side) {
      if (pads.isEmpty) return;
      final fp = Footprint(
        name: ref,
        category: 'Gerber',
        pads: pads,
        lines: const [],
        circles: const [],
        halfW: layout.width / 2,
        halfH: layout.height / 2,
      );
      layout.parts.add(
        PlacedPart(
          ref: ref,
          value: 'Gerber',
          type: 'gerber',
          footprint: fp,
          x: cx,
          y: cy,
          side: side,
          locked: true,
        ),
      );
    }

    addPadCarrier('GERBER_TOP', topPads, kTopLayer);
    addPadCarrier('GERBER_BOT', botPads, kBottomLayer);
    return layout;
  }

  /// Loads a standalone .voltpcb JSON file without requiring the original schematic.
  static PcbLayout fromVoltPcb(Map<String, dynamic> saved) {
    final layout = PcbLayout(
      width: (saved['width'] is num && (saved['width'] as num) > 1)
          ? (saved['width'] as num).toDouble()
          : 60,
      height: (saved['height'] is num && (saved['height'] as num) > 1)
          ? (saved['height'] as num).toDouble()
          : 40,
    );

    final parts = saved['parts'];
    if (parts is List) {
      for (final e in parts) {
        if (e is! Map || e['ref'] is! String) continue;
        final fpName = e['fp'] is String ? e['fp'] as String : 'PinHeader_1x02';
        final fp = footprintByName(fpName) ??
            Footprint(
              name: fpName,
              pads: const [
                PcbPad('1', -1.27, 0, 1.6, 1.6, 0.9, PadShape.circle),
                PcbPad('2', 1.27, 0, 1.6, 1.6, 0.9, PadShape.circle),
              ],
              lines: _boxLines(4.5, 2.5),
              circles: const [],
              halfW: 2.5,
              halfH: 1.5,
            );
        layout.parts.add(
          PlacedPart(
            ref: e['ref'] as String,
            value: e['value'] is String ? e['value'] as String : '',
            type: 'external',
            footprint: fp,
            x: (e['x'] is num) ? (e['x'] as num).toDouble() : 10,
            y: (e['y'] is num) ? (e['y'] as num).toDouble() : 10,
            rotation: (e['rot'] is num) ? (e['rot'] as num).toInt() : 0,
            side: e['side'] == kBottomLayer ? kBottomLayer : kTopLayer,
            locked: e['locked'] == true,
          ),
        );
      }
    }

    layout.restore(saved);
    return layout;
  }

  /// Clean-room KiCad S-expression (.kicad_pcb) importer.
  static PcbLayout fromKicadPcb(String source) {
    final tokens = _tokenize(source);
    final root = _parseExprList(tokens);
    final boardNode = root.firstWhere(
      (e) => e is List && e.isNotEmpty && e.first == 'kicad_pcb',
      orElse: () => throw const FormatException('Not a valid .kicad_pcb file'),
    ) as List;

    final netsById = <int, String>{};
    final copperLayerMap = <String, int>{
      'F.Cu': kTopLayer,
      'B.Cu': kBottomLayer,
    };

    for (final item in boardNode.skip(1)) {
      if (item is! List || item.isEmpty) continue;
      if (item.first == 'net' && item.length >= 3) {
        final id = _asInt(item[1]);
        final name = _asStr(item[2]);
        if (id != null && name.isNotEmpty) netsById[id] = name;
      } else if (item.first == 'layers') {
        var innerIdx = 2;
        for (final l in item.skip(1)) {
          if (l is! List || l.length < 3) continue;
          final lname = _asStr(l[1]);
          final ltype = _asStr(l[2]);
          if (lname == 'F.Cu') {
            copperLayerMap[lname] = kTopLayer;
          } else if (lname == 'B.Cu') {
            copperLayerMap[lname] = kBottomLayer;
          } else if ((ltype == 'signal' || ltype == 'power' || ltype == 'mixed') &&
              innerIdx < kMaxLayers) {
            copperLayerMap[lname] = innerIdx++;
          }
        }
      }
    }

    final layout = PcbLayout();
    layout.setCopperLayers(math.max(2, copperLayerMap.length));

    final edgeSegments = <(Offset, Offset)>[];
    final edgeRects = <Rect>[];

    var anonIdx = 1;
    for (final item in boardNode.skip(1)) {
      if (item is! List || item.isEmpty) continue;
      final tag = item.first;

      if (tag == 'footprint' || tag == 'module') {
        final fpName = item.length > 1 ? _asStr(item[1]) : 'Footprint';
        final at = _findAt(item);
        final fx = at.$1, fy = at.$2, fRotCcw = at.$3;
        final layerName = _findStr1(item, 'layer') ?? 'F.Cu';
        final side = layerName == 'B.Cu' ? kBottomLayer : kTopLayer;

        var ref = 'U${anonIdx++}';
        var val = '';
        final pads = <PcbPad>[];
        final lines = <SilkLine>[];
        final circles = <SilkCircle>[];
        final localPadNets = <(String, String)>[];

        final rotRad = -fRotCcw * math.pi / 180.0;
        Offset rotLocal(double lx, double ly) {
          final c = math.cos(rotRad), s = math.sin(rotRad);
          return Offset(lx * c - ly * s, lx * s + ly * c);
        }

        for (final sub in item.skip(2)) {
          if (sub is! List || sub.isEmpty) continue;
          final stag = sub.first;
          if (stag == 'property' && sub.length >= 3) {
            final k = _asStr(sub[1]);
            final v = _asStr(sub[2]);
            if (k == 'Reference' && v.isNotEmpty) ref = v;
            if (k == 'Value') val = v;
          } else if (stag == 'fp_text' && sub.length >= 3) {
            final k = _asStr(sub[1]);
            final v = _asStr(sub[2]);
            if (k == 'reference' && v.isNotEmpty) ref = v;
            if (k == 'value') val = v;
          } else if (stag == 'fp_line') {
            final st = _findXy(sub, 'start');
            final en = _findXy(sub, 'end');
            if (st != null && en != null) {
              final a = rotLocal(st.dx, st.dy);
              final b = rotLocal(en.dx, en.dy);
              lines.add(SilkLine(a.dx, a.dy, b.dx, b.dy));
            }
          } else if (stag == 'fp_rect') {
            final st = _findXy(sub, 'start');
            final en = _findXy(sub, 'end');
            if (st != null && en != null) {
              final pts = [
                rotLocal(st.dx, st.dy),
                rotLocal(en.dx, st.dy),
                rotLocal(en.dx, en.dy),
                rotLocal(st.dx, en.dy),
              ];
              for (var k = 0; k < 4; k++) {
                final a = pts[k], b = pts[(k + 1) % 4];
                lines.add(SilkLine(a.dx, a.dy, b.dx, b.dy));
              }
            }
          } else if (stag == 'fp_circle') {
            final ce = _findXy(sub, 'center');
            final en = _findXy(sub, 'end');
            if (ce != null && en != null) {
              final c = rotLocal(ce.dx, ce.dy);
              circles.add(SilkCircle(c.dx, c.dy, (en - ce).distance));
            }
          } else if (stag == 'pad' && sub.length >= 4) {
            final pNum = _asStr(sub[1]);
            final pType = _asStr(sub[2]);
            final pShapeStr = _asStr(sub[3]);
            final pat = _findAt(sub);
            final size = _findXy(sub, 'size') ?? const Offset(1.2, 1.2);
            final drill = _findDrill(sub);
            if (pType == 'np_thru_hole') {
              final absPos = Offset(fx, fy) + rotLocal(pat.$1, pat.$2);
              layout.items.add(
                PcbHole(layout.newId(), absPos, drill > 0 ? drill : size.dx),
              );
              continue;
            }
            final relPos = rotLocal(pat.$1, pat.$2);
            final netNode = _findSub(sub, 'net');
            if (netNode != null && netNode.length >= 3) {
              final netName = _asStr(netNode[2]);
              if (netName.isNotEmpty) {
                localPadNets.add((pNum.isEmpty ? '${pads.length + 1}' : pNum, netName));
              }
            }
            final dRot = ((pat.$3 - fRotCcw).round() % 180).abs();
            final swap = dRot > 45 && dRot < 135;
            final pw = swap ? size.dy : size.dx;
            final ph = swap ? size.dx : size.dy;
            final shape = switch (pShapeStr) {
              'rect' || 'roundrect' => PadShape.rect,
              'oval' => PadShape.oval,
              _ => PadShape.circle,
            };
            final localX = side == kBottomLayer ? -relPos.dx : relPos.dx;
            pads.add(
              PcbPad(
                pNum.isEmpty ? '${pads.length + 1}' : pNum,
                localX,
                relPos.dy,
                pw,
                ph,
                pType == 'thru_hole' ? (drill > 0 ? drill : 0.8) : 0,
                shape,
              ),
            );
          }
        }

        var maxX = 1.5, maxY = 1.5;
        for (final p in pads) {
          maxX = math.max(maxX, p.x.abs() + p.w * 0.5 + 0.3);
          maxY = math.max(maxY, p.y.abs() + p.h * 0.5 + 0.3);
        }
        for (final l in lines) {
          maxX = math.max(maxX, math.max(l.x1.abs(), l.x2.abs()) + 0.2);
          maxY = math.max(maxY, math.max(l.y1.abs(), l.y2.abs()) + 0.2);
        }
        final outLines = side == kBottomLayer
            ? [for (final l in lines) SilkLine(-l.x1, l.y1, -l.x2, l.y2)]
            : lines;
        final outCircles = side == kBottomLayer
            ? [for (final c in circles) SilkCircle(-c.cx, c.cy, c.r)]
            : circles;

        final fp = Footprint(
          name: fpName,
          pads: pads,
          lines: outLines,
          circles: outCircles,
          halfW: maxX,
          halfH: maxY,
        );
        layout.parts.add(
          PlacedPart(
            ref: ref,
            value: val,
            type: 'kicad',
            footprint: fp,
            x: fx,
            y: fy,
            rotation: 0,
            side: side,
          ),
        );
        for (final (pNum, netName) in localPadNets) {
          layout.padNet['$ref/$pNum'] = netName;
          layout.nets.putIfAbsent(netName, () => []).add(MapEntry(ref, pNum));
        }
      } else if (tag == 'segment') {
        final st = _findXy(item, 'start');
        final en = _findXy(item, 'end');
        final w = _findDouble1(item, 'width') ?? 0.25;
        final lname = _findStr1(item, 'layer') ?? 'F.Cu';
        final netId = _findInt1(item, 'net') ?? 0;
        final net = netsById[netId] ?? '';
        if (st != null && en != null) {
          layout.tracks.add(
            PcbTrack(
              id: layout.newId(),
              layer: copperLayerMap[lname] ?? kTopLayer,
              width: w,
              net: net,
              points: [st, en],
            ),
          );
        }
      } else if (tag == 'arc') {
        final st = _findXy(item, 'start');
        final mid = _findXy(item, 'mid');
        final en = _findXy(item, 'end');
        final w = _findDouble1(item, 'width') ?? 0.25;
        final lname = _findStr1(item, 'layer') ?? 'F.Cu';
        final netId = _findInt1(item, 'net') ?? 0;
        if (st != null && mid != null && en != null) {
          layout.tracks.add(
            PcbTrack(
              id: layout.newId(),
              layer: copperLayerMap[lname] ?? kTopLayer,
              width: w,
              net: netsById[netId] ?? '',
              points: [st, mid, en],
            ),
          );
        }
      } else if (tag == 'via') {
        final at = _findAt(item);
        final size = _findDouble1(item, 'size') ?? 0.8;
        final drill = _findDouble1(item, 'drill') ?? 0.4;
        final netId = _findInt1(item, 'net') ?? 0;
        layout.vias.add(
          PcbVia(
            id: layout.newId(),
            x: at.$1,
            y: at.$2,
            net: netsById[netId] ?? '',
            diameter: size,
            drill: drill,
          ),
        );
      } else if (tag == 'zone') {
        final netName = _findStr1(item, 'net_name') ??
            netsById[_findInt1(item, 'net') ?? 0] ??
            '';
        final lname = _findStr1(item, 'layer') ??
            _findStr1(_findSub(item, 'layers') ?? const [], 'layers') ??
            'F.Cu';
        final poly = _findSub(item, 'polygon');
        final ptsNode = poly == null ? null : _findSub(poly, 'pts');
        if (ptsNode != null) {
          final pts = _readPts(ptsNode);
          if (pts.length >= 3) {
            layout.pours.add(
              PcbPour(
                id: layout.newId(),
                layer: copperLayerMap[lname] ?? kTopLayer,
                net: netName,
                points: pts,
              ),
            );
          }
        }
      } else if (tag == 'gr_line' || tag == 'gr_rect' || tag == 'gr_circle' || tag == 'gr_text') {
        final lname = _findStr1(item, 'layer') ?? 'F.SilkS';
        if (lname == 'Edge.Cuts') {
          if (tag == 'gr_line') {
            final st = _findXy(item, 'start');
            final en = _findXy(item, 'end');
            if (st != null && en != null) edgeSegments.add((st, en));
          } else if (tag == 'gr_rect') {
            final st = _findXy(item, 'start');
            final en = _findXy(item, 'end');
            if (st != null && en != null) edgeRects.add(Rect.fromPoints(st, en));
          }
        } else {
          final glayer = lname.startsWith('B.Silk')
              ? GraphicLayer.bottomSilk
              : (lname.startsWith('F.Silk')
                  ? GraphicLayer.topSilk
                  : GraphicLayer.document);
          if (tag == 'gr_line') {
            final st = _findXy(item, 'start');
            final en = _findXy(item, 'end');
            if (st != null && en != null) {
              layout.items.add(
                PcbGraphic(layout.newId(), GraphicKind.line, [st, en], layer: glayer),
              );
            }
          } else if (tag == 'gr_rect') {
            final st = _findXy(item, 'start');
            final en = _findXy(item, 'end');
            if (st != null && en != null) {
              layout.items.add(
                PcbGraphic(layout.newId(), GraphicKind.rect, [st, en], layer: glayer),
              );
            }
          } else if (tag == 'gr_circle') {
            final ce = _findXy(item, 'center');
            final en = _findXy(item, 'end');
            if (ce != null && en != null) {
              layout.items.add(
                PcbGraphic(layout.newId(), GraphicKind.circle, [ce, en], layer: glayer),
              );
            }
          } else if (tag == 'gr_text' && item.length >= 3) {
            final txt = _asStr(item[1]);
            final at = _findAt(item);
            if (txt.isNotEmpty) {
              layout.items.add(
                PcbText(
                  layout.newId(),
                  Offset(at.$1, at.$2),
                  txt,
                  layer: glayer,
                  rotation: ((360 - at.$3.round()) % 360),
                ),
              );
            }
          }
        }
      }
    }

    layout.nets.removeWhere((_, v) => v.length < 2);

    if (edgeRects.isNotEmpty) {
      final r = edgeRects.first;
      layout.setCustomOutline([r.topLeft, r.topRight, r.bottomRight, r.bottomLeft]);
    } else if (edgeSegments.isNotEmpty) {
      final poly = _chainSegments(edgeSegments);
      if (poly.length >= 3) {
        layout.setCustomOutline(poly);
      } else {
        final pts = [for (final s in edgeSegments) ...[s.$1, s.$2]];
        _fitFromPoints(layout, pts, margin: 0);
      }
    } else {
      final pts = <Offset>[
        for (final p in layout.parts) Offset(p.x, p.y),
        for (final t in layout.tracks) ...t.points,
        for (final v in layout.vias) v.at,
      ];
      _fitFromPoints(layout, pts, margin: 5);
    }

    if (layout.shape == BoardShape.custom && layout.customOutline.isNotEmpty) {
      var minX = double.infinity, minY = double.infinity;
      for (final p in layout.customOutline) {
        minX = math.min(minX, p.dx);
        minY = math.min(minY, p.dy);
      }
      if (minX.isFinite && (minX.abs() > 0.01 || minY.abs() > 0.01)) {
        final shifted = [for (final p in layout.customOutline) Offset(p.dx - minX, p.dy - minY)];
        final d = Offset(-minX, -minY);
        for (final p in layout.parts) {
          p.x += d.dx;
          p.y += d.dy;
        }
        for (final t in layout.tracks) {
          for (var i = 0; i < t.points.length; i++) {
            t.points[i] += d;
          }
        }
        for (final v in layout.vias) {
          v.x += d.dx;
          v.y += d.dy;
        }
        for (final q in layout.pours) {
          for (var i = 0; i < q.points.length; i++) {
            q.points[i] += d;
          }
        }
        for (final it in layout.items) {
          it.move(d);
        }
        layout.setCustomOutline(shifted);
      }
    }

    return layout;
  }

  static void _fitFromPoints(PcbLayout layout, List<Offset> pts, {required double margin}) {
    if (pts.isEmpty) return;
    var minX = double.infinity, minY = double.infinity;
    var maxX = -double.infinity, maxY = -double.infinity;
    for (final p in pts) {
      minX = math.min(minX, p.dx);
      minY = math.min(minY, p.dy);
      maxX = math.max(maxX, p.dx);
      maxY = math.max(maxY, p.dy);
    }
    final dx = margin - minX, dy = margin - minY;
    for (final p in layout.parts) {
      p.x += dx;
      p.y += dy;
    }
    for (final t in layout.tracks) {
      for (var i = 0; i < t.points.length; i++) {
        t.points[i] += Offset(dx, dy);
      }
    }
    for (final v in layout.vias) {
      v.x += dx;
      v.y += dy;
    }
    for (final q in layout.pours) {
      for (var i = 0; i < q.points.length; i++) {
        q.points[i] += Offset(dx, dy);
      }
    }
    for (final it in layout.items) {
      it.move(Offset(dx, dy));
    }
    layout.width = math.max(20.0, (maxX - minX) + margin * 2);
    layout.height = math.max(20.0, (maxY - minY) + margin * 2);
  }

  static List<List<Offset>> _chainAllLoops(List<(Offset, Offset)> segs) {
    final rem = List<(Offset, Offset)>.from(segs);
    final loops = <List<Offset>>[];
    while (rem.isNotEmpty) {
      final first = rem.removeAt(0);
      final poly = <Offset>[first.$1, first.$2];
      while (rem.isNotEmpty) {
        final last = poly.last;
        var best = -1;
        var bestD = 0.08;
        var rev = false;
        for (var i = 0; i < rem.length; i++) {
          final da = (rem[i].$1 - last).distance;
          final db = (rem[i].$2 - last).distance;
          if (da < bestD) {
            bestD = da;
            best = i;
            rev = false;
          }
          if (db < bestD) {
            bestD = db;
            best = i;
            rev = true;
          }
        }
        if (best < 0) break;
        final s = rem.removeAt(best);
        poly.add(rev ? s.$1 : s.$2);
      }
      if (poly.length > 2 && (poly.first - poly.last).distance < 0.08) {
        poly.removeLast();
      }
      loops.add(poly);
    }
    return loops;
  }

  static List<Offset> _chainSegments(List<(Offset, Offset)> segs) {
    final rem = List<(Offset, Offset)>.from(segs);
    final first = rem.removeAt(0);
    final poly = <Offset>[first.$1, first.$2];
    while (rem.isNotEmpty) {
      final last = poly.last;
      var best = -1;
      var bestD = 0.05;
      var rev = false;
      for (var i = 0; i < rem.length; i++) {
        final da = (rem[i].$1 - last).distance;
        final db = (rem[i].$2 - last).distance;
        if (da < bestD) {
          bestD = da;
          best = i;
          rev = false;
        }
        if (db < bestD) {
          bestD = db;
          best = i;
          rev = true;
        }
      }
      if (best < 0) break;
      final s = rem.removeAt(best);
      poly.add(rev ? s.$1 : s.$2);
    }
    if (poly.length > 2 && (poly.first - poly.last).distance < 0.05) {
      poly.removeLast();
    }
    return poly;
  }

  static List<SilkLine> _boxLines(double w, double h) => [
    SilkLine(-w / 2, -h / 2, w / 2, -h / 2),
    SilkLine(w / 2, -h / 2, w / 2, h / 2),
    SilkLine(w / 2, h / 2, -w / 2, h / 2),
    SilkLine(-w / 2, h / 2, -w / 2, -h / 2),
  ];

  static List<String> _tokenize(String src) {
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

  static List<dynamic> _parseExprList(List<String> tokens) {
    final stack = <List<dynamic>>[<dynamic>[]];
    for (final tok in tokens) {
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

  static String _asStr(dynamic v) => v is String ? v : '';
  static int? _asInt(dynamic v) => v is String ? int.tryParse(v) : null;
  static double? _asDouble(dynamic v) => v is String ? double.tryParse(v) : null;

  static List<dynamic>? _findSub(List<dynamic> list, String tag) {
    for (final e in list) {
      if (e is List && e.isNotEmpty && e.first == tag) return e;
    }
    return null;
  }

  static String? _findStr1(List<dynamic> list, String tag) {
    final s = _findSub(list, tag);
    return (s != null && s.length >= 2) ? _asStr(s[1]) : null;
  }

  static int? _findInt1(List<dynamic> list, String tag) {
    final s = _findSub(list, tag);
    return (s != null && s.length >= 2) ? _asInt(s[1]) : null;
  }

  static double? _findDouble1(List<dynamic> list, String tag) {
    final s = _findSub(list, tag);
    return (s != null && s.length >= 2) ? _asDouble(s[1]) : null;
  }

  static (double, double, double) _findAt(List<dynamic> list) {
    final s = _findSub(list, 'at');
    if (s == null || s.length < 3) return (0, 0, 0);
    return (
      _asDouble(s[1]) ?? 0,
      _asDouble(s[2]) ?? 0,
      s.length >= 4 ? (_asDouble(s[3]) ?? 0) : 0,
    );
  }

  static Offset? _findXy(List<dynamic> list, String tag) {
    final s = _findSub(list, tag);
    if (s == null || s.length < 3) return null;
    final x = _asDouble(s[1]);
    final y = _asDouble(s[2]);
    return (x != null && y != null) ? Offset(x, y) : null;
  }

  static double _findDrill(List<dynamic> list) {
    final s = _findSub(list, 'drill');
    if (s == null) return 0;
    for (final e in s.skip(1)) {
      final d = _asDouble(e);
      if (d != null && d > 0) return d;
    }
    return 0;
  }

  static List<Offset> _readPts(List<dynamic> ptsNode) {
    final out = <Offset>[];
    for (final p in ptsNode.skip(1)) {
      if (p is List && p.length >= 3 && p.first == 'xy') {
        final x = _asDouble(p[1]);
        final y = _asDouble(p[2]);
        if (x != null && y != null) out.add(Offset(x, y));
      }
    }
    return out;
  }
}
