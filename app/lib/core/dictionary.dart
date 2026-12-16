import 'dart:convert';
import 'dart:io' show gzip;

/// Word cards for lyric words (QA #124): English -> Korean and Korean -> English.
///
/// Both dictionaries are built offline by tools/dict and shipped as gzip JSON in
/// assets/dict. The Korean analyzer mirrors tools/dict/ko/ko_analyze.py; change the
/// two together (tools/dict/ko/test_lines.txt is the shared check).

/// What a word card shows.
class DictCard {
  /// The word as tapped, without punctuation.
  final String word;

  /// Dictionary form: 듣다 for 들어, hold for held.
  final String headword;

  /// How a Korean word is built: [듣다, 어] for 들어; empty for English.
  final List<String> parts;

  /// English inflection of the tapped word, in Korean: 과거·과거분사 for held.
  final String? form;

  /// Part of speech code (Korean dictionary) or label (English dictionary).
  final String pos;
  final List<String> meanings;

  /// The first meaning is one the line's translation uses.
  final bool matchedTranslation;

  /// Other readings of the same word: (headword, first meaning).
  final List<(String, String)> others;

  const DictCard({
    required this.word,
    required this.headword,
    required this.parts,
    this.form,
    required this.pos,
    required this.meanings,
    this.matchedTranslation = false,
    this.others = const [],
  });
}

/// Decodes a gzip JSON dictionary asset. Run it off the main isolate: the files are a few MB.
Map<String, dynamic> decodeDictionary(List<int> gz) => jsonDecode(utf8.decode(gzip.decode(gz))) as Map<String, dynamic>;

// ───────────────────────────── Hangul jamo ─────────────────────────────

/// Words are compared as conjoining jamo so they can be split mid-syllable: 간 = 가 + ᆫ.
class Jamo {
  static const _sBase = 0xAC00, _lBase = 0x1100, _vBase = 0x1161, _tBase = 0x11A7;
  static const _nV = 21, _nT = 28;
  static const _compatFinal = {
    'ㄱ': 1, 'ㄲ': 2, 'ㄳ': 3, 'ㄴ': 4, 'ㄵ': 5, 'ㄶ': 6, 'ㄷ': 7, 'ㄹ': 8, 'ㄺ': 9, 'ㄻ': 10, 'ㄼ': 11, 'ㄽ': 12,
    'ㄾ': 13, 'ㄿ': 14, 'ㅀ': 15, 'ㅁ': 16, 'ㅂ': 17, 'ㅄ': 18, 'ㅅ': 19, 'ㅆ': 20, 'ㅇ': 21, 'ㅈ': 22, 'ㅊ': 23,
    'ㅋ': 24, 'ㅌ': 25, 'ㅍ': 26, 'ㅎ': 27,
  };
  static final _finalCompat = {for (final e in _compatFinal.entries) e.value: e.key};

  static bool isSyllable(int c) => c >= 0xAC00 && c <= 0xD7A3;
  static bool isVowel(int c) => c >= 0x1161 && c <= 0x1175;
  static bool isFinal(int c) => c >= 0x11A8 && c <= 0x11C2;

  static String decompose(String s) {
    final out = StringBuffer();
    for (final r in s.runes) {
      if (isSyllable(r)) {
        final i = r - _sBase;
        out.writeCharCode(_lBase + i ~/ (_nV * _nT));
        out.writeCharCode(_vBase + (i % (_nV * _nT)) ~/ _nT);
        final t = i % _nT;
        if (t != 0) out.writeCharCode(_tBase + t);
      } else if (_compatFinal[String.fromCharCode(r)] case final t?) {
        out.writeCharCode(_tBase + t);
      } else {
        out.writeCharCode(r);
      }
    }
    return out.toString();
  }

  static String compose(String j) {
    final c = j.runes.toList();
    final out = StringBuffer();
    var i = 0;
    while (i < c.length) {
      if (c[i] >= 0x1100 && c[i] <= 0x1112 && i + 1 < c.length && isVowel(c[i + 1])) {
        final l = c[i] - _lBase, v = c[i + 1] - _vBase;
        var t = 0;
        if (i + 2 < c.length && isFinal(c[i + 2])) {
          t = c[i + 2] - _tBase;
          i++;
        }
        out.writeCharCode(_sBase + (l * _nV + v) * _nT + t);
        i += 2;
      } else if (isFinal(c[i])) {
        out.write(_finalCompat[c[i] - _tBase]);
        i++;
      } else {
        out.writeCharCode(c[i]);
        i++;
      }
    }
    return out.toString();
  }
}

