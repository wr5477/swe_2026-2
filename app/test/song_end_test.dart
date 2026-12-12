import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lyrics_translator/app/app_model.dart';
import 'package:lyrics_translator/core/collection.dart';
import 'package:lyrics_translator/core/lyrics.dart';
import 'package:lyrics_translator/core/models.dart';
import 'package:lyrics_translator/core/playback.dart';
import 'package:lyrics_translator/main.dart';
import 'package:lyrics_translator/ui/player_controls.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Source extends SimulatedSource {
  final calls = <String>[];
  _Source() : super(const TrackKey(title: 'Song', artist: 'Band', duration: 60));
  @override
  Future<void> pause() async => calls.add('pause');
  @override
  Future<void> play() async => calls.add('play');
  @override
  Future<void> seek(double position) async => calls.add('seek $position');
  @override
  Future<void> previous() async => calls.add('previous');
}

void main() {
  late AppModel m;
  late _Source source;
  late Song song;
  Future<void> setUpModel() async {
    SharedPreferences.setMockInitialValues({});
    final snap = CollectionSnapshot();
    song = Song(title: 'Song', artist: 'Band', duration: 60, lyricsType: LyricsType.synced, sourceProvider: 'manual', status: SongStatus.done, showReading: true);
    snap.addSong(song, LRCParser.parse('[00:01.00]one\n[00:50.00]two'));
    // Repeat starts off here (its default is on since QA #70) so each test turns it on itself.
    m = AppModel.test(
        collection: snap,
        settings: AppSettings()
          ..hasOnboarded = true
          ..repeat = SongRepeat.off,
        prefs: await SharedPreferences.getInstance(),
        baseDir: Directory.systemTemp.createTempSync());
    source = _Source();
    m.debugAttach(source);
  }

  PlaybackSnapshot at(double p, {bool playing = true, String title = 'Song', double? length = 60}) =>
      PlaybackSnapshot(track: TrackKey(title: title, artist: 'Band', duration: length), position: p, isPlaying: playing);

  test('off: stops at the start; on: plays again', () async {
    await setUpModel();
    m.debugReport(at(30));
    expect(m.catchSongEnd(song), isFalse);
    m.debugReport(at(59.2));
    expect(m.catchSongEnd(song), isTrue);
    await Future<void>.delayed(Duration.zero);
    expect(source.calls, ['pause', 'seek 0.0']);
    expect(m.isPlayingSong(song), isFalse);
    expect(m.positionOf(song), 0);
    expect(m.catchSongEnd(song), isFalse, reason: 'once per end');

    await setUpModel();
    m.updateSettings((s) => s.repeat = SongRepeat.one);
    m.debugReport(at(59.2));
    expect(m.catchSongEnd(song), isTrue);
    await Future<void>.delayed(Duration.zero);
    expect(source.calls, ['seek 0.0']);
    expect(m.isPlayingSong(song), isTrue);
  });

  test('left alone: paused, another song, unknown length', () async {
    await setUpModel();
    for (final s in [at(59.5, playing: false), at(59.5, title: 'Other'), at(59.5, length: null)]) {
      m.debugReport(s);
      expect(m.catchSongEnd(song), isFalse);
    }
    expect(source.calls, isEmpty);
  });

  testWidgets('only while the lyrics are on screen', (t) async {
    await setUpModel();
    await t.pumpWidget(LyricsTranslatorApp(model: m));
    await t.pump(const Duration(milliseconds: 300));
    m.debugReport(at(59.3));
    await t.pump(const Duration(milliseconds: 300));
    expect(source.calls, isEmpty, reason: 'home screen');
    m.setPath([PlayerRoute(song.id)]);
    await t.pump();
    await t.pump(const Duration(milliseconds: 600));
    m.debugReport(at(59.3));
    await t.pump(const Duration(milliseconds: 300));
    expect(source.calls, ['pause', 'seek 0.0']);
    expect(find.byTooltip('반복 안 함'), findsNothing, reason: 'no repeat button in the player for now');
    await t.pump(const Duration(seconds: 6));
    await t.pumpWidget(const SizedBox());
  });

  test('defaults: 발음 off and the stack home, once, also for songs from before', () async {
    await setUpModel();
    expect(AppSettings().showReading, isFalse);
    expect(AppSettings.fromJson({}).libraryLayout, LibraryLayout.stack);
    expect(LibraryLayout.values, [LibraryLayout.stack, LibraryLayout.carousel, LibraryLayout.grid, LibraryLayout.list]);
    m.settings = AppSettings.fromJson({'showReading': true, 'libraryLayout': 'grid'});
    m.debugApplyNewDefaults();
    expect(m.settings.showReading, isFalse);
    expect(m.settings.libraryLayout, LibraryLayout.stack);
    expect(m.readingOn(song.id), isFalse);
    // Chosen after the update: kept.
    m.setReading(song.id, true);
    m.updateSettings((s) => s.libraryLayout = LibraryLayout.grid);
    m.settings = AppSettings.fromJson(m.settings.toJson());
    m.debugApplyNewDefaults();
    expect(m.readingOn(song.id), isTrue);
    expect(m.settings.libraryLayout, LibraryLayout.grid);
  });

  // QA #70: 한 곡 반복 is on by default, and turned on once for people updating; turned off after
  // that, it stays off. The earlier step (발음, stack home) is not applied again.
  test('defaults: 한 곡 반복 on, once, also for people updating', () async {
    await setUpModel();
    expect(AppSettings().repeatSong, isTrue);
    expect(AppSettings.fromJson({}).repeatSong, isTrue);
    m.settings = AppSettings.fromJson({'defaults': 1, 'repeatSong': false, 'libraryLayout': 'carousel'});
    expect(m.settings.repeat, SongRepeat.off, reason: 'the old switch, read');
    m.debugApplyNewDefaults();
    expect(m.settings.repeatSong, isTrue);
    expect(m.settings.libraryLayout, LibraryLayout.carousel, reason: 'the 0.18.5 step is not run again');
    m.updateSettings((s) => s.repeat = SongRepeat.off);
    m.settings = AppSettings.fromJson(m.settings.toJson());
    m.debugApplyNewDefaults();
    expect(m.settings.repeatSong, isFalse);
  });

  // QA #115: with Vinylo in the background (closed, screen off) the music app repeats the song itself.
  test('repeat on: the music app repeats the song while Vinylo is away, and stops when it is back', () async {
    await setUpModel();
    m.debugReport(at(20));
    m.handleLifecycle(AppLifecycleState.paused);
    expect(source.repeatOne, isNull, reason: 'repeat button off: the music app keeps its own setting');
    m.handleLifecycle(AppLifecycleState.resumed);

    m.updateSettings((s) => s.repeat = SongRepeat.one);
    m.debugReport(at(20, playing: false));
    m.handleLifecycle(AppLifecycleState.paused);
    expect(source.repeatOne, isNull, reason: 'paused: nothing to keep repeating');
    m.handleLifecycle(AppLifecycleState.resumed);

    m.debugReport(at(20, title: 'Other'));
    m.handleLifecycle(AppLifecycleState.paused);
    expect(source.repeatOne, isNull, reason: 'a song not in the collection');
    m.handleLifecycle(AppLifecycleState.resumed);

    m.debugReport(at(20));
    m.handleLifecycle(AppLifecycleState.paused);
    expect(source.repeatOne, isTrue);
    m.handleLifecycle(AppLifecycleState.resumed);
    expect(source.repeatOne, isFalse);
  });

  // QA #70: < > step by lyric line; ⏮ ⏭ go through the home order and loop.
  test('< and > go to the line before / after; ⏮ ⏭ to the song before / after', () async {
    await setUpModel();
    final lines = m.collection.linesFor(song.id); // lines at 1 s and 50 s
    expect(lineStepTarget(song, lines, 10, true), 50);
    expect(lineStepTarget(song, lines, 55, true), isNull, reason: 'no line after the last');
    expect(lineStepTarget(song, lines, 55, false), 50, reason: 'back to the start of the line being sung');
    expect(lineStepTarget(song, lines, 50.5, false), 1, reason: 'just began: the line before');
    expect(lineStepTarget(song, lines, 1.2, false), 0);

    final second = Song(title: 'Two', artist: 'Band', lyricsType: LyricsType.synced, sourceProvider: 'manual', status: SongStatus.done, addedAt: DateTime(2030));
    m.collection.addSong(second, LRCParser.parse('[00:01.00]a\n[00:02.00]b'));
    // Newest first: Two, Song.
    expect(m.adjacentSong(second, 1)?.id, song.id);
    expect(m.adjacentSong(song, 1)?.id, second.id, reason: 'loops');
    expect(m.adjacentSong(song, -1)?.id, second.id);
    m.setPath([PlayerRoute(song.id)]);
    m.playAdjacent(song, 1);
    expect(m.libraryPath, hasLength(1));
    final r = m.libraryPath.single as PlayerRoute;
    expect([r.songID, r.play], [second.id, true]);
  });

  // QA #70: 전체 반복 plays the next song of the collection at the end; the button cycles one → all → off.
  test('전체 반복: the next song at the end, looping; one song alone starts over', () async {
    expect([for (var m = SongRepeat.one, i = 0; i < 3; m = m.next, i++) m], [SongRepeat.one, SongRepeat.all, SongRepeat.off]);
    expect(SongRepeat.off.next, SongRepeat.one);
    await setUpModel();
    m.updateSettings((s) => s.repeat = SongRepeat.all);
    m.debugReport(at(59.2));
    expect(m.catchSongEnd(song), isTrue);
    await Future<void>.delayed(Duration.zero);
    expect(source.calls, ['seek 0.0'], reason: 'the only song: starts over');

    await setUpModel();
    m.updateSettings((s) => s.repeat = SongRepeat.all);
    final second = Song(title: 'Two', artist: 'Band', lyricsType: LyricsType.synced, sourceProvider: 'manual', status: SongStatus.done, addedAt: DateTime(2000));
    m.collection.addSong(second, LRCParser.parse('[00:01.00]a'));
    m.setPath([PlayerRoute(song.id)]);
    m.debugReport(at(59.2));
    expect(m.catchSongEnd(song), isTrue);
    await Future<void>.delayed(Duration.zero);
    expect(source.calls, ['pause']);
    final r = m.libraryPath.single as PlayerRoute;
    expect([r.songID, r.play], [second.id, true]);
  });

  // QA #70: 한 곡 반복 starts the song over on any screen, not only with its lyrics on top.
  test('한 곡 반복: caught without the player too; not while tap sync records it', () async {
    await setUpModel();
    m.updateSettings((s) => s.repeat = SongRepeat.one);
    m.setPath([]); // the home screen
    m.debugReport(at(59.2));
    m.recordingSongID = song.id;
    expect(m.checkSongEnd(), isFalse, reason: 'tap sync is recording');
    m.recordingSongID = null;
    final before = m.endsCaught;
    expect(m.checkSongEnd(), isTrue);
    await Future<void>.delayed(Duration.zero);
    expect(source.calls, ['seek 0.0']);
    expect(m.endsCaught, before + 1);
    m.updateSettings((s) => s.repeat = SongRepeat.off);
    m.debugReport(at(59.5));
    expect(m.checkSongEnd(), isFalse, reason: 'only 한 곡 반복 is caught off the player');
  });

  // QA #70: the music app's length can run a few seconds past the audio (Espresso), so the song may
  // change before its end is caught; in its last seconds that brings it back.
  test('한 곡 반복: a song that moved on in its last seconds is brought back', () async {
    await setUpModel();
    m.updateSettings((s) => s.repeat = SongRepeat.one);
    m.debugReport(at(55)); // 5 s before the reported end, not caught yet
    expect(m.checkSongEnd(), isFalse);
    source.load(const TrackKey(title: 'Next One', artist: 'Someone', duration: 200));
    await Future<void>.delayed(Duration.zero);
    expect(source.calls, ['previous']);

    // Earlier in the song, another track is the user's choice: left alone.
    await setUpModel();
    m.updateSettings((s) => s.repeat = SongRepeat.one);
    m.debugReport(at(20));
    m.checkSongEnd();
    source.load(const TrackKey(title: 'Next One', artist: 'Someone', duration: 200));
    await Future<void>.delayed(Duration.zero);
    expect(source.calls, isEmpty);
  });
}
