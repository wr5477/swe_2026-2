#!/usr/bin/env node
// Coupons for friends (QA #108), made from this laptop with the AWS CLI (the same login deploy.sh
// uses). Only people given a code can use it.
//
//   node coupon.mjs add IAMJUNSFRIEND 3 100   up to 3 LP, once per person, up to 100 people
//   node coupon.mjs add SWE7 3 30 "7조 수업"  with a note
//   node coupon.mjs add SPRING 2 100 "" 2027-03-31   ... until the end of that day (Korean time)
//   node coupon.mjs reuse MYNAMEISJUN 3        up to 3 LP, as often as you like (testing the app)
//   node coupon.mjs remove MYNAMEISJUN         deletes a coupon (its use records stay)
//   node coupon.mjs list                       every coupon and how many used it
//   node coupon.mjs show SWE7                  one coupon and when each use was
//
// A coupon never fills the wallet past 3 LP (COIN_CAP): it adds up to its coins, and with 3 held
// it is refused without being used up.
// Codes are letters, digits and -, 3 to 32 long; the app accepts them in any case.
// Region and table: AWS_REGION (default ap-northeast-2), TABLE (default vinylo-data).
import { execFileSync } from 'node:child_process';

const region = process.env.AWS_REGION ?? 'ap-northeast-2';
const table = process.env.TABLE ?? 'vinylo-data';

function aws(...args) {
  const out = execFileSync('aws', ['dynamodb', ...args, '--region', region, '--output', 'json'], { encoding: 'utf8', env: { ...process.env, PYTHONIOENCODING: 'utf-8', PYTHONUTF8: '1' } });
  return out.trim() ? JSON.parse(out) : {};
}
const val = (a) => (a == null || a.NULL ? null : 'N' in a ? Number(a.N) : 'S' in a ? a.S : a.BOOL);
const plain = (item) => Object.fromEntries(Object.entries(item).map(([k, v]) => [k, val(v)]));

function code(v) {
  const c = `${v ?? ''}`.trim().toUpperCase();
  if (!/^[A-Z0-9][A-Z0-9-]{2,31}$/.test(c)) throw new Error(`bad code "${v}": letters, digits and -, 3 to 32 long`);
  return c;
}

function add(rawCode, coins, maxUses = '1', note = '', until = '', reuse = false) {
  const c = code(rawCode);
  const n = Number(coins), uses = Number(maxUses);
  if (!Number.isInteger(n) || n < 1 || n > 3) throw new Error('coins: 1 to 3 (the wallet holds 3)');
  if (!Number.isInteger(uses) || uses < 1 || uses > 100000) throw new Error('uses: 1 to 100000');
  let expiresAt = null;
  if (until) {
    if (!/^\d{4}-\d{2}-\d{2}$/.test(until)) throw new Error('until: YYYY-MM-DD');
    // The end of that day in Korea.
    expiresAt = new Date(Date.parse(`${until}T00:00:00+09:00`) + 86400_000).toISOString();
  }
  const item = {
    pk: { S: `coupon#${c}` }, sk: { S: 'def' }, code: { S: c }, coins: { N: `${n}` }, maxUses: { N: `${uses}` }, uses: { N: '0' },
    expiresAt: expiresAt ? { S: expiresAt } : { NULL: true }, note: note ? { S: note } : { NULL: true },
    reuse: { BOOL: reuse }, createdAt: { S: new Date().toISOString() },
  };
  try {
    aws('put-item', '--table-name', table, '--item', JSON.stringify(item), '--condition-expression', 'attribute_not_exists(pk)');
  } catch (e) {
    if (`${e.stderr ?? e.message}`.includes('ConditionalCheckFailed')) throw new Error(`${c} exists already`);
    throw e;
  }
  console.log(`added ${c}: up to ${n} LP, ${reuse ? 'reusable' : uses === 1 ? 'one person' : `up to ${uses} people`}${expiresAt ? `, until ${until}` : ''}`);
}

function remove(rawCode) {
  const c = code(rawCode);
  aws('delete-item', '--table-name', table, '--key', JSON.stringify({ pk: { S: `coupon#${c}` }, sk: { S: 'def' } }));
  console.log(`removed ${c}`);
}

function list() {
  const out = aws('scan', '--table-name', table, '--filter-expression', 'sk = :d AND begins_with(pk, :p)',
    '--expression-attribute-values', JSON.stringify({ ':d': { S: 'def' }, ':p': { S: 'coupon#' } }));
  const rows = (out.Items ?? []).map(plain).sort((a, b) => (a.createdAt < b.createdAt ? 1 : -1));
  if (!rows.length) return console.log('no coupons yet');
  for (const r of rows) {
    console.log(`${r.code.padEnd(20)} ${`${r.coins} LP${r.reuse ? ' again' : ''}`.padStart(11)}  ${`${r.uses}/${r.maxUses}`.padStart(9)} used  ${r.expiresAt ? `until ${r.expiresAt.slice(0, 10)}` : ''} ${r.note ?? ''}`);
  }
}

function show(rawCode) {
  const c = code(rawCode);
  const out = aws('query', '--table-name', table, '--key-condition-expression', 'pk = :p',
    '--expression-attribute-values', JSON.stringify({ ':p': { S: `coupon#${c}` } }));
  const items = (out.Items ?? []).map(plain);
  const def = items.find((i) => i.sk === 'def');
  if (!def) return console.log(`no coupon ${c}`);
  console.log(`${c}: up to ${def.coins} LP${def.reuse ? ', reusable' : ''}, ${def.uses}/${def.maxUses} used${def.note ? `, ${def.note}` : ''}`);
  for (const u of items.filter((i) => i.sk.startsWith('by#'))) console.log(`  ${u.usedAt}  ${u.signedIn ? 'account' : 'phone'}`);
}

const [cmd, ...args] = process.argv.slice(2);
try {
  if (cmd === 'add' && args.length >= 2) add(...args);
  else if (cmd === 'reuse' && args.length >= 2) add(args[0], args[1], '100000', args[2] ?? '', '', true);
  else if (cmd === 'remove' && args[0]) remove(args[0]);
  else if (cmd === 'list') list();
  else if (cmd === 'show' && args[0]) show(args[0]);
  else console.log('usage: node coupon.mjs add CODE COINS [USES] [NOTE] [UNTIL] | reuse CODE COINS [NOTE] | remove CODE | list | show CODE');
} catch (e) {
  console.error(e.message);
  process.exit(1);
}
