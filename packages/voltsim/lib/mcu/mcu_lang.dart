/// Lexer, parser and checker for the Arduino-style C++ subset that the
/// simulated microcontroller runs.
///
/// Supported: global and local variables (int, long, byte, bool, float,
/// char, String and their unsigned/fixed-width forms), 1-D arrays, `#define`
/// constants, functions, if / for / while / do / switch, the full set of C
/// operators, casts, `sizeof`, and the usual Arduino functions plus `Serial`.
/// Not supported: pointers, structs, classes, templates, interrupts.
library;

// =====================================================================
// diagnostics
// =====================================================================

class McuDiagnostic {
  const McuDiagnostic(this.line, this.column, this.message, {this.isError = true});

  /// 1-based line; column is 1-based too (0 when unknown).
  final int line;
  final int column;
  final String message;
  final bool isError;

  @override
  String toString() => 'line $line: $message';
}

class McuSyntaxError implements Exception {
  McuSyntaxError(this.line, this.column, this.message);
  final int line;
  final int column;
  final String message;
  @override
  String toString() => 'line $line: $message';
}

// =====================================================================
// types
// =====================================================================

enum McuType { int16, uint16, int32, uint32, uint8, int8, boolean, float, string, voidType }

extension McuTypeInfo on McuType {
  bool get isInteger =>
      this != McuType.float && this != McuType.string && this != McuType.voidType;

  /// Size in bytes, as on an Arduino Uno.
  int get bytes => switch (this) {
    McuType.int16 || McuType.uint16 => 2,
    McuType.int32 || McuType.uint32 || McuType.float => 4,
    McuType.uint8 || McuType.int8 || McuType.boolean => 1,
    _ => 1,
  };
}

/// Converts [v] to the stored form of [type] (wrapping like the real chip).
dynamic mcuCoerce(McuType type, dynamic v) {
  switch (type) {
    case McuType.float:
      if (v is num) return v.toDouble();
      return 0.0;
    case McuType.string:
      return v is String ? v : '${v ?? ''}';
    case McuType.voidType:
      return 0;
    case McuType.boolean:
      if (v is num) return v != 0 ? 1 : 0;
      return 0;
    default:
      var i = 0;
      if (v is int) {
        i = v;
      } else if (v is double) {
        i = v.isFinite ? v.truncate() : 0;
      }
      return switch (type) {
        McuType.int16 => ((i & 0xFFFF) ^ 0x8000) - 0x8000,
        McuType.uint16 => i & 0xFFFF,
        McuType.int32 => ((i & 0xFFFFFFFF) ^ 0x80000000) - 0x80000000,
        McuType.uint32 => i & 0xFFFFFFFF,
        McuType.uint8 => i & 0xFF,
        McuType.int8 => ((i & 0xFF) ^ 0x80) - 0x80,
        _ => i,
      };
  }
}

// =====================================================================
// tokens
// =====================================================================

enum McuTokKind { ident, number, string, char, op, eof }

class McuToken {
  const McuToken(
    this.kind,
    this.text,
    this.line,
    this.col, {
    this.number,
    this.isFloat = false,
  });

  final McuTokKind kind;
  final String text;
  final int line;
  final int col;
  final num? number;
  final bool isFloat;

  McuToken at(int newLine) =>
      McuToken(kind, text, newLine, col, number: number, isFloat: isFloat);
}

const List<String> _ops3 = ['<<=', '>>='];
const List<String> _ops2 = [
  '++', '--', '+=', '-=', '*=', '/=', '%=', '&=', '|=', '^=', '==', '!=',
  '<=', '>=', '&&', '||', '<<', '>>', '->', '::',
];
const String _ops1 = '+-*/%&|^~!<>=?:;,.(){}[]';

