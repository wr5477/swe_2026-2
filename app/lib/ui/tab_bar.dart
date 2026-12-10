import 'dart:math';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

import '../app/app_model.dart';
import '../app/i18n.dart';
import '../app/theme.dart';
import 'mini_player.dart';

// The floating tab bar (QA #78, after Apple Music): a frosted, see-through pill off the screen's
// edges with the mini player floating above it as its own pill. The selected tab sits on a soft
// "jelly" pill that springs to the tab tapped, stretching as it moves. Quiz, in the middle, is the
// app icon: a little bigger and the only filled one.

/// Frosted glass: the screen behind shows through blurred, with a thin light rim and a soft shadow.
class Glass extends StatelessWidget {
  final double radius;
  final Widget child;
  const Glass({super.key, required this.radius, required this.child});

  @override
  Widget build(BuildContext context) {
    final t = context.theme;
    final r = BorderRadius.circular(radius);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: r,
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: t.isDark ? 0.45 : 0.12), blurRadius: 24, offset: const Offset(0, 8))],
      ),
      child: ClipRRect(
        borderRadius: r,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: r,
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: t.isDark
                    ? [const Color(0xFF3A3D45).withValues(alpha: 0.40), const Color(0xFF1D2025).withValues(alpha: 0.32)]
                    : [Colors.white.withValues(alpha: 0.50), Colors.white.withValues(alpha: 0.34)],
              ),
              border: Border.all(color: Colors.white.withValues(alpha: t.isDark ? 0.14 : 0.9), width: 1),
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// The bar and, above it, the mini player. Sits in a Scaffold's bottomNavigationBar with
/// extendBody on, so the screens scroll behind it (their lists pad by MediaQuery's bottom padding).
class FloatingTabBar extends StatelessWidget {
  final bool showMini;

  /// Called when another tab is chosen (the screens cross-fade).
  final VoidCallback? onTabChanged;
  const FloatingTabBar({super.key, required this.showMini, this.onTabChanged});

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (showMini) ...[const Glass(radius: 28, child: MiniPlayer()), const SizedBox(height: 8)],
            Glass(radius: 34, child: _Tabs(onTabChanged: onTabChanged)),
          ],
        ),
      ),
    );
  }
}

class _Tabs extends StatefulWidget {
  final VoidCallback? onTabChanged;
  const _Tabs({this.onTabChanged});
  @override
  State<_Tabs> createState() => _TabsState();
}

class _TabsState extends State<_Tabs> with SingleTickerProviderStateMixin {
  static const _height = 64.0;
  static const _spring = SpringDescription(mass: 1, stiffness: 300, damping: 19);

  // The pill's position, in tabs (0 to 4). Driven by a spring, so it overshoots a little.
  late final AnimationController _pos = AnimationController.unbounded(vsync: this);
  int? _target;

  @override
  void dispose() {
    _pos.dispose();
    super.dispose();
  }

  void _moveTo(int index) {
    if (_target == index) return;
    _target = index;
    _pos.animateWith(SpringSimulation(_spring, _pos.value, index.toDouble(), _pos.velocity));
  }

