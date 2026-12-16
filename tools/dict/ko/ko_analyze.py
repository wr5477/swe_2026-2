"""Find dictionary words in a Korean lyric word, using ko_en.json.gz.

Mirrors app/lib/core/ko_dict.dart; keep the two in step.

  python -I ko_analyze.py <ko_en.json.gz> <word> [<word> ...]
  python -I ko_analyze.py <ko_en.json.gz> @cases.txt      (word<TAB>translation per line)
"""
import gzip
import json
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from hangul import jamo, compose

NOUNISH = {'n', 'pn', 'nu', 'bn'}
PRED = {'v', 'adj', 'av', 'aa'}
OTHER = {'adv', 'det', 'int', 'pt', ''}  # pt: a particle written apart (조차)
POS_RANK = {'pn': 0, 'n': 1, 'v': 1, 'adj': 1, 'adv': 2, 'nu': 2, 'bn': 4, 'av': 5, 'aa': 5, 'det': 3, 'int': 3, '': 6}


class KoDict:
    def __init__(self, path):
        d = json.load(gzip.open(path, 'rt', encoding='utf-8'))
        self.e, self.b, self.r, self.aux = d['e'], d['b'], d['r'], set(d['aux'])
        self.sp = d.get('sp', {})

    def _pred(self, j, aux_only=False):
        """Every way j is a predicate base + ending: (lemma, base_len, label)."""
        out = []
        for k in range(1, len(j) + 1):
            for lemma, cls in self.b.get(j[:k], ()):
                if aux_only and lemma not in self.aux:
                    continue
                lab = self.r[cls].get(j[k:])
                if lab is not None:
                    out.append((lemma, k, lab, cls))
        return out

    def _syllable_end(self, j, k):
        # prefix j[:k] must end on a vowel or final, and the rest must not start with a vowel
        if k == 0 or not ('\u1161' <= j[k - 1] <= '\u11c2'):
            return False
        return k == len(j) or not ('\u1161' <= j[k] <= '\u1175')

    def analyze(self, word):
        """Candidates, best first: dicts with lemma, parts (for display) and score."""
        w = re.sub(r'[^\uac00-\ud7a3]', '', word)
        if not w:
            return []
        j = jamo(w)
        found = {}

        def add(lemma, score, parts, kinds):
            hs = [h for h in self.e.get(lemma, []) if h[0] in kinds]
            if kinds is PRED:
                hs = [h for h in hs if h[0] in ('v', 'adj')] or hs  # the main verb, not its auxiliary use
            if len(parts) == 2 and parts[1] == '다':
                parts = parts[:1]  # the dictionary form itself
            if not hs:
                return
            level = min((h[1] or 4) for h in hs)
            score -= 3 * (level - 1)
            if any(h[0] == 'pn' for h in hs):
                score += 2
            cur = found.get(lemma)
            if cur is None:
                found[lemma] = {'lemma': lemma, 'score': score, 'parts': parts, 'entries': hs}
                return
            # one headword read two ways (참 the noun and 참 the adverb): keep every sense
            if score > cur['score']:
                cur.update(score=score, parts=parts)
            merged = cur['entries'] + [h for h in hs if h not in cur['entries']]
            order = self.e[lemma]
            cur['entries'] = sorted(merged, key=lambda h: next(i for i, x in enumerate(order) if x is h))

        if w in self.sp:
            noun, part = self.sp[w]
            add(noun, 100, [noun] + ([part] if part else []), NOUNISH)
        # verbs / adjectives, with an auxiliary chain such as 써 + 봤지만
        for lemma, k, lab, cls in self._pred(j):
            # 음 makes a noun of the verb (참 = 차 + ㅁ): rare in lyrics, so no bonus
            add(lemma, k * 2 + (2 if lab and lab != '음' else 0), [lemma] + ([lab] if lab else []), PRED)
        for k in range(1, len(j)):
            for lemma, cls in self.b.get(j[:k], ()):
                tail = None
                if cls == 'a':
                    tail = j[k:]
                elif cls == 'c':
                    for link in ('고', '게', '지'):
                        if j[k:].startswith(jamo(link)):
                            tail = j[k + len(jamo(link)):]
                            break
                if not tail:
                    continue
                for aux, k2, lab, _ in self._pred(tail, aux_only=True):
                    if aux == lemma:
                        continue
                    add(lemma, k * 2 + k2 - 1, [lemma, aux] + ([lab] if lab else []), PRED)
        # nouns with particles or the copula, and other words
        for k in range(1, len(j) + 1):
            if not self._syllable_end(j, k):
                continue
            head, rest = compose(j[:k]), j[k:]
            if head not in self.e:
                continue
            if rest in self.r['n']:
                lab = self.r['n'][rest]
                add(head, k * 2 + (1 if rest else 0), [head] + ([lab] if lab else []), NOUNISH)
            if rest in self.r['k']:
                add(head, k * 2 - 1, [head, self.r['k'][rest]], NOUNISH)
            vowel_end = '\u1161' <= j[k - 1] <= '\u1175'
            if vowel_end and rest in self.r['kv']:
                add(head, k * 2 - 2, [head, self.r['kv'][rest]], NOUNISH)
            if rest in self.r['o']:
                add(head, k * 2, [head] + ([self.r['o'][rest]] if rest else []), OTHER)

        if not found:
            self._compound(j, add)

        def rank(c):
            best = min(c['entries'], key=lambda h: (h[1] or 9, POS_RANK.get(h[0], 6)))
            return (-c['score'], len(c['parts']), best[1] or 9, POS_RANK.get(best[0], 6))
        return sorted(found.values(), key=rank)

    def _compound(self, j, add):
        """A compound noun the dictionary lacks, read as two nouns, maybe with particles:
        가죽바지 = 가죽 + 바지, 입꼬린 = 입 + 꼬리 + ㄴ."""
        for k in range(len(j), 0, -1):
            if not self._syllable_end(j, k):
                continue
            lab = self.r['n'].get(j[k:])
            head = compose(j[:k])
            if lab is None or len(head) < 3 or head in self.e:
                continue
            for i in range(len(head) - 2, 0, -1):
                a, b = head[:i], head[i:]
                ma = [h for h in self.e.get(a, []) if h[0] == 'n']
                mb = [h for h in self.e.get(b, []) if h[0] == 'n']
                if ma and mb:
                    self.e[head] = [['n', 0, [ma[0][2][0] + ' + ' + mb[0][2][0]]]]
                    add(head, 0, [a, b] + ([lab] if lab else []), NOUNISH)
                    del self.e[head]
                    return


