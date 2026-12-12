// Runs the Lambda handler end to end with stand-ins for DynamoDB, SSM and the network.
import { test, before } from 'node:test';
import assert from 'node:assert/strict';
import { register } from 'node:module';
import { generateKeyPairSync, sign } from 'node:crypto';

register('./stubs/hooks.mjs', import.meta.url);

const rsa = generateKeyPairSync('rsa', { modulusLength: 2048 });
const jwk = { ...rsa.publicKey.export({ format: 'jwk' }), kid: 'k1', alg: 'RS256' };
const siwa = generateKeyPairSync('ec', { namedCurve: 'P-256' }).privateKey.export({ type: 'pkcs8', format: 'pem' });
const playKey = generateKeyPairSync('rsa', { modulusLength: 2048 }).privateKey.export({ type: 'pkcs8', format: 'pem' });
const nowS = Math.floor(Date.now() / 1000);
function idToken(claims) {
  const h = Buffer.from(JSON.stringify({ alg: 'RS256', kid: 'k1' })).toString('base64url');
  const p = Buffer.from(JSON.stringify({ iat: nowS, exp: nowS + 600, ...claims })).toString('base64url');
  return `${h}.${p}.${sign('sha256', Buffer.from(`${h}.${p}`), rsa.privateKey).toString('base64url')}`;
}
const apple = (c = {}) => idToken({ iss: 'https://appleid.apple.com', aud: 'com.vinylo.ios', sub: 'a1', email: 'r@privaterelay.appleid.com', ...c });
const google = (c = {}) => idToken({ iss: 'https://accounts.google.com', aud: 'web-client', sub: 'g1', email: 'u@example.com', name: 'U', ...c });

// What the fake Google Play returns per purchase token.
const play = new Map();
let handler, table, calls;
before(async () => {
  Object.assign(process.env, {
    DATA_TABLE: 'data', TEAM_ID: 'TEAM', GOOGLE_CLIENT_IDS: 'web-client', APPLE_CLIENT_IDS: 'com.vinylo.ios',
    SIWA_KEY_ID: 'SIWA1', SIWA_P8_PARAM: '/vinylo/siwa-p8', SESSION_SECRET_PARAM: '/vinylo/session-secret',
    PLAY_PACKAGE: 'com.vinylo.app', PLAY_SA_PARAM: '/vinylo/play-sa',
    COIN_PRODUCTS: 'coins_10:10', UNLIMITED_PRODUCTS: 'unlimited_forever', UNLIMITED_SUBSCRIPTIONS: 'unlimited_monthly',
  });
  calls = [];
  globalThis.fetch = async (url, init = {}) => {
    url = `${url}`;
    calls.push([init.method ?? 'GET', url, init.body]);
    const json = (b, status = 200, headers = {}) => new Response(JSON.stringify(b), { status, headers });
    if (url.endsWith('/certs') || url.endsWith('/auth/keys')) return json({ keys: [jwk] }, 200, { 'cache-control': 'max-age=60' });
    if (url.endsWith('/auth/token')) return json({ refresh_token: 'rt' });
    if (url.endsWith('/auth/revoke')) return json({});
    if (url === 'https://oauth2.googleapis.com/token') return json({ access_token: 'play-at', expires_in: 3600 });
    if (url.includes('androidpublisher')) {
      if (url.endsWith(':acknowledge')) return json({});
      const token = decodeURIComponent(url.split('/tokens/')[1]);
      return play.has(token) ? json(play.get(token)) : json({ error: 'not found' }, 404);
    }
    throw new Error(`unexpected fetch ${url}`);
  };
  const { params } = await import('./stubs/ssm.mjs');
  params.set('/vinylo/siwa-p8', siwa);
  params.set('/vinylo/session-secret', 'test-session-secret-0123456789abcdef');
  params.set('/vinylo/play-sa', JSON.stringify({ client_email: 'sa@p.iam.gserviceaccount.com', private_key: playKey }));
  table = (await import('./stubs/dynamodb.mjs')).table;
  ({ handler } = await import('../src/index.mjs'));
});

