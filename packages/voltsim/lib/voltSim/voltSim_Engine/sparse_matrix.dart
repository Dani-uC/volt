import 'dart:collection';
import 'dart:typed_data';

/// A matrix row that stores only what has been written. It behaves as a
/// `List<double>` of fixed [length], so element stamps need no changes.
class SparseRow extends ListBase<double> {
  SparseRow(this._length);
  final int _length;
  final Map<int, double> entries = {};

  @override
  int get length => _length;
  @override
  set length(int _) => throw UnsupportedError('A matrix row has a fixed length.');
  @override
  double operator [](int j) => entries[j] ?? 0.0;
  @override
  void operator []=(int j, double v) => entries[j] = v;
}

/// Thrown when no trustworthy pivot remains. The caller should let the dense
/// solver decide whether the system really is singular.
class SingularSparseMatrix implements Exception {}

/// Sparse LU for circuit matrices.
///
/// The first solve chooses a pivot order (Markowitz count with a threshold on
/// size) and records every operation the elimination needs. Later solves with
/// the same pattern replay that record, and skip it entirely when no value
/// has changed. A pivot that has become too small forces a new order.
class SparseSolver {
  /// Counters for benchmarks: new orders, replays, and solves that reused
  /// unchanged factors.
  int orderings = 0, refactorizations = 0, reuses = 0;

  int _n = -1;
  List<Map<int, int>> _slot = const [];
  Float64List _values = Float64List(0); // as assembled
  Float64List _lu = Float64List(0);
  bool _factored = false;

  // The recorded elimination, step by step.
  late Int32List _pivotRow, _pivotCol, _pivotSlot, _uStart, _uCol, _uSlot, _lStart, _lRow, _lSlot, _target;

  /// Smallest pivot accepted relative to the largest entry in its row.
  static const double _threshold = 1e-3;

  Float64List solve(List<SparseRow> rows, List<double> b, {bool afterGmin = false, double floor = 0}) {
    final n = rows.length;
    var usable = n == _n;
    var changed = !_factored;
    if (usable) {
      final next = Float64List(_values.length);
      for (var i = 0; i < n && usable; i++) {
        final slots = _slot[i];
        rows[i].entries.forEach((j, v) {
          final s = slots[j];
          if (s == null) {
            usable = false; // an entry the recorded pattern does not have
          } else {
            next[s] = v;
          }
        });
      }
      if (usable) {
        for (var i = 0; i < next.length && !changed; i++) {
          if (next[i] != _values[i]) changed = true;
        }
        _values = next;
      }
    }
    if (usable && !changed) {
      reuses++;
      return _substitute(b);
    }
    if (usable && _refactor(afterGmin, floor)) {
      refactorizations++;
      return _substitute(b);
    }
    _order(rows, afterGmin, floor);
    orderings++;
    if (!_refactor(afterGmin, floor, strict: false)) {
      _factored = false;
      throw SingularSparseMatrix();
    }
    return _substitute(b);
  }

