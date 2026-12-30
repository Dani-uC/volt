import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../voltSim/desktop/workspace.dart';
import '../pcb_layout.dart';
import 'pcb_3d_scene.dart';
import 'render_bridge.dart';

class _Quality {
  const _Quality(this.label, this.scale, this.spp, this.gpuScale, this.gpuSpp);
  final String label;

  /// Picture size relative to the window (in device pixels), on the processor.
  final double scale;

  /// Samples per pixel to collect before stopping, on the processor.
  final int spp;

  /// The same two numbers when a graphics card draws (it is much faster).
  final double gpuScale;
  final int gpuSpp;
}

const _qualities = [
  _Quality('Draft', 0.5, 24, 1.0, 96),
  _Quality('Normal', 0.75, 96, 1.0, 256),
  _Quality('High', 1.0, 320, 1.0, 1024),
];

const _maskColours = [
  Color(0xFF0E6B33),
  Color(0xFF123C96),
  Color(0xFFAA1C1C),
  Color(0xFF1C1C1E),
  Color(0xFFE8E8E4),
  Color(0xFFD8B420),
  Color(0xFF582884),
];
const _maskNames = ['Green', 'Blue', 'Red', 'Black', 'White', 'Yellow', 'Purple'];

/// Photo-like 3D view of the finished board, drawn by the Rust ray tracer.
/// The picture starts rough and gets cleaner every moment you leave it still.
class Pcb3dScreen extends StatefulWidget {
  const Pcb3dScreen({super.key, this.layout, required this.name, this.sceneJson})
      : assert(layout != null || sceneJson != null);

  final PcbLayout? layout;
  final String name;
  final String? sceneJson;

  @override
  State<Pcb3dScreen> createState() => _Pcb3dScreenState();
}

class _Pcb3dScreenState extends State<Pcb3dScreen> {
  static const _bg = Color(0xFF000000);
  static const _panel = Color(0xFF151A22);
  static const _line = Color(0xFF2E3744);
  static const _text = Color(0xFFE7ECF2);
  static const _dim = Color(0xFF7C8798);
  static const _accent = Color(0xFF4CC9F0);

  VoltRenderer? _r;
  String? _error;
  ui.Image? _image;
  int _samples = 0;

  // Camera: angles in radians, distance in mm.
  double _yaw = 0.45;
  double _pitch = 0.62;
  double _dist = 100;
  List<double> _target = [0, 0, 0];

  // Where the camera is heading. The picture follows with easing, so quick
  // mouse moves turn into smooth motion even when frames take a while.
  double _gYaw = 0.45;
  double _gPitch = 0.62;
  double _gDist = 100;
  List<double> _gTarget = [0, 0, 0];
  bool _easing = false;
  bool _fast = false;
  int _phase = 0; // 0: clean preview frame next, 1: refining
  double _ivScale = 0.6;
  double _radius = 30;

  int _mask = 0;
  bool _gold = true;
  bool _showModels = true;
  int _quality = 1;

  /// On: light bounces (soft shadows, reflections). Off: direct light only.
  bool _rayTracing = true;

  /// Time spent inside the engine on the current full picture.
  int _renderUs = 0;
  bool _cpuOnly = false;
  bool _swapping = false;

  bool _busy = false;
  bool _restart = true;
  bool _interacting = false;
  bool _disposed = false;
  Timer? _settle;
  Size _size = Size.zero;
  Size _renderedFor = Size.zero;
  double _dpr = 1;

  @override
  void initState() {
    super.initState();
    // Let the first frame show "Preparing" before the scene is built.
    Future<void>.delayed(const Duration(milliseconds: 60), _start);
  }

  @override
  void dispose() {
    _disposed = true;
    _settle?.cancel();
    _image?.dispose();
    if (!_busy) {
      _r?.dispose();
      _r = null;
    }
    super.dispose();
  }