const T0 = Date.parse('2026-11-20T03:00:00Z'); // 12:00 in Seoul
const call = (method, path, { tok, body, now = T0 } = {}) => handler({
  requestContext: { http: { method } }, rawPath: path,
  headers: tok ? { authorization: `Bearer ${tok}` } : {}, body: body ? JSON.stringify(body) : undefined,
}, {}, now).then((r) => ({ status: r.statusCode, json: r.body ? JSON.parse(r.body) : null }));

let appleSession, googleSession;

test('Apple sign-in gives a session and keeps the name sent the first time', async () => {
  let r = await call('POST', '/v1/me', { tok: apple(), body: { name: 'Kim', country: 'kr', age14Confirmed: true, termsAgreed: true } });
  assert.equal(r.status, 200);
  assert.equal(r.json.user.nickname, 'Kim');
  assert.equal(r.json.user.country, 'KR');
  assert.equal(r.json.user.age14Confirmed, true);
  assert.equal(r.json.user.termsAgreedAt, new Date(T0).toISOString());
  // Everyone starts with 3 coins, the wallet's cap (QA #108).
  assert.deepEqual([r.json.user.coinBalance, r.json.user.coinCap, r.json.user.streakDays], [3, 3, 0]);
  appleSession = r.json.session.token;
  r = await call('POST', '/v1/me', { tok: apple({ email: undefined }), now: T0 + 1000 });
  assert.equal(r.json.user.userId, 'apple:a1');
  assert.equal(r.json.user.nickname, 'Kim');
  assert.equal(r.json.user.email, 'r@privaterelay.appleid.com');
  assert.equal(r.json.user.termsAgreedAt, new Date(T0).toISOString());
  assert.equal(r.json.user.lastLoginAt, new Date(T0 + 1000).toISOString());
});

test('session tokens work for later calls; sign-in itself needs Google or Apple', async () => {
  googleSession = (await call('POST', '/v1/me', { tok: google() })).json.session.token;
  assert.equal((await call('GET', '/v1/me', { tok: googleSession })).json.user.userId, 'google:g1');
  assert.equal((await call('GET', '/v1/me', { tok: googleSession.slice(0, -2) + 'xx' })).status, 401);
  assert.equal((await call('GET', '/v1/me', { tok: googleSession, now: T0 + 31 * 86400_000 })).status, 401);
  assert.equal((await call('POST', '/v1/me', { tok: googleSession })).status, 401);
  assert.equal((await call('POST', '/v1/me', { tok: apple({ aud: 'com.other' }) })).status, 401);
  assert.equal((await call('GET', '/v1/me')).status, 401);
  const r = await call('PATCH', '/v1/me', { tok: googleSession, body: { nickname: 'Gee', country: 'JP' } });
  assert.equal(r.json.user.nickname, 'Gee');
  assert.equal((await call('PATCH', '/v1/me', { tok: googleSession, body: { country: 'Japan' } })).status, 400);
  // The music app the user listens with: one of the app's choices, or null to clear it.
  assert.equal((await call('PATCH', '/v1/me', { tok: googleSession, body: { musicApp: 'melon' } })).json.user.musicApp, 'melon');
  assert.equal((await call('PATCH', '/v1/me', { tok: googleSession, body: { musicApp: 'vibe' } })).status, 400);
  assert.equal((await call('PATCH', '/v1/me', { tok: googleSession, body: { musicApp: null } })).json.user.musicApp, null);
});

test('songs keep metadata only; lyrics and foreign artwork are refused', async () => {
  const song = { title: 'Day Off', artist: 'Band', appleMusicId: '1440857781', artworkUrl: 'https://is1-ssl.mzstatic.com/image/a.jpg' };
  let r = await call('PUT', '/v1/songs/s-1', { tok: appleSession, body: song });
  assert.equal(r.status, 200);
  assert.equal(r.json.songId, 's-1');
  assert.equal((await call('PUT', '/v1/songs/s-2', { tok: appleSession, body: { ...song, lyrics: 'la la' } })).status, 400);
  assert.equal((await call('PUT', '/v1/songs/s-2', { tok: appleSession, body: { ...song, artworkUrl: 'https://i.pinimg.com/x.jpg' } })).status, 400);
  assert.equal((await call('PUT', '/v1/songs/bad id', { tok: appleSession, body: song })).status, 400);
  r = await call('GET', '/v1/sync', { tok: appleSession });
  assert.deepEqual(r.json.songs.map((s) => s.title), ['Day Off']);
});

