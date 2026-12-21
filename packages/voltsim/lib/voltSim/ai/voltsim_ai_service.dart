import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../host/voltsim_host.dart';
import '../../l10n/voltsim_localizations.dart';
import 'ai_catalogue.dart';
import 'ai_circuit_builder.dart';
import 'ai_progress.dart';

/// One chat message sent to / received from the assistant.
class AiChatTurn {
  const AiChatTurn(this.role, this.text);

  /// 'user' or 'assistant'.
  final String role;
  final String text;

  Map<String, String> toJson() => {'role': role, 'text': text};
}

/// A parsed reply from the `voltsim-assistant` Edge Function.
class AiAssistantReply {
  const AiAssistantReply({
    required this.reply,
    this.description = '',
    required this.action,
    required this.circuit,
    required this.warnings,
    required this.assumptions,
    required this.validationErrors,
    this.sessionId,
    this.model,
  });

  final String reply;

  /// Short text the app puts on the canvas beside a built circuit.
  final String description;

  /// Which Gemini model answered (for feedback records).
  final String? model;

  /// The chat thread this exchange was saved to (null if saving failed).
  final String? sessionId;
  final AiAction action;

  /// VoltSim circuit JSON (already validated server-side; the app validates
  /// it again with the real loader before use). Null when action == none.
  final Map<String, dynamic>? circuit;
  final List<String> warnings;
  final List<String> assumptions;
  final List<String> validationErrors;

  factory AiAssistantReply.fromJson(Map<String, dynamic> m) {
    List<String> strings(dynamic v) => [
      if (v is List)
        for (final e in v)
          if (e is String && e.trim().isNotEmpty) e,
    ];
    final action = aiActionFromString(m['action'] as String?);
    final circuit = m['circuit'];
    return AiAssistantReply(
      reply: (m['reply'] as String?) ?? '',
      description: ((m['description'] as String?) ?? '').trim(),
      action: circuit is Map ? action : AiAction.none,
      circuit: circuit is Map ? Map<String, dynamic>.from(circuit) : null,
      warnings: strings(m['warnings']),
      assumptions: strings(m['assumptions']),
      validationErrors: strings(m['validation_errors']),
      sessionId: m['session_id'] as String?,
      model: m['model'] as String?,
    );
  }
}

/// One saved chat thread (row of `voltsim_chat_sessions`).
class AiChatSession {
  const AiChatSession({
    required this.id,
    required this.title,
    required this.updatedAt,
    this.circuitId,
  });

  final String id;
  final String title;
  final DateTime updatedAt;
  final String? circuitId;

  factory AiChatSession.fromMap(Map<String, dynamic> m) => AiChatSession(
    id: m['id'] as String,
    title: (m['title'] as String?)?.trim().isNotEmpty == true
        ? m['title'] as String
        : 'New chat',
    updatedAt:
        DateTime.tryParse((m['updated_at'] as String?) ?? '')?.toLocal() ??
        DateTime.now(),
    circuitId: m['circuit_id'] as String?,
  );
}

/// One saved message (row of `voltsim_chat_messages`).
class AiStoredMessage {
  const AiStoredMessage({
    required this.isUser,
    required this.content,
    this.toolActions,
  });

  final bool isUser;
  final String content;

  /// Model rows: {action, circuit, warnings, assumptions}.
  /// User rows: {images, intent} when pictures were attached.
  final Map<String, dynamic>? toolActions;

  int get imageCount {
    final n = toolActions?['images'];
    return n is num ? n.toInt() : 0;
  }

  /// The assistant's reply rebuilt from what was saved.
  AiAssistantReply toReply(String sessionId) {
    final ta = toolActions;
    List<String> strings(dynamic v) => [
      if (v is List)
        for (final e in v)
          if (e is String && e.trim().isNotEmpty) e,
    ];
    final circuit = ta?['circuit'];
    return AiAssistantReply(
      reply: content,
      description: ((ta?['description'] as String?) ?? '').trim(),
      action: circuit is Map
          ? aiActionFromString(ta?['action'] as String?)
          : AiAction.none,
      circuit: circuit is Map ? Map<String, dynamic>.from(circuit) : null,
      warnings: strings(ta?['warnings']),
      assumptions: strings(ta?['assumptions']),
      validationErrors: const [],
      sessionId: sessionId,
    );
  }
}

