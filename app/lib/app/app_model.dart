import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/collection.dart';
import '../core/llm.dart';
import '../core/lyrics.dart';
import '../core/models.dart';
import '../core/music_service.dart';
import '../core/playback.dart';
import '../core/quiz.dart';
import '../core/recommend.dart';
import '../core/song_search.dart';
import '../core/wallet.dart';
import 'account.dart';
import 'apple_music_token.dart';
import 'google_auth.dart';
import 'i18n.dart';
import 'platform_services.dart';
import 'push.dart';
import 'spotify_library.dart';
import 'web_artwork.dart';
import 'theme.dart';

/// Navigation inside the Library tab (SSRD 4.1.2: the add flow is linear,
/// Search → Add → Translating → Saved; the player is reached from an LP card).
sealed class Route {
  const Route();
}

class SearchRoute extends Route {
  final String prefill;

  /// The exact track when known (recommendations, now playing): fills in the title and artist
  /// for the web lyrics search and the add screen.
  final TrackKey? hint;
  const SearchRoute([this.prefill = '', this.hint]);
}

class AddRoute extends Route {
  final AddSongDraft draft;
  const AddRoute(this.draft);
}

/// Cover choice for a song being added (Figma 커버 이미지 선택, GitHub cover-select-prototype).
class CoverSelectRoute extends Route {
  final AddSongDraft draft;
  const CoverSelectRoute(this.draft);
}

class TranslatingRoute extends Route {
  final String songID;
  const TranslatingRoute(this.songID);
}

class SavedRoute extends Route {
  final String songID;
  const SavedRoute(this.songID);
}

class PlayerRoute extends Route {
  final String songID;

  /// Opens the timing (sync) menu right away (song menu → "싱크 맞추기").
  final bool openTiming;

  /// Opened by tapping the album on the home: the song starts too (see [AppModel.startFromHome]).
  final bool play;
  const PlayerRoute(this.songID, {this.openTiming = false, this.play = false});
}

/// Tracks of a Spotify playlist, saved album or the liked songs.
class SpotifyListRoute extends Route {
  final SpotifyList list;
  const SpotifyListRoute(this.list);
}

/// Pre-filled data for FG-03.
class AddSongDraft {
  String title = '';
  String artist = '';
  String? album;
  double? duration;
  String lyrics = '';
  String sourceProvider = 'manual';
  String? curatedShelfID;

  /// Photos picked on the cover screen from the gallery and from Pinterest, and where the chosen
  /// cover came from (QA #69); kept with the song so "앨범 커버 수정" shows them again.
  String? galleryPick, pinterestPick, coverSource;

  /// Album art from Spotify, downloaded by the add screen as the cover.
  String? coverURL;

  /// The lyrics page found by the song search (LRCLIB). "가사 검색" opens it while the title and
  /// artist are still the ones it was found for; otherwise it searches the web.
  Uri? lyricsPage;
  String _pageTitle = '', _pageArtist = '';

  /// The LRCLIB page has time-tagged lyrics; false: plain lyrics only (the guide says so).
  bool lyricsSynced = true;

  void setLyricsPage(Uri? page, {bool synced = true}) {
    lyricsPage = page;
    lyricsSynced = synced;
    _pageTitle = title.trim();
    _pageArtist = artist.trim();
  }

  Uri? lyricsPageFor(String title, String artist) =>
      title.trim() == _pageTitle && artist.trim() == _pageArtist ? lyricsPage : null;

  /// The Spotify track this song came from, so playback links to it exactly.
  String? spotifyTrackID;

  /// Translation language chosen on the add screen; null follows the app setting.
  String? targetLanguage;

  AddSongDraft();

  /// A known track (recommendation, now playing): title and artist go in their own fields.
  AddSongDraft.forTrack(TrackKey k) {
    title = k.title.trim();
    artist = TrackNormalizer.primaryArtist(k.artist);
    album = k.album;
    duration = k.duration;
  }

  AddSongDraft.fromCandidate(LyricsCandidate c, {String? shelfID}) {
    title = c.trackName;
    artist = TrackNormalizer.primaryArtist(c.artistName);
    album = c.albumName;
    duration = c.duration;
    lyrics = c.bestLyricsText ?? '';
    sourceProvider = c.id < 0 ? 'demo' : 'manual';
    curatedShelfID = shelfID;
  }
}

/// User preferences (FG-09). Stored in SharedPreferences; secrets live in the SecureStore.
class AppSettings {
  bool hasOnboarded = false;
  EngineKind engine = EngineKind.onDevice;
  String targetLanguage = Language.korean.code;

  /// App interface language: ko, en, zh or ja.
  String uiLanguage = Language.korean.code;
  bool showTranslation = true;

  /// 발음 above each original line, when the translation has one.
  bool showReading = false;

  /// The player's repeat button (QA #70, like other music apps): what happens at the end of a song.
  /// One song by default.
  SongRepeat repeat = SongRepeat.one;

  /// The song starts over at its end ([SongRepeat.one]).
  bool get repeatSong => repeat == SongRepeat.one;


  /// Which set of defaults these settings were saved with; see [defaultsNow].
  int defaults = defaultsNow;

  /// 1 (0.18.5): 발음 off and the stack home are the new defaults, also for people updating.
  /// 2, 3 (0.18.19): 한 곡 반복 for everyone, also people updating (QA #70: the repeat button is
  /// left out of the player for now, so there is no other choice).
  static const defaultsNow = 3;
  Set<SourceID> connectedSources = {};

  /// The signed-in account, Google or Apple (profile only; null when signed out).
  AccountInfo? account;

  // Engine settings that are not secrets (keys live in the SecureStore).
  String vinyloURL = VinyloServerEngine.defaultURL;
  String vinyloModel = '';
  String gatewayURL = '';
  String gatewayModel = '';
  String claudeModel = ClaudeEngine.defaultModel;

  // Look (My page → 테마). Figma dark grey by default.
  ThemeBase themeBase = ThemeBase.light;
  AccentColor accent = AccentColor.mint;
  LibraryLayout libraryLayout = LibraryLayout.stack;

  /// Stack design trial (My page → 스택 디자인): where the front song's names go, and where its
  /// featured lyric line goes (or none).
  StackInfo stackInfo = StackInfo.bottomRight;
  StackLyric stackLyric = StackLyric.none;

  /// Stack trial: the settled front album slides out to the right.
  bool stackLift = true;

  /// Tab bar trial (QA #78): the quiz tab as a plain LP mark (ink on the bar, like Apple Music's
  /// icons) instead of the app icon.
  bool quizLpIcon = false;

  /// The music app the user mostly listens with ([MusicService.id]); null until chosen.
  String? musicService;

  EngineConfig get engineConfig => EngineConfig(
      vinyloURL: vinyloURL, vinyloModel: vinyloModel, gatewayURL: gatewayURL, gatewayModel: gatewayModel, claudeModel: claudeModel);

  static const key = 'app.settings.v1';

  Language get target => Language.named(targetLanguage);

  Map<String, dynamic> toJson() => {
        'hasOnboarded': hasOnboarded,
        'engine': engine.name,
        'targetLanguage': targetLanguage,
        'uiLanguage': uiLanguage,
        'showTranslation': showTranslation,
        'showReading': showReading,
        'repeat': repeat.name,
        'defaults': defaults,
        'connectedSources': connectedSources.map((s) => s.name).toList(),
        'account': account?.toJson(),
        'vinyloURL': vinyloURL,
        'vinyloModel': vinyloModel,
        'gatewayURL': gatewayURL,
        'gatewayModel': gatewayModel,
        'claudeModel': claudeModel,
        'themeBase': themeBase.name,
        'accent': accent.name,
        'libraryLayout': libraryLayout.name,
        'stackInfo': stackInfo.name,
        'stackLyric': stackLyric.name,
        'stackLift': stackLift,
        'quizLpIcon': quizLpIcon,
        'musicService': musicService,
      };

  static AppSettings fromJson(Map j) {
    final s = AppSettings();
    s.hasOnboarded = j['hasOnboarded'] == true;
    // Before 0.18.2 the server engine and its settings were spelled 'vynilo'.
    final engine = j['engine'] == 'vynilo' ? EngineKind.vinylo.name : j['engine'];
    s.engine = EngineKind.values.firstWhere((e) => e.name == engine, orElse: () => EngineKind.onDevice);
    if (!s.engine.isOffered) s.engine = EngineKind.gemini;
    s.targetLanguage = j['targetLanguage'] as String? ?? Language.korean.code;
    s.uiLanguage = j['uiLanguage'] as String? ?? Language.korean.code;
    s.showTranslation = j['showTranslation'] != false;
    s.showReading = j['showReading'] == true;
    // Before the three modes it was a switch, repeatSong (on = one song, off = none).
    s.repeat = SongRepeat.values.where((m) => m.name == j['repeat']).firstOrNull ??
        (j['repeatSong'] == false ? SongRepeat.off : SongRepeat.one);
    // Nothing saved yet (a new install) has nothing to migrate.
    s.defaults = (j['defaults'] as num?)?.toInt() ?? (j.isEmpty ? defaultsNow : 0);
    s.connectedSources = ((j['connectedSources'] as List?) ?? const [])
        .map((n) => SourceID.values.where((s) => s.name == n).firstOrNull)
        .whereType<SourceID>()
        .toSet();
    // 0.14 kept a Google account under 'googleAccount'.
    s.account = AccountInfo.fromJson(j['account'] ?? j['googleAccount']);
    s.vinyloURL = (j['vinyloURL'] ?? j['vyniloURL']) as String? ?? VinyloServerEngine.defaultURL;
    s.vinyloModel = (j['vinyloModel'] ?? j['vyniloModel']) as String? ?? '';
    s.gatewayURL = j['gatewayURL'] as String? ?? '';
    s.gatewayModel = j['gatewayModel'] as String? ?? '';
    s.claudeModel = j['claudeModel'] as String? ?? ClaudeEngine.defaultModel;
    s.themeBase = ThemeBase.values.firstWhere((e) => e.name == j['themeBase'], orElse: () => ThemeBase.light);
    s.accent = AccentColor.values.firstWhere((e) => e.name == j['accent'], orElse: () => AccentColor.mint);
    s.libraryLayout = LibraryLayout.values.firstWhere((e) => e.name == j['libraryLayout'], orElse: () => LibraryLayout.stack);
    s.stackInfo = StackInfo.values.firstWhere((e) => e.name == j['stackInfo'], orElse: () => StackInfo.bottomRight);
    s.stackLyric = StackLyric.values.firstWhere((e) => e.name == j['stackLyric'], orElse: () => StackLyric.none);
    s.stackLift = j['stackLift'] as bool? ?? true;
    s.quizLpIcon = j['quizLpIcon'] as bool? ?? false;
    s.musicService = MusicService.byId(j['musicService'] as String?)?.id;
    return s;
  }
}

/// How the home shows the collection, in the order of the folding button next to "노래 추가".
/// The stack is the default.
enum LibraryLayout { stack, carousel, grid, list }

/// The end of a song (QA #70): [one] starts it over, [all] plays the next song of the collection
/// (home order, looping), [off] goes back to the start and stops. The button cycles
/// one → all → off → one.
enum SongRepeat {
  one,
  all,
  off;

  SongRepeat get next => SongRepeat.values[(index + 1) % SongRepeat.values.length];
}

/// Stack trial: the front song's names at the bottom right or the top left.
enum StackInfo { bottomRight, topLeft }

/// Stack trial: the front song's featured lyric line, one long line, at the bottom right, across
/// the middle at the bottom, or none.
enum StackLyric { none, bottomRight, center }

/// Bottom tabs (QA #78): home, saved phrases, quiz (the middle one), gallery, my page.
enum AppTab { library, phrases, quiz, gallery, my }

class AppBanner {
  final String message;
  final String? actionTitle;

  /// What the action button does; without it the button opens settings.
  final VoidCallback? onAction;
  AppBanner(this.message, {this.actionTitle, this.onAction});
}

/// App-wide state. Views read from it; all business rules live in lib/core (PR-5).
class AppModel extends ChangeNotifier {
  // ── State ──
  CollectionSnapshot collection;
  AppSettings settings;
  List<Route> libraryPath = [];
  AppTab selectedTab = AppTab.library;
  final Map<String, TranslationProgress> progress = {};
  PlaybackSnapshot? nowPlaying;
  SourceID? activeSourceID;
  AppBanner? banner;
  final List<CuratedShelf> shelves;

  // ── Dependencies ──
  final CollectionRepository repository;
  final SecureStore secureStore;
  final LyricsProvider lyricsProvider;
  final SharedPreferences prefs;
  final Directory baseDir;
  final mastery = const MasteryRules();
  final Map<String, CancelToken> _jobs = {};
  StreamSubscription<PlaybackSnapshot>? _sourceSub;
  StreamSubscription<Uri>? _linkSub;
  /// The source the screens follow and control: whichever reported playing most recently.
  NowPlayingSource? source;

