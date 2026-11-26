import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:volt/voltSim/circuit_cloud.dart';
import 'package:volt/voltSim/circuit_serializer.dart';
import 'package:volt/voltSim/local_circuits.dart';
import 'package:volt/voltSim/simulator_shell.dart';
import 'package:volt/voltSim/voltsim_screen.dart' show SimulatorMode;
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

  late Future<List<LocalCircuit>> _localFuture = LocalCircuits.list();

  void _reload() {
    if (!mounted) return;
    setState(() {
      _future = VoltRepository.fetchCircuits();
      _localFuture = LocalCircuits.list();
    });
  }

  void _toast(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _openInSimulator(
    String json, {
    String? cloudId,
    String? name,
  }) async {
    var mode = SimulatorMode.analog;
    try {
      final tag = (jsonDecode(json) as Map<String, dynamic>)['simulator'];
      if (tag == kSimulatorDigital) mode = SimulatorMode.digital;
    } catch (_) {}
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SimulatorShell(
          initialMode: mode,
          initialCircuitJson: json,
          initialCloudId: cloudId,
          initialCircuitName: name,
        ),
      ),
    );
    _reload();
  }

  Future<void> _openCloud(SavedCircuit c) async {
    if (DevSession.active.value) {
      _toast('Sample circuits are placeholders — sign in to open real ones.');
      return;
    }
    try {
      final json = await CloudCircuits.loadJson(c.id);
      if (!mounted) return;
      await _openInSimulator(json, cloudId: c.id, name: c.name);
    } catch (e) {
      _toast(CloudCircuits.describeError(e));
    }
  }

  Future<void> _deleteLocal(LocalCircuit c) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Remove "${c.name}"?'),
        content: const Text(
          'This only removes it from this list. A file you saved stays where '
          'you put it.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (sure != true) return;
    await LocalCircuits.delete(c.name);
    _reload();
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

  Widget _emptyNote() => const Padding(
    padding: EdgeInsets.symmetric(vertical: 8),
    child: Text(
      'No saved circuits yet. Build one in the simulator and save it — '
      'it will show up here.',
      style: TextStyle(color: AppColors.textSecondary),
    ),
  );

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
                FutureBuilder<List<LocalCircuit>>(
                  future: _localFuture,
                  builder: (context, snapshot) {
                    final local = snapshot.data ?? const <LocalCircuit>[];
                    return Column(
                      children: [
                        for (final c in local) ...[
                          _CircuitTile(
                            name: c.name,
                            subtitle:
                                '${c.componentCount} components · '
                                '${c.simulator == kSimulatorDigital ? 'digital' : 'analog'}',
                            icon: Icons.save_alt_rounded,
                            badge: 'LOCAL',
                            onTap: () => _openInSimulator(c.json),
                            onDelete: () => _deleteLocal(c),
                          ),
                          const SizedBox(height: 10),
                        ],
                      ],
                    );
                  },
                ),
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
                      return FutureBuilder<List<LocalCircuit>>(
                        future: _localFuture,
                        builder: (context, local) =>
                            (local.data ?? const []).isNotEmpty
                            ? const SizedBox.shrink()
                            : _emptyNote(),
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
                            badge: 'CLOUD',
                            onTap: () => _openCloud(c),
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
  final String? badge;
  final VoidCallback? onTap;
  final VoidCallback? onDelete;

  const _CircuitTile({
    required this.name,
    required this.subtitle,
    required this.icon,
    this.badge,
    this.onTap,
    this.onDelete,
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
          onTap: onTap,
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
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              name,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 14,
                              ),
                            ),
                          ),
                          if (badge != null) ...[
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: AppColors.blue.withValues(alpha: 0.15),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                badge!,
                                style: const TextStyle(
                                  color: AppColors.blue,
                                  fontSize: 9,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 0.6,
                                ),
                              ),
                            ),
                          ],
                        ],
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
                if (onDelete != null)
                  IconButton(
                    tooltip: 'Remove from list',
                    icon: const Icon(
                      Icons.delete_outline,
                      color: AppColors.textMuted,
                    ),
                    onPressed: onDelete,
                  )
                else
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
