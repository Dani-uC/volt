import 'dart:async';
import 'dart:ui' show FontFeature;
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image_picker/image_picker.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:intl/intl.dart' show DateFormat;
import 'package:material_ui/material_ui.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

import '../../host/platform.dart';
import '../../host/voltsim_host.dart';
import '../../l10n/voltsim_localizations.dart';
import '../../util/image_tools.dart' show compressImage;
import '../../widgets/volt_mascot.dart';
import '../circuit_model.dart';
import '../circuit_serializer.dart' show CircuitFormatException;
import '../sim_view.dart';
import 'ai_circuit_builder.dart';
import 'ai_context.dart';
import 'ai_progress.dart';
import 'ai_sim_check.dart';
import 'voltsim_ai_service.dart';

/// Opens the VoltSim AI assistant over the simulator.
///
/// [onApply] must load [AiBuildResult] into the live board + engine and return
/// the engine's complaint (or null when it loaded cleanly). [onUndo] undoes the
/// last board edit (the apply is exactly one undo step).
Future<void> showVoltSimAssistant(
  BuildContext context, {
  required CircuitBoard board,
  required SimView sim,
  required Future<String?> Function(AiBuildResult result) onApply,
  required VoidCallback onUndo,
  String? circuitId,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: const Color(0xFF1A1F29),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (_) => VoltSimAssistantSheet(
      board: board,
      sim: sim,
      onApply: onApply,
      onUndo: onUndo,
      circuitId: circuitId,
    ),
  );
}

enum _ProposalState { proposed, applying, applied, undone, dismissed }

class _Message {
  _Message.user(this.text, {this.imageCount = 0})
    : isUser = true,
      isError = false,
      offline = false,
      limitReached = false,
      reply = null,
      build = null,
      buildError = null;
  _Message.assistant(this.text, {this.reply, this.build, this.buildError})
    : isUser = false,
      imageCount = 0,
      isError = false,
      offline = false,
      limitReached = false;
  _Message.error(this.text, {this.offline = false, this.limitReached = false})
    : isUser = false,
      isError = true,
      imageCount = 0,
      reply = null,
      build = null,
      buildError = null;

  final bool isUser;
  final bool isError;

  /// An error because the device has no internet connection.
  final bool offline;

  /// An error because an AI allowance ran out, so Volt Plus is offered.
  final bool limitReached;
  final String text;
  final int imageCount;
  final AiAssistantReply? reply;
  final AiBuildResult? build;

  /// Why a circuit the AI proposed could not be used (shown instead of Apply).
  final String? buildError;

  _ProposalState state = _ProposalState.proposed;
  String? engineMessage;

  /// The user message this answers (kept for feedback records).
  String? prompt;

  /// The circuit was test-run before being shown.
  bool simChecked = false;

  /// What the test run found (empty = it ran cleanly).
  List<String> simProblems = const [];

  /// Volt fixed a problem the test run found before showing this.
  bool autoFixed = false;

  /// 1 = thumbs up, -1 = thumbs down, null = not rated.
  int? rating;

  /// A neutral status line (e.g. "Stopped") rather than a red error.
  bool isNote = false;

  /// How this answer was made (only for answers from this app session).
  AiProgressLog? progress;
}

class VoltSimAssistantSheet extends StatefulWidget {
  const VoltSimAssistantSheet({
    super.key,
    required this.board,
    required this.sim,
    required this.onApply,
    required this.onUndo,
    this.circuitId,
    this.docked = false,
    this.onClose,
  });

  /// Desktop: sits in the right-hand panel (fills it) instead of a bottom
  /// sheet. [onClose] then hides the panel.
  final bool docked;
  final VoidCallback? onClose;

  /// Saved circuit this chat belongs to, if the screen knows one. A NEW
  /// thread started from here is linked to it.
  final String? circuitId;

  final CircuitBoard board;
  final SimView sim;
  final Future<String?> Function(AiBuildResult result) onApply;
  final VoidCallback onUndo;

  @override
  State<VoltSimAssistantSheet> createState() => _VoltSimAssistantSheetState();
}

class _VoltSimAssistantSheetState extends State<VoltSimAssistantSheet> {
  static const _panel = Color(0xFF1A1F29);
  static const _card = Color(0xFF232A35);
  static const _text = Color(0xFFE7ECF2);
  static const _dim = Color(0xFF7C8798);
  static const _phosphor = Color(0xFF46F0A0);
  static const _danger = Color(0xFFFF6B6B);
  static const _warn = Color(0xFFFFC857);

  final _controller = TextEditingController();
  final _scroll = ScrollController();
  final _messages = <_Message>[];
  final _images = <Uint8List>[];
  bool _busy = false; // waiting for Gemini
  /// null = the default "thinking" label (localized when drawn).
  String? _status;

  /// Live progress of the running request.
  AiProgressLog? _log;
  bool _compressing = false;
  bool _buildFromImage = true;

  /// Active saved thread; null = the next message starts a new one.
  String? _sessionId;
  bool _loadingSession = false;

  /// The thread last used in this app run, so closing and reopening the
  /// assistant picks the conversation back up. Tagged with the user id so a
  /// different account never inherits it.
  static ({String user, String session})? _resume;

  // ---- voice dictation (live speech-to-text) ----
  final stt.SpeechToText _speech = stt.SpeechToText();
  bool _speechReady = false;
  bool _listening = false;
  String _textBeforeMic = ''; // text before the current recognition segment
  String _textAtMicStart = ''; // text before the whole recording (for cancel)
  bool _micWanted = false; // true until the user taps stop / cancel / send
  DateTime? _micStartedAt;
  Timer? _micTicker;

  // Rolling microphone levels (0..1, newest last) drawn as the waveform.
  static const int _waveBars = 64;
  final List<double> _waves = List<double>.filled(_waveBars, 0);
  double _lvlFloor = -2;
  double _lvlCeil = 10;

  /// Bumped for every request; a reply whose number is out of date was
  /// stopped by the user and is ignored when it arrives.
  int _reqSeq = 0;

  /// Requests the user stopped. When their late answer arrives it is thrown
  /// away and the exchange the server saved is deleted.
  final Set<int> _stoppedSeqs = <int>{};
  List<Uint8List> _pendingImages = const [];

  bool get _digital => widget.sim.isDigital;
  bool get _mixed => widget.sim.isMixed;

  /// The Volt mascot is a phone-app touch; the desktop app has none.
  bool get _showMascot => !VoltSimHost.instance.features.workbenchChrome;

  String? get _uid => VoltSimHost.instance.userId();

