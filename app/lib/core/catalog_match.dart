import 'lyrics.dart';
import 'models.dart';

/// One song from the Apple Music catalog search on iOS (`catalogSearch` in AppleMusicBridge.swift).
class CatalogSong {
  final String id, title, artist;
  final String? album;
  final double? duration;
  const CatalogSong({required this.id, required this.title, required this.artist, this.album, this.duration});

  TrackKey get trackKey => TrackKey(title: title, artist: artist, album: album, duration: duration);

  /// From the channel's map; null when it has no id or title.
  static CatalogSong? fromMap(Object? m) {
    if (m is! Map) return null;
    final id = '${m['id'] ?? ''}', title = '${m['title'] ?? ''}';
    if (id.isEmpty || title.isEmpty) return null;
    final ms = m['durationMs'];
    return CatalogSong(
      id: id,
      title: title,
      artist: '${m['artist'] ?? ''}',
      album: m['album'] as String?,
      duration: ms is num && ms > 0 ? ms / 1000 : null,
    );
  }
}

/// Which catalog song plays a song of the collection (#86, #105). The search's first answer is
/// often another recording (a live one) or another song altogether when the catalog lacks it.
class CatalogMatch {
  /// How far apart the lengths may be when only the title (the artist written in another script:
  /// 아이유 / IU) or only the artist (the title in another language: Through the Night / 밤편지)
  /// agrees.
  static const sameLength = 3.0;

  static final _live = RegExp(r'\blive\b', caseSensitive: false);

  /// A live recording: "Live" in the title or the album ("Live at the Royal Albert Hall").
  static bool isLive(String title, String? album) => _live.hasMatch(title) || _live.hasMatch(album ?? '');

  /// The same song: the same title and primary artist, or the same title or the same primary
  /// artist and length within [sameLength] s (#105).
  static bool sameSong(TrackKey want, CatalogSong c) {
    if (TrackMatcher.sameNames(want, c.trackKey)) return true;
    final a = want.duration, b = c.duration;
    if (a == null || b == null || (a - b).abs() > sameLength) return false;
    return TrackNormalizer.normalize(want.title) == TrackNormalizer.normalize(c.title) || _sameArtist(want.artist, c.artist);
  }

  /// The same primary artist, as [TrackMatcher.sameNames] compares them.
  static bool _sameArtist(String x, String y) {
    final a = TrackNormalizer.normalize(TrackNormalizer.primaryArtist(x));
    final b = TrackNormalizer.normalize(TrackNormalizer.primaryArtist(y));
    if (a.isEmpty || b.isEmpty) return false;
    return a == b || a.contains(b) || b.contains(a);
  }

  /// The catalog song for [want], or null when none is that song. A live recording only when
  /// [want]'s title says live; then the closest length.
  static CatalogSong? pick(TrackKey want, Iterable<CatalogSong> found) {
    final wantLive = _live.hasMatch(want.title);
    final same = [for (final c in found) if (sameSong(want, c)) c];
    if (same.isEmpty) return null;
    int liveOff(CatalogSong c) => isLive(c.title, c.album) == wantLive ? 0 : 1;
    double lengthOff(CatalogSong c) {
      final a = want.duration, b = c.duration;
      return a == null || b == null ? double.infinity : (a - b).abs();
    }

    // A stable sort keeps the catalog's order among equals.
    final ranked = [for (final (i, c) in same.indexed) (i, c)]
      ..sort((x, y) {
        final byLive = liveOff(x.$2).compareTo(liveOff(y.$2));
        if (byLive != 0) return byLive;
        final byLength = lengthOff(x.$2).compareTo(lengthOff(y.$2));
        return byLength != 0 ? byLength : x.$1.compareTo(y.$1);
      });
    return ranked.first.$2;
  }
}
