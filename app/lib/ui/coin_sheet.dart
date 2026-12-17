import 'dart:math';

import 'package:flutter/material.dart' hide Route;
import 'package:flutter_svg/flutter_svg.dart';

import '../app/app_model.dart';
import '../app/i18n.dart';
import '../app/theme.dart';
import '../core/models.dart';
import '../core/wallet.dart';
import 'components.dart';
import 'streak.dart';

// LP coins (QA #108). The coin is a mini LP (design M4, assets/icons/lp_coin.svg); the sheet to get
// more follows Duolingo's big, chunky cards.

/// Top-ups (Premium, LP pack, ad) and coupons. Off on iOS: nothing is on sale there yet, so the cards
/// would be an unfinished feature (App Store 2.1) and coupons a way around in-app purchase (3.1.1).
/// Turn on when StoreKit purchases ship. LP still come from conquering songs and study streaks.
bool get showsTopUp => !isIOS;

/// "+ 노래 추가": the song search when an LP is left, else the sheet with ways to get one.
void startAddSong(BuildContext context) {
  final model = context.readModel;
  if (model.wallet.canAddSong) {
    model.openAdd();
  } else {
    showCoinSheet(context);
  }
}

/// The LP coin: a mini black record with a cream label. Drawn in its own colors on any background
/// (a light rim keeps it visible on dark ones). Sizes: top bar 22, in a button 16, sheets 96.
/// [halo]: a soft light glow around it in dark mode, for big coins on dark cards and sheets.
class LpCoin extends StatelessWidget {
  final double size;
  final bool faded;
  final bool halo;
  const LpCoin({super.key, this.size = 24, this.faded = false, this.halo = false});

  @override
  Widget build(BuildContext context) {
    Widget coin = Opacity(
      opacity: faded ? 0.35 : 1,
      child: SvgPicture.asset('assets/icons/lp_coin.svg', width: size, height: size, excludeFromSemantics: true),
    );
    if (halo && context.theme.isDark) {
      coin = DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          boxShadow: [
            BoxShadow(
              color: Colors.white.withValues(alpha: faded ? 0.10 : 0.16),
              blurRadius: size * 0.18,
            ),
          ],
        ),
        child: coin,
      );
    }
    return coin;
  }
}

/// Premium: the LP with ∞ where the label is.
class PremiumCoin extends StatelessWidget {
  final double size;
  final bool halo;
  const PremiumCoin({super.key, this.size = 56, this.halo = false});

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: Stack(
      alignment: Alignment.center,
      children: [
        LpCoin(size: size, halo: halo),
        Container(
          width: size * 0.46,
          height: size * 0.46,
          decoration: const BoxDecoration(color: Color(0xFFF2C14E), shape: BoxShape.circle),
        ),
        Icon(Icons.all_inclusive_rounded, size: size * 0.34, color: const Color(0xFF1A1405)),
      ],
    ),
  );
}

/// An LP not held: a dashed circle where the coin would be.
class _EmptySlot extends StatelessWidget {
  final double size;
  const _EmptySlot({required this.size});

  @override
  Widget build(BuildContext context) => CustomPaint(size: Size.square(size), painter: _DashedCircle(context.theme.textTertiary.withValues(alpha: 0.7)));
}

class _DashedCircle extends CustomPainter {
  final Color color;
  _DashedCircle(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5 * s
      ..color = color;
    const r = 10.0, dash = 3.0, gap = 2.5;
    final n = (2 * pi * r / (dash + gap)).floor();
    final step = 2 * pi / n;
    final sweep = step * dash / (dash + gap);
    final rect = Rect.fromCircle(center: Offset(12 * s, 12 * s), radius: r * s);
    for (var i = 0; i < n; i++) {
      canvas.drawArc(rect, -pi / 2 + i * step, sweep, false, paint);
    }
  }

  @override
  bool shouldRepaint(_DashedCircle old) => old.color != color;
}

/// The home's top bar: the LP held, one coin per slot up to the cap (canvas "홈 · 라이브러리").
/// Opens the sheet to get more.
class CoinChip extends StatelessWidget {
  const CoinChip({super.key});

