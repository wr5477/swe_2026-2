import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

import '../app/i18n.dart';
import '../app/theme.dart';

/// While the AI writes a line's explanation (QA #50): a record turning in place under a tonearm
/// that lowers and lifts, and a phrase below that steps through the work. No slides; with reduced
/// motion only the phrases change.
class ExplainLoader extends StatefulWidget {
  const ExplainLoader({super.key});

  /// One turn of the record, one lowering and lifting of the arm, one phrase.
  static const spin = Duration(milliseconds: 2400);
  static const arm = Duration(milliseconds: 4500);
  static const step = Duration(milliseconds: 1500);

  /// After this long the phrase asks the user to wait a little more.
  static const patience = Duration(seconds: 8);

  static const phrases = ['단어 뜻 찾는 중', '문법 짚는 중', '뉘앙스 다듬는 중'];
  static const waitPhrase = '거의 다 됐어요';

  @override
  State<ExplainLoader> createState() => _ExplainLoaderState();
}

class _ExplainLoaderState extends State<ExplainLoader> with TickerProviderStateMixin {
  late final _spin = AnimationController(vsync: this, duration: ExplainLoader.spin);
  late final _arm = AnimationController(vsync: this, duration: ExplainLoader.arm);

  /// The arm's angle in degrees over one period: lowers onto the record, rests, lifts, rests off.
  late final Animation<double> _armAngle = TweenSequence<double>([
    TweenSequenceItem(tween: Tween(begin: -22.0, end: 0.0).chain(CurveTween(curve: Curves.easeInOut)), weight: 30),
    TweenSequenceItem(tween: ConstantTween(0.0), weight: 35),
    TweenSequenceItem(tween: Tween(begin: 0.0, end: -22.0).chain(CurveTween(curve: Curves.easeInOut)), weight: 25),
    TweenSequenceItem(tween: ConstantTween(-22.0), weight: 10),
  ]).animate(_arm);

  late final Timer _ticker;
  final _clock = Stopwatch()..start();
  int _step = 0;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(ExplainLoader.step, (_) => setState(() => _step++));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.of(context).disableAnimations) {
      _spin.stop();
      _arm.stop();
    } else {
      if (!_spin.isAnimating) _spin.repeat();
      if (!_arm.isAnimating) _arm.repeat();
    }
  }

  @override
  void dispose() {
    _ticker.cancel();
    _spin.dispose();
    _arm.dispose();
    super.dispose();
  }

  String get _phrase => _clock.elapsed >= ExplainLoader.patience
      ? ExplainLoader.waitPhrase
      : ExplainLoader.phrases[_step % ExplainLoader.phrases.length];

  @override
  Widget build(BuildContext context) {
    final t = context.theme;
    final phrase = tr(_phrase);
    return Semantics(
      label: tr('해설을 불러오는 중'),
      liveRegion: true,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        ExcludeSemantics(
          child: CustomPaint(
            size: const Size(96, 72),
            painter: _TurntablePainter(spin: _spin, armAngle: _armAngle, theme: t),
          ),
        ),
        const SizedBox(height: 16),
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 300),
          child: Text(phrase, key: ValueKey(phrase), style: TextStyle(fontSize: 14, letterSpacing: -0.21, color: t.textSecondary)),
        ),
      ]),
    );
  }
}

/// A 64 px record (rings, label, a mark that shows the turning) and a tonearm pivoting at its
/// upper right: at 0° the stylus rests on the grooves, at -22° it is lifted off.
class _TurntablePainter extends CustomPainter {
  final Animation<double> spin, armAngle;
  final AppTheme theme;
  _TurntablePainter({required this.spin, required this.armAngle, required this.theme}) : super(repaint: Listenable.merge([spin, armAngle]));

  static const _r = 32.0;

  @override
  void paint(Canvas canvas, Size size) {
    final t = theme;
    final c = Offset(size.width / 2, size.height / 2 + 2);

    // The record, turned.
    canvas.save();
    canvas.translate(c.dx, c.dy);
    canvas.rotate(spin.value * 2 * pi);
    canvas.drawCircle(Offset.zero, _r, Paint()..color = t.surfaceRaised);
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = t.stroke;
    for (final f in [0.92, 0.78, 0.64, 0.5]) {
      canvas.drawCircle(Offset.zero, _r * f, ring);
    }
    canvas.drawCircle(Offset.zero, _r * 0.3, Paint()..color = t.stroke);
    canvas.drawCircle(Offset.zero, _r * 0.08, Paint()..color = t.textSecondary);
    // The mark: a short light stroke across the grooves at the upper left.
    final a = -3 * pi / 4;
    canvas.drawLine(
      Offset(cos(a), sin(a)) * (_r * 0.6),
      Offset(cos(a), sin(a)) * (_r * 0.82),
      Paint()
        ..strokeWidth = 2.4
        ..strokeCap = StrokeCap.round
        ..color = t.textTertiary,
    );
    canvas.restore();

    // The tonearm around its pivot.
    final pivot = c + const Offset(_r * 1.12, -_r * 0.92);
    final arm = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = t.textSecondary;
    canvas.save();
    canvas.translate(pivot.dx, pivot.dy);
    canvas.rotate(armAngle.value * pi / 180);
    canvas.drawPath(
      Path()
        ..moveTo(0, 0)
        ..lineTo(-_r * 0.06, _r * 1.08)
        ..lineTo(-_r * 0.42, _r * 1.38),
      arm,
    );
    canvas.restore();
    canvas.drawCircle(pivot, 4.5, Paint()..color = t.textSecondary);
  }

  @override
  bool shouldRepaint(_TurntablePainter old) => old.theme != theme;
}
