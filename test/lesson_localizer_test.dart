import 'package:flutter_test/flutter_test.dart';
import 'package:volt/lessons/lesson_localizer.dart';

void main() {
  final canonical = <String, dynamic>{
    'title': 'Ohm',
    'steps': [
      {
        'type': 'intro',
        'title': 'Voltage',
        'body': ['One', 'Two'],
      },
      {
        'type': 'multiple_choice',
        'prompt': 'Pick',
        'options': ['a', 'b', 'c'],
        'correct': [1],
        'window': {
          'circuit': {'components': [{'label': 'R1'}]},
          'adjust': [
            {'component': 'R1', 'param': 'ohms', 'label': 'R', 'min': 1, 'max': 9},
          ],
          'readouts': [
            {'kind': 'current', 'component': 'R1', 'label': 'I'},
          ],
        },
      },
    ],
  };

  test('translated text replaces English, engine data is untouched', () {
    final out = mergeLessonOverlay(canonical, {
      'steps': [
        {'title': 'Tension', 'body': ['Un', 'Deux']},
        {
          'prompt': 'Choisis',
          'options': ['x', 'y', 'z'],
          'correct': [0], // must be ignored
          'window': {
            'circuit': {'components': []}, // must be ignored
            'adjust': [{'label': 'Rés.', 'max': 999}], // max ignored
            'readouts': [{'label': 'Cour.'}],
          },
        },
      ],
    });
    final steps = out['steps'] as List;
    expect(steps[0]['title'], 'Tension');
    expect(steps[0]['body'], ['Un', 'Deux']);
    expect(steps[1]['prompt'], 'Choisis');
    expect(steps[1]['options'], ['x', 'y', 'z']);
    expect(steps[1]['correct'], [1]);
    final w = steps[1]['window'] as Map;
    expect((w['circuit'] as Map)['components'], hasLength(1));
    expect((w['adjust'] as List).first['label'], 'Rés.');
    expect((w['adjust'] as List).first['max'], 9);
    expect((w['readouts'] as List).first['label'], 'Cour.');
  });

  test('mismatched option count is rejected, English kept', () {
    final out = mergeLessonOverlay(canonical, {
      'steps': [
        {},
        {'options': ['only', 'two']},
      ],
    });
    expect((out['steps'] as List)[1]['options'], ['a', 'b', 'c']);
  });

  test('empty overlay and canonical input are not mutated', () {
    final out = mergeLessonOverlay(canonical, {});
    expect(out['steps'], canonical['steps']);
    mergeLessonOverlay(canonical, {'steps': [{'title': 'X'}]});
    expect((canonical['steps'] as List)[0]['title'], 'Voltage');
  });
}
