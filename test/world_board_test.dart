import 'package:flutter_test/flutter_test.dart';
import 'package:volt/data/volt_repository.dart';

List<Ranker> users(int n) =>
    [for (var i = 0; i < n; i++) Ranker('u$i', 'user$i', 10000 - i * 10)];

void main() {
  test('user inside the top: no separate neighbourhood', () {
    final w = WorldBoard.fromSorted(users(100), 'u4');
    expect(w.top.length, 15);
    expect(w.nearMe, isEmpty);
    expect(w.myRank, 5);
    expect(w.top.first.rank, 1);
  });

  test('user far down: top 15 plus 3 either side with true ranks', () {
    final w = WorldBoard.fromSorted(users(100), 'u49');
    expect(w.myRank, 50);
    expect(w.nearMe.map((r) => r.rank), [47, 48, 49, 50, 51, 52, 53]);
    expect(w.nearMe.any((r) => r.id == 'u49'), isTrue);
  });

  test('user just below the top overlaps are not duplicated', () {
    final w = WorldBoard.fromSorted(users(100), 'u16');
    expect(w.nearMe.first.rank, 16);
    expect(w.nearMe.map((r) => r.rank).toSet().intersection(
        w.top.map((r) => r.rank).toSet()), isEmpty);
  });

  test('unknown user: just the top', () {
    final w = WorldBoard.fromSorted(users(30), 'nobody');
    expect(w.myRank, isNull);
    expect(w.nearMe, isEmpty);
  });
}
