"""Reverse the 한국어기초사전 JSON: English equivalent word -> Korean headwords (by level, sense)."""
import json, re, sys, zipfile, gzip
src, out = sys.argv[1], sys.argv[2]
LEVEL = {'초급': 0, '중급': 1, '고급': 2}
rev = {}
z = zipfile.ZipFile(src)
for name in z.namelist():
    d = json.loads(z.read(name).decode('utf-8-sig'))
    for e in d['LexicalResource']['Lexicon']['LexicalEntry']:
        feats = e.get('feat') or []
        feats = feats if isinstance(feats, list) else [feats]
        f = {x['att']: x['val'] for x in feats}
        if f.get('lexicalUnit') != '단어':
            continue
        lem = e['Lemma']['feat'] if isinstance(e['Lemma'], dict) else e['Lemma'][0]['feat']
        ko = lem['val'] if isinstance(lem, dict) else lem[0]['val']
        if ko.startswith('-') or ko.endswith('-'):
            continue
        lv = LEVEL.get(f.get('vocabularyLevel'), 3)
        senses = e.get('Sense') or []
        senses = senses if isinstance(senses, list) else [senses]
        for si, s in enumerate(senses):
            eqs = s.get('Equivalent') or []
            eqs = eqs if isinstance(eqs, list) else [eqs]
            for q in eqs:
                g = {x['att']: x['val'] for x in q['feat']}
                if g.get('language') != '영어':
                    continue
                for w in re.split(r'[,;/]', g.get('lemma', '')):
                    w = re.sub(r'\(.*?\)', '', w).strip().lower()
                    if not w or w.startswith('('):
                        continue
                    rev.setdefault(w, []).append((lv, si, ko, f.get('partOfSpeech', '')))
for w in rev:
    rev[w] = sorted(set(rev[w]))[:8]
json.dump(rev, gzip.open(out, 'wt', encoding='utf-8'), ensure_ascii=False)
print(len(rev), 'english keys')