  @override
  Widget build(BuildContext context) {
    final model = context.model;
    final t = context.theme;
    final w = model.wallet;
    const coin = 22.0;
    // Past the cap (a coupon) or unlimited, one coin and the count.
    final count = w.unlimited
        ? '∞'
        : w.coins > Wallet.cap
        ? '${w.coins}'
        : null;
    return Semantics(
      button: true,
      label: w.unlimited ? tr('LP 무제한') : tr('LP {0}개', [w.coins]),
      excludeSemantics: true,
      child: Material(
        color: t.surface,
        shape: StadiumBorder(side: BorderSide(color: t.stroke)),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: () => showCoinSheet(context),
          child: Container(
            height: 34,
            padding: EdgeInsets.fromLTRB(6, 0, count == null ? 6 : 10, 0),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (count != null) ...[
                  const LpCoin(size: coin),
                  const SizedBox(width: 5),
                  Text(
                    count,
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: t.textPrimary),
                  ),
                ] else
                  for (var i = 0; i < Wallet.cap; i++) ...[
                    if (i > 0) const SizedBox(width: 4),
                    i < w.coins ? const LpCoin(size: coin) : const _EmptySlot(size: coin),
                  ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> _sheet(BuildContext context, Widget Function(BuildContext) body) => showModalBottomSheet<void>(
  context: context,
  useRootNavigator: true,
  isScrollControlled: true,
  useSafeArea: true,
  backgroundColor: context.theme.background,
  shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
  builder: (c) => SingleChildScrollView(
    padding: const EdgeInsets.fromLTRB(20, 10, 20, 24),
    child: SafeArea(top: false, child: body(c)),
  ),
);

Widget _grabber(AppTheme t) => Center(
  child: Container(
    width: 40,
    height: 5,
    decoration: BoxDecoration(color: t.stroke, borderRadius: BorderRadius.circular(3)),
  ),
);

/// Ways to get LP (the coin chip, or a song added with none left): Premium, a pack of 3, an ad,
/// as big cards (Duolingo's look) that open straight away. They look ready but are a fake door
/// test until payments open. With no LP left the sheet says so and also points to the quiz tab,
/// where conquering a song gives one back (canvas: LP 부족 시트). On iOS ([showsTopUp] off) it only
/// shows the free ways.
Future<void> showCoinSheet(BuildContext context) {
  final outer = context;
  final model = context.readModel;
  model.track('coin_sheet_open', {'source': model.wallet.canAddSong ? 'coin_chip' : 'out_of_lp'});
  return _sheet(context, (c) => _CoinSheet(outer: outer));
}

class _CoinSheet extends StatelessWidget {
  final BuildContext outer;
  const _CoinSheet({required this.outer});

  @override
  Widget build(BuildContext context) {
    final model = context.model;
    final t = context.theme;
    final out = !model.wallet.canAddSong;
    final source = out ? 'out_of_lp' : 'coin_chip';
    void open(String item) => showFakeDoor(context, item: item, source: source);
    TextStyle label(double size) => TextStyle(fontSize: size, fontWeight: FontWeight.w800, height: 1.25, color: t.textPrimary);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _grabber(t),
        const SizedBox(height: 24),
        Center(
          child: SizedBox(
            width: 96,
            height: 96,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                // Out of LP: an empty dashed slot with the record faint inside it, as in the top bar.
                if (out) ...[
                  const Positioned.fill(child: _EmptySlot(size: 96)),
                  const Center(child: LpCoin(size: 72, faded: true, halo: true)),
                ] else
                  const LpCoin(size: 96, halo: true),
                Positioned(
                  right: -6,
                  bottom: 2,
                  child: Container(
                    constraints: const BoxConstraints(minWidth: 34),
                    height: 34,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: t.isDark ? t.textPrimary : t.surfaceRaised,
                      borderRadius: BorderRadius.circular(17),
                      border: Border.all(color: t.background, width: 3),
                    ),
                    child: Text(
                      model.wallet.unlimited ? '∞' : '${model.wallet.coins}',
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: t.isDark ? t.background : t.textPrimary),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 18),
        Text(
          out
              ? tr('LP가 다 떨어졌어요')
              : showsTopUp
              ? tr('LP 충전')
              : tr('LP 받는 방법'),
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900, color: t.textPrimary),
        ),
        const SizedBox(height: 24),
        if (showsTopUp) ...[
          _Card(
            premium: true,
            onTap: () => open('premium'),
            child: Column(
              children: [
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  color: _gold,
                  child: const Text(
                    'PREMIUM',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900, fontStyle: FontStyle.italic, letterSpacing: 1.5, color: _ink),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 18),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const PremiumCoin(size: 64, halo: true),
                      const SizedBox(width: 16),
                      Text('Premium', style: label(22)),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: _Card(
                    onTap: () => open('coins_3'),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(10, 20, 10, 18),
                      child: Column(
                        children: [
                          SizedBox(
                            width: 76,
                            height: 48,
                            child: Stack(
                              children: [for (var i = 0; i < 3; i++) Positioned(left: i * 14.0, top: 0, child: const LpCoin(size: 48, halo: true))],
                            ),
                          ),
                          const SizedBox(height: 14),
                          Text(tr('LP 3개 충전'), textAlign: TextAlign.center, style: label(16)),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _Card(
                    onTap: () => open('ad'),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(10, 20, 10, 18),
                      child: Column(
                        children: [
                          SizedBox(height: 48, child: Icon(Icons.play_circle_fill_rounded, size: 48, color: t.textPrimary)),
                          const SizedBox(height: 14),
                          Text(tr('광고 보고 LP 1개 받기'), textAlign: TextAlign.center, style: label(16)),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ] else
          const _FreeWays(),
        const SizedBox(height: 20),
        if (out || !showsTopUp)
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              Navigator.of(outer).popUntil((r) => r.isFirst);
              model.selectTab(AppTab.quiz);
            },
            child: Text(
              tr('한 곡 정복하고 LP 받기'),
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: t.textSecondary),
            ),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(
            tr('다음에 할게요'),
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: t.textTertiary),
          ),
        ),
      ],
    );
  }
}

const _gold = Color(0xFFF2C14E);
const _ink = Color(0xFF1A1405);

/// A big card that opens at a tap, with a solid edge below (Duolingo's chunky look). In dark mode
/// it is lighter than the sheet and its edge stands out, so it reads as a button. [premium] is
/// gold-edged.
class _Card extends StatefulWidget {
  final bool premium;
  final VoidCallback onTap;
  final Widget child;
  const _Card({this.premium = false, required this.onTap, required this.child});
  @override
  State<_Card> createState() => _CardState();
}

class _CardState extends State<_Card> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final t = context.theme;
    final edge = widget.premium ? _gold : (t.isDark ? const Color(0xFF4A4F57) : t.stroke);
    final base = t.isDark ? t.surfaceRaised : t.surface;
    final fill = widget.premium ? Color.alphaBlend(_gold.withValues(alpha: t.isDark ? 0.14 : 0.08), base) : base;
    return Semantics(
      button: true,
      child: GestureDetector(
        onTapDown: (_) => setState(() => _down = true),
        onTapCancel: () => setState(() => _down = false),
        onTapUp: (_) => setState(() => _down = false),
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 60),
          width: double.infinity,
          margin: EdgeInsets.only(top: _down ? 4 : 0, bottom: _down ? 0 : 4),
          decoration: BoxDecoration(
            color: fill, // opaque, or the solid edge drawn below would show through
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: edge, width: 2.5),
            boxShadow: [if (!_down) BoxShadow(color: edge, offset: const Offset(0, 4))],
          ),
          clipBehavior: Clip.antiAlias,
          child: widget.child,
        ),
      ),
    );
  }
}

/// Something not on sale yet (fake door test): the sheet shows it as ready; a tap tells the user
/// it is still being made, thanks them, takes feedback ("보내기") and asks whether to tell them
/// when it opens. Feedback and "알려주세요" are each a record; a tap with neither is one too.
/// Notifications are asked for here once more if not allowed (see AppModel.notifyWhenOpen).
Future<void> showFakeDoor(BuildContext context, {required String item, required String source}) async {
  final model = context.readModel;
  final tapId = newUUID();
  model.track('fake_door_tap', {'item': item, 'source': source});
  var sent = false;
  final notify = await showDialog<bool>(
    context: context,
    builder: (_) => _FakeDoorDialog(
      onFeedback: (text) {
        sent = true;
        model.track('fake_door_feedback', {'item': item, 'source': source});
        return model.noteInterest(item, source: source, tapId: tapId, comment: text);
      },
    ),
  );
  if (notify == true) {
    final viaPush = await model.notifyWhenOpen(item, source: source, tapId: tapId);
    model.showBanner(AppBanner(viaPush ? tr('준비되면 알림으로 알려드릴게요.') : tr('준비되면 앱에서 알려드릴게요.')));
  } else if (!sent) {
    await model.noteInterest(item, source: source, tapId: tapId);
  }
}

class _FakeDoorDialog extends StatefulWidget {
  final Future<void> Function(String) onFeedback;
  const _FakeDoorDialog({required this.onFeedback});
  @override
  State<_FakeDoorDialog> createState() => _FakeDoorDialogState();
}

class _FakeDoorDialogState extends State<_FakeDoorDialog> {
  final _text = TextEditingController();
  bool _busy = false, _sent = false;

  @override
  void initState() {
    super.initState();
    _text.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    setState(() => _busy = true);
    await widget.onFeedback(_text.text.trim());
    if (mounted) {
      setState(() {
        _busy = false;
        _sent = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.theme;
    return AlertDialog(
      title: Text(tr('아직 준비 중이에요')),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tr('Vinylo를 좋아해 주셔서 고마워요!\n더 좋은 모습으로 곧 열게요.'), style: TextStyle(fontSize: 14, height: 1.5, color: t.textSecondary)),
            const SizedBox(height: 14),
            if (_sent)
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(color: t.surfaceRaised, borderRadius: BorderRadius.circular(12)),
                child: Row(
                  children: [
                    Icon(Icons.check_circle_rounded, size: 20, color: t.brandInk),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(tr('의견 고마워요! 꼭 읽어볼게요.'), style: TextStyle(fontSize: 14, color: t.textPrimary)),
                    ),
                  ],
                ),
              )
            else ...[
              TextField(
                controller: _text,
                minLines: 2,
                maxLines: 4,
                maxLength: 500,
                decoration: InputDecoration(hintText: tr('바라는 점이 있다면 들려주세요'), border: const OutlineInputBorder(), counterText: ''),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton(onPressed: _busy || _text.text.trim().isEmpty ? null : _send, child: Text(tr('피드백 보내기'))),
              ),
            ],
            const SizedBox(height: 16),
            Text(
              tr('준비되면 알려드릴까요?'),
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: t.textPrimary),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('괜찮아요'))),
        TextButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('알려주세요'))),
      ],
    );
  }
}

