// Reuse the logged-in Edge profile to obtain ssecurity (core cookie probe) and then follow the
// returned `location` to obtain a fresh serviceToken cookie. Saves candidate auth for API debugging.
import { chromium } from 'playwright-core';
import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const profileDir = path.join(here, '.edge-profile');
const authOut = path.resolve(here, '../mijia-protocol/.auth/web-auth.json');
const PROBE = 'https://account.xiaomi.com/pass/serviceLogin?_json=true&sid=mijia&_locale=zh_CN';
const parsePassport = (t) => JSON.parse(String(t).replace('&&&START&&&', ''));

async function fetchJar(url, cookieHeader, ua, jar) {
  let current = url;
  for (let hop = 0; hop < 8; hop++) {
    const res = await fetch(current, {
      headers: { 'User-Agent': ua, Cookie: cookieHeader, Accept: 'application/json,text/plain,*/*' },
      redirect: 'manual',
      signal: AbortSignal.timeout(15000),
    });
    const lines = res.headers.getSetCookie ? res.headers.getSetCookie() : [];
    for (const line of lines) {
      const pair = line.split(';', 1)[0];
      const idx = pair.indexOf('=');
      if (idx > 0) jar.set(pair.slice(0, idx).trim(), pair.slice(idx + 1).trim());
    }
    if ([301, 302, 303, 307, 308].includes(res.status)) {
      const loc = res.headers.get('location');
      if (!loc) return { status: res.status, text: '' };
      current = new URL(loc, current).toString();
      continue;
    }
    return { status: res.status, text: await res.text() };
  }
  return { status: 0, text: 'too many redirects' };
}

const ctx = await chromium.launchPersistentContext(profileDir, { channel: 'msedge', headless: true });
const page = ctx.pages()[0] ?? (await ctx.newPage());
const cookies = await ctx.cookies();
const pick = (name, dom) => (cookies.find((c) => c.name === name && dom && c.domain.includes(dom)) || cookies.find((c) => c.name === name))?.value;
const core = [
  ['deviceId', pick('deviceId', 'xiaomi.com')],
  ['passToken', pick('passToken', 'account.xiaomi.com')],
  ['cUserId', pick('cUserId', 'account.xiaomi.com')],
  ['userId', pick('userId', 'account.xiaomi.com')],
  ['uLocale', pick('uLocale', 'xiaomi.com') || 'zh_CN'],
].filter(([, v]) => v !== undefined).map(([n, v]) => `${n}=${v}`).join('; ');
const ua = await page.evaluate(() => navigator.userAgent).catch(() => 'Mozilla/5.0');

const res = await fetch(PROBE, { headers: { 'User-Agent': ua, Cookie: core, Accept: 'application/json' }, signal: AbortSignal.timeout(10000) });
const d = parsePassport(await res.text());
console.log('probe:', JSON.stringify({ code: d.code, result: d.result, hasSsecurity: Boolean(d.ssecurity), hasLocation: Boolean(d.location), keys: Object.keys(d).join(',') }));
if (!d.ssecurity || !d.location) { console.log('abort: missing ssecurity/location'); await ctx.close(); process.exit(1); }

const jar = new Map();
for (const c of cookies.filter((c) => c.domain.includes('mijia.tech'))) jar.set(c.name, c.value);
const locUrl = new URL(d.location, 'https://account.xiaomi.com').toString();
const follow = await fetchJar(locUrl, core, ua, jar);
console.log('follow location:', follow.status, 'text=', JSON.stringify(follow.text.slice(0, 60)), 'jar names=', [...jar.keys()].join(','));

const auth = {
  ua,
  ssecurity: d.ssecurity,
  userId: d.userId ?? pick('userId', 'account.xiaomi.com'),
  passToken: d.passToken ?? pick('passToken', 'account.xiaomi.com'),
  cUserId: d.cUserId ?? pick('cUserId', 'account.xiaomi.com'),
  serviceToken: jar.get('serviceToken') ?? pick('serviceToken', 'mijia.tech'),
  deviceId: pick('deviceId', 'xiaomi.com') ?? crypto.randomBytes(8).toString('hex'),
  pass_o: pick('pass_o', 'xiaomi.com') ?? crypto.randomBytes(8).toString('hex'),
  expireTime: Date.now() + 30 * 24 * 3600 * 1000,
  saveTime: Date.now(),
};
fs.mkdirSync(path.dirname(authOut), { recursive: true });
fs.writeFileSync(authOut, JSON.stringify(auth, null, 2), { encoding: 'utf8', mode: 0o600 });
console.log('saved ->', authOut, '| fields:', { userId: Boolean(auth.userId), cUserId: Boolean(auth.cUserId), serviceToken: Boolean(auth.serviceToken), passToken: Boolean(auth.passToken), ssecurity: Boolean(auth.ssecurity), deviceIdLen: auth.deviceId?.length });
await ctx.close();