  @override
  Widget build(BuildContext context) {
    final model = context.model;
    final t = context.theme;
    final selected = model.selectedTab;
    // Follows the model too, so a tab chosen elsewhere (a button, a deep link) moves the pill.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _moveTo(selected.index);
    });
    if (_target == null) {
      _target = selected.index;
      _pos.value = selected.index.toDouble();
    }

    void choose(AppTab tab) {
      final on = model.selectedTab == tab;
      // Tapping Home again returns the library to its root.
      if (on && tab == AppTab.library) model.setPath([]);
      if (!on) {
        HapticFeedback.selectionClick();
        widget.onTabChanged?.call();
      }
      model.selectTab(tab);
      _moveTo(tab.index);
    }

    final n = AppTab.values.length;
    return SizedBox(
      height: _height,
      child: LayoutBuilder(
        builder: (context, c) {
          final slot = c.maxWidth / n;
          return Stack(
            children: [
              // The jelly pill: stretches with its speed, springs into place.
              AnimatedBuilder(
                animation: _pos,
                builder: (context, _) {
                  final speed = _pos.velocity.abs();
                  final stretch = min(speed * 0.05, 0.45);
                  final w = (slot - 6) * (1 + stretch);
                  final h = (_height - 10) * (1 - stretch * 0.25);
                  final cx = (_pos.value + 0.5) * slot;
                  return Positioned(
                    left: cx - w / 2,
                    top: (_height - h) / 2,
                    width: w,
                    height: h,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(h / 2),
                        color: t.isDark ? Colors.white.withValues(alpha: 0.13) : Colors.black.withValues(alpha: 0.065),
                      ),
                    ),
                  );
                },
              ),
              Row(
                children: [
                  _TabButton(
                    label: tr('라이브러리'),
                    caption: tr('홈'),
                    on: selected == AppTab.library,
                    onTap: () => choose(AppTab.library),
                    icon: (on, color) => Icon(on ? Icons.home_rounded : Icons.home_outlined, size: 25, color: color),
                  ),
                  _TabButton(
                    label: tr('문장 저장함'),
                    caption: tr('저장'),
                    on: selected == AppTab.phrases,
                    onTap: () => choose(AppTab.phrases),
                    icon: (on, color) => Icon(on ? Icons.star_rounded : Icons.star_outline_rounded, size: 26, color: color),
                  ),
                  _TabButton(
                    label: tr('퀴즈'),
                    caption: tr('퀴즈'),
                    on: selected == AppTab.quiz,
                    onTap: () => choose(AppTab.quiz),
                    // 디자인 실험 → 퀴즈 아이콘: the app icon, or an LP mark in the bar's ink.
                    icon: (on, color) => model.settings.quizLpIcon ? LpTabIcon(size: 30, color: t.textPrimary) : const QuizTabIcon(size: 36),
                  ),
                  _TabButton(
                    label: tr('갤러리'),
                    caption: tr('갤러리'),
                    on: selected == AppTab.gallery,
                    onTap: () => choose(AppTab.gallery),
                    icon: (on, color) => GalleryIcon(size: 25, color: color, bold: on),
                  ),
                  _TabButton(
                    label: tr('마이페이지'),
                    caption: tr('마이'),
                    on: selected == AppTab.my,
                    onTap: () => choose(AppTab.my),
                    icon: (on, color) => Icon(on ? Icons.person_rounded : Icons.person_outline_rounded, size: 26, color: color),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

/// One tab: icon over a short caption. Shrinks a little while pressed (no splash).
class _TabButton extends StatefulWidget {
  final String label;
  final String caption;
  final bool on;
  final VoidCallback onTap;
  final Widget Function(bool on, Color color) icon;
  const _TabButton({required this.label, required this.caption, required this.on, required this.onTap, required this.icon});

  @override
  State<_TabButton> createState() => _TabButtonState();
}

class _TabButtonState extends State<_TabButton> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final t = context.theme;
    final color = widget.on ? t.textPrimary : t.textSecondary;
    return Expanded(
      child: Semantics(
        label: widget.label,
        selected: widget.on,
        button: true,
        excludeSemantics: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (_) => setState(() => _down = true),
          onTapUp: (_) => setState(() => _down = false),
          onTapCancel: () => setState(() => _down = false),
          onTap: widget.onTap,
          child: AnimatedScale(
            scale: _down ? 0.86 : 1,
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOutBack,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                SizedBox(height: 36, child: Center(child: widget.icon(widget.on, color))),
                const SizedBox(height: 1),
                Text(
                  widget.caption,
                  maxLines: 1,
                  overflow: TextOverflow.fade,
                  softWrap: false,
                  style: TextStyle(
                    fontSize: 10.5,
                    height: 1.2,
                    fontWeight: widget.on ? FontWeight.w700 : FontWeight.w500,
                    letterSpacing: -0.1,
                    color: color,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The quiz tab as a plain LP (QA #78 trial, after Apple Music's solid glyphs): a filled disc in
/// [color] (black on white, white on dark) with a label ring and spindle hole cut out.
class LpTabIcon extends StatelessWidget {
  final double size;
  final Color color;
  const LpTabIcon({super.key, this.size = 30, required this.color});

  @override
  Widget build(BuildContext context) => CustomPaint(size: Size.square(size), painter: _LpPainter(color));
}

class _LpPainter extends CustomPainter {
  final Color color;
  _LpPainter(this.color);

  @override
  void paint(Canvas canvas, Size s) {
    final c = s.center(Offset.zero);
    final r = s.width / 2;
    // Draw in a layer so the ring and hole can be punched out (see-through to the glass).
    canvas.saveLayer(Offset.zero & s, Paint());
    canvas.drawCircle(c, r, Paint()..color = color);
    final cut = Paint()..blendMode = BlendMode.clear;
    canvas.drawCircle(
      c,
      r * 0.40,
      Paint()
        ..blendMode = BlendMode.clear
        ..style = PaintingStyle.stroke
        ..strokeWidth = r * 0.09,
    );
    canvas.drawCircle(c, r * 0.13, cut);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_LpPainter old) => old.color != color;
}

/// The quiz tab: the app icon's record, round and filled (draft, QA #78).
class QuizTabIcon extends StatelessWidget {
  final double size;
  const QuizTabIcon({super.key, this.size = 36});

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.25), blurRadius: 6, offset: const Offset(0, 2))],
    ),
    child: ClipOval(
      // The icon's record fills about 70% of its square; zoom so the record fills the circle.
      child: Transform.scale(
        scale: 1.42,
        child: Image.asset('assets/brand/app_icon.png', width: size, height: size, fit: BoxFit.cover, filterQuality: FilterQuality.medium),
      ),
    ),
  );
}

/// The gallery tab: a frame of four panels split by wavy lines (like sleeves on a shelf).
class GalleryIcon extends StatelessWidget {
  final double size;
  final Color color;
  final bool bold;
  const GalleryIcon({super.key, this.size = 24, required this.color, this.bold = false});

  @override
  Widget build(BuildContext context) => CustomPaint(size: Size.square(size), painter: _GalleryPainter(color, bold));
}

class _GalleryPainter extends CustomPainter {
  final Color color;
  final bool bold;
  _GalleryPainter(this.color, this.bold);

  @override
  void paint(Canvas canvas, Size s) {
    final u = s.width / 24;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = (bold ? 2.1 : 1.6) * u
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
    final frame = RRect.fromLTRBR(2 * u, 5.5 * u, 22 * u, 18.5 * u, Radius.circular(1.6 * u));
    canvas.drawRRect(frame, stroke);
    // Three dividers: straight down, a bulge to the right, straight down again.
    for (final x in [7.0, 12.0, 17.0]) {
      final p = Path()
        ..moveTo(x * u, 5.5 * u)
        ..lineTo(x * u, 9.4 * u)
        ..cubicTo((x + 1.8) * u, 10.4 * u, (x + 1.8) * u, 13.6 * u, x * u, 14.6 * u)
        ..lineTo(x * u, 18.5 * u);
      canvas.drawPath(p, stroke);
    }
  }

  @override
  bool shouldRepaint(_GalleryPainter old) => old.color != color || old.bold != bold;
}