test('quiz keeps the best score per level', async () => {
  await call('PUT', '/v1/quiz/s-1/2', { tok: appleSession, body: { score: 80 } });
  await call('PUT', '/v1/quiz/s-1/2', { tok: appleSession, body: { score: 60 } });
  const r = await call('PUT', '/v1/quiz/s-1/2', { tok: appleSession, body: { score: 70 } });
  assert.equal(r.json.score, 80);
  assert.equal((await call('PUT', '/v1/quiz/s-1/6', { tok: appleSession, body: { score: 70 } })).status, 400);
});

const spend = (tok, songId, now) => call('POST', '/v1/coins/spend', { tok, body: { reason: 'upload', songId }, now });

test('conquering gives a coin back once per song, only into a wallet with room (QA #108)', async () => {
  // Full wallet (3/3): recorded, no coin, and none later either.
  let r = await call('PUT', '/v1/conquered/s-1', { tok: appleSession });
  assert.deepEqual([r.json.bonusCoins, r.json.walletFull, r.json.coinBalance], [0, true, 3]);
  assert.equal((await spend(appleSession, 's-2')).json.coinBalance, 2);
  r = await call('PUT', '/v1/conquered/s-1', { tok: appleSession });
  assert.deepEqual([r.json.bonusCoins, r.json.coinBalance], [0, 2]);
  r = await call('PUT', '/v1/conquered/s-2', { tok: appleSession });
  assert.deepEqual([r.json.bonusCoins, r.json.walletFull, r.json.coinBalance], [1, false, 3]);
  // Un-conquering and conquering again does not pay twice.
  await spend(appleSession, 's-3');
  await call('DELETE', '/v1/conquered/s-2', { tok: appleSession });
  assert.equal((await call('GET', '/v1/sync', { tok: appleSession })).json.conquered.length, 1);
  r = await call('PUT', '/v1/conquered/s-2', { tok: appleSession });
  assert.deepEqual([r.json.bonusCoins, r.json.coinBalance], [0, 2]);
});

test('uploads spend a coin until none is left; the free daily coin is off', async () => {
  assert.equal((await call('POST', '/v1/coins/daily', { tok: appleSession })).status, 404);
  for (let i = 0; i < 2; i++) assert.equal((await spend(appleSession, 's-4')).status, 200);
  const r = await spend(appleSession);
  assert.deepEqual([r.status, r.json.coinBalance], [402, 0]);
  const ledger = (await call('GET', '/v1/coins', { tok: appleSession })).json.ledger;
  assert.deepEqual(ledger.map((l) => l.reason).sort(), ['conquer', 'start', 'upload', 'upload', 'upload', 'upload']);
  assert.equal(ledger.reduce((n, l) => n + l.change, 0), 0);
});

test('study streak: once a Seoul day, broken by a missed day, rewards once each into the wallet (QA #108)', async () => {
  // One Seoul day after another from 11/22 (15:00 UTC is midnight in Seoul).
  const day = (n) => Date.parse('2026-11-21T15:00:00Z') + n * 86_400_000 + 3600_000;
  const study = (n) => call('POST', '/v1/study', { tok: appleSession, now: day(n) });
  let r = await study(0);
  assert.deepEqual([r.json.counted, r.json.streakDays], [true, 1]);
  r = await call('POST', '/v1/study', { tok: appleSession, now: day(0) + 3600_000 });
  assert.deepEqual([r.json.counted, r.json.streakDays], [false, 1]);
  for (let n = 1; n < 6; n++) await study(n);
  // Day 7: +1 (the wallet is empty after the test above).
  r = await study(6);
  assert.deepEqual([r.json.streakDays, r.json.reached, r.json.rewardCoins, r.json.coinBalance], [7, [7], 1, 1]);
  for (let n = 7; n < 13; n++) await study(n);
  // Day 14: +2 fills the wallet to 3.
  r = await study(13);
  assert.deepEqual([r.json.streakDays, r.json.rewardCoins, r.json.coinBalance, r.json.streakRewards], [14, 2, 3, [7, 14]]);
  // A missed day: the streak shows 0, and the next study starts again at 1; 7 does not pay again.
  assert.equal((await call('GET', '/v1/coins', { tok: appleSession, now: day(15) })).json.streakDays, 0);
  for (let n = 15; n < 22; n++) r = await study(n);
  assert.deepEqual([r.json.streakDays, r.json.rewardCoins], [7, 0]);
  // The goal: 7, 14 or 30 days.
  assert.equal((await call('PATCH', '/v1/me', { tok: appleSession, body: { streakGoal: 14 } })).json.user.streakGoal, 14);
  assert.equal((await call('PATCH', '/v1/me', { tok: appleSession, body: { streakGoal: 10 } })).status, 400);
});

