import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import '../l10n/app_localizations.dart';
import 'package:voltsim/voltSim/circuit_cloud.dart';
import 'package:voltsim/host/platform.dart';
import 'package:voltsim/voltSim/circuit_serializer.dart';
import 'package:voltsim/voltSim/local_circuits.dart';
import 'package:voltsim/voltSim/simulator_shell.dart';
import 'package:voltsim/voltSim/voltsim_screen.dart' show SimulatorMode;
import '../data/volt_repository.dart';
import '../theme/app_theme.dart';
import '../widget/volt_item_card.dart';
import 'package:voltsim/widgets/volt_mascot.dart';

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
      if (tag == kSimulatorMixed) {
        if (!isDesktopPlatform) {
          _toast('Mixed circuits open in the VoltSim desktop app.');
          return;
        }
        mode = SimulatorMode.circuit;
      }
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
        title: Text(AppLocalizations.of(ctx).labRemoveTitle(c.name)),
        content: Text(AppLocalizations.of(ctx).labRemoveBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(AppLocalizations.of(ctx).commonCancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(AppLocalizations.of(ctx).labRemove),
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
          SliverAppBar(pinned: true, title: Text(AppLocalizations.of(context).labTitle)),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 6, 20, 32),
            sliver: SliverList(
              delegate: SliverChildListDelegate([
                // Reload the list when the user comes back from the simulator,
                // in case they saved a circuit there.
                _SimulatorCard(onReturn: _reload),
                const SizedBox(height: 26),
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
                                '${c.simulator == kSimulatorDigital ? 'digital' : (c.simulator == kSimulatorMixed ? 'circuit' : 'analog')}',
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
                          Expanded(
                            child: Text(AppLocalizations.of(context).labLoadError),
                          ),
                          TextButton(
                            onPressed: _reload,
                            child: Text(AppLocalizations.of(context).commonRetry),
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

/// "Circuit simulator" entry: the same card style as the lessons, tinted as
/// the thing to do next.
class _SimulatorCard extends StatelessWidget {
  final VoidCallback onReturn;
  const _SimulatorCard({required this.onReturn});

  @override
  Widget build(BuildContext context) {
    return VoltItemCard(
      leading: VoltDisc(
        rounded: true,
        size: 44,
        color: AppColors.accent,
        child: const Icon(
          Icons.add_rounded,
          color: AppColors.background,
          size: 26,
        ),
      ),
      title: AppLocalizations.of(context).labSimTitle,
      subtitle: AppLocalizations.of(context).labSimSubtitle,
      subtitleColor: AppColors.accent,
      subtitleBold: true,
      mascot: VoltEmotion.engineering,
      trailing: const Icon(
        Icons.arrow_forward_rounded,
        size: 20,
        color: AppColors.accent,
      ),
      onTap: () async {
        await Navigator.push(
          context,
          MaterialPageRoute(builder: (context) => const SimulatorShell()),
        );
        onReturn();
      },
    );
  }
}

/// A saved circuit: the shared [VoltItemCard] with a circuit icon.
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
    return VoltItemCard(
      leading: VoltDisc(
        rounded: true,
        size: 44,
        color: AppColors.blue.withValues(alpha: 0.16),
        child: Icon(icon, color: AppColors.blue, size: 22),
      ),
      title: name,
      subtitle: subtitle,
      badge: badge,
      badgeColor: AppColors.blue,
      mascot: VoltEmotion.engineering,
      trailing: onDelete != null
          ? IconButton(
              tooltip: AppLocalizations.of(context).labRemoveFromList,
              icon: const Icon(Icons.delete_outline, color: AppColors.textMuted),
              onPressed: onDelete,
            )
          : const Icon(Icons.chevron_right_rounded, color: AppColors.textMuted),
      onTap: onTap,
    );
  }
}
