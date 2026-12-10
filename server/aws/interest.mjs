#!/usr/bin/env node
// Fake door numbers (QA #108) from the server's records, read with the AWS CLI (the same login
// deploy.sh uses). Records are kept a year.
//
//   node interest.mjs                    per feature: taps, people, notice requests, feedback
//   node interest.mjs --since 2026-12-10 the same from that day (Korean time)
//   node interest.mjs csv > taps.csv     every record, for Excel or slides (UTF-8 with BOM)
//
// A tap is one opened "준비 중" dialog (its tapId): its feedback and "알려주세요" are separate
// records of the same tap. Records from before tapId each count as a tap.
import { execFileSync } from 'node:child_process';

const region = process.env.AWS_REGION ?? 'ap-northeast-2';
const table = process.env.TABLE ?? 'vinylo-data';
const ITEMS = { premium: 'Premium', coins_3: 'LP 3개 충전', ad: '광고 보고 LP 받기' };
const SOURCES = { coin_chip: '홈 LP 칩', out_of_lp: 'LP 부족' };

const val = (a) => (a == null || a.NULL ? null : 'N' in a ? Number(a.N) : 'S' in a ? a.S : a.BOOL);
const plain = (item) => Object.fromEntries(Object.entries(item).map(([k, v]) => [k, val(v)]));
const kst = (iso) => new Date(Date.parse(iso) + 9 * 3600_000).toISOString().replace('T', ' ').slice(0, 19);

function records(since) {
  const all = [];
  let start;
  do {
    const args = ['dynamodb', 'query', '--table-name', table, '--region', region, '--output', 'json',
      '--key-condition-expression', 'pk = :p', '--filter-expression', 'kind = :k',
      '--expression-attribute-values', JSON.stringify({ ':p': { S: 'reports' }, ':k': { S: 'interest' } })];
    if (start) args.push('--exclusive-start-key', JSON.stringify(start));
    const out = JSON.parse(execFileSync('aws', args, { encoding: 'utf8', maxBuffer: 64 << 20, env: { ...process.env, PYTHONIOENCODING: 'utf-8', PYTHONUTF8: '1' } }));
    all.push(...(out.Items ?? []).map(plain));
    start = out.LastEvaluatedKey;
  } while (start);
  const from = since ? Date.parse(`${since}T00:00:00+09:00`) : 0;
  return all.filter((r) => Date.parse(r.createdAt) >= from).sort((a, b) => (a.createdAt < b.createdAt ? -1 : 1));
}

function summary(rows) {
  const by = {};
  for (const r of rows) {
    const s = (by[r.item] ??= { taps: new Set(), people: new Set(), notify: 0, push: 0, feedback: 0, sources: {} });
    s.taps.add(r.tapId ?? r.sk);
    s.people.add(r.userId);
    if (r.notify) s.notify++;
    if (r.push) s.push++;
    if (r.comment) s.feedback++;
    s.sources[r.source] = (s.sources[r.source] ?? 0) + 1;
  }
  if (!rows.length) return console.log('no fake door taps yet');
  console.log(`${rows.length} records, ${kst(rows[0].createdAt).slice(0, 10)} ~ ${kst(rows.at(-1).createdAt).slice(0, 10)} (Korean time)\n`);
  for (const [item, s] of Object.entries(by)) {
    const where = Object.entries(s.sources).map(([k, n]) => `${SOURCES[k] ?? k} ${n}`).join(', ');
    console.log(`${(ITEMS[item] ?? item).padEnd(12)}  탭 ${s.taps.size} (${s.people.size}명) · 알림 요청 ${s.notify} (푸시 ${s.push}) · 의견 ${s.feedback}  [${where}]`);
  }
  const people = new Set(rows.map((r) => r.userId)).size;
  console.log(`\n누른 사람 전체: ${people}명`);
  const comments = rows.filter((r) => r.comment);
  if (comments.length) {
    console.log('\n의견:');
    for (const r of comments) console.log(`  ${kst(r.createdAt)}  ${ITEMS[r.item] ?? r.item}: ${r.comment}`);
  }
}

function csv(rows) {
  const q = (v) => (v == null ? '' : /[",\n]/.test(`${v}`) ? `"${`${v}`.replace(/"/g, '""')}"` : `${v}`);
  const head = ['시각(한국)', '기능', '어디서', '알림 요청', '푸시 가능', '의견', '로그인', '기기', '앱 버전', '탭 ID', '사용자'];
  const out = [head.join(',')];
  for (const r of rows) {
    out.push([kst(r.createdAt), ITEMS[r.item] ?? r.item, SOURCES[r.source] ?? r.source, r.notify ? 'O' : '', r.push ? 'O' : '', r.comment,
      String(r.userId).startsWith('anon#') ? '비로그인' : '로그인', r.platform, r.appVersion, r.tapId ?? r.sk, r.userId].map(q).join(','));
  }
  process.stdout.write(`﻿${out.join('\r\n')}\r\n`); // the BOM makes Excel read Korean right
}

const args = process.argv.slice(2);
const since = args.includes('--since') ? args[args.indexOf('--since') + 1] : null;
try {
  const rows = records(since);
  if (args[0] === 'csv') csv(rows);
  else summary(rows);
} catch (e) {
  console.error(e.stderr?.toString() || e.message);
  process.exitCode = 1;
}
