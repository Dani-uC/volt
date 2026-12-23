import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

/// Thrown when the 3D engine (the Rust library) cannot be found or used.
class RenderEngineException implements Exception {
  RenderEngineException(this.message);
  final String message;
  @override
  String toString() => message;
}

typedef _VersionC = Uint32 Function();
typedef _VersionD = int Function();
typedef _AllocC = Pointer<Uint8> Function(IntPtr);
typedef _AllocD = Pointer<Uint8> Function(int);
typedef _FreeC = Void Function(Pointer<Uint8>, IntPtr);
typedef _FreeD = void Function(Pointer<Uint8>, int);
typedef _CreateC = Pointer<Void> Function(Pointer<Uint8>, IntPtr, Int32, Pointer<Uint8>, IntPtr);
typedef _CreateD = Pointer<Void> Function(Pointer<Uint8>, int, int, Pointer<Uint8>, int);
typedef _NameC = Int32 Function(Pointer<Void>, Pointer<Uint8>, IntPtr);
typedef _NameD = int Function(Pointer<Void>, Pointer<Uint8>, int);
typedef _DestroyC = Void Function(Pointer<Void>);
typedef _DestroyD = void Function(Pointer<Void>);
typedef _SetViewC = Int32 Function(Pointer<Void>, Uint32, Uint32, Pointer<Float>);
typedef _SetViewD = int Function(Pointer<Void>, int, int, Pointer<Float>);
typedef _SetStyleC = Int32 Function(Pointer<Void>, Int32, Int32);
typedef _SetStyleD = int Function(Pointer<Void>, int, int);
typedef _PassC = Uint32 Function(Pointer<Void>, Uint32, Pointer<Uint8>);
typedef _PassD = int Function(Pointer<Void>, int, Pointer<Uint8>);
typedef _PreviewC = Int32 Function(Pointer<Void>, Int32);
typedef _PreviewD = int Function(Pointer<Void>, int);
typedef _InfoC = Int32 Function(Pointer<Void>, Pointer<Float>);
typedef _InfoD = int Function(Pointer<Void>, Pointer<Float>);

/// The library version this Dart code expects.
const int kRenderApiVersion = 2;

String get _libName {
  if (Platform.isWindows) return 'volt_render.dll';
  if (Platform.isMacOS) return 'libvolt_render.dylib';
  return 'libvolt_render.so';
}

/// Every place worth looking for the library, most likely first.
List<String> _candidates() {
  final out = <String>[];
  final env = Platform.environment['VOLT_RENDER_LIB'];
  if (env != null && env.isNotEmpty) out.add(env);
  final sep = Platform.pathSeparator;
  final exeDir = File(Platform.resolvedExecutable).parent;
  out.add('${exeDir.path}${sep}lib$sep$_libName');
  out.add('${exeDir.path}$sep$_libName');
  if (Platform.isMacOS) {
    out.add('${exeDir.parent.path}${sep}Frameworks$sep$_libName');
  }
  // Running from the project (flutter run): look for the cargo build.
  final starts = <Directory>[Directory.current, exeDir];
  for (final start in starts) {
    var d = start;
    for (var i = 0; i < 9; i++) {
      out.add('${d.path}${sep}native${sep}volt_render${sep}target${sep}release$sep$_libName');
      final up = d.parent;
      if (up.path == d.path) break;
      d = up;
    }
  }
  out.add(_libName); // the system loader's own search path
  return out;
}

/// Opens the library. Throws [RenderEngineException] with help if it is
/// missing or the wrong version.
String findRenderLibrary() {
  final tried = <String>[];
  for (final c in _candidates()) {
    final isBare = !c.contains(Platform.pathSeparator);
    if (!isBare && !File(c).existsSync()) {
      tried.add(c);
      continue;
    }
    try {
      final lib = DynamicLibrary.open(c);
      final v = lib.lookupFunction<_VersionC, _VersionD>('vr_version')();
      if (v != kRenderApiVersion) {
        throw RenderEngineException(
          'The 3D engine at $c is version $v but VoltSim needs version '
          '$kRenderApiVersion. Rebuild it: native/volt_render/build_native.sh',
        );
      }
      return c;
    } on RenderEngineException {
      rethrow;
    } catch (_) {
      tried.add(c);
    }
  }
  throw RenderEngineException(
    'The 3D engine ($_libName) was not found.\n\n'
    'Build it once: install Rust from rustup.rs, then run\n'
    '  native/volt_render/build_native.sh\n'
    'and open the 3D view again. (Looked in: the app folder, and '
    'native/volt_render/target/release above the project.)',
  );
}

