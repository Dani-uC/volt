// Assembler for the VS8, the 8-bit microprocessor part.
//
// Registers: A, B, X (8 bit). Flags: Z (zero), C (carry / borrow), N (bit 7).
// Memory and I/O devices sit on the address/data bus (addresses 0-255) and are
// reached with LD / ST. Ports 0-2 talk to the serial monitor.
//
//   ; comment            label:               .equ NAME, value
//   LDI A, 5             MOV A, B             LD A, [0x10]    LD A, [X]
//   ST [0x10], A         ST [X], B            ADD A, B        ADD A, 1
//   SUB/AND/OR/XOR/CMP   same forms as ADD    INC/DEC/NOT/SHL/SHR A
//   JMP/JZ/JNZ/JC/JNC/JN label                CALL label      RET
//   OUT 0, A   (send a character)             OUT 1, A (print a number)
//   IN A, 0    (next typed byte, 0 if none)   WAIT 100  (milliseconds)
//   NOP         HLT
library;

import 'mcu_lang.dart' show McuDiagnostic;

enum CpuOp {
  nop, hlt, ldi, mov, ld, ldx, st, stx,
  add, addi, sub, subi, and, andi, or, ori, xor, xori, cmp, cmpi,
  inc, dec, not, shl, shr,
  jmp, jz, jnz, jc, jnc, jn, call, ret,
  out, outi, inp, wait, waiti,
}

class CpuInstr {
  const CpuInstr(this.op, this.line, [this.a = 0, this.b = 0]);
  final CpuOp op;
  final int line; // 1-based source line
  final int a; // register index, port, address or jump target
  final int b; // register index or immediate
}

class CpuProgram {
  const CpuProgram(this.code, this.labels);
  final List<CpuInstr> code;
  final Map<String, int> labels;
}

class CpuAsmResult {
  const CpuAsmResult(this.program, this.diagnostics);
  final CpuProgram? program;
  final List<McuDiagnostic> diagnostics;
  bool get ok => program != null;
  Iterable<McuDiagnostic> get errors => diagnostics.where((d) => d.isError);
}

const List<String> kCpuMnemonics = [
  'NOP', 'HLT', 'LDI', 'MOV', 'LD', 'ST', 'ADD', 'SUB', 'AND', 'OR', 'XOR',
  'CMP', 'INC', 'DEC', 'NOT', 'SHL', 'SHR', 'JMP', 'JZ', 'JNZ', 'JC', 'JNC',
  'JN', 'CALL', 'RET', 'OUT', 'IN', 'WAIT',
];

const Map<String, int> _regs = {'A': 0, 'B': 1, 'X': 2};

class _Line {
  _Line(this.no, this.mnemonic, this.operands);
  final int no;
  final String mnemonic;
  final List<String> operands;
}

final Map<String, CpuAsmResult> _cache = {};

CpuAsmResult assembleCpu(String source) {
  final hit = _cache[source];
  if (hit != null) return hit;
  final r = _assemble(source);
  if (_cache.length > 32) _cache.clear();
  _cache[source] = r;
  return r;
}

