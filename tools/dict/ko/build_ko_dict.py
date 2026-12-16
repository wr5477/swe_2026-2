"""Build the Korean -> English card dictionary (ko_en.json.gz) from 한국어기초사전.

No AI: meanings are the dictionary's own English equivalents.

  python -I build_ko_dict.py <krdict_json.zip> <out.json.gz> [en_ko_card.json.gz]

The English card dictionary only tells loanwords (피아노 = piano) from romanizations.

The file holds what the app needs to find a lyric word's base form and show it:
  e: lemma -> [[pos, level, [meaning, ...]], ...]   homonyms, easiest first
  b: base (jamo) -> [[lemma, class], ...]          how predicates look before an ending
  r: class -> {rest (jamo): label}                 endings / particles that may follow
The analyzer (ko_analyze.py here, lib/core/ko_dict.dart in the app) splits a word
into base + rest and keeps the splits found in both tables.
"""
import collections
import gzip
import json
import re
import sys
import zipfile

import os
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from hangul import (jamo, compose, parts, make, is_syllable, A, AE, YAE, EO, E,
                    YEO, O, WA, WAE, OE, U, WO, EU, I, T_L, L_IEUNG)

POS = {'명사': 'n', '대명사': 'pn', '수사': 'nu', '의존 명사': 'bn', '동사': 'v',
       '형용사': 'adj', '보조 동사': 'av', '보조 형용사': 'aa', '부사': 'adv',
       '관형사': 'det', '감탄사': 'int', '조사': 'pt', '어미': 'end', '접사': 'af',
       '품사 없음': ''}
PRED = {'v', 'adj', 'av', 'aa'}
LEVEL = {'초급': 1, '중급': 2, '고급': 3}


def L(x):
    return x if isinstance(x, list) else [x]


def feats(fs):
    d = collections.defaultdict(list)
    for f in L(fs):
        if isinstance(f, dict) and 'att' in f and 'val' in f:
            d[f['att']].append(f['val'])
    return d


# ---- English meanings -------------------------------------------------------

_RR_L = ['g', 'kk', 'n', 'd', 'tt', 'r', 'm', 'b', 'pp', 's', 'ss', '', 'j', 'jj', 'ch', 'k', 't', 'p', 'h']
_RR_V = ['a', 'ae', 'ya', 'yae', 'eo', 'e', 'yeo', 'ye', 'o', 'wa', 'wae', 'oe', 'yo', 'u', 'wo', 'we', 'wi', 'yu', 'eu', 'ui', 'i']
_RR_T = ['', 'k', 'k', 'k', 'n', 'n', 'n', 't', 'l', 'k', 'm', 'l', 'l', 'l', 'p', 'l', 'm', 'p', 'p', 't', 't', 'ng', 't', 't', 'k', 't', 'p', 't']


def romanize(s):
    out = []
    for c in s:
        if is_syllable(c):
            l, v, t = parts(c)
            out.append(_RR_L[l] + _RR_V[v] + _RR_T[t])
    return ''.join(out)


def _squash(s):
    return re.sub(r'[^a-z]', '', s.lower())


EN_WORDS = set()  # filled in main(): an English word is never a romanization (피아노 = piano)

# common words the dictionary gives no English equivalent for
OVERRIDE = {
    '너': ['you'], '그': ['he', 'that'], '그것': ['that', 'it'], '그거': ['that', 'it'], '이것': ['this'],
    '이거': ['this'], '저것': ['that'], '누구': ['who', 'someone'], '그대': ['you (poetic)'],
    '걔': ['that kid'], '얘': ['this kid'], '그래': ['so', 'yes', 'okay'], '그래서': ['so', 'therefore'],
    '그래도': ['still', 'even so'], '그러나': ['but', 'however'], '그런데': ['but', 'by the way'],
    '그럼': ['then', 'of course'], '그렇게': ['like that', 'so'], '그러면': ['then', 'if so'],
    '그런': ['such', 'like that'], '누가': ['who'], '귀하': ['you (formal)'], '그러니': ['so', 'since that is so'],
    '그러고': ['and then'], '그러다가': ['and then', 'while doing so'], '그러면서': ['while doing so'],
}