  @override
  void initState() {
    super.initState();
    final r = _resume;
    if (r != null && r.user == _uid) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _openSession(r.session);
      });
    }
  }

  void _remember() {
    final uid = _uid;
    final id = _sessionId;
    _resume = (uid != null && id != null) ? (user: uid, session: id) : null;
  }

  /// Turns an assistant reply into a chat bubble, preparing its proposed
  /// circuit (if any) against the board as it is right now.
  /// The text label put on the canvas with a built circuit: the AI's own
  /// description, or (older chats) the start of its reply.
  String _describeFor(AiAssistantReply reply) {
    if (_digital && reply.description.isEmpty) return '';
    if (reply.description.isNotEmpty) return reply.description;
    if (reply.action != AiAction.replaceCircuit) return '';
    final t = reply.reply.replaceAll(RegExp(r'[*_`#]'), '').trim();
    if (t.length <= 380) return t;
    final cut = t.substring(0, 380);
    final stop = cut.lastIndexOf(RegExp(r'[.!?]\s'));
    return stop > 120 ? cut.substring(0, stop + 1) : '$cut…';
  }

  _Message _assistantMessage(AiAssistantReply reply) {
    AiBuildResult? build;
    String? buildError;
    if (reply.action != AiAction.none && reply.circuit != null) {
      try {
        build = AiCircuitBuilder.prepare(
          circuitJson: reply.circuit!,
          board: widget.board,
          digital: _digital,
          mixed: _mixed,
          action: reply.action,
          description: _describeFor(reply),
        );
      } on CircuitFormatException catch (e) {
        buildError = e.message;
      }
    }
    return _Message.assistant(
      reply.reply.isEmpty ? '(no reply)' : reply.reply,
      reply: reply,
      build: build,
      buildError: buildError,
    );
  }

  /// Loads a saved thread into the panel.
  Future<void> _openSession(String id) async {
    setState(() {
      _loadingSession = true;
      _sessionId = id;
      _messages.clear();
      _images.clear();
    });
    try {
      final stored = await VoltSimAiService.loadMessages(id);
      if (!mounted || _sessionId != id) return;
      setState(() {
        String? lastPrompt;
        for (final m in stored) {
          if (m.isUser) {
            lastPrompt = m.content;
            _messages.add(_Message.user(m.content, imageCount: m.imageCount));
          } else {
            _messages.add(_assistantMessage(m.toReply(id))..prompt = lastPrompt);
          }
        }
        _loadingSession = false;
      });
      _remember();
      _scrollToEnd();
    } on AiAssistantException catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingSession = false;
        _sessionId = null;
        _messages.add(_Message.error(
          e.message,
          offline: e.offline,
          // "rate_limited" with a long wait is the daily limit, not a burst.
          limitReached: e.code == 'month_limit' ||
              e.code == 'build_limit' ||
              (e.code == 'rate_limited' && (e.retryAfterSeconds ?? 0) > 600),
        ));
      });
      _remember();
    }
  }

  void _newChat() {
    if (_busy) return;
    setState(() {
      _sessionId = null;
      _messages.clear();
      _images.clear();
      _controller.clear();
    });
    _remember();
  }

  Future<void> _openHistory() async {
    if (_busy) return;
    Widget sheet() => _HistorySheet(
      currentId: _sessionId,
      onDeletedCurrent: () {
        if (mounted) _newChat();
      },
    );
    // Desktop: a centered dialog. Phone: the bottom drawer.
    final picked = isDesktopPlatform
        ? await showDialog<String>(
            context: context,
            builder: (_) => Dialog(
              backgroundColor: _panel,
              child: SizedBox(width: 520, child: sheet()),
            ),
          )
        : await showModalBottomSheet<String>(
            context: context,
            isScrollControlled: true,
            useSafeArea: true,
            backgroundColor: _panel,
            shape: const RoundedRectangleBorder(
              borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
            ),
            builder: (_) => sheet(),
          );
    if (picked != null && picked != _sessionId && mounted) {
      _openSession(picked);
    }
  }

  @override
  void dispose() {
    _micTicker?.cancel();
    _speech.cancel();
    _controller.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      _scroll.animateTo(
        _scroll.position.maxScrollExtent,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
      );
    });
  }

  // ---------------------------------------------------------------- images

  Future<void> _pickImage(ImageSource source) async {
    if (_images.length >= VoltSimAiService.maxImages) return;
    try {
      final file = await ImagePicker().pickImage(source: source);
      if (file == null) return;
      setState(() => _compressing = true);
      final raw = await file.readAsBytes();
      // Schematics need more resolution than community photos.
      final small = await compressImage(
        raw,
        maxWidth: 1600,
        targetBytes: 900 * 1024,
      );
      if (!mounted) return;
      setState(() {
        _images.add(small);
        _compressing = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _compressing = false);
      _showSnack(
        e is FormatException ? e.message : VoltSimLocalizations.of(context).aiPictureError,
      );
    }
  }

  void _showSnack(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  void _chooseImageSource() {
    // No camera on desktop: go straight to the file dialog.
    if (isDesktopPlatform) {
      _pickImage(ImageSource.gallery);
      return;
    }
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: _panel,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library_outlined, color: _text),
              title: Text(VoltSimLocalizations.of(ctx).aiChooseGallery, style: const TextStyle(color: _text)),
              onTap: () {
                Navigator.pop(ctx);
                _pickImage(ImageSource.gallery);
              },
            ),
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined, color: _text),
              title: Text(VoltSimLocalizations.of(ctx).aiTakePhoto, style: const TextStyle(color: _text)),
              onTap: () {
                Navigator.pop(ctx);
                _pickImage(ImageSource.camera);
              },
            ),
          ],
        ),
      ),
    );
  }

  // ----------------------------------------------------------------- voice

  /// Starts dictating: the words appear in the card as you speak (dimmed
  /// until you stop, when they are saved into the text box). Whatever was
  /// already typed is kept and the speech is added after it.
  Future<void> _startMic() async {
    if (_busy || _listening) return;
    if (!_speechReady) {
      try {
        _speechReady = await _speech.initialize(
          onStatus: (status) {
            if (!mounted) return;
            if (status == 'done' || status == 'notListening') _segmentEnded();
          },
          onError: (e) {
            if (!mounted) return;
            final msg = e.errorMsg;
            // Silence or "no match" just ends a segment: keep recording like
            // a voice memo until the user taps stop.
            if (_micWanted &&
                (msg.contains('no_match') ||
                    msg.contains('speech_timeout') ||
                    msg.contains('busy'))) {
              _segmentEnded();
              return;
            }
            _endRecording();
            final perm = msg.contains('permission');
            _showSnack(
              perm
                  ? VoltSimLocalizations.of(context).aiMicPermission
                  : VoltSimLocalizations.of(context).aiCouldntHear,
            );
          },
        );
      } catch (_) {
        _speechReady = false;
      }
      if (!mounted) return;
      if (!_speechReady) {
        _showSnack(
          VoltSimLocalizations.of(context).aiVoiceUnavailable,
        );
        return;
      }
    }

    // Sound levels are roughly -2..10 on Android and -50..0 on iOS.
    final ios = defaultTargetPlatform == TargetPlatform.iOS;
    _lvlFloor = ios ? -50 : -2;
    _lvlCeil = ios ? 0 : 10;
    for (var i = 0; i < _waves.length; i++) {
      _waves[i] = 0;
    }
    _textAtMicStart = _controller.text.trimRight();
    _textBeforeMic = _textAtMicStart;
    _micWanted = true;
    _micStartedAt = DateTime.now();
    _micTicker?.cancel();
    _micTicker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _listening) setState(() {});
    });
    _setListening(true);
    await _beginSegment();
  }

  Future<void> _beginSegment() async {
    await _speech.listen(
      onResult: (r) {
        // A late result must not refill the box after the message was sent.
        if (!mounted || _busy || !_listening) return;
        final said = r.recognizedWords.trim();
        final joined = _textBeforeMic.isEmpty
            ? said
            : (said.isEmpty ? _textBeforeMic : '$_textBeforeMic $said');
        final clipped = joined.length > 2000 ? joined.substring(0, 2000) : joined;
        _controller.value = TextEditingValue(
          text: clipped,
          selection: TextSelection.collapsed(offset: clipped.length),
        );
      },
      onSoundLevelChange: _onLevel,
      listenFor: const Duration(seconds: 120),
      pauseFor: const Duration(seconds: 6),
      listenOptions: stt.SpeechListenOptions(
        partialResults: true,
        cancelOnError: false,
        listenMode: stt.ListenMode.dictation,
      ),
    );
  }

  /// The recogniser stopped by itself (a pause, or its time limit). While the
  /// user has not tapped stop, quietly start the next segment so recording
  /// continues, appending to what has been heard so far.
  void _segmentEnded() {
    if (!_micWanted || !_listening) {
      _endRecording();
      return;
    }
    final since = _micStartedAt;
    if (since != null &&
        DateTime.now().difference(since) > const Duration(minutes: 10)) {
      _endRecording();
      return;
    }
    _textBeforeMic = _controller.text.trimRight();
    Future<void>.delayed(const Duration(milliseconds: 250), () {
      if (mounted && _micWanted && _listening && !_speech.isListening) {
        _beginSegment();
      }
    });
  }

  void _endRecording() {
    _micWanted = false;
    _micTicker?.cancel();
    _micTicker = null;
    _setListening(false);
  }

  String get _micClock {
    final since = _micStartedAt;
    if (since == null) return '0:00';
    final secs = DateTime.now().difference(since).inSeconds;
    return '${secs ~/ 60}:${(secs % 60).toString().padLeft(2, '0')}';
  }

  void _onLevel(double level) {
    if (!mounted || !_listening) return;
    // Follow the loudness range of this device / room.
    if (level < _lvlFloor) _lvlFloor = level;
    final span = (_lvlCeil - _lvlFloor).clamp(1.0, 400.0);
    _lvlCeil = level > _lvlCeil ? level : _lvlCeil - span * 0.01;
    final n = ((level - _lvlFloor) / (_lvlCeil - _lvlFloor).clamp(1.0, 400.0))
        .clamp(0.0, 1.0);
    setState(() {
      _waves.removeAt(0);
      _waves.add(n);
    });
  }

  /// Stop and keep what was heard (it stays in the box to edit or send).
  Future<void> _stopMic() async {
    _micWanted = false;
    await _speech.stop();
    if (mounted) _endRecording();
  }

  /// Stop and throw away what was heard this time.
  Future<void> _cancelMic() async {
    _micWanted = false;
    await _speech.cancel();
    if (!mounted) return;
    _controller.value = TextEditingValue(
      text: _textAtMicStart,
      selection: TextSelection.collapsed(offset: _textAtMicStart.length),
    );
    _endRecording();
  }

  void _setListening(bool on) {
    if (_listening == on) return;
    setState(() => _listening = on);
  }

  // ------------------------------------------------------------------ send

  Future<void> _send([String? preset]) async {
    if (_busy || _compressing) return;
    if (_listening) await _stopMic();
    var text = (preset ?? _controller.text).trim();
    final images = List<Uint8List>.of(_images);
    final convert = images.isNotEmpty && _buildFromImage;
    if (text.isEmpty && images.isEmpty) return;
    if (text.isEmpty) {
      text = 'Convert this image into a circuit in VoltSim.';
    }

    final seq = ++_reqSeq;
    _pendingImages = images;
    setState(() {
      _messages.add(_Message.user(text, imageCount: images.length));
      _controller.clear();
      _images.clear();
      _busy = true;
      _log = AiProgressLog();
    });
    _scrollToEnd();
    final log = _log!;

    try {
      final reply = await VoltSimAiService.ask(
        digital: _digital,
        mixed: _mixed,
        prompt: text,
        sessionId: _sessionId,
        circuitId: widget.circuitId,
        circuit: circuitContext(widget.board, digital: _digital, mixed: _mixed),
        simState: buildSimulationState(widget.board, widget.sim),
        images: images,
        imageToCircuit: convert,
        onProgress: log.add,
      );
      // Remember the thread even if the panel was closed while waiting: the
      // server has already saved this exchange.
      _sessionId = reply.sessionId ?? _sessionId;
      final sid = _sessionId;
      _remember();
      if (_stoppedSeqs.remove(seq)) {
        await _discardStopped(sid, text);
        return;
      }
      if (!mounted || seq != _reqSeq) return; // closed

      final msg = await _testAndFix(_assistantMessage(reply), text, seq);
      if (_stoppedSeqs.remove(seq)) {
        await _discardStopped(sid, text);
        return;
      }
      if (msg == null || !mounted || seq != _reqSeq) return;
      log.finish();
      if (log.entries.isNotEmpty) msg.progress = log;
      setState(() {
        _messages.add(msg..prompt = text);
        _busy = false;
        _status = null;
      });
    } on AiAssistantException catch (e) {
      if (_stoppedSeqs.remove(seq)) return; // stopped: nothing to show
      if (!mounted || seq != _reqSeq) return;
      setState(() {
        // Drop the failed turn and give the text back so it can be re-sent.
        _messages.removeLast();
        _controller.text = text;
        _images.addAll(images);
        _messages.add(_Message.error(
          e.message,
          offline: e.offline,
          // "rate_limited" with a long wait is the daily limit, not a burst.
          limitReached: e.code == 'month_limit' ||
              e.code == 'build_limit' ||
              (e.code == 'rate_limited' && (e.retryAfterSeconds ?? 0) > 600),
        ));
        _busy = false;
        _status = null;
        // The thread was deleted elsewhere: carry on in a fresh one.
        if (e.code == 'session_not_found') {
          _sessionId = null;
          _remember();
        }
      });
    }
    _scrollToEnd();
  }

  /// Stop button, like ChatGPT or Claude: the message stays in the chat, the
  /// box stays empty and a "Stopped" line is shown. If the answer arrives
  /// later it is thrown away, and the exchange the server saved is deleted so
  /// it never shows up in Past chats or in what the AI remembers.
  void _stopGenerating() {
    if (!_busy) return;
    _stoppedSeqs.add(_reqSeq);
    _reqSeq++;
    setState(() {
      _pendingImages = const [];
      _messages.add(_Message.error(VoltSimLocalizations.of(context).aiStopped)..isNote = true);
      _busy = false;
      _status = null;
    });
    _scrollToEnd();
  }

  Future<void> _discardStopped(String? sid, String prompt) async {
    if (sid == null) return;
    final threadGone = await VoltSimAiService.deleteFromMessage(sid, prompt);
    if (threadGone && _sessionId == sid) {
      _sessionId = null;
      _remember();
    }
  }

  void _copyMessage(_Message m) {
    Clipboard.setData(ClipboardData(text: m.text));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(VoltSimLocalizations.of(context).aiCopied),
          duration: const Duration(seconds: 1),
        ),
      );
  }

  /// Edit: the message goes back into the box and it, plus everything after
  /// it, is removed from the chat and from the saved thread.
  void _editMessage(_Message m) {
    if (_busy) return;
    final i = _messages.indexOf(m);
    if (i < 0) return;
    final occurrence = _messages
        .take(i)
        .where((x) => x.isUser && x.text.trim() == m.text.trim())
        .length;
    final sid = _sessionId;
    setState(() {
      _controller.value = TextEditingValue(
        text: m.text,
        selection: TextSelection.collapsed(offset: m.text.length),
      );
      _messages.removeRange(i, _messages.length);
      _status = null;
    });
    if (sid != null) {
      VoltSimAiService.deleteFromMessage(sid, m.text, occurrence: occurrence)
          .then((gone) {
            if (gone && _sessionId == sid) {
              _sessionId = null;
              _remember();
            }
          });
    }
  }

  /// Test-runs a proposed analog circuit in a private simulator before it is
  /// shown. If something fails (solver error, a part burns out, an LED stays
  /// dark) the findings go back to the AI once for a corrected circuit, which
  /// is tested again. Returns null if the request was stopped meanwhile.
  Future<_Message?> _testAndFix(_Message msg, String prompt, int seq) async {
    final build = msg.build;
    if (_digital || build == null) return msg;

    final log = _log;
    log?.add(const AiProgress.step('testing'));
    if (mounted) setState(() => _status = VoltSimLocalizations.of(context).aiStatusTesting);
    final first = await simCheckCircuit(build.document);
    if (!mounted || seq != _reqSeq) return null;
    msg.simChecked = first.ran;
    msg.simProblems = first.problems;
    if (!first.ran || first.ok) return msg;

    setState(() => _status = VoltSimLocalizations.of(context).aiStatusFixing);
    try {
      final fixed = await VoltSimAiService.ask(
        digital: _digital,
        mixed: _mixed,
        prompt: '(Automatic simulator check) The simulator test-ran your '
            'circuit and found:\n'
            '${first.problems.map((p) => '- $p').join('\n')}\n'
            'Fix these problems and return the complete corrected circuit.',
        sessionId: _sessionId,
        circuitId: widget.circuitId,
        circuit: circuitContext(widget.board, digital: _digital, mixed: _mixed),
        simState: buildSimulationState(widget.board, widget.sim),
        proposedCircuit: msg.reply?.circuit,
        onProgress: log?.add,
      );
      _sessionId = fixed.sessionId ?? _sessionId;
      _remember();
      if (!mounted || seq != _reqSeq) return null;
      final fixedMsg = _assistantMessage(fixed);
      final fixedBuild = fixedMsg.build;
      if (fixedBuild == null) return msg; // keep the first answer + findings

      setState(() => _status = VoltSimLocalizations.of(context).aiStatusTestingFixed);
      final second = await simCheckCircuit(fixedBuild.document);
      if (!mounted || seq != _reqSeq) return null;
      if (second.ran && second.problems.length > first.problems.length) {
        return msg; // the "fix" made it worse: show the original
      }
      return fixedMsg
        ..simChecked = second.ran
        ..simProblems = second.problems
        ..autoFixed = true;
    } on AiAssistantException {
      return msg; // show the first answer with what the test run found
    }
  }

  // --------------------------------------------------------------- feedback

  Future<void> _rate(_Message m, int value) async {
    if (m.rating != null) return;
    String? comment;
    if (value < 0) {
      comment = await _askWhatWentWrong();
      if (!mounted || comment == null) return; // dismissed: nothing sent
    }
    setState(() => m.rating = value);
    unawaited(VoltSimAiService.sendFeedback(
      rating: value,
      reply: m.text,
      prompt: m.prompt,
      sessionId: _sessionId,
      comment: comment,
      circuit: m.reply?.circuit,
      simProblems: m.simProblems,
      model: m.reply?.model,
      digital: _digital,
      mixed: _mixed,
    ));
    _showSnack(value > 0 ? VoltSimLocalizations.of(context).aiThanksGood : VoltSimLocalizations.of(context).aiThanksBad);
  }

  /// Returns the comment ('' when skipped) or null when dismissed.
  Future<String?> _askWhatWentWrong() {
    return showDialog<String>(
      context: context,
      builder: (_) => const _WhatWentWrongDialog(),
    );
  }

  Widget _ratingRow(_Message m) {
    Widget button(int value, IconData off, IconData on, String tip) {
      final selected = m.rating == value;
      return IconButton(
        tooltip: tip,
        visualDensity: VisualDensity.compact,
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
        iconSize: 17,
        onPressed: m.rating == null ? () => _rate(m, value) : null,
        icon: Icon(
          selected ? on : off,
          color: selected ? _phosphor : _dim,
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          button(1, Icons.thumb_up_outlined, Icons.thumb_up, VoltSimLocalizations.of(context).aiGoodAnswer),
          button(-1, Icons.thumb_down_outlined, Icons.thumb_down, VoltSimLocalizations.of(context).aiBadAnswer),
        ],
      ),
    );
  }

  // ----------------------------------------------------------------- apply

  Future<void> _apply(_Message m) async {
    final build = m.build;
    if (build == null || m.state != _ProposalState.proposed) return;
    setState(() => m.state = _ProposalState.applying);
    String? engineMessage;
    try {
      engineMessage = await widget.onApply(build);
    } catch (_) {
      engineMessage = VoltSimLocalizations.of(context).aiLoadError;
    }
    if (!mounted) return;
    setState(() {
      m.state = _ProposalState.applied;
      m.engineMessage = engineMessage;
    });
    _scrollToEnd();
  }

  void _undo(_Message m) {
    widget.onUndo();
    setState(() => m.state = _ProposalState.undone);
  }

  // ------------------------------------------------------------------- UI

  @override
  Widget build(BuildContext context) {
    final inset = MediaQuery.of(context).viewInsets.bottom;
    final content = Column(
          children: [
            _header(context),
            const Divider(height: 1, color: Color(0xFF2E3746)),
            Expanded(
              child: _loadingSession
                  ? const Center(
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: _phosphor,
                      ),
                    )
                  : _messages.isEmpty && !_busy
                  ? _emptyState()
                  : ListView.builder(
                      controller: _scroll,
                      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                      itemCount: _messages.length + (_busy ? 1 : 0),
                      itemBuilder: (_, i) {
                        if (i == _messages.length) return _typing();
                        return _bubble(_messages[i]);
                      },
                    ),
            ),
            _composer(),
          ],
        );
    if (widget.docked) return ColoredBox(color: _panel, child: content);
    return Padding(
      padding: EdgeInsets.only(bottom: inset),
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.88,
        child: content,
      ),
    );
  }

  Widget _header(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
    child: Row(
      children: [
        if (_showMascot) ...[
          Container(
            width: 42,
            height: 42,
            decoration: const BoxDecoration(
              color: Color(0x2246F0A0),
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: VoltMascot(
              size: 36,
              emotion: _busy ? VoltEmotion.thinking : VoltEmotion.happy,
            ),
          ),
          const SizedBox(width: 10),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Volt',
                style: TextStyle(
                  color: _text,
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                ),
              ),
              Text(
                _digital ? VoltSimLocalizations.of(context).aiHeaderDigital : VoltSimLocalizations.of(context).aiHeaderAnalog,
                style: const TextStyle(color: _dim, fontSize: 12),
              ),
            ],
          ),
        ),
        if (VoltSimHost.instance.features.pastChats)
          IconButton(
            tooltip: VoltSimLocalizations.of(context).aiPastChats,
            icon: const Icon(Icons.history_rounded, color: _text),
            onPressed: _busy ? null : _openHistory,
          ),
        IconButton(
          tooltip: VoltSimLocalizations.of(context).aiNewChat,
          icon: const Icon(Icons.add_comment_outlined, color: _text),
          onPressed: _busy || (_sessionId == null && _messages.isEmpty)
              ? null
              : _newChat,
        ),
        IconButton(
          tooltip: VoltSimLocalizations.of(context).commonClose,
          icon: const Icon(Icons.close_rounded, color: _dim),
          onPressed: widget.onClose ?? () => Navigator.of(context).maybePop(),
        ),
      ],
    ),
  );

  Widget _emptyState() {
    final l10n = VoltSimLocalizations.of(context);
    final suggestions = _digital
        ? [
            l10n.aiSuggestExplainDigital,
            l10n.aiSuggestCounter,
            l10n.aiSuggestHalfAdder,
          ]
        : [
            l10n.aiSuggestExplain,
            l10n.aiSuggestWhyNot,
            l10n.aiSuggestLed9v,
            l10n.aiSuggestRcFilter,
          ];
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        if (_showMascot) ...[
          const Center(
            child: VoltMascot(size: 120, emotion: VoltEmotion.excited),
          ),
          const SizedBox(height: 8),
        ],
        Center(
          child: Text(
            l10n.aiHi,
            style: const TextStyle(color: _text, fontSize: 22, fontWeight: FontWeight.w800),
          ),
        ),
        const SizedBox(height: 14),
        Text(
          l10n.aiAskIntro,
          style: const TextStyle(color: _text, fontSize: 16, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 6),
        Text(
          l10n.aiCanSee,
          style: const TextStyle(color: _dim, height: 1.4),
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final s in suggestions)
              ActionChip(
                backgroundColor: _card,
                side: BorderSide.none,
                label: Text(s, style: const TextStyle(color: _text, fontSize: 13)),
                onPressed: () => _send(s),
              ),
            ActionChip(
              backgroundColor: _card,
              side: BorderSide.none,
              avatar: const Icon(Icons.image_outlined, size: 18, color: _phosphor),
              label: Text(
                l10n.aiBuildFromImage,
                style: const TextStyle(color: _text, fontSize: 13),
              ),
              onPressed: _chooseImageSource,
            ),
          ],
        ),
      ],
    );
  }

  Widget _typing() {
    final log = _log;
    return InkWell(
      onTap: log == null ? null : () => showAiProgressDrawer(context, log),
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            if (_showMascot) ...[
              const SizedBox(
                width: 44,
                height: 44,
                child: VoltMascot(size: 44, emotion: VoltEmotion.thinking),
              ),
              const SizedBox(width: 8),
            ],
            Flexible(
              child: ListenableBuilder(
                listenable: log ?? const AlwaysStoppedAnimation<double>(0),
                builder: (context, _) => Text(
                  log?.current ??
                      _status ??
                      VoltSimLocalizations.of(context).aiThinking,
                  style: const TextStyle(color: _dim),
                ),
              ),
            ),
            const SizedBox(width: 4),
            const Icon(Icons.keyboard_arrow_up_rounded, size: 18, color: _dim),
          ],
        ),
      ),
    );
  }

  Widget _bubbleAction(IconData icon, String tip, VoidCallback onTap) =>
      IconButton(
        tooltip: tip,
        onPressed: onTap,
        icon: Icon(icon, size: 16, color: const Color(0xCCFFFFFF)),
        visualDensity: VisualDensity.compact,
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints(minWidth: 32, minHeight: 28),
      );

  Widget _bubble(_Message m) {
    if (m.isNote) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Center(
          child: Text(
            m.text,
            style: const TextStyle(
              color: _dim,
              fontSize: 12,
              fontStyle: FontStyle.italic,
            ),
          ),
        ),
      );
    }
    if (m.isUser) {
      return Align(
        alignment: Alignment.centerRight,
        child: Container(
          margin: const EdgeInsets.only(bottom: 10, left: 48),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: const Color(0xFF2F6F5A),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (m.imageCount > 0)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.image_outlined, size: 16, color: _text),
                      const SizedBox(width: 4),
                      Text(
                        m.imageCount == 1 ? '1 image' : '${m.imageCount} images',
                        style: const TextStyle(color: _text, fontSize: 12),
                      ),
                    ],
                  ),
                ),
              Align(
                alignment: Alignment.centerLeft,
                child: Text(m.text, style: const TextStyle(color: _text)),
              ),
              const SizedBox(height: 2),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _bubbleAction(Icons.copy_rounded, VoltSimLocalizations.of(context).aiCopy, () => _copyMessage(m)),
                  if (!_busy)
                    _bubbleAction(
                      Icons.edit_outlined,
                      VoltSimLocalizations.of(context).aiEdit,
                      () => _editMessage(m),
                    ),
                ],
              ),
            ],
          ),
        ),
      );
    }
    if (m.isError && m.offline) {
      const amber = Color(0xFFFFC857);
      final isLast = identical(m, _messages.last);
      return Container(
        margin: const EdgeInsets.only(bottom: 10, right: 48),
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
        decoration: BoxDecoration(
          color: const Color(0x26FFC857),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0x66FFC857)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.wifi_off_rounded, size: 18, color: amber),
                const SizedBox(width: 8),
                Text(
                  VoltSimLocalizations.of(context).aiNoInternet,
                  style: const TextStyle(color: amber, fontWeight: FontWeight.w700),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(m.text, style: const TextStyle(color: _text)),
            if (isLast && !_busy)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: () {
                    setState(() => _messages.remove(m));
                    if (_controller.text.trim().isNotEmpty ||
                        _images.isNotEmpty) {
                      _send();
                    }
                  },
                  icon: const Icon(Icons.refresh, size: 16, color: amber),
                  label: Text(VoltSimLocalizations.of(context).commonTryAgain, style: const TextStyle(color: amber)),
                ),
              ),
          ],
        ),
      );
    }
    if (m.isError) {
      return Container(
        margin: const EdgeInsets.only(bottom: 10, right: 48),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: const Color(0x33FF6B6B),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(Icons.error_outline, size: 18, color: _danger),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(m.text, style: const TextStyle(color: _text)),
                  if (m.limitReached && VoltSimHost.instance.onUpgrade != null)
                    TextButton(
                      onPressed: () =>
                          VoltSimHost.instance.onUpgrade!(context),
                      child: const Text('See Volt Plus'),
                    ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    final lastReply = _messages.lastIndexWhere((x) => !x.isUser && !x.isError);
    final latest = lastReply >= 0 && identical(_messages[lastReply], m);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_showMascot) ...[
        SizedBox(
          width: 34,
          height: 34,
          child: latest
              ? TweenAnimationBuilder<double>(
                  // Fresh reply: the mascot "speaks" with a short bounce.
                  key: ObjectKey(m),
                  tween: Tween<double>(begin: 0, end: 1),
                  duration: const Duration(milliseconds: 1200),
                  builder: (context, v, child) => Transform.translate(
                    offset: Offset(0, -5 * math.sin(v * math.pi * 3) * (1 - v)),
                    child: child,
                  ),
                  child: const VoltMascot(
                    size: 34,
                    emotion: VoltEmotion.excited,
                  ),
                )
              : const VoltMascot(size: 34, emotion: VoltEmotion.happy),
        ),
        const SizedBox(width: 6),
        ],
        Flexible(
      child: Container(
        margin: const EdgeInsets.only(bottom: 12, right: 12),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: _card,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (m.progress != null)
              InkWell(
                onTap: () => showAiProgressDrawer(context, m.progress!),
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    '$aiProgressTitle  ›',
                    style: const TextStyle(color: _dim, fontSize: 12),
                  ),
                ),
              ),
            SelectableText(m.text, style: const TextStyle(color: _text, height: 1.4)),
            if (m.buildError != null) ...[
              const SizedBox(height: 10),
              _note(
                Icons.block_rounded,
                _danger,
                VoltSimLocalizations.of(context).aiBuildError('${m.buildError}'),
              ),
            ],
            if (m.build != null) _proposal(m),
            _ratingRow(m),
          ],
        ),
      ),
        ),
      ],
    );
  }

  Widget _note(IconData icon, Color color, String text) => Padding(
    padding: const EdgeInsets.only(top: 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 16, color: color),
        const SizedBox(width: 6),
        Expanded(
          child: Text(text, style: const TextStyle(color: _text, fontSize: 13)),
        ),
      ],
    ),
  );

  Widget _proposal(_Message m) {
    final build = m.build!;
    final reply = m.reply!;
    final diff = build.diff;
    final warnings = <String>{...reply.warnings, ...build.warnings};

    final lines = <String>[
      if (diff.added.isNotEmpty) VoltSimLocalizations.of(context).aiDiffAdd(diff.added.join(', ')),
      if (diff.removed.isNotEmpty) VoltSimLocalizations.of(context).aiDiffRemove(diff.removed.join(', ')),
      for (final c in diff.changed.take(8)) c,
      if (diff.changed.length > 8) VoltSimLocalizations.of(context).aiDiffMore(diff.changed.length - 8),
      if (diff.wiresBefore != diff.wiresAfter)
        VoltSimLocalizations.of(context).aiDiffWires(diff.wiresBefore, diff.wiresAfter),
    ];

    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: _panel,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFF2E3746)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            reply.action == AiAction.replaceCircuit
                ? VoltSimLocalizations.of(context).aiProposedCircuit(
                    build.document.components.length,
                    build.document.wires.length,
                  )
                : VoltSimLocalizations.of(context).aiProposedChanges,
            style: const TextStyle(color: _phosphor, fontWeight: FontWeight.w700),
          ),
          if (reply.action == AiAction.replaceCircuit &&
              diff.removed.isNotEmpty) ...[
            _note(
              Icons.info_outline,
              _warn,
              VoltSimLocalizations.of(context).aiReplacesCanvas,
            ),
          ],
          if (m.simChecked && m.simProblems.isEmpty)
            _note(
              Icons.check_circle_outline,
              _phosphor,
              m.autoFixed
                  ? VoltSimLocalizations.of(context).aiTestRanFixed
                  : VoltSimLocalizations.of(context).aiTestRanClean,
            ),
          if (m.simProblems.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              VoltSimLocalizations.of(context).aiSimFound,
              style: const TextStyle(color: _danger, fontWeight: FontWeight.w700, fontSize: 12),
            ),
            for (final p in m.simProblems) _note(Icons.error_outline, _danger, p),
          ],
          const SizedBox(height: 6),
          for (final l in lines)
            Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: Text('• $l', style: const TextStyle(color: _text, fontSize: 13)),
            ),
          if (reply.assumptions.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              VoltSimLocalizations.of(context).aiAssumptions,
              style: const TextStyle(color: _dim, fontWeight: FontWeight.w700, fontSize: 12),
            ),
            for (final a in reply.assumptions) _note(Icons.help_outline, _dim, a),
          ],
          if (warnings.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              VoltSimLocalizations.of(context).aiDoubleCheck,
              style: const TextStyle(color: _warn, fontWeight: FontWeight.w700, fontSize: 12),
            ),
            for (final w in warnings) _note(Icons.warning_amber_rounded, _warn, w),
          ],
          const SizedBox(height: 10),
          _proposalActions(m),
          if (m.state == _ProposalState.applied && m.engineMessage != null)
            _note(
              Icons.error_outline,
              _danger,
              VoltSimLocalizations.of(context).aiEngineProblem('${m.engineMessage}'),
            ),
        ],
      ),
    );
  }

  Widget _proposalActions(_Message m) {
    switch (m.state) {
      case _ProposalState.proposed:
        return Row(
          children: [
            FilledButton.icon(
              onPressed: () => _apply(m),
              icon: const Icon(Icons.check_rounded, size: 18),
              label: Text(VoltSimLocalizations.of(context).aiApply),
            ),
            const SizedBox(width: 8),
            TextButton(
              onPressed: () => setState(() => m.state = _ProposalState.dismissed),
              child: Text(VoltSimLocalizations.of(context).aiDismiss),
            ),
          ],
        );
      case _ProposalState.applying:
        return Row(
          children: [
            const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2, color: _phosphor),
            ),
            const SizedBox(width: 8),
            Text(VoltSimLocalizations.of(context).aiBuilding, style: const TextStyle(color: _dim)),
          ],
        );
      case _ProposalState.applied:
        return Row(
          children: [
            const Icon(Icons.check_circle, size: 18, color: _phosphor),
            const SizedBox(width: 6),
            Text(VoltSimLocalizations.of(context).aiApplied, style: const TextStyle(color: _phosphor)),
            const Spacer(),
            TextButton.icon(
              onPressed: () => _undo(m),
              icon: const Icon(Icons.undo_rounded, size: 18),
              label: Text(VoltSimLocalizations.of(context).aiUndo),
            ),
          ],
        );
      case _ProposalState.undone:
        return Text(VoltSimLocalizations.of(context).aiUndone, style: const TextStyle(color: _dim));
      case _ProposalState.dismissed:
        return Text(VoltSimLocalizations.of(context).aiDismissed, style: const TextStyle(color: _dim));
    }
  }

  // ------------------------------------------------------------- composer

  static const _bar = Color(0xFF1F2227);
  static const _circle = Color(0xFF2B2E34);

  /// Words that are still being heard (not yet saved into the text box).
  static const _draftText = Color(0xFF858B95);

  /// 44 px round button. [light] is the white "send" / "stop" style.
  Widget _roundButton({
    required IconData icon,
    required VoidCallback? onPressed,
    required String tooltip,
    bool light = false,
  }) {
    final enabled = onPressed != null;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: light && enabled ? Colors.white : _circle,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onPressed,
          child: SizedBox(
            width: 44,
            height: 44,
            child: Icon(
              icon,
              size: 22,
              color: !enabled
                  ? const Color(0xFF666C76)
                  : (light ? Colors.black : Colors.white),
            ),
          ),
        ),
      ),
    );
  }

  Widget _composer() {
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        final hasText = _controller.text.trim().isNotEmpty;
        final canSend =
            !_busy && !_compressing && (hasText || _images.isNotEmpty);
        return Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
          child: Container(
            decoration: BoxDecoration(
              color: _bar,
              borderRadius: BorderRadius.circular(_listening ? 30 : 36),
              border: Border.all(color: const Color(0xFF2F333A)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_images.isNotEmpty || _compressing) _attachments(),
                _listening
                    ? _listeningBody(hasText, canSend)
                    : _typingBody(hasText, canSend),
              ],
            ),
          ),
        );
      },
    );
  }

  /// Picked pictures (and the "build it" switch) inside the card.
  Widget _attachments() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 0),
      child: Row(
        children: [
          for (var i = 0; i < _images.length; i++)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Image.memory(
                      _images[i],
                      width: 56,
                      height: 56,
                      fit: BoxFit.cover,
                    ),
                  ),
                  Positioned(
                    right: -6,
                    top: -6,
                    child: GestureDetector(
                      onTap: () => setState(() => _images.removeAt(i)),
                      child: const CircleAvatar(
                        radius: 10,
                        backgroundColor: Color(0xFF3A4658),
                        child: Icon(Icons.close, size: 12, color: _text),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (_compressing)
            const SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          const Spacer(),
          if (_images.isNotEmpty)
            FilterChip(
              selected: _buildFromImage,
              showCheckmark: false,
              backgroundColor: _circle,
              selectedColor: const Color(0xFF2F6F5A),
              side: BorderSide.none,
              label: Text(
                VoltSimLocalizations.of(context).aiBuildItInVoltSim,
                style: const TextStyle(color: _text, fontSize: 12),
              ),
              onSelected: (v) => setState(() => _buildFromImage = v),
            ),
        ],
      ),
    );
  }

  /// Idle / typing: [+]  text  mic  [send].  While the assistant is working
  /// the send button becomes a white [stop] button.
  Widget _typingBody(bool hasText, bool canSend) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Padding(
          padding: const EdgeInsets.all(6),
          child: _roundButton(
            icon: Icons.add_rounded,
            tooltip: VoltSimLocalizations.of(context).aiAddImage,
            onPressed: (_busy || _images.length >= VoltSimAiService.maxImages)
                ? null
                : _chooseImageSource,
          ),
        ),
        Expanded(
          child: TextField(
            controller: _controller,
            minLines: 1,
            maxLines: 5,
            maxLength: 2000,
            enabled: !_busy,
            style: const TextStyle(color: _text, fontSize: 16),
            textInputAction: TextInputAction.send,
            onSubmitted: (_) => _send(),
            decoration: InputDecoration(
              hintText: VoltSimLocalizations.of(context).aiAskHint,
              hintStyle: const TextStyle(color: _dim, fontSize: 16),
              counterText: '',
              filled: false,
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              disabledBorder: InputBorder.none,
              contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 15),
            ),
          ),
        ),
        if (voiceInputSupported)
        Padding(
          padding: EdgeInsets.only(bottom: 6, right: (canSend || _busy) ? 0 : 8),
          child: IconButton(
            tooltip: VoltSimLocalizations.of(context).aiSpeak,
            iconSize: 26,
            icon: Icon(
              Icons.mic_none_rounded,
              color: _busy ? const Color(0xFF666C76) : Colors.white,
            ),
            onPressed: _busy ? null : _startMic,
          ),
        ),
        if (_busy)
          Padding(
            padding: const EdgeInsets.fromLTRB(0, 6, 6, 6),
            child: _roundButton(
              icon: Icons.stop_rounded,
              tooltip: VoltSimLocalizations.of(context).aiStop,
              light: true,
              onPressed: _stopGenerating,
            ),
          )
        else if (canSend)
          Padding(
            padding: const EdgeInsets.fromLTRB(0, 6, 6, 6),
            child: _roundButton(
              icon: Icons.arrow_upward_rounded,
              tooltip: VoltSimLocalizations.of(context).aiSend,
              light: true,
              onPressed: () => _send(),
            ),
          ),
      ],
    );
  }

  /// Recording: live words (dim) on top; [x]  waveform  [stop]  [send] below.
  Widget _listeningBody(bool hasText, bool canSend) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 6, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(right: 10),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44, maxHeight: 112),
              child: SingleChildScrollView(
                reverse: true,
                child: Text(
                  hasText ? _controller.text : VoltSimLocalizations.of(context).aiListening,
                  style: TextStyle(
                    color: hasText ? _draftText : const Color(0xFF626872),
                    fontSize: 16,
                    height: 1.35,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              _roundButton(
                icon: Icons.close_rounded,
                tooltip: VoltSimLocalizations.of(context).commonCancel,
                onPressed: _cancelMic,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: SizedBox(
                  height: 44,
                  child: CustomPaint(painter: _WavePainter(_waves)),
                ),
              ),
              const SizedBox(width: 10),
              Text(
                _micClock,
                style: const TextStyle(
                  color: Color(0xFF9AA3B2),
                  fontSize: 13,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(width: 10),
              _roundButton(
                icon: Icons.check_rounded,
                tooltip: VoltSimLocalizations.of(context).commonDone,
                onPressed: _stopMic,
              ),
              const SizedBox(width: 8),
              _roundButton(
                icon: Icons.arrow_upward_rounded,
                tooltip: VoltSimLocalizations.of(context).aiSend,
                light: true,
                onPressed: canSend && hasText ? () => _send() : null,
              ),
            ],
          ),
        ],
      ),
    );
  }

}