  void _start({bool resetCamera = true}) {
    if (_disposed) return;
    try {
      final json = widget.sceneJson ??
          Pcb3dScene.build(widget.layout!, showComponents: _showModels);
      final r = VoltRenderer.create(json, cpuOnly: _cpuOnly);
      final info = r.sceneInfo();
      _radius = info.radius;
      if (resetCamera) {
        _target = [...info.centre];
        _gTarget = [...info.centre];
        _dist = _radius * 2.7;
        _gDist = _dist;
        _gYaw = _yaw;
        _gPitch = _pitch;
      }
      r.setStyle(mask: _mask, gold: _gold);
      _ivScale = r.isGpu ? 0.7 : 0.3;
      _r = r;
      setState(() {});
      _kick();
    } on RenderEngineException catch (e) {
      setState(() => _error = e.message);
    } catch (e) {
      setState(() => _error = 'The 3D view could not start: $e');
    }
  }

  // ------------------------------------------------------------------
  // render loop
  // ------------------------------------------------------------------

  List<double> get _eye {
    final cp = math.cos(_pitch);
    return [
      _target[0] + _dist * math.sin(_yaw) * cp,
      _target[1] - _dist * math.cos(_yaw) * cp,
      _target[2] + _dist * math.sin(_pitch),
    ];
  }

  /// Moves the camera part of the way to where it is heading. Returns true
  /// while it is still moving.
  bool _ease() {
    const f = 0.55;
    final dy = _gYaw - _yaw;
    final dp = _gPitch - _pitch;
    final dd = _gDist - _dist;
    var dt = 0.0;
    for (var i = 0; i < 3; i++) {
      dt = math.max(dt, (_gTarget[i] - _target[i]).abs());
    }
    if (dy.abs() < 0.0004 && dp.abs() < 0.0004 && dd.abs() < _dist * 0.0006 && dt < _radius * 0.0006) {
      _yaw = _gYaw;
      _pitch = _gPitch;
      _dist = _gDist;
      _target = [..._gTarget];
      return false;
    }
    _yaw += dy * f;
    _pitch += dp * f;
    _dist += dd * f;
    for (var i = 0; i < 3; i++) {
      _target[i] += (_gTarget[i] - _target[i]) * f;
    }
    return true;
  }

  bool get _gpu => _r?.isGpu ?? false;

  /// Samples per pixel a finished picture needs. With ray tracing off, a few
  /// are enough to smooth the edges.
  int _goalOf(_Quality q) => _rayTracing ? _sppOf(q) : (_gpu ? 8 : 4);
  double _scaleOf(_Quality q) => _gpu ? q.gpuScale : q.scale;
  int _sppOf(_Quality q) => _gpu ? q.gpuSpp : q.spp;

  /// Switches between the graphics card and the processor.
  Future<void> _setEngine(bool cpuOnly) async {
    if (_cpuOnly == cpuOnly || _swapping) return;
    setState(() => _cpuOnly = cpuOnly);
    _swapping = true;
    while (_busy && !_disposed) {
      await Future<void>.delayed(const Duration(milliseconds: 30));
    }
    if (_disposed) return;
    _r?.dispose();
    _r = null;
    _swapping = false;
    _start(resetCamera: false);
  }

  Future<void> _setShowModels(bool show) async {
    if (_showModels == show || _swapping || widget.layout == null) return;
    setState(() => _showModels = show);
    _swapping = true;
    while (_busy && !_disposed) {
      await Future<void>.delayed(const Duration(milliseconds: 30));
    }
    if (_disposed) return;
    _r?.dispose();
    _r = null;
    _swapping = false;
    _start(resetCamera: false);
  }

  void _kick({bool interacting = false}) {
    _restart = true;
    _interacting = interacting;
    if (!interacting) _phase = 0;
    _pump();
  }

