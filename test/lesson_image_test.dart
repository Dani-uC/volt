import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:volt/lessons/lesson_image.dart';
import 'package:volt/lessons/lesson_models.dart';

Uint8List _b(String s) => Uint8List.fromList(utf8.encode(s));

void main() {
  group('SVG pictures', () {
    test('isSvgUrl ignores query and case', () {
      expect(isSvgUrl('https://x.co/a/b.svg'), isTrue);
      expect(isSvgUrl('https://x.co/a/B.SVG?v=2'), isTrue);
      expect(isSvgUrl('https://x.co/a/b.jpg'), isFalse);
    });

    test('a plain SVG is accepted', () {
      const svg = '<?xml version="1.0"?><svg xmlns="http://www.w3.org/2000/svg" '
          'viewBox="0 0 200 100"><rect width="10" height="10"/></svg>';
      expect(validateSvgBytes(_b(svg)), contains('<svg'));
      expect(svgAspect(svg), closeTo(2.0, 1e-9));
    });

    test('scripts, handlers, non-SVG and oversize files are rejected', () {
      expect(() => validateSvgBytes(_b('<svg><script>x()</script></svg>')),
          throwsFormatException);
      expect(() => validateSvgBytes(_b('<svg onload="x()"></svg>')),
          throwsFormatException);
      expect(() => validateSvgBytes(_b('<a href="javascript:x()"><svg></svg></a>')),
          throwsFormatException);
      expect(() => validateSvgBytes(_b('hello')), throwsFormatException);
      expect(() => validateSvgBytes(Uint8List(kMaxSvgBytes + 1)),
          throwsFormatException);
    });

    test('svgAspect falls back to width and height, clamps extremes', () {
      expect(svgAspect('<svg width="300" height="100"></svg>'), closeTo(3.0, 1e-9));
      expect(svgAspect('<svg width="1000" height="10"></svg>'), 3.0);
      expect(svgAspect('<svg></svg>'), isNull);
    });
  });

  group('picture window size', () {
    test('clampImageAspect', () {
      expect(clampImageAspect(null), kDefaultImageAspect);
      expect(clampImageAspect(0.1), 0.5);
      expect(clampImageAspect(9), 3.0);
      expect(clampImageAspect(1.25), 1.25);
    });

    test('aspect and fit survive JSON, defaults are left out', () {
      final s = LessonStep.blank(StepType.intro)
        ..image = 'https://x.co/a.svg'
        ..imageAspect = 0.8
        ..imageFit = 'contain';
      final j = s.toJson();
      expect(j['imageAspect'], 0.8);
      expect(j['imageFit'], 'contain');
      final back = LessonStep.fromJson(Map<String, dynamic>.from(j));
      expect(back.imageAspect, 0.8);
      expect(back.imageFit, 'contain');

      final plain = LessonStep.blank(StepType.intro)..image = 'https://x.co/a.jpg';
      expect(plain.toJson().containsKey('imageAspect'), isFalse);
      expect(plain.toJson().containsKey('imageFit'), isFalse);
    });
  });
}