/// A coupon from a friend: its LP go straight into the wallet.
Future<void> showCouponDialog(BuildContext context) => showDialog<void>(context: context, builder: (_) => const _CouponDialog());

class _CouponDialog extends StatefulWidget {
  const _CouponDialog();
  @override
  State<_CouponDialog> createState() => _CouponDialogState();
}

class _CouponDialogState extends State<_CouponDialog> {
  final _code = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _use() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final error = await context.readModel.redeemCoupon(_code.text);
    if (!mounted) return;
    if (error == null) {
      Navigator.pop(context);
    } else {
      setState(() {
        _busy = false;
        _error = error;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(tr('쿠폰 입력')),
      content: TextField(
        controller: _code,
        autofocus: true,
        textCapitalization: TextCapitalization.characters,
        decoration: InputDecoration(hintText: tr('쿠폰 번호'), errorText: _error, errorMaxLines: 3),
        onSubmitted: (_) => _busy ? null : _use(),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('취소'))),
        TextButton(onPressed: _busy ? null : _use, child: Text(tr('사용하기'))),
      ],
    );
  }
}

/// My page's wallet: LP left, the study streak and its goal, how to get LP, and the coupon.
class WalletPanel extends StatelessWidget {
  const WalletPanel({super.key});

  @override
  Widget build(BuildContext c) {
    final model = c.model;
    final t = c.theme;
    final w = model.wallet;
    final today = model.walletDay;
    final streak = w.streakOn(today);
    final goal = w.streakGoal ?? Wallet.goals.first;
    final next = w.nextReward;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const LpCoin(size: 44),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    w.unlimited ? tr('LP 무제한') : tr('LP {0}개', [w.coins]),
                    style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: t.textPrimary),
                  ),
                  Text(tr('최대 {0}개까지 모여요 · 노래 1곡 = LP 1개', [Wallet.cap]), style: TextStyle(fontSize: 13, color: t.textSecondary)),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 20),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: t.surface, borderRadius: BorderRadius.circular(16)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  StreakFlameIcon(size: 22, active: w.studiedOn(today)),
                  const SizedBox(width: 6),
                  Text(
                    tr('연속 학습 {0}일', [streak]),
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: t.textPrimary),
                  ),
                  const Spacer(),
                  Text(w.studiedOn(today) ? tr('오늘 완료') : tr('오늘 아직'), style: TextStyle(fontSize: 12, color: w.studiedOn(today) ? t.brandInk : t.textTertiary)),
                ],
              ),
              const SizedBox(height: 10),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(value: min(1, streak / goal), minHeight: 8, color: streakOrange, backgroundColor: t.surfaceRaised),
              ),
              const SizedBox(height: 8),
              Text(
                next == null ? tr('목표 {0}일 · 퀴즈 한 단계를 통과하면 하루가 채워져요', [goal]) : tr('목표 {0}일 · {1}일 연속이면 LP {2}개', [goal, next.$1, next.$2]),
                style: TextStyle(fontSize: 12, color: t.textSecondary),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Text(
          tr('LP 받는 방법'),
          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: t.textPrimary),
        ),
        const SizedBox(height: 8),
        const _FreeWays(),
        if (showsTopUp) ...[
          const SizedBox(height: 12),
          SecondaryButton(tr('쿠폰 입력'), icon: Icons.confirmation_number_outlined, onPressed: () => showCouponDialog(c)),
        ],
      ],
    );
  }
}

