import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lyrics_translator/app/app_model.dart';
import 'package:lyrics_translator/core/collection.dart';
import 'package:lyrics_translator/core/lyrics.dart';
import 'package:lyrics_translator/core/models.dart';
import 'package:lyrics_translator/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

// #79: the stack ticks once for every album that comes to the front, while dragging too, and not
// when pulled past its first album.
void main() {
  Future<(AppModel, int Function())> setUp(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final snap = CollectionSnapshot();
    for (var i = 0; i < 5; i++) {
      snap.addSong(Song(id: 'song-$i', title: 'Song $i', artist: 'Team', lyricsType: LyricsType.plain, sourceProvider: 'manual', status: SongStatus.done),
          LRCParser.parse('line'));
    }
    final m = AppModel.test(
      collection: snap,
      settings: AppSettings()
        ..hasOnboarded = true
        ..libraryLayout = LibraryLayout.stack,
      prefs: await SharedPreferences.getInstance(),
      baseDir: Directory.systemTemp.createTempSync(),
    );
    var ticks = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') ticks++;
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await tester.pumpWidget(LyricsTranslatorApp(model: m));
    await tester.pump(const Duration(seconds: 1));
    return (m, () => ticks);
  }

  /// A slow horizontal drag by [dx], held still before letting go so no fling is added.
  Future<void> drag(WidgetTester tester, double dx) async {
    final from = tester.getCenter(find.byType(LyricsTranslatorApp));
    final g = await tester.startGesture(from);
    const steps = 60;
    for (var s = 1; s <= steps; s++) {
      await g.moveTo(from + Offset(dx * s / steps, 0));
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pump(const Duration(milliseconds: 300));
    await g.up();
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('three albums forward, three ticks', (tester) async {
    final (_, ticks) = await setUp(tester);
    await drag(tester, -360); // 120 px per album
    expect(find.text('4 / 5'), findsOneWidget);
    expect(ticks(), 3);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('pulling back past the first album does not tick', (tester) async {
    final (_, ticks) = await setUp(tester);
    await drag(tester, 300);
    expect(find.text('1 / 5'), findsOneWidget);
    expect(ticks(), 0);
    await tester.pumpWidget(const SizedBox());
  });
}