# grammar words whose only English is a long explanation: (lemma, pos) -> short gloss
OVERRIDE_POS = {
    ('수', 'bn'): ['way', 'possibility'], ('것', 'bn'): ['thing', 'one', 'fact'], ('거', 'bn'): ['thing', 'one'],
    ('데', 'bn'): ['place', 'case'], ('바람', 'bn'): ['because of'], ('때문', 'bn'): ['because of'],
    ('줄', 'bn'): ['how to', 'that'], ('적', 'bn'): ['time (experience)'], ('뿐', 'bn'): ['only'],
    ('척', 'bn'): ['pretending'], ('체', 'bn'): ['pretending'], ('대로', 'bn'): ['as', 'the way that'],
    ('만큼', 'bn'): ['as much as'], ('듯', 'bn'): ['as if'], ('듯이', 'bn'): ['as if'], ('김', 'bn'): ['while at it'],
    ('싶다', 'aa'): ['want to'], ('보다', 'av'): ['try'], ('주다', 'av'): ['do for someone'],
    ('드리다', 'av'): ['do for someone (polite)'], ('지다', 'av'): ['become', 'get'],
    ('버리다', 'av'): ['end up', 'completely'], ('놓다', 'av'): ['in advance'], ('두다', 'av'): ['keep', 'in advance'],
    ('내다', 'av'): ['through to the end'], ('가지다', 'av'): ['having done', 'and then'],
    ('갖다', 'av'): ['having done', 'and then'], ('대다', 'av'): ['keep doing'], ('나다', 'av'): ['finish doing'],
    ('나가다', 'av'): ['keep doing'], ('들다', 'av'): ['set about'], ('계시다', 'av'): ['be doing (polite)'],
    ('못하다', 'aa'): ['cannot', 'fall short of'], ('하다', 'av'): ['make (someone) do'],
    ('하다', 'aa'): ['indeed'], ('있다', 'av'): ['be doing'], ('있다', 'aa'): ['be doing'],
    ('않다', 'av'): ['not'], ('않다', 'aa'): ['not'], ('먹다', 'av'): ['end up (badly)'],
    ('오다', 'av'): ['keep doing (until now)'], ('가다', 'av'): ['keep doing (on and on)'],
}


def looks_romanized(en, ko):
    """krdict writes the romanized headword when English has no equivalent."""
    e = _squash(en)
    if e == _squash(romanize(ko)) and len(e) <= 4:
        return True  # su, uri, mal, han: a real English word only by accident
    if en.strip().lower() in EN_WORDS:
        return False
    if not e or not re.fullmatch(r"[a-z\- ']+", en.strip().lower()):
        return False
    r = _squash(romanize(ko))
    if not r:
        return False
    if e == r:
        return True
    # sound changes make exact matching miss: compare loosely
    return e[:2] == r[:2] and abs(len(e) - len(r)) <= 3 and len(set(e) ^ set(r)) <= 3


def meanings(senses, lemma, limit=3):
    out, seen, defs = [], set(), []
    head = lemma.strip('-')
    for s in L(senses):
        for q in L(s.get('Equivalent', [])):
            f = feats(q.get('feat', []))
            if f.get('language', [''])[0] != '영어':
                continue
            if f.get('definition'):
                defs.append(f['definition'][0].strip())
            for m in re.split(r'[;,]', (f.get('lemma') or [''])[0]):
                m = re.sub(r'\s+', ' ', m).strip().strip('.')
                if not m or looks_romanized(m, head) or m.startswith('('):
                    continue
                if len(m) > 40:
                    continue
                k = m.lower()
                if k not in seen:
                    seen.add(k)
                    out.append(m)
                if len(out) >= limit:
                    return out
    if not out and defs:
        d = defs[0]
        head_gloss = d.split(':', 1)[0].strip()
        if ':' in d and 0 < len(head_gloss) <= 30:
            return [head_gloss]
        if len(d) > 90:
            d = d[:87].rsplit(' ', 1)[0] + '…'
        out = [d]
    return out


