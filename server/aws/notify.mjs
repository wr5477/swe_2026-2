#!/usr/bin/env node
// Push notifications to the people who asked to be told when something opens ("알려주세요" on a
// fake door, QA #108), sent from this laptop: the waitlist is read with the AWS CLI (the same login
// deploy.sh uses) and messages go through Firebase Cloud Messaging.
//
//   node notify.mjs list                              how many wait for each item
//   node notify.mjs send premium "제목" "내용"        to everyone waiting for premium
//   node notify.mjs test <token> "제목" "내용"        to one phone (the app logs its token in debug builds)
//
// Items: coins_3, premium, ad. A token Firebase no longer knows (app removed) is taken off the list.
// The Firebase service account key: FIREBASE_SA_JSON (a path), from the environment or deploy.env.
// It stays on this laptop; the server never has it.
import { execFileSync } from 'node:child_process';
import { createSign } from 'node:crypto';
import { existsSync, readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const region = process.env.AWS_REGION ?? 'ap-northeast-2';
const table = process.env.TABLE ?? 'vinylo-data';
const ITEMS = ['coins_3', 'premium', 'ad'];

function aws(...args) {
  const out = execFileSync('aws', ['dynamodb', ...args, '--region', region, '--output', 'json'], { encoding: 'utf8', env: { ...process.env, PYTHONIOENCODING: 'utf-8', PYTHONUTF8: '1' } });
  return out.trim() ? JSON.parse(out) : {};
}

function waiting(item) {
  const out = aws('query', '--table-name', table, '--key-condition-expression', 'pk = :p',
    '--expression-attribute-values', JSON.stringify({ ':p': { S: `waitlist#${item}` } }));
  return (out.Items ?? []).map((i) => ({ sk: i.sk.S, token: i.token.S }));
}

function serviceAccount() {
  let path = process.env.FIREBASE_SA_JSON;
  const env = join(here, 'deploy.env');
  if (!path && existsSync(env)) path = /^FIREBASE_SA_JSON="?([^"\n]+)"?/m.exec(readFileSync(env, 'utf8'))?.[1];
  if (!path) throw new Error('set FIREBASE_SA_JSON (the Firebase service account key file) in deploy.env');
  return JSON.parse(readFileSync(path, 'utf8'));
}

/** An OAuth access token for FCM, from the service account (a signed JWT). */
async function accessToken(sa) {
  const b64 = (o) => Buffer.from(typeof o === 'string' ? o : JSON.stringify(o)).toString('base64url');
  const now = Math.floor(Date.now() / 1000);
  const head = b64({ alg: 'RS256', typ: 'JWT' });
  const claims = b64({ iss: sa.client_email, scope: 'https://www.googleapis.com/auth/firebase.messaging', aud: sa.token_uri, iat: now, exp: now + 3600 });
  const sig = createSign('RSA-SHA256').update(`${head}.${claims}`).sign(sa.private_key, 'base64url');
  const res = await fetch(sa.token_uri, {
    method: 'POST',
    headers: { 'content-type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({ grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer', assertion: `${head}.${claims}.${sig}` }),
  });
  const j = await res.json();
  if (!res.ok) throw new Error(`Google token: ${res.status} ${JSON.stringify(j)}`);
  return j.access_token;
}

/** Sends one message. Returns 'ok', 'gone' (token no longer valid) or the error. */
async function push(sa, auth, token, title, body, item) {
  const res = await fetch(`https://fcm.googleapis.com/v1/projects/${sa.project_id}/messages:send`, {
    method: 'POST',
    headers: { authorization: `Bearer ${auth}`, 'content-type': 'application/json' },
    body: JSON.stringify({ message: { token, notification: { title, body }, data: { item: item ?? '' } } }),
  });
  if (res.ok) return 'ok';
  const j = await res.json().catch(() => ({}));
  const code = j.error?.details?.find((d) => d.errorCode)?.errorCode;
  return code === 'UNREGISTERED' || res.status === 404 ? 'gone' : `${res.status} ${code ?? j.error?.message ?? ''}`;
}

async function main([cmd, a, title, body]) {
  if (cmd === 'list') {
    for (const item of ITEMS) console.log(`${item}: ${waiting(item).length} waiting`);
    return;
  }
  if ((cmd === 'send' || cmd === 'test') && a && title && body) {
    const sa = serviceAccount();
    const auth = await accessToken(sa);
    if (cmd === 'test') return console.log(await push(sa, auth, a, title, body, null));
    if (!ITEMS.includes(a)) throw new Error(`item: ${ITEMS.join(', ')}`);
    const list = waiting(a);
    const count = { ok: 0, gone: 0, failed: 0 };
    for (const w of list) {
      const r = await push(sa, auth, w.token, title, body, a);
      if (r === 'gone') {
        count.gone++;
        aws('delete-item', '--table-name', table, '--key', JSON.stringify({ pk: { S: `waitlist#${a}` }, sk: { S: w.sk } }));
      } else if (r === 'ok') count.ok++;
      else {
        count.failed++;
        console.error(`failed: ${r}`);
      }
    }
    return console.log(`${a}: sent ${count.ok}, app removed ${count.gone}, failed ${count.failed} (of ${list.length})`);
  }
  console.log('usage: node notify.mjs list | send <item> <title> <body> | test <token> <title> <body>');
  process.exitCode = 1;
}

main(process.argv.slice(2)).catch((e) => {
  console.error(e.message);
  process.exitCode = 1;
});