// ───────────────────────────── Korean -> English ─────────────────────────────

/// One homonym: part of speech code, level (1 easy .. 3 hard, 0 none) and English meanings.
typedef KoSense = ({String pos, int level, List<String> meanings});

/// A reading of a lyric word: the headword, how the word is built, and its senses.
class KoCandidate {
  final String lemma;
  final List<String> parts;
  final List<KoSense> senses;
  final int score;
  final bool matched;
  const KoCandidate(this.lemma, this.parts, this.senses, this.score, {this.matched = false});
}

class KoDict {
  static const _nounish = {'n', 'pn', 'nu', 'bn'};
  static const _pred = {'v', 'adj', 'av', 'aa'};
  static const _other = {'adv', 'det', 'int', 'pt', ''}; // pt: a particle written apart (조차)
  static const _posRank = {'pn': 0, 'n': 1, 'v': 1, 'adj': 1, 'adv': 2, 'nu': 2, 'bn': 4, 'av': 5, 'aa': 5, 'det': 3, 'int': 3, '': 6};
  static final _links = [for (final l in ['고', '게', '지']) Jamo.decompose(l)];

  final Map<String, List<KoSense>> entries;
  final Map<String, List<(String, String)>> bases;
  final Map<String, Map<String, String>> rests;
  final Set<String> aux;
  final Map<String, (String, String)> special;

  KoDict._(this.entries, this.bases, this.rests, this.aux, this.special);

  factory KoDict.fromJson(Map<String, dynamic> d) {
    final e = <String, List<KoSense>>{};
    (d['e'] as Map<String, dynamic>).forEach((k, v) {
      e[k] = [
        for (final h in v as List)
          (pos: h[0] as String, level: h[1] as int, meanings: [for (final m in h[2] as List) m as String])
      ];
    });
    final b = <String, List<(String, String)>>{};
    (d['b'] as Map<String, dynamic>).forEach((k, v) {
      b[k] = [for (final x in v as List) (x[0] as String, x[1] as String)];
    });
    final r = <String, Map<String, String>>{};
    (d['r'] as Map<String, dynamic>).forEach((k, v) => r[k] = (v as Map<String, dynamic>).cast<String, String>());
    final sp = <String, (String, String)>{};
    ((d['sp'] ?? {}) as Map<String, dynamic>).forEach((k, v) => sp[k] = ((v as List)[0] as String, v[1] as String));
    return KoDict._(e, b, r, {for (final a in d['aux'] as List) a as String}, sp);
  }

  static final _nonHangul = RegExp(r'[^가-힣]');

  /// Every way `j` is a predicate base + ending: (lemma, base length, label).
  List<(String, int, String)> _predicates(String j, {bool auxOnly = false}) {
    final out = <(String, int, String)>[];
    for (var k = 1; k <= j.length; k++) {
      for (final (lemma, cls) in bases[j.substring(0, k)] ?? const <(String, String)>[]) {
        if (auxOnly && !aux.contains(lemma)) continue;
        final lab = rests[cls]?[j.substring(k)];
        if (lab != null) out.add((lemma, k, lab));
      }
    }
    return out;
  }

