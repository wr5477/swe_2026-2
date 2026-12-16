"""Stream the kaikki.org English Wiktionary extract (gzip JSONL on stdin) and write a compact
index: word -> {pos, lemmas (form_of), forms (inflections), ko (Korean translations), en (has English gloss)}."""
import gzip, json, sys

out_path = sys.argv[1]
idx = {}
n = 0
for raw in sys.stdin.buffer:
    n += 1
    try:
        e = json.loads(raw)
    except Exception:
        continue
    if e.get('lang_code') != 'en':
        continue
    w = e.get('word')
    if not w:
        continue
    key = w.lower()
    rec = idx.setdefault(key, {'pos': [], 'lemmas': [], 'ko': [], 'en': False})
    pos = e.get('pos')
    if pos and pos not in rec['pos']:
        rec['pos'].append(pos)
    trs = list(e.get('translations') or [])
    for s in e.get('senses') or []:
        trs += s.get('translations') or []
        for f in s.get('form_of') or []:
            lw = (f.get('word') or '').lower()
            if lw and lw not in rec['lemmas']:
                rec['lemmas'].append(lw)
        if s.get('glosses') and not s.get('form_of'):
            rec['en'] = True
    for t in trs:
        if (t.get('lang_code') or t.get('code')) == 'ko':
            k = t.get('word')
            if k and k not in rec['ko'] and len(rec['ko']) < 6:
                rec['ko'].append(k)
    # Inflections listed on the lemma (run -> running, ran) map back to it.
    for f in e.get('forms') or []:
        fw = (f.get('form') or '').lower()
        if fw and fw != key and ' ' not in fw:
            r2 = idx.setdefault(fw, {'pos': [], 'lemmas': [], 'ko': [], 'en': False})
            if key not in r2['lemmas']:
                r2['lemmas'].append(key)
    if n % 200000 == 0:
        print(n, len(idx), file=sys.stderr, flush=True)

with gzip.open(out_path, 'wt', encoding='utf-8') as f:
    json.dump(idx, f, ensure_ascii=False)
print('lines', n, 'words', len(idx), file=sys.stderr)