# ---- endings -----------------------------------------------------------------
# Written with their linking vowel; tables store what follows the base.
C_FIN = '''고 고요 고는 고도 고서 곤 지 지요 죠 지만 지만요 지도 지는 진 지마 게 게요 게끔 기 기에 기로 기는
긴 기도 기만 기를 기가 길래 다 다가 다가도 다고 다고요 다며 다면 다면서 다는 다니 단 대 대요 던 던데 던데요
던가 던지 더라 더라도 더라고 더라고요 더니 더군 네 네요 는 는데 는데요 는데도 는지 는지도 는가 는구나 는군 는군요
는다 는다고 는다면 는대 는대요 는걸 니 나 나요 냐 느냐 잖아 잖아요 자 자고 자마자 거나 거든 거든요 건 건데 도록
듯 듯이 든지 든 구나 군 군요 습니다 습니까 습니다만 거야 거예요 걸 겠다
기보단 기보다 기보다는 게도 게는 게만 고파 고파요 고프다 고픈 고픈데 고픈데요 고프면 고플 고팠어 고팠던'''.split()
U_FIN = '''으니 으니까 으니깐 으면 으면서 으며 으면은 으러 으려고 으려면 으려 은 은데 은데요 은지 은가 은걸 은들 을 을까
을까요 을게 을게요 을래 을래요 을걸 을지 을수록 을테니 을거야 음 읍시다 으세요 으셔요 으십시오 으라 으라고
으래 으렴 은다 은대 은다고 은다면 읍니다 읍니까'''.split()
A_FIN = '''어 어요 어서 어서요 어도 어도요 어야 어야지 어야죠 어라 어다가 어야만 어서야'''.split()
C_NOPRE = {'겠다'}  # listed only for '겠' handling below

PARTICLES = '''가 이 는 은 를 을 ㄴ ㄹ 의 에 에서 에게 에게서 한테 한테서 께 께서 로 으로 와 과 랑 이랑 하고 도 만 까지 부터
조차 마저 처럼 보다 같이 마다 밖에 뿐 대로 만큼 만치 이나 나 이든 든 든지 이든지 이라도 라도 야 아 여 이여 요 이요
들 에다 에다가 으로서 로서 으로써 로써 으로부터 로부터 이야말로 야말로 커녕 은커녕 는커녕 치고 이란 란 이라고 라고
서 보단 보다는 나마 이나마'''.split()  # 서: 거리서 (에서)
PART_HEAD = '에서 에게 한테 까지 부터 으로 로 에 와 과 랑 이랑 하고 처럼 만 들 보다 마다 밖에 만큼 조차 마저'.split()
PART_TAIL = '는 은 ㄴ 도 만 요 까지 을 를 이 가 의 에 에서 에게 한테 처럼 보다 하고 랑'.split()  # ㄴ: 결국엔, 에선

AUX = {'보다', '주다', '버리다', '있다', '없다', '싶다', '가다', '오다', '놓다', '두다', '내다', '지다',
       '대다', '않다', '말다', '계시다', '드리다', '못하다', '하다', '되다', '척하다', '체하다', '듯하다', '뻔하다'}

# spoken contractions the tables cannot see: word -> [noun, particle]
SPECIAL = {
    '내가': ['나', '가'], '네가': ['너', '가'], '니가': ['너', '가'], '제가': ['저', '가'],
    '내': ['나', '의'], '네': ['너', '의'], '니': ['너', '의'], '제': ['저', '의'],
    '뭘': ['뭐', '를'], '뭔': ['뭐', 'ㄴ'], '걸': ['것', '을'], '건': ['것', '은'], '게': ['것', '이'],
    '거': ['것', ''], '그건': ['그것', '은'], '이건': ['이것', '은'], '저건': ['저것', '은'],
    '그걸': ['그것', '을'], '이걸': ['이것', '을'], '저걸': ['저것', '을'], '그게': ['그것', '이'],
    '이게': ['이것', '이'], '내게': ['나', '에게'], '네게': ['너', '에게'], '제게': ['저', '에게'], '저게': ['저것', '이'], '누가': ['누구', '가'], '얜': ['이 아이', '는'],
}

ADV_FIRST = ['참', '안', '정말', '진짜', '제일', '다']

# irregular forms the dictionary does not list: 하지 마, 돼
MANUAL_BASES = [('말다', '마', 'a'), ('되다', '돼', 'a'), ('하다', '해', 'a'), ('집어치우다', '집어쳐', 'a'),
                ('놓다', '놔', 'a'), ('아니다', '아니여', 'a')]

