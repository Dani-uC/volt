import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'circuit_serializer.dart';

/// One circuit kept on this device.
class LocalCircuit {
  const LocalCircuit({
    required this.name,
    required this.json,
    required this.simulator,
    required this.componentCount,
    required this.savedAt,
  });

  final String name;
  final String json;
  final String simulator;
  final int componentCount;
  final DateTime savedAt;
}

/// A small on-device library of circuits saved as files. (The file picker
/// does not give back a path, so a copy is kept here, which is what the lab
/// screen lists.) Saving under an existing name replaces it.
class LocalCircuits {
  const LocalCircuits._();

  static const _key = 'local_circuits_v1';

  static Future<List<LocalCircuit>> list() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw == null) return const [];
      final items = <LocalCircuit>[];
      for (final e in jsonDecode(raw) as List) {
        final m = e as Map<String, dynamic>;
        items.add(
          LocalCircuit(
            name: m['name'] as String,
            json: m['json'] as String,
            simulator: (m['simulator'] as String?) ?? kSimulatorAnalog,
            componentCount: (m['count'] as num?)?.toInt() ?? 0,
            savedAt:
                DateTime.tryParse('${m['at']}') ??
                DateTime.fromMillisecondsSinceEpoch(0),
          ),
        );
      }
      items.sort((a, b) => b.savedAt.compareTo(a.savedAt));
      return items;
    } catch (_) {
      return const [];
    }
  }

  static Future<void> _write(List<LocalCircuit> items) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _key,
      jsonEncode([
        for (final c in items)
          {
            'name': c.name,
            'json': c.json,
            'simulator': c.simulator,
            'count': c.componentCount,
            'at': c.savedAt.toIso8601String(),
          },
      ]),
    );
  }

  static Future<void> save({
    required String name,
    required String json,
    required String simulator,
    required int componentCount,
  }) async {
    try {
      final items = await list();
      final next = [
        LocalCircuit(
          name: name,
          json: json,
          simulator: simulator,
          componentCount: componentCount,
          savedAt: DateTime.now(),
        ),
        for (final c in items)
          if (c.name != name) c,
      ];
      await _write(next);
    } catch (_) {}
  }

  static Future<void> delete(String name) async {
    try {
      final items = await list();
      await _write([
        for (final c in items)
          if (c.name != name) c,
      ]);
    } catch (_) {}
  }
}