CpuAsmResult _assemble(String source) {
  final diags = <McuDiagnostic>[];
  void err(int line, String msg) => diags.add(McuDiagnostic(line, 0, msg));

  final labels = <String, int>{};
  final equs = <String, int>{};
  final lines = <_Line>[];

  // ---- pass 1: labels, .equ, instruction lines --------------------------
  final raw = source.split('\n');
  for (var i = 0; i < raw.length; i++) {
    final no = i + 1;
    var text = raw[i];
    final c1 = text.indexOf(';');
    final c2 = text.indexOf('//');
    var cut = -1;
    if (c1 >= 0) cut = c1;
    if (c2 >= 0 && (cut < 0 || c2 < cut)) cut = c2;
    if (cut >= 0) text = text.substring(0, cut);
    text = text.trim();
    if (text.isEmpty) continue;

    while (true) {
      final m = RegExp(r'^([A-Za-z_]\w*)\s*:').firstMatch(text);
      if (m == null) break;
      final name = m.group(1)!;
      if (labels.containsKey(name) || equs.containsKey(name)) {
        err(no, 'The name "$name" is already used.');
      } else if (_regs.containsKey(name.toUpperCase()) ||
          kCpuMnemonics.contains(name.toUpperCase())) {
        err(no, '"$name" is a reserved word and cannot be a label.');
      } else {
        labels[name] = lines.length;
      }
      text = text.substring(m.end).trim();
    }
    if (text.isEmpty) continue;

    final sp = RegExp(r'\s').firstMatch(text);
    final head = sp == null ? text : text.substring(0, sp.start);
    final rest = sp == null ? '' : text.substring(sp.end).trim();

    if (head.toLowerCase() == '.equ') {
      final parts = _splitOperands(rest);
      if (parts.length != 2 || !RegExp(r'^[A-Za-z_]\w*$').hasMatch(parts[0])) {
        err(no, '.equ needs a name and a value, like: .equ LED, 5');
        continue;
      }
      final v = _eval(parts[1], equs, const {}, allowLabels: false);
      if (v == null) {
        err(no, 'Cannot work out the value "${parts[1]}".');
        continue;
      }
      if (equs.containsKey(parts[0]) || labels.containsKey(parts[0])) {
        err(no, 'The name "${parts[0]}" is already used.');
      } else {
        equs[parts[0]] = v;
      }
      continue;
    }
    if (head.startsWith('.')) {
      err(no, 'Unknown directive "$head".');
      continue;
    }
    lines.add(_Line(no, head.toUpperCase(), _splitOperands(rest)));
  }

  // ---- pass 2: encode ----------------------------------------------------
  final code = <CpuInstr>[];

  for (final l in lines) {
    final ops = l.operands;
    final n = ops.length;

    int? reg(String s) => _regs[s.trim().toUpperCase()];
    int? value(String s) => _eval(s, equs, labels, allowLabels: true);
    // "[expr]" -> address, "[X]" -> -1
    int? mem(String s) {
      final t = s.trim();
      if (!t.startsWith('[') || !t.endsWith(']')) return null;
      final inner = t.substring(1, t.length - 1).trim();
      if (inner.toUpperCase() == 'X') return -1;
      final v = value(inner);
      return v == null ? null : v & 0xFF;
    }

    bool need(int count) {
      if (n != count) {
        err(l.no, '${l.mnemonic} takes $count operand${count == 1 ? '' : 's'}.');
        return false;
      }
      return true;
    }

    void emit(CpuOp op, [int a = 0, int b = 0]) => code.add(CpuInstr(op, l.no, a, b));

    switch (l.mnemonic) {
      case 'NOP':
        if (need(0)) emit(CpuOp.nop);
      case 'HLT':
        if (need(0)) emit(CpuOp.hlt);
      case 'RET':
        if (need(0)) emit(CpuOp.ret);
      case 'LDI':
        if (!need(2)) break;
        final r = reg(ops[0]);
        final v = value(ops[1]);
        if (r == null) {
          err(l.no, 'The first operand must be A, B or X.');
        } else if (v == null) {
          err(l.no, 'Unknown value "${ops[1]}".');
        } else {
          emit(CpuOp.ldi, r, v & 0xFF);
        }
      case 'MOV':
        if (!need(2)) break;
        final d = reg(ops[0]);
        final s = reg(ops[1]);
        if (d == null || s == null) {
          err(l.no, 'MOV needs two registers (A, B or X).');
        } else {
          emit(CpuOp.mov, d, s);
        }
      case 'LD':
        if (!need(2)) break;
        final r = reg(ops[0]);
        final m = mem(ops[1]);
        if (r == null) {
          err(l.no, 'LD loads into A, B or X.');
        } else if (m == null) {
          err(l.no, 'The second operand must look like [0x10] or [X].');
        } else if (m < 0) {
          emit(CpuOp.ldx, r);
        } else {
          emit(CpuOp.ld, r, m);
        }
      case 'ST':
        if (!need(2)) break;
        final m = mem(ops[0]);
        final r = reg(ops[1]);
        if (m == null) {
          err(l.no, 'The first operand must look like [0x10] or [X].');
        } else if (r == null) {
          err(l.no, 'ST stores A, B or X.');
        } else if (m < 0) {
          emit(CpuOp.stx, r);
        } else {
          emit(CpuOp.st, m, r);
        }
      case 'ADD' || 'SUB' || 'AND' || 'OR' || 'XOR' || 'CMP':
        if (!need(2)) break;
        final d = reg(ops[0]);
        if (d == null) {
          err(l.no, '${l.mnemonic} works on A, B or X.');
          break;
        }
        final s = reg(ops[1]);
        final (reg1, imm1) = switch (l.mnemonic) {
          'ADD' => (CpuOp.add, CpuOp.addi),
          'SUB' => (CpuOp.sub, CpuOp.subi),
          'AND' => (CpuOp.and, CpuOp.andi),
          'OR' => (CpuOp.or, CpuOp.ori),
          'XOR' => (CpuOp.xor, CpuOp.xori),
          _ => (CpuOp.cmp, CpuOp.cmpi),
        };
        if (s != null) {
          emit(reg1, d, s);
        } else {
          final v = value(ops[1]);
          if (v == null) {
            err(l.no, 'Unknown value "${ops[1]}".');
          } else {
            emit(imm1, d, v & 0xFF);
          }
        }
      case 'INC' || 'DEC' || 'NOT' || 'SHL' || 'SHR':
        if (!need(1)) break;
        final r = reg(ops[0]);
        if (r == null) {
          err(l.no, '${l.mnemonic} works on A, B or X.');
        } else {
          emit(switch (l.mnemonic) {
            'INC' => CpuOp.inc,
            'DEC' => CpuOp.dec,
            'NOT' => CpuOp.not,
            'SHL' => CpuOp.shl,
            _ => CpuOp.shr,
          }, r);
        }
      case 'JMP' || 'JZ' || 'JNZ' || 'JC' || 'JNC' || 'JN' || 'CALL':
        if (!need(1)) break;
        final t = labels[ops[0].trim()];
        if (t == null) {
          err(l.no, 'There is no label called "${ops[0].trim()}".');
        } else {
          emit(switch (l.mnemonic) {
            'JMP' => CpuOp.jmp,
            'JZ' => CpuOp.jz,
            'JNZ' => CpuOp.jnz,
            'JC' => CpuOp.jc,
            'JNC' => CpuOp.jnc,
            'JN' => CpuOp.jn,
            _ => CpuOp.call,
          }, t);
        }
      case 'OUT':
        if (!need(2)) break;
        final port = value(ops[0]);
        final r = reg(ops[1]);
        if (port == null || port < 0 || port > 2) {
          err(l.no, 'Ports are 0 (characters), 1 (numbers) and 2 (status).');
        } else if (r != null) {
          emit(CpuOp.out, port, r);
        } else {
          final v = value(ops[1]);
          if (v == null) {
            err(l.no, 'Unknown value "${ops[1]}".');
          } else {
            emit(CpuOp.outi, port, v & 0xFF);
          }
        }
      case 'IN':
        if (!need(2)) break;
        final r = reg(ops[0]);
        final port = value(ops[1]);
        if (r == null) {
          err(l.no, 'IN loads into A, B or X.');
        } else if (port == null || port < 0 || port > 2) {
          err(l.no, 'Ports are 0 (typed byte) and 2 (bytes waiting).');
        } else {
          emit(CpuOp.inp, r, port);
        }
      case 'WAIT':
        if (!need(1)) break;
        final r = reg(ops[0]);
        if (r != null) {
          emit(CpuOp.wait, r);
        } else {
          final v = value(ops[0]);
          if (v == null) {
            err(l.no, 'Unknown value "${ops[0]}".');
          } else {
            emit(CpuOp.waiti, 0, v & 0xFF);
          }
        }
      default:
        err(l.no, 'Unknown instruction "${l.mnemonic}".');
    }
  }

  if (code.isEmpty && diags.isEmpty) {
    diags.add(McuDiagnostic(1, 0, 'The program is empty.'));
  }
  if (diags.any((d) => d.isError)) return CpuAsmResult(null, diags);
  if (code.last.op != CpuOp.hlt &&
      code.last.op != CpuOp.jmp &&
      code.last.op != CpuOp.ret) {
    diags.add(McuDiagnostic(
      code.last.line,
      0,
      'The program can run off the end. Finish with HLT or a JMP.',
      isError: false,
    ));
  }
  return CpuAsmResult(CpuProgram(code, labels), diags);
}

