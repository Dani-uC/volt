import 'package:material_ui/material_ui.dart';
import 'package:volt/voltSim/voltsim_screen.dart';
import '../theme/app_theme.dart';
import '../widget/volt_mascot.dart';

class LabScreen extends StatelessWidget {
  const LabScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return CustomScrollView(
      slivers: [
        const SliverAppBar(pinned: true, title: Text('Circuit lab')),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(20, 6, 20, 32),
          sliver: SliverList(
            delegate: SliverChildListDelegate([
              const _SimulatorCard(),
              const SizedBox(height: 28),
              Text(
                'SAVED CIRCUITS',
                style: Theme.of(context).textTheme.labelSmall,
              ),
              const SizedBox(height: 12),
              const _CircuitTile(
                name: 'Voltage Divider',
                subtitle: '4 nodes · 3 components',
                icon: Icons.call_split_rounded,
              ),
              const SizedBox(height: 10),
              const _CircuitTile(
                name: 'RC Low-Pass Filter',
                subtitle: '3 nodes · 2 components',
                icon: Icons.graphic_eq_rounded,
              ),
              const SizedBox(height: 10),
              const _CircuitTile(
                name: 'AND Gate Test Bench',
                subtitle: '6 nodes · 5 components',
                icon: Icons.memory_rounded,
              ),
            ]),
          ),
        ),
      ],
    );
  }
}

class _SimulatorCard extends StatelessWidget {
  const _SimulatorCard();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [AppColors.surfaceElevated, AppColors.surface],
        ),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const VoltMascot(size: 72, emotion: VoltEmotion.engineering),
          const SizedBox(height: 12),
          const SizedBox(height: 17),
          const SizedBox(height: 17),
          Text(
            'Circuit simulator',
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: 8),
          const Text(
            'Build, test and understand circuits with an interactive workspace. '
            'Start with DC analysis, then explore digital logic and transient behaviour.',
            style: TextStyle(
              color: AppColors.textSecondary,
              fontSize: 14,
              height: 1.5,
            ),
          ),
          const SizedBox(height: 20),
          Row(
            children: [
              Expanded(
                child: VoltButton(
                  label: 'New circuit',
                  icon: Icons.add_rounded,
                  onPressed: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => const VoltSimScreen(),
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                height: 52,
                width: 52,
                child: IconButton.filledTonal(
                  tooltip: 'Import circuit',
                  onPressed: () {},
                  icon: const Icon(Icons.file_upload_outlined),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _CircuitTile extends StatelessWidget {
  final String name;
  final String subtitle;
  final IconData icon;

  const _CircuitTile({
    required this.name,
    required this.subtitle,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: '$name, $subtitle',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: () {},
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(18),
              border: Border(
                bottom: BorderSide(
                  color: AppColors.blue.withValues(alpha: 0.8),
                  width: 3,
                ),
              ),
            ),
            child: Row(
              children: [
                Container(
                  width: 46,
                  height: 46,
                  decoration: BoxDecoration(
                    color: AppColors.blue.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(icon, color: AppColors.blue, size: 22),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 14,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        subtitle,
                        style: const TextStyle(
                          color: AppColors.textMuted,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
                const Icon(
                  Icons.chevron_right_rounded,
                  color: AppColors.textMuted,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
