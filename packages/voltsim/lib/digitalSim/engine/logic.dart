/// Four-state digital logic value.
///
///  * [zero] / [one]  - driven low / high
///  * [x]             - unknown or conflicting (two drivers fighting, an
///                      uninitialised or undefined input)
///  * [z]             - high impedance: nothing is driving the net
enum Logic { zero, one, x, z }

extension LogicOps on Logic {
  bool get isKnown => this == Logic.zero || this == Logic.one;
  bool get isOne => this == Logic.one;
  bool get isZero => this == Logic.zero;

  /// A floating input reads as unknown, never as a clean 0 or 1.
  Logic get asInput => this == Logic.z ? Logic.x : this;

  /// One character for displays and the logic analyzer.
  String get symbol => switch (this) {
    Logic.zero => '0',
    Logic.one => '1',
    Logic.x => 'X',
    Logic.z => 'Z',
  };
}

Logic logicOf(bool value) => value ? Logic.one : Logic.zero;

Logic logicNot(Logic a) {
  switch (a.asInput) {
    case Logic.zero:
      return Logic.one;
    case Logic.one:
      return Logic.zero;
    default:
      return Logic.x;
  }
}

/// AND with the usual dominance rule: any 0 forces 0, otherwise any
/// unknown makes the result unknown.
Logic logicAnd(Iterable<Logic> inputs) {
  var unknown = false;
  for (final raw in inputs) {
    final v = raw.asInput;
    if (v == Logic.zero) return Logic.zero;
    if (v != Logic.one) unknown = true;
  }
  return unknown ? Logic.x : Logic.one;
}

/// OR: any 1 forces 1, otherwise any unknown makes the result unknown.
Logic logicOr(Iterable<Logic> inputs) {
  var unknown = false;
  for (final raw in inputs) {
    final v = raw.asInput;
    if (v == Logic.one) return Logic.one;
    if (v != Logic.zero) unknown = true;
  }
  return unknown ? Logic.x : Logic.zero;
}

/// XOR has no dominating value, so any unknown input makes it unknown.
Logic logicXor(Iterable<Logic> inputs) {
  var ones = 0;
  for (final raw in inputs) {
    final v = raw.asInput;
    if (!v.isKnown) return Logic.x;
    if (v == Logic.one) ones++;
  }
  return logicOf(ones.isOdd);
}

/// Resolve two drivers of the same strength onto one net.
Logic resolveLogic(Logic a, Logic b) {
  if (a == Logic.z) return b;
  if (b == Logic.z) return a;
  if (a == b) return a;
  return Logic.x;
}
