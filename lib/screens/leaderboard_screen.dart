import 'package:material_ui/material_ui.dart';
import '../theme/app_theme.dart';

class _Ranker {
  final String name;
  final int xp;
  const _Ranker(this.name, this.xp);
}

const _rankers = [
  _Ranker('kelechi_dev', 4820),
  _Ranker('mariana.rf', 4510),
  _Ranker('you', 4290),
  _Ranker('bit_flipper', 3990),
  _Ranker('sam_wires', 3760),
  _Ranker('nk_embedded', 3400),
  _Ranker('leo.circuits', 3110),
];

class LeaderboardScreen extends StatelessWidget {
  const LeaderboardScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final top3 = _rankers.take(3).toList();
    final rest = _rankers.skip(3).toList();

    return CustomScrollView(
      slivers: [
        const SliverAppBar(
          pinned: true,
          title: Text('Leaderboard'),
        ),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 6, 20, 24),
            child: _Podium(top3: top3),
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
          sliver: SliverList(
            delegate: SliverChildBuilderDelegate(
              (context, i) {
                final ranker = rest[i];
                final rank = i + 4;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _RankTile(
                    rank: rank,
                    ranker: ranker,
                    highlighted: ranker.name == 'you',
                  ),
                );
              },
              childCount: rest.length,
            ),
          ),
        ),
      ],
    );
  }
}

class _Podium extends StatelessWidget {
  final List<_Ranker> top3;
  const _Podium({required this.top3});

  @override
  Widget build(BuildContext context) {
    final first = top3[0];
    final second = top3[1];
    final third = top3[2];

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 24, 16, 16),
      decoration: panelDecoration(
        color: AppColors.surfaceElevated,
        radius: 24,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(child: _PodiumSpot(ranker: second, place: 2, height: 84)),
          const SizedBox(width: 10),
          Expanded(child: _PodiumSpot(ranker: first, place: 1, height: 108)),
          const SizedBox(width: 10),
          Expanded(child: _PodiumSpot(ranker: third, place: 3, height: 64)),
        ],
      ),
    );
  }
}

class _PodiumSpot extends StatelessWidget {
  final _Ranker ranker;
  final int place;
  final double height;

  const _PodiumSpot({
    required this.ranker,
    required this.place,
    required this.height,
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

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (place == 1)
          const Padding(
            padding: EdgeInsets.only(bottom: 6),
            child: Icon(Icons.emoji_events_rounded,
                color: AppColors.amber, size: 26),
          ),
        CircleAvatar(
          radius: place == 1 ? 26 : 22,
          backgroundColor: AppColors.background,
          child: Text(
            ranker.name[0].toUpperCase(),
            style: TextStyle(
                color: color, fontWeight: FontWeight.w800, fontSize: 18),
          ),
        ),
        const SizedBox(height: 8),
        Text(ranker.name,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
                fontWeight: FontWeight.w700, fontSize: 12)),
        Text('${ranker.xp} XP',
            style: const TextStyle(
                color: AppColors.textMuted, fontSize: 10)),
        const SizedBox(height: 10),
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
    );
  }
}

class _RankTile extends StatelessWidget {
  final int rank;
  final _Ranker ranker;
  final bool highlighted;

  const _RankTile({
    required this.rank,
    required this.ranker,
    required this.highlighted,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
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
          CircleAvatar(
            radius: 18,
            backgroundColor: AppColors.background,
            child: Text(
              ranker.name[0].toUpperCase(),
              style: const TextStyle(
                  color: AppColors.blue, fontWeight: FontWeight.w800),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              highlighted ? 'You' : ranker.name,
              style: TextStyle(
                fontWeight:
                    highlighted ? FontWeight.w800 : FontWeight.w600,
                fontSize: 14,
              ),
            ),
          ),
          Text('${ranker.xp} XP',
              style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.accent,
                  fontWeight: FontWeight.w700)),
        ],
      ),
    );
  }
}
