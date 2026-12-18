import 'package:flutter/painting.dart' show Offset;
import 'package:flutter_test/flutter_test.dart';

import 'package:voltsim/voltSim/circuit_model.dart';
import 'package:voltsim/voltSim/circuit_serializer.dart';

void main() {
  test('text labels save, load, undo and clear with the circuit', () {
    final board = CircuitBoard();
    final id = board.addNote(const Offset(20, 20), text: 'Voltage divider');
    board.updateNote(id, text: 'Divider: Vout = Vin/2', size: 2);
    expect(board.notes[id]!.size, 2);

    // dragging is one undo step
    board.beginHistoryTransaction();
    board.moveNote(id, const Offset(30, 30));
    board.moveNote(id, const Offset(40, 35));
    board.endHistoryTransaction();
    expect(board.notes[id]!.position, const Offset(40, 35));
    board.undo();
    expect(board.notes[id]!.position, const Offset(17, 19));

    // round trip through JSON
    final json = encodeCircuit(board, pretty: false);
    final doc = decodeCircuit(json);
    expect(doc.components, isEmpty);
    expect(doc.notes, hasLength(1));
    expect(doc.notes!.single.text, 'Divider: Vout = Vin/2');
    expect(doc.notes!.single.size, 2);

    final other = CircuitBoard()..loadCircuit(
      newComponents: doc.components,
      newWires: doc.wires,
      nextId: doc.nextId,
      notes: doc.notes,
    );
    expect(other.notes.values.single.text, 'Divider: Vout = Vin/2');
    // new ids never collide with the loaded label
    final id2 = other.addNote(const Offset(10, 10));
    expect(id2, isNot(other.notes.values.first.id));

    // the AI never sees labels
    expect(circuitToJson(board, includeNotes: false).containsKey('notes'),
        isFalse);

    // loading without a notes list keeps the existing labels
    other.loadCircuit(newComponents: const [], newWires: const []);
    expect(other.notes, hasLength(2));

    board.clearAll();
    expect(board.notes, isEmpty);
    board.undo();
    expect(board.notes, hasLength(1));
  });

  test('a malformed label never blocks opening a file', () {
    final doc = decodeCircuit(
      '{"format":"voltsim-circuit","version":1,"components":[],"wires":[],'
      '"notes":[{"id":"n1","text":"ok","x":3,"y":4},{"id":5},"junk",'
      '{"id":"n1","text":"dup","x":1,"y":1}]}',
    );
    expect(doc.notes, hasLength(1));
    expect(doc.notes!.single.text, 'ok');
  });
}
