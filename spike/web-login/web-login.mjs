// 方案 A（已验证）：小米官方网页登录（手机号+短信验证码 / 密码）→ 换取 ssecurity + serviceToken
// → 用与扫码登录完全相同的签名 API 访问米家云。
//
// 关键点（实测 2026-12-15）：
//   1. 在 Edge 中打开 https://account.xiaomi.com/pass/serviceLogin?sid=mijia&_locale=zh_CN，
//      登录完成后浏览器会停在 https://sts.api.mijia.tech/mijia/sts。
//   2. 用“核心 cookie”（deviceId, passToken, cUserId, userId, uLocale）+ 浏览器 UA 请求
//      serviceLogin?_json=true&sid=mijia：不能带 serviceToken / passInfo / identity_session，
//      否则返回的是 psecurity 版响应、不含 ssecurity。
//   3. 用同一组核心 cookie GET 响应里的 location（sts.api.mijia.tech/mijia/sts），
//      返回 "ok" 并在 Set-Cookie 里下发 serviceToken（session cookie，浏览器关闭即失效，
//      但可用 passToken 重新走第 2、3 步刷新）。
//   4. 之后即可用 ua + ssecurity + serviceToken + cUserId + passToken 调米家 API。
import { chromium } from 'playwright-core';
import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { apiRequest } from '../mijia-protocol/src/client.mjs';

const here = path.dirname(fileURLToPath(import.meta.url));
const profileDir = path.join(here, '.edge-profile');
const authOut = path.resolve(here, '../mijia-protocol/.auth/auth.json');
const START = 'https://account.xiaomi.com/pass/serviceLogin?sid=mijia&_locale=zh_CN';
const PROBE = 'https://account.xiaomi.com/pass/serviceLogin?_json=true&sid=mijia&_locale=zh_CN';

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const mask = (v) => (!v ? '(empty)' : String(v).length <= 8 ? '****' : `${String(v).slice(0, 4)}****${String(v).slice(-2)}`);
const parsePassport = (t) => JSON.parse(String(t).replace('&&&START&&&', ''));

