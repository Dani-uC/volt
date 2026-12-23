import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../voltSim/circuit_model.dart';
import '../voltSim/desktop/pcb_export.dart';
import 'pcb_drc.dart';
import 'pcb_footprints.dart';
import 'pcb_gerber_files.dart';
import 'viewer3d/pcb_3d_screen.dart';
import 'pcb_layout.dart';
import 'pcb_routing.dart';
import 'pcb_store.dart';

enum _Tool { move, route }

/// A track being drawn: starts on a pad, via or track end and grows corner
/// by corner until it reaches the same net again.
class _RouteDraft {
  _RouteDraft(this.net, this.layer, this.points);
  final String net;
  final int layer;
  final List<Offset> points;
}

/// Two-piece 45-degree path from [a] to [c]: a straight part and a diagonal
/// part. [flip] puts the diagonal first.
List<Offset> _elbowPoints(Offset a, Offset c, bool flip) {
  final dx = c.dx - a.dx, dy = c.dy - a.dy;
  final adx = dx.abs(), ady = dy.abs();
  if (adx < 1e-6 || ady < 1e-6 || (adx - ady).abs() < 1e-6) return [c];
  final sx = dx.sign, sy = dy.sign;
  final Offset mid;
  if (!flip) {
    mid = adx > ady
        ? Offset(a.dx + sx * (adx - ady), a.dy)
        : Offset(a.dx, a.dy + sy * (ady - adx));
  } else {
    final diag = math.min(adx, ady);
    mid = Offset(a.dx + sx * diag, a.dy + sy * diag);
  }
  return [mid, c];
}

/// The board editor. Step 1 places parts with their real footprints; step 2
/// (this file) draws copper tracks on two layers with vias and checks the
/// design rules.
class PcbEditorScreen extends StatefulWidget {
  const PcbEditorScreen({super.key, required this.board, required this.name});

  final CircuitBoard board;
  final String name;

  @override
  State<PcbEditorScreen> createState() => _PcbEditorScreenState();
}

class _PcbEditorScreenState extends State<PcbEditorScreen> {
  static const _bg = Color(0xFF0B0F14);
  static const _panel = Color(0xFF151A22);
  static const _line = Color(0xFF2E3744);
  static const _text = Color(0xFFE7ECF2);
  static const _dim = Color(0xFF7C8798);
  static const _accent = Color(0xFF4CC9F0);

  PcbLayout? _layout;
  String? _problem;

  double _scale = 8; // screen pixels per mm
  Offset _origin = const Offset(40, 40); // screen position of the board corner
  Size _viewSize = Size.zero;
  bool _needFit = true;

  String? _selected;
  double _grid = 0.5;
  bool _airWires = true;
  bool _dirty = false;

  _Tool _tool = _Tool.move;
  int _layer = kTopLayer;
  double _trackWidth = 0.4;
  double _viaDia = 0.8;
  double _viaDrill = 0.4;
  _RouteDraft? _route;
  Offset _cursorWorld = Offset.zero;
  bool _elbowFlip = false;
  int? _selTrack;
  int? _selVia;
  List<DrcIssue> _issues = const [];
  bool _checked = false;
  Offset? _jumpMark;

  PlacedPart? _dragPart;
  Offset _dragGrab = Offset.zero;
  bool _panning = false;

