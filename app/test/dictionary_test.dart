import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lyrics_translator/core/dictionary.dart';

/// Word card dictionaries (QA #124). The Korean analyzer must give the same answers as
/// tools/dict/ko/ko_analyze.py: fixtures_ko_dict_expected.json is that script's output for
/// tools/dict/ko/test_lines.txt (regenerate it with export_expected.py after changing either).
void main() {
  late KoDict ko;
  late EnDict en;

  setUpAll(() {
    ko = KoDict.fromJson(decodeDictionary(File('assets/dict/ko_en.json.gz').readAsBytesSync()));
    en = EnDict(decodeDictionary(File('assets/dict/en_ko.json.gz').readAsBytesSync()));
  });

  test('jamo round trip and mid-syllable splits', () {
    for (final w in ['들어', '갔어요', '써봤지만', '꿈이었으면', 'abc 가']) {
      expect(Jamo.compose(Jamo.decompose(w)), w);
    }
    expect(Jamo.decompose('간'), Jamo.decompose('가') + Jamo.decompose('ㄴ'));
  });

  test('Korean analyzer matches the Python build tools', () {
    final rows = jsonDecode(File('test/fixtures_ko_dict_expected.json').readAsStringSync()) as List;
    for (final r in rows) {
      final got = KoDict.pick(ko.analyze(r['word'] as String), r['translation'] as String).take(3).toList();
      final want = r['readings'] as List;
      expect(got.length, want.length, reason: r['word'] as String);
      for (final (i, w) in want.indexed) {
        expect(got[i].lemma, w['lemma'], reason: '${r['word']} #$i');
        expect(got[i].parts, w['parts'], reason: '${r['word']} #$i');
        expect(got[i].senses.first.meanings.first, w['meaning'], reason: '${r['word']} #$i');
        expect(got[i].matched, w['matched'], reason: '${r['word']} #$i');
      }
    }
  });

  test('Korean cards: base forms, endings and the translation decide', () {
    final listen = ko.card('들어', translation: 'Listen to my song')!;
    expect(listen.headword, '듣다');
    expect(listen.parts, ['듣다', '어']);
    expect(listen.matchedTranslation, isTrue);
    expect(ko.card('가지고')!.headword, '가지다'); // not the eggplant
    expect(ko.card('주기도')!.headword, '주다'); // not "week"
    expect(ko.card('써봤지만')!.parts, ['쓰다', '보다', '었 + 지만']);
    expect(ko.card('내가')!.headword, '나');
    expect(ko.card('꿈이었어')!.headword, '꿈');
    expect(ko.card('hello'), isNull);
  });

  test('English cards: base form, contractions, sung -in\'', () {
    final held = en.card('held,')!;
    expect(held.headword, 'hold');
    expect(held.form, isNotNull);
    expect(en.card("fussin'")!.headword, 'fuss');
    expect(en.card("Don't")?.meanings, isNotEmpty);
    expect(en.card("girl's")!.headword, 'girl');
    final key = en.card('key', translation: '너는 내 삶의 열쇠야')!;
    expect(key.meanings.first, '열쇠');
    expect(key.matchedTranslation, isTrue);
  });

  test('Korean meanings found in a translation', () {
    expect(koreanMeaningIn('잡다', '손을 잡고 걸었어'), isTrue);
    expect(koreanMeaningIn('호들갑 떨다', '왜 그렇게 호들갑이야'), isTrue);
    expect(koreanMeaningIn('관', '공원에 갔어'), isFalse);
  });

  test('English stems meet', () {
    expect(stemEnglish('lifted'), stemEnglish('lift'));
    expect(stemEnglish('coming'), stemEnglish('come'));
    expect(stemEnglish('running'), stemEnglish('run'));
    expect(stemEnglish('cries'), stemEnglish('cry'));
  });
}