/// A failure that is safe to show to the user.
class AiAssistantException implements Exception {
  const AiAssistantException(
    this._message, {
    this.retryAfterSeconds,
    this.code,
    this.offline = false,
  });

  /// The request never reached the server: no internet connection.
  const AiAssistantException.offline()
    : _message = kOfflineMessage,
      retryAfterSeconds = null,
      code = 'offline',
      offline = true;

  static const kOfflineMessage =
      "You're offline. VoltSim AI needs an internet connection: check your "
      'Wi-Fi or mobile data, then try again.';

  final String _message;

  /// The offline message follows the app language (no BuildContext needed).
  String get message => offline
      ? lookupVoltSimLocalizations(VoltSimHost.instance.locale()).aiOfflineError
      : _message;
  final int? retryAfterSeconds;

  /// True when the device could not reach the internet at all.
  final bool offline;

  /// Machine-readable error code from the function, e.g. 'session_not_found'.
  final String? code;

  @override
  String toString() => message;
}

/// True when [error] means the device could not reach the server at all
/// (no internet, DNS failure, connection dropped), as opposed to the server
/// or the AI answering with a problem. Works on every platform (no dart:io).
bool looksOffline(Object error) {
  final s = error.toString().toLowerCase();
  const signs = [
    'socketexception',
    'clientexception',
    'handshakeexception',
    'failed host lookup',
    'no address associated',
    'network is unreachable',
    'network unreachable',
    'connection refused',
    'connection reset',
    'connection closed',
    'connection failed',
    'connection abort',
    'connection timed out',
    'xmlhttprequest error',
    'failed to fetch',
    'networkerror',
    'network error',
    'authretryablefetchexception',
    'errno = 7,',
    'errno = 101',
    'errno = 113',
    'internet connection appears to be offline',
  ];
  return signs.any(s.contains);
}

/// Talks to the Supabase Edge Function `voltsim-assistant`. The Gemini API
/// key lives only in the function's secrets; nothing secret is in the app.
class VoltSimAiService {
  const VoltSimAiService._();

  static const _function = 'voltsim-assistant';
  static const int maxImages = 3;

