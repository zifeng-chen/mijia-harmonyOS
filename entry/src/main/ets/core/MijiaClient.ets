// Clean-room Mijia cloud client for HarmonyOS (ArkTS).
// Ported from spike/mijia-protocol/src/client.mjs which was verified against a real account.
import { fileIo } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import {
  ApiError,
  AuthData,
  DeviceDetail,
  DeviceInfo,
  QrLoginTicket,
  RawDevice,
  RawGetHomeDeviceList,
  RawHome,
  RawHomeMergedResult,
  RawPropResult,
  RawScene,
  RawSceneListResult,
  SceneInfo,
  SpecAction,
  SpecProp,
} from './Models';
import { httpGet, httpPost, HttpResult } from './Http';
import {
  buildEncParams,
  decryptResponse,
  genNonce,
  randomBytes,
  randomHex,
  signedNonce,
} from './Crypto';
import { MiotSpecRepository } from './MiotSpec';
import {
  asNumber,
  findActionByName,
  formatMetricsText,
  isCamera,
  isLight,
  isStatusCandidate,
  metricProps,
  prepareDeviceCards,
  supportsCardPower,
} from './DeviceControls';

const API_BASE = 'https://api.mijia.tech/app';
const SERVICE_LOGIN_URL = 'https://account.xiaomi.com/pass/serviceLogin?_json=true&sid=mijia&_locale=zh_CN';
const QR_LOGIN_URL = 'https://account.xiaomi.com/longPolling/loginUrl';
const PASSPORT_PREFIX = '&&&START&&&';
const MAX_BATCH = 15;
const COOKIE_ATTRS: string[] = [
  'path', 'domain', 'expires', 'max-age', 'samesite', 'secure', 'httponly', 'priority', 'version', 'comment',
];

export class DeviceAddress {
  hardwareDid: string = '';
  siid: number = 0;
}

export class PowerTarget {
  deviceDid: string = '';
  hardwareDid: string = '';
  siid: number = 0;
  piid: number = 0;
}

export class DevicePropsView {
  hardwareDid: string = '';
  siid: number = 0;
  props: SpecProp[] = [];
  actions: SpecAction[] = [];
}

interface ServiceLoginResult {
  code?: number;
  ssecurity?: string;
  passToken?: string;
  location?: string;
  nonce?: string;
  userId?: string;
  cUserId?: string;
  psecurity?: string;
  desc?: string;
  description?: string;
}

interface QrTicketResponse {
  code?: number;
  desc?: string;
  description?: string;
  loginUrl?: string;
  qr?: string;
  lp?: string;
}

interface ApiEnvelope {
  code?: number;
  message?: string;
  desc?: string;
  result?: Object;
}

interface PropQuery {
  did: string;
  siid: number;
  piid: number;
}

interface PropSetQuery {
  did: string;
  siid: number;
  piid: number;
  value: Object;
}

interface MetricRef {
  did: string;
  metric: string;
}

export function splitDid(did: string): DeviceAddress {
  const addr = new DeviceAddress();
  addr.hardwareDid = did;
  addr.siid = 0;
  const idx = did.lastIndexOf('.s');
  if (idx > 0) {
    const suffix = did.substring(idx + 2);
    if (/^[0-9]+$/.test(suffix)) {
      addr.hardwareDid = did.substring(0, idx);
      addr.siid = Number(suffix);
    }
  }
  return addr;
}

function encodeForm(params: Map<string, string>): string {
  const parts: string[] = [];
  params.forEach((value: string, key: string) => {
    parts.push(`${encodeURIComponent(key)}=${encodeURIComponent(value)}`);
  });
  return parts.join('&');
}

export class MijiaClient {
  private filesDir: string;
  private cacheDir: string;
  private availableAt: number = 0;
  private availableUser: string = '';
  private qrPendingAuth: AuthData | null = null;
  private qrSession: number = 0;
  auth: AuthData | null = null;
  specs: MiotSpecRepository = new MiotSpecRepository();

  constructor(filesDir: string, cacheDir: string) {
    this.filesDir = filesDir;
    this.cacheDir = cacheDir;
  }

  getFilesDir(): string {
    return this.filesDir;
  }

  getCacheDir(): string {
    return this.cacheDir;
  }

  // ---------- auth persistence ----------

  private authPath(): string {
    return `${this.filesDir}/auth.json`;
  }

  loadAuth(): boolean {
    try {
      if (!fileIo.accessSync(this.authPath())) {
        return false;
      }
      const text = fileIo.readTextSync(this.authPath());
      const parsed = JSON.parse(text) as AuthData;
      if (!parsed.ssecurity || !parsed.serviceToken || !parsed.userId || !parsed.cUserId || !parsed.passToken) {
        return false;
      }
      if (!parsed.uLocale) {
        parsed.uLocale = 'zh_CN';
      }
      this.auth = parsed;
      return true;
    } catch (e) {
      return false;
    }
  }