YO = jamo('요')
EU_J, EO_J = jamo('으'), jamo('어')


def strip_link(word, link):
    j = jamo(word)
    assert j.startswith(link), (word, link)
    return j[len(link):]


def build_rest():
    c = {jamo(x): x for x in C_FIN if x != '겠다'}
    u = {strip_link(x, EU_J): x for x in U_FIN}
    a = {strip_link(x, EO_J): x for x in A_FIN}
    # after a consonant-final pre-final (었, 겠): consonant forms of every ending
    after_c = dict(c)
    after_c.update({jamo(x): x for x in U_FIN})
    after_c.update({jamo(x): x for x in A_FIN})
    after_c_full = dict(after_c)
    for r, lab in after_c.items():
        after_c_full[jamo('겠') + r] = '겠 + ' + lab
    # 겠 after the bare stem
    for r, lab in after_c.items():
        c[jamo('겠') + r] = '겠 + ' + lab
    # past: 어/아 form + ㅆ
    for r, lab in after_c_full.items():
        a[jamo('ㅆ') + r] = '었 + ' + lab
    # 었었 (past perfect): 행복했었던, 갔었지
    for r, lab in after_c_full.items():
        a[jamo('ㅆ') + jamo('었') + r] = '었 + 었 + ' + lab
    # honorific 시: 가시다, 가세요, 가셨어요
    after_si = dict(c)
    after_si.update(u)
    si = {}
    for r, lab in after_si.items():
        si[jamo('시') + r] = '시 + ' + lab
    for r, lab in a.items():
        si[jamo('셔') + r] = '시 + ' + lab
    si[jamo('세요')] = '세요'
    u.update(si)
    # ㄹ-dropping base (사 for 살다): endings that make ㄹ drop
    d = {r: lab for r, lab in u.items()
         if r[:1] in (jamo('ㄴ'), jamo('ㄹ'), jamo('ㅂ')) or compose(r)[:1] in ('니', '시', '세', '셔', '오')}
    d.update({r: lab for r, lab in c.items() if compose(r)[:1] in ('는', '네', '니', '나', '냐', '느')})
    # nouns: particles, particle pairs, copula
    n = {'': ''}
    for p in PARTICLES:
        n[jamo(p)] = p
    for h in PART_HEAD:
        for t in PART_TAIL:
            if h != t:
                n[jamo(h + t)] = h + ' + ' + t
    for p in list(PARTICLES):
        n.setdefault(jamo('들' + p), '들 + ' + p)
        n.setdefault(jamo(p + '요'), p + ' + 요')
    for h in PART_HEAD:
        for t in PART_TAIL:
            n.setdefault(jamo('들' + h + t), '들 + ' + h + ' + ' + t)
    cop = {}
    i_j = jamo('이')
    for r, lab in list(c.items()) + list(u.items()):
        cop[i_j + r] = '이다 + ' + lab
    for x in ['이라', '이야', '이에요', '이라서', '이라도', '이라고', '이라면', '이란', '이래', '이여', '이지', '이니까']:
        cop[jamo(x)] = '이다 + ' + x[1:]
    for r, lab in after_c_full.items():
        cop[jamo('이었') + r] = '이다 + 었 + ' + lab
        cop[jamo('이었었') + r] = '이다 + 었 + 었 + ' + lab
    copv = {}
    for x in ['라', '야', '예요', '라서', '라도', '라고', '라면', '란', '래', '여', '지', '지만', '고', '죠', '네', '니까', '면', '잖아', '잖아요', '던']:
        copv[jamo(x)] = '이다 + ' + x
    for r, lab in after_c_full.items():
        copv[jamo('였') + r] = '이다 + 었 + ' + lab
        copv[jamo('였었') + r] = '이다 + 었 + 었 + ' + lab
    for r, lab in u.items():
        if r[:1] in (jamo('ㄴ'), jamo('ㄹ')):
            copv[r] = '이다 + ' + lab
    other = {'': '', jamo('요'): '요', jamo('도'): '도', jamo('는'): '는', jamo('만'): '만', jamo('은'): '은',
             jamo('이'): '이', jamo('가'): '가', jamo('을'): '을', jamo('를'): '를'}
    # 하지 said as 치 (익숙치, 편치 않아): after the stem of a 하다 word without 하
    h = {jamo(x): '지' + x[1:] for x in ['치', '치도', '치는', '치만', '치가', '치요']}
    return {'c': c, 'u': u, 'a': a, 'd': d, 'n': n, 'k': cop, 'kv': copv, 'o': other, 'h': h}