  final FocusNode _focus = FocusNode(debugLabel: 'pcb-canvas');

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
      final design = PcbExport.build(widget.board);
      if (design.parts.isEmpty) {
        setState(() => _problem = 'The circuit has no parts to place.');
        return;
      }
      final saved = await PcbStore.load(widget.name);
      final layout = PcbLayout.fromDesign(design, saved: saved);
      if (!mounted) return;
      setState(() {
        _layout = layout;
        _needFit = true;
        _dirty = saved == null; // a brand-new board has not been saved yet
      });
    } catch (e) {
      if (mounted) setState(() => _problem = 'Could not build the board: $e');
    }
  }

  // ------------------------------------------------------------------
  // view helpers
  // ------------------------------------------------------------------

  Offset _toWorld(Offset px) => (px - _origin) / _scale;

  void _fitView() {
    final l = _layout;
    if (l == null || _viewSize.width < 100 || _viewSize.height < 100) return;
    final sx = (_viewSize.width - 80) / l.width;
    final sy = (_viewSize.height - 80) / l.height;
    _scale = math.max(2.0, math.min(sx, sy)).clamp(2.0, 60.0).toDouble();
    _origin = Offset(
      (_viewSize.width - l.width * _scale) / 2,
      (_viewSize.height - l.height * _scale) / 2,
    );
    _needFit = false;
  }

  PlacedPart? _hit(Offset world) {
    final l = _layout;
    if (l == null) return null;
    for (final p in l.parts.reversed) {
      if (p.bounds.inflate(0.6).contains(world)) return p;
    }
    return null;
  }

  PlacedPart? get _selectedPart {
    final s = _selected;
    return s == null ? null : _layout?.partByRef(s);
  }

  // ------------------------------------------------------------------
  // hit tests
  // ------------------------------------------------------------------

  Offset get _snapCursor => Offset(
    PcbLayout.snap(_cursorWorld.dx, _grid),
    PcbLayout.snap(_cursorWorld.dy, _grid),
  );

  (PlacedPart, PcbPad)? _padAt(Offset world) {
    final l = _layout;
    if (l == null) return null;
    final probe = CopperShape.capsule(world, world, 0.25);
    for (final part in l.parts) {
      if (!part.bounds.inflate(1).contains(world)) continue;
      for (final pad in part.footprint.pads) {
        if (PcbDrc.padShape(part, pad).gapTo(probe) <= 0) return (part, pad);
      }
    }
    return null;
  }

  PcbVia? _viaAt(Offset world) {
    final l = _layout;
    if (l == null) return null;
    for (final v in l.vias.reversed) {
      if ((v.at - world).distance <= v.diameter / 2 + 0.25) return v;
    }
    return null;
  }

  PcbTrack? _trackAt(Offset world) {
    final l = _layout;
    if (l == null) return null;
    PcbTrack? best;
    var bestD = double.infinity;
    for (final t in l.tracks) {
      for (var i = 1; i < t.points.length; i++) {
        var d = distPointSeg(world, t.points[i - 1], t.points[i]) - t.width / 2;
        if (d > 0.25) continue;
        if (t.layer != _layer) d += 0.05; // prefer the layer being worked on
        if (d < bestD) {
          bestD = d;
          best = t;
        }
      }
    }
    return best;
  }

  (PcbTrack, Offset)? _trackEndAt(Offset world, {int? layer}) {
    final l = _layout;
    if (l == null) return null;
    for (final t in l.tracks.reversed) {
      if (layer != null && t.layer != layer) continue;
      final reach = math.max(0.6, t.width);
      for (final p in [t.start, t.end]) {
        if ((p - world).distance <= reach) return (t, p);
      }
    }
    return null;
  }

  PcbTrack? get _selTrackObj {
    final id = _selTrack;
    if (id == null) return null;
    for (final t in _layout?.tracks ?? const <PcbTrack>[]) {
      if (t.id == id) return t;
    }
    return null;
  }

  PcbVia? get _selViaObj {
    final id = _selVia;
    if (id == null) return null;
    for (final v in _layout?.vias ?? const <PcbVia>[]) {
      if (v.id == id) return v;
    }
    return null;
  }

  void _clearSelection() {
    _selected = null;
    _selTrack = null;
    _selVia = null;
  }

  // ------------------------------------------------------------------
  // routing
  // ------------------------------------------------------------------

  /// Where the next click would put the track: on a pad or track end of the
  /// same net it ends the track there; otherwise a grid point.
  ({Offset p, bool end, String? block}) _probe(Offset world) {
    final raw = Offset(
      PcbLayout.snap(world.dx, _grid),
      PcbLayout.snap(world.dy, _grid),
    );
    final r = _route;
    final l = _layout;
    if (r == null || l == null) return (p: raw, end: false, block: null);
    final pad = _padAt(world);
    if (pad != null) {
      final net = l.padNet['${pad.$1.ref}/${pad.$2.number}'];
      final pos = pad.$1.padPosition(pad.$2);
      if (net == r.net) return (p: pos, end: true, block: null);
      return (
        p: raw,
        end: false,
        block: net == null
            ? '${pad.$1.ref} pad ${pad.$2.number} is not part of any net.'
            : '${pad.$1.ref} pad ${pad.$2.number} is on net $net, not ${r.net}.',
      );
    }
    for (final v in l.vias) {
      if (v.net == r.net && (v.at - world).distance <= v.diameter / 2 + 0.2) {
        return (p: v.at, end: true, block: null);
      }
    }
    final end = _trackEndAt(world, layer: r.layer);
    if (end != null && end.$1.net == r.net) {
      return (p: end.$2, end: true, block: null);
    }
    return (p: raw, end: false, block: null);
  }

  /// Starts a track at a pad, via or track end. Returns false when the click
  /// was on none of them.
  bool _startRoute(Offset world) {
    final l = _layout!;
    final pad = _padAt(world);
    if (pad != null) {
      final net = l.padNet['${pad.$1.ref}/${pad.$2.number}'];
      if (net == null) {
        _toast(
          '${pad.$1.ref} pad ${pad.$2.number} is not connected to anything in the circuit.',
        );
        return true;
      }
      _clearSelection();
      _route = _RouteDraft(net, _layer, [pad.$1.padPosition(pad.$2)]);
      return true;
    }
    final v = _viaAt(world);
    if (v != null) {
      _clearSelection();
      _route = _RouteDraft(v.net, _layer, [v.at]);
      return true;
    }
    final end = _trackEndAt(world, layer: _layer) ?? _trackEndAt(world);
    if (end != null) {
      _clearSelection();
      _layer = end.$1.layer;
      _route = _RouteDraft(end.$1.net, _layer, [end.$2]);
      return true;
    }
    return false;
  }

  void _routeClick(Offset world) {
    final r = _route;
    if (r == null) return;
    final pr = _probe(world);
    if (pr.block != null) {
      _toast(pr.block!);
      return;
    }
    r.points.addAll(_elbowPoints(r.points.last, pr.p, _elbowFlip));
    if (pr.end) _finishRoute();
  }

  /// Keeps what has been drawn so far and stops.
  void _finishRoute() {
    final r = _route;
    final l = _layout;
    _route = null;
    if (r == null || l == null) return;
    final pts = PcbTrack.simplify(r.points);
    if (pts.length >= 2) {
      final t = PcbTrack(
        id: l.newId(),
        layer: r.layer,
        width: _trackWidth,
        net: r.net,
        points: pts,
      );
      l.tracks.add(t);
      _selTrack = t.id;
      _dirty = true;
    }
  }

  /// Ends the track here, drops a via and carries on on the other layer.
  void _placeVia() {
    final r = _route;
    final l = _layout;
    if (r == null || l == null) {
      _toast('Start a track first (click a pad), then press V to add a via.');
      return;
    }
    final pr = _probe(_cursorWorld);
    if (pr.block != null) {
      _toast(pr.block!);
      return;
    }
    r.points.addAll(_elbowPoints(r.points.last, pr.p, _elbowFlip));
    final at = r.points.last;
    final net = r.net;
    final next = r.layer == kTopLayer ? kBottomLayer : kTopLayer;
    _finishRoute();
    l.vias.add(
      PcbVia(
        id: l.newId(),
        x: at.dx,
        y: at.dy,
        net: net,
        diameter: _viaDia,
        drill: _viaDrill,
      ),
    );
    _selTrack = null;
    _layer = next;
    _route = _RouteDraft(net, next, [at]);
    _dirty = true;
  }

  void _routeBack() {
    final r = _route;
    if (r == null) return;
    if (r.points.length <= 1) {
      _route = null;
    } else {
      r.points.removeLast();
    }
  }

  void _setTool(_Tool t) {
    setState(() {
      _finishRoute();
      _tool = t;
    });
  }

  void _toggleLayer() {
    if (_route != null) {
      _toast('To change layer while routing, press V to add a via.');
      return;
    }
    setState(() => _layer = _layer == kTopLayer ? kBottomLayer : kTopLayer);
  }

  void _setWidth(double w) {
    setState(() {
      _trackWidth = w;
      final t = _selTrackObj;
      if (t != null) {
        t.width = w;
        _dirty = true;
      }
    });
  }

  void _deleteSelected() {
    final l = _layout;
    if (l == null) return;
    setState(() {
      if (_selTrack != null) {
        l.tracks.removeWhere((t) => t.id == _selTrack);
        _selTrack = null;
        _dirty = true;
      } else if (_selVia != null) {
        l.vias.removeWhere((v) => v.id == _selVia);
        _selVia = null;
        _dirty = true;
      }
    });
  }

  void _deleteNet() {
    final l = _layout;
    final t = _selTrackObj;
    if (l == null || t == null) return;
    setState(() {
      l.tracks.removeWhere((x) => x.net == t.net);
      l.vias.removeWhere((x) => x.net == t.net);
      _selTrack = null;
      _dirty = true;
    });
  }

  Future<void> _clearTracks() async {
    final l = _layout;
    if (l == null || (l.tracks.isEmpty && l.vias.isEmpty)) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remove all tracks?'),
        content: Text(
          'This deletes ${l.tracks.length} tracks and ${l.vias.length} vias. '
          'Parts stay where they are.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() {
      _route = null;
      l.clearRouting();
      _clearSelection();
      _issues = const [];
      _checked = false;
      _dirty = true;
    });
  }

  void _runDrc() {
    final l = _layout;
    if (l == null) return;
    setState(() {
      _finishRoute();
      _issues = PcbDrc.run(l);
      _checked = true;
      _jumpMark = null;
    });
  }

  void _open3d() {
    final l = _layout;
    if (l == null) return;
    setState(_finishRoute);
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => Pcb3dScreen(layout: l, name: widget.name),
      ),
    );
  }

  Future<void> _exportGerber() async {
    final l = _layout;
    if (l == null) return;
    setState(_finishRoute);
    final issues = PcbDrc.run(l);
    if (issues.isNotEmpty) {
      final go = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Rule check found problems'),
          content: Text(
            '${issues.length} problems (short circuits, tight spacing or '
            'connections without tracks). A maker may reject or mis-build '
            'this board. Export anyway?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Show me'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Export anyway'),
            ),
          ],
        ),
      );
      if (!mounted) return;
      if (go != true) {
        setState(() {
          _issues = issues;
          _checked = true;
        });
        return;
      }
    }
    if (_dirty) await _save();
    try {
      final r = await PcbGerberFiles.export(l, widget.name);
      if (r != null) _toast('Gerber files saved: $r');
    } catch (e) {
      _toast('Could not export Gerber files: $e');
    }
  }

  void _jumpTo(Offset at) {
    setState(() {
      _scale = math.max(_scale, 16.0);
      _origin = Offset(_viewSize.width / 2, _viewSize.height / 2) - at * _scale;
      _jumpMark = at;
    });
  }

  // ------------------------------------------------------------------
  // pointer input
  // ------------------------------------------------------------------

  void _onHover(PointerHoverEvent e) {
    if (_tool != _Tool.route) return;
    setState(() => _cursorWorld = _toWorld(e.localPosition));
  }

  void _onDown(PointerDownEvent e) {
    _focus.requestFocus();
    final l = _layout;
    if (l == null) return;
    final world = _toWorld(e.localPosition);
    _cursorWorld = world;

    if (_tool == _Tool.route) {
      if (e.buttons == kPrimaryButton) {
        setState(() {
          if (_route != null) {
            _routeClick(world);
          } else if (!_startRoute(world)) {
            // Not on anything to start from: select a track or via instead.
            _clearSelection();
            final v = _viaAt(world);
            final t = v == null ? _trackAt(world) : null;
            _selVia = v?.id;
            _selTrack = t?.id;
          }
        });
        return;
      }
      if (e.buttons == kSecondaryButton && _route != null) {
        setState(_finishRoute);
        return;
      }
      _panning = true;
      return;
    }

    if (e.buttons == kPrimaryButton) {
      final hit = _hit(world);
      if (hit != null) {
        setState(() {
          _clearSelection();
          _selected = hit.ref;
          _dragPart = hit;
          _dragGrab = Offset(hit.x, hit.y) - world;
        });
        return;
      }
      final v = _viaAt(world);
      final t = v == null ? _trackAt(world) : null;
      if (v != null || t != null) {
        setState(() {
          _clearSelection();
          _selVia = v?.id;
          _selTrack = t?.id;
        });
        return;
      }
      setState(_clearSelection);
    }
    _panning = true;
  }

  void _onMove(PointerMoveEvent e) {
    if (_tool == _Tool.route && !_panning) {
      setState(() => _cursorWorld = _toWorld(e.localPosition));
      return;
    }
    final part = _dragPart;
    if (part != null) {
      final raw = _toWorld(e.localPosition) + _dragGrab;
      setState(() {
        part.x = PcbLayout.snap(raw.dx, _grid);
        part.y = PcbLayout.snap(raw.dy, _grid);
        _dirty = true;
      });
    } else if (_panning) {
      setState(() => _origin += e.delta);
    }
  }

  void _onUp(PointerEvent e) {
    _dragPart = null;
    _panning = false;
  }

  void _onSignal(PointerSignalEvent e) {
    if (e is! PointerScrollEvent) return;
    final world = _toWorld(e.localPosition);
    final factor = math.exp(-e.scrollDelta.dy / 300);
    final next = (_scale * factor).clamp(2.0, 80.0).toDouble();
    setState(() {
      _scale = next;
      _origin = e.localPosition - world * _scale;
    });
  }

  // ------------------------------------------------------------------
  // actions
  // ------------------------------------------------------------------

  void _rotate() {
    final p = _selectedPart;
    if (p == null) return;
    setState(() {
      p.rotate90();
      _dirty = true;
    });
  }

  void _autoPlace() {
    final l = _layout;
    if (l == null) return;
    setState(() {
      _route = null;
      l.clearRouting();
      _clearSelection();
      _issues = const [];
      _checked = false;
      l.placeAll();
      _dirty = true;
      _needFit = true;
    });
  }

  void _fitBoard() {
    final l = _layout;
    if (l == null) return;
    setState(() {
      l.fitBoardToParts();
      _dirty = true;
      _needFit = true;
    });
  }

  void _nudge(double dx, double dy) {
    final p = _selectedPart;
    if (p == null) return;
    setState(() {
      p.x = PcbLayout.snap(p.x + dx, _grid);
      p.y = PcbLayout.snap(p.y + dy, _grid);
      _dirty = true;
    });
  }

  Future<void> _save() async {
    final l = _layout;
    if (l == null) return;
    try {
      final path = await PcbStore.save(widget.name, l);
      if (!mounted) return;
      setState(() => _dirty = false);
      _toast('Board saved: $path');
    } catch (e) {
      _toast('Could not save the board: $e');
    }
  }

  void _toast(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _close() async {
    if (_dirty && _layout != null) {
      final choice = await showDialog<String>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Save the board?'),
          content: const Text('You changed the board since the last save.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, 'cancel'),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, 'discard'),
              child: const Text('Discard'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, 'save'),
              child: const Text('Save'),
            ),
          ],
        ),
      );
      if (choice == null || choice == 'cancel') return;
      if (choice == 'save') await _save();
    }
    if (mounted) Navigator.of(context).pop();
  }

  bool _typing() {
    final ctx = FocusManager.instance.primaryFocus?.context;
    if (ctx == null) return false;
    return ctx.widget is EditableText ||
        ctx.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
    if (_typing()) return KeyEventResult.ignored;
    final k = e.logicalKey;
    final step = _grid <= 0 ? 0.5 : _grid;
    if (k == LogicalKeyboardKey.keyX) {
      _setTool(_tool == _Tool.route ? _Tool.move : _Tool.route);
    } else if (k == LogicalKeyboardKey.keyV) {
      setState(_placeVia);
    } else if (k == LogicalKeyboardKey.keyL) {
      _toggleLayer();
    } else if (k == LogicalKeyboardKey.slash || k == LogicalKeyboardKey.space) {
      setState(() => _elbowFlip = !_elbowFlip);
    } else if (k == LogicalKeyboardKey.enter) {
      setState(_finishRoute);
    } else if (k == LogicalKeyboardKey.escape) {
      if (_route != null) {
        setState(_finishRoute);
      } else if (_tool == _Tool.route) {
        _setTool(_Tool.move);
      } else {
        setState(_clearSelection);
      }
    } else if (k == LogicalKeyboardKey.delete ||
        k == LogicalKeyboardKey.backspace) {
      if (_route != null) {
        setState(_routeBack);
      } else {
        _deleteSelected();
      }
    } else if (k == LogicalKeyboardKey.keyR) {
      _rotate();
    } else if (k == LogicalKeyboardKey.keyF) {
      setState(() => _needFit = true);
    } else if (k == LogicalKeyboardKey.arrowLeft) {
      _nudge(-step, 0);
    } else if (k == LogicalKeyboardKey.arrowRight) {
      _nudge(step, 0);
    } else if (k == LogicalKeyboardKey.arrowUp) {
      _nudge(0, -step);
    } else if (k == LogicalKeyboardKey.arrowDown) {
      _nudge(0, step);
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  String _unroutedText(PcbLayout l) {
    final n = PcbDrc.airWires(l).length;
    return n == 0 ? 'all connections routed' : '$n connections to route';
  }

  List<Widget> _routeSection(PcbLayout layout) {
    Widget chip(String label, bool on, VoidCallback? tap) => ChoiceChip(
      label: Text(label, style: const TextStyle(fontSize: 12)),
      selected: on,
      onSelected: tap == null ? null : (_) => tap(),
    );
    final selT = _selTrackObj;
    final selV = _selViaObj;
    return [
      _label('Tool'),
      Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          chip('Move parts', _tool == _Tool.move, () => _setTool(_Tool.move)),
          chip('Route tracks (X)', _tool == _Tool.route, () => _setTool(_Tool.route)),
        ],
      ),
      _label('Copper layer (L)'),
      Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          chip(
            'Top (red)',
            _layer == kTopLayer,
            _route == null ? () => setState(() => _layer = kTopLayer) : null,
          ),
          chip(
            'Bottom (blue)',
            _layer == kBottomLayer,
            _route == null ? () => setState(() => _layer = kBottomLayer) : null,
          ),
        ],
      ),
      _label('Track width (mm)'),
      Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final w in const [0.2, 0.25, 0.3, 0.4, 0.6, 0.8, 1.0, 1.5])
            chip('$w', (selT?.width ?? _trackWidth) == w, () => _setWidth(w)),
        ],
      ),
      _label('Via size / drill (mm)'),
      Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final v in const [(0.6, 0.3), (0.8, 0.4), (1.0, 0.5), (1.2, 0.6)])
            chip('${v.$1} / ${v.$2}', _viaDia == v.$1, () {
              setState(() {
                _viaDia = v.$1;
                _viaDrill = v.$2;
              });
            }),
        ],
      ),
      if (selT != null) ...[
        _label('Selected: track ${selT.id}'),
        Text(
          'Net ${selT.net}  ·  ${selT.layer == kTopLayer ? 'top' : 'bottom'}  ·  '
          '${selT.width} mm wide  ·  ${selT.length.toStringAsFixed(1)} mm long',
          style: const TextStyle(color: _dim, fontSize: 12),
        ),
        Row(
          children: [
            TextButton(onPressed: _deleteSelected, child: const Text('Delete')),
            TextButton(onPressed: _deleteNet, child: const Text('Remove whole net')),
          ],
        ),
      ],
      if (selV != null) ...[
        _label('Selected: via ${selV.id}'),
        Text(
          'Net ${selV.net}  ·  ${selV.diameter} / ${selV.drill} mm',
          style: const TextStyle(color: _dim, fontSize: 12),
        ),
        TextButton(onPressed: _deleteSelected, child: const Text('Delete')),
      ],
      const SizedBox(height: 10),
      Wrap(
        spacing: 6,
        children: [
          TextButton.icon(
            onPressed: _runDrc,
            icon: const Icon(Icons.fact_check_outlined, size: 17),
            label: const Text('Check rules'),
          ),
          TextButton.icon(
            onPressed: _clearTracks,
            icon: const Icon(Icons.delete_outline, size: 17),
            label: const Text('Clear tracks'),
          ),
        ],
      ),
      if (_checked) ...[
        _label(
          _issues.isEmpty
              ? 'Rule check: all good'
              : 'Rule check: ${_issues.length} found (check again after edits)',
        ),
        for (final i in _issues.take(60))
          InkWell(
            onTap: () => _jumpTo(i.at),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
              child: Text(
                i.message,
                style: TextStyle(
                  color: i.kind == 'unrouted'
                      ? const Color(0xFFFFD84D)
                      : const Color(0xFFFF6B6B),
                  fontSize: 12,
                ),
              ),
            ),
          ),
        if (_issues.length > 60)
          Text(
            '… and ${_issues.length - 60} more',
            style: const TextStyle(color: _dim, fontSize: 12),
          ),
      ],
    ];
  }

  // ------------------------------------------------------------------
  // build
  // ------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final layout = _layout;
    return Scaffold(
      backgroundColor: _bg,
      body: SafeArea(
        child: Column(
          children: [
            _toolbar(),
            const Divider(height: 1, color: _line),
            Expanded(
              child: layout == null
                  ? Center(
                      child: Text(
                        _problem ?? 'Building the board…',
                        style: const TextStyle(color: _dim),
                      ),
                    )
                  : Row(
                      children: [
                        Expanded(child: _canvas(layout)),
                        const VerticalDivider(width: 1, color: _line),
                        SizedBox(width: 290, child: _sidePanel(layout)),
                      ],
                    ),
            ),
            const Divider(height: 1, color: _line),
            _statusBar(layout),
          ],
        ),
      ),
    );
  }

  Widget _toolbar() {
    Widget btn(IconData icon, String label, VoidCallback? onTap) => Padding(
      padding: const EdgeInsets.only(right: 6),
      child: TextButton.icon(
        onPressed: onTap,
        icon: Icon(icon, size: 17),
        label: Text(label),
        style: TextButton.styleFrom(foregroundColor: _text),
      ),
    );
    return Container(
      color: _panel,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Row(
        children: [
          IconButton(
            tooltip: 'Back to the circuit',
            onPressed: _close,
            icon: const Icon(Icons.arrow_back, color: _text),
          ),
          Text(
            'PCB board  ·  ${widget.name}${_dirty ? '  •' : ''}',
            style: const TextStyle(
              color: _text,
              fontWeight: FontWeight.w700,
              fontSize: 14,
            ),
          ),
          const Spacer(),
          btn(Icons.auto_awesome_mosaic, 'Auto-place', _layout == null ? null : _autoPlace),
          btn(
            _tool == _Tool.route ? Icons.pan_tool_alt_outlined : Icons.timeline,
            _tool == _Tool.route ? 'Move parts (X)' : 'Route (X)',
            _layout == null
                ? null
                : () => _setTool(_tool == _Tool.route ? _Tool.move : _Tool.route),
          ),
          btn(Icons.layers_outlined, 'Layer (L)', _layout == null ? null : _toggleLayer),
          btn(Icons.fact_check_outlined, 'Check rules', _layout == null ? null : _runDrc),
          btn(Icons.view_in_ar_outlined, '3D view', _layout == null ? null : _open3d),
          btn(Icons.folder_zip_outlined, 'Gerber', _layout == null ? null : _exportGerber),
          btn(Icons.rotate_90_degrees_cw, 'Rotate (R)', _selectedPart == null ? null : _rotate),
          btn(Icons.crop_free, 'Fit view (F)', () => setState(() => _needFit = true)),
          btn(Icons.save_outlined, 'Save', _layout == null ? null : _save),
        ],
      ),
    );
  }

  Widget _canvas(PcbLayout layout) {
    return LayoutBuilder(
      builder: (context, box) {
        _viewSize = Size(box.maxWidth, box.maxHeight);
        if (_needFit) _fitView();
        final bad = layout.problemRefs();
        final probe = _route == null ? null : _probe(_cursorWorld);
        final selectedNets = <String>{};
        final sel = _selectedPart;
        if (sel != null) {
          for (final pad in sel.footprint.pads) {
            final n = layout.padNet['${sel.ref}/${pad.number}'];
            if (n != null) selectedNets.add(n);
          }
        }
        final selT = _selTrackObj;
        if (selT != null) selectedNets.add(selT.net);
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
            child: MouseRegion(
              cursor: _dragPart != null
                  ? SystemMouseCursors.grabbing
                  : (_tool == _Tool.route
                        ? SystemMouseCursors.precise
                        : SystemMouseCursors.basic),
              child: ClipRect(
                child: CustomPaint(
                  size: Size(box.maxWidth, box.maxHeight),
                  painter: _PcbPainter(
                    layout: layout,
                    scale: _scale,
                    origin: _origin,
                    selected: _selected,
                    bad: bad,
                    selectedNets: selectedNets,
                    airWires: _airWires,
                    wires: PcbDrc.airWires(layout),
                    layer: _layer,
                    route: _route,
                    previewEnd: probe?.p,
                    previewBlocked: probe?.block != null,
                    trackWidth: _trackWidth,
                    elbowFlip: _elbowFlip,
                    selTrack: _selTrack,
                    selVia: _selVia,
                    issues: _issues,
                    jumpMark: _jumpMark,
                    cursor: _tool == _Tool.route ? _snapCursor : null,
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _label(String t) => Padding(
    padding: const EdgeInsets.only(top: 14, bottom: 6),
    child: Text(
      t.toUpperCase(),
      style: const TextStyle(
        color: _dim,
        fontSize: 11,
        letterSpacing: 1.2,
        fontWeight: FontWeight.w700,
      ),
    ),
  );

  Widget _mmField(String label, double value, void Function(double) onSet) {
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.only(right: 8),
        child: TextFormField(
          key: ValueKey('$label-${value.toStringAsFixed(3)}'),
          initialValue: value.toStringAsFixed(value % 1 == 0 ? 0 : 2),
          style: const TextStyle(color: _text, fontSize: 13),
          decoration: InputDecoration(
            labelText: label,
            labelStyle: const TextStyle(color: _dim, fontSize: 12),
            isDense: true,
            enabledBorder: const OutlineInputBorder(
              borderSide: BorderSide(color: _line),
            ),
            focusedBorder: const OutlineInputBorder(
              borderSide: BorderSide(color: _accent),
            ),
          ),
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          onFieldSubmitted: (s) {
            final v = double.tryParse(s.trim());
            if (v != null && v.isFinite) onSet(v);
          },
        ),
      ),
    );
  }

  Widget _sidePanel(PcbLayout layout) {
    final sel = _selectedPart;
    final bad = layout.problemRefs();
    return Container(
      color: _panel,
      padding: const EdgeInsets.fromLTRB(14, 4, 14, 10),
      child: ListView(
        children: [
          _label('Board size (mm)'),
          Row(
            children: [
              _mmField('Width', layout.width, (v) {
                setState(() {
                  layout.width = v.clamp(10.0, 500.0).toDouble();
                  _dirty = true;
                  _needFit = true;
                });
              }),
              _mmField('Height', layout.height, (v) {
                setState(() {
                  layout.height = v.clamp(10.0, 500.0).toDouble();
                  _dirty = true;
                  _needFit = true;
                });
              }),
            ],
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: _fitBoard,
              child: const Text('Shrink board to fit parts'),
            ),
          ),
          ..._routeSection(layout),
          _label('Snap to grid'),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final g in const [0.1, 0.25, 0.5, 1.0, 1.27, 2.54])
                ChoiceChip(
                  label: Text('$g', style: const TextStyle(fontSize: 12)),
                  selected: _grid == g,
                  onSelected: (_) => setState(() => _grid = g),
                ),
            ],
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: const Text(
              'Show connections (air wires)',
              style: TextStyle(color: _text, fontSize: 13),
            ),
            value: _airWires,
            onChanged: (v) => setState(() => _airWires = v),
          ),
          if (sel != null) ...[
            _label('Selected: ${sel.ref}'),
            Text(
              '${sel.type}\n${sel.value}  ·  ${sel.footprint.name}',
              style: const TextStyle(color: _dim, fontSize: 12),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                _mmField('X', sel.x, (v) {
                  setState(() {
                    sel.x = v;
                    _dirty = true;
                  });
                }),
                _mmField('Y', sel.y, (v) {
                  setState(() {
                    sel.y = v;
                    _dirty = true;
                  });
                }),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Turned ${sel.rotation}°',
              style: const TextStyle(color: _dim, fontSize: 12),
            ),
          ],
          _label('Parts (${layout.parts.length})'),
          for (final p in layout.parts)
            InkWell(
              onTap: () => setState(() => _selected = p.ref),
              child: Container(
                color: p.ref == _selected ? const Color(0x224CC9F0) : null,
                padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 4),
                child: Row(
                  children: [
                    SizedBox(
                      width: 38,
                      child: Text(
                        p.ref,
                        style: TextStyle(
                          color: bad.contains(p.ref)
                              ? const Color(0xFFFF6B6B)
                              : _accent,
                          fontFamily: 'monospace',
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        '${p.value}  ·  ${p.footprint.name}',
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: _text, fontSize: 12),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _statusBar(PcbLayout? l) {
    String text;
    if (l == null) {
      text = '';
    } else {
      final bad = l.problemRefs();
      final p = _selectedPart;
      text = '${l.width.toStringAsFixed(0)} × ${l.height.toStringAsFixed(0)} mm'
          '   ·   ${l.parts.length} parts   ·   ${l.nets.length} nets'
          '   ·   ${_unroutedText(l)}'
          '   ·   ${l.tracks.length} tracks, ${l.vias.length} vias'
          '   ·   layer ${_layer == kTopLayer ? 'top' : 'bottom'}'
          '${bad.isEmpty ? '' : '   ·   ${bad.length} parts overlap or hang off the board'}'
          '${p == null ? '' : '   ·   ${p.ref} at ${p.x.toStringAsFixed(2)}, ${p.y.toStringAsFixed(2)}'}';
    }
    return Container(
      color: _panel,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      width: double.infinity,
      child: Text(
        text.isEmpty
            ? ''
            : '$text\n${_tool == _Tool.route ? 'Click a pad to start · click to place corners · click a pad of the same net to finish · V via · L layer · Space flips the bend · Esc/Enter/right-click stops · Backspace undoes a point' : 'Drag parts · R turns · X routes tracks · arrows nudge · wheel zooms · drag empty space to pan'}',
        style: const TextStyle(color: _dim, fontSize: 11, height: 1.5),
      ),
    );
  }
}

// ======================================================================
// Painter
// ======================================================================

class _PcbPainter extends CustomPainter {
  _PcbPainter({
    required this.layout,
    required this.scale,
    required this.origin,
    required this.selected,
    required this.bad,
    required this.selectedNets,
    required this.airWires,
    required this.wires,
    required this.layer,
    required this.route,
    required this.previewEnd,
    required this.previewBlocked,
    required this.trackWidth,
    required this.elbowFlip,
    required this.selTrack,
    required this.selVia,
    required this.issues,
    required this.jumpMark,
    required this.cursor,
  });

  final PcbLayout layout;
  final double scale;
  final Offset origin;
  final String? selected;
  final Set<String> bad;
  final Set<String> selectedNets;
  final bool airWires;
  final List<AirWire> wires;
  final int layer;
  final _RouteDraft? route;
  final Offset? previewEnd;
  final bool previewBlocked;
  final double trackWidth;
  final bool elbowFlip;
  final int? selTrack;
  final int? selVia;
  final List<DrcIssue> issues;
  final Offset? jumpMark;
  final Offset? cursor;

  static const _topCu = Color(0xFFE5484D);
  static const _botCu = Color(0xFF4C8DF6);
  static const _topDim = Color(0x66E5484D);
  static const _botDim = Color(0x664C8DF6);

  static const _board = Color(0xFF0E3B2B);
  static const _copper = Color(0xFFD8B04A);
  static const _silk = Color(0xFFE7ECF2);
  static const _hole = Color(0xFF06150F);

  Offset _s(double x, double y) => Offset(origin.dx + x * scale, origin.dy + y * scale);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFF0B0F14));

    final rect = Rect.fromLTWH(
      origin.dx,
      origin.dy,
      layout.width * scale,
      layout.height * scale,
    );
    canvas.drawRect(rect, Paint()..color = _board);

    // Grid dots every 5 mm (or 10 when zoomed out).
    final step = scale * 5 >= 24 ? 5.0 : 10.0;
    final dot = Paint()..color = const Color(0x22FFFFFF);
    for (var gx = 0.0; gx <= layout.width + 0.001; gx += step) {
      for (var gy = 0.0; gy <= layout.height + 0.001; gy += step) {
        canvas.drawCircle(_s(gx, gy), 1.0, dot);
      }
    }

    _drawCopper(canvas);

    for (final p in layout.parts) {
      _drawPart(canvas, p);
    }

    if (airWires) {
      for (final l in wires) {
        final hot = selectedNets.contains(l.net);
        canvas.drawLine(
          _s(l.a.dx, l.a.dy),
          _s(l.b.dx, l.b.dy),
          Paint()
            ..color = hot ? const Color(0xFFFFD84D) : const Color(0x88FFD84D)
            ..strokeWidth = hot ? 1.8 : 1.0,
        );
      }
    }

    // Board edge.
    canvas.drawRect(
      rect,
      Paint()
        ..color = const Color(0xFFE5C07B)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );

    _drawPreview(canvas);

    // Rule-check markers.
    for (final i in issues) {
      final c = _s(i.at.dx, i.at.dy);
      final col = i.kind == 'unrouted' ? const Color(0xFFFFD84D) : const Color(0xFFFF4D4D);
      final r = math.max(9.0, 0.9 * scale);
      canvas.drawCircle(c, r, Paint()..color = col.withAlpha(40));
      canvas.drawCircle(
        c,
        r,
        Paint()
          ..color = col
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
    }
    final jm = jumpMark;
    if (jm != null) {
      canvas.drawCircle(
        _s(jm.dx, jm.dy),
        math.max(14.0, 1.4 * scale),
        Paint()
          ..color = const Color(0xFFFFFFFF)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
    }

    // Size labels.
    _text(
      canvas,
      '${layout.width.toStringAsFixed(0)} mm',
      Offset(rect.center.dx, rect.top - 14),
      const Color(0xFF7C8798),
      11,
    );
    _text(
      canvas,
      '${layout.height.toStringAsFixed(0)} mm',
      Offset(rect.right + 28, rect.center.dy),
      const Color(0xFF7C8798),
      11,
    );
  }

  void _drawCopper(Canvas canvas) {
    // The layer being worked on is drawn last (on top) and at full strength.
    for (final lay in [layer == kTopLayer ? kBottomLayer : kTopLayer, layer]) {
      final active = lay == layer;
      final color = lay == kTopLayer
          ? (active ? _topCu : _topDim)
          : (active ? _botCu : _botDim);
      for (final t in layout.tracks) {
        if (t.layer != lay) continue;
        final path = Path()..moveTo(_s(t.points.first.dx, t.points.first.dy).dx, _s(t.points.first.dx, t.points.first.dy).dy);
        for (var i = 1; i < t.points.length; i++) {
          final q = _s(t.points[i].dx, t.points[i].dy);
          path.lineTo(q.dx, q.dy);
        }
        final w = math.max(1.0, t.width * scale);
        if (t.id == selTrack) {
          canvas.drawPath(
            path,
            Paint()
              ..color = const Color(0xFFFFFFFF)
              ..style = PaintingStyle.stroke
              ..strokeWidth = w + 4
              ..strokeCap = StrokeCap.round
              ..strokeJoin = StrokeJoin.round,
          );
        }
        canvas.drawPath(
          path,
          Paint()
            ..color = color
            ..style = PaintingStyle.stroke
            ..strokeWidth = w
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round,
        );
      }
    }
    for (final v in layout.vias) {
      final c = _s(v.x, v.y);
      if (v.id == selVia) {
        canvas.drawCircle(
          c,
          v.diameter / 2 * scale + 3,
          Paint()..color = const Color(0xFFFFFFFF),
        );
      }
      canvas.drawCircle(c, v.diameter / 2 * scale, Paint()..color = _copper);
      canvas.drawCircle(c, v.drill / 2 * scale, Paint()..color = _hole);
    }
  }

  void _drawPreview(Canvas canvas) {
    final r = route;
    final cur = cursor;
    if (r != null) {
      final end = previewEnd ?? r.points.last;
      final pts = [...r.points, ..._elbowPoints(r.points.last, end, elbowFlip)];
      final path = Path();
      for (var i = 0; i < pts.length; i++) {
        final q = _s(pts[i].dx, pts[i].dy);
        if (i == 0) {
          path.moveTo(q.dx, q.dy);
        } else {
          path.lineTo(q.dx, q.dy);
        }
      }
      final base = r.layer == kTopLayer ? _topCu : _botCu;
      canvas.drawPath(
        path,
        Paint()
          ..color = previewBlocked ? const Color(0xFFFF4D4D) : base.withAlpha(200)
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(1.5, trackWidth * scale)
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    }
    if (cur != null) {
      final c = _s((previewEnd ?? cur).dx, (previewEnd ?? cur).dy);
      final p = Paint()
        ..color = const Color(0xFFFFFFFF)
        ..strokeWidth = 1;
      canvas.drawLine(c.translate(-7, 0), c.translate(7, 0), p);
      canvas.drawLine(c.translate(0, -7), c.translate(0, 7), p);
    }
  }

  void _drawPart(Canvas canvas, PlacedPart p) {
    final isSel = p.ref == selected;
    final isBad = bad.contains(p.ref);

    // Keep-out box.
    final b = p.bounds;
    final cb = Rect.fromPoints(_s(b.left, b.top), _s(b.right, b.bottom));
    if (isBad) {
      canvas.drawRect(cb, Paint()..color = const Color(0x33FF4D4D));
    } else if (isSel) {
      canvas.drawRect(cb, Paint()..color = const Color(0x224CC9F0));
    }
    canvas.drawRect(
      cb,
      Paint()
        ..color = isSel
            ? const Color(0xFF4CC9F0)
            : (isBad ? const Color(0xFFFF6B6B) : const Color(0x33FFFFFF))
        ..style = PaintingStyle.stroke
        ..strokeWidth = isSel ? 1.6 : 1.0,
    );

    // Silkscreen.
    final silk = Paint()
      ..color = _silk
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(1.0, 0.18 * scale)
      ..strokeCap = StrokeCap.round;
    for (final l in p.footprint.lines) {
      final a = p.turnPoint(l.x1, l.y1);
      final c = p.turnPoint(l.x2, l.y2);
      canvas.drawLine(_s(p.x + a.dx, p.y + a.dy), _s(p.x + c.dx, p.y + c.dy), silk);
    }
    for (final c in p.footprint.circles) {
      final m = p.turnPoint(c.cx, c.cy);
      canvas.drawCircle(_s(p.x + m.dx, p.y + m.dy), c.r * scale, silk);
    }

    // Pads.
    final quarter = (p.rotation ~/ 90).isOdd;
    final copper = Paint()..color = _copper;
    final hole = Paint()..color = _hole;
    for (final pad in p.footprint.pads) {
      final c = p.padPosition(pad);
      final sc = _s(c.dx, c.dy);
      final w = (quarter ? pad.h : pad.w) * scale;
      final h = (quarter ? pad.w : pad.h) * scale;
      final r = Rect.fromCenter(center: sc, width: w, height: h);
      switch (pad.shape) {
        case PadShape.circle:
          canvas.drawCircle(sc, math.min(w, h) / 2, copper);
        case PadShape.rect:
          canvas.drawRect(r, copper);
        case PadShape.oval:
          canvas.drawRRect(
            RRect.fromRectAndRadius(r, Radius.circular(math.min(w, h) / 2)),
            copper,
          );
      }
      if (pad.drill > 0) {
        canvas.drawCircle(sc, pad.drill / 2 * scale, hole);
      }
      if (scale >= 16) {
        _text(canvas, pad.number, sc.translate(0, -(math.max(w, h) / 2) - 6),
            const Color(0xFFB7C3CF), 9);
      }
    }

    // Designator above the part.
    _text(
      canvas,
      p.ref,
      _s(p.x, b.top - 0.9),
      isBad ? const Color(0xFFFF6B6B) : const Color(0xFFFFE9A8),
      math.max(10.0, math.min(16.0, 1.5 * scale)),
      bold: true,
    );
  }

  void _text(
    Canvas canvas,
    String s,
    Offset centre,
    Color color,
    double size, {
    bool bold = false,
  }) {
    final tp = TextPainter(
      text: TextSpan(
        text: s,
        style: TextStyle(
          color: color,
          fontSize: size,
          fontFamily: 'monospace',
          fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, centre - Offset(tp.width / 2, tp.height / 2));
  }

  @override
  bool shouldRepaint(covariant _PcbPainter old) => true;
}
