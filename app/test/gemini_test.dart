import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lyrics_translator/app/app_model.dart';
import 'package:lyrics_translator/core/llm.dart';

void main() {
  http.Response json(Object body, [int status = 200]) => http.Response.bytes(utf8.encode(jsonEncode(body)), status);
  Map models(List<String> names) => {
        'models': [
          for (final n in names)
            {
              'name': 'models/$n',
              'supportedGenerationMethods': ['generateContent'],
            },
        ],
      };
  Map answer(String text, [String finish = 'STOP']) => {
        'candidates': [
          {
            'finishReason': finish,
            'content': {
              'parts': [
                {'text': text},
              ],
            },
          },
        ],
      };

  test('picks the newest stable Flash-Lite, before Flash, previews and special models', () {
    expect(
        GeminiEngine.pickModel(['gemini-2.5-flash', 'gemini-3.5-flash-lite', 'gemini-3.5-flash', 'gemini-3.8-flash-preview-09-2026', 'gemini-2.5-flash-image', 'gemini-2.5-pro']),
        'gemini-3.5-flash-lite');
    expect(GeminiEngine.rankModels(['gemini-2.5-flash-lite', 'gemini-3.5-flash-lite', 'gemini-3.8-flash', 'gemini-2.5-flash']),
        ['gemini-3.5-flash-lite', 'gemini-2.5-flash-lite', 'gemini-3.8-flash', 'gemini-2.5-flash']);
    expect(GeminiEngine.pickModel(['gemini-flash-latest', 'gemini-2.5-pro']), 'gemini-flash-latest');
    expect(GeminiEngine.pickModel(['gemini-2.5-pro']), isNull);
  });

  test('a key check reads the model list (no generation) and a wrong key is reported as such', () async {
    final seen = <String>[];
    final ok = GeminiEngine('key-ok', client: MockClient((r) async {
      seen.add('${r.method} ${r.url.path}');
      expect(r.headers['x-goog-api-key'], 'key-ok');
      return json(models(['gemini-2.5-flash', 'gemini-3.5-flash']));
    }));
    await ok.verifyKey();
    expect(seen, ['GET /v1beta/models']);
    expect(ok.currentModel, 'gemini-3.5-flash');

    final bad = GeminiEngine('key-bad', client: MockClient((r) async => json({
          'error': {
            'code': 400,
            'status': 'INVALID_ARGUMENT',
            'details': [
              {'reason': 'API_KEY_INVALID'},
            ],
          },
        }, 400)));
    await expectLater(bad.verifyKey(), throwsA(predicate((e) => e is LLMError && e.kind == LLMErrorKind.invalidKey)));
  });

  test('2.5 Flash gets thinking switched off so the JSON is not cut short', () async {
    Map? sent;
    final e = GeminiEngine('k25', client: MockClient((r) async {
      if (r.method == 'GET') return json(models(['gemini-2.5-flash']));
      sent = jsonDecode(r.body) as Map;
      return json(answer('{"ok":true}'));
    }));
    expect(await e.complete(system: 's', user: 'u', maxTokens: 100), '{"ok":true}');
    expect(sent!['generationConfig']['thinkingConfig'], {'thinkingBudget': 0});
    expect(sent!['generationConfig']['maxOutputTokens'], 100);
  });

  test('a newer model that rejects the thinking setting is asked again without it, with room', () async {
    final bodies = <Map>[];
    final e = GeminiEngine('k3', client: MockClient((r) async {
      if (r.method == 'GET') return json(models(['gemini-3.5-flash']));
      final b = jsonDecode(r.body) as Map;
      bodies.add(b);
      if (b['generationConfig']['thinkingConfig'] != null) {
        return json({
          'error': {'code': 400, 'message': 'Unknown name "thinkingLevel"'},
        }, 400);
      }
      return json(answer('{"lines":[]}'));
    }));
    expect(await e.complete(system: 's', user: 'u', maxTokens: 100), '{"lines":[]}');
    expect(bodies.length, 2);
    expect(bodies.last['generationConfig']['maxOutputTokens'], 4196);
  });

  test('closed (404) and overloaded (503) models are skipped and rested; the one that answers is kept', () async {
    final asked = <String>[];
    var liteBusy = true;
    var t = DateTime(2026, 11, 19, 12);
    GeminiEngine.now = () => t;
    GeminiEngine.retryDelay = Duration.zero;
    addTearDown(() {
      GeminiEngine.now = DateTime.now;
      GeminiEngine.retryDelay = const Duration(seconds: 3);
    });
    final e = GeminiEngine('k404', client: MockClient((r) async {
      if (r.method == 'GET') return json(models(['gemini-2.5-flash', 'gemini-3.8-flash', 'gemini-3.5-flash-lite', 'gemini-2.5-flash-lite']));
      final model = r.url.pathSegments.last.split(':').first;
      asked.add(model);
      if (model == 'gemini-3.5-flash-lite' && liteBusy) return json({'error': {'code': 503, 'status': 'UNAVAILABLE'}}, 503);
      if (model == 'gemini-3.8-flash') return json({'error': {'code': 503, 'status': 'UNAVAILABLE'}}, 503);
      if (model.startsWith('gemini-2.5')) return json({'error': {'code': 404, 'message': 'no longer available to new users'}}, 404);
      return json(answer('{"x":1}'));
    }));
    // Every model fails: all are tried, and the busy answer (503) is reported, not the 404.
    await expectLater(e.complete(system: 's', user: 'u', maxTokens: 50), throwsA(isA<LLMError>().having((x) => x.status, 'status', 503)));
    // Two rounds: every model once, then once more after a pause.
    expect(asked, [for (var r = 0; r < 2; r++) ...['gemini-3.5-flash-lite', 'gemini-2.5-flash-lite', 'gemini-3.8-flash', 'gemini-2.5-flash']]);
    // A minute later Flash-Lite recovers; resting models are still tried, but last.
    liteBusy = false;
    asked.clear();
    t = t.add(const Duration(minutes: 1));
    expect(await e.complete(system: 's', user: 'u', maxTokens: 50), '{"x":1}');
    expect(asked, ['gemini-3.5-flash-lite']);
    expect(e.currentModel, 'gemini-3.5-flash-lite');
  });

  test('a rate limit (429) moves on to another model; a daily quota is told apart', () async {
    Map limit(String quota, String delay) => {
          'error': {
            'code': 429,
            'status': 'RESOURCE_EXHAUSTED',
            'details': [
              {
                '@type': 'type.googleapis.com/google.rpc.QuotaFailure',
                'violations': [
                  {'quotaId': quota},
                ],
              },
              {'@type': 'type.googleapis.com/google.rpc.RetryInfo', 'retryDelay': delay},
            ],
          },
        };
    final perMinute = GeminiEngine.rateLimit(jsonEncode(limit('GenerateRequestsPerMinutePerProjectPerModel-FreeTier', '37s')));
    expect(perMinute.kind, LLMErrorKind.rateLimited);
    expect(perMinute.retryAfter, const Duration(seconds: 37));
    expect(perMinute.isDailyLimit, isFalse);
    expect(perMinute.isRetryable, isTrue);
    final perDay = GeminiEngine.rateLimit(jsonEncode(limit('GenerateRequestsPerDayPerProjectPerModel-FreeTier', '5s')));
    expect(perDay.isDailyLimit, isTrue);
    expect(perDay.isRetryable, isFalse);
    expect(GeminiEngine.rateLimit('{}').retryAfter, isNull);

    final asked = <String>[];
    GeminiEngine.retryDelay = Duration.zero;
    addTearDown(() => GeminiEngine.retryDelay = const Duration(seconds: 3));
    var allLimited = false;
    final e = GeminiEngine('k429', client: MockClient((r) async {
      if (r.method == 'GET') return json(models(['gemini-3.5-flash-lite', 'gemini-3.1-flash-lite']));
      final model = r.url.pathSegments.last.split(':').first;
      asked.add(model);
      if (model == 'gemini-3.5-flash-lite' || allLimited) return json(limit('GenerateRequestsPerMinutePerProjectPerModel-FreeTier', '20s'), 429);
      return json(answer('{"x":1}'));
    }));
    expect(await e.complete(system: 's', user: 'u', maxTokens: 50), '{"x":1}');
    expect(asked, ['gemini-3.5-flash-lite', 'gemini-3.1-flash-lite']);
    // Every model limited: one round only (the song job waits instead), with the provider's wait.
    allLimited = true;
    asked.clear();
    await expectLater(e.complete(system: 's', user: 'u', maxTokens: 50),
        throwsA(isA<LLMError>().having((x) => x.retryAfter, 'retryAfter', const Duration(seconds: 20))));
    expect(asked.length, 2);
  });

  test('a song waits out a rate limit as long as asked, within bounds', () {
    expect(AppModel.rateRetryWait(null), const Duration(seconds: 32));
    expect(AppModel.rateRetryWait(const Duration(seconds: 3)), const Duration(seconds: 15));
    expect(AppModel.rateRetryWait(const Duration(seconds: 37)), const Duration(seconds: 39));
    expect(AppModel.rateRetryWait(const Duration(minutes: 10)), const Duration(seconds: 120));
  });

  test('a cut-off answer with no text is an error, not an empty success', () async {
    final e = GeminiEngine('kmax', model: 'gemini-2.5-flash', client: MockClient((r) async => json({
          'candidates': [
            {'finishReason': 'MAX_TOKENS', 'content': {'role': 'model'}},
          ],
        })));
    await expectLater(e.complete(system: 's', user: 'u', maxTokens: 5), throwsA(predicate((x) => x is LLMError && x.kind == LLMErrorKind.malformedOutput)));
  });
}
