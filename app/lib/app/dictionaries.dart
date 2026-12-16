import 'dart:isolate';

import 'package:flutter/services.dart';

import '../core/dictionary.dart';

/// The word-card dictionaries in assets/dict, read on first use and kept (QA #124).
class Dictionaries {
  static final instance = Dictionaries._();
  Dictionaries._();

  Future<KoDict>? _ko;
  Future<EnDict>? _en;

  static final _hangul = RegExp(r'[가-힣]');
  static final _latin = RegExp(r'[A-Za-z]');

  /// Whether a lyric word gets a card when lines are translated into `target`:
  /// Korean words for English learners, English words for Korean learners.
  static bool covers(String word, String target) =>
      (target == 'en' && _hangul.hasMatch(word)) || (target == 'ko' && _latin.hasMatch(word) && !_hangul.hasMatch(word));

  /// Makes the card for a word once its dictionary is read. The card is made again with more
  /// context (the line's translation, then its explanation) as that arrives; null when no
  /// dictionary covers the word or none has a reading of it.
  Future<DictCard? Function(String? context)> cardMaker(String word, String target) async {
    if (target == 'en' && _hangul.hasMatch(word)) {
      final d = await ko();
      return (c) => d.card(word, translation: c);
    }
    if (target == 'ko' && _latin.hasMatch(word)) {
      final d = await en();
      return (c) => d.card(word, translation: c);
    }
    return (_) => null;
  }

  Future<KoDict> ko() => _ko ??= _loadKo();
  Future<EnDict> en() => _en ??= _loadEn();

  // A failed read is not kept, so the next tap tries again.
  Future<KoDict> _loadKo() async {
    try {
      final b = await _read('assets/dict/ko_en.json.gz');
      return await Isolate.run(() => KoDict.fromJson(decodeDictionary(b)));
    } catch (_) {
      _ko = null;
      rethrow;
    }
  }

  Future<EnDict> _loadEn() async {
    try {
      final b = await _read('assets/dict/en_ko.json.gz');
      return await Isolate.run(() => EnDict(decodeDictionary(b)));
    } catch (_) {
      _en = null;
      rethrow;
    }
  }

  static Future<Uint8List> _read(String path) async {
    final data = await rootBundle.load(path);
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  }
}
