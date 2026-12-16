import 'package:flutter/material.dart' hide Route;
import 'package:flutter/foundation.dart' show LicenseEntryWithLineBreaks, LicenseRegistry;
import 'package:flutter/services.dart';

import 'app/app_model.dart';
import 'app/push.dart';
import 'app/screen_tracker.dart';
import 'app/i18n.dart';
import 'app/theme.dart';
import 'ui/add_song.dart';
import 'ui/cover_select.dart';
import 'ui/components.dart';
import 'ui/gallery.dart';
import 'ui/library.dart';
import 'ui/onboarding.dart';
import 'ui/phrase_box.dart';
import 'ui/player.dart';
import 'ui/quiz.dart';
import 'ui/saved.dart';
import 'ui/search.dart';
import 'ui/settings.dart';
import 'ui/spotify_library.dart';
import 'ui/tab_bar.dart';
import 'ui/translating.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Portrait only (QA #123): the screens are laid out for a phone held upright.
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  _addDictionaryLicenses();
  final model = await AppModel.create();
  runApp(LyricsTranslatorApp(model: model));
  // Push notifications and usage numbers (QA #98); the first frame does not wait for them.
  Push.start(onForeground: (title, body) => model.showBanner(AppBanner([title, body].whereType<String>().join('\n')))).then((p) {
    model.pushService = p;
    ScreenTracker.instance.attach(model);
  });
}

class LyricsTranslatorApp extends StatefulWidget {
  final AppModel model;
  const LyricsTranslatorApp({super.key, required this.model});

  @override
  State<LyricsTranslatorApp> createState() => _LyricsTranslatorAppState();
}

class _LyricsTranslatorAppState extends State<LyricsTranslatorApp> with WidgetsBindingObserver {
  final _screens = ScreenTracker.instance.observer();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => widget.model.handleLifecycle(state);

  @override
  Widget build(BuildContext context) {
    return AppScope(
      model: widget.model,
      child: ListenableBuilder(
        listenable: widget.model,
        builder: (context, _) {
          final theme = widget.model.theme;
          PlayerPalette.brand = theme.brand;
          I18n.lang = widget.model.settings.uiLanguage;
          return MaterialApp(
            // A new key rebuilds every screen (including const widgets) when the app language changes.
            key: ValueKey('ui-${I18n.lang}'),
            title: 'Vinylo',
            navigatorObservers: [_screens],
            debugShowCheckedModeBanner: false,
            theme: theme.material,
            builder: (context, child) => AppThemeScope(
              theme: theme,
              child: AnnotatedRegion<SystemUiOverlayStyle>(value: theme.isDark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark, child: child!),
            ),
            // First run: sign-in and the Gemini key (Figma 00 to 00-4); then the tabs.
            home: widget.model.settings.hasOnboarded ? const MainTabView() : const OnboardingFlow(),
          );
        },
      ),
    );
  }
}

/// Bottom tabs (Figma tab bar + Notion "홈화면 하단 바"): library, quiz, saved phrases, my page.
class MainTabView extends StatefulWidget {
  const MainTabView({super.key});
  @override
  State<MainTabView> createState() => _MainTabViewState();
}

class _MainTabViewState extends State<MainTabView> with SingleTickerProviderStateMixin {
  final _libraryNav = GlobalKey<NavigatorState>();
  // A short cross-fade when the tab changes; the tabs themselves stay alive in the IndexedStack.
  late final AnimationController _fade = AnimationController(vsync: this, duration: const Duration(milliseconds: 200), value: 1);

