"""Draft en->ko card dictionary: top-N English words, part of speech, base form, up to 3 Korean meanings."""
import json, gzip, sys
import wordfreq
sys.stdout.reconfigure(encoding='utf-8')
P, N = sys.argv[1], int(sys.argv[2])
wk = json.load(gzip.open(P + '/wikt_en_index.json.gz', 'rt', encoding='utf-8'))
kr = json.load(gzip.open(P + '/dict/krdict_rev.json.gz', 'rt', encoding='utf-8'))
POS = {'noun': 'n', 'verb': 'v', 'adj': 'a', 'adv': 'r', 'pron': 'pron', 'prep': 'prep', 'conj': 'conj', 'intj': 'intj', 'det': 'det', 'num': 'num'}
out, empty = {}, []
def meanings(w):
    ms = []
    for lv, si, ko, pos in kr.get(w, []):
        if ko not in ms: ms.append(ko)
    for ko in (wk.get(w) or {}).get('ko', []):
        if ko not in ms: ms.append(ko)
    return ms[:3]
for w in wordfreq.top_n_list('en', N):
    if not w.isalpha() and "'" not in w: continue
    e = wk.get(w) or {}
    pos = [POS[p] for p in e.get('pos', []) if p in POS][:2]
    ms = meanings(w)
    lem = [l for l in e.get('lemmas', []) if l != w]
    if lem and not ms:
        out[w] = {'b': lem[0]}
        continue
    if not ms: empty.append(w)
    out[w] = {k: v for k, v in (('p', pos), ('m', ms)) if v}
    if lem: out[w]['b'] = lem[0]
s = json.dumps(out, ensure_ascii=False, separators=(',', ':'))
gzip.open(P + f'/dict/en_ko_{N}.json.gz', 'wt', encoding='utf-8').write(s)
import os
print(N, 'entries', len(out), 'raw', len(s.encode())//1024, 'KB', 'gz', os.path.getsize(P + f'/dict/en_ko_{N}.json.gz')//1024, 'KB', 'no meaning', len(empty))
for w in ['held', 'hold', 'key', 'fuss', 'fussing', 'withdrawal', 'phase', 'sweep', 'swept', 'underneath', 'wherever']:
    print(' ', w, out.get(w))