test('a new account takes the coins and streak the phone kept; an existing one ignores them', async () => {
  const guest = { coins: 1, streakDays: 3, lastStudyDay: '2026-11-19', streakRewards: [] };
  let r = await call('POST', '/v1/me', { tok: google({ sub: 'g-new' }), body: { guest } });
  assert.deepEqual([r.json.user.coinBalance, r.json.user.streakDays], [1, 3]);
  r = await call('POST', '/v1/me', { tok: google({ sub: 'g-new' }), body: { guest: { ...guest, coins: 3 } }, now: T0 + 1000 });
  assert.equal(r.json.user.coinBalance, 1);
  // More than the cap, or a streak that already broke, is not carried.
  r = await call('POST', '/v1/me', { tok: google({ sub: 'g-new2' }), body: { guest: { coins: 99, streakDays: 5, lastStudyDay: '2026-11-01' } } });
  assert.deepEqual([r.json.user.coinBalance, r.json.user.streakDays], [3, 0]);
});

test('Google Play purchases: verified, acknowledged, granted once, one account per token', async () => {
  play.set('tok-coins', { purchaseState: 0, acknowledgementState: 0, orderId: 'GPA.1', purchaseTimeMillis: `${T0}` });
  calls.length = 0;
  let r = await call('POST', '/v1/purchases', { tok: googleSession, body: { platform: 'android', productId: 'coins_10', purchaseToken: 'tok-coins' } });
  assert.deepEqual([r.status, r.json.result, r.json.coinBalance], [200, 'new', 13]);
  assert.ok(calls.some(([m, u]) => m === 'POST' && u.endsWith('/products/coins_10/tokens/tok-coins:acknowledge')));
  r = await call('POST', '/v1/purchases', { tok: googleSession, body: { platform: 'android', productId: 'coins_10', purchaseToken: 'tok-coins' } });
  assert.deepEqual([r.json.result, r.json.coinBalance], ['updated', 13]);
  r = await call('POST', '/v1/purchases', { tok: appleSession, body: { platform: 'android', productId: 'coins_10', purchaseToken: 'tok-coins' } });
  assert.equal(r.status, 409);
  assert.equal((await call('POST', '/v1/purchases', { tok: googleSession, body: { platform: 'android', productId: 'coins_10', purchaseToken: 'nope' } })).status, 400);
  assert.equal((await call('POST', '/v1/purchases', { tok: googleSession, body: { platform: 'android', productId: 'free_lunch', purchaseToken: 'x' } })).status, 400);
  play.set('tok-pending', { purchaseState: 2, acknowledgementState: 0 });
  assert.equal((await call('POST', '/v1/purchases', { tok: googleSession, body: { platform: 'android', productId: 'coins_10', purchaseToken: 'tok-pending' } })).status, 202);

  play.set('tok-sub', {
    subscriptionState: 'SUBSCRIPTION_STATE_ACTIVE', acknowledgementState: 'ACKNOWLEDGEMENT_STATE_PENDING', latestOrderId: 'GPA.2',
    lineItems: [{ productId: 'unlimited_monthly', expiryTime: '2026-12-01T03:00:00Z' }],
  });
  r = await call('POST', '/v1/purchases', { tok: googleSession, body: { platform: 'android', productId: 'unlimited_monthly', purchaseToken: 'tok-sub' } });
  assert.deepEqual([r.json.unlimitedUpload, r.json.unlimitedExpiresAt], [true, '2026-12-01T03:00:00.000Z']);
  r = await call('POST', '/v1/coins/spend', { tok: googleSession, body: { reason: 'upload' } });
  assert.deepEqual([r.json.spent, r.json.coinBalance], [0, 13]);
  // After the subscription ends, uploads cost coins again.
  r = await call('POST', '/v1/coins/spend', { tok: googleSession, body: { reason: 'upload' }, now: Date.parse('2026-12-02T00:00:00Z') });
  assert.deepEqual([r.json.spent, r.json.coinBalance], [1, 12]);
  const purchases = (await call('GET', '/v1/sync', { tok: googleSession })).json.purchases;
  assert.equal(purchases.length, 2);
  assert.ok(purchases.every((p) => !('purchaseToken' in p)));
});

