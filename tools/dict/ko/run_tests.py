"""Analyze every word of test_lines.txt and print the card's first guess (and the runner-up)."""
import os
import sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from ko_analyze import KoDict, pick, show

sys.stdout.reconfigure(encoding='utf-8')
kd = KoDict(sys.argv[1])
here = os.path.dirname(os.path.abspath(__file__))
tot = none = 0
for line in open(os.path.join(here, 'test_lines.txt'), encoding='utf-8'):
    if line.startswith('#') or not line.strip():
        continue
    ko, en = line.rstrip('\n').split('\t')
    print('■', ko, '|', en)
    for w in ko.split():
        tot += 1
        c = pick(kd.analyze(w), en)
        if not c:
            none += 1
            print('   ', w, '→ (없음)')
            continue
        print('   ', w, '→', show(c[0], 1), ('   / 2위 ' + ' + '.join(c[1]['parts']) if len(c) > 1 else ''))
print('words', tot, 'none', none)
