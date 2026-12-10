import 'dart:convert';
import 'dart:math';

/// LP coins and the study streak (QA #108). The same rules as the server (server/aws/src/core.mjs):
/// a signed-in user's wallet lives there; without an account it lives on the phone.
///
/// - Everyone starts with [start] coins; adding a song costs one.
/// - Conquering a song gives one back, the first time only.
/// - A study streak (a day with a quiz level passed) gives coins once at 7, 14 and 30 days.
/// - Free coins only fill the wallet up to [cap]; coupons go past it.
class Wallet {
  static const start = 3;
  static const cap = 3;

  /// Coins the first time the streak reaches each length (server: STREAK_REWARDS).
  static const streakRewardTable = {7: 1, 14: 2, 30: 3};

  /// The goals the user may set (server: STREAK_GOALS).
  static const goals = [7, 14, 30];

  int coins;
  bool unlimited;

  /// The stored streak: alive while [lastStudyDay] is today or yesterday ([streakOn]).
  int streakDays;
  String? lastStudyDay;
  Set<int> streakRewards;
  int? streakGoal;

  /// Songs whose conquering already paid (phone only; the server keeps its own record).
  Set<String> paidSongs;

  Wallet({
    this.coins = start,
    this.unlimited = false,
    this.streakDays = 0,
    this.lastStudyDay,
    Set<int>? streakRewards,
    this.streakGoal,
    Set<String>? paidSongs,
  })  : streakRewards = streakRewards ?? {},
        paidSongs = paidSongs ?? {};

  bool get full => coins >= cap;
  bool get canAddSong => unlimited || coins > 0;

  /// The day coins and streaks count by: midnight Korean time (server: coinDay).
  static String dayOf(DateTime t) => t.toUtc().add(const Duration(hours: 9)).toIso8601String().substring(0, 10);
  static String dayBefore(String day) => DateTime.parse('${day}T00:00:00Z').subtract(const Duration(days: 1)).toIso8601String().substring(0, 10);

  /// The streak as of [today]: 0 once a day was missed.
  int streakOn(String today) => lastStudyDay != null && (lastStudyDay == today || lastStudyDay == dayBefore(today)) ? streakDays : 0;

  /// Whether [today] already counts for the streak.
  bool studiedOn(String today) => lastStudyDay == today;

  /// The next reward the streak can still reach, as (days, coins); null when all were given.
  (int, int)? get nextReward {
    for (final e in streakRewardTable.entries) {
      if (!streakRewards.contains(e.key)) return (e.key, e.value);
    }
    return null;
  }

  // ── Phone-only changes (no account); a signed-in wallet comes from the server instead ──

  /// Adding a song: false when there is no coin.
  bool spend() {
    if (unlimited) return true;
    if (coins <= 0) return false;
    coins--;
    return true;
  }

  /// A song conquered: the coin back the first time, into a wallet with room. Returns (coins
  /// given, whether the wallet was full).
  (int, bool) conquered(String songID) {
    if (!paidSongs.add(songID)) return (0, false);
    if (full) return (0, true);
    coins++;
    return (1, false);
  }

  /// A quiz level passed on [today]: counts the streak once a day. Returns the rewards reached and
  /// the coins they put in the wallet; null when today already counted.
  ({List<int> reached, int coins})? studied(String today) {
    if (lastStudyDay == today) return null;
    streakDays = lastStudyDay == dayBefore(today) ? streakDays + 1 : 1;
    lastStudyDay = today;
    final reached = [for (final d in streakRewardTable.keys) if (d <= streakDays && !streakRewards.contains(d)) d];
    streakRewards.addAll(reached);
    final earned = reached.fold(0, (sum, d) => sum + streakRewardTable[d]!);
    final given = min(earned, max(0, cap - coins));
    coins += given;
    return (reached: reached, coins: given);
  }

  /// A coupon: its coins, never past the cap (the server works it out the same way).
  void addCoupon(int n) => coins = max(coins, min(cap, coins + n));

  // ── Storage ──

  Map<String, Object?> toJson() => {
        'coins': coins,
        'unlimited': unlimited,
        'streakDays': streakDays,
        'lastStudyDay': lastStudyDay,
        'streakRewards': streakRewards.toList()..sort(),
        'streakGoal': streakGoal,
        'paidSongs': paidSongs.toList(),
      };

  static Wallet fromJson(Map<String, dynamic> j) => Wallet(
        coins: (j['coins'] as num?)?.toInt() ?? start,
        unlimited: j['unlimited'] == true,
        streakDays: (j['streakDays'] as num?)?.toInt() ?? 0,
        lastStudyDay: j['lastStudyDay'] as String?,
        streakRewards: {for (final d in (j['streakRewards'] as List? ?? const [])) if (d is num) d.toInt()},
        streakGoal: (j['streakGoal'] as num?)?.toInt(),
        paidSongs: {for (final s in (j['paidSongs'] as List? ?? const [])) if (s is String) s},
      );

  String encode() => jsonEncode(toJson());
  static Wallet? decode(String? s) {
    if (s == null) return null;
    try {
      return fromJson(jsonDecode(s) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  /// A signed-in wallet as the server sends it (GET /v1/coins, the user, /v1/study).
  static Wallet fromServer(Map<String, dynamic> j, {int? goal}) => Wallet(
        coins: (j['coinBalance'] as num?)?.toInt() ?? 0,
        unlimited: j['unlimitedUpload'] == true,
        streakDays: (j['streakDays'] as num?)?.toInt() ?? 0,
        lastStudyDay: j['lastStudyDay'] as String?,
        streakRewards: {for (final d in (j['streakRewards'] as List? ?? const [])) if (d is num) d.toInt()},
        streakGoal: (j['streakGoal'] as num?)?.toInt() ?? goal,
      );

  /// What the phone kept, sent with the first sign-in so a new account starts from it.
  Map<String, Object?> get guestJson => {
        'coins': coins,
        'streakDays': streakDays,
        'lastStudyDay': lastStudyDay,
        'streakRewards': streakRewards.toList(),
      };
}