test('coupons: only codes made with the script; once per person; up to its uses; never past 3 LP (QA #108)', async () => {
  const store = await import('../src/store.mjs');
  await store.putCoupon('JIMIN-0212', { coins: 3, maxUses: 1 }, T0);
  await store.putCoupon('SWE7', { coins: 2, maxUses: 2 }, T0);
  await store.putCoupon('OLD', { coins: 2, maxUses: 9, expiresAt: '2026-11-01T00:00:00Z' }, T0);
  await store.putCoupon('MINE', { coins: 3, maxUses: 100000, reuse: true }, T0);
  const redeem = (code, { tok, device, have } = {}) => handler({
    requestContext: { http: { method: 'POST' } }, rawPath: '/v1/coupons/redeem',
    headers: { ...(tok ? { authorization: `Bearer ${tok}` } : {}), ...(device ? { 'x-vinylo-device': device } : {}) },
    body: JSON.stringify({ code, have }),
  }, {}, T0).then((r) => ({ status: r.statusCode, json: JSON.parse(r.body) }));

  // Signed out, the phone says what it holds; a coupon tops it up to 3 at most.
  let r = await redeem('jimin-0212', { device: 'phone-a', have: 1 });
  assert.deepEqual([r.status, r.json.coins, r.json.coinBalance], [200, 2, null]);
  assert.equal((await redeem('JIMIN-0212', { device: 'phone-b', have: 0 })).status, 410);
  assert.equal((await redeem('NOPE-123', { device: 'phone-a' })).status, 404);
  assert.equal((await redeem('OLD', { device: 'phone-a' })).status, 410);
  assert.equal((await redeem('x', { device: 'phone-a' })).status, 400);
  // Full: refused and not used up.
  assert.equal((await redeem('SWE7', { device: 'phone-c', have: 3 })).status, 422);
  r = await redeem('SWE7', { device: 'phone-c', have: 2 });
  assert.deepEqual([r.status, r.json.coins], [200, 1]);
  assert.equal((await redeem('SWE7', { device: 'phone-c', have: 0 })).status, 409);
  // Signed in, the account's balance counts, never more than 3.
  const before = (await call('GET', '/v1/coins', { tok: appleSession })).json.coinBalance;
  r = await redeem('SWE7', { tok: appleSession, have: 0 });
  if (before >= 3) assert.equal(r.status, 422);
  else assert.deepEqual([r.status, r.json.coins, r.json.coinBalance], [200, Math.min(2, 3 - before), Math.min(3, before + 2)]);
  // A reusable one works again and again for the same phone.
  for (let i = 0; i < 2; i++) assert.equal((await redeem('MINE', { device: 'phone-a', have: 0 })).json.coins, 3);
  // Ten tries a day.
  for (let i = 0; i < 10; i++) await redeem('NOPE-123', { device: 'phone-d' });
  assert.equal((await redeem('MINE', { device: 'phone-d', have: 0 })).status, 429);
});

