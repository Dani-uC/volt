import 'package:material_ui/material_ui.dart';
import 'package:volt/voltSim/simulator_shell.dart';
import '../data/volt_repository.dart';
import '../theme/app_theme.dart';
import '../widget/volt_mascot.dart';

class LabScreen extends StatefulWidget {
  const LabScreen({super.key});

  @override
  State<LabScreen> createState() => _LabScreenState();
}

class _LabScreenState extends State<LabScreen> {
  late Future<List<SavedCircuit>> _future = VoltRepository.fetchCircuits();

  void _reload() {
    if (!mounted) return;
    setState(() => _future = VoltRepository.fetchCircuits());
  }

  Future<void> _refresh() async {
    final f = VoltRepository.fetchCircuits();
    setState(() => _future = f);
    try {
      await f;
    } catch (_) {
      // The saved-circuits section shows the error state.
    }
  }

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: _refresh,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          const SliverAppBar(pinned: true, title: Text('Circuit lab')),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 6, 20, 32),
            sliver: SliverList(
              delegate: SliverChildListDelegate([
                // Reload the list when the user comes back from the simulator,
                // in case they saved a circuit there.
                _SimulatorCard(onReturn: _reload),
                const SizedBox(height: 28),
                Text(
                  'SAVED CIRCUITS',
                  style: Theme.of(context).textTheme.labelSmall,
                ),
                const SizedBox(height: 12),
                FutureBuilder<List<SavedCircuit>>(
                  future: _future,
                  builder: (context, snapshot) {
                    if (snapshot.hasError) {
                      return Row(
                        children: [
                          const Expanded(
                            child: Text("Couldn't load your circuits."),
                          ),
                          TextButton(
                            onPressed: _reload,
                            child: const Text('Retry'),
                          ),
                        ],
                      );
                    }
                    if (!snapshot.hasData) {
                      return const Padding(
                        padding: EdgeInsets.symmetric(vertical: 24),
                        child: Center(child: CircularProgressIndicator()),
                      );
                    }
                    final circuits = snapshot.data!;
                    if (circuits.isEmpty) {
                      return const Padding(
                        padding: EdgeInsets.symmetric(vertical: 8),
                        child: Text(
                          'No saved circuits yet. Build one in the simulator '
                          'and it will show up here.',
                          style: TextStyle(color: AppColors.textSecondary),
                        ),
                      );
                    }
                    return Column(
                      children: [
                        for (final c in circuits) ...[
                          _CircuitTile(
                            name: c.name,
                            subtitle:
                                '${c.nodeCount} nodes · ${c.componentCount} components',
                            icon: Icons.electrical_services_rounded,
                          ),
                          const SizedBox(height: 10),
                        ],
                      ],
                    );
                  },
                ),
              ]),
            ),
          ),
        ],
      ),
    );
  }
}

class _SimulatorCard extends StatelessWidget {
  final VoidCallback onReturn;
  const _SimulatorCard({required this.onReturn});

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
                  onPressed: () async {
                    await Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => const SimulatorShell(),
                      ),
                    );
                    onReturn();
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
