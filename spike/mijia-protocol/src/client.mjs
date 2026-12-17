// Clean-room Mijia cloud client (Node ESM spike).
// Protocol facts from public reverse-engineering notes; no GPL code copied.
import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import {
  b64,
  buildEncParams,
  decryptResponse,
  genNonce,
  signedNonce,
} from './crypto.mjs';

export const API_BASE = process.env.MIJIA_API_BASE || 'https://api.mijia.tech/app';
const LOGIN_URL = 'https://account.xiaomi.com/longPolling/loginUrl';
const SERVICE_LOGIN_URL =
  'https://account.xiaomi.com/pass/serviceLogin?_json=true&sid=mijia&_locale=zh_CN';
const LOCALE = 'zh_CN';
const AUTH_KEYS = [
  'ua', 'ssecurity', 'userId', 'cUserId', 'serviceToken', 'passToken',
  'deviceId', 'pass_o', 'psecurity', 'nonce', 'expireTime', 'saveTime',
];

// ---------- auth persistence ----------

export function loadAuth(file) {
  try {
    return JSON.parse(fs.readFileSync(file, 'utf8'));
  } catch {
    return {};
  }
}

export function saveAuth(file, auth) {
  const data = {};
  for (const key of AUTH_KEYS) if (auth[key] !== undefined) data[key] = auth[key];
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, JSON.stringify(data, null, 2), { encoding: 'utf8', mode: 0o600 });
}

// ---------- cookies ----------

class CookieJar {
  constructor(init = {}) {
    this.map = new Map(Object.entries(init));
  }

  header() {
    return [...this.map].map(([k, v]) => `${k}=${v}`).join('; ');
  }

  absorb(res) {
    const lines = typeof res.headers.getSetCookie === 'function' ? res.headers.getSetCookie() : [];
    for (const line of lines) {
      const pair = line.split(';', 1)[0];
      const idx = pair.indexOf('=');
      if (idx > 0) this.map.set(pair.slice(0, idx).trim(), pair.slice(idx + 1).trim());
    }
  }
}

async function fetchWithJar(url, { method = 'GET', headers = {}, body, jar, timeoutMs = 15000 } = {}) {
  let currentUrl = url;
  let currentMethod = method;
  let currentBody = body;
  for (let hop = 0; hop < 10; hop++) {
    const merged = { ...headers };
    if (jar) merged.Cookie = jar.header();
    const res = await fetch(currentUrl, {
      method: currentMethod,
      headers: merged,
      body: currentBody,
      redirect: 'manual',
      signal: AbortSignal.timeout(timeoutMs),
    });
    if (jar) jar.absorb(res);
    if ([301, 302, 303, 307, 308].includes(res.status)) {
      const location = res.headers.get('location');
      if (!location) return res;
      currentUrl = new URL(location, currentUrl).toString();
      if (res.status === 303) {
        currentMethod = 'GET';
        currentBody = undefined;
      }
      continue;
    }
    return res;
  }
  throw new Error('too many redirects');
}

// ---------- identity / headers ----------

function randomChars(n, alphabet) {
  const bytes = crypto.randomBytes(n);
  let out = '';
  for (let i = 0; i < n; i++) out += alphabet[bytes[i] % alphabet.length];
  return out;
}

export function ensureIdentity(auth) {
  if (!auth.pass_o) {
    auth.pass_o = crypto.randomBytes(8).toString('hex');
  }
  if (!auth.deviceId) {
    auth.deviceId = randomChars(16, '0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ_-');
  }
  if (!auth.ua) {
    const hex = (n) => randomChars(n, '0123456789ABCDEF');
    const id1 = hex(40);
    const id2 = hex(32);
    const id3 = hex(32);
    const id4 = hex(40);
    auth.ua =
      `Android-15-11.0.701-Xiaomi-23046RP50C-OS2.0.212.0.VMYCNXM-${id1}-CN-${id3}-${id2}` +
      `-SmartHome-MI_APP_STORE-${id1}|${id4}|${auth.pass_o}-64`;
  }
  return auth;
}

function passportHeaders(auth) {
  return {
    'User-Agent': auth.ua,
    'Accept-Encoding': 'gzip',
    'Content-Type': 'application/x-www-form-urlencoded',
    Connection: 'keep-alive',
  };
}