async function followLocation(url, cookieHeader, ua, jar) {
  let current = url;
  for (let hop = 0; hop < 8; hop++) {
    const res = await fetch(current, {
      headers: { 'User-Agent': ua, Cookie: cookieHeader, Accept: 'application/json,text/plain,*/*' },
      redirect: 'manual',
      signal: AbortSignal.timeout(15000),
    });
    for (const line of res.headers.getSetCookie ? res.headers.getSetCookie() : []) {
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

const ctx = await chromium.launchPersistentContext(profileDir, {
  channel: 'msedge',
  headless: false,
  viewport: { width: 1120, height: 860 },
  args: ['--no-first-run', '--no-default-browser-check'],
});
const page = ctx.pages()[0] ?? (await ctx.newPage());
await page.goto(START, { waitUntil: 'domcontentloaded', timeout: 60000 }).catch((err) => console.log('goto warning:', err.message));
const browserUa = await page.evaluate(() => navigator.userAgent);
console.log('页面:', await page.title(), '|', page.url().split('?')[0]);
console.log('>>> 请在弹出的 Edge 窗口完成小米账号登录（手机号 + 短信验证码 / 密码均可）。登录成功后不要操作窗口，脚本会自动继续。');

const cookieValue = (cookies, name, dom) =>
  (cookies.find((c) => c.name === name && dom && c.domain.includes(dom)) || cookies.find((c) => c.name === name))?.value;

const deadline = Date.now() + 9 * 60 * 1000;
let lastLog = 0;
let probeData = null;
let coreHeader = '';
while (Date.now() < deadline) {
  const cookies = await ctx.cookies();
  const corePairs = [
    ['deviceId', cookieValue(cookies, 'deviceId', 'xiaomi.com')],
    ['passToken', cookieValue(cookies, 'passToken', 'account.xiaomi.com')],
    ['cUserId', cookieValue(cookies, 'cUserId', 'account.xiaomi.com')],
    ['userId', cookieValue(cookies, 'userId', 'account.xiaomi.com')],
    ['uLocale', cookieValue(cookies, 'uLocale', 'xiaomi.com') || 'zh_CN'],
  ].filter(([, v]) => v !== undefined);
  if (corePairs.length === 5) {
    coreHeader = corePairs.map(([n, v]) => `${n}=${v}`).join('; ');
    try {
      const res = await fetch(PROBE, {
        headers: { 'User-Agent': browserUa, Cookie: coreHeader, Accept: 'application/json' },
        signal: AbortSignal.timeout(10000),
      });
      const d = parsePassport(await res.text());
      if (d.code === 0 && d.ssecurity && d.location) {
        probeData = d;
        break;
      }
    } catch {
      // transient error, retry
    }
  }
  if (Date.now() - lastLog > 15000) {
    lastLog = Date.now();
    console.log(`[..] 等待登录… 页面=${page.url().split('?')[0]} cookies=[${[...new Set(cookies.map((c) => c.name))].join(',')}]`);
  }
  await sleep(1500);
}

if (!probeData) {
  console.log('超时：未检测到登录成功。');
  await ctx.close();
  process.exit(2);
}
console.log('[3] 登录成功：serviceLogin 返回 code=0，含 ssecurity / passToken / nonce / location。');

const cookies = await ctx.cookies();
const jar = new Map();
for (const c of cookies.filter((c) => c.domain.includes('mijia.tech'))) jar.set(c.name, c.value);
const locUrl = new URL(probeData.location, 'https://account.xiaomi.com').toString();
const follow = await followLocation(locUrl, coreHeader, browserUa, jar);
console.log(`[4] 跟随 location: status=${follow.status} text=${JSON.stringify(follow.text.slice(0, 20))} serviceToken=${jar.has('serviceToken') ? '已获取' : '缺失'}`);
if (!jar.has('serviceToken')) {
  console.log('未拿到 serviceToken，终止。');
  await ctx.close();
  process.exit(3);
}

const auth = {
  ua: browserUa,
  ssecurity: probeData.ssecurity,
  userId: probeData.userId ?? cookieValue(cookies, 'userId', 'account.xiaomi.com'),
  passToken: probeData.passToken ?? cookieValue(cookies, 'passToken', 'account.xiaomi.com'),
  cUserId: probeData.cUserId ?? cookieValue(cookies, 'cUserId', 'account.xiaomi.com'),
  serviceToken: jar.get('serviceToken'),
  deviceId: cookieValue(cookies, 'deviceId', 'xiaomi.com') ?? crypto.randomBytes(8).toString('hex'),
  pass_o: cookieValue(cookies, 'pass_o', 'xiaomi.com') ?? crypto.randomBytes(8).toString('hex'),
  expireTime: Date.now() + 30 * 24 * 3600 * 1000,
  saveTime: Date.now(),
};
console.log('[5] 登录态摘要:', {
  userId: mask(auth.userId), cUserId: mask(auth.cUserId), serviceToken: mask(auth.serviceToken),
  passToken: mask(auth.passToken), ssecurity: mask(auth.ssecurity),
});

try {
  const result = await apiRequest(auth, '/v2/homeroom/gethome_merged', {
    fg: true, fetch_share: true, fetch_share_dev: true, fetch_cariot: true, limit: 300, app_ver: 7, plat_form: 0,
  });
  const homes = result.homelist || [];
  fs.mkdirSync(path.dirname(authOut), { recursive: true });
  fs.writeFileSync(authOut, JSON.stringify(auth, null, 2), { encoding: 'utf8', mode: 0o600 });
  console.log(`[6] ✅ API 验证成功：家庭数=${homes.length}（${homes.map((h) => h.name).join('、')}）`);
  console.log(`[7] 登录态已保存: ${authOut}（gitignored）`);
  console.log('    可继续: cd spike/mijia-protocol && node src/cli.mjs homes | devices | scenes | get <did> <siid> <piid>');
} catch (err) {
  console.log(`[6] ❌ API 调用失败: ${err.message} code=${err.code ?? ''}`);
}
await ctx.close();
