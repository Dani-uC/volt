import 'package:flutter_test/flutter_test.dart';
import 'package:volt/legal/privacy_policy_text.dart';

void main() {
  test('policy names the operator, address and the deletion routes', () {
    final all = [
      ...kPolicyIntro,
      for (final s in kPolicySections) ...[
        s.title,
        for (final b in s.blocks) ...[b.text, ...b.items],
      ],
    ].join('\n');
    expect(all, contains('Kalu Daniel Okafor'));
    expect(all, contains('Nsukka, Enugu, Nigeria'));
    expect(all, contains('Delete account'));
    expect(all, contains(kPrivacyEmail));
    expect(kPolicySections.length, 12);
    expect(kPolicyUrl, startsWith('https://'));
    expect(kDeleteAccountUrl, startsWith('https://'));
  });

  test('bold markers are balanced in every paragraph', () {
    for (final s in kPolicySections) {
      for (final b in s.blocks) {
        for (final t in b.isList ? b.items : [b.text]) {
          expect('**'.allMatches(t).length.isEven, isTrue, reason: t);
        }
      }
    }
  });
}
