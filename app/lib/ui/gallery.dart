import 'dart:math';

import 'package:flutter/material.dart' hide Route;
import 'package:flutter/services.dart';

import '../app/app_model.dart';
import '../app/i18n.dart';
import '../core/models.dart';
import 'components.dart';
import 'covers.dart';

// The gallery tab (QA #78, draft): the LPs conquered, in the order they were conquered, laid out
// like a route map on a paper spread (after a magazine's photo route): covers of a few sizes
// zig-zag down the page, joined by a hand-drawn line, each with its number. Dashed empty frames
// after the last one are the next LPs to come. Paper in both themes.

/// The paper and its ink. The same in light and dark (the page is a printed spread).
const _paper = Color(0xFFF6F3EC);
const _ink = Color(0xFF26231F);
const _inkSoft = Color(0xFF7A746A);
const _dash = Color(0xFFB4AC9F);

/// Debug preview: --dart-define=VINYLO_GALLERY_DEMO=true shows every song as if conquered (one a
/// day, oldest first) when none is yet. Display only; nothing is saved.
const _demo = bool.fromEnvironment('VINYLO_GALLERY_DEMO');

class GalleryView extends StatelessWidget {
  const GalleryView({super.key});

  @override
  Widget build(BuildContext context) {
    final model = context.model;
    final conquered = model.collection.songs.where((s) => s.isConquered).toList()..sort((a, b) => a.conqueredAt!.compareTo(b.conqueredAt!));
    var songs = [for (final s in conquered) (s, s.conqueredAt!)];
    if (_demo && songs.isEmpty) {
      final all = model.collection.songsNewestFirst.reversed.toList();
      final now = DateTime.now();
      songs = [for (final (i, s) in all.indexed) (s, now.subtract(Duration(days: all.length - i)))];
    }
    final bottom = MediaQuery.paddingOf(context).bottom;
    return Scaffold(
      backgroundColor: _paper,
      appBar: AppBar(
        backgroundColor: _paper,
        foregroundColor: _ink,
        surfaceTintColor: Colors.transparent,
        systemOverlayStyle: SystemUiOverlayStyle.dark,
        title: Text(tr('갤러리'), style: const TextStyle(color: _ink)),
      ),
      body: Stack(
        children: [
          // The spread's fold down the middle.
          const Positioned.fill(child: IgnorePointer(child: _Fold())),
          ListView(
            padding: EdgeInsets.fromLTRB(20, 4, 20, 32 + bottom),
            children: [
              // Running head, like a magazine page.
              Row(
                children: [
                  Text('Vinylo · LP route', style: _mono(11.5)),
                  const Spacer(),
                  Text(tr('LP {0}장', [songs.length]), style: _mono(11.5)),
                ],
              ),
              const SizedBox(height: 14),
              SizedBox(
                width: 230,
                child: Text(
                  keepWords(songs.isEmpty ? tr('퀴즈로 곡을 정복하면 여기에 모여요') : tr('퀴즈로 정복한 노래가 정복한 순서대로 이어져요.')),
                  style: const TextStyle(fontSize: 14, height: 1.5, color: _inkSoft),
                ),
              ),
              const SizedBox(height: 18),
              _Route(songs: songs),
              if (songs.isEmpty) ...[
                const SizedBox(height: 8),
                Center(
                  child: FilledButton(
                    style: FilledButton.styleFrom(backgroundColor: _ink, foregroundColor: _paper, minimumSize: const Size(180, 48)),
                    onPressed: () => model.selectTab(AppTab.quiz),
                    child: Text(tr('퀴즈 하러 가기'), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

TextStyle _mono(double size, {Color color = _inkSoft, FontWeight weight = FontWeight.w500}) => TextStyle(
  fontSize: size,
  color: color,
  fontWeight: weight,
  letterSpacing: 0.2,
  fontFeatures: const [FontFeature.tabularFigures()],
);

/// A soft shadow down the centre, where the two pages meet.
class _Fold extends StatelessWidget {
  const _Fold();
  @override
  Widget build(BuildContext context) => Center(
    child: Container(
      width: 18,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [_paper.withValues(alpha: 0), Colors.black.withValues(alpha: 0.022), _paper.withValues(alpha: 0)],
        ),
      ),
    ),
  );
}

/// One stop on the route: where its cover sits and how big it is.
class _Stop {
  final double x, y, size;
  final bool left; // on the left half (its caption goes right)
  _Stop(this.x, this.y, this.size, this.left);
  Offset get center => Offset(x + size / 2, y + size / 2);
}

class _Route extends StatelessWidget {
  final List<(Song, DateTime)> songs;
  const _Route({required this.songs});

  /// Empty frames after the last LP.
  static const _next = 3;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) {
        final w = c.maxWidth;
        final n = songs.length + _next;
        // Fixed per position (not random per build): sizes and offsets from a seeded generator.
        final stops = <_Stop>[];
        var y = 8.0;
        for (var i = 0; i < n; i++) {
          final r = Random(i * 7919 + 17);
          final empty = i >= songs.length;
          final size = empty ? 82.0 : 94.0 + r.nextInt(30);
          final left = i.isEven;
          final room = w / 2 - size;
          final x = left ? r.nextDouble() * max(0, room + 24) : w / 2 - 24 + r.nextDouble() * max(0, room + 24);
          stops.add(_Stop(x.clamp(0, w - size), y, size, left));
          y += size * 0.62 + 26 + r.nextInt(34);
        }
        final height = stops.last.y + stops.last.size + 28;
        return SizedBox(
          height: height,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(child: CustomPaint(painter: _RoutePainter(stops, songs.length, w))),
              for (final (i, s) in stops.indexed)
                if (i < songs.length) ..._stop(context, i, s, songs[i].$1, songs[i].$2, w) else _empty(i, s),
            ],
          ),
        );
      },
    );
  }

  List<Widget> _stop(BuildContext context, int i, _Stop s, Song song, DateTime conqueredAt, double w) {
    final model = context.model;
    final at = conqueredAt.toLocal();
    final captionW = s.left ? w - (s.x + s.size + 14) : s.x - 14;
    return [
      Positioned(
        left: s.x,
        top: s.y,
        width: s.size,
        height: s.size,
        child: Semantics(
          button: true,
          label: tr('{0}번째 LP, {1} · {2}', [i + 1, song.title, song.artist]),
          excludeSemantics: true,
          child: GestureDetector(
            onTap: () {
              model.selectTab(AppTab.library);
              model.push(PlayerRoute(song.id));
            },
            child: DecoratedBox(
              decoration: BoxDecoration(
                boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.16), blurRadius: 10, offset: const Offset(0, 4))],
              ),
              child: song.coverPath != null ? CoverArt(path: song.coverPath, radius: 2) : GeneratedCover(seed: song.id, radius: 2),
            ),
          ),
        ),
      ),
      // The number, pinned to the cover's lower-left corner.
      Positioned(left: s.x - 9, top: s.y + s.size - 13, child: _Badge(i + 1)),
      if (captionW > 70)
        Positioned(
          left: s.left ? s.x + s.size + 14 : null,
          right: s.left ? null : w - s.x + 14,
          top: s.y + s.size * 0.28,
          width: min(captionW, 150),
          child: ExcludeSemantics(
            child: Column(
              crossAxisAlignment: s.left ? CrossAxisAlignment.start : CrossAxisAlignment.end,
              children: [
                Text('${at.month}.${at.day.toString().padLeft(2, '0')}', style: _mono(11)),
                const SizedBox(height: 3),
                Text(
                  song.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: s.left ? TextAlign.left : TextAlign.right,
                  style: const TextStyle(fontSize: 13, height: 1.3, fontWeight: FontWeight.w700, color: _ink),
                ),
                Text(
                  song.artist,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: s.left ? TextAlign.left : TextAlign.right,
                  style: const TextStyle(fontSize: 12, height: 1.3, color: _inkSoft),
                ),
              ],
            ),
          ),
        ),
    ];
  }

  Widget _empty(int i, _Stop s) => Positioned(
    left: s.x,
    top: s.y,
    width: s.size,
    height: s.size + 14,
    child: ExcludeSemantics(
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          SizedBox(width: s.size, height: s.size, child: CustomPaint(painter: _DashedBox())),
          if (i == songs.length)
            Positioned.fill(
              bottom: 14,
              child: Center(child: Text(tr('다음 LP'), style: _mono(11.5))),
            ),
          Positioned(left: -9, top: s.size - 13, child: _Badge(i + 1, faint: true)),
        ],
      ),
    ),
  );
}