  @override
  void dispose() {
    _fade.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final model = context.model;
    final onLibrary = model.selectedTab == AppTab.library;
    // The library's screens carry their own tab bar (see _withTabBar); this one serves the other tabs.
    Widget tabBar() => FloatingTabBar(
      showMini: model.nowPlaying != null && model.showsMiniPlayer,
      onTabChanged: () => _fade.forward(from: 0),
    );
    Widget faded(Widget child) => FadeTransition(
      opacity: CurvedAnimation(parent: _fade, curve: Curves.easeOut),
      child: child,
    );

    return PopScope(
      canPop: model.selectedTab == AppTab.library && model.libraryPath.isEmpty,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (model.selectedTab != AppTab.library) {
          model.selectTab(AppTab.library);
        } else {
          model.pop();
        }
      },
      child: Scaffold(
        body: Stack(
          children: [
            IndexedStack(
              index: model.selectedTab.index,
              children: [
                // The library stack is driven by model.libraryPath, so any screen can reset the flow.
                Navigator(
                  key: _libraryNav,
                  pages: [
                    MaterialPage(key: const ValueKey('library'), child: _withTabBar(faded(const LibraryView()), tabBar())),
                    for (final (i, r) in model.libraryPath.indexed) _page(r, i, _showsTabBar(model.libraryPath, i) ? tabBar : null),
                  ],
                  onDidRemovePage: (page) {
                    // Called for user pops (back gesture); declarative removals no longer match the path.
                    final path = model.libraryPath;
                    for (var i = 0; i < path.length; i++) {
                      if (_keyFor(path[i], i) == page.key) {
                        model.setPath(path.sublist(0, i));
                        return;
                      }
                    }
                  },
                ),
                faded(const PhraseBoxView()),
                faded(const QuizHomeView()),
                faded(const GalleryView()),
                faded(const SettingsView(asTab: true)),
              ],
            ),
            // Swipe right from the left edge to go back (iOS and Android alike).
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              width: 28,
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onHorizontalDragEnd: (d) {
                  final v = d.primaryVelocity ?? 0;
                  if (v > 300) _swipeBack(model);
                },
              ),
            ),
            if (model.banner case final b?)
              Positioned(
                left: 0,
                right: 0,
                top: MediaQuery.of(context).padding.top + 4,
                child: BannerView(
                  message: b.message,
                  actionTitle: b.actionTitle,
                  action: b.actionTitle == null ? null : (b.onAction ?? model.openSettings),
                  dismiss: () => model.showBanner(null),
                ),
              ),
          ],
        ),
        // The bar floats over the screens, which scroll behind it (QA #78).
        extendBody: true,
        bottomNavigationBar: onLibrary ? null : tabBar(),
      ),
    );
  }

  /// Edge swipe: one step back in the library stack, or from another tab to Home.
  /// The translating screen cannot be left (it is working); "saved" goes straight home like its button.
  void _swipeBack(AppModel model) {
    if (model.selectedTab != AppTab.library) {
      model.selectTab(AppTab.library);
    } else if (model.libraryPath.isNotEmpty) {
      switch (model.libraryPath.last) {
        case TranslatingRoute():
          break;
        case SavedRoute():
          model.setPath([]);
        default:
          model.pop();
      }
    }
  }

  /// The player and the add flow (노래 검색 → 노래 추가 → 커버 선택 → 번역 → 저장 완료) are full-screen;
  /// a playlist is too when it was opened from the search screen.
  bool _showsTabBar(List<Route> path, int i) => path[i] is SpotifyListRoute && !path.take(i).any((r) => r is SearchRoute);

  /// A library screen with the tab bar as part of it: the bar slides away with the screen, so the
  /// screen keeps its height while the player opens over it. Its own messenger keeps snack bars above the bar.
  Widget _withTabBar(Widget child, Widget bar) => ScaffoldMessenger(
    child: Scaffold(extendBody: true, body: child, bottomNavigationBar: bar),
  );

  ValueKey<String> _keyFor(Route r, int i) => ValueKey(
    '$i:${switch (r) {
      SearchRoute() => 'search',
      AddRoute() => 'add',
      CoverSelectRoute() => 'cover',
      TranslatingRoute(:final songID) => 'translating:$songID',
      SavedRoute(:final songID) => 'saved:$songID',
      PlayerRoute(:final songID) => 'player:$songID',
      SpotifyListRoute(:final list) => 'spotify:${list.kind.name}:${list.id}',
    }}',
  );

  Page<void> _page(Route r, int i, Widget Function()? tabBar) {
    final Widget child = switch (r) {
      SearchRoute(:final prefill, :final hint) => SearchView(initialQuery: prefill, hint: hint),
      AddRoute(:final draft) => AddSongView(draft: draft),
      CoverSelectRoute(:final draft) => CoverSelectView(draft: draft),
      TranslatingRoute(:final songID) => TranslatingView(songID: songID),
      SavedRoute(:final songID) => SavedView(songID: songID),
      PlayerRoute(:final songID, :final openTiming, :final play) => PlayerView(songID: songID, openTiming: openTiming, play: play),
      SpotifyListRoute(:final list) => SpotifyTracksView(list: list),
    };
    return MaterialPage(key: _keyFor(r, i), child: tabBar == null ? child : _withTabBar(child, tabBar()));
  }
}

/// The word-card dictionaries (QA #124) are built from data that asks to be credited.
void _addDictionaryLicenses() {
  LicenseRegistry.addLicense(() => Stream.fromIterable([
        const LicenseEntryWithLineBreaks(['한국어기초사전 (Korean -> English word cards)'],
            'Basic Korean Dictionary, National Institute of Korean Language (krdict.korean.go.kr). CC BY-SA 2.0 KR.'),
        const LicenseEntryWithLineBreaks(['Wiktionary via kaikki.org (English -> Korean word cards)'],
            'Wiktionary contributors, extracted by kaikki.org. CC BY-SA 4.0.'),
        const LicenseEntryWithLineBreaks(['wordfreq (English word list)'], 'Robyn Speer, wordfreq. Data CC BY-SA 4.0.'),
      ]));
}