  Future<void> _pump() async {
    if (_busy) return;
    final r = _r;
    if (r == null) return;
    _busy = true;
    try {
      while (!_disposed && _r != null && !_swapping) {
        final q = _qualities[_quality];
        var moving = false;
        if (_restart) {
          _restart = false;
          moving = _ease();
          if (moving) {
            _interacting = true;
            _easing = true;
          } else if (_easing) {
            _easing = false;
            // Finished gliding: draw at full detail unless a timer will.
            if (_settle?.isActive != true) {
              _interacting = false;
              _phase = 0;
            }
          }
          // While moving, and for the first clean frame after stopping, use
          // the instant preview; then the slow, realistic passes refine it.
          _fast = _interacting || _phase == 0;
          r.setPreview(_fast || !_rayTracing);
          _renderUs = 0;
          final scale = _interacting ? _ivScale : _scaleOf(q);
          final w = (_size.width * _dpr * scale).round().clamp(64, 2400);
          final h = (_size.height * _dpr * scale).round().clamp(48, 2400);
          r.setView(w, h, eye: _eye, target: _target);
          _renderedFor = _size;
          _samples = 0;
        }
        final goal = _fast ? (_gpu ? 3 : 1) : _goalOf(q);
        if (_samples >= goal) break;
        var step = _fast || !_rayTracing
            ? goal
            : (_gpu
                  ? (_samples < 8 ? 4 : (_samples < 64 ? 12 : 48))
                  : (_samples < 4 ? 1 : (_samples < 16 ? 3 : (_samples < 64 ? 8 : 16))));
        step = math.min(step, goal - _samples);
        final t0 = DateTime.now();
        final watch = Stopwatch()..start();
        final total = await r.pass(step);
        watch.stop();
        if (_disposed) break;
        if (total == 0) {
          setState(() => _error = 'The 3D engine stopped while drawing.');
          break;
        }
        // The view moved while this pass ran: while sharpening, start over;
        // while moving, still show the frame so the picture keeps up.
        if (_restart && !_interacting) continue;
        _samples = total;
        _renderUs += watch.elapsedMicroseconds;
        // Slow, noisy first passes stay hidden; the clean preview frame is
        // kept on screen until the refined picture is good enough.
        final minShow = _fast || !_rayTracing ? 1 : (_gpu ? 24 : 6);
        if (_samples >= minShow || _samples >= goal) {
          final img = await _toImage(r.pixelsView(), r.width, r.height);
          if (_disposed) {
            img.dispose();
            break;
          }
          final old = _image;
          setState(() => _image = img);
          old?.dispose();
        }
        if (_interacting) {
          // Keep the frame time near 30 ms by adapting the picture size.
          final ms = DateTime.now().difference(t0).inMilliseconds;
          final top = _scaleOf(q);
          if (ms > 45) {
            _ivScale = math.max(0.3, _ivScale * 0.85);
          } else if (ms < 22) {
            _ivScale = math.min(top, _ivScale * 1.08);
          }
        }
        if (moving) _restart = true; // keep gliding toward the goal
        if (!_interacting && _phase == 0) {
          // Clean full-size frame is up; now refine it.
          _phase = 1;
          _restart = true;
        }
      }
    } catch (e) {
      if (!_disposed && mounted) setState(() => _error = 'The 3D view stopped: $e');
    } finally {
      _busy = false;
      if (_disposed) {
        _r?.dispose();
        _r = null;
      } else if (_restart) {
        // ignore: discarded_futures
        _pump();
      }
    }
  }

  Future<ui.Image> _toImage(Uint8List px, int w, int h) {
    final c = Completer<ui.Image>();
    ui.decodeImageFromPixels(px, w, h, ui.PixelFormat.rgba8888, c.complete);
    return c.future;
  }

  /// After the last movement, draw again at full detail.
  void _settleSoon() {
    _settle?.cancel();
    _settle = Timer(const Duration(milliseconds: 220), () {
      if (!_disposed) _kick();
    });
  }

  // ------------------------------------------------------------------
  // input
  // ------------------------------------------------------------------

  void _onDown(PointerDownEvent e) {
    _settle?.cancel();
  }

  void _onMove(PointerMoveEvent e) {
    if (_r == null) return;
    if (e.buttons == kPrimaryButton) {
      _gYaw -= e.delta.dx * 0.008;
      _gPitch = (_gPitch + e.delta.dy * 0.008).clamp(-1.54, 1.54).toDouble();
    } else if (e.buttons != 0) {
      // Move the view sideways and up/down in the picture plane.
      final cp = math.cos(_gPitch);
      final fwd = [
        -math.sin(_gYaw) * cp,
        math.cos(_gYaw) * cp,
        -math.sin(_gPitch),
      ];
      var upH = [0.0, 0.0, 1.0];
      if (fwd[2].abs() > 0.999) upH = [0.0, 1.0, 0.0];
      var right = [
        fwd[1] * upH[2] - fwd[2] * upH[1],
        fwd[2] * upH[0] - fwd[0] * upH[2],
        fwd[0] * upH[1] - fwd[1] * upH[0],
      ];
      final rl = math.sqrt(right[0] * right[0] + right[1] * right[1] + right[2] * right[2]);
      right = [right[0] / rl, right[1] / rl, right[2] / rl];
      final up = [
        right[1] * fwd[2] - right[2] * fwd[1],
        right[2] * fwd[0] - right[0] * fwd[2],
        right[0] * fwd[1] - right[1] * fwd[0],
      ];
      final k = _gDist * 0.0016;
      for (var i = 0; i < 3; i++) {
        _gTarget[i] += (-e.delta.dx * right[i] + e.delta.dy * up[i]) * k;
      }
    } else {
      return;
    }
    _kick(interacting: true);
  }

