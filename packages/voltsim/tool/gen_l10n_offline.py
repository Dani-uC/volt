#!/usr/bin/env python3
"""Writes lib/l10n/voltsim_localizations*.dart from the ARB files.

Same output shape as `flutter gen-l10n` (simple {placeholders} only), so the
generated files can be committed and the package compiles without running
the generator. `flutter gen-l10n` still works and simply overwrites them.
Run from packages/voltsim:  python3 tool/gen_l10n_offline.py
"""
import json, re, glob, os

D = 'lib/l10n'
CLS = 'VoltSimLocalizations'
BASE = 'voltsim_localizations'
locs = sorted(re.match(r'voltsim_(\w+)\.arb', os.path.basename(f)).group(1)
              for f in glob.glob(f'{D}/voltsim_*.arb'))
arbs = {l: json.load(open(f'{D}/voltsim_{l}.arb', encoding='utf-8')) for l in locs}
en = arbs['en']
keys = [k for k in en if not k.startswith('@')]
cap = lambda l: l[0].upper() + l[1:]

def lit(s):
    return "'" + s.replace('\\', '\\\\').replace("'", "\\'").replace('$', '\\$').replace('\n', '\\n') + "'"

def placeholders(k):
    meta = en.get('@' + k, {})
    return list(meta.get('placeholders', {}).items())

def sig(k):
    ph = placeholders(k)
    if not ph:
        return f'String get {k}'
    args = ', '.join(f"{t.get('type','Object')} {n}" for n, t in ph)
    return f'String {k}({args})'

def body(k, text):
    ph = placeholders(k)
    if not ph:
        return f'  String get {k} => {lit(text)};\n'
    s = lit(text)
    for n, _ in ph:
        s = s.replace('{' + n + '}', '${' + n + '}' if False else '$' + n if re.fullmatch(r'\w+', n) else '${' + n + '}')
    # `$n` followed by a word char would merge; use braces to be safe.
    s = lit(text)
    for n, _ in ph:
        s = s.replace('{' + n + '}', '${' + n + '}')
    args = ', '.join(f"{t.get('type','Object')} {n}" for n, t in ph)
    return f'  String {k}({args}) {{\n    return {s};\n  }}\n'

abstract = [
"import 'dart:async';\n",
"import 'package:flutter/foundation.dart';",
"import 'package:flutter/widgets.dart';",
"import 'package:flutter_localizations/flutter_localizations.dart';",
"import 'package:intl/intl.dart' as intl;\n",
] + [f"import '{BASE}_{l}.dart';" for l in locs] + [
"",
"// ignore_for_file: type=lint",
"",
f"abstract class {CLS} {{",
f"  {CLS}(String locale)",
"    : localeName = intl.Intl.canonicalizedLocale(locale.toString());",
"",
"  final String localeName;",
"",
f"  static {CLS} of(BuildContext context) {{",
f"    return Localizations.of<{CLS}>(context, {CLS})!;",
"  }",
"",
f"  static const LocalizationsDelegate<{CLS}> delegate =",
f"      _{CLS}Delegate();",
"",
"  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =",
"      <LocalizationsDelegate<dynamic>>[",
"        delegate,",
"        GlobalMaterialLocalizations.delegate,",
"        GlobalCupertinoLocalizations.delegate,",
"        GlobalWidgetsLocalizations.delegate,",
"      ];",
"",
"  static const List<Locale> supportedLocales = <Locale>[",
] + [f"    Locale('{l}')," for l in locs] + ["  ];", ""]
for k in keys:
    abstract.append(f'  /// {k}')
    abstract.append(f'  {sig(k)};')
    abstract.append('')
abstract += [
"}", "",
f"class _{CLS}Delegate extends LocalizationsDelegate<{CLS}> {{",
f"  const _{CLS}Delegate();", "",
"  @override",
f"  Future<{CLS}> load(Locale locale) {{",
f"    return SynchronousFuture<{CLS}>(lookup{CLS}(locale));",
"  }", "",
"  @override",
"  bool isSupported(Locale locale) => <String>[",
] + [f"    '{l}'," for l in locs] + [
"  ].contains(locale.languageCode);", "",
"  @override",
f"  bool shouldReload(_{CLS}Delegate old) => false;",
"}", "",
f"{CLS} lookup{CLS}(Locale locale) {{",
"  switch (locale.languageCode) {",
]
for l in locs:
    abstract += [f"    case '{l}':", f"      return {CLS}{cap(l)}();"]
abstract += [
"  }", "",
"  throw FlutterError(",
f"    '{CLS}.delegate failed to load unsupported locale \"$locale\".',",
"  );",
"}", ""]
open(f'{D}/{BASE}.dart', 'w', encoding='utf-8').write('\n'.join(abstract))

for l in locs:
    a = arbs[l]
    out = ["// ignore: unused_import", "import 'package:intl/intl.dart' as intl;",
           f"import '{BASE}.dart';", "", "// ignore_for_file: type=lint", "",
           f"class {CLS}{cap(l)} extends {CLS} {{",
           f"  {CLS}{cap(l)}([String locale = '{l}']) : super(locale);", ""]
    for k in keys:
        text = a.get(k, en[k])
        out.append('  @override')
        out.append(body(k, text))
    out.append('}')
    open(f'{D}/{BASE}_{l}.dart', 'w', encoding='utf-8').write('\n'.join(out) + '\n')
print('wrote', len(locs) + 1, 'files,', len(keys), 'strings')
