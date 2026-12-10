import 'package:flutter/material.dart' hide Route;

import '../app/app_model.dart';
import '../app/i18n.dart';
import '../app/screen_tracker.dart';
import '../app/theme.dart';
import 'calendar.dart';
import 'coin_sheet.dart';

// The study streak (QA #108): the flame on the home's top bar, and its page (after Duolingo's):
// the flame and the days, today's state, the goal and the calendar. The goal is chosen in
// onboarding and cannot be changed here.

/// The streak's text and bar color, from the flame (design F4, saturation -10%: outer #BC3222,
/// a little lighter here to read on dark backgrounds). The flame itself is never tinted.
const streakOrange = Color(0xFFCC4A30);

/// The streak flame (assets/icons/streak_flame.png, 2x and 3x picked by Flutter). [active] false
/// (no study today yet, or no streak): grey and faint. Sizes: chip 20, titles 24 to 28, big 64+.
class StreakFlameIcon extends StatelessWidget {
  final double size;
  final bool active;
  const StreakFlameIcon({super.key, this.size = 20, this.active = true});

  @override
  Widget build(BuildContext context) {
    // contain: Image's default (scaleDown) never draws past the asset's 64 logical px.
    final img = Image.asset(
      'assets/icons/streak_flame.png',
      width: size,
      height: size,
      fit: BoxFit.contain,
      filterQuality: FilterQuality.medium,
      excludeFromSemantics: true,
    );
    if (active) return img;
    // Grey, squeezed toward mid-grey so the dark outer flame still shows on a dark background
    // (plain greyscale left only the inner flame visible).
    return Opacity(
      opacity: 0.55,
      child: ColorFiltered(
        colorFilter: const ColorFilter.matrix([
          0.1063, 0.3576, 0.0361, 0, 100, //
          0.1063, 0.3576, 0.0361, 0, 100,
          0.1063, 0.3576, 0.0361, 0, 100,
          0, 0, 0, 1, 0,
        ]),
        child: img,
      ),
    );
  }
}

/// The home's top bar: the flame and the streak's days. Grey until today counts. Opens the page.
class StreakChip extends StatelessWidget {
  const StreakChip({super.key});

  @override
  Widget build(BuildContext context) {
    final model = context.model;
    final t = context.theme;
    final days = model.streak;
    final today = model.studiedToday;
    return Semantics(
      button: true,
      label: tr('연속 학습 {0}일', [days]),
      excludeSemantics: true,
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: () => openStreak(context),
        child: Container(
          height: 34,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              StreakFlameIcon(size: 22, active: today),
              const SizedBox(width: 4),
              Text(
                '$days',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: today ? streakOrange : t.textTertiary),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

void openStreak(BuildContext context) => Navigator.of(
  context,
  rootNavigator: true,
).push(MaterialPageRoute(fullscreenDialog: true, settings: ScreenTracker.named('streak'), builder: (_) => const StreakView()));

class StreakView extends StatelessWidget {
  const StreakView({super.key});

  @override
  Widget build(BuildContext context) {
    final model = context.model;
    final t = context.theme;
    final days = model.streak;
    final today = model.studiedToday;
    return Scaffold(
      backgroundColor: t.background,
      appBar: AppBar(
        backgroundColor: t.background,
        surfaceTintColor: Colors.transparent,
        centerTitle: true,
        leading: IconButton(
          tooltip: tr('닫기'),
          icon: Icon(Icons.close_rounded, color: t.textPrimary),
          onPressed: () => Navigator.pop(context),
        ),
        title: Text(
          tr('연속 학습'),
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: t.textPrimary),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
        children: [
          // The flame and the days, big.
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '$days',
                      style: TextStyle(fontSize: 88, height: 1, fontWeight: FontWeight.w900, color: days > 0 ? streakOrange : t.textTertiary),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      tr('일 연속 학습!'),
                      style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: days > 0 ? streakOrange : t.textTertiary),
                    ),
                  ],
                ),
              ),
              // The flame on a soft oval shadow (after Duolingo's): warm when today counts.
              SizedBox(
                width: 140,
                height: 152,
                child: Stack(
                  alignment: Alignment.bottomCenter,
                  children: [
                    Positioned(
                      bottom: 0,
                      child: Container(
                        width: 96,
                        height: 28,
                        decoration: BoxDecoration(
                          color: today ? const Color(0xFFF2C14E).withValues(alpha: 0.28) : t.textTertiary.withValues(alpha: 0.18),
                          borderRadius: const BorderRadius.all(Radius.elliptical(48, 14)),
                        ),
                      ),
                    ),
                    Positioned(top: 0, child: StreakFlameIcon(size: 140, active: today)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),
          _TodayCard(days: days, today: today),
          const SizedBox(height: 28),
          _heading(t, tr('연속 학습 목표')),
          const SizedBox(height: 10),
          const _GoalCard(),
          const SizedBox(height: 28),
          _heading(t, tr('학습한 날')),
          const SizedBox(height: 10),
          CollectionCalendar(studyDays: model.studyDays),
        ],
      ),
    );
  }

  static Widget _heading(AppTheme t, String s) => Text(
    s,
    style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: t.textPrimary),
  );
}

/// Today: done, or what one more quiz level does.
class _TodayCard extends StatelessWidget {
  final int days;
  final bool today;
  const _TodayCard({required this.days, required this.today});

