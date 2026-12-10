import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lyrics_translator/app/app_model.dart';
import 'package:lyrics_translator/core/collection.dart';
import 'package:lyrics_translator/core/wallet.dart';
import 'package:shared_preferences/shared_preferences.dart';

// LP coins and the study streak on a phone without an account (QA #108); the server has the same
// rules (server/aws/test).
void main() {
  test('3 to start; a song costs 1; conquering gives 1 back once, only with room', () {
    final w = Wallet();
    expect([w.coins, w.canAddSong], [3, true]);
    expect(w.conquered('a'), (0, true)); // full
    expect(w.conquered('a'), (0, false)); // never again
    expect(w.spend(), isTrue);
    expect(w.conquered('b'), (1, false));
    expect(w.coins, 3);
    for (var i = 0; i < 3; i++) {
      w.spend();
    }
    expect([w.coins, w.spend(), w.canAddSong], [0, false, false]);
    w.addCoupon(5);
    expect(w.coins, 3, reason: 'coupons never go past the cap');
  });

  test('streak: once a day, broken by a missed day, rewards 1 · 2 · 3 once each into the wallet', () {
    final w = Wallet(coins: 0);
    String day(int n) => Wallet.dayOf(DateTime.utc(2026, 12, 1, 3).add(Duration(days: n)));
    for (var n = 0; n < 6; n++) {
      w.studied(day(n));
    }
    expect(w.studied(day(5)), isNull);
    var r = w.studied(day(6))!;
    expect([w.streakDays, r.reached, r.coins, w.coins], [7, [7], 1, 1]);
    for (var n = 7; n < 13; n++) {
      w.studied(day(n));
    }
    r = w.studied(day(13))!;
    expect([r.reached, r.coins, w.coins], [[14], 2, 3]);
    expect(w.streakOn(day(15)), 0);
    w.studied(day(15));
    expect(w.streakDays, 1);
    expect(w.nextReward, (30, 3));
    expect(Wallet.decode(w.encode())!.toJson(), w.toJson());
  });

  test('the model pays for a song and keeps the phone wallet', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final m = AppModel.test(collection: CollectionSnapshot(), settings: AppSettings(), prefs: prefs, baseDir: Directory.systemTemp.createTempSync());
    for (var i = 0; i < 3; i++) {
      expect(await m.payForSong(), isTrue);
    }
    expect(await m.payForSong(), isFalse);
    expect(m.wallet.coins, 0);
    expect(Wallet.decode(prefs.getString('wallet.guest.v1'))!.coins, 0);
    m.setStreakGoal(30);
    expect(m.wallet.streakGoal, 30);
  });
}