  /// Spotify's App Remote (or a test source), attached explicitly.
  NowPlayingSource? _primary;

  /// Any music app, through Android's media sessions (needs notification access).
  MusicAppSource? _musicApp;
  late final SpotifyAuth spotifyAuth = SpotifyAuth(secureStore);
  late final SpotifyLibrary spotifyLibrary = SpotifyLibrary(spotifyAuth);
  late final WebArtwork webArtwork = WebArtwork(appleMusicToken: _appleMusicToken.get, storefront: () => _storefront);

  /// Song names for "노래 추가"; tests replace it.
  /// Song search for "노래 추가": LRCLIB with Apple Music's catalog (Korean storefront for Korea or
  /// the app in Korean), iTunes when Apple Music can't be reached.
  late SongSearch songSearch = SongSearch(appleMusicToken: _appleMusicToken.get, storefront: () => _storefront);
  final _appleMusicToken = AppleMusicDeveloperToken();
  String get _storefront {
    final c = _deviceCountry;
    if (c == 'KR' || settings.uiLanguage == 'ko') return 'kr';
    return c?.toLowerCase() ?? 'us';
  }

  AppModel._({
    required this.repository,
    required this.secureStore,
    required this.lyricsProvider,
    required this.prefs,
    required this.settings,
    required this.collection,
    required this.shelves,
    required this.baseDir,
  }) {
    _resumeUnfinishedJobs();
  }

  /// Starts listening for OAuth redirects (Spotify). Not called in widget tests.
  void listenForLinks() {
    _linkSub ??= Links.stream.listen((uri) async {
      try {
        if (openLink(uri)) return;
        if (await spotifyAuth.finishLogin(uri)) {
          updateSettings((st) => st
            ..connectedSources.add(SourceID.spotify)
            ..hasOnboarded = true);
          await attachSpotify(retryRemote: true);
          showBanner(AppBanner(tr('Spotify에 연결됐어요. 플레이리스트와 앨범을 불러올 수 있어요.')));
          fillCovers();
        }
      } catch (e) {
        showBanner(AppBanner('$e'));
      }
    });
  }

  /// In-memory model for widget tests and screenshots.
  @visibleForTesting
  factory AppModel.test({required CollectionSnapshot collection, required AppSettings settings, required SharedPreferences prefs, required Directory baseDir, List<CuratedShelf> shelves = const []}) {
    ModelManager.baseDir = baseDir;
    CoverStore.dir = Directory('${baseDir.path}/Covers');
    return AppModel._(
      repository: InMemoryRepository(collection),
      secureStore: SecureStore(),
      lyricsProvider: StaticLyricsProvider(DemoContent.candidates),
      prefs: prefs,
      settings: settings,
      collection: collection,
      shelves: shelves,
      baseDir: baseDir,
    );
  }

  static Future<AppModel> create() async {
    await _loadAppVersion();
    final support = await getApplicationSupportDirectory();
    final base = Directory('${support.path}/LyricsTranslator');
    ModelManager.baseDir = base;
    ModelManager.removeLegacy();
    CoverStore.dir = Directory('${base.path}/Covers');
    final repo = JSONFileRepository(File('${base.path}/collection.json'));
    final prefs = await SharedPreferences.getInstance();
    AppSettings settings;
    try {
      settings = AppSettings.fromJson(jsonDecode(prefs.getString(AppSettings.key) ?? '{}') as Map);
    } catch (_) {
      settings = AppSettings();
    }
    final secure = SecureStore();
    await secure.load();
    CollectionSnapshot snap;
    try {
      snap = repo.load();
    } catch (_) {
      snap = CollectionSnapshot();
    }
    final shelves = CuratedShelf.parseFile(await rootBundle.loadString('assets/curated_shelves.json'));
    // People updating from a version without onboarding already use the app: skip it for them.
    if (!settings.hasOnboarded && snap.songs.isNotEmpty) settings.hasOnboarded = true;
    return AppModel._(
      repository: repo,
      secureStore: secure,
      // No lyrics server: users find lyrics with a web search (".lrc") and paste them.
      // The bundled demo song is left out of the shipped app.
      lyricsProvider: const StaticLyricsProvider([]),
      prefs: prefs,
      settings: settings,
      collection: snap,
      shelves: shelves,
      baseDir: base,
    )
      .._applyNewDefaults()
      ..listenForLinks()
      ..refreshSourceConnection()
      ..fillCovers()
      ..resumeServerSync()
      ..refreshWallet();
  }

  /// Moves settings saved by an older version to the current defaults, once.
  void _applyNewDefaults() {
    final from = settings.defaults;
    if (from >= AppSettings.defaultsNow) return;
    if (from < 1) {
      for (final song in [...collection.songs]) {
        if (song.showReading != null) _mutate((s) => s.updateSong(song.id, (x) => x.showReading = false));
      }
      flushSave();
    }
    // Each step once: a later step leaves what an earlier one set (and the user changed since) alone.
    updateSettings((s) {
      if (from < 1) {
        s
          ..showReading = false
          ..libraryLayout = LibraryLayout.stack;
      }
      if (from < 3) s.repeat = SongRepeat.one;
      s.defaults = AppSettings.defaultsNow;
    });
  }

  @visibleForTesting
  void debugApplyNewDefaults() => _applyNewDefaults();

  // ── Persistence ──

  Timer? _saveTimer;
  DateTime? _dirtySince;

  /// Applies a change, then saves shortly after. Translation commits arrive line by line, and
  /// re-encoding the whole collection for each one stalled the UI, so writes are batched: at most
  /// 0.4 s after the last change and never more than 1.5 s after the first unsaved one. Pending
  /// changes are flushed when the app goes to the background.
  void _mutate(void Function(CollectionSnapshot) change) {
    change(collection);
    collection.touch();
    _dirtySince ??= DateTime.now();
    _saveTimer?.cancel();
    final waited = DateTime.now().difference(_dirtySince!);
    _saveTimer = Timer(waited >= const Duration(milliseconds: 1500) ? Duration.zero : const Duration(milliseconds: 400), flushSave);
    notifyListeners();
  }

  /// Writes pending changes now.
  void flushSave() {
    _saveTimer?.cancel();
    _saveTimer = null;
    if (_dirtySince == null) return;
    _dirtySince = null;
    try {
      repository.save(collection);
    } catch (_) {
      showBanner(AppBanner(tr('저장하지 못했어요: 저장 공간을 확인해 주세요.')));
    }
  }

  void updateSettings(void Function(AppSettings) change) {
    change(settings);
    prefs.setString(AppSettings.key, jsonEncode(settings.toJson()));
    notifyListeners();
  }

  // ── Navigation ──

  void push(Route r) {
    libraryPath = [...libraryPath, r];
    notifyListeners();
  }

  /// "+ 노래 추가": the song search, with the track's names searched when it is known
  /// (recommendation, now playing). A song already in the collection opens its LP. [replace]
  /// starts a new path.
  void openAdd([TrackKey? track, bool replace = false]) {
    final existing = track == null ? null : collection.existingSong(track);
    final Route r = existing != null
        ? PlayerRoute(existing.id)
        : track == null
            ? const SearchRoute()
            : SearchRoute('${TrackNormalizer.cleanTitle(track.title)} ${TrackNormalizer.primaryArtist(track.artist)}'.trim(), track);
    replace ? setPath([r]) : push(r);
  }

  void setPath(List<Route> path) {
    libraryPath = path;
    notifyListeners();
  }

  void pop() {
    if (libraryPath.isEmpty) return;
    libraryPath = libraryPath.sublist(0, libraryPath.length - 1);
    notifyListeners();
  }

  void selectTab(AppTab t) {
    selectedTab = t;
    notifyListeners();
  }

  /// How long a banner without a button stays up (QA #110, 7 s since #111).
  static const bannerDuration = Duration(seconds: 7);
  Timer? _bannerTimer;