  /// Chooses the pivot order from the current values and records the
  /// operations.
  void _order(List<SparseRow> rows, bool afterGmin, double floor) {
    final n = rows.length;
    final work = [for (final r in rows) Map<int, double>.of(r.entries)];
    // Keep entries seen before, so a part that moves its stamp (a MOSFET
    // swapping drain and source) does not force a new order every time.
    if (n == _n) {
      for (var i = 0; i < n; i++) {
        for (final j in _slot[i].keys) {
          work[i].putIfAbsent(j, () => 0.0);
        }
      }
    }
    _n = -1;
    final pattern = [for (final r in work) LinkedHashSet<int>.of(r.keys)];
    final scale = [
      for (final r in work) r.values.fold<double>(0, (a, v) => v.abs() > a ? v.abs() : a),
    ];
    final columns = List.generate(n, (_) => <int>{});
    for (var i = 0; i < n; i++) {
      for (final j in work[i].keys) {
        columns[j].add(i);
      }
    }
    final active = LinkedHashSet<int>.of(Iterable.generate(n));
    final pivotRow = <int>[], pivotCol = <int>[];
    final upper = <List<int>>[], lower = <List<int>>[];

    for (var k = 0; k < n; k++) {
      // Look at the shortest rows first.
      final byCount = <int, List<int>>{};
      for (final i in active) {
        (byCount[work[i].length] ??= []).add(i);
      }
      var bestRow = -1, bestCol = -1;
      var bestCost = 1 << 62;
      var bestSize = 0.0;
      var examined = 0;
      search:
      for (final count in byCount.keys.toList()..sort()) {
        for (final i in byCount[count]!) {
          var largest = 0.0;
          for (final v in work[i].values) {
            if (v.abs() > largest) largest = v.abs();
          }
          final least = afterGmin ? floor : 1e-14 * scale[i];
          var found = false;
          work[i].forEach((j, v) {
            final size = v.abs() / (largest == 0 ? 1 : largest);
            if (v.abs() <= least || size < _threshold) return;
            found = true;
            final cost = (count - 1) * (columns[j].length - 1);
            if (cost < bestCost || (cost == bestCost && size > bestSize)) {
              bestCost = cost;
              bestSize = size;
              bestRow = i;
              bestCol = j;
            }
          });
          if (found) examined++;
          if (bestCost == 0 || examined >= 6) break search;
        }
      }
      if (bestRow < 0) throw SingularSparseMatrix();

      final row = work[bestRow];
      final pivot = row[bestCol]!;
      final u = [for (final j in row.keys) if (j != bestCol) j];
      final l = [for (final r in columns[bestCol]) if (r != bestRow) r];
      for (final r in l) {
        final factor = work[r].remove(bestCol)! / pivot;
        for (final j in u) {
          final old = work[r][j];
          if (old == null) {
            columns[j].add(r);
            pattern[r].add(j);
          }
          work[r][j] = (old ?? 0) - factor * row[j]!;
        }
      }
      for (final j in row.keys) {
        columns[j].remove(bestRow);
      }
      columns[bestCol].clear();
      active.remove(bestRow);
      pivotRow.add(bestRow);
      pivotCol.add(bestCol);
      upper.add(u);
      lower.add(l);
    }

    // Give every entry, fill-in included, a place in one flat array.
    var next = 0;
    final slot = [
      for (var i = 0; i < n; i++) {for (final j in pattern[i]) j: next++},
    ];
    final uStart = <int>[0], uCol = <int>[], uSlot = <int>[];
    final lStart = <int>[0], lRow = <int>[], lSlot = <int>[], target = <int>[];
    final pivotSlot = <int>[];
    for (var k = 0; k < n; k++) {
      final p = pivotRow[k];
      pivotSlot.add(slot[p][pivotCol[k]]!);
      for (final j in upper[k]) {
        uCol.add(j);
        uSlot.add(slot[p][j]!);
      }
      uStart.add(uCol.length);
      for (final r in lower[k]) {
        lRow.add(r);
        lSlot.add(slot[r][pivotCol[k]]!);
        for (final j in upper[k]) {
          target.add(slot[r][j]!);
        }
      }
      lStart.add(lRow.length);
    }
    _slot = slot;
    _pivotRow = Int32List.fromList(pivotRow);
    _pivotCol = Int32List.fromList(pivotCol);
    _pivotSlot = Int32List.fromList(pivotSlot);
    _uStart = Int32List.fromList(uStart);
    _uCol = Int32List.fromList(uCol);
    _uSlot = Int32List.fromList(uSlot);
    _lStart = Int32List.fromList(lStart);
    _lRow = Int32List.fromList(lRow);
    _lSlot = Int32List.fromList(lSlot);
    _target = Int32List.fromList(target);
    _values = Float64List(next);
    for (var i = 0; i < n; i++) {
      rows[i].entries.forEach((j, v) => _values[slot[i][j]!] = v);
    }
    _n = n;
    _factored = false;
  }

  /// Replays the elimination on [_values]. False when a pivot is unusable.
  bool _refactor(bool afterGmin, double floor, {bool strict = true}) {
    final lu = _lu = Float64List.fromList(_values);
    final scale = Float64List(_n);
    for (var i = 0; i < _n; i++) {
      for (final s in _slot[i].values) {
        if (lu[s].abs() > scale[i]) scale[i] = lu[s].abs();
      }
    }
    // The largest term that has gone into each entry, to tell a real pivot
    // from what is left of two terms that should have cancelled.
    final peak = Float64List(lu.length);
    for (var i = 0; i < lu.length; i++) {
      peak[i] = lu[i].abs();
    }
    var t = 0;
    for (var k = 0; k < _n; k++) {
      final pivot = lu[_pivotSlot[k]];
      final from = _uStart[k], to = _uStart[k + 1];
      final least = afterGmin ? floor : 1e-14 * scale[_pivotRow[k]];
      if (!(pivot.abs() > least) || pivot.abs() <= 1e-13 * peak[_pivotSlot[k]]) return false;
      if (strict) {
        // The order was chosen for other values: make sure it is still sound.
        for (var u = from; u < to; u++) {
          if (pivot.abs() < 1e-8 * lu[_uSlot[u]].abs()) return false;
        }
      }
      for (var l = _lStart[k]; l < _lStart[k + 1]; l++) {
        final m = lu[_lSlot[l]] / pivot;
        lu[_lSlot[l]] = m;
        if (m == 0) {
          t += to - from;
          continue;
        }
        for (var u = from; u < to; u++) {
          final into = _target[t++];
          final term = m * lu[_uSlot[u]];
          if (term.abs() > peak[into]) peak[into] = term.abs();
          final left = lu[into] - term;
          // A few units of rounding is what is left of an exact cancellation.
          lu[into] = left.abs() <= 4e-15 * peak[into] ? 0 : left;
        }
      }
    }
    _factored = true;
    return true;
  }

  Float64List _substitute(List<double> b) {
    final y = Float64List.fromList(b);
    for (var k = 0; k < _n; k++) {
      final v = y[_pivotRow[k]];
      if (v == 0) continue;
      for (var l = _lStart[k]; l < _lStart[k + 1]; l++) {
        y[_lRow[l]] -= _lu[_lSlot[l]] * v;
      }
    }
    final x = Float64List(_n);
    for (var k = _n - 1; k >= 0; k--) {
      var sum = y[_pivotRow[k]];
      for (var u = _uStart[k]; u < _uStart[k + 1]; u++) {
        sum -= _lu[_uSlot[u]] * x[_uCol[u]];
      }
      x[_pivotCol[k]] = sum / _lu[_pivotSlot[k]];
    }
    return x;
  }

  /// Nonzeros, fill-in included, of the last factorisation.
  int get factorSize => _values.length;
}