  saveAuth(): void {
    const auth = this.auth;
    if (!auth) {
      return;
    }
    const text = JSON.stringify(auth);
    const file = fileIo.openSync(this.authPath(),
      fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
    fileIo.writeSync(file.fd, text);
    fileIo.closeSync(file);
  }

  clearAuth(): void {
    this.auth = null;
    this.availableAt = 0;
    this.availableUser = '';
    try {
      fileIo.unlinkSync(this.authPath());
    } catch (e) {
      // ignore
    }
  }

  // ---------- headers ----------

  private apiHeaders(auth: AuthData): Record<string, string> {
    const cookie = `cUserId=${auth.cUserId}; yetAnotherServiceToken=${auth.serviceToken}; ` +
      `serviceToken=${auth.serviceToken}; timezone_id=Asia/Shanghai; timezone=GMT+08:00; ` +
      `is_daylight=0; dst_offset=0; channel=MI_APP_STORE; countryCode=CN; ` +
      `PassportDeviceId=${auth.deviceId}; locale=${auth.uLocale}`;
    const headers: Record<string, string> = {
      'User-Agent': auth.ua,
      'accept-encoding': 'identity',
      'Content-Type': 'application/x-www-form-urlencoded',
      'miot-accept-encoding': 'GZIP',
      'miot-encrypt-algorithm': 'ENCRYPT-RC4',
      'x-xiaomi-protocal-flag-cli': 'PROTOCAL-HTTP2',
      'Cookie': cookie,
    };
    return headers;
  }

  private coreCookie(auth: AuthData): string {
    return `deviceId=${auth.deviceId}; passToken=${auth.passToken}; cUserId=${auth.cUserId}; ` +
      `userId=${auth.userId}; uLocale=${auth.uLocale || 'zh_CN'}`;
  }

  private parsePassport(text: string): string {
    if (text.startsWith(PASSPORT_PREFIX)) {
      return text.substring(PASSPORT_PREFIX.length);
    }
    return text;
  }

  private parseServiceToken(setCookie: string | undefined): string {
    if (setCookie === undefined || setCookie.length === 0) {
      return '';
    }
    const match = setCookie.match(/serviceToken=([^;,\s]+)/);
    if (match !== null && match.length > 1) {
      let value = match[1];
      if (value.startsWith('"') && value.endsWith('"') && value.length >= 2) {
        value = value.substring(1, value.length - 1);
      }
      return value;
    }
    return '';
  }

  // ---------- session / token ----------

  async apiRequest(uri: string, data: Object, timeoutMs: number = 15000): Promise<Object> {
    const auth = this.auth;
    if (!auth) {
      throw new ApiError('尚未登录', -401);
    }
    const nonce = genNonce(Date.now());
    const signed = await signedNonce(auth.ssecurity, nonce);
    const dataJson = JSON.stringify(data);
    const fields = await buildEncParams(uri, 'POST', signed, nonce, dataJson, auth.ssecurity);
    const res: HttpResult = await httpPost(API_BASE + uri, this.apiHeaders(auth), encodeForm(fields), 8000, timeoutMs);
    let payloadText = res.body;
    let parsedOk = true;
    try {
      JSON.parse(payloadText);
    } catch (e) {
      parsedOk = false;
    }
    if (!parsedOk) {
      payloadText = await decryptResponse(auth.ssecurity, nonce, payloadText, this.cacheDir);
    }
    let env: ApiEnvelope;
    try {
      env = JSON.parse(payloadText) as ApiEnvelope;
    } catch (e) {
      const snippet = payloadText.length > 100 ? payloadText.substring(0, 100) : payloadText;
      throw new ApiError(`响应解析失败（HTTP ${res.status}）：${snippet}`, -1);
    }
    const code = env.code ?? 0;
    if (res.status !== 200) {
      const msg = env.message ?? env.desc ?? `HTTP ${res.status}`;
      throw new ApiError(`HTTP ${res.status}：${msg}`, code !== 0 ? code : res.status);
    }
    if (code !== 0 || env.result === undefined || env.result === null) {
      const message = env.message ?? env.desc ?? `接口错误（${code}）`;
      throw new ApiError(message, code);
    }
    return env.result;
  }

  /** Returns '' on success, otherwise a short sanitized description of the failure. */
  private async probeTokenDetail(auth: AuthData): Promise<string> {
    try {
      const body: Record<string, Object> = { 'begin_at': Math.floor(Date.now() / 1000) - 3600 };
      await this.apiRequest('/v2/message/v2/check_new_msg', body, 10000);
      return '';
    } catch (e) {
      const err = e as Error;
      if (e instanceof ApiError) {
        const apiErr = e as ApiError;
        return `${apiErr.message}（code ${apiErr.code}）`;
      }
      return `${err.name}: ${err.message}`;
    }
  }

  private async probeToken(auth: AuthData): Promise<boolean> {
    const detail = await this.probeTokenDetail(auth);
    return detail.length === 0;
  }

  private async serviceLoginProbe(auth: AuthData, cookie: string): Promise<ServiceLoginResult> {
    const headers: Record<string, string> = {
      'User-Agent': auth.ua,
      'Cookie': cookie,
      'Accept': 'application/json',
    };
    const res = await httpGet(SERVICE_LOGIN_URL, headers, 10000, 15000);
    const text = this.parsePassport(res.body);
    return JSON.parse(text) as ServiceLoginResult;
  }

  private async followLocationForToken(auth: AuthData, location: string, cookie: string): Promise<string> {
    const url = location.startsWith('http') ? location : `https://account.xiaomi.com${location}`;
    const headers: Record<string, string> = {
      'User-Agent': auth.ua,
      'Cookie': cookie,
      'Accept': 'application/json,text/plain,*/*',
    };
    const res = await httpGet(url, headers, 10000, 15000);
    return this.parseServiceToken(res.headers.get('set-cookie'));
  }

  private async refreshServiceToken(auth: AuthData): Promise<boolean> {
    try {
      const cookie = this.coreCookie(auth);
      const login = await this.serviceLoginProbe(auth, cookie);
      if (login.code !== 0 || !login.ssecurity || !login.location) {
        return false;
      }
      auth.ssecurity = login.ssecurity;
      if (login.passToken) {
        auth.passToken = login.passToken;
      }
      if (login.userId) {
        auth.userId = login.userId;
      }
      if (login.cUserId) {
        auth.cUserId = login.cUserId;
      }
      const token = await this.followLocationForToken(auth, login.location, cookie);
      if (token.length === 0) {
        return false;
      }
      auth.serviceToken = token;
      return true;
    } catch (e) {
      return false;
    }
  }

  async ensureSession(): Promise<AuthData> {
    const auth = this.auth;
    if (!auth) {
      throw new ApiError('尚未登录', -401);
    }
    if (this.availableUser === auth.userId && this.availableAt > 0 &&
      Date.now() - this.availableAt < 60000) {
      return auth;
    }
    if (await this.probeToken(auth)) {
      this.availableAt = Date.now();
      this.availableUser = auth.userId;
      return auth;
    }
    const refreshed = await this.refreshServiceToken(auth);
    if (!refreshed || !(await this.probeToken(auth))) {
      this.clearAuth();
      throw new ApiError('登录已过期，请重新登录', -401);
    }
    this.availableAt = Date.now();
    this.availableUser = auth.userId;
    this.saveAuth();
    return auth;
  }

  /**
   * Exchanges cookies captured from the official Xiaomi web login (ArkWeb) for
   * ssecurity + serviceToken. Mirrors the verified Node flow.
   */
  async exchangeWebCookies(cookieJar: Map<string, string>, ua: string): Promise<AuthData> {
    const get = (name: string): string => cookieJar.get(name) ?? '';
    const auth = new AuthData();
    auth.ua = ua.length > 0 ? ua :
      'Mozilla/5.0 (HarmonyOS) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/132.0.0.0 Safari/537.36';
    auth.deviceId = get('deviceId') || randomHex(8);
    auth.passToken = get('passToken');
    auth.cUserId = get('cUserId');
    auth.userId = get('userId');
    auth.uLocale = get('uLocale') || 'zh_CN';
    auth.pass_o = get('pass_o') || randomHex(8);
    if (auth.passToken.length === 0 || auth.cUserId.length === 0 || auth.userId.length === 0) {
      throw new ApiError('未读到小米账号登录态，请重新登录', -1);
    }
    const cookie = this.coreCookie(auth);
    const login = await this.serviceLoginProbe(auth, cookie);
    if (login.code !== 0 || !login.ssecurity || !login.location) {
      throw new ApiError(`登录验证失败（${login.code ?? -1}）`, login.code ?? -1);
    }
    auth.ssecurity = login.ssecurity;
    if (login.passToken) {
      auth.passToken = login.passToken;
    }
    if (login.userId) {
      auth.userId = login.userId;
    }
    if (login.cUserId) {
      auth.cUserId = login.cUserId;
    }
    const freshToken = await this.followLocationForToken(auth, login.location, cookie);
    const tokens: string[] = [];
    if (freshToken.length > 0) {
      tokens.push(freshToken);
    }
    const browserToken = get('serviceToken');
    if (browserToken.length > 0 && browserToken !== freshToken) {
      tokens.push(browserToken);
    }
    if (tokens.length === 0) {
      throw new ApiError('未能获取米家服务令牌，请重试', -1);
    }
    auth.expireTime = Date.now() + 30 * 24 * 3600 * 1000;
    auth.saveTime = Date.now();
    this.auth = auth;
    let lastDetail = '';
    let ok = false;
    for (let i = 0; i < tokens.length; i++) {
      auth.serviceToken = tokens[i];
      const detail = await this.probeTokenDetail(auth);
      if (detail.length === 0) {
        ok = true;
        break;
      }
      lastDetail = detail;
      hilog.warn(0x0000, 'MijiaLogin', 'probe failed token#%{public}d len=%{public}d detail=%{public}s',
        i, tokens[i].length, detail);
    }
    if (!ok) {
      // One more attempt: refresh the serviceToken from passToken and probe again.
      if (await this.refreshServiceToken(auth)) {
        const detail = await this.probeTokenDetail(auth);
        if (detail.length === 0) {
          ok = true;
        } else {
          lastDetail = detail;
        }
      }
    }
    if (!ok) {
      hilog.warn(0x0000, 'MijiaLogin', 'exchange failed tokens=%{public}d uaLen=%{public}d detail=%{public}s',
        tokens.length, auth.ua.length, lastDetail);
      this.clearAuth();
      throw new ApiError(`登录后接口验证失败：${lastDetail}`, -1);
    }
    this.availableAt = Date.now();
    this.availableUser = auth.userId;
    this.saveAuth();
    return auth;
  }

  // ---------- QR login (tablet / PC) ----------

  private randomChars(n: number, alphabet: string): string {
    const bytes = randomBytes(n);
    let out = '';
    for (let i = 0; i < n; i++) {
      out += alphabet.charAt(bytes[i] % alphabet.length);
    }
    return out;
  }

  /** Builds the same style of Android app identity that mijiaAPI/QR login uses. */
  private ensureQrIdentity(auth: AuthData): void {
    if (auth.pass_o.length === 0) {
      auth.pass_o = this.randomChars(16, '0123456789abcdef');
    }
    if (auth.deviceId.length === 0) {
      auth.deviceId = this.randomChars(16,
        '0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ_-');
    }
    if (auth.ua.length === 0) {
      const id1 = this.randomChars(40, '0123456789ABCDEF');
      const id2 = this.randomChars(32, '0123456789ABCDEF');
      const id3 = this.randomChars(32, '0123456789ABCDEF');
      const id4 = this.randomChars(40, '0123456789ABCDEF');
      auth.ua = `Android-15-11.0.701-Xiaomi-23046RP50C-OS2.0.212.0.VMYCNXM-${id1}-CN-${id3}-${id2}` +
        `-SmartHome-MI_APP_STORE-${id1}|${id4}|${auth.pass_o}-64`;
    }
  }

  private passportHeaders(auth: AuthData): Record<string, string> {
    const headers: Record<string, string> = {
      'User-Agent': auth.ua,
      'Accept-Encoding': 'identity',
      'Content-Type': 'application/x-www-form-urlencoded',
      'Connection': 'keep-alive',
    };
    return headers;
  }

  private decodeComponent(text: string): string {
    try {
      return decodeURIComponent(text.split('+').join(' '));
    } catch (e) {
      return text;
    }
  }

  private parseQueryParams(url: string): Map<string, string> {
    const out = new Map<string, string>();
    const qIndex = url.indexOf('?');
    if (qIndex < 0) {
      return out;
    }
    let query = url.substring(qIndex + 1);
    const hashIndex = query.indexOf('#');
    if (hashIndex >= 0) {
      query = query.substring(0, hashIndex);
    }
    const parts = query.split('&');
    for (let i = 0; i < parts.length; i++) {
      const part = parts[i];
      if (part.length === 0) {
        continue;
      }
      const eq = part.indexOf('=');
      if (eq < 0) {
        out.set(this.decodeComponent(part), '');
      } else {
        out.set(this.decodeComponent(part.substring(0, eq)), this.decodeComponent(part.substring(eq + 1)));
      }
    }
    return out;
  }

  private buildQuery(params: Map<string, string>): string {
    const parts: string[] = [];
    params.forEach((value: string, key: string) => {
      parts.push(`${encodeURIComponent(key)}=${encodeURIComponent(value)}`);
    });
    return parts.join('&');
  }

  private absorbSetCookies(header: string | undefined, jar: Map<string, string>): void {
    if (header === undefined || header.length === 0) {
      return;
    }
    const re = /([A-Za-z0-9_\-]+)=([^;,]*)/g;
    let match: RegExpExecArray | null = re.exec(header);
    while (match !== null) {
      const name = match[1];
      const value = match[2];
      if (COOKIE_ATTRS.indexOf(name.toLowerCase()) < 0) {
        jar.set(name, value);
      }
      match = re.exec(header);
    }
  }

  /**
   * Starts a QR login: returns the login URL to render as a QR code plus the
   * long-polling URL. Requires calling qrComplete() afterwards.
   */
  async qrBegin(): Promise<QrLoginTicket> {
    const auth = new AuthData();
    auth.uLocale = 'zh_CN';
    this.ensureQrIdentity(auth);
    const cookie = `deviceId=${auth.deviceId}; pass_o=${auth.pass_o}; passToken=; userId=; cUserId=; uLocale=zh_CN;`;
    const headers = this.passportHeaders(auth);
    headers['Cookie'] = cookie;
    const res = await httpGet(SERVICE_LOGIN_URL, headers, 10000, 15000);
    const svc = JSON.parse(this.parsePassport(res.body)) as ServiceLoginResult;
    if (!svc.location) {
      throw new ApiError(svc.desc ?? svc.description ?? `获取登录入口失败（${svc.code ?? -1}）`, svc.code ?? -1);
    }
    const params = this.parseQueryParams(svc.location);
    params.set('theme', '');
    params.set('bizDeviceType', '');
    params.set('_hasLogo', 'false');
    params.set('_qrsize', '240');
    params.set('_dc', `${Date.now()}`);
    const url = `${QR_LOGIN_URL}?${this.buildQuery(params)}`;
    const res2 = await httpGet(url, this.passportHeaders(auth), 10000, 15000);
    const ticket = JSON.parse(this.parsePassport(res2.body)) as QrTicketResponse;
    const code = ticket.code ?? 0;
    if (code !== 0) {
      throw new ApiError(ticket.desc ?? ticket.description ?? `二维码获取失败（${code}）`, code);
    }
    if (!ticket.loginUrl || !ticket.lp) {
      throw new ApiError('二维码响应缺少 loginUrl / lp', -1);
    }
    this.qrPendingAuth = auth;
    this.qrSession++;
    const out = new QrLoginTicket();
    out.loginUrl = ticket.loginUrl;
    out.qr = ticket.qr ?? '';
    out.lp = ticket.lp;
    return out;
  }

  /**
   * Long-polls until the QR code is scanned and confirmed in the Mijia app,
   * then follows the callback to obtain serviceToken and verifies the session.
   */
  async qrComplete(lp: string, timeoutMs: number = 115000): Promise<AuthData> {
    const auth = this.qrPendingAuth;
    if (auth === null) {
      throw new ApiError('二维码会话不存在，请刷新重试', -1);
    }
    const session = this.qrSession;
    const jar = new Map<string, string>();
    const headers = this.passportHeaders(auth);
    let res: HttpResult;
    try {
      res = await httpGet(lp, headers, 10000, timeoutMs);
    } catch (e) {
      throw new ApiError('等待扫码超时，请刷新二维码重试', -2);
    }
    if (this.qrSession !== session) {
      throw new ApiError('二维码已刷新', -3);
    }
    this.absorbSetCookies(res.headers.get('set-cookie'), jar);
    const lpData = JSON.parse(this.parsePassport(res.body)) as ServiceLoginResult;
    const lpCode = lpData.code ?? 0;
    if (lpCode !== 0) {
      throw new ApiError(lpData.desc ?? lpData.description ?? `登录失败（${lpCode}）`, lpCode);
    }
    if (lpData.ssecurity) {
      auth.ssecurity = lpData.ssecurity;
    }
    if (lpData.passToken) {
      auth.passToken = lpData.passToken;
    }
    if (lpData.userId) {
      auth.userId = lpData.userId;
    }
    if (lpData.cUserId) {
      auth.cUserId = lpData.cUserId;
    }
    if (!lpData.location) {
      throw new ApiError('登录响应缺少回调地址', -1);
    }
    const cbRes = await httpGet(lpData.location, this.passportHeaders(auth), 10000, 15000);
    this.absorbSetCookies(cbRes.headers.get('set-cookie'), jar);
    const cookieValue = (name: string): string => {
      const v = jar.get(name);
      return v === undefined ? '' : v;
    };
    if (cookieValue('serviceToken').length > 0) {
      auth.serviceToken = cookieValue('serviceToken');
    }
    if (cookieValue('passToken').length > 0) {
      auth.passToken = cookieValue('passToken');
    }
    if (cookieValue('cUserId').length > 0) {
      auth.cUserId = cookieValue('cUserId');
    }
    if (cookieValue('userId').length > 0) {
      auth.userId = cookieValue('userId');
    }
    if (cookieValue('deviceId').length > 0) {
      auth.deviceId = cookieValue('deviceId');
    }
    if (cookieValue('uLocale').length > 0) {
      auth.uLocale = cookieValue('uLocale');
    }
    if (cookieValue('pass_o').length > 0) {
      auth.pass_o = cookieValue('pass_o');
    }
    if (auth.serviceToken.length === 0 || auth.ssecurity.length === 0 || auth.userId.length === 0 ||
      auth.cUserId.length === 0 || auth.passToken.length === 0) {
      throw new ApiError('登录信息不完整，请刷新二维码重试', -1);
    }
    auth.expireTime = Date.now() + 30 * 24 * 3600 * 1000;
    auth.saveTime = Date.now();
    this.qrPendingAuth = null;
    this.auth = auth;
    this.availableAt = 0;
    this.availableUser = '';
    const ok = await this.probeToken(auth);
    if (!ok) {
      this.clearAuth();
      throw new ApiError('登录后接口验证失败，请重试', -1);
    }
    this.availableAt = Date.now();
    this.availableUser = auth.userId;
    this.saveAuth();
    return auth;
  }

  // ---------- homes / devices / scenes ----------

  async getHomes(): Promise<RawHome[]> {
    await this.ensureSession();
    const body: Record<string, Object> = {
      'fg': true, 'fetch_share': true, 'fetch_share_dev': true, 'fetch_cariot': true,
      'limit': 300, 'app_ver': 7, 'plat_form': 0,
    };
    const result = await this.apiRequest('/v2/homeroom/gethome_merged', body) as RawHomeMergedResult;
    return result.homelist ?? [];
  }

  private toDeviceInfo(raw: RawDevice, homeName: string, roomName: string): DeviceInfo {
    const device = new DeviceInfo();
    device.did = raw.did ?? '';
    device.name = raw.name ?? device.did;
    device.model = raw.model ?? '';
    device.spec_type = raw.spec_type ?? '';
    device.online = raw.isOnline === true || raw.online === true;
    device.home_name = homeName;
    device.room_name = roomName;
    device.firmware = raw.firmware_version ?? '';
    return device;
  }

  async getDevices(): Promise<DeviceInfo[]> {
    await this.ensureSession();
    const homes = await this.getHomes();
    const roomByDid = new Map<string, string>();
    for (let i = 0; i < homes.length; i++) {
      const rooms = homes[i].roomlist ?? [];
      for (let j = 0; j < rooms.length; j++) {
        const dids = rooms[j].dids ?? [];
        const roomName = rooms[j].name ?? '未知';
        for (let k = 0; k < dids.length; k++) {
          roomByDid.set(dids[k], roomName);
        }
      }
    }
    const devices: DeviceInfo[] = [];
    const seen = new Set<string>();
    for (let i = 0; i < homes.length; i++) {
      const home = homes[i];
      const homeId = String(home.id ?? '');
      const homeName = home.name ?? '未知';
      const ownerUid = home.uid ?? 0;
      let startDid = '';
      for (let page = 0; page < 50; page++) {
        const body: Record<string, Object> = {
          'home_owner': ownerUid,
          'home_id': Number(homeId),
          'limit': 200,
          'start_did': startDid,
          'get_split_device': true,
          'support_smart_home': true,
          'get_cariot_device': true,
          'get_third_device': true,
        };
        const result = await this.apiRequest('/home/home_device_list', body) as RawGetHomeDeviceList;
        const list = result.device_info ?? [];
        if (list.length === 0) {
          break;
        }
        for (let k = 0; k < list.length; k++) {
          const raw = list[k];
          const did = raw.did ?? '';
          if (did.length === 0 || seen.has(did)) {
            continue;
          }
          seen.add(did);
          let room = roomByDid.get(did);
          if (room === undefined) {
            const parentDid = splitDid(did).hardwareDid;
            room = roomByDid.get(parentDid);
          }
          devices.push(this.toDeviceInfo(raw, homeName, room ?? '未知'));
        }
        startDid = result.max_did ?? '';
        if (result.has_more !== true || startDid.length === 0) {
          break;
        }
      }
    }
    prepareDeviceCards(devices);
    devices.sort((a: DeviceInfo, b: DeviceInfo): number => {
      if (a.home_name !== b.home_name) {
        return a.home_name < b.home_name ? -1 : 1;
      }
      if (a.room_name !== b.room_name) {
        return a.room_name < b.room_name ? -1 : 1;
      }
      if (a.name !== b.name) {
        return a.name < b.name ? -1 : 1;
      }
      return 0;
    });
    return devices;
  }

  async getScenes(): Promise<SceneInfo[]> {
    await this.ensureSession();
    const homes = await this.getHomes();
    const scenes: SceneInfo[] = [];
    for (let i = 0; i < homes.length; i++) {
      const home = homes[i];
      const body: Record<string, Object> = {
        'app_version': 12,
        'get_type': 2,
        'home_id': String(home.id ?? ''),
        'owner_uid': home.uid ?? 0,
      };
      const result = await this.apiRequest(
        '/appgateway/miot/appsceneservice/AppSceneService/GetSimpleSceneList', body) as RawSceneListResult;
      const list: RawScene[] = result.manual_scene_info_list ?? [];
      for (let k = 0; k < list.length; k++) {
        const scene = new SceneInfo();
        scene.scene_id = String(list[k].scene_id ?? '');
        scene.name = list[k].name ?? '';
        scene.home_id = String(home.id ?? '');
        scene.home_name = home.name ?? '';
        if (scene.scene_id.length > 0) {
          scenes.push(scene);
        }
      }
    }
    return scenes;
  }

  async runScene(scene: SceneInfo): Promise<void> {
    await this.ensureSession();
    const homes = await this.getHomes();
    let ownerUid = 0;
    for (let i = 0; i < homes.length; i++) {
      if (String(homes[i].id ?? '') === scene.home_id) {
        ownerUid = homes[i].uid ?? 0;
        break;
      }
    }
    const body: Record<string, Object> = {
      'scene_id': scene.scene_id,
      'scene_type': 2,
      'phone_id': 'null',
      'home_id': scene.home_id,
      'owner_uid': ownerUid,
    };
    await this.apiRequest('/appgateway/miot/appsceneservice/AppSceneService/NewRunScene', body);
  }

  // ---------- properties / details ----------

  private filterByChannel(props: SpecProp[], siid: number): SpecProp[] {
    if (siid <= 0) {
      return props;
    }
    const out: SpecProp[] = [];
    for (let i = 0; i < props.length; i++) {
      if (props[i].siid === siid) {
        out.push(props[i]);
      }
    }
    return out;
  }

  private filterActionsByChannel(actions: SpecAction[], siid: number): SpecAction[] {
    if (siid <= 0) {
      return actions;
    }
    const out: SpecAction[] = [];
    for (let i = 0; i < actions.length; i++) {
      if (actions[i].siid === siid) {
        out.push(actions[i]);
      }
    }
    return out;
  }

  async getDevicePropsView(device: DeviceInfo): Promise<DevicePropsView> {
    const addr = splitDid(device.did);
    const detail: DeviceDetail = await this.specs.fetch(device.spec_type);
    const view = new DevicePropsView();
    view.hardwareDid = addr.hardwareDid;
    view.siid = addr.siid;
    view.props = this.filterByChannel(detail.props, addr.siid);
    view.actions = this.filterActionsByChannel(detail.actions, addr.siid);
    return view;
  }

  private findOnProp(props: SpecProp[]): SpecProp | null {
    for (let i = 0; i < props.length; i++) {
      const p = props[i];
      if (p.type === 'bool' && p.writable &&
        (p.name === 'on' || p.name.startsWith('on-') || p.name.startsWith('on_'))) {
        return p;
      }
    }
    return null;
  }

  private async findPowerTarget(device: DeviceInfo): Promise<PowerTarget | null> {
    if (!supportsCardPower(device) || !device.online) {
      return null;
    }
    const view = await this.getDevicePropsView(device);
    const onProp = this.findOnProp(view.props);
    if (onProp === null) {
      return null;
    }
    const target = new PowerTarget();
    target.deviceDid = device.did;
    target.hardwareDid = view.hardwareDid;
    target.siid = onProp.siid;
    target.piid = onProp.piid;
    return target;
  }

  /** Batch-reads power states for the given devices (chunks of 15). */
  async readPowerStates(devices: DeviceInfo[]): Promise<Map<string, boolean | null>> {
    await this.ensureSession();
    const result = new Map<string, boolean | null>();
    const targets: PowerTarget[] = [];
    const keyToDevice = new Map<string, string>();
    for (let i = 0; i < devices.length; i++) {
      const device = devices[i];
      if (!device.online || !supportsCardPower(device)) {
        continue;
      }
      try {
        const target = await this.findPowerTarget(device);
        if (target !== null) {
          targets.push(target);
          keyToDevice.set(`${target.hardwareDid}|${target.siid}|${target.piid}`, target.deviceDid);
        }
      } catch (e) {
        // spec fetch failed for this device; skip it this round
      }
    }
    for (let offset = 0; offset < targets.length; offset += MAX_BATCH) {
      const chunk = targets.slice(offset, offset + MAX_BATCH);
      const params: PropQuery[] = [];
      for (let i = 0; i < chunk.length; i++) {
        const q: PropQuery = { 'did': chunk[i].hardwareDid, 'siid': chunk[i].siid, 'piid': chunk[i].piid };
        params.push(q);
      }
      const body: Record<string, Object> = { 'params': params, 'datasource': 1 };
      try {
        const list = await this.apiRequest('/miotspec/prop/get', body) as RawPropResult[];
        for (let i = 0; i < list.length; i++) {
          const item = list[i];
          const key = `${item.did ?? ''}|${item.siid ?? 0}|${item.piid ?? 0}`;
          const deviceDid = keyToDevice.get(key);
          if (deviceDid !== undefined) {
            const valid = (item.code ?? 0) === 0 && typeof item.value === 'boolean';
            result.set(deviceDid, valid ? item.value as boolean : null);
          }
        }
      } catch (e) {
        // batch failed; leave these devices unknown
      }
    }
    return result;
  }

  async togglePower(device: DeviceInfo): Promise<boolean> {
    await this.ensureSession();
    const target = await this.findPowerTarget(device);
    if (target === null) {
      throw new ApiError('该设备不支持快捷开关', -1);
    }
    const readParams: PropQuery[] = [{
      'did': target.hardwareDid, 'siid': target.siid, 'piid': target.piid,
    }];
    const readBody: Record<string, Object> = { 'params': readParams, 'datasource': 1 };
    const readList = await this.apiRequest('/miotspec/prop/get', readBody) as RawPropResult[];
    if (readList.length === 0 || (readList[0].code ?? 0) !== 0 || typeof readList[0].value !== 'boolean') {
      throw new ApiError('读取设备状态失败', -1);
    }
    const nextValue = !(readList[0].value as boolean);
    const setParams: PropSetQuery[] = [{
      'did': target.hardwareDid, 'siid': target.siid, 'piid': target.piid, 'value': nextValue,
    }];
    const setBody: Record<string, Object> = { 'params': setParams };
    const setList = await this.apiRequest('/miotspec/prop/set', setBody) as RawPropResult[];
    if (setList.length === 0) {
      throw new ApiError('设备未返回执行结果', -1);
    }
    const code = setList[0].code ?? 0;
    if (code !== 0 && code !== 1) {
      throw new ApiError(`操作失败（错误码 ${code}）`, code);
    }
    return nextValue;
  }

  /**
   * Reads readable properties and returns values keyed by "<siid>.<piid>".
   * Batched by 15 properties per request (matches the cloud limit used elsewhere).
   */
  async readProps(hardwareDid: string, props: SpecProp[]): Promise<Map<string, Object | null>> {
    await this.ensureSession();
    const out = new Map<string, Object | null>();
    const params: PropQuery[] = [];
    for (let i = 0; i < props.length; i++) {
      if (!props[i].readable) {
        continue;
      }
      params.push({ 'did': hardwareDid, 'siid': props[i].siid, 'piid': props[i].piid });
    }
    for (let offset = 0; offset < params.length; offset += MAX_BATCH) {
      const chunk = params.slice(offset, offset + MAX_BATCH);
      const body: Record<string, Object> = { 'params': chunk, 'datasource': 1 };
      const list = await this.apiRequest('/miotspec/prop/get', body) as RawPropResult[];
      for (let i = 0; i < list.length; i++) {
        const item = list[i];
        const key = `${item.siid ?? 0}.${item.piid ?? 0}`;
        out.set(key, (item.code ?? 0) === 0 ? (item.value ?? null) : null);
      }
    }
    return out;
  }

  async writeProp(hardwareDid: string, siid: number, piid: number, value: Object): Promise<void> {
    await this.ensureSession();
    const param: PropSetQuery = { 'did': hardwareDid, 'siid': siid, 'piid': piid, 'value': value };
    const body: Record<string, Object> = { 'params': [param] };
    const list = await this.apiRequest('/miotspec/prop/set', body) as RawPropResult[];
    if (list.length === 0) {
      throw new ApiError('设备未返回执行结果', -1);
    }
    const code = list[0].code ?? 0;
    if (code !== 0 && code !== 1) {
      throw new ApiError(`设置失败（错误码 ${code}）`, code);
    }
  }

  async runAction(hardwareDid: string, siid: number, aiid: number, input?: Object[]): Promise<void> {
    await this.ensureSession();
    const param: Record<string, Object> = { 'did': hardwareDid, 'siid': siid, 'aiid': aiid };
    if (input !== undefined) {
      // mijiaAPI sends action inputs under the "in" key (kwargs "_in" -> "in").
      param['in'] = input;
    }
    const body: Record<string, Object> = { 'params': param };
    const res = await this.apiRequest('/miotspec/action', body) as RawPropResult;
    const code = res.code ?? 0;
    if (code !== 0 && code !== 1) {
      throw new ApiError(`动作执行失败（错误码 ${code}）`, code);
    }
  }

  /** Runs a spec action by name (e.g. speaker previous / next / execute-text-directive). */
  async runDeviceAction(device: DeviceInfo, actionName: string, input?: Object[]): Promise<void> {
    const view = await this.getDevicePropsView(device);
    const action = findActionByName(view.actions, actionName);
    if (action === null) {
      throw new ApiError(`该设备不支持「${actionName}」动作`, -1);
    }
    let args: Object[] | undefined = input;
    if (actionName === 'execute-text-directive' || actionName === 'play-text') {
      if (args === undefined || args.length === 0) {
        throw new ApiError('文字指令不能为空', -1);
      }
      if (actionName === 'execute-text-directive' && args.length === 1) {
        args = [args[0], 0];
      }
    }
    await this.runAction(view.hardwareDid, action.siid, action.aiid, args);
  }

  /**
   * Batch-reads temperature / humidity for sensor-like devices (chunks of 15).
   * Returns did -> "28.3°C 60%" for devices that reported at least one metric.
   */
  async readMetrics(devices: DeviceInfo[]): Promise<Map<string, string>> {
    await this.ensureSession();
    const out = new Map<string, string>();
    const keyRefs = new Map<string, MetricRef>();
    const params: PropQuery[] = [];
    for (let i = 0; i < devices.length; i++) {
      const device = devices[i];
      if (!device.online || !isStatusCandidate(device)) {
        continue;
      }
      try {
        const view = await this.getDevicePropsView(device);
        const metrics = metricProps(view.props);
        for (let k = 0; k < metrics.length; k++) {
          const p = metrics[k];
          const key = `${view.hardwareDid}|${p.siid}|${p.piid}`;
          const ref: MetricRef = {
            did: device.did,
            metric: p.name === 'temperature' ? 'temperature' : 'humidity',
          };
          keyRefs.set(key, ref);
          params.push({ 'did': view.hardwareDid, 'siid': p.siid, 'piid': p.piid });
        }
      } catch (e) {
        // spec unavailable for this device
      }
    }
    const temps = new Map<string, number>();
    const hums = new Map<string, number>();
    for (let offset = 0; offset < params.length; offset += MAX_BATCH) {
      const chunk = params.slice(offset, offset + MAX_BATCH);
      const body: Record<string, Object> = { 'params': chunk, 'datasource': 1 };
      try {
        const list = await this.apiRequest('/miotspec/prop/get', body) as RawPropResult[];
        for (let i = 0; i < list.length; i++) {
          const item = list[i];
          if ((item.code ?? 0) !== 0) {
            continue;
          }
          const key = `${item.did ?? ''}|${item.siid ?? 0}|${item.piid ?? 0}`;
          const ref = keyRefs.get(key);
          const value = asNumber(item.value);
          if (ref === undefined || value === null) {
            continue;
          }
          if (ref.metric === 'temperature') {
            temps.set(ref.did, value);
          } else {
            hums.set(ref.did, value);
          }
        }
      } catch (e) {
        // batch failed; keep whatever succeeded
      }
    }
    const dids = new Set<string>();
    temps.forEach((value: number, key: string) => {
      dids.add(key);
    });
    hums.forEach((value: number, key: string) => {
      dids.add(key);
    });
    dids.forEach((did: string) => {
      const temp = temps.has(did) ? temps.get(did) as number : null;
      const hum = hums.has(did) ? hums.get(did) as number : null;
      const text = formatMetricsText(temp, hum);
      if (text.length > 0) {
        out.set(did, text);
      }
    });
    return out;
  }
}
