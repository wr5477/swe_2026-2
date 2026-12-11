import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lyrics_translator/app/app_model.dart';
import 'package:lyrics_translator/app/platform_services.dart';
import 'package:lyrics_translator/core/collection.dart';
import 'package:lyrics_translator/core/models.dart';
import 'package:lyrics_translator/ui/covers.dart';
import 'package:shared_preferences/shared_preferences.dart';

// 0.14.0: cover selection (Figma 커버 이미지 선택 / GitHub cover-select-prototype) and the
// per-song translation language of the 노래 추가 form. Lyrics below are invented test lines.
void main() {
  group('default covers', () {
    test('eight Figma presets, picked from the title like the prototype', () {
      expect(DiscCoverStyle.presets, hasLength(8));
      // Same hash as the prototype: h = (h * 31 + code point) >>> 0, then % 8.
      expect(DiscCoverStyle.indexFor('Sample Song'), 3);
      expect(DiscCoverStyle.indexFor('봄날의 노래'), 4);
      expect(DiscCoverStyle.indexFor('Sample Song'), DiscCoverStyle.indexFor('Sample Song'));
    });

    test('renders a PNG for the cover file', () async {
      final png = await DiscCoverPainter(DiscCoverStyle.presets.first).toPng(size: 64);
      expect(png, isNotNull);
      expect(png!.sublist(1, 4), [0x50, 0x4E, 0x47]); // "PNG"
    });
  });

  group('per-song translation language', () {
    late AppModel model;
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      model = AppModel.test(
          collection: CollectionSnapshot(),
          settings: AppSettings()..hasOnboarded = true,
          prefs: await SharedPreferences.getInstance(),
          baseDir: Directory.systemTemp.createTempSync());
    });

    test('a song added with a language keeps it; others follow the app setting', () {
      final a = model.addSong(AddSongDraft()
        ..title = 'Paper Boats'
        ..artist = 'Test Band'
        ..lyrics = 'We fold the morning into boats\nAnd send them down the street'
        ..targetLanguage = 'ja');
      final b = model.addSong(AddSongDraft()
        ..title = 'Quiet Lamp'
        ..artist = 'Test Band'
        ..lyrics = 'A lamp is on in the window\nNobody is home tonight');
      expect(model.targetFor(a).code, 'ja');
      expect(model.targetFor(b).code, model.target.code);
      model.updateSettings((s) => s.targetLanguage = 'en');
      expect(model.targetFor(a).code, 'ja');
      expect(model.targetFor(b).code, 'en');
    });

    test('the language survives the local and portable JSON', () {
      final s = Song(title: 'T', artist: 'A', lyricsType: LyricsType.plain, sourceProvider: 'manual', targetLanguage: 'de');
      for (final c in [DateCodec.local, DateCodec.portable]) {
        expect(Song.fromJson(s.toJson(c), c).targetLanguage, 'de');
      }
      final old = Song(title: 'T', artist: 'A', lyricsType: LyricsType.plain, sourceProvider: 'manual').toJson(DateCodec.local);
      expect(old.containsKey('targetLanguage'), isFalse);
      expect(Song.fromJson(old, DateCodec.local).targetLanguage, isNull);
    });
  });

  // QA #69: photos picked from the gallery and Pinterest stay with the song for "앨범 커버 수정".
  group('kept cover picks', () {
    late AppModel model;
    late Directory tmp;
    File photo(String name) => File('${tmp.path}/$name')..writeAsBytesSync([1, 2, 3, name.length]);

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      tmp = Directory.systemTemp.createTempSync();
      model = AppModel.test(
          collection: CollectionSnapshot(),
          settings: AppSettings()..hasOnboarded = true,
          prefs: await SharedPreferences.getInstance(),
          baseDir: tmp);
    });

    test('adding a song keeps both picks as their own files and the cover source', () {
      final id = model.addSong(AddSongDraft()
            ..title = 'Paper Boats'
            ..artist = 'Test Band'
            ..lyrics = 'We fold the morning into boats\nAnd send them down the street'
            ..galleryPick = photo('g.jpg').path
            ..pinterestPick = photo('p.jpg').path
            ..coverSource = 'pinterest',
          coverSourcePath: photo('p.jpg').path);
      final s = model.collection.song(id)!;
      expect(s.coverSource, 'pinterest');
      expect({s.coverPath, s.galleryCover, s.pinterestCover}, hasLength(3), reason: 'separate copies');
      for (final f in [s.coverPath!, s.galleryCover!, s.pinterestCover!]) {
        expect(CoverStore.file(f).existsSync(), isTrue);
      }
    });

    test('editing replaces a new pick, keeps the shown one, and deleting the song removes them', () {
      final id = model.addSong(AddSongDraft()
            ..title = 'Quiet Lamp'
            ..artist = 'Test Band'
            ..lyrics = 'A lamp is on in the window\nNobody is home tonight'
            ..galleryPick = photo('g1.jpg').path,
          coverSourcePath: photo('g1.jpg').path);
      final g1 = model.collection.song(id)!.galleryCover!;
      // The edit screen shows the kept copy; saving it again changes nothing.
      model.saveCoverPicks(id, gallery: CoverStore.file(g1).path, pinterest: photo('p1.jpg').path);
      expect(model.collection.song(id)!.galleryCover, g1);
      final p1 = model.collection.song(id)!.pinterestCover!;
      model.setCoverFromFile(id, CoverStore.file(p1).path, source: 'pinterest');
      expect(model.collection.song(id)!.coverSource, 'pinterest');
      // A new gallery photo replaces the old copy.
      model.saveCoverPicks(id, gallery: photo('g2.jpg').path);
      final g2 = model.collection.song(id)!.galleryCover!;
      expect(g2, isNot(g1));
      expect(CoverStore.file(g1).existsSync(), isFalse);
      model.deleteSong(id, keepPhrases: false);
      expect(CoverStore.file(g2).existsSync(), isFalse);
      expect(CoverStore.file(p1).existsSync(), isFalse);
    });

    test('the picks survive the local and portable JSON', () {
      final s = Song(title: 'T', artist: 'A', lyricsType: LyricsType.plain, sourceProvider: 'manual', galleryCover: 'g.jpg', pinterestCover: 'p.jpg', coverSource: 'preset:3');
      for (final c in [DateCodec.local, DateCodec.portable]) {
        final r = Song.fromJson(s.toJson(c), c);
        expect([r.galleryCover, r.pinterestCover, r.coverSource], ['g.jpg', 'p.jpg', 'preset:3']);
      }
    });
  });
}