EN_STOP = set('the a an to of and or be is are was were it i you he she we they my your me him her us them in on at for with as by'.split())


def stem(t):
    """Crude English stem so 'lifted' meets 'lift' and 'coming' meets 'come'."""
    for suf, rep in (('ies', 'y'), ('ing', ''), ('ed', ''), ('es', ''), ('s', '')):
        if t.endswith(suf) and len(t) - len(suf) >= (2 if suf == 'ies' else 3) and not (suf == 's' and t.endswith('ss')):
            t = t[:len(t) - len(suf)] + rep
            if rep == '' and suf in ('ing', 'ed') and len(t) >= 3 and t[-1] == t[-2] and t[-1] not in 'aeiouls':
                t = t[:-1]
            break
    return t[:-1] if len(t) > 3 and t.endswith('e') else t


EN_TOKEN = re.compile(r"[a-z']+")


def pick(cands, translation):
    """Move the candidate and meaning that appear in the line's English translation to the top."""
    if not translation:
        return cands
    words = {stem(t) for t in EN_TOKEN.findall(translation.lower()) if t not in EN_STOP}

    def hits(m):
        if len(EN_TOKEN.findall(m.lower())) > 4:
            return False  # a long definition, not a gloss: its words match by chance
        return any(stem(t) in words for t in EN_TOKEN.findall(m.lower()) if t not in EN_STOP)
    out = []
    for i, c in enumerate(cands):
        best = None
        for hi, h in enumerate(c['entries']):
            for mi, m in enumerate(h[2]):
                if hits(m):
                    best = (hi, mi)
                    break
            if best:
                break
        out.append((0 if best else 1, i, c, best))
    out.sort(key=lambda x: (x[0], x[1]))
    res = []
    for _, _, c, best in out:
        c = dict(c)
        if best:
            hi, mi = best
            hs = [list(h) for h in c['entries']]
            h = hs.pop(hi)
            h[2] = [h[2][mi]] + [m for k, m in enumerate(h[2]) if k != mi]
            c['entries'] = [h] + hs
            c['matched'] = True
        res.append(c)
    return res


def show(c, n=2):
    hs = '; '.join(f"{h[0]} {'/'.join(h[2])}" for h in c['entries'][:n])
    return f"{' + '.join(c['parts'])}  [{hs}]" + ('  ✓번역' if c.get('matched') else '')


if __name__ == '__main__':
    sys.stdout.reconfigure(encoding='utf-8')
    kd = KoDict(sys.argv[1])
    args = sys.argv[2:]
    rows = []
    for a in args:
        if a.startswith('@'):
            for line in open(a[1:], encoding='utf-8'):
                line = line.rstrip('\n')
                if line and not line.startswith('#'):
                    w, _, t = line.partition('\t')
                    rows.append((w, t))
        else:
            rows.append((a, ''))
    for w, t in rows:
        cands = pick(kd.analyze(w), t)
        print(f'{w}' + (f'   ({t})' if t else ''))
        if not cands:
            print('   (없음)')
        for c in cands[:3]:
            print('   ' + show(c))
