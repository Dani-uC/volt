import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../voltSim/desktop/workspace.dart';
import 'external_board_loader.dart';
import 'gerber_parser.dart';
import 'pcb_editor_screen.dart';
import 'viewer3d/pcb_3d_screen.dart';

class GerberViewerScreen extends StatefulWidget {
  const GerberViewerScreen({super.key, this.initialBoard});

  final GerberBoard? initialBoard;

  static Future<void> open(BuildContext context, {GerberBoard? board}) =>
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          fullscreenDialog: true,
          builder: (_) => GerberViewerScreen(initialBoard: board),
        ),
      );

  @override
  State<GerberViewerScreen> createState() => _GerberViewerScreenState();
}

class _GerberViewerScreenState extends State<GerberViewerScreen> {
  static const _bg = Color(0xFF090C10);
  static const _panel = Color(0xFF151A22);
  static const _line = Color(0xFF2E3744);
  static const _text = Color(0xFFE7ECF2);
  static const _dim = Color(0xFF8B96A8);
  static const _accent = Color(0xFF4CC9F0);

  GerberBoard? _board;
  double _scale = 8;
  Offset _origin = const Offset(60, 60);
  Size _viewSize = Size.zero;
  bool _needFit = true;
  bool _flipped = false;
  bool _mil = false;
  bool _measuring = false;
  Offset? _measureA;
  Offset? _measureB;
  Offset _cursorWorld = Offset.zero;
  final FocusNode _focus = FocusNode(debugLabel: 'gerber-canvas');

  @override
  void initState() {
    super.initState();
    _board = widget.initialBoard;
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _fit() {
    final b = _board;
    if (b == null || _viewSize.width < 80 || _viewSize.height < 80) return;
    final sx = (_viewSize.width - 80) / b.width;
    final sy = (_viewSize.height - 80) / b.height;
    _scale = math.min(sx, sy).clamp(1.0, 120.0).toDouble();
    _origin = Offset(
      (_viewSize.width - b.width * _scale) / 2,
      (_viewSize.height - b.height * _scale) / 2,
    );
    _needFit = false;
  }

  Offset _toWorld(Offset px) {
    final b = _board;
    if (b == null) return Offset.zero;
    final dx = (px.dx - _origin.dx) / _scale;
    final dy = (px.dy - _origin.dy) / _scale;
    final wx = _flipped ? b.bounds.right - dx : b.bounds.left + dx;
    final wy = b.bounds.top + (b.height - dy);
    return Offset(wx, wy);
  }

  Offset _toScreen(Offset w) {
    final b = _board!;
    final x = _flipped ? b.bounds.right - w.dx : w.dx - b.bounds.left;
    final y = b.height - (w.dy - b.bounds.top);
    return _origin + Offset(x, y) * _scale;
  }

  String _fmt(double mm) =>
      _mil ? (mm / 0.0254).toStringAsFixed(1) : mm.toStringAsFixed(2);
  String get _unit => _mil ? 'mil' : 'mm';

  Future<void> _openFileOrZip() async {
    final picked = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: const [
        'zip', 'gbr', 'gtl', 'gbl', 'gts', 'gbs', 'gto', 'gbo',
        'gtp', 'gbp', 'gm1', 'gko', 'drl', 'xln', 'g1', 'g2', 'g3', 'g4',
      ],
    );
    final path = picked?.path;
    if (path == null) return;
    final bytes = await File(path).readAsBytes();
    final name = path.split(RegExp(r'[/\\]')).last;
    final map = path.toLowerCase().endsWith('.zip')
        ? ZipReader.extract(bytes)
        : <String, Uint8List>{name: bytes};
    _loadParsed(GerberParser.parseFiles(map, title: name));
  }

  Future<void> _openFolder() async {
    final dirPath = await WorkspaceSettings.instance.pickFolder();
    if (dirPath == null) return;
    final dir = Directory(dirPath);
    final map = <String, Uint8List>{};
    await for (final ent in dir.list(followLinks: false)) {
      if (ent is File) {
        final name = ent.path.split(RegExp(r'[/\\]')).last;
        if (!name.toLowerCase().endsWith('.zip')) {
          map[name] = await ent.readAsBytes();
        }
      }
    }
    final title = dirPath.split(RegExp(r'[/\\]')).last;
    _loadParsed(GerberParser.parseFiles(map, title: title));
  }

