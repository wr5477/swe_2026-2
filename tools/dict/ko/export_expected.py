"""Write the analyzer's answers for test_lines.txt, for the app's Dart test to compare against.

  python -I export_expected.py <ko_en.json.gz> <out.json>
"""
import json
import os
import sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from ko_analyze import KoDict, pick

kd = KoDict(sys.argv[1])
here = os.path.dirname(os.path.abspath(__file__))
rows = []
for line in open(os.path.join(here, 'test_lines.txt'), encoding='utf-8'):
    if line.startswith('#') or not line.strip():
        continue
    ko, en = line.rstrip('\n').split('\t')
    for w in ko.split():
        c = pick(kd.analyze(w), en)
        rows.append({'word': w, 'translation': en,
                     'readings': [{'lemma': x['lemma'], 'parts': x['parts'], 'meaning': x['entries'][0][2][0],
                                   'matched': bool(x.get('matched'))} for x in c[:3]]})
json.dump(rows, open(sys.argv[2], 'w', encoding='utf-8'), ensure_ascii=False, indent=1)
print(len(rows), 'words')
