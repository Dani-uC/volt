import 'package:flutter_test/flutter_test.dart';
import 'package:volt/leaderboard/leagues.dart';

void main() {
  test('xp maps to the right league at the boundaries', () {
    expect(leagueForXp(0).name, 'Bronze');
    expect(leagueForXp(499).name, 'Bronze');
    expect(leagueForXp(500).name, 'Silver');
    expect(leagueForXp(3499).name, 'Gold');
    expect(leagueForXp(3500).name, 'Platinum');
    expect(leagueForXp(7000).name, 'Diamond');
    expect(leagueForXp(999999).name, 'Diamond');
    expect(leagueForXp(-5).name, 'Bronze');
  });

  test('league bounds are contiguous and the top league is open', () {
    for (var i = 0; i < kLeagues.length - 1; i++) {
      expect(leagueMaxXp(i), kLeagues[i + 1].minXp);
    }
    expect(leagueMaxXp(kLeagues.length - 1), isNull);
    expect(nextLeague(7000), isNull);
    expect(nextLeague(0)!.name, 'Silver');
  });

  test('progress runs 0..1 within a league', () {
    expect(leagueProgress(0), 0);
    expect(leagueProgress(250), closeTo(0.5, 1e-9));
    expect(leagueProgress(8000), 1);
  });
}