  void _loadParsed(GerberBoard board) {
    if (!mounted) return;
    if (board.layers.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No readable Gerber or drill layers found.')),
      );
      return;
    }
    setState(() {
      _board = board;
      _needFit = true;
      _measureA = null;
      _measureB = null;
    });
  }

  void _openInRouter() {
    final b = _board;
    if (b == null) return;
    final layout = ExternalBoardLoader.fromGerberBoard(b);
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => PcbEditorScreen(initialLayout: layout, name: b.title),
      ),
    );
  }

  void _open3d() {
    final b = _board;
    if (b == null) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => Pcb3dScreen(
          name: b.title,
          sceneJson: b.to3dSceneJson(),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final b = _board;
    return Theme(
      data: ThemeData.dark(useMaterial3: true),
      child: Scaffold(
        backgroundColor: _bg,
        body: SafeArea(
          child: Column(
            children: [
              _toolbar(b),
              const Divider(height: 1, color: _line),
              Expanded(
                child: b == null
                    ? _emptyState()
                    : Row(
                        children: [
                          Expanded(child: _canvas(b)),
                          const VerticalDivider(width: 1, color: _line),
                          SizedBox(width: 270, child: _layersPanel(b)),
                        ],
                      ),
              ),
              const Divider(height: 1, color: _line),
              _statusBar(b),
            ],
          ),
        ),
      ),
    );
  }

  Widget _toolbar(GerberBoard? b) {
    Widget btn(String label, IconData icon, VoidCallback? onTap, {bool active = false}) =>
        Padding(
          padding: const EdgeInsets.only(right: 4),
          child: TextButton.icon(
            onPressed: onTap,
            icon: Icon(icon, size: 17, color: active ? _accent : _text),
            label: Text(label, style: TextStyle(color: active ? _accent : _text)),
          ),
        );
    return Container(
      color: _panel,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Row(
        children: [
          IconButton(
            tooltip: 'Back',
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Icons.arrow_back, color: _text),
          ),
          Text(
            b == null ? 'Gerber Viewer' : 'Gerber Viewer  ·  ${b.title}',
            style: const TextStyle(color: _text, fontWeight: FontWeight.w700, fontSize: 14),
          ),
          const SizedBox(width: 12),
          btn('Open ZIP / File…', Icons.file_open_outlined, _openFileOrZip),
          btn('Open Folder…', Icons.folder_open_outlined, _openFolder),
          const Spacer(),
          btn('Measure', Icons.square_foot, b == null ? null : () {
            setState(() {
              _measuring = !_measuring;
              _measureA = null;
              _measureB = null;
            });
          }, active: _measuring),
          btn('Flip bottom', Icons.flip, b == null ? null : () {
            setState(() {
              _flipped = !_flipped;
              _needFit = true;
            });
          }, active: _flipped),
          btn(_mil ? 'mil' : 'mm', Icons.straighten, () => setState(() => _mil = !_mil)),
          btn('Fit', Icons.fit_screen_outlined, b == null ? null : () => setState(() => _needFit = true)),
          btn('Open in Router', Icons.developer_board_outlined, b == null ? null : _openInRouter),
          btn('3D Board View', Icons.view_in_ar_outlined, b == null ? null : _open3d),
        ],
      ),
    );
  }

  Widget _emptyState() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.layers_outlined, size: 52, color: _dim),
          const SizedBox(height: 12),
          const Text(
            'Open a Gerber .zip archive, a folder of .gbr/.drl files, or a single layer file',
            style: TextStyle(color: _text, fontSize: 15),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 12,
            children: [
              FilledButton.icon(
                onPressed: _openFileOrZip,
                icon: const Icon(Icons.file_open_outlined),
                label: const Text('Open Gerber ZIP / File…'),
              ),
              OutlinedButton.icon(
                onPressed: _openFolder,
                icon: const Icon(Icons.folder_open_outlined),
                label: const Text('Open Gerber Folder…'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _canvas(GerberBoard b) {
    return LayoutBuilder(
      builder: (context, box) {
        _viewSize = Size(box.maxWidth, box.maxHeight);
        if (_needFit) _fit();
        return Focus(
          focusNode: _focus,
          autofocus: true,
          onKeyEvent: (_, e) {
            if (e is! KeyDownEvent) return KeyEventResult.ignored;
            if (e.logicalKey == LogicalKeyboardKey.keyF) {
              setState(() => _needFit = true);
              return KeyEventResult.handled;
            }
            if (e.logicalKey == LogicalKeyboardKey.keyQ) {
              setState(() => _mil = !_mil);
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: Listener(
            onPointerDown: (e) {
              _focus.requestFocus();
              if (_measuring && e.buttons == kPrimaryButton) {
                final w = _toWorld(e.localPosition);
                setState(() {
                  if (_measureA == null || _measureB != null) {
                    _measureA = w;
                    _measureB = null;
                  } else {
                    _measureB = w;
                  }
                });
              }
            },
            onPointerMove: (e) {
              setState(() {
                _cursorWorld = _toWorld(e.localPosition);
                if (!_measuring || e.buttons != kPrimaryButton) {
                  _origin += e.delta;
                }
              });
            },
            onPointerHover: (e) => setState(() => _cursorWorld = _toWorld(e.localPosition)),
            onPointerSignal: (e) {
              if (e is! PointerScrollEvent) return;
              final factor = math.exp(-e.scrollDelta.dy / 450);
              final next = (_scale * factor).clamp(0.5, 400.0).toDouble();
              final p = e.localPosition;
              setState(() {
                _origin = p - (p - _origin) * (next / _scale);
                _scale = next;
              });
            },
            child: ClipRect(
              child: CustomPaint(
                size: _viewSize,
                painter: _GerberPainter(
                  board: b,
                  toScreen: _toScreen,
                  scale: _scale,
                  measureA: _measureA,
                  measureB: _measureB,
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _layersPanel(GerberBoard b) {
    final holeCount = b.layers.fold<int>(0, (s, l) => s + l.holes.length);
    return Container(
      color: _panel,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('BOARD', style: TextStyle(color: _dim, fontSize: 11, fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                Text(
                  '${_fmt(b.width)} × ${_fmt(b.height)} $_unit',
                  style: const TextStyle(color: _text, fontFamily: 'monospace', fontSize: 13),
                ),
                Text(
                  '${b.layers.length} layers · $holeCount drills',
                  style: const TextStyle(color: _dim, fontSize: 12),
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: _line),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            child: Row(
              children: [
                const Text('LAYERS', style: TextStyle(color: _dim, fontSize: 11, fontWeight: FontWeight.w700)),
                const Spacer(),
                TextButton(
                  onPressed: () => setState(() {
                    for (final l in b.layers) {
                      l.visible = true;
                    }
                  }),
                  child: const Text('All', style: TextStyle(fontSize: 12)),
                ),
                TextButton(
                  onPressed: () => setState(() {
                    for (final l in b.layers) {
                      l.visible = false;
                    }
                  }),
                  child: const Text('None', style: TextStyle(fontSize: 12)),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              children: [
                for (final l in b.layers)
                  CheckboxListTile(
                    dense: true,
                    value: l.visible,
                    onChanged: (v) => setState(() => l.visible = v ?? true),
                    secondary: Container(
                      width: 12,
                      height: 12,
                      decoration: BoxDecoration(
                        color: l.kind.defaultColor,
                        shape: BoxShape.circle,
                      ),
                    ),
                    title: Text(l.kind.label, style: const TextStyle(color: _text, fontSize: 13)),
                    subtitle: Text(
                      l.name,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: _dim, fontSize: 11),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _statusBar(GerberBoard? b) {
    final dist = (_measureA != null && _measureB != null)
        ? '  ·  Measure: ${_fmt((_measureB! - _measureA!).distance)} $_unit'
        : (_measuring ? '  ·  Click two points to measure' : '');
    return Container(
      color: _panel,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Row(
        children: [
          Text(
            b == null
                ? 'Ready'
                : 'X: ${_fmt(_cursorWorld.dx)} $_unit   Y: ${_fmt(_cursorWorld.dy)} $_unit$dist',
            style: const TextStyle(color: _dim, fontSize: 12, fontFamily: 'monospace'),
          ),
          const Spacer(),
          const Text(
            'Drag to pan · Wheel to zoom · F to fit · Q for mm/mil',
            style: TextStyle(color: _dim, fontSize: 12),
          ),
        ],
      ),
    );
  }
}

class _GerberPainter extends CustomPainter {
  _GerberPainter({
    required this.board,
    required this.toScreen,
    required this.scale,
    required this.measureA,
    required this.measureB,
  });

  final GerberBoard board;
  final Offset Function(Offset) toScreen;
  final double scale;
  final Offset? measureA;
  final Offset? measureB;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFF000000));

    final ordered = List<GerberLayer>.from(board.layers)
      ..sort((a, b) => _drawOrder(a.kind).compareTo(_drawOrder(b.kind)));

    for (final l in ordered) {
      if (!l.visible) continue;
      final baseColor = l.kind.defaultColor;
      final alpha = (l.kind == GerberKind.topMask || l.kind == GerberKind.bottomMask)
          ? 0.45
          : 0.85;
      final color = baseColor.withValues(alpha: alpha);
      final fill = Paint()
        ..color = color
        ..style = PaintingStyle.fill;
      final clearFill = Paint()
        ..color = const Color(0xFF000000)
        ..style = PaintingStyle.fill;

      for (final r in l.regions) {
        if (r.points.length < 3) continue;
        final path = Path()..moveTo(toScreen(r.points.first).dx, toScreen(r.points.first).dy);
        for (var i = 1; i < r.points.length; i++) {
          final p = toScreen(r.points[i]);
          path.lineTo(p.dx, p.dy);
        }
        path.close();
        canvas.drawPath(path, r.dark ? fill : clearFill);
      }

      for (final s in l.strokes) {
        final pen = Paint()
          ..color = s.dark ? color : const Color(0xFF000000)
          ..strokeWidth = math.max(1.0, s.width * scale)
          ..strokeCap = StrokeCap.round
          ..style = PaintingStyle.stroke;
        canvas.drawLine(toScreen(s.a), toScreen(s.b), pen);
      }

      for (final f in l.flashes) {
        final p = toScreen(f.at);
        final w = math.max(1.5, f.aperture.w * scale);
        final h = math.max(1.5, f.aperture.h * scale);
        final paint = f.dark ? fill : clearFill;
        switch (f.aperture.shape) {
          case ApertureShape.rect:
            canvas.drawRect(Rect.fromCenter(center: p, width: w, height: h), paint);
            break;
          case ApertureShape.obround:
            canvas.drawRRect(
              RRect.fromRectAndRadius(
                Rect.fromCenter(center: p, width: w, height: h),
                Radius.circular(math.min(w, h) * 0.5),
              ),
              paint,
            );
            break;
          default:
            canvas.drawCircle(p, w * 0.5, paint);
        }
      }

      for (final d in l.holes) {
        final p = toScreen(d.at);
        final r = math.max(1.5, d.diameter * 0.5 * scale);
        canvas.drawCircle(p, r, Paint()..color = const Color(0xFF141820));
        canvas.drawCircle(
          p,
          r,
          Paint()
            ..color = baseColor
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.0,
        );
      }
    }

    if (measureA != null) {
      final a = toScreen(measureA!);
      final p = Paint()
        ..color = const Color(0xFF4CC9F0)
        ..strokeWidth = 1.5;
      canvas.drawCircle(a, 4, p);
      if (measureB != null) {
        final b = toScreen(measureB!);
        canvas.drawLine(a, b, p);
        canvas.drawCircle(b, 4, p);
      }
    }
  }

  static int _drawOrder(GerberKind k) => switch (k) {
    GerberKind.bottomCopper => 0,
    GerberKind.bottomMask => 1,
    GerberKind.bottomSilk => 2,
    GerberKind.bottomPaste => 3,
    GerberKind.innerCopper => 4,
    GerberKind.topCopper => 5,
    GerberKind.topMask => 6,
    GerberKind.topPaste => 7,
    GerberKind.topSilk => 8,
    GerberKind.outline => 9,
    GerberKind.drill => 10,
    GerberKind.other => 11,
  };

  @override
  bool shouldRepaint(covariant _GerberPainter old) => true;
}
