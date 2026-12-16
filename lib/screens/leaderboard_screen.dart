import 'package:flutter/foundation.dart' show debugPrint;
import 'package:material_ui/material_ui.dart';
import '../l10n/app_localizations.dart';
import '../data/volt_repository.dart';
import '../theme/app_theme.dart';
import '../community/community_widgets.dart' show UserAvatar;
import '../leaderboard/leagues.dart';
import '../widget/async_states.dart';
import 'public_profile_screen.dart';

class LeaderboardScreen extends StatefulWidget {
  /// The Community hub draws its own header, so it turns this one off.
  final bool showTitle;
  const LeaderboardScreen({super.key, this.showTitle = true});

  @override
  State<LeaderboardScreen> createState() => _LeaderboardScreenState();
}

/// What one view of the board shows: the podium, then the list under it.
/// [gapBefore] is the index in [list] where "your position" starts, when the
/// user is far enough down to need it.
class _Board {
  _Board(this.podium, this.list, {this.gapBefore, this.myRank});
  final List<Ranker> podium; // places 1..3 (or fewer)
  final List<Ranker> list; // everything from place 4 down
  final int? gapBefore;
  final int? myRank;
}

class _LeaderboardScreenState extends State<LeaderboardScreen> {
  /// Remembered across rebuilds of this screen's State.
  static bool _lastWorldwide = false;
  bool _worldwide = _lastWorldwide;
  int _league = 0;
  int? _myXp;
  Object? _error;
  late Future<_Board> _future = _load();

  final _scroll = ScrollController();
  final _myKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    VoltRepository.fetchOwnProfile().then((p) {
      if (!mounted || p == null) return;
      setState(() {
        _myXp = p.xp;
        if (!_worldwide) {
          _league = leagueIndexForXp(p.xp);
          _future = _load();
        }
      });
    }).catchError((_) {});
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<_Board> _load() async {
    try {
      final myId = VoltRepository.currentUserId;
      if (_worldwide) {
        final w = await VoltRepository.fetchWorldBoard(top: 15, around: 3);
        final podium = w.top.take(3).toList();
        final list = [...w.top.skip(3), ...w.nearMe];
        _error = null;
        return _Board(
          podium,
          list,
          gapBefore: w.nearMe.isEmpty
              ? null
              : (w.top.length - 3 < 0 ? 0 : w.top.length - 3),
          myRank: w.myRank,
        );
      }
      final r = await VoltRepository.fetchLeagueBoard(_league);
      final ranked = [
        for (var i = 0; i < r.length; i++) r[i].withRank(i + 1),
      ];
      final mine = ranked.where((x) => x.id == myId).map((x) => x.rank).firstOrNull;
      _error = null;
      return _Board(ranked.take(3).toList(), ranked.skip(3).toList(),
          myRank: mine);
    } catch (e) {
      _error = e;
      debugPrint('[leaderboard] ${_worldwide ? 'world' : 'league'}: $e');
      rethrow;
    }
  }

  void _reload({bool jumpToMe = false}) {
    setState(() => _future = _load());
    if (jumpToMe) _jumpToMeSoon();
  }