  /// Shows [b] (or hides the banner). A banner without a button closes by itself after
  /// [bannerDuration], counted from when it appeared; one with a button stays until dismissed.
  void showBanner(AppBanner? b) {
    _bannerTimer?.cancel();
    _bannerTimer = null;
    banner = b;
    if (b != null && b.actionTitle == null) {
      _bannerTimer = Timer(bannerDuration, () {
        _bannerTimer = null;
        // Only this banner: a newer one has its own timer.
        if (!identical(banner, b)) return;
        banner = null;
        notifyListeners();
      });
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _bannerTimer?.cancel();
    for (final t in _rateTimers.values) {
      t.cancel();
    }
    super.dispose();
  }

  /// Screen links `vinylo://open/<screen>`: `library`, `search` (optional `?q=`), `add`, `quiz`,
  /// `saved` and `my`. Used by Play's pre-launch report and for sharing. Returns false for other
  /// links (such as the Spotify login redirect).
  bool openLink(Uri uri) {
    if (uri.scheme != 'vinylo' || uri.host != 'open') return false;
    _bannerTimer?.cancel();
    banner = null;
    final screen = uri.pathSegments.isEmpty ? 'library' : uri.pathSegments.first;
    switch (screen) {
      case 'search':
        selectedTab = AppTab.library;
        final q = uri.queryParameters['q'] ?? '';
        libraryPath = [SearchRoute(q)];
      case 'add':
        selectedTab = AppTab.library;
        libraryPath = [AddRoute(AddSongDraft())];
      case 'quiz':
        selectedTab = AppTab.quiz;
      case 'saved':
        selectedTab = AppTab.phrases;
      case 'gallery':
        selectedTab = AppTab.gallery;
      case 'my':
        selectedTab = AppTab.my;
      default:
        selectedTab = AppTab.library;
        libraryPath = [];
    }
    notifyListeners();
    return true;
  }

  /// Settings live in the "My page" tab.
  void openSettings() {
    _bannerTimer?.cancel();
    banner = null;
    selectedTab = AppTab.my;
    notifyListeners();
  }

  // ── Engines ──

  Language get target => settings.target;

  /// The language a song is translated into: its own choice from the add screen, else the app's.
  Language targetFor(String songID) {
    final code = collection.song(songID)?.targetLanguage;
    return code == null ? target : Language.named(code);
  }

  AppTheme get theme => AppTheme.of(settings.themeBase, settings.accent);

  String? apiKey(EngineKind kind) {
    final k = SecretKey.apiKeyFor(kind);
    return k == null ? null : secureStore.value(k);
  }

  TranslationEngine currentEngine() => EngineFactory.make(settings.engine, apiKey(settings.engine), settings.engineConfig);

  // ── Add flow (RQ-6, RQ-7) ──

  /// Saves the song and starts pre-translation. Returns the new song id.
  String addSong(AddSongDraft draft, {String? coverSourcePath}) {
    final doc = LRCParser.parse(draft.lyrics);
    final song = Song(
      title: draft.title.trim(),
      artist: draft.artist.trim(),
      album: draft.album,
      duration: draft.duration,
      lyricsType: doc.type,
      sourceProvider: draft.sourceProvider,
      curatedShelfID: draft.curatedShelfID,
      targetLanguage: draft.targetLanguage,
      // A new song starts from the 마이페이지 default; its toggle changes only this song.
      showReading: settings.showReading,
    );
    if (coverSourcePath != null) {
      song.coverPath = CoverStore.save(coverSourcePath, song.id);
      if (song.coverPath != null) song.coverSource = draft.coverSource;
    }
    if (draft.galleryPick != null) song.galleryCover = CoverStore.save(draft.galleryPick!, song.id);
    if (draft.pinterestPick != null) song.pinterestCover = CoverStore.save(draft.pinterestPick!, song.id);
    _mutate((s) {
      s.addSong(song, doc);
      // Language identification on the device (RQ-15).
      for (final l in s.lines.where((l) => l.songID == song.id)) {
        l.detectedLanguage = LanguageGuess.detect(l.text);
      }
    });
    startTranslation(song.id);
    if (draft.spotifyTrackID != null) _rememberSpotifyID(song.id, draft.spotifyTrackID!);
    _toServer((api, token) => api.putSong(token, songID: song.id, title: song.title, artist: song.artist, addedAt: song.addedAt));
    if (song.coverPath == null) fillCovers();
    return song.id;
  }

  /// Engine id recorded for songs left untranslated because they are already in the target language.
  static const sameLanguageEngine = 'same-language';

  /// Engine id for single lines kept as they are because they are already in the target language.
  static const sameLanguageLineEngine = 'same-language-line';

  /// True when the song was not translated because its lyrics are already in the target language.
  /// 발음 for this song: its own toggle, else the default for new songs (마이페이지).
  bool readingOn(String songID) => collection.song(songID)?.showReading ?? settings.showReading;

  void setReading(String songID, bool on) => _mutate((s) => s.updateSong(songID, (song) => song.showReading = on));

  bool translationSkipped(String songID) {
    final first = collection.linesFor(songID).firstOrNull;
    return first != null && collection.translation(songID, first.index, targetFor(songID).code)?.engineID == sameLanguageEngine;
  }

  void startTranslation(String songID, {TranslationEngine? forceEngine, bool skipSameLanguage = true}) {
    if (_jobs.containsKey(songID)) return;
    _rateTimers.remove(songID)?.cancel();
    final engine = forceEngine ?? currentEngine();
    final lines = collection.linesFor(songID);
    final target = targetFor(songID);
    // Lyrics already in the target language are not sent to any engine (no cost, no waiting).
    final untouched = collection.translatedCount(songID, targetFor(songID).code) == 0;
    if (skipSameLanguage && forceEngine == null && untouched && LanguageGuess.songLanguage(lines.map((l) => l.text)) == targetFor(songID).code) {
      _mutate((s) {
        for (final l in lines) {
          s.commit(Copied(l.index), songID: songID, target: targetFor(songID).code, engineID: sameLanguageEngine);
        }
        s.updateSong(songID, (song) => song.status = SongStatus.done);
      });
      showBanner(AppBanner(tr('가사가 이미 {0}(이)라서 해석을 생략했어요.', [target.nativeName])));
      return;
    }
    // Lines wholly in the target language already are kept as they are, without asking the AI
    // (fewer tokens); a line with even a little of another language is still translated.
    final copy = [
      for (final l in lines)
        if (forceEngine == null && collection.translation(songID, l.index, target.code) == null && LanguageGuess.isWhollyIn(l.text, target.code)) l.index
    ];
    if (copy.isNotEmpty) {
      _mutate((s) {
        for (final i in copy) {
          s.commit(Copied(i), songID: songID, target: target.code, engineID: sameLanguageLineEngine);
        }
      });
    }
    final done = collection.translations
        .where((t) => t.songID == songID && t.targetLanguage == targetFor(songID).code && t.outcome != Outcome.failed)
        .map((t) => t.index)
        .toSet();
    _mutate((s) => s.updateSong(songID, (song) => song.status = SongStatus.translating));

    final token = CancelToken();
    _jobs[songID] = token;
    final job = TranslationJob(songID: songID, lines: lines, target: target, engine: engine);
    job
        .run(
          alreadyDone: done,
          token: token,
          commit: (r) {
            if (!token.isCancelled) {
              _mutate((s) => s.commit(r, songID: songID, target: targetFor(songID).code, engineID: engine.id));
            }
          },
          progress: (p) {
            if (!token.isCancelled) {
              progress[songID] = p;
              notifyListeners();
            }
          },
        )
        .then((_) => _finishTranslation(songID, token, null), onError: (Object e) => _finishTranslation(songID, token, e));
  }

  void _finishTranslation(String songID, CancelToken token, Object? error) {
    if (_jobs[songID] == token) _jobs.remove(songID);
    // Paused (backgrounded) or deleted: keep "translating" so the job resumes on return.
    if (error is CancelledException || token.isCancelled) {
      notifyListeners();
      return;
    }
    final lines = collection.linesFor(songID).length;
    final ok = collection.translatedCount(songID, targetFor(songID).code);
    // A rate limit that passes in a minute: wait as long as the provider asked, then go on with
    // the lines still missing, a few times, instead of leaving the song failed.
    if (error is LLMError && error.kind == LLMErrorKind.rateLimited && !error.isDailyLimit && ok < lines) {
      final tries = _rateRetries[songID] = (_rateRetries[songID] ?? 0) + 1;
      if (tries <= maxRateRetries) {
        final wait = rateRetryWait(error.retryAfter);
        _rateTimers.remove(songID)?.cancel();
        _rateTimers[songID] = Timer(wait, () {
          _rateTimers.remove(songID);
          if (collection.song(songID) != null && !_jobs.containsKey(songID)) startTranslation(songID);
        });
        notifyListeners();
        showBanner(AppBanner(tr('요청이 많아 {0}초 뒤에 이어서 번역해요.', ['${wait.inSeconds}'])));
        return;
      }
    }
    _rateRetries.remove(songID);
    _mutate((s) => s.updateSong(
        songID, (song) => song.status = (error == null && ok == lines) ? SongStatus.done : SongStatus.failed));
    if (error is LLMError) {
      final fixable = error.kind == LLMErrorKind.invalidKey || error.kind == LLMErrorKind.missingAPIKey || error.kind == LLMErrorKind.unavailable;
      showBanner(AppBanner(tr(error.userMessage), actionTitle: fixable ? tr('설정') : null));
    }
  }

  /// Songs waiting out a rate limit before their translation goes on, and how often each waited.
  final _rateTimers = <String, Timer>{};
  final _rateRetries = <String, int>{};
  static const maxRateRetries = 6;

  /// The provider's wait, at least 15 s and at most 2 minutes; 30 s when it did not say.
  static Duration rateRetryWait(Duration? asked) {
    final s = (asked?.inSeconds ?? 30) + 2;
    return Duration(seconds: s.clamp(15, 120));
  }

  bool isTranslating(String songID) => _jobs.containsKey(songID) || _rateTimers.containsKey(songID);

  /// On relaunch only untranslated lines are processed (RQ-7).
  void _resumeUnfinishedJobs() {
    for (final song in [...collection.songs]) {
      if (song.status == SongStatus.translating) startTranslation(song.id);
    }
  }

  /// ONRQ-9: on-device inference pauses when the app leaves the foreground.
  void handleLifecycle(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.inactive || state == AppLifecycleState.detached) flushSave();
    if (state == AppLifecycleState.paused) _handRepeatToMusicApp();
    if (state == AppLifecycleState.resumed) _takeRepeatBack();
    _foreground = state == AppLifecycleState.resumed || state == AppLifecycleState.inactive;
    _updateEndWatch();
    if (state == AppLifecycleState.paused && settings.engine == EngineKind.onDevice) {
      for (final t in _jobs.values) {
        t.cancel();
      }
      LocalLlama.cancel();
      _jobs.clear();
      notifyListeners();
    } else if (state == AppLifecycleState.resumed) {
      _resumeUnfinishedJobs();
      refreshSourceConnection();
      _startReturnedSong();
    }
  }

  // ── Library actions ──

  bool toggleSaved(String songID, int index) {
    var saved = false;
    _mutate((s) => saved = s.toggleSaved(songID, index));
    Haptics.light();
    return saved;
  }

  /// Word book star (QA #124) for a word or expression seen in a song's line. The line and its
  /// translation are kept with the entry. Returns the new saved state.
  bool toggleWord(String text, String meaning, {WordKind kind = WordKind.word, String? songID, int? index}) {
    final line = songID != null && index != null ? collection.line(songID, index)?.text : null;
    final translation = songID != null && index != null && !translationSkipped(songID)
        ? collection.translationText(songID, index, targetFor(songID).code)
        : null;
    final song = songID != null ? collection.song(songID) : null;
    var saved = false;
    _mutate((s) => saved = s.toggleWord(SavedWord(
        text: text.trim(),
        meaning: meaning.trim(),
        kind: kind,
        songID: songID,
        index: index,
        line: line,
        lineTranslation: translation,
        songTitle: song?.title,
        artist: song?.artist)));
    Haptics.light();
    return saved;
  }

  /// Puts back an entry removed from the word book (undo), as it was.
  void restoreWord(SavedWord w) {
    _mutate((s) {
      if (!s.isWordSaved(w.text)) s.toggleWord(w);
    });
  }

  void setConquered(String songID, bool conquered) {
    final at = conquered ? DateTime.now() : null;
    _mutate((s) => s.updateSong(songID, (song) => song.conqueredAt = at));
    final token = _serverToken;
    if (token == null) {
      if (conquered) _conquerCoin(wallet.conquered(songID));
      return;
    }
    // The server decides the coin back (QA #108); a failure marks a full sync for later.
    unawaited(accountApi.setConquered(token, songID, at).then((j) {
      if (!conquered || j == null) return;
      _setServerCoins(j);
      _conquerCoin(((j['bonusCoins'] as num?)?.toInt() ?? 0, j['walletFull'] == true));
    }, onError: (Object _) => prefs.setBool(_syncPendingKey, true)));
  }

  /// Song edit (Figma "가사 수정"): title, artist and, when given, new lyrics and translation
  /// language. Changed lines and a new language are translated again; unchanged lines keep theirs.
  void editSong(String songID, {required String title, required String artist, String? lyrics, String? targetLanguage, bool setTarget = false}) {
    final ti = title.trim(), ar = artist.trim();
    if (ti.isEmpty || ar.isEmpty) return;
    final before = collection.song(songID);
    if (before == null) return;
    final lyricsChanged = lyrics != null && lyrics.trim().isNotEmpty && lyrics.trim() != LRCParser.format(collection.linesFor(songID)).trim();
    final targetChanged = setTarget && targetLanguage != before.targetLanguage;
    if (lyricsChanged || targetChanged) _jobs.remove(songID)?.cancel();
    _mutate((s) {
      s.updateSong(songID, (song) {
        song.title = ti;
        song.artist = ar;
        if (targetChanged) song.targetLanguage = targetLanguage;
      });
      if (lyricsChanged) {
        s.replaceLyrics(songID, LRCParser.parse(lyrics));
        for (final l in s.lines.where((l) => l.songID == songID)) {
          l.detectedLanguage = LanguageGuess.detect(l.text);
        }
      }
    });
    if (lyricsChanged || targetChanged) startTranslation(songID);
    final song = collection.song(songID);
    if (song != null) _toServer((api, token) => api.putSong(token, songID: songID, title: ti, artist: ar, addedAt: song.addedAt));
  }

  void setOffset(String songID, double offset) => _mutate((s) => s.updateSong(songID, (song) => song.offset = offset));

  void deleteSong(String songID, {required bool keepPhrases}) {
    _jobs.remove(songID)?.cancel();
    final song = collection.song(songID);
    for (final f in [song?.coverPath, song?.galleryCover, song?.pinterestCover]) {
      if (f != null) CoverStore.delete(f);
    }
    _mutate((s) => s.deleteSong(songID, keepPhrases: keepPhrases));
    quiz.forget(songID);
    _toServer((api, token) => api.deleteSong(token, songID));
  }

  void retranslate(String songID) {
    _jobs.remove(songID)?.cancel();
    _mutate((s) => s.translations.removeWhere((t) => t.songID == songID && t.targetLanguage == targetFor(songID).code));
    startTranslation(songID, skipSameLanguage: false);
  }

  // ── Explanations (RQ-11) ──

  Explanation? cachedExplanation(String songID, int index) =>
      collection.explanation(songID, index, targetFor(songID).code)?.explanation;

  Future<Explanation> explain(String songID, int index, {TranslationEngine? engine}) async {
    if (engine == null) {
      final cached = cachedExplanation(songID, index);
      if (cached != null) return cached;
    }
    final lines = collection.linesFor(songID);
    final line = lines.where((l) => l.index == index).firstOrNull;
    if (line == null) throw LLMError(LLMErrorKind.unavailable, detail: tr('줄을 찾을 수 없어요.'));
    final e = engine ?? currentEngine();
    final explanation = await e.explain(line, Prompts.context(line, lines), targetFor(songID));
    _mutate((s) => s.cacheExplanation(ExplanationRecord(
          songID: songID,
          index: index,
          targetLanguage: targetFor(songID).code,
          engineID: e.id,
          promptVersion: Prompts.version,
          explanation: explanation,
        )));
    return explanation;
  }

  // ── Listen sessions (RQ-13) ──

  void recordSession(ListenSession session) {
    if (session.linesReached.isEmpty && session.explanationsOpened.isEmpty) return;
    _mutate((s) => s.sessions.add(session));
  }

  bool shouldSuggestConquered(String songID) => mastery.shouldSuggest(songID, collection);
  bool canMarkConquered(String songID) => mastery.canMarkConquered(songID, collection);

  // ── Now playing (RQ-2, RQ-3, RQ-4) ──

  /// The collection song matching what the source is playing, if any.
  Song? get nowPlayingSong {
    // A song just started from the app shows at once, before the music app reports it.
    final pending = _seek == null ? null : collection.song(_seek!.songID);
    if (pending != null && _seekValid(pending)) return pending;
    final snap = nowPlaying;
    if (snap == null) return null;
    final byID = collection.songs.where((s) => isNowPlaying(s)).firstOrNull;
    return byID ?? TrackMatcher.match(snap.track, collection.songs);
  }