class _Badge extends StatelessWidget {
  final int n;
  final bool faint;
  const _Badge(this.n, {this.faint = false});

  @override
  Widget build(BuildContext context) => Container(
    width: 22,
    height: 22,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: faint ? _paper : _ink,
      border: faint ? Border.all(color: _dash, width: 1.2) : Border.all(color: _paper, width: 1.5),
    ),
    child: Text(
      '$n',
      style: TextStyle(fontSize: 10.5, height: 1, fontWeight: FontWeight.w800, color: faint ? _inkSoft : Colors.white),
    ),
  );
}

/// The line through the stops: wobbly like a pen, solid through the LPs, dashed into the empty ones.
class _RoutePainter extends CustomPainter {
  final List<_Stop> stops;
  final int filled;
  final double width;
  _RoutePainter(this.stops, this.filled, this.width);

  @override
  void paint(Canvas canvas, Size size) {
    final solid = Paint()
      ..color = _ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final faint = Paint()
      ..color = _dash
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.3
      ..strokeCap = StrokeCap.round;

    // In from the top-left edge, through every stop, out to the right edge.
    final points = [const Offset(-20, -6), for (final s in stops) s.center, Offset(width + 20, stops.last.center.dy + 40)];
    for (var i = 0; i < points.length - 1; i++) {
      final a = points[i], b = points[i + 1];
      final r = Random(i * 31 + 5);
      final d = b - a;
      final normal = Offset(-d.dy, d.dx) / max(d.distance, 1);
      // Two control points pushed off the straight line, so each leg bends a little.
      final c1 = a + d * 0.33 + normal * (r.nextDouble() * 36 - 18);
      final c2 = a + d * 0.66 + normal * (r.nextDouble() * 36 - 18);
      final path = Path()
        ..moveTo(a.dx, a.dy)
        ..cubicTo(c1.dx, c1.dy, c2.dx, c2.dy, b.dx, b.dy);
      // Legs up to the last LP are solid; the rest is dashed.
      if (i < filled) {
        canvas.drawPath(path, solid);
      } else {
        _dashed(canvas, path, faint);
      }
    }
  }

  void _dashed(Canvas canvas, Path path, Paint paint) {
    for (final m in path.computeMetrics()) {
      for (var d = 0.0; d < m.length; d += 9) {
        canvas.drawPath(m.extractPath(d, min(d + 5, m.length)), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_RoutePainter old) => old.filled != filled || old.width != width || old.stops.length != stops.length;
}

/// A dashed frame where a future LP goes.
class _DashedBox extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = _dash
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    canvas.drawRect(Offset.zero & size, Paint()..color = _paper);
    final path = Path()..addRect(Offset.zero & size);
    for (final m in path.computeMetrics()) {
      for (var d = 0.0; d < m.length; d += 8) {
        canvas.drawPath(m.extractPath(d, min(d + 4, m.length)), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_DashedBox old) => false;
}