/// Splits on commas that are not inside [ ].
List<String> _splitOperands(String s) {
  if (s.trim().isEmpty) return const [];
  final out = <String>[];
  var depth = 0;
  var start = 0;
  for (var i = 0; i < s.length; i++) {
    final ch = s[i];
    if (ch == '[') depth++;
    if (ch == ']') depth--;
    if (ch == ',' && depth == 0) {
      out.add(s.substring(start, i).trim());
      start = i + 1;
    }
  }
  out.add(s.substring(start).trim());
  return out;
}

/// Numbers (123, 0x1F, 0b101, 'a'), .equ names, labels, joined with + or -.
int? _eval(
  String text,
  Map<String, int> equs,
  Map<String, int> labels, {
  required bool allowLabels,
}) {
  final t = text.trim();
  if (t.isEmpty) return null;
  final re = RegExp(r"([+-]?)\s*(0[xX][0-9a-fA-F]+|0[bB][01]+|\d+|'.'|[A-Za-z_]\w*)");
  var pos = 0;
  var total = 0;
  var first = true;
  while (pos < t.length) {
    final m = re.matchAsPrefix(t, pos);
    if (m == null) return null;
    final sign = m.group(1)!;
    if (!first && sign.isEmpty) return null;
    final tok = m.group(2)!;
    int? v;
    if (tok.startsWith('0x') || tok.startsWith('0X')) {
      v = int.tryParse(tok.substring(2), radix: 16);
    } else if (tok.startsWith('0b') || tok.startsWith('0B')) {
      v = int.tryParse(tok.substring(2), radix: 2);
    } else if (tok.startsWith("'")) {
      v = tok.codeUnitAt(1);
    } else if (RegExp(r'^\d').hasMatch(tok)) {
      v = int.tryParse(tok);
    } else {
      v = equs[tok] ?? (allowLabels ? labels[tok] : null);
    }
    if (v == null) return null;
    total += sign == '-' ? -v : v;
    first = false;
    pos = m.end;
    while (pos < t.length && t[pos] == ' ') {
      pos++;
    }
  }
  return total;
}
