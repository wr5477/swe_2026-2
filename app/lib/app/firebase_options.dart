import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';

/// The Firebase project "vinylo-e9fb7" (QA #98): push notifications and usage numbers. These are
/// the apps' public client settings (as in google-services.json and GoogleService-Info.plist), set
/// in Dart so neither file nor the Gradle plugin is needed.
class FirebaseConfig {
  static FirebaseOptions? get currentPlatform => switch (defaultTargetPlatform) {
    TargetPlatform.android => android,
    TargetPlatform.iOS => ios,
    _ => null,
  };

  static const android = FirebaseOptions(
    apiKey: 'AIzaSyAsXXPrjtUjfxonj4PaJtkqlOktetptaJs',
    appId: '1:1030969691573:android:697d118ea6b29961d8ddfc',
    messagingSenderId: '1030969691573',
    projectId: 'vinylo-e9fb7',
    storageBucket: 'vinylo-e9fb7.firebasestorage.app',
  );

  static const ios = FirebaseOptions(
    apiKey: 'AIzaSyAn-n-JfUwTTLdo4Ksm_xN-cihGCbDVpB4',
    appId: '1:1030969691573:ios:1ceb535f3240253cd8ddfc',
    messagingSenderId: '1030969691573',
    projectId: 'vinylo-e9fb7',
    storageBucket: 'vinylo-e9fb7.firebasestorage.app',
    iosBundleId: 'com.vinylo.ios',
  );
}