bool _isDigit(int c) => c >= 48 && c <= 57;
bool _isAlpha(int c) =>
    (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95;
bool _isHex(int c) =>
    _isDigit(c) || (c >= 65 && c <= 70) || (c >= 97 && c <= 102);

List<McuToken> _lexRaw(
  String src,
  int firstLine,
  List<McuDiagnostic> diags,
  Map<String, List<McuToken>> macros, {
  required bool directives,
}) {
  final out = <McuToken>[];
  var i = 0;
  var line = firstLine;
  var lineStart = 0;
  var atLineStart = true;
  final n = src.length;

  int col() => i - lineStart + 1;

  while (i < n) {
    final c = src.codeUnitAt(i);
    if (c == 10) {
      line++;
      i++;
      lineStart = i;
      atLineStart = true;
      continue;
    }
    if (c == 32 || c == 9 || c == 13) {
      i++;
      continue;
    }
    // Comments.
    if (c == 47 && i + 1 < n) {
      final d = src.codeUnitAt(i + 1);
      if (d == 47) {
        while (i < n && src.codeUnitAt(i) != 10) {
          i++;
        }
        continue;
      }
      if (d == 42) {
        final startLine = line;
        i += 2;
        var closed = false;
        while (i < n) {
          if (src.codeUnitAt(i) == 42 && i + 1 < n && src.codeUnitAt(i + 1) == 47) {
            i += 2;
            closed = true;
            break;
          }
          if (src.codeUnitAt(i) == 10) {
            line++;
            lineStart = i + 1;
          }
          i++;
        }
        if (!closed) {
          diags.add(McuDiagnostic(startLine, 1, 'unterminated /* comment'));
        }
        continue;
      }
    }
    // Preprocessor line.
    if (c == 35 && atLineStart && directives) {
      final start = i;
      while (i < n && src.codeUnitAt(i) != 10) {
        i++;
      }
      final text = src.substring(start + 1, i).trim();
      final m = RegExp(r'^(\w+)\s*(.*)$').firstMatch(text);
      if (m != null && m.group(1) == 'define') {
        final rest = m.group(2)!;
        final dm = RegExp(r'^([A-Za-z_]\w*)(\(?)\s*(.*)$').firstMatch(rest);
        if (dm == null) {
          diags.add(McuDiagnostic(line, 1, 'bad #define'));
        } else if (dm.group(2) == '(' && rest.startsWith('${dm.group(1)}(')) {
          diags.add(McuDiagnostic(
            line, 1, 'function-like #define macros are not supported; '
            'write a function instead',
          ));
        } else {
          final body = rest.substring(dm.group(1)!.length).trim();
          macros[dm.group(1)!] = _lexRaw(body, line, diags, macros, directives: false);
        }
      }
      continue;
    }
    atLineStart = false;

    final startCol = col();
    // Identifiers.
    if (_isAlpha(c)) {
      final s = i;
      while (i < n && (_isAlpha(src.codeUnitAt(i)) || _isDigit(src.codeUnitAt(i)))) {
        i++;
      }
      out.add(McuToken(McuTokKind.ident, src.substring(s, i), line, startCol));
      continue;
    }
    // Numbers.
    if (_isDigit(c) || (c == 46 && i + 1 < n && _isDigit(src.codeUnitAt(i + 1)))) {
      final s = i;
      num value;
      var isFloat = false;
      if (c == 48 && i + 1 < n && (src.codeUnitAt(i + 1) | 32) == 120) {
        i += 2;
        final hs = i;
        while (i < n && _isHex(src.codeUnitAt(i))) {
          i++;
        }
        value = int.tryParse(src.substring(hs, i), radix: 16) ?? 0;
      } else if (c == 48 && i + 1 < n && (src.codeUnitAt(i + 1) | 32) == 98) {
        i += 2;
        final bs = i;
        while (i < n && (src.codeUnitAt(i) == 48 || src.codeUnitAt(i) == 49)) {
          i++;
        }
        value = int.tryParse(src.substring(bs, i), radix: 2) ?? 0;
      } else {
        while (i < n && _isDigit(src.codeUnitAt(i))) {
          i++;
        }
        if (i < n && src.codeUnitAt(i) == 46) {
          isFloat = true;
          i++;
          while (i < n && _isDigit(src.codeUnitAt(i))) {
            i++;
          }
        }
        if (i < n && (src.codeUnitAt(i) | 32) == 101) {
          final save = i;
          i++;
          if (i < n && (src.codeUnitAt(i) == 43 || src.codeUnitAt(i) == 45)) i++;
          if (i < n && _isDigit(src.codeUnitAt(i))) {
            isFloat = true;
            while (i < n && _isDigit(src.codeUnitAt(i))) {
              i++;
            }
          } else {
            i = save;
          }
        }
        final txt = src.substring(s, i);
        if (isFloat) {
          value = double.tryParse(txt) ?? 0.0;
        } else if (txt.length > 1 && txt.startsWith('0')) {
          value = int.tryParse(txt, radix: 8) ?? 0; // C octal
        } else {
          value = int.tryParse(txt) ?? 0;
        }
      }
      // Suffixes (u, l, ul, f).
      while (i < n && 'uUlLfF'.contains(src[i])) {
        if (src[i] == 'f' || src[i] == 'F') isFloat = true;
        i++;
      }
      out.add(McuToken(McuTokKind.number, src.substring(s, i), line, startCol,
          number: isFloat ? value.toDouble() : value, isFloat: isFloat));
      continue;
    }
    // Strings and chars.
    if (c == 34 || c == 39) {
      final quote = c;
      final sb = StringBuffer();
      i++;
      var closed = false;
      while (i < n) {
        final d = src.codeUnitAt(i);
        if (d == 10) break;
        if (d == quote) {
          i++;
          closed = true;
          break;
        }
        if (d == 92 && i + 1 < n) {
          final e = src[i + 1];
          i += 2;
          switch (e) {
            case 'n':
              sb.write('\n');
            case 'r':
              sb.write('\r');
            case 't':
              sb.write('\t');
            case '0':
              sb.write('\u0000');
            case '\\':
              sb.write('\\');
            case '"':
              sb.write('"');
            case "'":
              sb.write("'");
            default:
              sb.write(e);
          }
          continue;
        }
        sb.writeCharCode(d);
        i++;
      }
      if (!closed) {
        diags.add(McuDiagnostic(line, startCol, 'missing closing quote'));
      }
      final text = sb.toString();
      if (quote == 34) {
        out.add(McuToken(McuTokKind.string, text, line, startCol));
      } else {
        out.add(McuToken(McuTokKind.number, "'$text'", line, startCol,
            number: text.isEmpty ? 0 : text.codeUnitAt(0)));
      }
      continue;
    }
    // Operators.
    String? op;
    if (i + 3 <= n && _ops3.contains(src.substring(i, i + 3))) {
      op = src.substring(i, i + 3);
    } else if (i + 2 <= n && _ops2.contains(src.substring(i, i + 2))) {
      op = src.substring(i, i + 2);
    } else if (_ops1.contains(src[i])) {
      op = src[i];
    }
    if (op == null) {
      diags.add(McuDiagnostic(line, startCol, "unexpected character '${src[i]}'"));
      i++;
      continue;
    }
    i += op.length;
    out.add(McuToken(McuTokKind.op, op, line, startCol));
  }
  return out;
}

List<McuToken> _expandMacros(
  List<McuToken> tokens,
  Map<String, List<McuToken>> macros,
  int depth,
) {
  if (macros.isEmpty || depth > 8) return tokens;
  final out = <McuToken>[];
  var changed = false;
  for (final t in tokens) {
    if (t.kind == McuTokKind.ident && macros.containsKey(t.text)) {
      for (final m in macros[t.text]!) {
        out.add(m.at(t.line));
      }
      changed = true;
    } else {
      out.add(t);
    }
  }
  return changed ? _expandMacros(out, macros, depth + 1) : out;
}

// =====================================================================
// AST
// =====================================================================

sealed class Expr {
  Expr(this.line);
  final int line;

  /// True when evaluating this needs the pins' state at the current moment
  /// (digitalRead, analogRead, Serial.read ...). Computed once.
  late final bool reads = _computeReads();
  bool _computeReads();
}

bool _anyReads(Iterable<Expr?> es) => es.any((e) => e != null && e.reads);

class NumLit extends Expr {
  NumLit(super.line, this.value, {this.isFloat = false, this.isChar = false});
  final num value;
  final bool isFloat;
  final bool isChar;
  @override
  bool _computeReads() => false;
}

class StrLit extends Expr {
  StrLit(super.line, this.value);
  final String value;
  @override
  bool _computeReads() => false;
}

class VarRef extends Expr {
  VarRef(super.line, this.name);
  final String name;
  @override
  bool _computeReads() => false;
}

class UnaryE extends Expr {
  UnaryE(super.line, this.op, this.e);
  final String op;
  final Expr e;
  @override
  bool _computeReads() => e.reads;
}

class BinaryE extends Expr {
  BinaryE(super.line, this.op, this.l, this.r);
  final String op;
  final Expr l, r;
  @override
  bool _computeReads() => l.reads || r.reads;
}

class AssignE extends Expr {
  AssignE(super.line, this.op, this.target, this.value);
  final String op; // '=', '+=', ...
  final Expr target; // VarRef or IndexE
  final Expr value;
  @override
  bool _computeReads() => target.reads || value.reads;
}

class IncDecE extends Expr {
  IncDecE(super.line, this.target, this.delta, this.prefix);
  final Expr target;
  final int delta;
  final bool prefix;
  @override
  bool _computeReads() => target.reads;
}

class CondE extends Expr {
  CondE(super.line, this.c, this.a, this.b);
  final Expr c, a, b;
  @override
  bool _computeReads() => c.reads || a.reads || b.reads;
}

class CallE extends Expr {
  CallE(super.line, this.name, this.args);
  final String name;
  final List<Expr> args;
  @override
  bool _computeReads() =>
      name == 'digitalRead' || name == 'analogRead' || _anyReads(args);
}

class MethodE extends Expr {
  MethodE(super.line, this.target, this.name, this.args);
  final Expr target;
  final String name;
  final List<Expr> args;

  bool get isSerial => target is VarRef && (target as VarRef).name == 'Serial';

  static const _readers = {
    'available', 'read', 'peek', 'parseInt', 'parseFloat', 'readString',
    'readStringUntil', 'find',
  };

  @override
  bool _computeReads() =>
      (isSerial && _readers.contains(name)) || target.reads || _anyReads(args);
}

class IndexE extends Expr {
  IndexE(super.line, this.base, this.index);
  final Expr base;
  final Expr index;
  @override
  bool _computeReads() => base.reads || index.reads;
}

class CastE extends Expr {
  CastE(super.line, this.type, this.e);
  final McuType type;
  final Expr e;
  @override
  bool _computeReads() => e.reads;
}

class SizeofE extends Expr {
  SizeofE(super.line, {this.type, this.e});
  final McuType? type;
  final Expr? e;
  @override
  bool _computeReads() => false;
}

sealed class Stmt {
  Stmt(this.line);
  final int line;
}

class Declarator {
  Declarator(this.name, {this.isArray = false, this.size, this.init, this.initList, required this.line});
  final String name;
  final bool isArray;
  final Expr? size;
  final Expr? init;
  final List<Expr>? initList;
  final int line;
}

class DeclS extends Stmt {
  DeclS(super.line, this.type, this.items);
  final McuType type;
  final List<Declarator> items;
}

class BlockS extends Stmt {
  BlockS(super.line, this.body);
  final List<Stmt> body;
}

class ExprS extends Stmt {
  ExprS(super.line, this.e);
  final Expr e;
}

class IfS extends Stmt {
  IfS(super.line, this.cond, this.then, this.otherwise);
  final Expr cond;
  final Stmt then;
  final Stmt? otherwise;
}

class ForS extends Stmt {
  ForS(super.line, this.init, this.cond, this.step, this.body);
  final Stmt? init;
  final Expr? cond;
  final Expr? step;
  final Stmt body;
}

class WhileS extends Stmt {
  WhileS(super.line, this.cond, this.body, {this.isDo = false});
  final Expr cond;
  final Stmt body;
  final bool isDo;
}

class CaseC {
  CaseC(this.value, this.body);
  final Expr? value; // null = default
  final List<Stmt> body;
}

class SwitchS extends Stmt {
  SwitchS(super.line, this.subject, this.cases);
  final Expr subject;
  final List<CaseC> cases;
}

class BreakS extends Stmt {
  BreakS(super.line);
}

class ContinueS extends Stmt {
  ContinueS(super.line);
}

class ReturnS extends Stmt {
  ReturnS(super.line, this.value);
  final Expr? value;
}

class EmptyS extends Stmt {
  EmptyS(super.line);
}

class Param {
  const Param(this.type, this.name, this.isArray);
  final McuType type;
  final String name;
  final bool isArray;
}

class FuncDef {
  FuncDef(this.name, this.returns, this.params, this.body, this.line);
  final String name;
  final McuType returns;
  final List<Param> params;
  final BlockS body;
  final int line;
}

class McuProgram {
  McuProgram(this.globals, this.functions, {this.lcds = const {}});
  final List<DeclS> globals;
  final Map<String, FuncDef> functions;

  /// `LiquidCrystal name(rs, en, d4, d5, d6, d7);` declarations: the pin
  /// expressions of each character LCD.
  final Map<String, List<Expr>> lcds;
}

/// Methods of a LiquidCrystal object that the simulated MCU understands.
const Set<String> kLcdMethods = {
  'begin', 'clear', 'home', 'setCursor', 'print', 'println', 'write',
  'display', 'noDisplay', 'cursor', 'noCursor', 'blink', 'noBlink',
  'leftToRight', 'rightToLeft', 'autoscroll', 'noAutoscroll',
  'scrollDisplayLeft', 'scrollDisplayRight', 'createChar',
};

class McuCompileResult {
  const McuCompileResult(this.program, this.diagnostics);

  /// Null when there is at least one error.
  final McuProgram? program;
  final List<McuDiagnostic> diagnostics;

  bool get ok => program != null;
  Iterable<McuDiagnostic> get errors => diagnostics.where((d) => d.isError);
}

// =====================================================================
// parser
// =====================================================================

const Map<String, McuType> _typeWords = {
  'void': McuType.voidType,
  'int': McuType.int16,
  'short': McuType.int16,
  'long': McuType.int32,
  'char': McuType.int8,
  'byte': McuType.uint8,
  'word': McuType.uint16,
  'bool': McuType.boolean,
  'boolean': McuType.boolean,
  'float': McuType.float,
  'double': McuType.float,
  'String': McuType.string,
  'uint8_t': McuType.uint8,
  'int8_t': McuType.int8,
  'uint16_t': McuType.uint16,
  'int16_t': McuType.int16,
  'uint32_t': McuType.uint32,
  'int32_t': McuType.int32,
  'size_t': McuType.uint16,
};

const Set<String> _qualifiers = {
  'const', 'static', 'volatile', 'extern', 'register', 'inline',
};

const Set<String> _unsupportedKeywords = {
  'struct', 'class', 'enum', 'typedef', 'union', 'template', 'namespace',
  'new', 'delete', 'goto', 'try', 'catch', 'throw',
};

class _Parser {
  _Parser(this.t);

  final List<McuToken> t;
  int p = 0;

  McuToken get cur => t[p];
  McuToken peekAt(int k) => t[(p + k) < t.length ? p + k : t.length - 1];

  bool isOp(String s) => cur.kind == McuTokKind.op && cur.text == s;
  bool isIdent(String s) => cur.kind == McuTokKind.ident && cur.text == s;

  Never fail(String msg, [McuToken? at]) {
    final tok = at ?? cur;
    throw McuSyntaxError(tok.line, tok.col, msg);
  }

  McuToken next() => t[p++];

  void expectOp(String s) {
    if (!isOp(s)) {
      final found = cur.kind == McuTokKind.eof ? 'the end of the file' : "'${cur.text}'";
      fail("expected '$s' but found $found");
    }
    p++;
  }

  bool acceptOp(String s) {
    if (isOp(s)) {
      p++;
      return true;
    }
    return false;
  }

  String expectIdent(String what) {
    if (cur.kind != McuTokKind.ident) fail('expected $what');
    return next().text;
  }

  // ---- types ------------------------------------------------------------

  /// True when the tokens at the cursor start a type (declaration/cast).
  bool atType() {
    var k = 0;
    while (peekAt(k).kind == McuTokKind.ident && _qualifiers.contains(peekAt(k).text)) {
      k++;
    }
    final w = peekAt(k);
    if (w.kind != McuTokKind.ident) return false;
    return w.text == 'unsigned' || w.text == 'signed' || _typeWords.containsKey(w.text);
  }

  McuType parseType() {
    while (cur.kind == McuTokKind.ident && _qualifiers.contains(cur.text)) {
      p++;
    }
    var unsigned = false;
    var sawModifier = false;
    if (isIdent('unsigned') || isIdent('signed')) {
      unsigned = cur.text == 'unsigned';
      sawModifier = true;
      p++;
    }
    McuType? base;
    if (cur.kind == McuTokKind.ident && _typeWords.containsKey(cur.text)) {
      base = _typeWords[cur.text];
      p++;
      if (base == McuType.int32 && isIdent('long')) p++; // long long
      if (isIdent('int') && (base == McuType.int32 || base == McuType.int16)) p++;
    } else if (!sawModifier) {
      fail('expected a type');
    }
    base ??= McuType.int16;
    if (unsigned) {
      base = switch (base) {
        McuType.int16 => McuType.uint16,
        McuType.int32 => McuType.uint32,
        McuType.int8 => McuType.uint8,
        _ => base,
      };
    }
    if (isOp('*')) fail('pointers are not supported yet');
    if (isOp('&')) fail('references are not supported yet');
    return base;
  }

  // ---- program ----------------------------------------------------------

  McuProgram parseProgram() {
    final globals = <DeclS>[];
    final funcs = <String, FuncDef>{};
    final lcds = <String, List<Expr>>{};
    while (cur.kind != McuTokKind.eof) {
      if (isIdent('LiquidCrystal') &&
          peekAt(1).kind == McuTokKind.ident &&
          peekAt(2).kind == McuTokKind.op &&
          peekAt(2).text == '(') {
        p++;
        final lcdName = expectIdent('a name');
        expectOp('(');
        final args = <Expr>[];
        while (!isOp(')')) {
          args.add(parseAssign());
          if (!acceptOp(',')) break;
        }
        expectOp(')');
        expectOp(';');
        if (args.length != 6 && args.length != 7) {
          fail('LiquidCrystal needs (rs, en, d4, d5, d6, d7)');
        }
        lcds[lcdName] = args;
        continue;
      }
      if (cur.kind == McuTokKind.ident && _unsupportedKeywords.contains(cur.text)) {
        fail("'${cur.text}' is not supported by the simulated MCU yet");
      }
      if (isOp(';')) {
        p++;
        continue;
      }
      if (!atType()) {
        fail("expected a declaration, found '${cur.text}'");
      }
      final line = cur.line;
      final type = parseType();
      final nameTok = cur;
      final name = expectIdent('a name');
      if (isOp('(')) {
        p++;
        final params = <Param>[];
        if (isIdent('void') && peekAt(1).kind == McuTokKind.op && peekAt(1).text == ')') {
          p++;
        } else if (!isOp(')')) {
          while (true) {
            final pt = parseType();
            final pn = expectIdent('a parameter name');
            var isArr = false;
            if (acceptOp('[')) {
              expectOp(']');
              isArr = true;
            }
            params.add(Param(pt, pn, isArr));
            if (!acceptOp(',')) break;
          }
        }
        expectOp(')');
        if (isOp(';')) {
          p++; // forward declaration
          continue;
        }
        if (!isOp('{')) fail("expected '{' to start the body of $name()");
        final body = parseBlock();
        if (funcs.containsKey(name)) {
          fail('function $name() is defined twice', nameTok);
        }
        funcs[name] = FuncDef(name, type, params, body, line);
      } else {
        p--; // let the declarator parser read the name again
        globals.add(parseDeclRest(line, type));
      }
    }
    return McuProgram(globals, funcs, lcds: lcds);
  }

  DeclS parseDeclRest(int line, McuType type) {
    final items = <Declarator>[];
    while (true) {
      final nameTok = cur;
      final name = expectIdent('a variable name');
      var isArray = false;
      Expr? size;
      if (acceptOp('[')) {
        isArray = true;
        if (!isOp(']')) size = parseExpr();
        expectOp(']');
      }
      Expr? init;
      List<Expr>? list;
      if (acceptOp('=')) {
        if (isOp('{')) {
          p++;
          list = [];
          while (!isOp('}')) {
            list.add(parseAssign());
            if (!acceptOp(',')) break;
          }
          expectOp('}');
        } else {
          init = parseAssign();
        }
      }
      if (isArray && size == null && list == null) {
        fail('array $name needs a size or an initializer list', nameTok);
      }
      if (!isArray && list != null) {
        fail('$name is not an array', nameTok);
      }
      items.add(Declarator(name,
          isArray: isArray, size: size, init: init, initList: list, line: nameTok.line));
      if (!acceptOp(',')) break;
    }
    expectOp(';');
    return DeclS(line, type, items);
  }

  // ---- statements ---------------------------------------------------------

  BlockS parseBlock() {
    final line = cur.line;
    expectOp('{');
    final body = <Stmt>[];
    while (!isOp('}')) {
      if (cur.kind == McuTokKind.eof) fail("missing '}' - a block is never closed");
      body.add(parseStmt());
    }
    p++;
    return BlockS(line, body);
  }

  Stmt parseStmt() {
    final line = cur.line;
    if (cur.kind == McuTokKind.ident && _unsupportedKeywords.contains(cur.text)) {
      fail("'${cur.text}' is not supported by the simulated MCU yet");
    }
    if (isOp('{')) return parseBlock();
    if (isOp(';')) {
      p++;
      return EmptyS(line);
    }
    if (cur.kind == McuTokKind.ident) {
      switch (cur.text) {
        case 'if':
          p++;
          expectOp('(');
          final c = parseExpr();
          expectOp(')');
          final then = parseStmt();
          Stmt? other;
          if (isIdent('else')) {
            p++;
            other = parseStmt();
          }
          return IfS(line, c, then, other);
        case 'while':
          p++;
          expectOp('(');
          final c = parseExpr();
          expectOp(')');
          return WhileS(line, c, parseStmt());
        case 'do':
          p++;
          final body = parseStmt();
          if (!isIdent('while')) fail("expected 'while' after the do-block");
          p++;
          expectOp('(');
          final c = parseExpr();
          expectOp(')');
          expectOp(';');
          return WhileS(line, c, body, isDo: true);
        case 'for':
          p++;
          expectOp('(');
          Stmt? init;
          if (isOp(';')) {
            p++;
          } else if (atType()) {
            init = parseDeclRest(cur.line, parseType());
          } else {
            init = ExprS(cur.line, parseExpr());
            expectOp(';');
          }
          Expr? cond;
          if (!isOp(';')) cond = parseExpr();
          expectOp(';');
          Expr? step;
          if (!isOp(')')) step = parseExpr();
          expectOp(')');
          return ForS(line, init, cond, step, parseStmt());
        case 'switch':
          p++;
          expectOp('(');
          final subject = parseExpr();
          expectOp(')');
          expectOp('{');
          final cases = <CaseC>[];
          while (!isOp('}')) {
            Expr? value;
            if (isIdent('case')) {
              p++;
              value = parseCond();
              expectOp(':');
            } else if (isIdent('default')) {
              p++;
              expectOp(':');
            } else {
              fail("expected 'case' or 'default' inside switch");
            }
            final body = <Stmt>[];
            while (!isOp('}') && !isIdent('case') && !isIdent('default')) {
              if (cur.kind == McuTokKind.eof) fail("missing '}' after switch");
              body.add(parseStmt());
            }
            cases.add(CaseC(value, body));
          }
          p++;
          return SwitchS(line, subject, cases);
        case 'break':
          p++;
          expectOp(';');
          return BreakS(line);
        case 'continue':
          p++;
          expectOp(';');
          return ContinueS(line);
        case 'return':
          p++;
          Expr? v;
          if (!isOp(';')) v = parseExpr();
          expectOp(';');
          return ReturnS(line, v);
      }
    }
    if (atType()) {
      final type = parseType();
      return parseDeclRest(line, type);
    }
    final e = parseExpr();
    expectOp(';');
    return ExprS(line, e);
  }

  // ---- expressions --------------------------------------------------------

  Expr parseExpr() => parseAssign();

  static const _assignOps = {
    '=', '+=', '-=', '*=', '/=', '%=', '&=', '|=', '^=', '<<=', '>>=',
  };

  Expr parseAssign() {
    final left = parseCond();
    if (cur.kind == McuTokKind.op && _assignOps.contains(cur.text)) {
      final opTok = next();
      if (left is! VarRef && left is! IndexE) {
        fail('the left side of ${opTok.text} must be a variable', opTok);
      }
      final right = parseAssign();
      return AssignE(opTok.line, opTok.text, left, right);
    }
    return left;
  }

  Expr parseCond() {
    final c = parseBin(1);
    if (isOp('?')) {
      final line = next().line;
      final a = parseAssign();
      expectOp(':');
      final b = parseCond();
      return CondE(line, c, a, b);
    }
    return c;
  }

  static const _prec = {
    '||': 1, '&&': 2, '|': 3, '^': 4, '&': 5, '==': 6, '!=': 6,
    '<': 7, '>': 7, '<=': 7, '>=': 7, '<<': 8, '>>': 8,
    '+': 9, '-': 9, '*': 10, '/': 10, '%': 10,
  };

  Expr parseBin(int minPrec) {
    var left = parseUnary();
    while (cur.kind == McuTokKind.op) {
      final pr = _prec[cur.text];
      if (pr == null || pr < minPrec) break;
      final opTok = next();
      final right = parseBin(pr + 1);
      left = BinaryE(opTok.line, opTok.text, left, right);
    }
    return left;
  }

  Expr parseUnary() {
    final line = cur.line;
    if (cur.kind == McuTokKind.op) {
      switch (cur.text) {
        case '!':
        case '~':
        case '-':
        case '+':
          final op = next().text;
          return UnaryE(line, op, parseUnary());
        case '++':
        case '--':
          final d = next().text == '++' ? 1 : -1;
          final target = parseUnary();
          if (target is! VarRef && target is! IndexE) {
            fail('++ and -- need a variable');
          }
          return IncDecE(line, target, d, true);
        case '(':
          // Cast: ( type )
          final save = p;
          p++;
          if (atType()) {
            final type = parseType();
            if (isOp(')')) {
              p++;
              return CastE(line, type, parseUnary());
            }
          }
          p = save;
        case '*':
        case '&':
          fail('pointers are not supported yet');
      }
    }
    if (isIdent('sizeof')) {
      p++;
      expectOp('(');
      if (atType()) {
        final type = parseType();
        expectOp(')');
        return SizeofE(line, type: type);
      }
      final e = parseExpr();
      expectOp(')');
      return SizeofE(line, e: e);
    }
    return parsePostfix();
  }

  Expr parsePostfix() {
    var e = parsePrimary();
    while (true) {
      final line = cur.line;
      if (isOp('[')) {
        p++;
        final idx = parseExpr();
        expectOp(']');
        e = IndexE(line, e, idx);
      } else if (isOp('(')) {
        if (e is! VarRef) fail('only functions can be called');
        p++;
        final args = <Expr>[];
        if (!isOp(')')) {
          while (true) {
            args.add(parseAssign());
            if (!acceptOp(',')) break;
          }
        }
        expectOp(')');
        e = CallE(line, e.name, args);
      } else if (isOp('.')) {
        p++;
        final name = expectIdent('a method name');
        if (!isOp('(')) fail('$name is not a property; call it like $name()');
        p++;
        final args = <Expr>[];
        if (!isOp(')')) {
          while (true) {
            args.add(parseAssign());
            if (!acceptOp(',')) break;
          }
        }
        expectOp(')');
        e = MethodE(line, e, name, args);
      } else if (isOp('++') || isOp('--')) {
        if (e is! VarRef && e is! IndexE) fail('++ and -- need a variable');
        final d = next().text == '++' ? 1 : -1;
        e = IncDecE(line, e, d, false);
      } else {
        break;
      }
    }
    return e;
  }

  Expr parsePrimary() {
    final tok = cur;
    switch (tok.kind) {
      case McuTokKind.number:
        p++;
        return NumLit(tok.line, tok.number ?? 0,
            isFloat: tok.isFloat, isChar: tok.text.startsWith("'"));
      case McuTokKind.string:
        p++;
        return StrLit(tok.line, tok.text);
      case McuTokKind.ident:
        p++;
        if (tok.text == 'true') return NumLit(tok.line, 1);
        if (tok.text == 'false') return NumLit(tok.line, 0);
        if (_typeWords.containsKey(tok.text) && isOp('(')) {
          // Functional cast / constructor: String(5), int(x), float(x)
          p++;
          final arg = isOp(')') ? StrLit(tok.line, '') : parseAssign();
          expectOp(')');
          return CastE(tok.line, _typeWords[tok.text]!, arg);
        }
        return VarRef(tok.line, tok.text);
      case McuTokKind.op:
        if (tok.text == '(') {
          p++;
          final e = parseExpr();
          expectOp(')');
          return e;
        }
        fail("unexpected '${tok.text}'");
      case McuTokKind.char:
      case McuTokKind.eof:
        fail('unexpected end of the file');
    }
  }
}

// =====================================================================
// checker
// =====================================================================

/// Name -> (min args, max args) of the functions the MCU provides.
const Map<String, (int, int)> kMcuBuiltins = {
  'pinMode': (2, 2),
  'digitalWrite': (2, 2),
  'digitalRead': (1, 1),
  'analogRead': (1, 1),
  'analogWrite': (2, 2),
  'analogReference': (1, 1),
  'delay': (1, 1),
  'delayMicroseconds': (1, 1),
  'millis': (0, 0),
  'micros': (0, 0),
  'min': (2, 2),
  'max': (2, 2),
  'abs': (1, 1),
  'constrain': (3, 3),
  'map': (5, 5),
  'pow': (2, 2),
  'sqrt': (1, 1),
  'sq': (1, 1),
  'sin': (1, 1),
  'cos': (1, 1),
  'tan': (1, 1),
  'atan2': (2, 2),
  'exp': (1, 1),
  'log': (1, 1),
  'floor': (1, 1),
  'ceil': (1, 1),
  'round': (1, 1),
  'random': (1, 2),
  'randomSeed': (1, 1),
  'tone': (2, 3),
  'noTone': (1, 1),
  'bitRead': (2, 2),
  'bitWrite': (3, 3),
  'bitSet': (2, 2),
  'bitClear': (2, 2),
  'bit': (1, 1),
  'lowByte': (1, 1),
  'highByte': (1, 1),
  'shiftOut': (4, 4),
  'isDigit': (1, 1),
  'isAlpha': (1, 1),
};

/// Named constants. Values here are what the program sees.
const Map<String, num> kMcuConstants = {
  'HIGH': 1,
  'LOW': 0,
  'INPUT': 0,
  'OUTPUT': 1,
  'INPUT_PULLUP': 2,
  'LED_BUILTIN': 13,
  'A0': 14,
  'A1': 15,
  'A2': 16,
  'A3': 17,
  'A4': 18,
  'A5': 19,
  'PI': 3.141592653589793,
  'HALF_PI': 1.5707963267948966,
  'TWO_PI': 6.283185307179586,
  'DEG_TO_RAD': 0.017453292519943295,
  'RAD_TO_DEG': 57.29577951308232,
  'DEC': 10,
  'HEX': 16,
  'OCT': 8,
  'BIN': 2,
  'MSBFIRST': 1,
  'LSBFIRST': 0,
};

const Set<String> kMcuUnsupportedFunctions = {
  'attachInterrupt', 'detachInterrupt', 'pulseIn', 'interrupts',
  'noInterrupts', 'analogWriteResolution', 'EEPROM',
};

const Map<String, Set<String>> _serialMethods = {
  'Serial': {
    'begin', 'end', 'print', 'println', 'write', 'available', 'read', 'peek',
    'flush', 'parseInt', 'parseFloat', 'readString', 'readStringUntil',
    'setTimeout',
  },
};

const Set<String> _stringMethods = {
  'length', 'charAt', 'substring', 'toInt', 'toFloat', 'indexOf', 'equals',
  'toUpperCase', 'toLowerCase', 'trim', 'startsWith', 'endsWith', 'concat',
  'isEmpty', 'equalsIgnoreCase', 'lastIndexOf', 'replace', 'remove',
};

class _Checker {
  _Checker(this.program, this.diags);

  final McuProgram program;
  final List<McuDiagnostic> diags;
  final List<Set<String>> scopes = [];

  void err(int line, String msg) => diags.add(McuDiagnostic(line, 0, msg));

  bool known(String name) {
    for (final s in scopes) {
      if (s.contains(name)) return true;
    }
    return kMcuConstants.containsKey(name) ||
        name == 'Serial' ||
        program.lcds.containsKey(name);
  }

  void run() {
    scopes.add({});
    for (final g in program.globals) {
      for (final d in g.items) {
        _checkDecl(d);
        scopes.first.add(d.name);
      }
    }
    for (final f in program.functions.values) {
      scopes.add({for (final p in f.params) p.name});
      _stmt(f.body);
      scopes.removeLast();
    }
    for (final name in const ['setup', 'loop']) {
      final f = program.functions[name];
      if (f == null) {
        err(1, 'every sketch needs a void $name() function');
      } else if (f.params.isNotEmpty) {
        err(f.line, '$name() must not take parameters');
      }
    }
  }

  void _checkDecl(Declarator d) {
    if (d.size != null) _expr(d.size!);
    if (d.init != null) _expr(d.init!);
    for (final e in d.initList ?? const <Expr>[]) {
      _expr(e);
    }
  }

  void _stmt(Stmt s) {
    switch (s) {
      case BlockS():
        scopes.add({});
        for (final x in s.body) {
          _stmt(x);
        }
        scopes.removeLast();
      case DeclS():
        for (final d in s.items) {
          _checkDecl(d);
          scopes.last.add(d.name);
        }
      case ExprS():
        _expr(s.e);
      case IfS():
        _expr(s.cond);
        _stmt(s.then);
        if (s.otherwise != null) _stmt(s.otherwise!);
      case ForS():
        scopes.add({});
        if (s.init != null) _stmt(s.init!);
        if (s.cond != null) _expr(s.cond!);
        if (s.step != null) _expr(s.step!);
        _stmt(s.body);
        scopes.removeLast();
      case WhileS():
        _expr(s.cond);
        _stmt(s.body);
      case SwitchS():
        _expr(s.subject);
        scopes.add({});
        for (final c in s.cases) {
          if (c.value != null) _expr(c.value!);
          for (final x in c.body) {
            _stmt(x);
          }
        }
        scopes.removeLast();
      case ReturnS():
        if (s.value != null) _expr(s.value!);
      case BreakS() || ContinueS() || EmptyS():
        break;
    }
  }

  void _expr(Expr e) {
    switch (e) {
      case NumLit() || StrLit():
        break;
      case VarRef():
        if (!known(e.name)) {
          if (program.functions.containsKey(e.name) || kMcuBuiltins.containsKey(e.name)) {
            err(e.line, '${e.name} is a function; call it like ${e.name}()');
          } else {
            err(e.line, "'${e.name}' was not declared in this scope");
          }
        }
      case UnaryE():
        _expr(e.e);
      case BinaryE():
        _expr(e.l);
        _expr(e.r);
      case AssignE():
        _expr(e.target);
        _expr(e.value);
      case IncDecE():
        _expr(e.target);
      case CondE():
        _expr(e.c);
        _expr(e.a);
        _expr(e.b);
      case IndexE():
        _expr(e.base);
        _expr(e.index);
      case CastE():
        _expr(e.e);
      case SizeofE():
        if (e.e != null) _expr(e.e!);
      case CallE():
        for (final a in e.args) {
          _expr(a);
        }
        final user = program.functions[e.name];
        if (user != null) {
          if (user.params.length != e.args.length) {
            err(e.line,
                '${e.name}() takes ${user.params.length} argument(s) but '
                '${e.args.length} given');
          }
        } else if (kMcuBuiltins.containsKey(e.name)) {
          final (lo, hi) = kMcuBuiltins[e.name]!;
          if (e.args.length < lo || e.args.length > hi) {
            err(e.line,
                '${e.name}() takes ${lo == hi ? '$lo' : '$lo to $hi'} '
                'argument(s) but ${e.args.length} given');
          }
        } else if (kMcuUnsupportedFunctions.contains(e.name)) {
          err(e.line, '${e.name}() is not supported by the simulated MCU yet');
        } else {
          err(e.line, "'${e.name}' was not declared (unknown function)");
        }
      case MethodE():
        for (final a in e.args) {
          _expr(a);
        }
        if (e.isSerial) {
          if (!_serialMethods['Serial']!.contains(e.name)) {
            err(e.line, 'Serial.${e.name}() is not supported');
          }
        } else if (e.target is VarRef &&
            program.lcds.containsKey((e.target as VarRef).name)) {
          if (!kLcdMethods.contains(e.name)) {
            err(e.line, 'lcd.${e.name}() is not supported');
          }
        } else {
          _expr(e.target);
          if (!_stringMethods.contains(e.name)) {
            err(e.line, 'unknown method ${e.name}()');
          }
        }
    }
  }
}

// =====================================================================
// entry point
// =====================================================================

final Map<String, McuCompileResult> _cache = {};

/// Compiles (parses and checks) a sketch. Never throws; problems come back
/// as diagnostics. Results are cached by source text.
McuCompileResult compileSketch(String source) {
  final cached = _cache[source];
  if (cached != null) return cached;
  final result = _compile(source);
  if (_cache.length > 64) _cache.clear();
  _cache[source] = result;
  return result;
}

McuCompileResult _compile(String source) {
  final diags = <McuDiagnostic>[];
  final macros = <String, List<McuToken>>{};
  final raw = _lexRaw(source, 1, diags, macros, directives: true);
  final tokens = _expandMacros(raw, macros, 0);
  final lastLine = tokens.isEmpty ? 1 : tokens.last.line;
  tokens.add(McuToken(McuTokKind.eof, '', lastLine, 1));

  McuProgram? program;
  try {
    program = _Parser(tokens).parseProgram();
  } on McuSyntaxError catch (e) {
    diags.add(McuDiagnostic(e.line, e.column, e.message));
    return McuCompileResult(null, diags);
  }
  _Checker(program, diags).run();
  final hasError = diags.any((d) => d.isError);
  return McuCompileResult(hasError ? null : program, diags);
}