/// One 3D scene being rendered. Create with [VoltRenderer.create]; call
/// [dispose] when done. Only one call may run at a time.
class VoltRenderer {
  VoltRenderer._(this._path, this._lib, this._handle, this.backend);

  final String _path;
  final DynamicLibrary _lib;
  final Pointer<Void> _handle;

  /// `CPU`, or `GPU: card name (api)`.
  final String backend;

  bool get isGpu => backend.startsWith('GPU');

  Pointer<Uint8>? _out;
  int _outBytes = 0;
  int width = 0;
  int height = 0;

  late final _alloc = _lib.lookupFunction<_AllocC, _AllocD>('vr_alloc');
  late final _free = _lib.lookupFunction<_FreeC, _FreeD>('vr_free');
  late final _setView = _lib.lookupFunction<_SetViewC, _SetViewD>('vr_set_view');
  late final _setStyle = _lib.lookupFunction<_SetStyleC, _SetStyleD>('vr_set_style');
  late final _preview = _lib.lookupFunction<_PreviewC, _PreviewD>('vr_set_preview');
  late final _info = _lib.lookupFunction<_InfoC, _InfoD>('vr_scene_info');
  late final _destroy = _lib.lookupFunction<_DestroyC, _DestroyD>('vr_destroy');

  /// Builds a renderer from scene JSON. By default it uses the graphics card
  /// when there is one and the processor otherwise; [cpuOnly] forces the
  /// processor.
  static VoltRenderer create(String sceneJson, {bool cpuOnly = false}) {
    final path = findRenderLibrary();
    final lib = DynamicLibrary.open(path);
    final alloc = lib.lookupFunction<_AllocC, _AllocD>('vr_alloc');
    final free = lib.lookupFunction<_FreeC, _FreeD>('vr_free');
    final create = lib.lookupFunction<_CreateC, _CreateD>('vr_create_ex');

    final bytes = utf8.encode(sceneJson);
    final input = alloc(bytes.length);
    input.asTypedList(bytes.length).setAll(0, bytes);
    const errCap = 512;
    final err = alloc(errCap);
    try {
      final h = create(input, bytes.length, cpuOnly ? 1 : 0, err, errCap);
      if (h == nullptr) {
        final raw = err.asTypedList(errCap);
        var n = raw.indexOf(0);
        if (n < 0) n = errCap;
        final msg = utf8.decode(raw.sublist(0, n), allowMalformed: true);
        throw RenderEngineException(
          msg.isEmpty ? 'The 3D engine could not read the board.' : msg,
        );
      }
      final nameFn = lib.lookupFunction<_NameC, _NameD>('vr_backend_name');
      final nb = alloc(256);
      var backend = 'CPU';
      try {
        if (nameFn(h, nb, 256) == 0) {
          final raw = nb.asTypedList(256);
          var n = raw.indexOf(0);
          if (n < 0) n = 256;
          backend = utf8.decode(raw.sublist(0, n), allowMalformed: true);
        }
      } finally {
        free(nb, 256);
      }
      return VoltRenderer._(path, lib, h, backend);
    } finally {
      free(input, bytes.length);
      free(err, errCap);
    }
  }

