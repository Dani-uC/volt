import 'dart:convert';

import '../host/voltsim_host.dart';
import 'circuit_model.dart';
import 'circuit_serializer.dart';

/// One saved circuit as shown in the "My cloud circuits" list.
class CloudCircuit {
  const CloudCircuit({
    required this.id,
    required this.name,
    required this.componentCount,
    this.updatedAt,
  });

  final String id;
  final String name;
  final int componentCount;
  final DateTime? updatedAt;
}

/// Saves / loads circuits in the user's Supabase `circuits` table, using the
/// same JSON format as circuit files, so a circuit saved locally can be
/// uploaded and vice versa. Row-level security keeps each user's circuits
/// private.
class CloudCircuits {
  const CloudCircuits._();

  /// Null when cloud saving can be used, otherwise a message for the user.
  static String? get unavailableReason {
    final blocked = VoltSimHost.instance.cloudBlockedReason?.call();
    if (blocked != null) return blocked;
    if (VoltSimHost.instance.userId() == null) {
      return 'Sign in to use cloud saving.';
    }
    return null;
  }

  static Future<List<CloudCircuit>> list() async {
    final rows = await VoltSimHost.instance.client
        .from('circuits')
        .select('id, name, component_count, updated_at')
        .order('updated_at', ascending: false);
    return [
      for (final r in rows)
        CloudCircuit(
          id: r['id'] as String,
          name: r['name'] as String,
          componentCount: (r['component_count'] as num?)?.toInt() ?? 0,
          updatedAt: DateTime.tryParse('${r['updated_at']}')?.toLocal(),
        ),
    ];
  }

  static Map<String, dynamic> _fields(
    String name,
    CircuitBoard board,
    String simulator,
  ) => <String, dynamic>{
    'name': name,
    'node_count': _nodeCount(board),
    'component_count': board.components.length,
    'data': circuitToJson(board, simulator: simulator),
  };

  /// Saves [board] under [name]. If one of your circuits already has that
  /// name it is updated. Returns the row id and whether an existing
  /// circuit was replaced.
  static Future<({String id, bool replaced})> save(
    String name,
    CircuitBoard board, {
    String simulator = kSimulatorAnalog,
  }) async {
    final fields = _fields(name, board, simulator);
    final existing = await VoltSimHost.instance.client
        .from('circuits')
        .select('id')
        .eq('name', name)
        .order('updated_at', ascending: false)
        .limit(1)
        .maybeSingle();
    if (existing != null) {
      final id = existing['id'] as String;
      await VoltSimHost.instance.client
          .from('circuits')
          .update({
            ...fields,
            'updated_at': DateTime.now().toUtc().toIso8601String(),
          })
          .eq('id', id);
      return (id: id, replaced: true);
    }
    final row = await VoltSimHost.instance.client
        .from('circuits')
        .insert(fields)
        .select('id')
        .single();
    return (id: row['id'] as String, replaced: false);
  }

  /// Overwrites the circuit with [id] (keeping or changing its [name]).
  /// Returns false if that circuit no longer exists.
  static Future<bool> update(
    String id,
    String name,
    CircuitBoard board, {
    String simulator = kSimulatorAnalog,
  }) async {
    final rows = await VoltSimHost.instance.client
        .from('circuits')
        .update({
          ..._fields(name, board, simulator),
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        })
        .eq('id', id)
        .select('id');
    return rows.isNotEmpty;
  }

  /// The circuit's JSON text, ready for [decodeCircuit].
  static Future<String> loadJson(String id) async {
    final row = await VoltSimHost.instance.client
        .from('circuits')
        .select('data')
        .eq('id', id)
        .single();
    return jsonEncode(row['data']);
  }

  static Future<void> delete(String id) async {
    await VoltSimHost.instance.client.from('circuits').delete().eq('id', id);
  }

  /// A standard, user-friendly message for any failure.
  static String describeError(Object error) {
    final custom = VoltSimHost.instance.describeError?.call(error);
    if (custom != null) return custom;
    final text = error.toString().toLowerCase();
    if (text.contains('42p01') || text.contains('does not exist')) {
      return 'Cloud saving is not set up yet. Run the circuits table SQL '
          'from supabase/schema.sql.';
    }
    if (text.contains('jwt') || text.contains('401')) {
      return 'Your session has expired. Please sign in again.';
    }
    return 'Something went wrong while talking to the cloud. '
        'Please try again.';
  }

  /// Number of electrical nets (groups of wired-together pins).
  static int _nodeCount(CircuitBoard board) {
    final parent = <PinRef, PinRef>{};
    PinRef find(PinRef a) {
      var root = parent.putIfAbsent(a, () => a);
      while (root != parent[root]) {
        root = parent[root]!;
      }
      parent[a] = root;
      return root;
    }

    for (final w in board.wires.values) {
      final a = find(w.fromRef);
      final b = find(w.toRef);
      if (a != b) parent[a] = b;
    }
    return {for (final pin in parent.keys.toList()) find(pin)}.length;
  }
}