test('AI translation reports keep song, line number and engine, never lyric text', async () => {
  const report = { reason: 'offensive', title: 'Day Off', artist: 'Band', lineIndex: 4, engine: 'gemini', model: 'gemini-2.5-flash', promptVersion: 'p3', targetLanguage: 'ko', comment: '너무 셉니다' };
  assert.equal((await call('POST', '/v1/reports', { tok: appleSession, body: report })).status, 200);
  assert.equal((await call('POST', '/v1/reports', { tok: appleSession, body: { ...report, original: 'lyric line' } })).status, 400);
  assert.equal((await call('POST', '/v1/reports', { tok: appleSession, body: { ...report, reason: 'meh' } })).status, 400);
  const stored = [...table.values()].filter((i) => i.pk.S === 'reports');
  assert.equal(stored.length, 1);
  assert.equal(stored[0].reason.S, 'offensive');
});

test('reports and feedback: anyone may send; three kinds; up to 3 lines of text; a daily limit; Discord is told', async () => {
  const { params } = await import('./stubs/ssm.mjs');
  params.set('/vinylo/discord', 'https://discord.test/hook');
  process.env.DISCORD_WEBHOOK_PARAM = '/vinylo/discord';
  const sent = [];
  const realFetch = globalThis.fetch;
  globalThis.fetch = async (url, init = {}) => {
    if (`${url}`.startsWith('https://discord.test')) {
      sent.push(JSON.parse(init.body));
      return new Response('', { status: 204 });
    }
    return realFetch(url, init);
  };
  const anon = (body, device = 'phone-1') => handler({
    requestContext: { http: { method: 'POST', sourceIp: '1.2.3.4' } }, rawPath: '/v1/reports',
    headers: { 'x-vinylo-device': device }, body: JSON.stringify(body),
  }, {}, T0).then((r) => ({ status: r.statusCode, json: r.body ? JSON.parse(r.body) : null }));
  try {
    const translation = { kind: 'translation', reason: 'wrong', title: 'Yellow', artist: 'Coldplay', engine: 'gemini',
      lines: [{ index: 3, original: 'Look at the stars', translation: '별을 봐' }] };
    assert.equal((await anon(translation)).status, 200);
    const lines = [0, 1, 2, 3].map((i) => ({ index: i, original: 'x' }));
    assert.equal((await anon({ ...translation, lines })).status, 400, 'at most 3 lines');
    assert.equal((await anon({ ...translation, lyrics: 'whole song' })).status, 400);
    assert.equal((await anon({ kind: 'lyrics', reason: 'wrong_song', title: '한강', artist: '더콰이엇', lrclibId: 7, duration: 398 })).status, 200);
    assert.equal((await anon({ kind: 'feedback', category: 'idea', message: '좋아요', email: 'a@b.co' })).status, 200);
    assert.equal((await anon({ kind: 'feedback', category: 'idea', message: 'x', email: 'nope' })).status, 400);
    const stored = [...table.values()].filter((i) => i.pk.S === 'reports' && i.userId.S.startsWith('anon#'));
    assert.equal(stored.length, 3);
    assert.ok(stored.every((i) => Number(i.expiresAt.N) > T0 / 1000 + 360 * 86400), 'kept a year');
    assert.equal(JSON.parse(stored.find((i) => i.kind.S === 'translation').lines.S)[0].translation, '별을 봐');
    assert.equal(sent.length, 3);
    assert.match(JSON.stringify(sent[0]), /Look at the stars/);
    // 30 a day per phone.
    let last;
    for (let i = 0; i < 30; i++) last = await anon({ kind: 'feedback', category: 'bug', message: `m${i}` }, 'phone-2');
    assert.equal(last.status, 200);
    assert.equal((await anon({ kind: 'feedback', category: 'bug', message: 'one more' }, 'phone-2')).status, 429);
  } finally {
    globalThis.fetch = realFetch;
    delete process.env.DISCORD_WEBHOOK_PARAM;
    for (const [key, i] of [...table.entries()]) if (i.pk.S.startsWith('rate#anon') || i.userId?.S?.startsWith('anon#')) table.delete(key);
  }
});