  /// Scrolls the list so the user's own tile is in view (after the new data
  /// has been laid out).
  void _jumpToMeSoon() {
    _future.then((_) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final ctx = _myKey.currentContext;
        if (!mounted || ctx == null) return;
        Scrollable.ensureVisible(
          ctx,
          duration: const Duration(milliseconds: 450),
          curve: Curves.easeOutCubic,
          alignment: 0.4,
        );
      });
    }).catchError((_) {});
  }

  Future<void> _refresh() async {
    final f = _load();
    setState(() => _future = f);
    try {
      await f;
    } catch (_) {
      // FutureBuilder shows the error state.
    }
  }

  void _open(Ranker r) {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => PublicProfileScreen(userId: r.id, nameHint: r.name),
    ));
  }

  void _setWorldwide(bool w) {
    if (_worldwide == w) return;
    _lastWorldwide = w;
    // The mode, the request and the rebuild all change in one setState, so
    // the toggle always repaints with the list it is about to load.
    setState(() {
      _worldwide = w;
      _future = _load();
    });
    if (w) _jumpToMeSoon();
  }

  Widget _controls() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _ModeToggle(worldwide: _worldwide, onChanged: _setWorldwide),
          if (!_worldwide) ...[
            const SizedBox(height: 10),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (var i = 0; i < kLeagues.length; i++)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        avatar: Icon(kLeagues[i].icon,
                            size: 16, color: kLeagues[i].color),
                        label: Text(kLeagues[i].name),
                        selected: _league == i,
                        onSelected: (_) {
                          if (_league == i) return;
                          _league = i;
                          _reload();
                        },
                      ),
                    ),
                ],
              ),
            ),
            if (_myXp != null && _league == leagueIndexForXp(_myXp!)) ...[
              const SizedBox(height: 10),
              _MyLeagueBar(xp: _myXp!),
            ],
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final myId = VoltRepository.currentUserId;
    return Column(
      children: [
        if (widget.showTitle)
          AppBar(title: Text(AppLocalizations.of(context).leaderboardTitle), automaticallyImplyLeading: false),
        _controls(),
        Expanded(
          child: FutureBuilder<_Board>(
            future: _future,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return ErrorView(
                  onRetry: _refresh,
                  message:
                      "Couldn't load the ranking.\n${_error ?? snapshot.error}",
                );
              }
              // A new future keeps the previous result in `snapshot`; only
              // trust it once the new request has finished.
              if (snapshot.connectionState != ConnectionState.done ||
                  !snapshot.hasData) {
                return const LoadingView();
              }
              final board = snapshot.data!;
              if (board.podium.isEmpty) {
                return Center(child: Text(AppLocalizations.of(context).leaderboardEmpty));
              }
              final firstRank = 4;
              final items = <Widget>[];
              var keyed = false; // a GlobalKey may exist only once
              final seen = <String>{};
              for (var i = 0; i < board.list.length; i++) {
                if (board.gapBefore == i) {
                  items.add(_YourPositionDivider(rank: board.myRank));
                }
                final r = board.list[i];
                if (!seen.add(r.id)) continue; // never show a learner twice
                final mine = r.id == myId;
                final useKey = mine && !keyed;
                if (useKey) keyed = true;
                items.add(Padding(
                  key: useKey ? _myKey : ValueKey('rank-${r.id}'),
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _RankTile(
                    rank: r.rank ?? (i + firstRank),
                    ranker: r,
                    highlighted: mine,
                    onTap: () => _open(r),
                  ),
                ));
              }
              return Column(
                children: [
                  // The podium stays put; only the list below scrolls.
                  if (board.podium.length >= 3)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                      child: _Podium(top3: board.podium, onTap: _open),
                    ),
                  Expanded(
                    child: Stack(
                      children: [
                        RefreshIndicator(
                          onRefresh: _refresh,
                          child: ListView(
                            controller: _scroll,
                            physics: const AlwaysScrollableScrollPhysics(),
                            padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
                            children: [
                              if (board.podium.length < 3)
                                for (final r in board.podium)
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: 10),
                                    child: _RankTile(
                                      rank: r.rank ?? 1,
                                      ranker: r,
                                      highlighted: r.id == myId,
                                      onTap: () => _open(r),
                                    ),
                                  ),
                              ...items,
                            ],
                          ),
                        ),
                        if (board.myRank != null && board.myRank! > 3)
                          Positioned(
                            right: 16,
                            bottom: 16,
                            child: FloatingActionButton.small(
                              heroTag: null,
                              tooltip: AppLocalizations.of(context).leaderboardFindMe,
                              onPressed: _jumpToMeSoon,
                              child: const Icon(Icons.my_location_rounded),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

/// League / Worldwide switch: two pills in a rounded track, with a ripple.
class _ModeToggle extends StatelessWidget {
  final bool worldwide;
  final ValueChanged<bool> onChanged;
  const _ModeToggle({required this.worldwide, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    Widget seg(String label, IconData icon, bool value) {
      final selected = worldwide == value;
      final fg = selected ? AppColors.background : AppColors.textSecondary;
      return Expanded(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            debugPrint('[leaderboard] toggle -> ${value ? 'worldwide' : 'leagues'}');
            onChanged(value);
          },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            padding: const EdgeInsets.symmetric(vertical: 12),
            decoration: BoxDecoration(
              color: selected ? AppColors.accent : Colors.transparent,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 17, color: fg),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 13,
                    color: fg,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          seg(AppLocalizations.of(context).leaderboardLeagues, Icons.shield_rounded, false),
          seg(AppLocalizations.of(context).leaderboardWorldwide, Icons.public_rounded, true),
        ],
      ),
    );
  }
}

/// Shown between the top places and the user's surroundings.
class _YourPositionDivider extends StatelessWidget {
  final int? rank;
  const _YourPositionDivider({required this.rank});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          const Expanded(child: Divider(color: AppColors.border)),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Text(
              rank == null ? AppLocalizations.of(context).leaderboardAroundYou : AppLocalizations.of(context).leaderboardYouAre(rank!),
              style: const TextStyle(
                color: AppColors.accent,
                fontSize: 11,
                fontWeight: FontWeight.w900,
                letterSpacing: 1.2,
              ),
            ),
          ),
          const Expanded(child: Divider(color: AppColors.border)),
        ],
      ),
    );
  }
}

class _MyLeagueBar extends StatelessWidget {
  final int xp;
  const _MyLeagueBar({required this.xp});

  @override
  Widget build(BuildContext context) {
    final l = leagueForXp(xp);
    final next = nextLeague(xp);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: panelDecoration(color: AppColors.surfaceElevated, radius: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            next == null
                ? AppLocalizations.of(context).leaderboardTopLeague
                : AppLocalizations.of(context).leaderboardXpTo(next.minXp - xp, next.name),
            style: TextStyle(
                color: l.color, fontWeight: FontWeight.w700, fontSize: 12.5),
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: leagueProgress(xp),
              minHeight: 7,
              color: l.color,
              backgroundColor: AppColors.background,
            ),
          ),
        ],
      ),
    );
  }
}

