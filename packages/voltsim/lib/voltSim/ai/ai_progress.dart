import 'package:flutter/foundation.dart' show ChangeNotifier;
import 'package:material_ui/material_ui.dart';

import '../../host/platform.dart';
import '../../host/voltsim_host.dart';

/// One piece of news about a request that is still running.
class AiProgress {
  const AiProgress.step(this.step, {this.detail}) : thought = null;
  const AiProgress.thought(String this.thought)
      : step = null,
        detail = null;

  final String? step;
  final String? detail;
  final String? thought;
}

class AiProgressEntry {
  AiProgressEntry(this.step, [this.detail]);

  final String step;
  String? detail;

  /// The model's thinking summary during this step.
  final StringBuffer thought = StringBuffer();
}

/// Everything that happened while one answer was being made.
class AiProgressLog extends ChangeNotifier {
  final List<AiProgressEntry> entries = [];
  bool done = false;
  bool _closed = false;

  void add(AiProgress event) {
    if (_closed) return;
    final step = event.step;
    if (step != null) {
      if (entries.isEmpty || entries.last.step != step) {
        entries.add(AiProgressEntry(step, event.detail));
      } else {
        entries.last.detail = event.detail ?? entries.last.detail;
      }
    } else if (event.thought != null) {
      if (entries.isEmpty) entries.add(AiProgressEntry('thinking'));
      entries.last.thought.write(event.thought);
    }
    done = false;
    notifyListeners();
  }

  void finish() {
    done = true;
    notifyListeners();
  }

  @override
  void dispose() {
    _closed = true;
    super.dispose();
  }

  String? get current => entries.isEmpty ? null : aiStepLabel(entries.last.step);
}

const _labels = <String, Map<String, String>>{
  'en': {
    'title': 'Progress',
    'thinking': 'Thinking it through',
    'writing': 'Writing the answer',
    'checking': 'Checking the circuit',
    'fixing': 'Fixing problems it found',
    'stronger': 'Taking a closer look',
    'retry': 'Trying again',
    'testing': 'Test-running the circuit',
  },
  'de': {
    'title': 'Fortschritt',
    'thinking': 'Denkt nach',
    'writing': 'Schreibt die Antwort',
    'checking': 'Prüft die Schaltung',
    'fixing': 'Behebt gefundene Probleme',
    'stronger': 'Sieht genauer hin',
    'retry': 'Neuer Versuch',
    'testing': 'Testet die Schaltung',
  },
  'es': {
    'title': 'Progreso',
    'thinking': 'Pensando',
    'writing': 'Escribiendo la respuesta',
    'checking': 'Comprobando el circuito',
    'fixing': 'Corrigiendo los problemas',
    'stronger': 'Revisando más a fondo',
    'retry': 'Intentando de nuevo',
    'testing': 'Probando el circuito',
  },
  'fr': {
    'title': 'Progression',
    'thinking': 'Réflexion',
    'writing': 'Rédaction de la réponse',
    'checking': 'Vérification du circuit',
    'fixing': 'Correction des problèmes',
    'stronger': 'Examen plus approfondi',
    'retry': 'Nouvel essai',
    'testing': 'Test du circuit',
  },
  'ja': {
    'title': '進行状況',
    'thinking': '考えています',
    'writing': '回答を作成しています',
    'checking': '回路を確認しています',
    'fixing': '問題を修正しています',
    'stronger': 'さらに詳しく調べています',
    'retry': 'もう一度試しています',
    'testing': '回路をテストしています',
  },
  'pt': {
    'title': 'Progresso',
    'thinking': 'Pensando',
    'writing': 'Escrevendo a resposta',
    'checking': 'Verificando o circuito',
    'fixing': 'Corrigindo os problemas',
    'stronger': 'Analisando com mais cuidado',
    'retry': 'Tentando novamente',
    'testing': 'Testando o circuito',
  },
};

String _t(String key) =>
    _labels[VoltSimHost.instance.languageCode]?[key] ?? _labels['en']![key] ?? key;

String aiStepLabel(String step) => _t(step);

String get aiProgressTitle => _t('title');

/// The live steps and thinking summary. A bottom drawer on phones, a dialog
/// on desktop.
Future<void> showAiProgressDrawer(BuildContext context, AiProgressLog log) {
  Widget body(ScrollController? controller, {required bool handle}) =>
      ListenableBuilder(
        listenable: log,
        builder: (context, _) => ListView(
          controller: controller,
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
          children: [
            if (handle) ...[
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: const Color(0xFF3A4352),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 14),
            ],
            Text(
              aiProgressTitle,
              style: const TextStyle(
                color: Color(0xFFE7ECF2),
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 14),
            for (final (i, e) in log.entries.indexed)
              _StepTile(
                entry: e,
                running: !log.done && i == log.entries.length - 1,
              ),
          ],
        ),
      );

  if (isDesktopPlatform) {
    return showDialog<void>(
      context: context,
      builder: (_) => Dialog(
        backgroundColor: const Color(0xFF1A1F29),
        child: SizedBox(
          width: 520,
          height: 480,
          child: Stack(
            children: [
              body(null, handle: false),
              Positioned(
                top: 4,
                right: 4,
                child: IconButton(
                  icon: const Icon(Icons.close_rounded, color: Color(0xFF7C8798)),
                  onPressed: () => Navigator.of(context).maybePop(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: const Color(0xFF1A1F29),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (_) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.55,
      minChildSize: 0.3,
      maxChildSize: 0.92,
      builder: (context, controller) => body(controller, handle: true),
    ),
  );
}

class _StepTile extends StatelessWidget {
  const _StepTile({required this.entry, required this.running});

  final AiProgressEntry entry;
  final bool running;

  @override
  Widget build(BuildContext context) {
    final thought = entry.thought.toString().replaceAll('**', '').trim();
    final details = [
      if (entry.detail != null) entry.detail!,
      if (thought.isNotEmpty) thought,
    ].join('\n\n');
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 18,
            height: 18,
            child: running
                ? const CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Color(0xFF46F0A0),
                  )
                : const Icon(Icons.check_rounded,
                    size: 18, color: Color(0xFF46F0A0)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  aiStepLabel(entry.step),
                  style: const TextStyle(color: Color(0xFFE7ECF2)),
                ),
                if (details.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      details,
                      style: const TextStyle(
                        color: Color(0xFF7C8798),
                        fontSize: 13,
                        height: 1.4,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