test('deleting an account removes every item, its reports and purchase tokens; Apple tokens are revoked', async () => {
  calls.length = 0;
  let r = await call('DELETE', '/v1/me', { tok: appleSession, body: { authorizationCode: 'code1' } });
  assert.equal(r.status, 200);
  assert.equal(r.json.appleTokensRevoked, true);
  assert.deepEqual(calls.map(([, u]) => u), ['https://appleid.apple.com/auth/token', 'https://appleid.apple.com/auth/revoke']);
  assert.equal([...table.values()].filter((i) => i.pk.S === 'apple:a1' || i.pk.S === 'reports').length, 0);
  assert.equal((await call('GET', '/v1/me', { tok: appleSession })).status, 404);

  r = await call('DELETE', '/v1/me', { tok: googleSession });
  assert.equal(r.json.appleTokensRevoked, false);
  // Left: other accounts, coupons (uses keep only a hash of who) and anonymous counters.
  assert.equal([...table.values()].filter((i) => ['google:g1', 'apple:a1', 'rate#google:g1', 'rate#apple:a1'].includes(i.pk.S)).length, 0);
});

test('health and unknown paths', async () => {
  assert.equal((await call('GET', '/health')).status, 200);
  assert.equal((await call('GET', '/nope')).status, 404);
  assert.equal((await call('GET', '/v1/nope', { tok: googleSession })).status, 404);
});

test('as Lambda calls it (a callback third): sign-in uses the clock, not the callback', async () => {
  const r = await handler({
    requestContext: { http: { method: 'POST' } }, rawPath: '/v1/me',
    headers: { authorization: `Bearer ${google({ sub: 'cb1', iat: Math.floor(Date.now() / 1000), exp: Math.floor(Date.now() / 1000) + 600 })}` },
  }, {}, () => {});
  assert.equal(r.statusCode, 200, r.body);
});

test('fake door taps are stored as interest reports', async () => {
  const r = await call('POST', '/v1/reports', { body: { kind: 'interest', item: 'premium', source: 'coin_chip', tapId: 'tap-1', comment: 'cheaper please', notify: true } });
  assert.equal(r.status, 200);
  assert.equal((await call('POST', '/v1/reports', { body: { kind: 'interest', item: 'yacht' } })).status, 400);
  const stored = [...table.values()].filter((i) => i.pk.S === 'reports' && i.kind?.S === 'interest');
  assert.deepEqual([stored.length, stored[0].item.S, stored[0].notify.BOOL], [1, 'premium', true]);
  assert.deepEqual([stored[0].comment.S, stored[0].tapId.S], ['cheaper please', 'tap-1']);
  // "알려주세요" with a push token: the token goes to the waitlist only, one per person.
  const token = 'fcm-tok:APA91b_x.y';
  for (const t of ['old:tok', token]) {
    assert.equal((await call('POST', '/v1/reports', { body: { kind: 'interest', item: 'premium', source: 'out_of_lp', notify: true, pushToken: t } })).status, 200);
  }
  const wait = [...table.values()].filter((i) => i.pk.S === 'waitlist#premium');
  assert.deepEqual(wait.map((i) => i.token.S), [token]);
  const all = [...table.values()].filter((i) => i.pk.S === 'reports' && i.kind?.S === 'interest');
  assert.equal(all.some((i) => JSON.stringify(i).includes('fcm-tok')), false, 'no token in reports');
  assert.equal(all.at(-1).push.BOOL, true);
  assert.equal((await call('POST', '/v1/reports', { body: { kind: 'interest', item: 'ad', notify: true, pushToken: 'bad token!' } })).status, 400);
});

test('starting coins never fill the wallet past 3 LP (QA #121)', async () => {
  const store = await import('../src/store.mjs');
  const uid = 'google:qa121';
  await store.upsertProfile(uid, { userId: uid, provider: 'google' }, T0);
  // A song conquered before coins started: 1 LP already there, then the starting three.
  assert.deepEqual(await store.conquer(uid, 'song-1', 1, new Date(T0).toISOString(), T0), { bonus: 1, full: false });
  assert.equal(await store.startCoins(uid, 3, T0, {}, 3), true);
  assert.equal((await store.getProfile(uid)).coinBalance, 3);
  assert.equal(await store.startCoins(uid, 3, T0, {}, 3), false, 'once per account');
  assert.equal((await store.getProfile(uid)).coinBalance, 3);
  const starts = [...table.values()].filter((i) => i.pk.S === uid && i.reason?.S === 'start');
  assert.deepEqual(starts.map((i) => Number(i.change.N)), [2]);
});