  void _onUp(PointerEvent e) {
    _settleSoon();
  }

  void _onSignal(PointerSignalEvent e) {
    if (e is! PointerScrollEvent || _r == null) return;
    _gDist = (_gDist * math.exp(e.scrollDelta.dy / 500))
        .clamp(_radius * 0.5, _radius * 14)
        .toDouble();
    _kick(interacting: true);
    _settleSoon();
  }

  void _view(double yaw, double pitch) {
    setState(() {
      _gYaw = yaw;
      _gPitch = pitch;
      _gDist = _radius * 2.7;
      final r = _r;
      if (r != null) _gTarget = [...r.sceneInfo().centre];
    });
    _kick(interacting: true);
    _settleSoon();
  }

  void _setRayTracing(bool on) {
    if (_rayTracing == on) return;
    setState(() => _rayTracing = on);
    _kick();
  }

  /// "Done in 1.84 s · 1280×720 · 128 M samples/s"
  String _status(_Quality q) {
    final r = _r;
    if (r == null) return '';
    final goal = _goalOf(q);
    if (_fast || _samples == 0 || _renderUs == 0) return 'Drawing…';
    final secs = _renderUs / 1e6;
    final rate = r.width * r.height * _samples / _renderUs; // millions per second
    final progress = _samples >= goal ? 'Done in' : '$_samples / $goal  ·';
    return '$progress ${secs.toStringAsFixed(2)} s  ·  ${r.width}×${r.height}'
        '  ·  ${rate.toStringAsFixed(1)} M samples/s';
  }

  void _setLook({int? mask, bool? gold}) {
    setState(() {
      if (mask != null) _mask = mask;
      if (gold != null) _gold = gold;
    });
    _r?.setStyle(mask: _mask, gold: _gold);
    _kick();
  }