function apiHeaders(auth) {
  const offset = -new Date().getTimezoneOffset();
  const sign = offset >= 0 ? '+' : '-';
  const abs = Math.abs(offset);
  const timezone = `GMT${sign}${String(Math.floor(abs / 60)).padStart(2, '0')}:${String(abs % 60).padStart(2, '0')}`;
  const timezoneId = Intl.DateTimeFormat().resolvedOptions().timeZone || 'Asia/Shanghai';
  const cookie = [
    `cUserId=${auth.cUserId}`,
    `yetAnotherServiceToken=${auth.serviceToken}`,
    `serviceToken=${auth.serviceToken}`,
    `timezone_id=${timezoneId}`,
    `timezone=${timezone}`,
    'is_daylight=0',
    'dst_offset=0',
    'channel=MI_APP_STORE',
    'countryCode=CN',
    `PassportDeviceId=${auth.deviceId}`,
    `locale=${LOCALE}`,
  ].join('; ');
  return {
    'User-Agent': auth.ua,
    'accept-encoding': 'identity',
    'Content-Type': 'application/x-www-form-urlencoded',
    'miot-accept-encoding': 'GZIP',
    'miot-encrypt-algorithm': 'ENCRYPT-RC4',
    'x-xiaomi-protocal-flag-cli': 'PROTOCAL-HTTP2',
    Cookie: cookie,
  };
}

function parsePassport(text) {
  return JSON.parse(String(text).replace('&&&START&&&', ''));
}

// ---------- login ----------

async function getLocation(auth) {
  ensureIdentity(auth);
  const jar = new CookieJar({
    deviceId: auth.deviceId,
    pass_o: auth.pass_o,
    passToken: auth.passToken || '',
    userId: auth.userId || '',
    cUserId: auth.cUserId || '',
    uLocale: LOCALE,
  });
  const res = await fetchWithJar(SERVICE_LOGIN_URL, { headers: passportHeaders(auth), jar });
  const data = parsePassport(await res.text());
  const location = data.location;
  if (!location) throw new Error(`serviceLogin failed: code=${data.code} desc=${data.desc || ''}`);
  if (data.code === 0) {
    const r = await fetchWithJar(location, { headers: passportHeaders(auth), jar });
    const text = await r.text();
    if (r.status === 200 && text === 'ok') {
      for (const [k, v] of jar.map) auth[k] = v;
      auth.ssecurity = data.ssecurity;
      return { code: 0, message: '刷新Token成功' };
    }
  }
  const out = {};
  for (const [k, v] of new URL(location).searchParams) out[k] = v;
  return out;
}

/** Step 1: get QR login data, or `{refreshed:true}` when the stored token is still valid. */
export async function qrBegin(auth) {
  const loc = await getLocation(auth);
  if (loc.code === 0) return { refreshed: true };
  const params = new URLSearchParams({
    ...loc,
    theme: '',
    bizDeviceType: '',
    _hasLogo: 'false',
    _qrsize: '240',
    _dc: String(Date.now()),
  });
  const url = `${LOGIN_URL}?${params.toString()}`;
  const res = await fetch(url, { headers: passportHeaders(auth), signal: AbortSignal.timeout(15000) });
  const data = parsePassport(await res.text());
  if ((data.code ?? 0) !== 0) throw new Error(data.desc || `二维码获取失败 (${data.code})`);
  if (!data.loginUrl || !data.lp) throw new Error('二维码响应缺少 loginUrl / lp');
  return data;
}

/** Step 2: long-poll until the QR is scanned; updates `auth` in place. */
export async function qrComplete(auth, loginData) {
  const jar = new CookieJar();
  let lpData;
  try {
    const res = await fetchWithJar(loginData.lp, {
      headers: passportHeaders(auth),
      jar,
      timeoutMs: 120000,
    });
    lpData = parsePassport(await res.text());
  } catch (err) {
    if (err?.name === 'TimeoutError' || err?.name === 'AbortError') {
      throw new Error('等待扫码超时，请重试');
    }
    throw err;
  }
  if ((lpData.code ?? 0) !== 0) throw new Error(lpData.desc || `登录失败 (${lpData.code})`);
  for (const key of ['psecurity', 'nonce', 'ssecurity', 'passToken', 'userId', 'cUserId']) {
    if (lpData[key] !== undefined) auth[key] = lpData[key];
  }
  const cb = await fetchWithJar(lpData.location, { headers: passportHeaders(auth), jar });
  await cb.text();
  for (const [k, v] of jar.map) auth[k] = v;
  auth.expireTime = Date.now() + 30 * 24 * 3600 * 1000;
  auth.saveTime = Date.now();
  return auth;
}

// ---------- cloud API ----------