  @override
  Widget build(BuildContext context) {
    final t = context.theme;
    final model = context.model;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: t.stroke, width: 2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(today ? Icons.wb_sunny_rounded : Icons.nights_stay_rounded, size: 34, color: today ? const Color(0xFFF2C14E) : t.textTertiary),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  today
                      ? tr('오늘도 연속 학습을 이어갔어요!')
                      : days > 0
                      ? tr('오늘 퀴즈 한 단계를 통과하면 {0}일이 돼요.', [days + 1])
                      : tr('퀴즈 한 단계를 통과하면 연속 학습이 시작돼요.'),
                  style: TextStyle(fontSize: 16, height: 1.4, color: t.textPrimary),
                ),
              ),
            ],
          ),
          if (!today) ...[
            const SizedBox(height: 14),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: streakOrange, foregroundColor: Colors.white, minimumSize: const Size.fromHeight(48)),
              onPressed: () {
                Navigator.pop(context);
                model.selectTab(AppTab.quiz);
              },
              child: Text(tr('퀴즈 하러 가기'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
            ),
          ],
        ],
      ),
    );
  }
}

/// The goal chosen in onboarding: how far the streak is, read only. Without one (set up before
/// the goal existed) it can be chosen once, here.
class _GoalCard extends StatelessWidget {
  const _GoalCard();

  @override
  Widget build(BuildContext context) {
    final model = context.model;
    final t = context.theme;
    final w = model.wallet;
    final goal = w.streakGoal;
    final days = model.streak;
    final next = w.nextReward;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: t.stroke, width: 2),
      ),
      child: goal == null
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  tr('며칠 연속으로 공부해 볼까요?'),
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: t.textPrimary),
                ),
                const SizedBox(height: 4),
                Text(tr('한 번 정하면 바꿀 수 없어요.'), style: TextStyle(fontSize: 13, color: t.textSecondary)),
                const SizedBox(height: 12),
                const StreakGoalPicker(),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    StreakFlameIcon(size: 28, active: days > 0),
                    const SizedBox(width: 10),
                    Expanded(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: LinearProgressIndicator(
                          value: (days / goal).clamp(0, 1).toDouble(),
                          minHeight: 14,
                          color: streakOrange,
                          backgroundColor: t.surfaceRaised,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(color: streakOrange.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)),
                      child: Text(
                        tr('{0}일', [goal]),
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: streakOrange),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  tr('목표 {0}일 중 {1}일째', [goal, days]),
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: t.textPrimary),
                ),
                if (next != null) ...[
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      const LpCoin(size: 18),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(tr('{0}일 연속이면 LP {1}개', [next.$1, next.$2]), style: TextStyle(fontSize: 13, color: t.textSecondary)),
                      ),
                    ],
                  ),
                ],
              ],
            ),
    );
  }
}
