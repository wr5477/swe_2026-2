"""Turn the refined batches into the small en->ko file the word card reads.

    python build_card_dict.py <work dir>

Reads <work>/refined.jsonl (from refine.py) and writes <work>/en_ko_card.json.gz:
{"held": {"b": "hold", "f": "과거·과거분사", "p": "동사", "m": ["잡다", "쥐다", "유지하다"]}, ...}
Empty fields are left out, meanings are capped at 3 and trimmed.
"""
import gzip, json, os, sys

work = sys.argv[1]
sys.stdout.reconfigure(encoding='utf-8')
out = {}
for line in open(f'{work}/refined.jsonl', encoding='utf-8'):
    for w, e in json.loads(line).items():
        if not isinstance(e, dict):
            continue
        m = [str(x).strip() for x in (e.get('m') or []) if str(x).strip()][:3]
        entry = {k: str(e.get(k) or '').strip() for k in ('b', 'f', 'p')}
        if entry['b'] == w:
            entry['b'] = entry['f'] = ''
        entry = {k: v for k, v in entry.items() if v}
        if m:
            entry['m'] = m
        if entry:
            out[w] = entry

text = json.dumps(out, ensure_ascii=False, separators=(',', ':'))
path = f'{work}/en_ko_card.json.gz'
with gzip.open(path, 'wt', encoding='utf-8') as f:
    f.write(text)
no_m = sum(1 for e in out.values() if 'm' not in e and 'b' not in e)
print(f'{len(out)} words, {len(text.encode()) // 1024} KB raw, {os.path.getsize(path) // 1024} KB gzip, {no_m} with no meaning and no base')
