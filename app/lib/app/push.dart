import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

import 'firebase_options.dart';

/// Push notifications (Firebase Cloud Messaging) and usage numbers (Google Analytics: how many
/// people, roughly from which cities, by IP; no location permission). QA #98, #108.
abstract class Push {
  /// Whether the user lets the app show notifications.
  Future<bool> get allowed;

  /// Asks the system for permission when it may still ask (once on iOS, and on Android 13+ until
  /// denied twice). Returns whether notifications are allowed now.
  Future<bool> ask();

  /// This phone's address for pushes, or null when there is none (no Google Play services, or
  /// offline).
  Future<String?> token();

  /// A usage event for Google Analytics (names and values: letters, digits and _).
  void logEvent(String name, Map<String, Object> params);

  /// A screen_view: [name] is the screen now showing.
  void logScreen(String name);

  /// Starts Firebase. Null where it is not set up (tests, desktop) or fails to start.
  static Future<Push?> start({required void Function(String? title, String? body) onForeground}) async {
    final options = FirebaseConfig.currentPlatform;
    if (options == null) return null;
    try {
      await Firebase.initializeApp(options: options);
      await FirebaseAnalytics.instance.setAnalyticsCollectionEnabled(true);
      final m = FirebaseMessaging.instance;
      // iOS shows a push while the app is open too; Android does not, so the app shows a banner.
      await m.setForegroundNotificationPresentationOptions(alert: true, sound: true);
      if (defaultTargetPlatform == TargetPlatform.android) {
        FirebaseMessaging.onMessage.listen((msg) => onForeground(msg.notification?.title, msg.notification?.body));
      }
      return _FirebasePush(m, FirebaseAnalytics.instance);
    } catch (e) {
      debugPrint('Firebase did not start: $e');
      return null;
    }
  }
}

class _FirebasePush implements Push {
  final FirebaseMessaging _m;
  final FirebaseAnalytics _a;
  _FirebasePush(this._m, this._a);

  @override
  void logEvent(String name, Map<String, Object> params) => _a.logEvent(name: name, parameters: params).catchError((Object e) => debugPrint('analytics: $e'));

  @override
  void logScreen(String name) => _a.logScreenView(screenName: name).catchError((Object e) => debugPrint('analytics: $e'));

  static bool _ok(NotificationSettings s) =>
      s.authorizationStatus == AuthorizationStatus.authorized || s.authorizationStatus == AuthorizationStatus.provisional;

  @override
  Future<bool> get allowed async => _ok(await _m.getNotificationSettings());

  @override
  Future<bool> ask() async => _ok(await _m.requestPermission());

  @override
  Future<String?> token() async {
    try {
      // The FCM registration token, which notify.mjs sends to with the v1 API. register() and
      // onRegistered give an installation ID for Firebase's newer direct send instead.
      // ignore: deprecated_member_use
      final t = await _m.getToken();
      if (kDebugMode) debugPrint('push token: $t'); // for `node notify.mjs test <token> ...`
      return t;
    } catch (e) {
      debugPrint('no push token: $e');
      return null;
    }
  }
}