  /// Music-app track ids (Spotify id, or "package|media id") seen playing a collection song. Music
  /// apps show titles in the display language (レモン / Lemon), so once a track has matched a song
  /// by title, its id keeps matching when the title changes.
  late final Map<String, String> _trackSongs = () {
    try {
      return Map<String, String>.from(jsonDecode(prefs.getString(_trackSongsKey) ?? '{}') as Map);
    } catch (_) {
      return <String, String>{};
    }
  }();
  static const _trackSongsKey = 'track.songs.v1';

  /// [snap] plays [song]: remember its track id, and take the music app's length when ours is off.
  void _linkPlaying(Song song, PlaybackSnapshot snap) {
    final id = snap.trackID;
    if (id != null && _trackSongs[id] != song.id) {
      _trackSongs[id] = song.id;
      prefs.setString(_trackSongsKey, jsonEncode(_trackSongs));
    }
    final d = snap.track.duration;
    if (d != null && d > 0 && (song.duration == null || (song.duration! - d).abs() > TrackMatcher.durationTolerance)) {
      _mutate((c) => c.updateSong(song.id, (x) => x.duration = d));
    }
  }

  void _learnTrackID(PlaybackSnapshot snap) {
    final id = snap.trackID;
    final known = id == null ? null : _trackSongs[id];
    if (id == null || (known != null && collection.song(known) != null)) return;
    final song = TrackMatcher.match(snap.track, collection.songs);
    if (song == null) return;
    _trackSongs[id] = song.id;
    prefs.setString(_trackSongsKey, jsonEncode(_trackSongs));
  }

  /// Whether the music app is playing [song]: the Spotify track the app started for it, or the
  /// same title, artist and length.
  bool isNowPlaying(Song song) {
    final snap = nowPlaying;
    if (snap == null) return false;
    final id = _spotifyIDs[song.id];
    if (id != null && snap.trackID == id) return true;
    final learned = snap.trackID == null ? null : _trackSongs[snap.trackID];
    // A remembered song that was deleted no longer counts.
    if (learned != null && collection.song(learned) != null) return learned == song.id;
    return TrackMatcher.matches(song.trackKey, snap.track) ||
        TrackMatcher.looselyMatches(song.trackKey, snap.track, collection.songs.map((s) => s.trackKey));
  }

  /// The user connected Spotify (optional since 0.11.0): songs then start in the Spotify app.
  bool get spotifyConnected => settings.connectedSources.contains(SourceID.spotify);

  /// Google sign-in is offered only in builds that have the client IDs.
  bool get googleAvailable => GoogleAuth.isConfigured;

  /// Sign in with Apple is offered on iOS.
  bool get appleAvailable => AppleAuth.isSupported;
  AccountInfo? get account => settings.account;

  /// The account server; null keeps the account on this device only.
  AccountApi accountApi = AccountApi();

  /// Push notifications; null until Firebase starts, and in tests.
  Push? pushService;

  /// Revokes the Google grant on account deletion; tests replace it.
  @visibleForTesting
  Future<void> Function() googleDisconnect = GoogleAuth.disconnect;

  /// Throws [GoogleSignInException] on failure; a cancelled sign-in changes nothing.
  Future<void> signInGoogle() => _signIn(GoogleAuth.signIn);

  /// Throws [SignInWithAppleException] on failure; a cancelled sign-in changes nothing.
  Future<void> signInApple() => _signIn(AppleAuth.signIn);

  /// Signs in, registers the user on the account server (when the build has one), then keeps
  /// the profile. A server failure leaves the app signed out and is rethrown.
  Future<void> _signIn(Future<SignInResult?> Function() provider) async {
    final r = await provider();
    if (r != null) await completeSignIn(r);
  }

  /// The part of sign-in after the provider answered; tests call it directly.
  @visibleForTesting
  Future<void> completeSignIn(SignInResult r) async {
    if (accountApi.isConfigured) {
      final token = r.idToken;
      if (token == null) throw const AccountApiException('no ID token');
      // A new account starts from the coins and streak this phone kept (QA #108).
      final session = await accountApi.register(token,
          name: r.account.name, country: _deviceCountry, musicApp: settings.musicService, guest: _guestWallet.guestJson);
      await secureStore.set(session.encode(), SecretKey.vinyloSession);
      // The phone's coins went to the account (or the account had its own): none stay behind.
      _guestWallet.coins = 0;
      prefs.setString(_guestWalletKey, _guestWallet.encode());
      _accountWallet = null;
      prefs.remove(_accountWalletKey);
    }
    updateSettings((s) => s.account = r.account);
    if (accountApi.isConfigured) {
      await syncToServer();
      await refreshWallet();
    }
  }

  /// Signs out on this device. The account stays on the server.
  Future<void> signOut() async {
    if (settings.account?.provider == 'google') await GoogleAuth.signOut();
    await secureStore.delete(SecretKey.vinyloSession);
    updateSettings((s) => s.account = null);
  }

  // ── The music app the user listens with ──

  MusicService? get musicService => MusicService.byId(settings.musicService);

  /// The mini player above the tab bar (QA #109): on iOS only for Apple Music (chosen, or no app
  /// chosen); Android follows any music app, so it always may show.
  bool get showsMiniPlayer => !Platform.isIOS || musicService == null || musicService == MusicService.appleMusic;

  /// The choices for this phone's country (KR: YouTube Music, Spotify, Melon, Apple Music + more).
  (List<MusicService>, List<MusicService>) get musicServiceChoices => MusicService.choices(_deviceCountry, language: settings.uiLanguage);

  /// Chooses the music app; kept on the server for a signed-in user (for the team's statistics).
  void setMusicService(MusicService? s) {
    updateSettings((x) => x.musicService = s?.id);
    _toServer((api, token) => api.setMusicApp(token, s?.id));
  }

  /// iOS plays in Vinylo only with Apple Music: chosen, or not chosen and Apple Music connected.
  Future<bool> get _playsInApp async {
    if (playsElsewhere) return false;
    return attachMusicApp();
  }

  /// iOS with another music app chosen (#104): Vinylo never starts Apple Music; the user plays
  /// the song in their app and the lyrics run on the phone's clock.
  bool get playsElsewhere {
    final s = musicService;
    return isIOS && s != null && s != MusicService.appleMusic;
  }

  /// The song the user went to play in their music app; it starts on the clock when they return.
  String? _returnSongID;

  /// Where the lyrics start when the user comes back from the music app (QA #104): the song has
  /// already been playing there for about this long.
  static const returnStart = 1.0;

  /// "○○에서 틀고 올래요": the lyrics start from [returnStart] when the user comes back to Vinylo.
  void startOnReturn(Song song) => _returnSongID = song.id;

  /// "이미 듣고 있어요" (from 0 s) or back from the music app (from [returnStart]): the lyrics run
  /// from [at], playing, unless a music app Vinylo follows already reports the song.
  void startElsewhere(Song song, {double at = 0}) {
    _returnSongID = null;
    if (isNowPlaying(song)) return;
    startTapSync(song, at);
  }

  void _startReturnedSong() {
    final id = _returnSongID;
    if (id == null) return;
    _returnSongID = null;
    final song = collection.song(id);
    if (song != null) startElsewhere(song, at: returnStart);
  }

  /// Whether the "only play and pause" note was shown on the song screen that is open (QA #104).
  bool _otherAppNoteShown = false;

  /// A song screen opened: the note may be shown once more on it.
  void songScreenOpened() => _otherAppNoteShown = false;

  /// The controls moved only the lyrics' clock: the music app itself is not moved. Shown once
  /// each time a song screen is opened.
  void _noteOtherAppControl() {
    if (_otherAppNoteShown) return;
    _otherAppNoteShown = true;
    showBanner(AppBanner(tr('Vinylo에서는 Apple Music 외의 앱은 재생과 멈춤만 지원하고 있어요. 더 많은 기능을 꼭 지원할 수 있도록 준비할게요.')));
  }

  /// Home → album → lyrics. The song starts where Vinylo can start it, unless it is already the
  /// one in the music app: Apple Music on iOS at once; on Android the chosen app (or the last one
  /// used) a second after the lyrics are up, since an app that is not running comes to the front.
  /// Returns true when the user has to start it in their music app (iOS, any other app).
  Future<bool> startFromHome(Song song) async {
    if (isNowPlaying(song)) return false;
    if (isIOS) {
      if (!await _playsInApp) return true;
      await playSong(song);
      return false;
    }
    await Future<void>.delayed(const Duration(seconds: 1));
    if (!isNowPlaying(song)) await playSong(song);
    return false;
  }

  /// iOS, any other app: opens [song]'s search in the chosen app. Without a search link (Melon,
  /// Genie, FLO) the name goes on the clipboard and the app opens; the web search is the last way.
  Future<void> openInMusicService(Song song, MusicService s) async {
    final q = searchQuery(song);
    Future<bool> open(Uri? u) async {
      if (u == null) return false;
      try {
        await Links.open(u);
        return true;
      } catch (_) {
        return false;
      }
    }

    if (await open(s.searchLink(q))) return;
    if (s.appLink != null) {
      await Clipboard.setData(ClipboardData(text: q));
      if (await open(s.appLink)) {
        showBanner(AppBanner(tr('곡 이름을 복사했어요. {0}에서 붙여넣어 검색해 주세요.', [tr(s.label)])));
        return;
      }
    }
    if (!await open(s.webSearch(q))) {
      _returnSongID = null; // nothing opened: no return to wait for
      showBanner(AppBanner(tr('음악 앱을 열지 못했어요. 음악 앱에서 직접 검색해 주세요.')));
    }
  }

  // ── Server sync (metadata only: no lyrics, translations or covers) ──

  String? get _deviceCountry {
    final c = PlatformDispatcher.instance.locale.countryCode;
    return c != null && RegExp(r'^[A-Za-z]{2}$').hasMatch(c) ? c.toUpperCase() : null;
  }

  /// The session token while signed in on a build with a server; null otherwise.
  String? get _serverToken {
    if (!accountApi.isConfigured || settings.account == null) return null;
    final s = AccountSession.decode(secureStore.value(SecretKey.vinyloSession));
    return s != null && s.isValid ? s.token : null;
  }

  static const _syncPendingKey = 'server.syncPending.v1';

  /// Sends one change in the background. A failure (offline, server down) is not shown; it
  /// marks a full sync, which runs on the next start.
  void _toServer(Future<void> Function(AccountApi api, String token) send) {
    final token = _serverToken;
    if (token == null) return;
    unawaited(send(accountApi, token).then((_) {}, onError: (Object _) => prefs.setBool(_syncPendingKey, true)));
  }

  /// Uploads every song's metadata, conquered state and best quiz scores. Runs after sign-in and,
  /// when an earlier change did not reach the server, on the next start.
  Future<void> syncToServer() async {
    final token = _serverToken;
    if (token == null) return;
    final scores = quiz.scores;
    try {
      for (final song in [...collection.songs]) {
        await accountApi.putSong(token, songID: song.id, title: song.title, artist: song.artist, addedAt: song.addedAt);
        if (song.conqueredAt != null) await accountApi.setConquered(token, song.id, song.conqueredAt);
        for (final e in (scores[song.id] ?? const <int, int>{}).entries) {
          await accountApi.putQuiz(token, song.id, e.key, score: e.value);
        }
      }
      await prefs.setBool(_syncPendingKey, false);
    } on AccountApiException {
      await prefs.setBool(_syncPendingKey, true);
    }
  }

  /// Runs the full sync left over from an earlier failure.
  void resumeServerSync() {
    if (prefs.getBool(_syncPendingKey) == true) unawaited(syncToServer());
  }

  // ── LP coins and the study streak (QA #108) ──
  // Signed in on a build with a server: the server keeps the wallet and the app shows its last
  // answer. Otherwise the phone keeps it (core/wallet.dart has the same rules).

  static const _guestWalletKey = 'wallet.guest.v1';
  static const _accountWalletKey = 'wallet.account.v1';

  late final Wallet _guestWallet = Wallet.decode(prefs.getString(_guestWalletKey)) ?? _newGuestWallet();
  Wallet? _accountWallet;

  Wallet _newGuestWallet() {
    final w = Wallet();
    prefs.setString(_guestWalletKey, w.encode());
    return w;
  }

  /// The wallet shown and used now.
  Wallet get wallet => _serverToken == null
      ? _guestWallet
      : (_accountWallet ??= Wallet.decode(prefs.getString(_accountWalletKey)) ?? Wallet());

  /// Today as coins and streaks count it (midnight Korean time).
  String get walletDay => Wallet.dayOf(DateTime.now());

  void _saveWallet() {
    final w = wallet;
    prefs.setString(identical(w, _guestWallet) ? _guestWalletKey : _accountWalletKey, w.encode());
    notifyListeners();
  }