class _Podium extends StatelessWidget {
  final List<Ranker> top3;
  final void Function(Ranker) onTap;
  const _Podium({required this.top3, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final first = top3[0];
    final second = top3[1];
    final third = top3[2];

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      decoration: panelDecoration(
        color: AppColors.surfaceElevated,
        radius: 24,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(child: _PodiumSpot(
              ranker: second, place: 2, height: 52, onTap: () => onTap(second))),
          const SizedBox(width: 10),
          Expanded(child: _PodiumSpot(
              ranker: first, place: 1, height: 68, onTap: () => onTap(first))),
          const SizedBox(width: 10),
          Expanded(child: _PodiumSpot(
              ranker: third, place: 3, height: 38, onTap: () => onTap(third))),
        ],
      ),
    );
  }
}

class _PodiumSpot extends StatelessWidget {
  final Ranker ranker;
  final int place;
  final double height;
  final VoidCallback onTap;

  const _PodiumSpot({
    required this.ranker,
    required this.place,
    required this.height,
    required this.onTap,
  });

  Color get _color {
    switch (place) {
      case 1:
        return AppColors.amber;
      case 2:
        return AppColors.textPrimary;
      default:
        return const Color(0xFFCD8A4D);
    }
  }

  @override
  Widget build(BuildContext context) {
    final color = _color;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (place == 1)
          const Padding(
            padding: EdgeInsets.only(bottom: 2),
            child: Icon(Icons.emoji_events_rounded,
                color: AppColors.amber, size: 22),
          ),
        UserAvatar(
          name: ranker.name,
          url: ranker.avatarUrl,
          radius: place == 1 ? 26 : 22,
        ),
        const SizedBox(height: 8),
        Text(ranker.name,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
                fontWeight: FontWeight.w700, fontSize: 12)),
        Text(AppLocalizations.of(context).leaderboardXp(ranker.xp),
            style: const TextStyle(
                color: AppColors.textMuted, fontSize: 10)),
        const SizedBox(height: 6),
        Container(
          height: height,
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.15),
            borderRadius:
                const BorderRadius.vertical(top: Radius.circular(14)),
            border: Border(top: BorderSide(color: color, width: 3)),
          ),
          alignment: Alignment.topCenter,
          padding: const EdgeInsets.only(top: 8),
          child: Text('$place',
              style: TextStyle(
                  color: color,
                  fontWeight: FontWeight.w800,
                  fontSize: 18)),
        ),
      ],
    ));
  }
}

class _RankTile extends StatelessWidget {
  final int rank;
  final Ranker ranker;
  final bool highlighted;
  final VoidCallback onTap;

  const _RankTile({
    required this.rank,
    required this.ranker,
    required this.highlighted,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: highlighted ? AppColors.surfaceElevated : AppColors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border(bottom: BorderSide(color: highlighted ? AppColors.accent : AppColors.border, width: highlighted ? 4 : 2)),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 26,
            child: Text('$rank',
                style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    color: AppColors.textMuted)),
          ),
          const SizedBox(width: 10),
          UserAvatar(name: ranker.name, url: ranker.avatarUrl, radius: 18),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              highlighted ? AppLocalizations.of(context).leaderboardYou : ranker.name,
              style: TextStyle(
                fontWeight:
                    highlighted ? FontWeight.w800 : FontWeight.w600,
                fontSize: 14,
              ),
            ),
          ),
          Text(AppLocalizations.of(context).leaderboardXp(ranker.xp),
              style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.accent,
                  fontWeight: FontWeight.w700)),
        ],
      ),
    ));
  }
}