# ---- predicate bases ----------------------------------------------------------

def rule_bases(stem):
    """(base, class) pairs a regular predicate stem takes before endings."""
    out = set()
    if not stem or not all(is_syllable(c) for c in stem):
        return out
    pre, last = stem[:-1], stem[-1]
    l, v, t = parts(last)
    out.add((jamo(stem), 'c'))
    if t == 0:
        out.add((jamo(stem), 'u'))
    elif t == T_L:
        out.add((jamo(stem), 'u'))  # 살면, 살려고
        out.add((jamo(pre + make(l, v, 0)), 'd'))  # 사는, 산, 삽니다
    else:
        out.add((jamo(stem) + EU_J, 'u'))
    # 어/아 form
    if last == '하':
        out.add((jamo(pre + '해'), 'a'))
        out.add((jamo(pre + '하여'), 'a'))
    elif t:
        bright = v in (A, O)
        out.add((jamo(stem + ('아' if bright else '어')), 'a'))
    else:
        if v in (A, EO, YEO, AE, E, YAE):
            out.add((jamo(stem), 'a'))
            if v in (AE, E):
                out.add((jamo(stem + '어'), 'a'))
        elif v == O:
            out.add((jamo(pre + make(l, WA)), 'a'))
            out.add((jamo(stem + '아'), 'a'))
        elif v == U:
            out.add((jamo(pre + make(l, WO)), 'a'))
            out.add((jamo(stem + '어'), 'a'))
        elif v == I:
            out.add((jamo(pre + make(l, YEO)), 'a'))
            out.add((jamo(stem + '어'), 'a'))
        elif v == OE:
            out.add((jamo(pre + make(l, WAE)), 'a'))
            out.add((jamo(stem + '어'), 'a'))
        elif v == EU:
            bright = bool(pre) and parts(pre[-1])[1] in (A, O)
            out.add((jamo(pre + make(l, A if bright else EO)), 'a'))
            if last == '르' and pre:
                pl, pv, pt = parts(pre[-1])
                if pt == 0:
                    out.add((jamo(pre[:-1] + make(pl, pv, T_L) + ('라' if pv in (A, O) else '러')), 'a'))
        else:
            out.add((jamo(stem + '어'), 'a'))
    return out


def form_bases(stem, forms):
    """Bases read from the dictionary's own conjugated forms (irregulars)."""
    out = set()
    for f in forms:
        f = f.strip()
        if not f or ' ' in f or not all(is_syllable(c) for c in f):
            continue
        last = parts(f[-1])
        if f.endswith('니') and len(f) > 1:
            out.add((jamo(f[:-1]), 'u'))
        elif f.endswith('는') and len(f) > 1:
            b = f[:-1]
            out.add((jamo(b), 'c' if b == stem else 'd'))
        elif f.endswith('니다') or f.endswith('니까'):
            continue
        elif last[2] == 4 and len(f) >= 1:  # final ㄴ: 고운, 그런
            out.add((jamo(f[:-1] + make(last[0], last[1], 0)), 'u'))
        elif last[2] == 0 and last[1] in (A, EO, WA, WO, YEO, AE, WAE, E, YAE):
            out.add((jamo(f), 'a'))
    return out


# ---- main -----------------------------------------------------------------------

