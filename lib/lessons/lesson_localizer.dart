/// Merges a translation overlay into canonical lesson content.
///
/// The overlay (lesson_translations.content) carries ONLY translatable text.
/// Everything that drives behaviour - circuits, component ids, parameter
/// names, ranges, correct-answer indices, scoring, step types, order - is
/// always taken from the canonical English lesson, so a translation can never
/// change how a lesson is simulated, graded or progressed.
///
/// Overlay shape (every key optional; steps are matched by index):
/// {
///   "steps": [
///     { "title": "...", "prompt": "...", "body": ["...", "..."],
///       "formula": "...", "instruction": "...",
///       "options": ["...", "..."],          // same count & order as English
///       "lines": [...], "tokens": [...], "answer": "...",
///       "explanation": "...", "hint": "...", "subtitle": "...",
///       "items": [ { "title": "...", "body": "...", "action": "..." } ],
///       "upNext": "...", "imageCaption": "...",
///       "image": "https://...",             // optional localized diagram
///       "window": { "adjust": [ {"label": "..."} ],
///                   "readouts": [ {"label": "..."} ] } }
///   ]
/// }
library;

const _stringKeys = [
  'title',
  'prompt',
  'formula',
  'instruction',
  'answer',
  'explanation',
  'hint',
  'subtitle',
  'upNext',
  'imageCaption',
  'image',
];
const _stringListKeys = ['body', 'options', 'lines', 'tokens'];

Map<String, dynamic> mergeLessonOverlay(
  Map<String, dynamic> canonical,
  Map<String, dynamic> overlay,
) {
  final out = _deepCopy(canonical) as Map<String, dynamic>;
  final steps = out['steps'];
  final oSteps = overlay['steps'];
  if (steps is! List || oSteps is! List) return out;

  for (var i = 0; i < steps.length && i < oSteps.length; i++) {
    final s = steps[i];
    final o = oSteps[i];
    if (s is! Map || o is! Map) continue;
    final step = Map<String, dynamic>.from(s);

    for (final k in _stringKeys) {
      final v = o[k];
      if (v is String && v.trim().isNotEmpty) step[k] = v;
    }
    for (final k in _stringListKeys) {
      final v = o[k];
      final base = step[k];
      // Only accepted when the structure matches exactly (options keep their
      // order because answers are stored as indices).
      if (v is List && base is List && v.length == base.length) {
        step[k] = [for (final e in v) '$e'];
      }
    }

    final oItems = o['items'];
    final items = step['items'];
    if (oItems is List && items is List && oItems.length == items.length) {
      step['items'] = [
        for (var j = 0; j < items.length; j++)
          _overlayMap(items[j], oItems[j], const ['title', 'body', 'action']),
      ];
    }

    final win = step['window'];
    final oWin = o['window'];
    if (win is Map && oWin is Map) {
      final w = Map<String, dynamic>.from(win);
      for (final k in const ['adjust', 'readouts']) {
        final base = w[k];
        final over = oWin[k];
        if (base is List && over is List && base.length == over.length) {
          w[k] = [
            for (var j = 0; j < base.length; j++)
              _overlayMap(base[j], over[j], const ['label']),
          ];
        }
      }
      step['window'] = w;
    }
    steps[i] = step;
  }
  return out;
}

dynamic _overlayMap(dynamic base, dynamic over, List<String> keys) {
  if (base is! Map || over is! Map) return base;
  final m = Map<String, dynamic>.from(base);
  for (final k in keys) {
    final v = over[k];
    if (v is String && v.trim().isNotEmpty && m.containsKey(k)) m[k] = v;
  }
  return m;
}

dynamic _deepCopy(dynamic v) {
  if (v is Map) {
    return {for (final e in v.entries) '${e.key}': _deepCopy(e.value)};
  }
  if (v is List) return [for (final e in v) _deepCopy(e)];
  return v;
}
