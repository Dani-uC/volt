import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../voltSim/circuit_model.dart';
import '../voltSim/desktop/pcb_export.dart';
import '../voltSim/desktop/workspace.dart';
import 'pcb_autoroute.dart';
import 'pcb_drc.dart';
import 'pcb_footprints.dart';
import 'pcb_gerber.dart';
import 'external_board_loader.dart';
import 'gerber_viewer_screen.dart';
import 'kicad_library_browser.dart';
import 'pcb_gerber_files.dart';
import 'pcb_layout.dart';
import 'pcb_objects.dart';
import 'pcb_outputs.dart';
import 'pcb_pour.dart';
import 'pcb_routing.dart';
import 'pcb_store.dart';
import 'pcb_tools.dart';
import 'viewer3d/pcb_3d_screen.dart';

part 'editor/pcb_actions.dart';
part 'editor/pcb_input.dart';
part 'editor/pcb_painter.dart';
part 'editor/pcb_panels.dart';

enum _Tool {
  select,
  pan,
  track,
  via,
  pour,
  keepout,
  hole,
  text,
  line,
  rect,
  circle,
  arc,
  dimension,
  measure,
  outline,
  origin,
}

enum _Kind { part, track, via, pour, item }

/// One selected thing: a part's ref, or the id of anything else.
typedef _Sel = (_Kind, Object);

/// How the copper layers are shown.
enum _LayerView {
  all('All layers'),
  focus('Focus active'),
  solo('Active only'),
  split('Side by side');

  const _LayerView(this.label);
  final String label;
}

/// Things that can be hidden, besides the copper layers.
enum _Show { topSilk, bottomSilk, pads, ratlines, document, keepout, netNames, courtyard }

enum _Tab { properties, layers, nets, parts, drc }

/// A track being drawn: starts on a pad, via or track end and grows corner
/// by corner until it reaches the same net again.
class _RouteDraft {
  _RouteDraft(this.net, this.layer, this.width, this.points);
  final String net;
  final int layer;
  double width;
  final List<Offset> points;
}

/// Colours in the style of common layout tools.
class _Colors {
  static const canvas = Color(0xFF000000);
  static const outline = Color(0xFFFF00FF);
  static const topSilk = Color(0xFFFFCC00);
  static const bottomSilk = Color(0xFF66CC33);
  static const multi = Color(0xFFC0C0C0);
  static const ratline = Color(0xFF6E8BFF);
  static const document = Color(0xFFE8E8E8);
  static const keepout = Color(0xFFD455C4);
  static const hole = Color(0xFF1B1B1B);
  static const select = Color(0xFFFFFFFF);

  static const _copper = <int, Color>{
    kTopLayer: Color(0xFFFF2D2D),
    kBottomLayer: Color(0xFF2F6BFF),
    2: Color(0xFFFF9F1C),
    3: Color(0xFF00C9A7),
    4: Color(0xFFA66BFF),
    5: Color(0xFFFF6FB5),
    6: Color(0xFF9BD13B),
    7: Color(0xFFC08552),
  };

  static Color layer(int l) => _copper[l] ?? multi;
}

/// The board editor: place, route on up to eight copper layers, pour, draw,
/// check the rules and export the manufacturing files.
class PcbEditorScreen extends StatefulWidget {
  const PcbEditorScreen({
    super.key,
    this.board,
    this.initialLayout,
    required this.name,
  }) : assert(board != null || initialLayout != null);

  final CircuitBoard? board;
  final PcbLayout? initialLayout;
  final String name;

  @override
  State<PcbEditorScreen> createState() => _PcbEditorScreenState();
}

class _PcbEditorScreenState extends State<PcbEditorScreen> {
  static const _bg = Color(0xFF0B0F14);
  static const _panel = Color(0xFF151A22);
  static const _line = Color(0xFF2E3744);
  static const _text = Color(0xFFE7ECF2);
  static const _dim = Color(0xFF8B96A8);
  static const _accent = Color(0xFF4CC9F0);
  static const _ruler = 22.0;