  /// Asks the assistant.
  ///
  /// [prompt] is only the NEW user message: earlier turns live in the
  /// database and the function replays them itself. Pass [sessionId] to
  /// continue a saved thread, or null to start one (the reply carries the new
  /// id). [circuitId] optionally links a new thread to a saved circuit.
  ///
  /// [circuit] / [simState] describe what is on the canvas right now.
  /// [images] are already-compressed JPEG/PNG/WebP bytes. With
  /// [imageToCircuit] the model is told to convert the image into a circuit.
  static Future<AiAssistantReply> ask({
    required bool digital,
    bool mixed = false,
    required String prompt,
    String? sessionId,
    String? circuitId,
    Map<String, dynamic>? circuit,
    Map<String, dynamic>? simState,
    List<Uint8List> images = const [],
    bool imageToCircuit = false,
    Map<String, dynamic>? proposedCircuit,
    void Function(AiProgress event)? onProgress,
  }) async {
    final blocked = VoltSimHost.instance.aiBlockedReason?.call();
    if (blocked != null) {
      throw AiAssistantException(blocked);
    }
    if (VoltSimHost.instance.client.auth.currentUser == null) {
      throw AiAssistantException(
        lookupVoltSimLocalizations(VoltSimHost.instance.locale()).aiSignInRequired,
      );
    }

    final body = <String, dynamic>{
      'simulator': mixed ? 'mixed' : (digital ? 'digital' : 'analog'),
      // The server validates this against its own allow-list.
      'language': VoltSimHost.instance.languageCode,
      'intent': proposedCircuit != null
          ? 'sim_repair'
          : (imageToCircuit ? 'image_to_circuit' : 'auto'),
      if (proposedCircuit != null) 'proposed_circuit': proposedCircuit,
      'messages': [AiChatTurn('user', prompt).toJson()],
      if (sessionId != null) 'session_id': sessionId,
      if (circuitId != null) 'circuit_id': circuitId,
      'catalogue': buildAssistantCatalogue(digital: digital, mixed: mixed),
      'circuit': circuit,
      'sim_state': simState,
      'images': [
        for (final bytes in images.take(maxImages))
          {'data_base64': base64Encode(bytes)},
      ],
    };

    // Free tier => the occasional "busy" 429. The function already retries
    // Gemini itself; here we wait out short hints once, then tell the user.
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final res = await VoltSimHost.instance.client.functions
            .invoke(
              _function,
              body: body,
              headers: const {'Accept': 'text/event-stream'},
            )
            .timeout(const Duration(seconds: 115)); // server budget is 100 s
        // A function that has not been redeployed still answers with JSON.
        final data = res.data is Stream<List<int>>
            ? await _readProgress(res.data as Stream<List<int>>, onProgress)
            : res.data;
        if (data is! Map) {
          throw const AiAssistantException(
            'The assistant sent an unreadable answer. Please try again.',
          );
        }
        return AiAssistantReply.fromJson(Map<String, dynamic>.from(data));
      } on FunctionException catch (e) {
        if (looksOffline(e) || looksOffline(e.details ?? '')) {
          throw const AiAssistantException.offline();
        }
        final d = e.details;
        final map = d is Map ? d : const {};
        final message = (map['error'] ?? map['message']) as String?;
        final retry = (map['retry_after'] as num?)?.toInt();
        final code = map['code'] as String?;

        final transient = e.status == 429 && code == 'ai_busy';
        if (transient && attempt == 0 && retry != null && retry <= 10) {
          await Future<void>.delayed(Duration(seconds: retry + 1));
          continue;
        }
        throw AiAssistantException(
          message ?? _fallbackMessage(e.status),
          retryAfterSeconds: retry,
          code: code,
        );
      } on TimeoutException {
        throw const AiAssistantException(
          'No answer from the server. Your connection may be slow or '
          'unstable, or the AI is overloaded. Please try again.',
          code: 'timeout',
        );
      } on AiAssistantException {
        rethrow;
      } catch (e) {
        if (looksOffline(e)) throw const AiAssistantException.offline();
        throw const AiAssistantException(
          'Something went wrong. Please try again.',
        );
      }
    }
    throw const AiAssistantException('The AI is busy. Please try again soon.');
  }

  /// Reads the event stream to the end and returns the final answer. The
  /// server pings every 10 s, so a long silence means the link is dead.
  static Future<dynamic> _readProgress(
    Stream<List<int>> bytes,
    void Function(AiProgress event)? onProgress,
  ) async {
    final lines = bytes
        .cast<List<int>>()
        .timeout(const Duration(seconds: 45))
        .transform(utf8.decoder)
        .transform(const LineSplitter());
    await for (final line in lines) {
      if (!line.startsWith('data:')) continue;
      final event = jsonDecode(line.substring(5).trim());
      if (event is! Map) continue;
      switch (event['type']) {
        case 'done':
          final status = (event['status'] as num?)?.toInt() ?? 500;
          if (status == 200) return event['body'];
          throw FunctionException(status: status, details: event['body']);
        case 'step':
          onProgress?.call(AiProgress.step(
            '${event['step']}',
            detail: event['detail'] as String?,
          ));
        case 'thought':
          onProgress?.call(AiProgress.thought('${event['text']}'));
      }
    }
    throw const AiAssistantException(
      'The connection dropped before the answer arrived. Please try again.',
      code: 'timeout',
    );
  }

  // ------------------------------------------------------------ feedback

  /// Records a thumbs up (1) or down (-1) on an answer. Best effort: a
  /// failure is silent (the user already saw their tap register).
  static Future<void> sendFeedback({
    required int rating,
    required String reply,
    String? prompt,
    String? sessionId,
    String? comment,
    Map<String, dynamic>? circuit,
    List<String> simProblems = const [],
    String? model,
    required bool digital,
    bool mixed = false,
  }) async {
    final uid = VoltSimHost.instance.client.auth.currentUser?.id;
    if (uid == null || VoltSimHost.instance.aiBlockedReason?.call() != null) return;
    try {
      await VoltSimHost.instance.client.from('voltsim_ai_feedback').insert({
        'user_id': uid,
        'session_id': sessionId,
        'rating': rating,
        'prompt': prompt == null ? null : _clip(prompt, 4000),
        'reply': _clip(reply, 8000),
        'comment': comment == null || comment.trim().isEmpty
            ? null
            : _clip(comment.trim(), 1000),
        'circuit': circuit,
        'sim_problems': simProblems,
        'model': model,
        'simulator': mixed ? 'mixed' : (digital ? 'digital' : 'analog'),
      });
    } catch (_) {}
  }

  static String _clip(String s, int n) => s.length > n ? s.substring(0, n) : s;

  // ------------------------------------------------------- saved chats
  //
  // Reads and deletes go straight to Postgres under RLS (a user only ever
  // sees their own rows). Writes happen in the Edge Function.

  /// Saved threads, most recently used first.
  static Future<List<AiChatSession>> listSessions({int limit = 50}) async {
    if (VoltSimHost.instance.client.auth.currentUser == null) return const [];
    try {
      final rows = await VoltSimHost.instance.client
          .from('voltsim_chat_sessions')
          .select('id, title, circuit_id, updated_at')
          .order('updated_at', ascending: false)
          .limit(limit);
      return [
        for (final r in rows) AiChatSession.fromMap(Map<String, dynamic>.from(r)),
      ];
    } catch (e) {
      if (looksOffline(e)) throw const AiAssistantException.offline();
      throw const AiAssistantException("Couldn't load your chats. Try again.");
    }
  }

  /// All messages of a thread, oldest first.
  static Future<List<AiStoredMessage>> loadMessages(String sessionId) async {
    try {
      final rows = await VoltSimHost.instance.client
          .from('voltsim_chat_messages')
          .select('role, content, tool_actions')
          .eq('session_id', sessionId)
          .order('created_at', ascending: true)
          .limit(500);
      return [
        for (final r in rows)
          AiStoredMessage(
            isUser: r['role'] == 'user',
            content: (r['content'] as String?) ?? '',
            toolActions: r['tool_actions'] is Map
                ? Map<String, dynamic>.from(r['tool_actions'] as Map)
                : null,
          ),
      ];
    } catch (e) {
      if (looksOffline(e)) throw const AiAssistantException.offline();
      throw const AiAssistantException("Couldn't open that chat. Try again.");
    }
  }

  /// Removes a thread's messages from the user message [prompt] onward (that
  /// message, its answer and anything after). Used when the user stops a
  /// request, or edits an earlier message and re-sends it.
  ///
  /// [occurrence] picks which of several identical user messages (0 = the
  /// first); null means the newest. If nothing is left in the thread and
  /// [dropEmptySession] is set, the thread itself is deleted.
  /// Returns true when the whole thread was deleted. Best effort: failures
  /// are swallowed, since the chat on screen is already correct.
  static Future<bool> deleteFromMessage(
    String sessionId,
    String prompt, {
    int? occurrence,
    bool dropEmptySession = true,
  }) async {
    try {
      final rows = await VoltSimHost.instance.client
          .from('voltsim_chat_messages')
          .select('content, created_at')
          .eq('session_id', sessionId)
          .eq('role', 'user')
          .order('created_at', ascending: true)
          .limit(500);
      final want = prompt.trim();
      final matches = [
        for (final r in rows)
          if (((r['content'] as String?) ?? '').trim() == want)
            r['created_at'] as String,
      ];
      if (matches.isEmpty) return false;
      final i = occurrence == null
          ? matches.length - 1
          : occurrence.clamp(0, matches.length - 1).toInt();
      await VoltSimHost.instance.client
          .from('voltsim_chat_messages')
          .delete()
          .eq('session_id', sessionId)
          .gte('created_at', matches[i]);
      if (!dropEmptySession) return false;
      final left = await VoltSimHost.instance.client
          .from('voltsim_chat_messages')
          .select('id')
          .eq('session_id', sessionId)
          .limit(1);
      if (left.isNotEmpty) return false;
      await VoltSimHost.instance.client.from('voltsim_chat_sessions').delete().eq('id', sessionId);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Deletes a thread and (by cascade) its messages.
  static Future<void> deleteSession(String sessionId) async {
    try {
      await VoltSimHost.instance.client
          .from('voltsim_chat_sessions')
          .delete()
          .eq('id', sessionId);
    } catch (e) {
      if (looksOffline(e)) throw const AiAssistantException.offline();
      throw const AiAssistantException("Couldn't delete that chat. Try again.");
    }
  }

  static String _fallbackMessage(int status) => switch (status) {
    401 => 'Please sign in again.',
    429 => 'The AI is busy right now. Please try again in a moment.',
    503 => "The AI assistant isn't available yet.",
    _ => 'The AI had a problem. Please try again.',
  };
}