  /// Takes the server's wallet fields from any answer that has them.
  void _setServerCoins(Map<String, dynamic> j) {
    if (_serverToken == null || j['coinBalance'] is! num) return;
    final w = wallet;
    w.coins = (j['coinBalance'] as num).toInt();
    if (j['unlimitedUpload'] is bool) w.unlimited = j['unlimitedUpload'] as bool;
    if (j['streakDays'] is num) {
      final fresh = Wallet.fromServer(j, goal: w.streakGoal);
      w
        ..streakDays = fresh.streakDays
        ..lastStudyDay = fresh.lastStudyDay
        ..streakRewards = fresh.streakRewards
        ..streakGoal = fresh.streakGoal;
    }
    _saveWallet();
  }

  /// Asks the server for the wallet (signed in); nothing to do on the phone.
  Future<void> refreshWallet() async {
    final token = _serverToken;
    if (token == null) return;
    try {
      _setServerCoins(await accountApi.coins(token));
    } on AccountApiException {
      // Offline: the last answer stays.
    }
  }

  /// Pays one LP for adding a song. False when there is none (the sheet that offers ways to get
  /// one opens then). Throws [AccountApiException] when the server cannot be reached.
  Future<bool> payForSong() async {
    final token = _serverToken;
    if (token == null) {
      final ok = wallet.spend();
      if (ok) _saveWallet();
      return ok;
    }
    try {
      _setServerCoins(await accountApi.spendCoin(token));
      return true;
    } on AccountApiException catch (e) {
      if (e.status != 402) rethrow;
      wallet.coins = 0;
      _saveWallet();
      return false;
    }
  }

  void _conquerCoin((int, bool) result) {
    final (given, full) = result;
    if (_serverToken == null) _saveWallet();
    if (given > 0) {
      showBanner(AppBanner(tr('곡을 정복해서 LP {0}개를 돌려받았어요.', ['$given'])));
    } else if (full) {
      showBanner(AppBanner(tr('LP가 가득 차 있어서 이번에는 LP를 받지 못했어요.')));
    }
  }

  /// The study streak today (days in a row with a quiz level passed, Korean days).
  int get streak => wallet.streakOn(walletDay);

  /// Whether today already counts for the streak.
  bool get studiedToday => wallet.studiedOn(walletDay);

  /// The days a quiz level was passed (yyyy-mm-dd, Korean days), kept on this phone for the
  /// streak calendar.
  Set<String> get studyDays => (prefs.getStringList(_studyDaysKey) ?? const []).toSet();
  static const _studyDaysKey = 'study.days.v1';

  /// A quiz level passed: counts today for the study streak and gives its rewards.
  void _studied() {
    prefs.setStringList(_studyDaysKey, ({...studyDays, walletDay}.toList()..sort()));
    final token = _serverToken;
    if (token == null) {
      final r = wallet.studied(walletDay);
      if (r == null) return;
      _saveWallet();
      _streakNote(r.reached, r.coins);
      return;
    }
    if (wallet.studiedOn(walletDay)) return;
    unawaited(accountApi.study(token).then((j) {
      _setServerCoins(j);
      _streakNote([for (final d in (j['reached'] as List? ?? const [])) if (d is num) d.toInt()], (j['rewardCoins'] as num?)?.toInt() ?? 0);
    }, onError: (Object _) {}));
  }

  void _streakNote(List<int> reached, int coins) {
    if (reached.isEmpty) return;
    final days = reached.last;
    showBanner(AppBanner(coins > 0
        ? tr('{0}일 연속 학습! LP {1}개를 받았어요.', ['$days', '$coins'])
        : tr('{0}일 연속 학습! LP가 가득 차 있어서 LP는 받지 못했어요.', ['$days'])));
  }

  /// The streak goal: 7, 14 or 30 days (onboarding, My page).
  void setStreakGoal(int days) {
    wallet.streakGoal = days;
    _saveWallet();
    _toServer((api, token) => api.setStreakGoal(token, days));
  }

  /// Uses a coupon. Returns null when it worked, else what to tell the user.
  Future<String?> redeemCoupon(String code) async {
    final c = code.trim().toUpperCase();
    if (!RegExp(r'^[A-Z0-9][A-Z0-9-]{2,31}$').hasMatch(c)) return tr('쿠폰 번호를 다시 확인해 주세요.');
    if (!accountApi.isConfigured) return tr('지금은 쿠폰을 쓸 수 없어요.');
    try {
      final j = await accountApi.redeemCoupon(c, token: _serverToken, device: _installID, have: _serverToken == null ? wallet.coins : null);
      final coins = (j['coins'] as num?)?.toInt() ?? 0;
      if (_serverToken == null) {
        wallet.addCoupon(coins);
        _saveWallet();
      } else {
        _setServerCoins(j);
      }
      showBanner(AppBanner(tr('쿠폰으로 LP {0}개를 받았어요.', ['$coins'])));
      return null;
    } on AccountApiException catch (e) {
      return switch (e.status) {
        404 || 400 => tr('없는 쿠폰이에요. 번호를 다시 확인해 주세요.'),
        409 => tr('이미 사용한 쿠폰이에요.'),
        422 => tr('LP가 이미 가득 차 있어요. LP를 쓴 뒤에 다시 넣어 주세요.'),
        410 => tr('기간이 지났거나 모두 사용된 쿠폰이에요.'),
        429 => tr('오늘은 더 시도할 수 없어요. 내일 다시 해 주세요.'),
        _ => tr('쿠폰을 확인하지 못했어요. 인터넷 연결을 확인해 주세요.'),
      };
    }
  }

  /// A tap on something not on sale yet (fake door test): [item] is coins_3, premium or ad, with
  /// the user's feedback if any. Sent quietly; a failure is not shown.
  Future<void> noteInterest(String item, {required String source, String? tapId, bool notify = false, String? comment, String? pushToken}) async {
    try {
      await _report({'kind': 'interest', 'item': item, 'source': source, 'tapId': tapId, 'notify': notify, 'comment': comment, 'pushToken': pushToken});
    } on AccountApiException {
      // Not counted this time.
    }
  }

  /// "알려주세요" on a fake door. Notifications are asked for first in onboarding; whoever did not
  /// allow them is asked once more here. The wish is kept on the phone too (for an in-app notice
  /// when it opens) and sent with the phone's push address. Returns whether a push can reach it.
  Future<bool> notifyWhenOpen(String item, {required String source, String? tapId}) async {
    prefs.setStringList(_waitKey, {...?prefs.getStringList(_waitKey), item}.toList());
    String? token;
    final p = pushService;
    if (p != null && (await p.allowed || await p.ask())) token = await p.token();
    await noteInterest(item, source: source, tapId: tapId, notify: true, pushToken: token);
    track('fake_door_notify', {'item': item, 'source': source, 'push': token != null ? 'yes' : 'no'});
    return token != null;
  }

  /// A usage event for Google Analytics (QA #108 fake door funnel: coin_sheet_open →
  /// fake_door_tap → fake_door_feedback / fake_door_notify). Nothing without Firebase.
  void track(String name, Map<String, Object> params) => pushService?.logEvent(name, params);

  /// The tab or library screen showing, for Google Analytics (see ScreenTracker).
  String get screenName {
    if (selectedTab == AppTab.library && libraryPath.isNotEmpty) {
      return switch (libraryPath.last) {
        SearchRoute() => 'search',
        AddRoute() => 'add_song',
        CoverSelectRoute() => 'cover_select',
        TranslatingRoute() => 'translating',
        SavedRoute() => 'song_saved_lines',
        PlayerRoute() => 'player',
        SpotifyListRoute() => 'spotify_list',
      };
    }
    return switch (selectedTab) {
      AppTab.library => 'home',
      AppTab.quiz => 'quiz_tab',
      AppTab.phrases => 'saved_tab',
      AppTab.gallery => 'gallery_tab',
      AppTab.my => 'my_page',
    };
  }

  /// A screen_view for Google Analytics. Nothing without Firebase.
  void logScreen(String name) => pushService?.logScreen(name);

  /// What this phone asked to be told about (coins_3, premium, ad).
  List<String> get waitingFor => prefs.getStringList(_waitKey) ?? const [];
  static const _waitKey = 'fakedoor.notify.v1';

  /// At most this many lines go with a translation report (server: REPORT_LINES).
  static const reportLines = 3;

  /// This install's random id: anonymous reports carry it so the server can limit them per phone.
  String get _installID => prefs.getString(_installKey) ?? () {
        final id = newUUID();
        prefs.setString(_installKey, id);
        return id;
      }();
  static const _installKey = 'install.id.v1';

  String get _platform => isIOS ? 'ios' : 'android';

  Future<void> _report(Map<String, Object?> body) async {
    if (!accountApi.isConfigured) throw const AccountApiException('not configured');
    String? cut(String? s, int n) => s == null || s.trim().isEmpty ? null : (s.trim().length <= n ? s.trim() : s.trim().substring(0, n));
    if (body['comment'] is String) body['comment'] = cut(body['comment'] as String, 500);
    await accountApi.sendReport({...body, 'appVersion': appVersion, 'platform': _platform}..removeWhere((_, v) => v == null),
        token: _serverToken, device: _installID);
  }

  /// Reports an AI translation of [songID], signed in or not. With [lines] (up to [reportLines]),
  /// those lines' original and translation go along, as an exception for reviewing the
  /// translation; without, only the song's names, the reason and the engine. Throws
  /// [AccountApiException] when it cannot be sent.
  Future<void> reportTranslation(String songID, {required ReportReason reason, List<int> lines = const [], String? comment}) async {
    final song = collection.song(songID);
    if (song == null) return;
    final target = targetFor(songID).code;
    final picked = (lines.toSet().toList()..sort()).take(reportLines).toList();
    final first = picked.isEmpty ? null : collection.translation(songID, picked.first, target);
    final engineID = first?.engineID ??
        collection.translations.where((x) => x.songID == songID && x.targetLanguage == target).map((x) => x.engineID).firstOrNull ??
        currentEngine().id;
    final text = {for (final l in collection.linesFor(songID)) l.index: l.text};
    String? cut(String? s) => s == null ? null : (s.length <= 300 ? s : s.substring(0, 300));
    await _report({
      'kind': 'translation',
      'reason': reason.name,
      'title': song.title,
      'artist': song.artist,
      if (picked.isNotEmpty)
        'lines': [
          for (final i in picked) {'index': i, 'original': cut(text[i] ?? ''), 'translation': cut(collection.translation(songID, i, target)?.text)},
        ],
      'comment': comment,
      'engine': engineID.split('@').first.split(':').first,
      'model': engineID,
      'promptVersion': first?.promptVersion ?? Prompts.version,
      'targetLanguage': target,
    });
    for (final i in picked.isEmpty ? [null] : picked) {
      _reported.add('$songID#${i ?? '*'}');
    }
    notifyListeners();
  }

  /// Reports the lyrics [songID] was added with (another song's, time tags off, lines missing):
  /// the song's names and length and where the lyrics came from (the LRCLIB upload), no lyrics.
  Future<void> reportLyrics(String songID, {required LyricsReportReason reason, String? comment}) async {
    final song = collection.song(songID);
    if (song == null) return;
    final lrclib = RegExp(r'^lrclib:(\d+)$').firstMatch(song.sourceProvider)?.group(1);
    await _report({
      'kind': 'lyrics',
      'reason': reason.id,
      'title': song.title,
      'artist': song.artist,
      'duration': song.duration,
      'lrclibId': lrclib == null ? null : int.parse(lrclib),
      'source': lrclib == null ? song.sourceProvider : 'lrclib',
      'comment': comment,
    });
    _reported.add('$songID#lyrics');
    notifyListeners();
  }

  /// My page → 피드백 보내기. [email] only when the user wants an answer.
  Future<void> sendFeedback({required FeedbackKind kind, required String message, String? email}) => _report({
        'kind': 'feedback',
        'category': kind.name,
        'message': message.trim().length <= 2000 ? message.trim() : message.trim().substring(0, 2000),
        'email': email?.trim().isEmpty ?? true ? null : email!.trim(),
      });

  final _reported = <String>{};

  /// True once the song (or line) was reported in this run of the app.
  bool wasReported(String songID, [int? lineIndex]) => _reported.contains('$songID#${lineIndex ?? '*'}');

  /// Deletes the account: the user signs in once more so the server can check who is asking
  /// (and, for Apple, revoke the Apple tokens), then everything on the server is deleted, a Google
  /// account's grant to Vinylo is revoked, and the app signs out.
  /// Returns false when the user cancels. Songs and lyrics on the device are not touched.
  Future<bool> deleteAccount() async {
    final current = settings.account;
    if (current == null) return true;
    if (accountApi.isConfigured) {
      final r = current.isApple ? await AppleAuth.signIn() : await GoogleAuth.signIn();
      if (r == null) return false;
      final token = r.idToken;
      if (token == null) throw const AccountApiException('no ID token');
      await accountApi.delete(token, authorizationCode: r.authorizationCode);
    }
    if (!current.isApple) await googleDisconnect();
    await signOut();
    return true;
  }