  /// Copy and paste survives leaving the editor.
  static final List<Map<String, dynamic>> _clipboard = [];

  late String _boardName = widget.name;
  PcbLayout? _layout;
  String? _problem;
  bool _busy = false;

  // view
  double _scale = 8; // screen pixels per mm
  Offset _origin = const Offset(60, 60); // screen position of the board corner
  Size _viewSize = Size.zero;
  bool _needFit = true;
  bool _flipped = false;
  bool _mil = false;
  bool _showGrid = true;
  bool _preview = false;
  _LayerView _view = _LayerView.all;
  final Set<int> _hiddenLayers = {};
  final Set<_Show> _hidden = {};
  _Tab _tab = _Tab.properties;
  String? _highlight;

  // tool settings
  _Tool _tool = _Tool.select;
  int _layer = kTopLayer;
  double _grid = 0.5;
  double _trackWidth = 0.4;
  double _viaDia = 0.8;
  double _viaDrill = 0.4;
  double _holeDia = 3.2;
  double _textHeight = 1.5;
  CornerMode _corner = CornerMode.diagonal;
  bool _elbowFlip = false;
  GraphicLayer _drawLayer = GraphicLayer.topSilk;

  /// Net given to new pours, and to vias placed on empty board.
  String? _net;

  // editing state
  final Set<_Sel> _selection = {};
  _RouteDraft? _route;
  final List<Offset> _draw = [];
  Offset? _measureA, _measureB;
  Offset _cursorWorld = Offset.zero;
  Offset _cursorRef = Offset.zero;
  List<DrcIssue> _issues = const [];
  bool _checked = false;
  Offset? _jumpMark;
  bool _dirty = false;

  // drag state
  bool _panning = false;
  Offset? _pressAt;
  bool _pressMoved = false;
  int _pressButtons = 0;
  _Drag? _drag;
  Rect? _band;
  bool _bandCrossing = false;
  Offset _panZoomLast = Offset.zero;
  double _panZoomScale = 1;

  // Undo history, as saved-board text.
  final List<String> _undo = [];
  final List<String> _redo = [];
  String? _last;

  final FocusNode _focus = FocusNode(debugLabel: 'pcb-canvas');

