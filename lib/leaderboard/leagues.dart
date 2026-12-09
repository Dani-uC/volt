import 'package:material_ui/material_ui.dart';

/// XP leagues. A learner's league is worked out from their XP alone, so it
/// needs no database column and moves the moment their XP does.
class League {
  final String name;
  final int minXp;
  final Color color;
  final IconData icon;
  const League(this.name, this.minXp, this.color, this.icon);
}

const List<League> kLeagues = [
  League('Bronze', 0, Color(0xFFCD8A4D), Icons.shield_outlined),
  League('Silver', 500, Color(0xFFB8C4D0), Icons.shield_rounded),
  League('Gold', 1500, Color(0xFFF5B63D), Icons.workspace_premium_rounded),
  League('Platinum', 3500, Color(0xFF5ED3C8), Icons.military_tech_rounded),
  League('Diamond', 7000, Color(0xFF7FB5FF), Icons.diamond_rounded),
];

/// Index into [kLeagues] for [xp] (negative XP counts as zero).
int leagueIndexForXp(int xp) {
  var idx = 0;
  for (var i = 0; i < kLeagues.length; i++) {
    if (xp >= kLeagues[i].minXp) idx = i;
  }
  return idx;
}

League leagueForXp(int xp) => kLeagues[leagueIndexForXp(xp)];

/// Exclusive upper XP bound of league [index]; null for the top league.
int? leagueMaxXp(int index) =>
    index + 1 < kLeagues.length ? kLeagues[index + 1].minXp : null;

/// The league after [xp]'s own, or null when already in the top one.
League? nextLeague(int xp) {
  final i = leagueIndexForXp(xp);
  return i + 1 < kLeagues.length ? kLeagues[i + 1] : null;
}

/// 0..1 progress through the current league (1 in the top league).
double leagueProgress(int xp) {
  final i = leagueIndexForXp(xp);
  final max = leagueMaxXp(i);
  if (max == null) return 1;
  final min = kLeagues[i].minXp;
  return ((xp - min) / (max - min)).clamp(0.0, 1.0);
}