  /// Picture size and camera. Restarts the picture.
  void setView(
    int w,
    int h, {
    required List<double> eye,
    required List<double> target,
    double fov = 35,
  }) {
    if (w != width || h != height || _out == null) {
      final old = _out;
      if (old != null) _free(old, _outBytes);
      width = w;
      height = h;
      _outBytes = w * h * 4;
      _out = _alloc(_outBytes);
    }
    final cam = _alloc(7 * 4);
    final f = cam.cast<Float>();
    final v = [...eye, ...target, fov];
    for (var i = 0; i < 7; i++) {
      f[i] = v[i];
    }
    try {
      if (_setView(_handle, w, h, f) != 0) {
        throw RenderEngineException('The 3D engine rejected the view.');
      }
    } finally {
      _free(cam, 28);
    }
  }

  /// Quick mode for a moving view: fewer light bounces, so the picture is
  /// clean and fast. Applies from the next [setView].
  void setPreview(bool on) {
    _preview(_handle, on ? 1 : 0);
  }

  /// Mask colour 0 green, 1 blue, 2 red, 3 black, 4 white, 5 yellow, 6 purple.
  void setStyle({required int mask, required bool gold}) {
    _setStyle(_handle, mask, gold ? 1 : 0);
  }

  /// Scene centre (x, y, z) and a radius that covers the board.
  ({List<double> centre, double radius}) sceneInfo() {
    final p = _alloc(16);
    try {
      final f = p.cast<Float>();
      _info(_handle, f);
      return (centre: [f[0], f[1], f[2]], radius: f[3]);
    } finally {
      _free(p, 16);
    }
  }

  // One long-lived helper isolate does the drawing, so there is no start-up
  // cost per frame and the screen thread never waits on the engine.
  Isolate? _iso;
  ReceivePort? _fromWorker;
  Future<SendPort>? _starting;
  final Map<int, Completer<int>> _pending = {};
  int _nextId = 1;

  Future<SendPort> _worker() {
    return _starting ??= () async {
      final rp = ReceivePort();
      final ready = Completer<SendPort>();
      rp.listen((m) {
        if (m is SendPort) {
          if (!ready.isCompleted) ready.complete(m);
        } else if (m is List) {
          _pending.remove(m[0] as int)?.complete(m[1] as int);
        }
      });
      _fromWorker = rp;
      _iso = await Isolate.spawn(_workerMain, [rp.sendPort, _path]);
      return ready.future;
    }();
  }

  /// Adds [spp] samples per pixel. Returns the samples per pixel so far
  /// (0 on error).
  Future<int> pass(int spp) async {
    final out = _out;
    if (out == null) return 0;
    final port = await _worker();
    final id = _nextId++;
    final c = Completer<int>();
    _pending[id] = c;
    port.send([id, _handle.address, spp, out.address]);
    return c.future;
  }

  /// The latest picture (RGBA, top row first) without copying. Only valid
  /// until the next [pass] or [setView].
  Uint8List pixelsView() {
    final out = _out;
    if (out == null) return Uint8List(0);
    return out.asTypedList(_outBytes);
  }

  /// A copy of the latest picture (RGBA, top row first).
  Uint8List pixels() => Uint8List.fromList(pixelsView());

  void dispose() {
    _iso?.kill(priority: Isolate.immediate);
    _iso = null;
    _fromWorker?.close();
    _fromWorker = null;
    for (final c in _pending.values) {
      if (!c.isCompleted) c.complete(0);
    }
    _pending.clear();
    final out = _out;
    if (out != null) {
      _free(out, _outBytes);
      _out = null;
    }
    _destroy(_handle);
  }
}

/// Runs in the helper isolate: waits for drawing requests.
void _workerMain(List<Object> args) {
  final reply = args[0] as SendPort;
  final path = args[1] as String;
  final lib = DynamicLibrary.open(path);
  final fn = lib.lookupFunction<_PassC, _PassD>('vr_pass');
  final cmd = ReceivePort();
  reply.send(cmd.sendPort);
  cmd.listen((m) {
    final l = m as List;
    var total = 0;
    try {
      total = fn(
        Pointer<Void>.fromAddress(l[1] as int),
        l[2] as int,
        Pointer<Uint8>.fromAddress(l[3] as int),
      );
    } catch (_) {
      total = 0;
    }
    reply.send([l[0] as int, total]);
  });
}