  /// setState for the code in the other files of this library.
  void _set(VoidCallback change) => setState(change);

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      if (widget.initialLayout != null) {
        _applyLoadedLayout(widget.initialLayout!, widget.name, dirty: false);
        return;
      }
      final design = PcbExport.build(widget.board!);
      if (design.parts.isEmpty) {
        setState(() => _problem = 'The circuit has no parts to place.');
        return;
      }
      final saved = await PcbStore.load(widget.name);
      final layout = PcbLayout.fromDesign(design, saved: saved);
      if (!mounted) return;
      final names = layout.padNet.values.toSet().toList()..sort();
      _applyLoadedLayout(layout, widget.name, dirty: saved == null);
    } catch (e) {
      if (mounted) setState(() => _problem = 'Could not build the board: $e');
    }
  }

  void _applyLoadedLayout(PcbLayout layout, String name, {required bool dirty}) {
    final names = layout.padNet.values.toSet().toList()..sort();
    setState(() {
      _boardName = name;
      _problem = null;
      _net = names.contains('GND')
          ? 'GND'
          : (names.contains('0') ? '0' : (names.isEmpty ? null : names.first));
      _last = jsonEncode(layout.toJson());
      _layout = layout;
      _selection.clear();
      _undo.clear();
      _redo.clear();
      _invalidateCheck();
      _needFit = true;
      _dirty = dirty;
    });
  }

  Future<void> _browseKicadLibraries() async {
    final chosen = await KicadLibraryBrowserScreen.openForPlacement(context);
    if (chosen == null || !mounted) return;
    final l = _layout ?? PcbLayout(width: 80, height: 60);
    final used = {for (final p in l.parts) p.ref};
    var idx = 1;
    while (used.contains('${chosen.refPrefix}$idx')) {
      idx++;
    }
    final ref = '${chosen.refPrefix}$idx';
    final part = PlacedPart(
      ref: ref,
      value: chosen.value,
      type: 'kicad',
      footprint: chosen.footprint,
      x: l.width / 2,
      y: l.height / 2,
    );
    if (_layout == null) {
      l.parts.add(part);
      _applyLoadedLayout(l, _boardName, dirty: true);
    } else {
      _set(() {
        l.parts.add(part);
        _selection
          ..clear()
          ..add((_Kind.part, ref));
        _invalidateCheck();
        _dirty = true;
      });
    }
  }

  Future<void> _openExternalBoard() async {
    try {
      final loaded = await ExternalBoardLoader.pickAndLoad();
      if (loaded == null || !mounted) return;
      _applyLoadedLayout(loaded.layout, loaded.name, dirty: false);
    } catch (e) {
      _toast('Could not open board: $e');
    }
  }

  // ------------------------------------------------------------------
  // view helpers
  // ------------------------------------------------------------------

  Offset _toWorld(Offset px) {
    final w = (px - _origin) / _scale;
    return _flipped ? Offset((_layout?.width ?? 0) - w.dx, w.dy) : w;
  }

  Offset _toScreen(Offset w) {
    final x = _flipped ? (_layout?.width ?? 0) - w.dx : w.dx;
    return _origin + Offset(x, w.dy) * _scale;
  }

  void _fitView() {
    final l = _layout;
    if (l == null || _viewSize.width < 100 || _viewSize.height < 100) return;
    final sx = (_viewSize.width - 100) / l.width;
    final sy = (_viewSize.height - 100) / l.height;
    _scale = math.min(sx, sy).clamp(2.0, 60.0).toDouble();
    _origin = Offset(
      (_viewSize.width - l.width * _scale) / 2,
      (_viewSize.height - l.height * _scale) / 2,
    );
    _needFit = false;
  }

  bool _layerShown(int layer) => switch (_view) {
    _LayerView.solo => layer == _layer,
    _ => !_hiddenLayers.contains(layer),
  };

  String _fmt(double mm) => _mil ? (mm / 0.0254).toStringAsFixed(1) : mm.toStringAsFixed(2);
  String get _unit => _mil ? 'mil' : 'mm';
  String _fmtU(double mm) => '${_fmt(mm)} $_unit';

  List<String> get _netNames => (_layout?.padNet.values.toSet().toList() ?? [])..sort();

  void _toast(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  // ------------------------------------------------------------------
  // undo and saving
  // ------------------------------------------------------------------

  /// Records the board if it changed since last time. Called after each
  /// frame, but not in the middle of a drag or a track.
  void _commit() {
    final l = _layout;
    if (!mounted || l == null || _drag != null || _route != null) return;
    final now = jsonEncode(l.toJson());
    final last = _last;
    if (last == null || now == last) return;
    // A new id alone is not a change worth undoing.
    final a = jsonDecode(now) as Map..remove('nextId');
    final b = jsonDecode(last) as Map..remove('nextId');
    _last = now;
    if (jsonEncode(a) == jsonEncode(b)) return;
    setState(() {
      _undo.add(last);
      if (_undo.length > 100) _undo.removeAt(0);
      _redo.clear();
    });
  }

  void _step(List<String> from, List<String> to) {
    final l = _layout;
    if (l == null || from.isEmpty || _route != null) return;
    setState(() {
      to.add(jsonEncode(l.toJson()));
      l.restore(jsonDecode(from.removeLast()) as Map<String, dynamic>);
      _last = jsonEncode(l.toJson());
      if (_layer >= l.copperLayers) _layer = kTopLayer;
      _selection.clear();
      _draw.clear();
      _invalidateCheck();
      _dirty = true;
    });
  }

  void _invalidateCheck() {
    _issues = const [];
    _checked = false;
    _jumpMark = null;
  }

  Future<void> _save() async {
    final l = _layout;
    if (l == null) return;
    try {
      final path = await PcbStore.save(_boardName, l);
      if (!mounted) return;
      setState(() => _dirty = false);
      _toast('Board saved: $path');
    } catch (e) {
      _toast('Could not save the board: $e');
    }
  }

  Future<void> _close() async {
    if (_dirty && _layout != null) {
      final choice = await showDialog<String>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Save the board?'),
          content: const Text('You changed the board since the last save.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, 'cancel'), child: const Text('Cancel')),
            TextButton(onPressed: () => Navigator.pop(context, 'discard'), child: const Text('Discard')),
            TextButton(onPressed: () => Navigator.pop(context, 'save'), child: const Text('Save')),
          ],
        ),
      );
      if (choice == null || choice == 'cancel') return;
      if (choice == 'save') await _save();
    }
    if (mounted) Navigator.of(context).pop();
  }

  // ------------------------------------------------------------------
  // build
  // ------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final layout = _layout;
    return Theme(
      data: ThemeData.dark(useMaterial3: true),
      child: Scaffold(
        backgroundColor: _bg,
        body: SafeArea(
          child: Column(
            children: [
              _menuRow(),
              _optionsRow(),
              const Divider(height: 1, color: _line),
              if (_busy) const LinearProgressIndicator(minHeight: 2),
              Expanded(
                child: layout == null
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(_problem ?? 'Building the board…', style: const TextStyle(color: _dim)),
                            if (_problem != null) ...[
                              const SizedBox(height: 16),
                              Wrap(
                                spacing: 12,
                                children: [
                                  FilledButton.icon(
                                    onPressed: _openExternalBoard,
                                    icon: const Icon(Icons.folder_open_outlined),
                                    label: const Text('Open External Board (.kicad_pcb / .voltpcb / Gerber)…'),
                                  ),
                                  OutlinedButton.icon(
                                    onPressed: () => GerberViewerScreen.open(context),
                                    icon: const Icon(Icons.layers_outlined),
                                    label: const Text('Open Gerber / Drill Viewer…'),
                                  ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      )
                    : Row(
                        children: [
                          _toolPalette(),
                          const VerticalDivider(width: 1, color: _line),
                          Expanded(child: _canvas(layout)),
                          const VerticalDivider(width: 1, color: _line),
                          SizedBox(width: 290, child: _sidePanel(layout)),
                        ],
                      ),
              ),
              if (layout != null) _layerBar(layout),
              const Divider(height: 1, color: _line),
              _statusBar(layout),
            ],
          ),
        ),
      ),
    );
  }

  Widget _canvas(PcbLayout layout) {
    WidgetsBinding.instance.addPostFrameCallback((_) => _commit());
    return LayoutBuilder(
      builder: (context, box) {
        _viewSize = Size(box.maxWidth, box.maxHeight);
        if (_needFit) _fitView();
        return Focus(
          focusNode: _focus,
          autofocus: true,
          onKeyEvent: _onKey,
          child: Listener(
            onPointerDown: _onDown,
            onPointerMove: _onMove,
            onPointerHover: _onHover,
            onPointerUp: _onUp,
            onPointerCancel: _onUp,
            onPointerSignal: _onSignal,
            onPointerPanZoomStart: _onPanZoomStart,
            onPointerPanZoomUpdate: _onPanZoomUpdate,
            child: MouseRegion(
              cursor: switch (_tool) {
                _Tool.select => _drag != null ? SystemMouseCursors.grabbing : SystemMouseCursors.basic,
                _Tool.pan => SystemMouseCursors.grab,
                _ => SystemMouseCursors.precise,
              },
              child: ClipRect(
                child: CustomPaint(size: _viewSize, painter: _PcbPainter(this, layout)),
              ),
            ),
          ),
        );
      },
    );
  }
}
