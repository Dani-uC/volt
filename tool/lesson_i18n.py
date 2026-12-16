#!/usr/bin/env python3
"""Lesson translation helper (no dependencies).

  extract  lesson.json            -> prints an overlay skeleton holding every
                                     translatable string, in English, ready to
                                     translate (keep array lengths / order!)
  check    lesson.json overlay.json -> verifies the overlay keeps the lesson
                                     structure (same checks as the database)
  sql      LESSON_ID LOCALE overlay.json "Translated title" [--publish]
                                   -> prints an upsert for lesson_translations

Example:
  python3 tool/lesson_i18n.py extract analog_m1_l1.json > fr.json
  (translate the strings in fr.json)
  python3 tool/lesson_i18n.py check analog_m1_l1.json fr.json
  python3 tool/lesson_i18n.py sql 12 fr fr.json "Tension et courant" --publish
"""
import json, sys

STR = ['title','prompt','formula','instruction','answer','explanation','hint',
       'subtitle','upNext','imageCaption']
LST = ['body','options','lines','tokens']

def extract(lesson):
    steps = []
    for s in lesson.get('steps', []):
        o = {}
        for k in STR:
            if isinstance(s.get(k), str) and s[k].strip(): o[k] = s[k]
        for k in LST:
            if isinstance(s.get(k), list) and s[k]: o[k] = [str(x) for x in s[k]]
        if isinstance(s.get('items'), list) and s['items']:
            o['items'] = [{k: it[k] for k in ('title','body','action') if isinstance(it.get(k), str)} for it in s['items']]
        w = s.get('window')
        if isinstance(w, dict):
            ow = {}
            for k in ('adjust','readouts'):
                if isinstance(w.get(k), list) and w[k]:
                    ow[k] = [{'label': x.get('label','')} for x in w[k]]
            if ow: o['window'] = ow
        steps.append(o)
    return {'steps': steps}

def check(lesson, overlay):
    errs = []
    cs, os_ = lesson.get('steps', []), overlay.get('steps', [])
    if len(os_) > len(cs): errs.append(f'overlay has {len(os_)} steps, lesson has {len(cs)}')
    for i, o in enumerate(os_[:len(cs)]):
        c = cs[i]
        for k in LST + ['items']:
            if k in o and len(o[k]) != len(c.get(k, [])):
                errs.append(f'step {i+1}: "{k}" has {len(o[k])} entries, English has {len(c.get(k, []))}')
        for k in ('adjust','readouts'):
            ow = (o.get('window') or {}).get(k)
            if ow is not None and len(ow) != len((c.get('window') or {}).get(k, [])):
                errs.append(f'step {i+1}: window.{k} count differs')
        # fill_blank: the answer must still be one of the translated tokens
        if c.get('type') == 'fill_blank' and ('answer' in o or 'tokens' in o):
            toks = o.get('tokens', c.get('tokens', []))
            ans = o.get('answer', c.get('answer', ''))
            parts = [p.strip() for p in str(ans).split(',')]
            if not all(p in toks for p in parts if p):
                errs.append(f'step {i+1}: translated answer "{ans}" is not among the translated tokens')
        for k in ('body','options','lines','tokens'):
            if k in o and any(not str(x).strip() for x in o[k]):
                errs.append(f'step {i+1}: empty string in "{k}"')
    return errs

def q(s): return "'" + s.replace("'", "''") + "'"

if __name__ == '__main__':
    a = sys.argv[1:]
    if not a: print(__doc__); sys.exit(1)
    if a[0] == 'extract':
        print(json.dumps(extract(json.load(open(a[1]))), ensure_ascii=False, indent=2))
    elif a[0] == 'check':
        e = check(json.load(open(a[1])), json.load(open(a[2])))
        print('OK: structure matches' if not e else '\n'.join(e)); sys.exit(1 if e else 0)
    elif a[0] == 'sql':
        lid, loc, path, title = a[1], a[2], a[3], a[4]
        status = 'published' if '--publish' in a else 'draft'
        body = json.dumps(json.load(open(path)), ensure_ascii=False)
        print(f"insert into public.lesson_translations (lesson_id, locale, title, content, status)\n"
              f"values ({int(lid)}, {q(loc)}, {q(title)}, {q(body)}::jsonb, {q(status)})\n"
              f"on conflict (lesson_id, locale) do update set title = excluded.title,\n"
              f"  content = excluded.content, status = excluded.status;")