def main(src, dst, en_card=None):
    en = json.load(gzip.open(en_card, 'rt', encoding='utf-8')) if en_card else {}
    EN_WORDS.update(en.keys())
    z = zipfile.ZipFile(src)
    entries = collections.defaultdict(list)  # lemma -> [(level, homonym, pos, meanings)]
    forms = collections.defaultdict(list)
    for name in sorted(z.namelist()):
        if not name.endswith('.json'):
            continue
        for e in L(json.load(z.open(name))['LexicalResource']['Lexicon']['LexicalEntry']):
            f = feats(e.get('feat', []))
            if f.get('lexicalUnit', [''])[0] != '단어':
                continue
            lemma = feats([x for l in L(e['Lemma']) for x in L(l.get('feat', []))])['writtenForm'][0].strip()
            pos = POS.get(f.get('partOfSpeech', ['품사 없음'])[0], '')
            if pos in ('end', 'af'):
                continue  # endings and affixes are handled by the analyzer's tables
            lv = LEVEL.get(f.get('vocabularyLevel', [''])[0], 0)
            hom = int((f.get('homonym_number') or ['0'])[0] or 0)
            ms = meanings(e.get('Sense', []), lemma)
            if lemma in OVERRIDE and (not ms or len(ms[0]) > 40):
                ms = OVERRIDE[lemma]
            if (lemma, pos) in OVERRIDE_POS and (not ms or len(ms[0]) > 40):
                ms = OVERRIDE_POS[(lemma, pos)]
            if not ms:
                continue
            entries[lemma].append((lv or 9, hom, pos, ms))
            for wf in L(e.get('WordForm', [])):
                wf = feats(wf.get('feat', []))
                if wf.get('type', [''])[0] == '활용' and wf.get('writtenForm'):
                    forms[lemma].append(wf['writtenForm'][0])

    out_e = {}
    for lemma, hs in entries.items():
        hs.sort(key=lambda h: (h[0], h[1]))
        out_e[lemma] = [[h[2], h[0] if h[0] != 9 else 0, h[3]] for h in hs]
    # words lyrics use as adverbs far more than as nouns (참 좋아, 안 돼, 정말 싫어)
    for w in ADV_FIRST:
        hs = out_e.get(w, [])
        out_e[w] = [h for h in hs if h[0] == 'adv'] + [h for h in hs if h[0] != 'adv']
    for h in out_e.get('참', []):
        if h[0] == 'adv':
            h[2] = ['really', 'very'] + [m for m in h[2] if m not in ('really', 'very')]
    # loanwords 한국어기초사전 lacks (아이라이너, 재킷): read the English card dictionary backwards
    back = collections.defaultdict(list)
    for word, c in en.items():
        if c.get('b') or c.get('p') != '명사' or not re.fullmatch(r'[a-z]+', word):
            continue
        for m in c.get('m', [])[:2]:
            if re.fullmatch(r'[가-힣]{2,}', m) and m not in out_e and len(back[m]) < 3:
                back[m].append(word)
    for ko, words in back.items():
        out_e[ko] = [['n', 0, words]]
    print(f'{len(back)} nouns from the English card dictionary')

    bases = collections.defaultdict(set)
    for lemma, hs in out_e.items():
        if not lemma.endswith('다') or not any(h[0] in PRED for h in hs):
            continue
        stem = lemma[:-1]
        for b, cls in rule_bases(stem) | form_bases(stem, forms.get(lemma, [])):
            bases[b].add((lemma, cls))
        if stem.endswith('하') and len(stem) > 1:
            bases[jamo(stem[:-1])].add((lemma, 'h'))
    for lemma, base, cls in MANUAL_BASES:
        bases[jamo(base)].add((lemma, cls))
    # copula is the particle 이다 in the dictionary: handled by the noun tables
    out_b = {b: sorted([list(x) for x in v]) for b, v in bases.items()}

    rest = build_rest()
    data = {'v': 1, 'e': out_e, 'b': out_b, 'r': rest, 'aux': sorted(AUX), 'sp': SPECIAL}
    raw = json.dumps(data, ensure_ascii=False, separators=(',', ':')).encode('utf-8')
    with gzip.open(dst, 'wb', compresslevel=9) as fh:
        fh.write(raw)
    n_pred = sum(1 for k, hs in out_e.items() if any(h[0] in PRED for h in hs))
    print(f'{len(out_e)} headwords ({n_pred} verbs/adjectives), {len(out_b)} bases, '
          f'rest tables {[(k, len(v)) for k, v in rest.items()]}')
    import os
    print(f'{len(raw) // 1024} KB raw, {os.path.getsize(dst) // 1024} KB gzip')


if __name__ == '__main__':
    main(sys.argv[1], sys.argv[2], sys.argv[3] if len(sys.argv) > 3 else None)