  /// Readings of a lyric word, best first.
  List<KoCandidate> analyze(String word) {
    final w = word.replaceAll(_nonHangul, '');
    if (w.isEmpty) return const [];
    final j = Jamo.decompose(w);
    final found = <String, KoCandidate>{};

    void add(String lemma, int score, List<String> parts, Set<String> kinds) {
      var hs = [for (final h in entries[lemma] ?? const <KoSense>[]) if (kinds.contains(h.pos)) h];
      if (identical(kinds, _pred)) {
        // the main verb, not its auxiliary use
        final main = [for (final h in hs) if (h.pos == 'v' || h.pos == 'adj') h];
        if (main.isNotEmpty) hs = main;
      }
      if (parts.length == 2 && parts[1] == '다') parts = parts.sublist(0, 1);
      if (hs.isEmpty) return;
      final level = hs.map((h) => h.level == 0 ? 4 : h.level).reduce((a, b) => a < b ? a : b);
      score -= 3 * (level - 1);
      if (hs.any((h) => h.pos == 'pn')) score += 2;
      final cur = found[lemma];
      if (cur == null) {
        found[lemma] = KoCandidate(lemma, parts, hs, score);
      } else {
        // one headword read two ways (참 the noun and 참 the adverb): keep every sense, in the dictionary's order
        final order = entries[lemma]!;
        final merged = [...cur.senses, for (final h in hs) if (!cur.senses.any((x) => identical(x.meanings, h.meanings))) h]
          ..sort((x, y) => order.indexWhere((o) => identical(o.meanings, x.meanings)).compareTo(order.indexWhere((o) => identical(o.meanings, y.meanings))));
        found[lemma] = score > cur.score ? KoCandidate(lemma, parts, merged, score) : KoCandidate(cur.lemma, cur.parts, merged, cur.score);
      }
    }

    if (special[w] case (final noun, final part)) add(noun, 100, [noun, if (part.isNotEmpty) part], _nounish);
    // verbs and adjectives, with an auxiliary chain such as 써 + 봤지만
    for (final (lemma, k, lab) in _predicates(j)) {
      // 음 makes a noun of the verb (참 = 차 + ㅁ): rare in lyrics, so no bonus
      add(lemma, k * 2 + (lab.isNotEmpty && lab != '음' ? 2 : 0), [lemma, if (lab.isNotEmpty) lab], _pred);
    }
    for (var k = 1; k < j.length; k++) {
      for (final (lemma, cls) in bases[j.substring(0, k)] ?? const <(String, String)>[]) {
        String? tail;
        if (cls == 'a') {
          tail = j.substring(k);
        } else if (cls == 'c') {
          for (final link in _links) {
            if (j.startsWith(link, k)) {
              tail = j.substring(k + link.length);
              break;
            }
          }
        }
        if (tail == null || tail.isEmpty) continue;
        for (final (a, k2, lab) in _predicates(tail, auxOnly: true)) {
          if (a == lemma) continue;
          add(lemma, k * 2 + k2 - 1, [lemma, a, if (lab.isNotEmpty) lab], _pred);
        }
      }
    }
    // nouns with particles or the copula, and other words
    final cs = j.runes.toList();
    for (var k = 1; k <= cs.length; k++) {
      final last = cs[k - 1];
      if (!(Jamo.isVowel(last) || Jamo.isFinal(last))) continue;
      if (k < cs.length && Jamo.isVowel(cs[k])) continue;
      final head = Jamo.compose(String.fromCharCodes(cs, 0, k));
      if (!entries.containsKey(head)) continue;
      final rest = String.fromCharCodes(cs, k);
      if (rests['n']![rest] case final lab?) add(head, k * 2 + (rest.isNotEmpty ? 1 : 0), [head, if (lab.isNotEmpty) lab], _nounish);
      if (rests['k']![rest] case final lab?) add(head, k * 2 - 1, [head, lab], _nounish);
      if (Jamo.isVowel(last)) {
        if (rests['kv']![rest] case final lab?) add(head, k * 2 - 2, [head, lab], _nounish);
      }
      if (rests['o']![rest] case final lab?) add(head, k * 2, [head, if (rest.isNotEmpty) lab], _other);
    }

    if (found.isEmpty) {
      // a compound noun the dictionary lacks, read as two nouns, maybe with particles:
      // 가죽바지 = 가죽 + 바지, 입꼬린 = 입 + 꼬리 + ㄴ
      search:
      for (var k = cs.length; k > 0; k--) {
        final last = cs[k - 1];
        if (!(Jamo.isVowel(last) || Jamo.isFinal(last))) continue;
        if (k < cs.length && Jamo.isVowel(cs[k])) continue;
        final lab = rests['n']![String.fromCharCodes(cs, k)];
        final head = Jamo.compose(String.fromCharCodes(cs, 0, k));
        if (lab == null || head.length < 3 || entries.containsKey(head)) continue;
        for (var i = head.length - 2; i > 0; i--) {
          final a = head.substring(0, i), b = head.substring(i);
          final ma = [for (final h in entries[a] ?? const <KoSense>[]) if (h.pos == 'n') h];
          final mb = [for (final h in entries[b] ?? const <KoSense>[]) if (h.pos == 'n') h];
          if (ma.isEmpty || mb.isEmpty) continue;
          found[head] = KoCandidate(head, [a, b, if (lab.isNotEmpty) lab],
              [(pos: 'n', level: 0, meanings: ['${ma.first.meanings.first} + ${mb.first.meanings.first}'])], 0 - 3 * 3);
          break search;
        }
      }
    }

    (int, int) best(KoCandidate c) {
      var b = c.senses.first;
      for (final h in c.senses) {
        final x = (h.level == 0 ? 9 : h.level, _posRank[h.pos] ?? 6), y = (b.level == 0 ? 9 : b.level, _posRank[b.pos] ?? 6);
        if (x.$1 < y.$1 || (x.$1 == y.$1 && x.$2 < y.$2)) b = h;
      }
      return (b.level == 0 ? 9 : b.level, _posRank[b.pos] ?? 6);
    }

    final list = found.values.toList();
    list.sort((a, b) {
      if (a.score != b.score) return b.score.compareTo(a.score);
      if (a.parts.length != b.parts.length) return a.parts.length.compareTo(b.parts.length);
      final x = best(a), y = best(b);
      if (x.$1 != y.$1) return x.$1.compareTo(y.$1);
      return x.$2.compareTo(y.$2);
    });
    return list;
  }