export async function apiRequest(auth, uri, data, { baseUrl = API_BASE, timeoutMs = 15000 } = {}) {
  const nonce = genNonce();
  const signed = signedNonce(auth.ssecurity, nonce);
  const fields = buildEncParams(
    uri,
    'POST',
    signed,
    nonce,
    { data: JSON.stringify(data) },
    auth.ssecurity,
  );
  const body = new URLSearchParams(fields).toString();
  const res = await fetch(baseUrl + uri, {
    method: 'POST',
    headers: apiHeaders(auth),
    body,
    signal: AbortSignal.timeout(timeoutMs),
  });
  const text = await res.text();
  let payload;
  try {
    payload = JSON.parse(text);
  } catch {
    payload = JSON.parse(decryptResponse(auth.ssecurity, nonce, text));
  }
  if ((payload.code ?? 0) !== 0 || !('result' in payload)) {
    const error = new Error(payload.message || payload.desc || `API error (${payload.code})`);
    error.code = payload.code;
    throw error;
  }
  return payload.result;
}

async function probeToken(auth) {
  if (!auth.ssecurity || !auth.serviceToken || !auth.userId || !auth.cUserId || !auth.ua) return false;
  try {
    await apiRequest(auth, '/v2/message/v2/check_new_msg', {
      begin_at: Math.floor(Date.now() / 1000) - 3600,
    });
    return true;
  } catch {
    return false;
  }
}

let availableCache = null;

/** Probe token (60s cache); on failure tries the silent serviceToken refresh. */
export async function ensureSession(auth) {
  ensureIdentity(auth);
  if (availableCache && availableCache.userId === auth.userId && Date.now() - availableCache.at < 60000) {
    return;
  }
  if (await probeToken(auth)) {
    availableCache = { userId: auth.userId, at: Date.now() };
    return;
  }
  const loc = await getLocation(auth);
  if (!(loc.code === 0 && loc.message === '刷新Token成功')) {
    throw new Error('登录已过期，请重新扫码登录');
  }
  if (!(await probeToken(auth))) throw new Error('登录已过期，请重新扫码登录');
  availableCache = { userId: auth.userId, at: Date.now() };
}

export async function getHomes(auth) {
  await ensureSession(auth);
  const result = await apiRequest(auth, '/v2/homeroom/gethome_merged', {
    fg: true, fetch_share: true, fetch_share_dev: true, fetch_cariot: true,
    limit: 300, app_ver: 7, plat_form: 0,
  });
  return result.homelist || [];
}

function ownerUid(homes, homeId) {
  const home = homes.find((h) => String(h.id) === String(homeId));
  if (!home) throw new Error(`未找到 home_id=${homeId}`);
  return home.uid;
}

export async function getHomeDevices(auth, home, homes) {
  const devices = [];
  let startDid = '';
  for (let page = 0; page < 50; page++) {
    const result = await apiRequest(auth, '/home/home_device_list', {
      home_owner: home.uid ?? ownerUid(homes, home.id),
      home_id: Number(home.id),
      limit: 200,
      start_did: startDid,
      get_split_device: true,
      support_smart_home: true,
      get_cariot_device: true,
      get_third_device: true,
    });
    if (!result?.device_info?.length) break;
    devices.push(
      ...result.device_info.map((d) => ({
        ...d,
        // 云端列表里的在线字段叫 isOnline；统一成 online 供上层使用
        online: Boolean(d.isOnline ?? d.online),
        home_id: String(home.id),
      })),
    );
    startDid = result.max_did || '';
    if (!result.has_more || !startDid) break;
  }
  return devices;
}

export async function getDevices(auth) {
  const homes = await getHomes(auth);
  const devices = [];
  for (const home of homes) {
    devices.push(...(await getHomeDevices(auth, home, homes)));
  }
  return { homes, devices };
}

export async function getProps(auth, params) {
  await ensureSession(auth);
  const list = Array.isArray(params) ? params : [params];
  const result = await apiRequest(auth, '/miotspec/prop/get', { params: list, datasource: 1 });
  return Array.isArray(params) ? result : result[0];
}

export async function setProps(auth, params) {
  await ensureSession(auth);
  const list = Array.isArray(params) ? params : [params];
  const result = await apiRequest(auth, '/miotspec/prop/set', { params: list });
  return Array.isArray(params) ? result : result[0];
}

export async function getScenes(auth, homeId = null) {
  const homes = await getHomes(auth);
  const list = homeId ? [homes.find((h) => String(h.id) === String(homeId))] : homes;
  const scenes = [];
  for (const home of list) {
    if (!home) continue;
    const result = await apiRequest(
      auth,
      '/appgateway/miot/appsceneservice/AppSceneService/GetSimpleSceneList',
      { app_version: 12, get_type: 2, home_id: String(home.id), owner_uid: home.uid },
    );
    for (const scene of result?.manual_scene_info_list || []) {
      scenes.push({ ...scene, home_id: String(home.id), home_name: home.name || '' });
    }
  }
  return scenes;
}
