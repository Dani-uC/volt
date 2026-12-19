import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../data/volt_repository.dart';
import '../theme/app_theme.dart';
import 'package:voltsim/voltSim/circuit_model.dart';
import 'package:voltsim/host/platform.dart';
import 'package:voltsim/voltSim/circuit_serializer.dart';
import 'package:voltsim/voltSim/voltsim_screen.dart';
import 'community_widgets.dart';

/// A post body can carry one VoltSim circuit as a marker line
/// `[[voltsim:<uuid>]]`. The circuit itself lives in `shared_circuits`
/// (see supabase/voltsim_shared_circuits.sql).
final RegExp _markerPattern = RegExp(
  r'\s*\[\[voltsim:([0-9a-fA-F\-]{8,64})\]\]\s*',
);

/// The shared circuit id inside [body], or null.
String? sharedCircuitIdIn(String body) =>
    _markerPattern.firstMatch(body)?.group(1);

/// [body] without the marker (what the reader should see as text).
String stripSharedCircuitMarker(String body) =>
    body.replaceAll(_markerPattern, '\n').trim();

/// Appends the marker for [circuitId] to [body].
String withSharedCircuitMarker(String body, String circuitId) =>
    '${stripSharedCircuitMarker(body)}\n\n[[voltsim:$circuitId]]'.trim();

class SharedCircuitData {
  const SharedCircuitData({
    required this.name,
    required this.simulator,
    required this.json,
    required this.componentCount,
  });

  final String name;
  final String simulator;
  final String json;
  final int componentCount;
}

/// Uploads / downloads circuits attached to community posts.
class SharedCircuits {
  const SharedCircuits._();

  static const int _maxBytes = 250 * 1024;

  /// Dev mode keeps shared circuits in memory (there is no backend).
  static final Map<String, SharedCircuitData> _devStore = {};
  static int _devCounter = 0;

  static bool get _dev => DevSession.active.value;

  /// Null when sharing can be used, otherwise a message for the user.
  static String? get unavailableReason {
    if (_dev) return null;
    if (supabase.auth.currentUser == null) {
      return 'Sign in to share circuits with the community.';
    }
    return null;
  }

  /// Stores a snapshot of [board] and returns its id.
  static Future<String> share(
    CircuitBoard board, {
    required String name,
    required String simulator,
  }) async {
    final map = circuitToJson(board, simulator: simulator);
    final text = jsonEncode(map);
    if (utf8.encode(text).length > _maxBytes) {
      throw StateError('This circuit is too large to share (limit 250 KB).');
    }
    final cleanName = name.trim().isEmpty ? 'My circuit' : name.trim();
    final shortName = cleanName.length > 120
        ? cleanName.substring(0, 120)
        : cleanName;
    if (_dev) {
      _devCounter++;
      final id = '00000000-0000-4000-8000-${_devCounter.toString().padLeft(12, '0')}';
      _devStore[id] = SharedCircuitData(
        name: shortName,
        simulator: simulator,
        json: text,
        componentCount: board.components.length,
      );
      return id;
    }
    final row = await supabase
        .from('shared_circuits')
        .insert({
          'name': shortName,
          'simulator': simulator,
          'component_count': board.components.length,
          'data': map,
        })
        .select('id')
        .single();
    return row['id'] as String;
  }

  static Future<SharedCircuitData> fetch(String id) async {
    if (_dev) {
      final hit = _devStore[id];
      if (hit == null) {
        throw StateError('This shared circuit is no longer available.');
      }
      return hit;
    }
    final row = await supabase
        .from('shared_circuits')
        .select('name, simulator, component_count, data')
        .eq('id', id)
        .maybeSingle();
    if (row == null) {
      throw StateError('This shared circuit is no longer available.');
    }
    return SharedCircuitData(
      name: row['name'] as String,
      simulator: (row['simulator'] as String?) ?? kSimulatorAnalog,
      json: jsonEncode(row['data']),
      componentCount: (row['component_count'] as num?)?.toInt() ?? 0,
    );
  }
}

/// "Open in VoltSim" card shown inside a post that carries a circuit.
class SharedCircuitCard extends StatefulWidget {
  const SharedCircuitCard({
    super.key,
    required this.circuitId,
    this.attachedToMedia = false,
  });

  final String circuitId;

  /// Sits right under the post's picture (LinkedIn link-preview bar):
  /// edge to edge, square corners, no outline.
  final bool attachedToMedia;

  @override
  State<SharedCircuitCard> createState() => _SharedCircuitCardState();
}

class _SharedCircuitCardState extends State<SharedCircuitCard> {
  bool _opening = false;

  Future<void> _open() async {
    if (_opening) return;
    setState(() => _opening = true);
    try {
      final data = await SharedCircuits.fetch(widget.circuitId);
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => VoltSimScreen(
            mode: data.simulator == kSimulatorDigital
                ? SimulatorMode.digital
                : (data.simulator == kSimulatorMixed && isDesktopPlatform
                      ? SimulatorMode.circuit
                      : SimulatorMode.analog),
            initialCircuitJson: data.json,
            initialCircuitName: data.name,
          ),
        ),
      );
    } catch (e) {
      if (mounted) showSnack(context, friendlyError(e));
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final radius = widget.attachedToMedia
        ? BorderRadius.zero
        : BorderRadius.circular(14);
    return InkWell(
      onTap: _open,
      borderRadius: radius,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: AppColors.accent,
          borderRadius: radius,
        ),
        child: Row(
          children: [
            const Icon(Icons.electrical_services, color: AppColors.background),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                'Open this circuit in VoltSim and run it',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: AppColors.background,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            if (_opening)
              const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: AppColors.background,
                ),
              )
            else
              const Icon(
                Icons.open_in_new_rounded,
                size: 18,
                color: AppColors.background,
              ),
          ],
        ),
      ),
    );
  }
}