  /// Puts the reading and meaning that the line's English translation uses first.
  static List<KoCandidate> pick(List<KoCandidate> cands, String? translation) {
    if (translation == null || translation.isEmpty) return cands;
    final words = {for (final t in englishTokens(translation)) stemEnglish(t)};
    // a long definition, not a gloss: its words match by chance
    bool hits(String m) => _enToken.allMatches(m.toLowerCase()).length <= 4 && englishTokens(m).any((t) => words.contains(stemEnglish(t)));
    final scored = <(int, int, KoCandidate)>[];
    for (final (i, c) in cands.indexed) {
      KoCandidate out = c;
      var hit = false;
      search:
      for (final (hi, h) in c.senses.indexed) {
        for (final (mi, m) in h.meanings.indexed) {
          if (!hits(m)) continue;
          final hs = [...c.senses]..removeAt(hi);
          final ms = [m, for (final (k, x) in h.meanings.indexed) if (k != mi) x];
          out = KoCandidate(c.lemma, c.parts, [(pos: h.pos, level: h.level, meanings: ms), ...hs], c.score, matched: true);
          hit = true;
          break search;
        }
      }
      scored.add((hit ? 0 : 1, i, out));
    }
    scored.sort((a, b) => a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2));
    return [for (final s in scored) s.$3];
  }

  /// The card for a tapped word, or null when the dictionary has no reading of it.
  DictCard? card(String word, {String? translation}) {
    final cands = pick(analyze(word), translation);
    if (cands.isEmpty) return null;
    final c = cands.first;
    return DictCard(
      word: word.replaceAll(_nonHangul, ''),
      headword: c.lemma,
      parts: c.parts,
      pos: c.senses.first.pos,
      meanings: c.senses.first.meanings,
      matchedTranslation: c.matched,
      others: [
        for (final h in c.senses.skip(1).take(1)) (c.lemma, h.meanings.first),
        for (final o in cands.skip(1).take(2)) (o.lemma, o.senses.first.meanings.first),
      ],
    );
  }
}

const _enStop = {
  'the', 'a', 'an', 'to', 'of', 'and', 'or', 'be', 'is', 'are', 'was', 'were', 'it', 'i', 'you', 'he', 'she', 'we',
  'they', 'my', 'your', 'me', 'him', 'her', 'us', 'them', 'in', 'on', 'at', 'for', 'with', 'as', 'by',
};
final _enToken = RegExp(r"[a-z']+");

Iterable<String> englishTokens(String s) => _enToken.allMatches(s.toLowerCase()).map((m) => m[0]!).where((t) => !_enStop.contains(t));

