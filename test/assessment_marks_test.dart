import 'package:flutter_test/flutter_test.dart';
import 'package:volt/lessons/lesson_models.dart';

LessonStep q() => LessonStep(
      type: StepType.multipleChoice,
      title: 'q',
      prompt: 'p',
      options: const ['a', 'b'],
      correct: const [0],
    );
LessonStep build() => LessonStep(type: StepType.circuitTask, title: 'b');
LessonStep intro() => LessonStep(type: StepType.intro, title: 'i');

double sum(List<double> m) => m.fold(0, (a, b) => a + b);

void main() {
  test('builds are 15 each, questions share the rest, total 100', () {
    final l = Lesson(
      title: 't',
      assessment: true,
      steps: [intro(), q(), q(), build(), q(), q(), q(), build()],
    );
    final m = l.stepMarks;
    expect(m[0], 0);
    expect(m[3], 15);
    expect(m[7], 15);
    expect(m[1], closeTo(70 / 5, 1e-9));
    expect(sum(m), closeTo(100, 1e-9));
  });

  test('only questions: equal shares of 100', () {
    final l = Lesson(title: 't', assessment: true, steps: [q(), q(), q(), q()]);
    expect(l.stepMarks, everyElement(25));
  });

  test('only builds share 100', () {
    final l = Lesson(title: 't', assessment: true, steps: [build(), build(), build()]);
    expect(sum(l.stepMarks), closeTo(100, 1e-9));
  });

  test('too many builds still leave marks for the questions', () {
    final l = Lesson(
      title: 't',
      assessment: true,
      steps: [for (var i = 0; i < 8; i++) build(), q()],
    );
    expect(sum(l.stepMarks), closeTo(100, 1e-9));
    expect(l.stepMarks.last, greaterThan(0));
  });
}
