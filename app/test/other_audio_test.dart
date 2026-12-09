import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lyrics_translator/app/platform_services.dart';

/// QA #47: iOS pauses another music app like a phone call and checks whether it resumes.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('vinylo/other_audio');
  final calls = <String>[];

  setUp(() {
    calls.clear();
    OtherAudio.debugSupported = true;
  });

  tearDown(() {
    OtherAudio.debugSupported = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
  });

  void mock(bool Function(int check) playing) {
    var checks = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == 'isOtherAudioPlaying') return playing(checks++);
      return null;
    });
  }

  test('resume succeeds as soon as the other app plays again', () async {
    mock((check) => check >= 2);
    final ok = await OtherAudio.resumeOthers(every: const Duration(milliseconds: 1));
    expect(ok, isTrue);
    expect(calls, ['resumeOthers', 'isOtherAudioPlaying', 'isOtherAudioPlaying', 'isOtherAudioPlaying']);
  });

  test('resume gives up when nothing plays within the wait', () async {
    mock((_) => false);
    final ok = await OtherAudio.resumeOthers(wait: const Duration(milliseconds: 30), every: const Duration(milliseconds: 5));
    expect(ok, isFalse);
    expect(calls.first, 'resumeOthers');
  });

  test('pause asks iOS to interrupt the other app', () async {
    mock((_) => false);
    await OtherAudio.pauseOthers();
    expect(calls, ['pauseOthers']);
  });

  test('does nothing off iOS', () async {
    OtherAudio.debugSupported = false;
    mock((_) => false);
    await OtherAudio.pauseOthers();
    expect(await OtherAudio.resumeOthers(), isTrue);
    expect(calls, isEmpty);
  });
}