/// Crude English stem so "lifted" meets "lift" and "coming" meets "come".
String stemEnglish(String t) {
  for (final (suf, rep) in const [('ies', 'y'), ('ing', ''), ('ed', ''), ('es', ''), ('s', '')]) {
    if (t.endsWith(suf) && t.length - suf.length >= (suf == 'ies' ? 2 : 3) && !(suf == 's' && t.endsWith('ss'))) {
      t = t.substring(0, t.length - suf.length) + rep;
      if (rep.isEmpty && (suf == 'ing' || suf == 'ed') && t.length >= 3 && t[t.length - 1] == t[t.length - 2] && !'aeiouls'.contains(t[t.length - 1])) {
        t = t.substring(0, t.length - 1);
      }
      break;
    }
  }
  return t.length > 3 && t.endsWith('e') ? t.substring(0, t.length - 1) : t;
}

// ───────────────────────────── English -> Korean ─────────────────────────────

class EnDict {
  /// word -> {b: base form, f: inflection name, p: part of speech, m: meanings}
  final Map<String, dynamic> entries;
  EnDict(this.entries);

  static final _letters = RegExp(r"[^a-z']");
  static const _clitics = ["n't", "'re", "'ll", "'ve", "'d", "'m", "'s"];

  /// The dictionary key a lyric word is found under: fussin' -> fussing, girl's -> girl.
  String? key(String word) {
    var w = word.toLowerCase().replaceAll('’', "'").replaceAll(_letters, '');
    w = w.replaceAll(RegExp(r"^'+"), '');
    if (w.isEmpty) return null;
    bool has(String k) => entries.containsKey(k);
    if (has(w)) return w;
    if (w.endsWith("in'") && has('${w.substring(0, w.length - 1)}g')) return '${w.substring(0, w.length - 1)}g';
    final bare = w.replaceAll(RegExp(r"'+$"), '');
    if (has(bare)) return bare;
    for (final c in _clitics) {
      if (w.endsWith(c) && has(w.substring(0, w.length - c.length))) return w.substring(0, w.length - c.length);
    }
    return null;
  }

  /// The card for a tapped word; the meaning the line's Korean translation uses goes first.
  DictCard? card(String word, {String? translation}) {
    final k = key(word);
    if (k == null) return null;
    final e = entries[k] as Map<String, dynamic>;
    var meanings = [for (final m in (e['m'] as List? ?? const [])) m as String];
    if (meanings.isEmpty) {
      final base = e['b'] as String?;
      final be = base == null ? null : entries[base] as Map<String, dynamic>?;
      meanings = [for (final m in (be?['m'] as List? ?? const [])) m as String];
    }
    if (meanings.isEmpty) return null;
    var matched = false;
    if (translation != null && translation.isNotEmpty) {
      final i = meanings.indexWhere((m) => koreanMeaningIn(m, translation));
      if (i >= 0) {
        meanings = [meanings[i], for (final (j, m) in meanings.indexed) if (j != i) m];
        matched = true;
      }
    }
    final base = e['b'] as String?;
    return DictCard(
      word: word.replaceAll(RegExp(r"[^\p{L}'’]", unicode: true), ''),
      headword: base ?? k,
      parts: const [],
      form: base == null ? null : e['f'] as String?,
      pos: (e['p'] as String?) ?? '',
      meanings: meanings,
      matchedTranslation: matched,
    );
  }
}

/// Whether a Korean meaning ("잡다", "호들갑 떨다") shows up in a Korean translation line.
/// A one-syllable verb stem (잡) counts only at the start of a word, and not the commonest ones.
bool koreanMeaningIn(String meaning, String translation) {
  const tooCommon = {'가', '하', '되', '보', '오', '이', '주', '나', '자', '서', '사', '내', '두', '지', '있', '없', '말', '알'};
  for (var t in meaning.replaceAll(RegExp(r'[~()\[\]·]'), ' ').split(RegExp(r'\s+'))) {
    if (t.isEmpty) continue;
    var verb = false;
    if (t.endsWith('하다') && t.length > 3) {
      t = t.substring(0, t.length - 2);
    } else if (t.endsWith('다') && t.length >= 2) {
      t = t.substring(0, t.length - 1);
      verb = true;
    }
    if (t.length >= 2) {
      if (translation.contains(t)) return true;
    } else if (t.length == 1 && verb && !tooCommon.contains(t)) {
      if (RegExp('(^|\\s)${RegExp.escape(t)}').hasMatch(translation)) return true;
    }
  }
  return false;
}