  /// Opens the Spotify login (PKCE) or, when already logged in, connects to the Spotify app.
  Future<void> connect(SourceID id) async {
    if (id != SourceID.spotify || !spotifyAuth.isConfigured) return;
    if (!spotifyAuth.hasToken) {
      try {
        await spotifyAuth.startLogin();
      } catch (_) {
        showBanner(AppBanner(tr('브라우저를 열지 못했어요.')));
      }
      return;
    }
    updateSettings((st) => st.connectedSources.add(id));
    await attachSpotify();
    fillCovers();
  }

  /// Logs out of Spotify; any other music app is still followed.
  Future<void> disconnect(SourceID id) async {
    if (id != SourceID.spotify) return;
    await spotifyAuth.logout();
    await SpotifyRemote.disconnect();
    _spotifyLists = null;
    _detachPrimary();
    updateSettings((s) => s.connectedSources.remove(id));
  }

  // ── Playback position shared by the player, its controls and the line popup ──

  _SeekOverride? _seek;

  bool _seekValid(Song song) {
    final o = _seek;
    if (o == null || o.songID != song.id) return false;
    final snap = nowPlaying;
    // The music app has reported back after the seek, or the seek is stale.
    final caughtUp = snap != null && isNowPlaying(song) && snap.reportedAt.isAfter(o.at.add(const Duration(milliseconds: 800)));
    // Spotify can take a few seconds (search, play, its own status lag) to report a new song.
    if (caughtUp || DateTime.now().difference(o.at) > const Duration(seconds: 10)) {
      _seek = null;
      return false;
    }
    return true;
  }

  /// Position of [song] in seconds while the music app plays it, or null. Right after a seek or a
  /// play/pause the requested state is used until the music app reports back (Spotify is polled
  /// every 3 s), so lyrics and the seek bar move at once.
  /// True while another song has just been started and the music app has not caught up yet.
  bool _supersededBy(Song song) {
    final o = _seek;
    if (o == null || o.songID == song.id) return false;
    final pending = collection.song(o.songID);
    return pending != null && _seekValid(pending);
  }

  double? positionOf(Song song) {
    if (_supersededBy(song)) return null;
    if (_seekValid(song)) {
      final o = _seek!;
      return o.position + (o.playing ? DateTime.now().difference(o.at).inMicroseconds / 1e6 : 0);
    }
    if (isNowPlaying(song)) return (SyncEngine()..update(nowPlaying!)).position();
    return tapSynced(song) ? _tapSync!.position() : null;
  }

  bool isPlayingSong(Song song) {
    if (_supersededBy(song)) return false;
    if (_seekValid(song)) return _seek!.playing;
    if (isNowPlaying(song)) return nowPlaying?.isPlaying ?? false;
    return tapSynced(song) && _tapSync!.isPlaying;
  }

  // ── Tap to sync: lyrics on the phone's clock, for music the app can't follow ──

  TapSyncClock? _tapSync;

  /// [song] runs on the tap-to-sync clock. A music app that reports the song takes over.
  bool tapSynced(Song song) => _tapSync?.songID == song.id && !isNowPlaying(song);

  /// The tap-to-sync clock was turned on by the user (menu → 싱크 맞추기 → 탭으로 싱크 만들기),
  /// not by coming back from the music app or "이미 듣고 있어요" (QA #110).
  bool _tapSyncByUser = false;

  /// [song] runs on tap to sync the user turned on; the player shows the tap-sync note only then.
  bool tapSyncedByUser(Song song) => _tapSyncByUser && tapSynced(song);

  /// The user tapped the line being sung: the lyrics run from [position] (seconds).
  void startTapSync(Song song, double position) {
    _seek = null;
    _tapSync = TapSyncClock(song.id, position);
    _tapSyncByUser = false;
    notifyListeners();
  }

  void stopTapSync() {
    if (_tapSync == null) return;
    _tapSync = null;
    _tapSyncByUser = false;
    notifyListeners();
  }

  /// Saves the times tapped for each line; the song then has synced lyrics. Unless a music app
  /// follows the song, the lyrics keep running from [now] (the last tap's time plus the delay).
  void saveTapTimings(String songID, List<double> starts, {double? now}) {
    _mutate((c) => c.setLineStarts(songID, starts));
    final song = collection.song(songID);
    if (song != null && now != null && !isNowPlaying(song)) {
      _tapSync = TapSyncClock(songID, now);
      _tapSyncByUser = true;
    }
    notifyListeners();
  }

  /// Moves [song] to [position] seconds; starts it (Spotify or practice mode) when it is not playing.
  /// Returns true when the user has to start it in their music app first (iOS, another app chosen,
  /// #104): the screen then shows the "○○에서 틀고 올래요" dialog.
  bool seekSong(Song song, double position) {
    final linked = isNowPlaying(song);
    final at = max(0.0, position);
    if (!linked && tapSynced(song)) {
      _tapSync!.seek(at);
      notifyListeners();
      // Only the lyrics moved; the other music app stays where it is (#104).
      if (playsElsewhere) _noteOtherAppControl();
      return false;
    }
    if (!linked && playsElsewhere) return true;
    if (linked && !(source?.capabilities.contains(SourceCapability.seek) ?? true)) {
      showBanner(AppBanner(tr('이 음악 앱은 구간 이동을 지원하지 않아요.')));
      return false;
    }
    _seek = _SeekOverride(song.id, at, DateTime.now(), linked ? isPlayingSong(song) : true);
    notifyListeners();
    if (linked) {
      source?.seek(at);
    } else {
      playSong(song, at: at);
    }
    return false;
  }

  /// Plays or pauses [song]. Returns true when the user has to start it in their music app first
  /// (iOS, another app chosen, #104): the screen then shows the "○○에서 틀고 올래요" dialog.
  bool togglePlaySong(Song song) {
    if (!isNowPlaying(song) && !_seekValid(song) && tapSynced(song)) {
      final play = !_tapSync!.isPlaying;
      _tapSync!.setPlaying(play);
      notifyListeners();
      // iOS: the music app itself pauses and resumes too (QA #47).
      if (OtherAudio.supported) unawaited(play ? _resumeOtherApp() : OtherAudio.pauseOthers());
      return false;
    }
    if (!isNowPlaying(song) && !_seekValid(song)) {
      if (playsElsewhere) return true;
      playSong(song);
      return false;
    }
    final playing = isPlayingSong(song);
    _seek = _SeekOverride(song.id, positionOf(song) ?? 0, DateTime.now(), !playing);
    notifyListeners();
    playing ? source?.pause() : source?.play();
    return false;
  }

  /// The music app gets the "resume" signal; when nothing plays within 1.5 s it is opened, so one
  /// tap on its ▶ starts the song again.
  Future<void> _resumeOtherApp() async {
    if (await OtherAudio.resumeOthers()) return;
    final s = musicService;
    var opened = false;
    if (s != null) {
      try {
        await Links.open(s.homeLink);
        opened = true;
      } catch (_) {}
    }
    showBanner(AppBanner(opened ? tr('{0}에서 ▶를 눌러 다시 재생해 주세요.', [tr(s!.label)]) : tr('음악 앱에서 ▶를 눌러 다시 재생해 주세요.')));
  }

  // ── End of the song (feedback 11/22 #8) ──

  /// How long before the end the song is caught, so the music app does not move on to its next track.
  static const endMargin = 1.2;
  DateTime? _endCaught;

  /// Called by the player on screen. Just before [song] ends it goes back to the start: it plays
  /// again with the repeat button on, otherwise it stops there. Needs a music app that reports the
  /// song's length and can seek. Returns whether the end was caught.
  bool catchSongEnd(Song song) {
    final s = source, snap = nowPlaying;
    if (s == null || snap == null || !snap.isPlaying || !isNowPlaying(song) || _supersededBy(song)) return false;
    if (!s.capabilities.contains(SourceCapability.seek)) return false;
    final length = snap.track.duration;
    if (length == null || length < 10) return false;
    final position = (SyncEngine()..update(snap)).position();
    if (position == null || position < length - endMargin) return false;
    // The music app takes a moment to report the new position.
    final now = DateTime.now();
    if (_endCaught != null && now.difference(_endCaught!) < const Duration(seconds: 4)) return false;
    _endCaught = now;
    // 다음 곡 (QA #70): the next song of the collection opens and plays; the music app is paused
    // first so it does not move on to a track of its own.
    if (settings.repeat == SongRepeat.all) {
      final next = adjacentSong(song, 1);
      if (next != null) {
        unawaited(s.pause().catchError((_) {}));
        playAdjacent(song, 1);
        return true;
      }
    }
    final repeat = settings.repeat != SongRepeat.off;
    _seek = _SeekOverride(song.id, 0, now, repeat);
    endsCaught++;
    notifyListeners();
    unawaited(_restart(s, play: repeat));
    return true;
  }

  // ── 한 곡 반복 on any screen (QA #70) ──
  // The player caught the end only while its lyrics were the top screen, so a song played from the
  // home, another tab or the mini player ran on to the music app's next track ("sometimes it
  // repeats, sometimes not"). With 한 곡 반복 the end is now caught here, on any screen, while
  // Vinylo is in front; in the background the music app repeats it ([_handRepeatToMusicApp]).

  Timer? _endWatch;
  bool _foreground = true;

  /// Tap sync is recording this song: its end is left alone.
  String? recordingSongID;

  /// Ends caught so far, so the player on screen scrolls its lyrics back to the top.
  int endsCaught = 0;

  void _updateEndWatch() {
    final on = _foreground && settings.repeat == SongRepeat.one && (nowPlaying?.isPlaying ?? false);
    if (on) {
      _endWatch ??= Timer.periodic(const Duration(milliseconds: 200), (_) => checkSongEnd());
    } else {
      _endWatch?.cancel();
      _endWatch = null;
    }
  }

  /// The collection song playing, started over just before its end (한 곡 반복).
  @visibleForTesting
  bool checkSongEnd() {
    final song = nowPlayingSong;
    if (song == null || song.id == recordingSongID || settings.repeat != SongRepeat.one) return false;
    _noteNearEnd(song);
    return catchSongEnd(song);
  }

  /// A collection song seen in its last seconds, and when.
  ({String songID, DateTime at})? _nearEnd;

  /// How close to the reported end a song counts as ending. Music apps report a length that can be
  /// a few seconds longer than the audio (Apple Music's "Espresso": 175.5 s, over at about 172 s),
  /// so the song may change before [endMargin] is reached.
  static const nearEndWindow = 8.0;

  void _noteNearEnd(Song song) {
    final snap = nowPlaying;
    final length = snap?.track.duration;
    if (snap == null || !snap.isPlaying || length == null || !isNowPlaying(song)) return;
    final position = (SyncEngine()..update(snap)).position();
    if (position != null && position >= length - nearEndWindow) _nearEnd = (songID: song.id, at: DateTime.now());
  }

  /// The music app moved on from a collection song in its last seconds (QA #70, 한 곡 반복): the
  /// song is brought back and plays from the start. Back first (the previous track, at its start),
  /// then, if the music app did not come back to it, the song is asked for again.
  void _bringBackEndedSong(NowPlayingSource from, PlaybackSnapshot snap) {
    final near = _nearEnd;
    if (near == null || settings.repeat != SongRepeat.one) return;
    if (DateTime.now().difference(near.at) > const Duration(seconds: 6)) {
      _nearEnd = null;
      return;
    }
    final song = collection.song(near.songID);
    if (song == null || near.songID == recordingSongID || TrackMatcher.matches(song.trackKey, snap.track)) return;
    _nearEnd = null;
    final now = DateTime.now();
    _endCaught = now;
    endsCaught++;
    _seek = _SeekOverride(song.id, 0, now, true);
    unawaited(() async {
      try {
        await from.previous();
        await Future<void>.delayed(const Duration(milliseconds: 1800));
        if (!isNowPlaying(song)) await playSong(song);
      } catch (_) {}
    }());
  }

  /// The music app was asked to repeat the song while Vinylo is away (QA #115).
  NowPlayingSource? _repeatHandedTo;

  /// Vinylo's own repeat ([catchSongEnd]) runs only while the player is on screen. With the repeat
  /// button on and a collection song playing, the app going to the background (closed, screen off)
  /// asks the music app to repeat the song itself, so it keeps repeating.
  void _handRepeatToMusicApp() {
    final s = source;
    if (s == null || !settings.repeatSong || _repeatHandedTo != null) return;
    final song = nowPlayingSong;
    if (song == null || !isNowPlaying(song) || !isPlayingSong(song)) return;
    _repeatHandedTo = s;
    unawaited(s.setRepeatOne(true));
  }