  Future<void> _saveImage() async {
    final img = _image;
    if (img == null) return;
    try {
      final data = await img.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) return;
      final base = await WorkspaceSettings.instance.pickFolder();
      if (base == null) return;
      final clean = widget.name.replaceAll(RegExp(r'[^A-Za-z0-9 ._-]+'), '_').trim();
      final stem = clean.isEmpty ? 'circuit' : clean;
      final file = File('$base${Platform.pathSeparator}$stem-3d.png');
      await file.writeAsBytes(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        flush: true,
      );
      _toast('Picture saved: ${file.path}');
    } catch (e) {
      _toast('Could not save the picture: $e');
    }
  }

  void _toast(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  // ------------------------------------------------------------------
  // build
  // ------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    _dpr = math.min(MediaQuery.of(context).devicePixelRatio, 2.0);
    return Scaffold(
      backgroundColor: _bg,
      body: SafeArea(
        child: Column(
          children: [
            _toolbar(),
            const Divider(height: 1, color: _line),
            Expanded(child: _error != null ? _errorView() : _canvas()),
            const Divider(height: 1, color: _line),
            _bottomBar(),
          ],
        ),
      ),
    );
  }

  Widget _toolbar() {
    Widget btn(String label, VoidCallback? onTap, {IconData? icon}) => Padding(
      padding: const EdgeInsets.only(right: 4),
      child: TextButton.icon(
        onPressed: onTap,
        icon: Icon(icon ?? Icons.circle, size: icon == null ? 0 : 17),
        label: Text(label),
        style: TextButton.styleFrom(foregroundColor: _text),
      ),
    );
    final ready = _r != null;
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
            '3D view  ·  ${widget.name}',
            style: const TextStyle(color: _text, fontWeight: FontWeight.w700, fontSize: 14),
          ),
          const Spacer(),
          btn('Angled', ready ? () => _view(0.45, 0.62) : null),
          btn('Top', ready ? () => _view(0, 1.5) : null),
          btn('Bottom', ready ? () => _view(0, -1.5) : null),
          btn('Front', ready ? () => _view(0, 0.12) : null),
          btn('Save picture', _image == null ? null : _saveImage, icon: Icons.image_outlined),
        ],
      ),
    );
  }

  Widget _errorView() {
    return Center(
      child: Container(
        constraints: const BoxConstraints(maxWidth: 560),
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(Icons.view_in_ar_outlined, size: 40, color: _dim),
            const SizedBox(height: 12),
            SelectableText(
              _error ?? '',
              style: const TextStyle(color: _text, fontSize: 14, height: 1.5),
            ),
          ],
        ),
      ),
    );
  }

  Widget _canvas() {
    return LayoutBuilder(
      builder: (context, box) {
        _size = Size(box.maxWidth, box.maxHeight);
        if (_r != null && _renderedFor != Size.zero && _renderedFor != _size && !_interacting) {
          // The window changed size: draw again at the new size.
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!_disposed) _settleSoon();
          });
        }
        final img = _image;
        return Listener(
          onPointerDown: _onDown,
          onPointerMove: _onMove,
          onPointerUp: _onUp,
          onPointerCancel: _onUp,
          onPointerSignal: _onSignal,
          child: MouseRegion(
            cursor: SystemMouseCursors.grab,
            child: Container(
              color: Colors.black,
              child: img == null
                  ? Center(
                      child: Text(
                        _r == null ? 'Preparing the 3D scene…' : 'Drawing…',
                        style: const TextStyle(color: _dim),
                      ),
                    )
                  : RawImage(
                      image: img,
                      width: double.infinity,
                      height: double.infinity,
                      fit: BoxFit.fill,
                      filterQuality: FilterQuality.medium,
                    ),
            ),
          ),
        );
      },
    );
  }

  Widget _bottomBar() {
    final q = _qualities[_quality];
    Widget chip(String label, bool on, VoidCallback tap) => Padding(
      padding: const EdgeInsets.only(right: 6),
      child: ChoiceChip(
        label: Text(label, style: const TextStyle(fontSize: 12)),
        selected: on,
        onSelected: (_) => tap(),
      ),
    );
    return Container(
      color: _panel,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 18,
        runSpacing: 6,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Quality  ', style: TextStyle(color: _dim, fontSize: 12)),
              for (var i = 0; i < _qualities.length; i++)
                chip(_qualities[i].label, _quality == i, () {
                  setState(() => _quality = i);
                  _kick();
                }),
            ],
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Ray tracing  ', style: TextStyle(color: _dim, fontSize: 12)),
              chip('On', _rayTracing, () => _setRayTracing(true)),
              chip('Off', !_rayTracing, () => _setRayTracing(false)),
            ],
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Drawn by  ', style: TextStyle(color: _dim, fontSize: 12)),
              Tooltip(
                message: _r?.backend ?? '',
                child: chip('Graphics card', !_cpuOnly, () => _setEngine(false)),
              ),
              chip('Processor', _cpuOnly, () => _setEngine(true)),
            ],
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Pads  ', style: TextStyle(color: _dim, fontSize: 12)),
              chip('Gold', _gold, () => _setLook(gold: true)),
              chip('Silver', !_gold, () => _setLook(gold: false)),
            ],
          ),
          if (widget.layout != null)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('Models  ', style: TextStyle(color: _dim, fontSize: 12)),
                chip('Components', _showModels, () => _setShowModels(true)),
                chip('Footprints only', !_showModels, () => _setShowModels(false)),
              ],
            ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Board  ', style: TextStyle(color: _dim, fontSize: 12)),
              for (var i = 0; i < _maskColours.length; i++)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: Tooltip(
                    message: _maskNames[i],
                    child: InkWell(
                      onTap: () => _setLook(mask: i),
                      customBorder: const CircleBorder(),
                      child: Container(
                        width: 22,
                        height: 22,
                        decoration: BoxDecoration(
                          color: _maskColours[i],
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: _mask == i ? _accent : _line,
                            width: _mask == i ? 2.5 : 1,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          Text(_status(q), style: const TextStyle(color: _dim, fontSize: 12)),
          const Text(
            'Drag to turn · right-drag to move · wheel to zoom',
            style: TextStyle(color: _dim, fontSize: 12),
          ),
        ],
      ),
    );
  }
}