/// Lists saved chat threads; tapping one returns its id, the bin deletes it.
class _HistorySheet extends StatefulWidget {
  const _HistorySheet({required this.currentId, required this.onDeletedCurrent});

  final String? currentId;
  final VoidCallback onDeletedCurrent;

  @override
  State<_HistorySheet> createState() => _HistorySheetState();
}

class _HistorySheetState extends State<_HistorySheet> {
  static const _text = Color(0xFFE7ECF2);
  static const _dim = Color(0xFF7C8798);
  static const _phosphor = Color(0xFF46F0A0);
  static const _danger = Color(0xFFFF6B6B);

  List<AiChatSession>? _sessions;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final list = await VoltSimAiService.listSessions();
      if (mounted) setState(() => _sessions = list);
    } on AiAssistantException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _delete(AiChatSession s) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(VoltSimLocalizations.of(ctx).aiDeleteChatTitle),
        content: Text(VoltSimLocalizations.of(ctx).aiDeleteChatBody(s.title)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(VoltSimLocalizations.of(ctx).commonCancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(VoltSimLocalizations.of(ctx).commonDelete, style: const TextStyle(color: _danger)),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await VoltSimAiService.deleteSession(s.id);
      if (!mounted) return;
      setState(() => _sessions?.removeWhere((x) => x.id == s.id));
      if (s.id == widget.currentId) widget.onDeletedCurrent();
    } on AiAssistantException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  static String _ago(VoltSimLocalizations l10n, DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 1) return l10n.aiAgoNow;
    if (d.inMinutes < 60) return l10n.aiAgoMin(d.inMinutes);
    if (d.inHours < 24) return l10n.aiAgoHours(d.inHours);
    if (d.inDays < 7) return l10n.aiAgoDays(d.inDays);
    return DateFormat.yMd(l10n.localeName).format(t);
  }

  @override
  Widget build(BuildContext context) {
    final sessions = _sessions;
    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.7,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 8, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    VoltSimLocalizations.of(context).aiPastChats,
                    style: const TextStyle(
                      color: _text,
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: VoltSimLocalizations.of(context).commonClose,
                  icon: const Icon(Icons.close_rounded, color: _dim),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: Color(0xFF2E3746)),
          Expanded(
            child: _error != null
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_error!, style: const TextStyle(color: _dim)),
                        TextButton(onPressed: _load, child: Text(VoltSimLocalizations.of(context).commonRetry)),
                      ],
                    ),
                  )
                : sessions == null
                ? const Center(
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: _phosphor,
                    ),
                  )
                : sessions.isEmpty
                ? Center(
                    child: Text(
                      VoltSimLocalizations.of(context).aiNoSavedChats,
                      style: const TextStyle(color: _dim),
                    ),
                  )
                : ListView.builder(
                    itemCount: sessions.length,
                    itemBuilder: (_, i) {
                      final s = sessions[i];
                      final current = s.id == widget.currentId;
                      return ListTile(
                        selected: current,
                        selectedTileColor: const Color(0x2246F0A0),
                        leading: Icon(
                          s.circuitId != null
                              ? Icons.memory_rounded
                              : Icons.chat_bubble_outline_rounded,
                          color: current ? _phosphor : _dim,
                        ),
                        title: Text(
                          s.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: _text,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        subtitle: Text(
                          _ago(VoltSimLocalizations.of(context), s.updatedAt),
                          style: const TextStyle(color: _dim, fontSize: 12),
                        ),
                        trailing: IconButton(
                          tooltip: VoltSimLocalizations.of(context).aiDeleteChatTooltip,
                          icon: const Icon(
                            Icons.delete_outline_rounded,
                            color: _dim,
                          ),
                          onPressed: () => _delete(s),
                        ),
                        onTap: () => Navigator.pop(context, s.id),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

/// Rolling bar waveform of the microphone level, newest bar on the right.
class _WavePainter extends CustomPainter {
  _WavePainter(this.levels);
  final List<double> levels;

  @override
  void paint(Canvas canvas, Size size) {
    const barW = 3.0;
    const gap = 3.5;
    final count = (size.width / (barW + gap)).floor();
    if (count <= 0) return;
    final paint = Paint()..style = PaintingStyle.fill;
    final cy = size.height / 2;
    for (var i = 0; i < count; i++) {
      // i = 0 is the oldest visible bar (left), count - 1 the newest.
      final src = levels.length - count + i;
      final amp = src >= 0 && src < levels.length ? levels[src] : 0.0;
      final h = 4 + amp * (size.height - 4);
      final x = i * (barW + gap);
      paint.color = Colors.white.withValues(alpha: 0.28 + 0.72 * (i / count));
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset(x + barW / 2, cy), width: barW, height: h),
          const Radius.circular(2),
        ),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_WavePainter old) => true;
}


/// Owns its own text controller, so it is disposed only after the dialog's
/// closing animation has finished (disposing it earlier caused a red screen).
class _WhatWentWrongDialog extends StatefulWidget {
  const _WhatWentWrongDialog();

  @override
  State<_WhatWentWrongDialog> createState() => _WhatWentWrongDialogState();
}

class _WhatWentWrongDialogState extends State<_WhatWentWrongDialog> {
  static const _card = Color(0xFF232A35);
  static const _text = Color(0xFFE7ECF2);
  static const _dim = Color(0xFF7C8798);
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: _card,
      title: const Text('What went wrong?', style: TextStyle(color: _text)),
      content: TextField(
        controller: _controller,
        autofocus: true,
        maxLines: 3,
        maxLength: 500,
        style: const TextStyle(color: _text),
        decoration: const InputDecoration(
          hintText: 'Optional: e.g. "the LED is backwards"',
          hintStyle: TextStyle(color: _dim),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, ''),
          child: const Text('Skip'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _controller.text),
          child: const Text('Send'),
        ),
      ],
    );
  }
}