  /// Back in Vinylo: the music app's repeat is turned off again, so other music there is not stuck
  /// on one song; the player's own repeat takes over.
  void _takeRepeatBack() {
    final s = _repeatHandedTo;
    if (s == null) return;
    _repeatHandedTo = null;
    unawaited(s.setRepeatOne(false));
  }

  Future<void> _restart(NowPlayingSource s, {required bool play}) async {
    try {
      if (!play) await s.pause();
      await s.seek(0);
    } catch (_) {
      // The music app went away.
    }
  }

  late final Map<String, String> _spotifyIDs = () {
    try {
      return Map<String, String>.from(jsonDecode(prefs.getString(_spotifyIDsKey) ?? '{}') as Map);
    } catch (_) {
      return <String, String>{};
    }
  }();
  static const _spotifyIDsKey = 'spotify.trackIDs.v1';

  void _rememberSpotifyID(String songID, String trackID) {
    _spotifyIDs[songID] = trackID;
    prefs.setString(_spotifyIDsKey, jsonEncode(_spotifyIDs));
  }
  /// Spotify track id for a song: remembered, or looked up once with Spotify search.
  Future<String?> _trackIDFor(Song song) async {
    final known = _spotifyIDs[song.id];
    if (known != null || !spotifyAuth.hasToken) return known;
    final hit = await spotifyLibrary.findTrack(song.title, song.artist);
    if (hit == null) return null;
    _rememberSpotifyID(song.id, hit.id);
    // Use Spotify's length so the playing track links to this song's lyrics.
    final d = hit.duration;
    if (d != null && (song.duration == null || (song.duration! - d).abs() > TrackMatcher.durationTolerance)) {
      _mutate((c) => c.updateSong(song.id, (x) => x.duration = d));
    }
    return hit.id;
  }

  /// Plays a song. With Spotify connected it starts in the Spotify app (App Remote SDK); otherwise
  /// the music app being followed is asked to find and play it. The screens switch at once and the
  /// music app confirms a moment later.
  Future<void> playSong(Song song, {double at = 0}) async {
    // iOS with another app chosen: Apple Music is never started instead of it (#104).
    if (playsElsewhere) return;
    _seek = _SeekOverride(song.id, at, DateTime.now(), true);
    notifyListeners();
    void fail(String message, {String? action, VoidCallback? onAction}) {
      if (_seek?.songID == song.id) _seek = null;
      _pendingStart = null;
      showBanner(AppBanner(message, actionTitle: action, onAction: onAction));
    }

    try {
      if (spotifyConnected) {
        final player = await attachSpotify();
        if (player != null) {
          final id = await _trackIDFor(song);
          if (id == null) {
            fail(tr('Spotify에서 이 곡을 찾지 못했어요.'));
            return;
          }
          final err = await player.playTrack('spotify:track:$id', position: at);
          if (err != null) fail(err);
          return;
        }
      }
      final app = await attachMusicApp() ? _musicApp : null;
      if (app == null) {
        if (spotifyConnected && !MusicApp.supported) {
          fail(spotifyRemoteIssue ?? tr('Spotify 앱과 연결하지 못했어요 ({0}).', ['—']), action: tr('다시 연결'), onAction: () {
            showBanner(null);
            attachSpotify(retryRemote: true);
          });
        } else if (!MusicApp.supported) {
          // Nothing to follow: the user plays the song in their music app and the lyrics run on
          // tap to sync from [at].
          if (song.lyricsType != LyricsType.synced) {
            fail(tr('음악 앱에서 이 곡을 틀어 주세요. 싱크가 없는 가사는 메뉴에서 탭으로 싱크를 만들 수 있어요.'));
            return;
          }
          startTapSync(song, at);
          showBanner(AppBanner(tr('음악 앱에서 이 곡을 틀어 주세요. 어긋나면 듣고 있는 줄을 탭하세요.')));
        } else {
          fail(tr('음악 앱과 연결되지 않았어요. 연결하면 듣는 곡의 가사가 따라와요.'), action: tr('연결하기'), onAction: () {
            showBanner(null);
            requestMusicAppAccess();
          });
        }
        return;
      }
      // Already the track in the music app: just resume there.
      if (app.last != null && TrackMatcher.matches(song.trackKey, app.last!.track)) {
        source = app;
        activeSourceID = app.id;
        if (at > 0) await app.seek(at);
        await app.play();
        return;
      }
      _pendingStart = _PendingStart(song.id, at, DateTime.now());
      // The app the user chose, and only that one; otherwise the last one used.
      final chosen = musicService?.androidPackage;
      final err = await app.playFromSearch(searchQuery(song), want: song.trackKey, package: chosen ?? _lastMusicPackage, only: chosen != null, opened: () {
        _pendingStart = null;
        Clipboard.setData(ClipboardData(text: searchQuery(song)));
        showBanner(AppBanner(tr('곡 이름을 복사했어요. {0}에서 붙여넣어 검색해 주세요.', [tr(musicService!.label)])));
      });
      if (err != null) fail(err);
    } catch (e) {
      fail('$e');
    }
  }

  /// The player's ⏮ / ⏭ (QA #70): the song before or after [song] in the home order (newest first,
  /// looping like the home carousel), songs still translating left out.
  Song? adjacentSong(Song song, int step) {
    final list = collection.songsNewestFirst.where((s) => s.id == song.id || !isTranslating(s.id)).toList();
    final i = list.indexWhere((s) => s.id == song.id);
    if (i < 0 || list.length < 2) return null;
    return list[(i + step) % list.length];
  }

  /// Opens the song before or after [song] in place of its player and plays it there.
  void playAdjacent(Song song, int step) {
    final next = adjacentSong(song, step);
    if (next == null) return;
    final path = [...libraryPath];
    if (path.isNotEmpty && path.last is PlayerRoute) path.removeLast();
    setPath([...path, PlayerRoute(next.id, play: true)]);
  }

  /// What a music app is searched for to find [song].
  String searchQuery(Song song) => '${TrackNormalizer.primaryArtist(song.artist)} ${song.title}'.trim();

  /// A song asked to start in another music app; seeks to [at] once the app reports it.
  _PendingStart? _pendingStart;

  String? get _lastMusicPackage => prefs.getString(_musicPackageKey);
  static const _musicPackageKey = 'musicApp.lastPackage.v1';

  /// Tests drive playback with a simulated source.
  @visibleForTesting
  void debugAttach(NowPlayingSource s) => _attach(s);

  /// Tests: a report from the music app, as _onSnapshot takes it.
  @visibleForTesting
  void debugReport(PlaybackSnapshot snap) {
    nowPlaying = snap;
    _learnTrackID(snap);
    notifyListeners();
  }

  void _attach(NowPlayingSource s) {
    _sourceSub?.cancel();
    if (_primary != s) _primary?.dispose();
    _primary = s;
    source = s;
    activeSourceID = s.id;
    _sourceSub = s.snapshots.listen((snap) => _onSnapshot(s, snap));
    notifyListeners();
  }

  void _detachPrimary() {
    _sourceSub?.cancel();
    _primary?.dispose();
    if (source == _primary) {
      source = _musicApp;
      activeSourceID = _musicApp?.id;
      nowPlaying = _musicApp?.last;
    }
    _primary = null;
    notifyListeners();
  }

  /// A report from either source. The screens follow whichever app is playing; a paused report
  /// from another source doesn't take over from one that is playing.
  void _onSnapshot(NowPlayingSource from, PlaybackSnapshot snap) {
    // With the App Remote connected, Spotify's own media session would only duplicate it.
    if (from == _musicApp && _primary is SpotifyRemoteSource && snap.appPackage == 'com.spotify.music') return;
    if (from != source && source != null && (nowPlaying?.isPlaying ?? false) && !snap.isPlaying) return;
    source = from;
    activeSourceID = from.id;
    _bringBackEndedSong(from, snap);
    nowPlaying = snap;
    _learnTrackID(snap);
    if (from == _musicApp && snap.appPackage != null && snap.isPlaying && prefs.getString(_musicPackageKey) != snap.appPackage) {
      prefs.setString(_musicPackageKey, snap.appPackage!);
    }
    final p = _pendingStart;
    if (p != null) {
      final song = collection.song(p.songID);
      if (song == null || DateTime.now().difference(p.at) > const Duration(seconds: 20)) {
        _pendingStart = null;
      } else if (TrackMatcher.sameNames(song.trackKey, snap.track) || TrackMatcher.sameArtistAndLength(song.trackKey, snap.track)) {
        // The song the app asked for: it is this song whatever length the music app's release
        // has, or whatever title it shows (CROOKED for 삐딱하게). Its id and length are kept so the
        // lyrics follow it from now on.
        _pendingStart = null;
        _linkPlaying(song, snap);
        if (p.position > 1) from.seek(p.position);
      }
    }
    if (from == _musicApp) _artFromMusicApp(snap);
    _updateEndWatch();
    notifyListeners();
  }

  // ── Any music app (Android media sessions) ──

  /// Notification access is granted, so other music apps can be followed.
  bool musicAppAccess = false;

  /// Starts following other music apps when notification access is granted. Returns whether it is.
  Future<bool> attachMusicApp() async {
    if (_musicApp != null) return true;
    if (!MusicApp.supported) return false;
    musicAppAccess = await MusicApp.hasAccess();
    if (!musicAppAccess) {
      notifyListeners();
      return false;
    }
    final app = MusicAppSource(onIdle: _onMusicAppIdle);
    try {
      await app.start();
    } catch (_) {
      app.dispose();
      musicAppAccess = false;
      notifyListeners();
      return false;
    }
    _musicApp = app;
    // Lives as long as the app: the music-app source is never replaced.
    app.snapshots.listen((snap) => _onSnapshot(app, snap));
    // iOS: the Apple Music playlists load as soon as it is connected (feedback 11/23).
    if (appleMusicLibraryReady) spotifyLists(refresh: true);
    notifyListeners();
    return true;
  }

  void _onMusicAppIdle() {
    if (source != _musicApp) return;
    source = _primary;
    activeSourceID = _primary?.id;
    nowPlaying = null;
    notifyListeners();
  }

  /// The library suggests connecting a music app until access is granted or the card is closed.
  bool get showMusicAppPrompt => MusicApp.supported && !musicAppAccess && !(prefs.getBool(_musicPromptKey) ?? false);
  static const _musicPromptKey = 'musicApp.promptDismissed.v1';

  void dismissMusicAppPrompt() {
    prefs.setBool(_musicPromptKey, true);
    notifyListeners();
  }

  /// Explains notification access, then opens the Android settings screen for it. The app
  /// connects when the user comes back (see [refreshSourceConnection]).
  Future<void> requestMusicAppAccess() async {
    if (!MusicApp.supported) return;
    try {
      await MusicApp.openAccessSettings();
    } catch (_) {
      showBanner(AppBanner(tr('설정을 열지 못했어요.')));
      return;
    }
    // iOS asks for permission in a system sheet and answers when it is closed: connect right away.
    if (Platform.isIOS) await attachMusicApp();
  }

  /// Follows other music apps (when allowed) and reconnects to the Spotify app, at launch and
  /// when the app becomes active again (RQ-2).
  Future<void> refreshSourceConnection() async {
    if (_musicApp == null) await attachMusicApp();
    if (_primary is SpotifyRemoteSource || !spotifyConnected || !spotifyAuth.isConfigured || !spotifyAuth.hasToken) return;
    await attachSpotify();
  }

  final _artTries = <String, int>{};
  final _artBusy = <String>{};

  /// Saves the music app's album art for a collection song that has no cover yet. The art can come
  /// a moment after the song, so a miss is tried again on the next reports.
  Future<void> _artFromMusicApp(PlaybackSnapshot snap) async {
    final song = TrackMatcher.match(snap.track, collection.songs);
    if (song == null || song.coverPath != null || _artBusy.contains(song.id)) return;
    final tries = _artTries[song.id] ?? 0;
    if (tries >= 5) return;
    _artTries[song.id] = tries + 1;
    _artBusy.add(song.id);
    final bytes = await MusicApp.artwork(title: snap.track.title);
    _artBusy.remove(song.id);
    if (bytes == null || collection.song(song.id)?.coverPath != null) return;
    final name = CoverStore.saveBytes(bytes, song.id, ext: 'jpg');
    if (name != null) _mutate((s) => s.updateSong(song.id, (x) => x.coverPath = name));
  }

  /// The cover Apple Music shows for the song being added, when that song is the one playing.
  Future<Uint8List?> playingCoverFor(TrackKey track) async {
    final snap = nowPlaying;
    if (snap == null || activeSourceID != SourceID.musicApp || !TrackMatcher.matches(snap.track, track)) return null;
    if (snap.appPackage != 'com.apple.android.music' && snap.appName != 'Apple Music') return null;
    return MusicApp.artwork(title: snap.track.title);
  }