/// How LP come without paying: conquering songs and study streaks.
class _FreeWays extends StatelessWidget {
  const _FreeWays();

  @override
  Widget build(BuildContext context) {
    final t = context.theme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final line in [
          tr('곡을 정복하면 LP 1개를 돌려받아요 (곡마다 한 번)'),
          tr('연속 학습 7일 · 14일 · 30일에 LP 1 · 2 · 3개 (한 번씩)'),
          tr('LP가 {0}개로 가득 차 있으면 받지 못해요', [Wallet.cap]),
        ])
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('·  ', style: TextStyle(fontSize: 13, color: t.textSecondary)),
                Expanded(
                  child: Text(line, style: TextStyle(fontSize: 13, height: 1.4, color: t.textSecondary)),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// 7 days / 2 weeks / a month (onboarding, the wallet).
class StreakGoalPicker extends StatelessWidget {
  const StreakGoalPicker({super.key});

  @override
  Widget build(BuildContext context) {
    final model = context.model;
    final t = context.theme;
    final goal = model.wallet.streakGoal;
    String label(int d) => switch (d) {
      7 => tr('7일'),
      14 => tr('2주'),
      _ => tr('한 달'),
    };
    return Row(
      children: [
        for (final d in Wallet.goals) ...[
          if (d != Wallet.goals.first) const SizedBox(width: 8),
          Expanded(
            child: ChoiceChip(
              label: SizedBox(
                width: double.infinity,
                child: Text(label(d), textAlign: TextAlign.center),
              ),
              selected: goal == d,
              showCheckmark: false,
              onSelected: (_) => model.setStreakGoal(d),
              selectedColor: t.gold.withValues(alpha: 0.2),
              backgroundColor: t.surfaceRaised,
              side: BorderSide(color: goal == d ? t.gold : Colors.transparent),
              labelStyle: TextStyle(fontWeight: FontWeight.w600, color: goal == d ? t.gold : t.textSecondary),
            ),
          ),
        ],
      ],
    );
  }
}
