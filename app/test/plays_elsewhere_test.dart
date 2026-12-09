import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lyrics_translator/app/app_model.dart';
import 'package:lyrics_translator/app/platform_services.dart';
import 'package:lyrics_translator/core/collection.dart';
import 'package:lyrics_translator/core/lyrics.dart';
import 'package:lyrics_translator/core/models.dart';
import 'package:lyrics_translator/core/music_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// QA #104: on iOS with another music app chosen, Vinylo never starts Apple Music; the user plays
/// the song in their app and the lyrics run on the phone's clock from 0 s.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const methods = MethodChannel('vinylo/media_session');

  late AppModel model;
  late Song song;
  late List<MethodCall> calls;

  Future<AppModel> make(MusicService? chosen) async {
    SharedPreferences.setMockInitialValues({});
    final snap = CollectionSnapshot();
    snap.addSong(song, LRCParser.parse('[00:05.00]Morning light\n[00:10.00]Falls on the window\n[00:15.00]We walk along'));
    return AppModel.test(
      collection: snap,
      settings: AppSettings()
        ..hasOnboarded = true
        ..musicService = chosen?.id,
      prefs: await SharedPreferences.getInstance(),
      baseDir: Directory.systemTemp.createTempSync(),
    );
  }

  setUp(() async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    MusicApp.debugSupported = true;
    OtherAudio.debugSupported = false;
    calls = [];
    messenger.setMockMethodCallHandler(methods, (call) async {
      calls.add(call);
      return switch (call.method) { 'hasAccess' => true, _ => null };
    });
    song = Song(id: 'song-a', title: 'Morning', artist: 'Team', duration: 120, lyricsType: LyricsType.synced, sourceProvider: 'manual', status: SongStatus.done);
    model = await make(MusicService.spotify);
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(methods, null);
    MusicApp.debugSupported = null;
    OtherAudio.debugSupported = null;
    debugDefaultTargetPlatformOverride = null;
  });

  test('play asks for the dialog and never searches in Apple Music', () async {
    expect(model.playsElsewhere, isTrue);
    expect(model.togglePlaySong(song), isTrue);
    expect(model.seekSong(song, 30), isTrue);
    await model.playSong(song);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(calls.where((c) => c.method == 'playFromSearch'), isEmpty);
    expect(model.isPlayingSong(song), isFalse);
  });

  test('back from the music app, the lyrics run from 1 s, playing', () {
    model.startOnReturn(song);
    model.handleLifecycle(AppLifecycleState.resumed);
    expect(model.tapSynced(song), isTrue);
    expect(model.isPlayingSong(song), isTrue);
    expect(model.positionOf(song), closeTo(AppModel.returnStart, 0.3));
  });

  test('"이미 듣고 있어요" starts the lyrics from 0 s at once', () {
    model.startElsewhere(song);
    expect(model.isPlayingSong(song), isTrue);
    expect(model.positionOf(song), closeTo(0, 0.3));
  });

  test('seeking on the clock moves only the lyrics and says once per song screen that the app is not moved', () {
    model.songScreenOpened();
    model.startElsewhere(song);
    expect(model.seekSong(song, 30), isFalse);
    expect(model.positionOf(song), closeTo(30, 0.5));
    final first = model.banner;
    expect(first, isNotNull);
    expect(first!.message, 'Vinylo에서는 Apple Music 외의 앱은 재생과 멈춤만 지원하고 있어요. 더 많은 기능을 꼭 지원할 수 있도록 준비할게요.');
    model.showBanner(null); // the note was closed
    model.seekSong(song, 40);
    expect(model.banner, isNull);
    // Opening the song screen again: the note shows once more.
    model.songScreenOpened();
    model.seekSong(song, 50);
    expect(model.banner, isNotNull);
  });

  test('with Apple Music chosen, play still starts it in Vinylo', () async {
    model = await make(MusicService.appleMusic);
    expect(model.playsElsewhere, isFalse);
    expect(model.togglePlaySong(song), isFalse);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(calls.where((c) => c.method == 'playFromSearch'), hasLength(1));
  });
}