  // ── Covers chosen while translating (Notion "LLM이 번역하는 동안") ──

  /// [source] is where the cover came from (`album`, `gallery`, `pinterest`, `preset:<i>`), so
  /// "앨범 커버 수정" opens with it selected (QA #69).
  void setCoverFromFile(String songID, String path, {String? source}) =>
      _replaceCover(songID, CoverStore.save(path, songID), source: source);

  /// A generated "CD colour" cover rendered to PNG by the UI.
  void setCoverBytes(String songID, Uint8List png, {String? source}) =>
      _replaceCover(songID, CoverStore.saveBytes(png, songID), source: source);

  void _replaceCover(String songID, String? name, {String? source}) {
    if (name == null) {
      showBanner(AppBanner(tr('커버를 저장하지 못했어요.')));
      return;
    }
    final old = collection.song(songID)?.coverPath;
    if (old != null && old != name) CoverStore.delete(old);
    _mutate((s) => s.updateSong(songID, (song) {
          song.coverPath = name;
          song.coverSource = source;
        }));
  }

  /// Keeps the photos picked from the gallery and from Pinterest with the song (QA #69), as their
  /// own copies beside the cover, so "앨범 커버 수정" still shows them in their tiles. A path that is
  /// already the kept copy (the edit screen shows it) is left alone.
  void saveCoverPicks(String songID, {String? gallery, String? pinterest}) {
    final song = collection.song(songID);
    if (song == null || (gallery == null && pinterest == null)) return;
    String? keep(String? old, String? picked) {
      if (picked == null || (old != null && CoverStore.file(old).path == picked)) return old;
      final name = CoverStore.save(picked, songID);
      if (name == null) return old;
      if (old != null) CoverStore.delete(old);
      return name;
    }

    final g = keep(song.galleryCover, gallery), p = keep(song.pinterestCover, pinterest);
    _mutate((s) => s.updateSong(songID, (x) {
          x.galleryCover = g;
          x.pinterestCover = p;
        }));
  }

  // ── Spotify library (playlists, saved albums, liked songs) ──

  /// Logged in with the scopes needed to read the library.
  bool get spotifyLibraryReady =>
      spotifyAuth.isConfigured && spotifyAuth.hasToken && spotifyAuth.hasLibraryScopes && settings.connectedSources.contains(SourceID.spotify);

  /// iOS: Apple Music is connected (MusicKit), so its library is read through the Apple Music API.
  bool get appleMusicLibraryReady => Platform.isIOS && musicAppAccess;

  /// The playlists shown in "내 플레이리스트" and on the home shelf: Apple Music on iOS, Spotify elsewhere.
  bool get libraryReady => appleMusicLibraryReady || spotifyLibraryReady;

  Future<(List<SpotifyList>, List<SpotifyList>)>? _spotifyLists;

  /// Playlists and saved albums, fetched once per session unless [refresh] is set.
  Future<(List<SpotifyList>, List<SpotifyList>)> spotifyLists({bool refresh = false}) {
    if (refresh || _spotifyLists == null) {
      final f = appleMusicLibraryReady
          ? AppleMusicLibrary.lists()
          : Future.wait([spotifyLibrary.playlists(), spotifyLibrary.savedAlbums()]).then((r) => (r[0], r[1]));
      _spotifyLists = f;
      // A failed load is retried next time.
      f.catchError((Object _) {
        if (_spotifyLists == f) _spotifyLists = null;
        return (const <SpotifyList>[], const <SpotifyList>[]);
      });
    }
    return _spotifyLists!;
  }

  /// The tracks of one list, from wherever it came from.
  Future<List<SpotifyTrack>> listTracks(SpotifyList list) =>
      list.appleMusic ? AppleMusicLibrary.tracks(list) : spotifyLibrary.tracks(list);

  final Set<String> _coverTried = {};
  bool _fillingCovers = false;

  /// Gives songs without a cover their album art (one search per song per session): from Spotify
  /// when it is connected, otherwise from the iTunes Search API.
  Future<void> fillCovers() async {
    if (_fillingCovers) return;
    final useSpotify = spotifyAuth.isConfigured && spotifyAuth.hasToken;
    _fillingCovers = true;
    try {
      for (final song in [...collection.songs]) {
        if (song.coverPath != null || song.sourceProvider == 'demo' || !_coverTried.add(song.id)) continue;
        try {
          final url = useSpotify
              ? (await spotifyLibrary.findTrack(song.title, song.artist))?.imageUrl
              : await webArtwork.find(song.title, song.artist);
          if (url == null) continue;
          final bytes = await SpotifyLibrary.download(url);
          if (bytes == null || collection.song(song.id)?.coverPath != null) continue;
          final name = CoverStore.saveBytes(bytes, song.id, ext: 'jpg');
          if (name != null) _mutate((s) => s.updateSong(song.id, (x) => x.coverPath = name));
        } on SpotifyLibraryException catch (e) {
          if (e.status == 401 || e.status == 403 || e.status == 429) break;
        } catch (_) {
          // Offline: try again next session.
          _coverTried.remove(song.id);
          break;
        }
      }
    } finally {
      _fillingCovers = false;
    }
  }

  // ── Spotify playback: only through the Spotify app (App Remote SDK) ──

  /// Why the Spotify app cannot be used right now, or null (shown in settings and banners).
  String? spotifyRemoteIssue;
  bool _remoteFailed = false;

  bool get usingSpotifyApp => _primary is SpotifyRemoteSource;

  /// Hook for tests: replaces the platform connection.
  @visibleForTesting
  static Future<void> Function()? debugConnectRemote;

  /// The Spotify app connection, connecting first if needed. Returns null (with
  /// [spotifyRemoteIssue] set) when the Spotify app is missing or refuses. A failed connection is
  /// not retried on every play, only when [retryRemote] is set or the app becomes active again.
  Future<SpotifyRemoteSource?> attachSpotify({bool retryRemote = false}) async {
    final current = _primary;
    if (current is SpotifyRemoteSource) return current;
    if (_remoteFailed && !retryRemote) return null;
    if (!SpotifyRemote.supported) {
      spotifyRemoteIssue = tr('이 기기에서는 Spotify 재생을 지원하지 않아요.');
      _remoteFailed = true;
      notifyListeners();
      return null;
    }
    try {
      if (debugConnectRemote != null) {
        await debugConnectRemote!();
      } else {
        if (!await SpotifyRemote.installed()) throw const SpotifyRemoteException('CouldNotFindSpotifyApp');
        await SpotifyRemote.connect();
      }
      spotifyRemoteIssue = null;
      _remoteFailed = false;
      final s = SpotifyRemoteSource(onError: (m) => showBanner(AppBanner(m)), onDisconnected: _onSpotifyAppLost);
      _attach(s);
      return s;
    } on SpotifyRemoteException catch (e) {
      spotifyRemoteIssue = e.userMessage;
    } catch (e) {
      spotifyRemoteIssue = '$e';
    }
    _remoteFailed = true;
    notifyListeners();
    return null;
  }

  /// The Spotify app closed the connection; the next play reconnects.
  void _onSpotifyAppLost() {
    if (_primary is! SpotifyRemoteSource) return;
    _remoteFailed = false;
    if (source == _primary) nowPlaying = null;
    _detachPrimary();
  }

  // ── Recommendations ──

  final Map<String, List<ShelfEntry>> _recommendCache = {};
  int _recommendVersion = -1;

  /// Cached per collection version: the library rebuilds on every playback tick.
  List<ShelfEntry> recommendations({Song? after, int limit = 10}) {
    if (_recommendVersion != collection.version) {
      _recommendCache.clear();
      _recommendVersion = collection.version;
    }
    return _recommendCache['${after?.id}:$limit'] ??= Recommender.pick(shelves, collection, after: after, limit: limit);
  }

  final Map<String, bool> _quizable = {};
  int _quizVersion = -1;

  /// Whether a song has enough lyric lines for a quiz, cached per collection version.
  bool canQuiz(String songID) {
    if (_quizVersion != collection.version) {
      _quizable.clear();
      _quizVersion = collection.version;
    }
    return _quizable[songID] ??= QuizBuilder.canQuiz(collection.linesFor(songID));
  }

  /// A line to show under an album: a saved phrase first, else an early translated line.
  (String, String?)? featuredLine(String songID) {
    final lines = collection.linesFor(songID);
    if (lines.isEmpty) return null;
    String? tr(int i) => collection.translations
        .where((t) => t.songID == songID && t.index == i && t.targetLanguage == targetFor(songID).code)
        .firstOrNull
        ?.text;
    final saved = collection.phrases.where((p) => p.songID == songID).map((p) => p.index).toList()..sort();
    for (final i in saved) {
      final l = lines.where((l) => l.index == i).firstOrNull;
      if (l != null) return (l.text, tr(i));
    }
    final pick = lines.where((l) => l.text.trim().split(RegExp(r'\s+')).length >= 4).firstOrNull ?? lines.first;
    return (pick.text, tr(pick.index));
  }

  // ── Quiz (Notion "가사 빈칸 문제", levels; clearing all marks the song conquered) ──

  late final QuizProgress quiz = QuizProgress(prefs);

  /// Lines with their translations for the quiz builder.
  Map<int, String> translationsFor(String songID) => {
        for (final t in collection.translations)
          if (t.songID == songID && t.targetLanguage == targetFor(songID).code && t.text != null) t.index: t.text!,
      };

  /// Records a passed level and its [score] (0 to 100). Returns true when this pass conquered
  /// the song.
  bool passQuizLevel(String songID, int level, {int? score}) {
    quiz.pass(songID, level);
    _studied();
    if (score != null) {
      final best = quiz.recordScore(songID, level, score);
      _toServer((api, token) => api.putQuiz(token, songID, level, score: best, completedAt: DateTime.now()));
    }
    notifyListeners();
    if (quiz.level(songID) >= QuizBuilder.levels && collection.song(songID)?.isConquered == false) {
      setConquered(songID, true);
      return true;
    }
    return false;
  }

  void recordQuizActivity() {
    quiz.markToday();
    notifyListeners();
  }

  // ── Data (RQ-18, PR-10) ──

  String exportData() => CollectionMerger.export(collection);

  ImportReport importData(String data) {
    final incoming = CollectionMerger.decode(data);
    late ImportReport report;
    _mutate((s) => report = CollectionMerger.merge(incoming, s));
    return report;
  }

  int get storageUsedBytes => StorageMeter.bytes(baseDir);

  /// Removes the database, covers, model file and stored keys (PR-10).
  Future<void> deleteAll() async {
    _saveTimer?.cancel();
    _dirtySince = null;
    for (final t in _jobs.values) {
      t.cancel();
    }
    _jobs.clear();
    progress.clear();
    try {
      repository.deleteAll();
    } catch (_) {}
    try {
      if (CoverStore.dir.existsSync()) CoverStore.dir.deleteSync(recursive: true);
    } catch (_) {}
    ModelManager.deleteModel();
    await secureStore.deleteAll();
    await prefs.remove(AppSettings.key);
    quiz.clear();
    await disconnect(SourceID.spotify);
    collection = CollectionSnapshot();
    settings = AppSettings();
    libraryPath = [];
    selectedTab = AppTab.library;
    notifyListeners();
  }
}

/// Makes the AppModel available to the widget tree and rebuilds dependents on change.
class AppScope extends InheritedNotifier<AppModel> {
  const AppScope({super.key, required AppModel model, required super.child}) : super(notifier: model);

  static AppModel of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;
  static AppModel read(BuildContext context) => context.getInheritedWidgetOfExactType<AppScope>()!.notifier!;
}

extension ModelContext on BuildContext {
  AppModel get model => AppScope.of(this);
  AppModel get readModel => AppScope.read(this);
}

/// The installed app's version and build (pubspec.yaml's `version`, e.g. 0.18.17+53), read when the
/// app starts; shown on My page and sent with reports. "dev" where it cannot be read (tests).
String get appVersion => _appVersion;
String _appVersion = 'dev';

Future<void> _loadAppVersion() async {
  try {
    final p = await PackageInfo.fromPlatform();
    _appVersion = p.buildNumber.isEmpty ? p.version : '${p.version}+${p.buildNumber}';
  } catch (_) {
    // Keeps "dev".
  }
}

/// Exposes kDebugMode-free platform name for copy that differs between Android and iOS.

bool get isIOS => defaultTargetPlatform == TargetPlatform.iOS;

/// A seek or play/pause the music app has not confirmed yet.
class _SeekOverride {
  final String songID;
  final double position;
  final DateTime at;
  final bool playing;
  const _SeekOverride(this.songID, this.position, this.at, this.playing);
}

class _PendingStart {
  final String songID;
  final double position;
  final DateTime at;
  const _PendingStart(this.songID, this.position, this.at);
}
