"""Ask Gemini to tidy the draft en->ko card dictionary, 100 words per request.

For each word: base form and inflection name, part of speech, and up to 3 short Korean meanings,
most common first, picked from the 한국어기초사전 / Wiktionary candidates or written when missing.

    python refine.py <work dir> <key file>[,<key file>...] [limit | @wordlist]

Reads <work>/en_ko_50000.json.gz (word order = frequency), wikt_en_index.json.gz and
krdict_rev.json.gz. Appends each answered batch to <work>/refined.jsonl, so a stopped run picks up
where it left off. Keys are read from the key files and never printed; when one hits its quota
(HTTP 429) the next is used.
"""
import gzip, json, sys, time, urllib.error, urllib.request

work, key_file = sys.argv[1], sys.argv[2]
arg = sys.argv[3] if len(sys.argv) > 3 else None
# "@file" runs only the words listed in that file, into refined_sample.jsonl (a trial run).
sample = [w.strip() for w in open(arg[1:], encoding='utf-8') if w.strip()] if arg and arg.startswith('@') else None
limit = int(arg) if arg and not sample else None
sys.stdout.reconfigure(encoding='utf-8')
KEYS = [open(k, encoding='utf-8').read().strip() for k in key_file.split(',')]
key_at = 0
# Tried in order; a model that answers 503 (busy) a few times in a row hands over to the next.
MODELS = ['gemini-3.5-flash-lite', 'gemini-3.1-flash-lite', 'gemini-2.5-flash-lite']
model_at = 0
busy = 0
BATCH = 100

draft = json.load(gzip.open(f'{work}/en_ko_50000.json.gz', 'rt', encoding='utf-8'))
wk = json.load(gzip.open(f'{work}/wikt_en_index.json.gz', 'rt', encoding='utf-8'))
kr = json.load(gzip.open(f'{work}/krdict_rev.json.gz', 'rt', encoding='utf-8'))
out_path = f'{work}/refined_sample.jsonl' if sample else f'{work}/refined.jsonl'

SYSTEM = '''You write entries for a pocket English-Korean dictionary that pops up when a learner taps a word in song lyrics.
For every input word return one entry with:
"b": the base form if the word is an inflected form (held -> hold, cries -> cry, better -> good, wolves -> wolf), else "".
"f": the inflection in Korean if "b" is set: 과거형, 과거분사, 과거·과거분사, -ing형, 복수형, 3인칭 단수형, 비교급, 최상급; else "".
"p": the word's most common part of speech in Korean: 명사, 동사, 형용사, 부사, 대명사, 전치사, 접속사, 감탄사, 한정사, 조동사, 수사.
"m": 1 to 3 short Korean meanings, most common sense first, the way a learner's dictionary lists them (a word or short phrase each, no sentences, no brackets). Use the candidate Korean words when they fit; otherwise write your own. For an inflected form, give the meanings of the form itself (held -> 잡았다 is wrong; give 잡다, 쥐다, 유지하다).
For a proper noun, abbreviation or non-word, set "p" to "고유명사" or "약어" and give a short gloss in "m" if there is a common one, else [].
Respond only with JSON: {"word": {"b": "", "f": "", "p": "", "m": ["", ""]}, ...} with every input word as a key.'''


def candidates(w):
    ms = []
    for lv, si, ko, pos in kr.get(w, []):
        if ko not in ms:
            ms.append(ko)
    for ko in (wk.get(w) or {}).get('ko', []):
        if ko not in ms:
            ms.append(ko)
    return ms[:8]


def ask(words):
    lines = []
    for w in words:
        c = candidates(w)
        lines.append(w + ('\t' + ', '.join(c) if c else ''))
    body = {
        'systemInstruction': {'parts': [{'text': SYSTEM}]},
        'contents': [{'role': 'user', 'parts': [{'text': 'word<TAB>candidate Korean meanings\n' + '\n'.join(lines)}]}],
        'generationConfig': {
            'maxOutputTokens': 16000,
            'responseMimeType': 'application/json',
            'thinkingConfig': {'thinkingBudget': 0} if MODELS[model_at].startswith('gemini-2.') else {'thinkingLevel': 'low'},
        },
    }
    req = urllib.request.Request(
        f'https://generativelanguage.googleapis.com/v1beta/models/{MODELS[model_at]}:generateContent',
        data=json.dumps(body).encode(), headers={'x-goog-api-key': KEYS[key_at], 'content-type': 'application/json'})
    with urllib.request.urlopen(req, timeout=120) as r:
        j = json.load(r)
    text = ''.join(p.get('text', '') for p in j['candidates'][0]['content']['parts'])
    return json.loads(text)


done = set()
try:
    for line in open(out_path, encoding='utf-8'):
        done.update(json.loads(line).keys())
except FileNotFoundError:
    pass

todo = [w for w in (sample or draft) if w not in done]
if limit is not None:
    todo = todo[:max(0, limit - len(done))]
print(f'{len(done)} done, {len(todo)} to go')
i = 0
while i < len(todo):
    batch = todo[i:i + BATCH]
    t0 = time.time()
    try:
        got = ask(batch)
    except urllib.error.HTTPError as e:
        wait = 5
        if e.code == 429:
            key_at = (key_at + 1) % len(KEYS)
            wait = 5 if key_at else 60
        elif e.code in (500, 503, 504, 404):
            busy += 1
            if busy >= 3 or e.code == 404:
                model_at, busy = (model_at + 1) % len(MODELS), 0
                wait = 2 if model_at else 30
        print(f'  HTTP {e.code}, key {key_at + 1}, {MODELS[model_at]}, waiting {wait}s')
        time.sleep(wait)
        continue
    except Exception as e:
        print(f'  {type(e).__name__}, retrying')
        time.sleep(5)
        continue
    if not isinstance(got, dict):
        print(f'  answer was a {type(got).__name__}, retrying')
        time.sleep(2)
        continue
    busy = 0
    keep = {w: got[w] for w in batch if isinstance(got.get(w), dict)}
    with open(out_path, 'a', encoding='utf-8') as f:
        f.write(json.dumps(keep, ensure_ascii=False) + '\n')
    print(f'  {i + len(batch)}/{len(todo)}: {len(keep)}/{len(batch)} answered by {MODELS[model_at]} in {time.time() - t0:.1f}s')
    i += BATCH
    time.sleep(2)
