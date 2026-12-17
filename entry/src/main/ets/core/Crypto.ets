// Clean-room ArkTS implementation of the Mijia cloud request crypto.
// Ported from verified Node spike (spike/mijia-protocol/src/crypto.mjs).
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { util } from '@kit.ArkTS';
import { fileIo } from '@kit.CoreFileKit';
import { zlib } from '@kit.BasicServicesKit';

const BASE64: util.Base64Helper = new util.Base64Helper();
const GZIP_MAGIC_0 = 0x1f;
const GZIP_MAGIC_1 = 0x8b;

export function base64Encode(data: Uint8Array): string {
  return BASE64.encodeToStringSync(data);
}

export function base64Decode(text: string): Uint8Array {
  return BASE64.decodeSync(text);
}

export function utf8Encode(text: string): Uint8Array {
  const encoder: util.TextEncoder = new util.TextEncoder();
  return encoder.encodeInto(text);
}

export function utf8Decode(data: Uint8Array): string {
  const decoder: util.TextDecoder = util.TextDecoder.create('utf-8', { ignoreBOM: true });
  return decoder.decodeToString(data);
}

export function randomBytes(length: number): Uint8Array {
  const random = cryptoFramework.createRandom();
  const blob: cryptoFramework.DataBlob = random.generateRandomSync(length);
  return blob.data;
}

export function randomHex(bytes: number): string {
  const data = randomBytes(bytes);
  let out = '';
  for (let i = 0; i < data.length; i++) {
    out += data[i].toString(16).padStart(2, '0');
  }
  return out;
}

/** RC4 keystream cipher; drop=1024 matches the Mijia warm-up. */
export function rc4Crypt(key: Uint8Array, data: Uint8Array, drop: number): Uint8Array {
  const s = new Uint8Array(256);
  for (let i = 0; i < 256; i++) {
    s[i] = i;
  }
  let j = 0;
  for (let i = 0; i < 256; i++) {
    j = (j + s[i] + key[i % key.length]) & 0xff;
    const t = s[i];
    s[i] = s[j];
    s[j] = t;
  }
  let i = 0;
  j = 0;
  const next = (): number => {
    i = (i + 1) & 0xff;
    j = (j + s[i]) & 0xff;
    const t = s[i];
    s[i] = s[j];
    s[j] = t;
    return s[(s[i] + s[j]) & 0xff];
  };
  for (let n = 0; n < drop; n++) {
    next();
  }
  const out = new Uint8Array(data.length);
  for (let k = 0; k < data.length; k++) {
    out[k] = data[k] ^ next();
  }
  return out;
}

async function digest(alg: string, data: Uint8Array): Promise<Uint8Array> {
  const md = cryptoFramework.createMd(alg);
  const chunkSize = 1024;
  for (let offset = 0; offset < data.length; offset += chunkSize) {
    const end = Math.min(data.length, offset + chunkSize);
    const chunk = data.slice(offset, end);
    const blob: cryptoFramework.DataBlob = { data: chunk };
    await md.update(blob);
  }
  const out: cryptoFramework.DataBlob = await md.digest();
  return out.data;
}

export async function sha1Base64(text: string): Promise<string> {
  const hash = await digest('SHA1', utf8Encode(text));
  return base64Encode(hash);
}

/**
 * nonce = base64( 8 random bytes || minimal big-endian bytes of floor(ms / 60000) )
 */
export function genNonce(nowMs: number): string {
  const rand = randomBytes(8);
  const part2 = Math.floor(nowMs / 60000);
  const minuteBytes: number[] = [];
  let value = part2;
  while (value > 0) {
    minuteBytes.unshift(value & 0xff);
    value = Math.floor(value / 256);
  }
  if (minuteBytes.length === 0) {
    minuteBytes.push(0);
  }
  const out = new Uint8Array(8 + minuteBytes.length);
  out.set(rand, 0);
  for (let i = 0; i < minuteBytes.length; i++) {
    out[8 + i] = minuteBytes[i];
  }
  return base64Encode(out);
}

export async function signedNonce(ssecurity: string, nonce: string): Promise<string> {
  const a = base64Decode(ssecurity);
  const b = base64Decode(nonce);
  const joined = new Uint8Array(a.length + b.length);
  joined.set(a, 0);
  joined.set(b, a.length);
  const hash = await digest('SHA256', joined);
  return base64Encode(hash);
}

export async function encSignature(uri: string, method: string, signed: string,
  params: Map<string, string>): Promise<string> {
  const parts: string[] = [method.toUpperCase(), uri];
  params.forEach((value: string, key: string) => {
    parts.push(`${key}=${value}`);
  });
  parts.push(signed);
  return sha1Base64(parts.join('&'));
}

export async function rc4Encrypt(signed: string, plaintext: string): Promise<string> {
  const key = base64Decode(signed);
  const encrypted = rc4Crypt(key, utf8Encode(plaintext), 1024);
  return base64Encode(encrypted);
}

export async function rc4Decrypt(signed: string, payloadBase64: string): Promise<Uint8Array> {
  const key = base64Decode(signed);
  return rc4Crypt(key, base64Decode(payloadBase64), 1024);
}

/**
 * Returns the final form fields in wire order: data, rc4_hash__, signature, ssecurity, _nonce.
 */
export async function buildEncParams(uri: string, method: string, signed: string, nonce: string,
  dataJson: string, ssecurity: string): Promise<Map<string, string>> {
  const base = new Map<string, string>();
  base.set('data', dataJson);
  base.set('rc4_hash__', await encSignature(uri, method, signed, base));

  const out = new Map<string, string>();
  const keys: string[] = ['data', 'rc4_hash__'];
  for (let i = 0; i < keys.length; i++) {
    const key = keys[i];
    const value = base.get(key) as string;
    out.set(key, await rc4Encrypt(signed, value));
  }
  out.set('signature', await encSignature(uri, method, signed, out));
  out.set('ssecurity', ssecurity);
  out.set('_nonce', nonce);
  return out;
}

async function gunzipToText(raw: Uint8Array, cacheDir: string): Promise<string> {
  const stamp = `${Date.now()}_${Math.floor(Math.random() * 100000)}`;
  const gzPath = `${cacheDir}/mijia_resp_${stamp}.gz`;
  const file = fileIo.openSync(gzPath,
    fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
  const bytes = new Uint8Array(raw.length);
  bytes.set(raw);
  fileIo.writeSync(file.fd, bytes.buffer);
  fileIo.closeSync(file);

  const gunzip = zlib.createGZipSync();
  const chunks: Uint8Array[] = [];
  let total = 0;
  try {
    await gunzip.gzopen(gzPath, 'rb');
    const buffer = new ArrayBuffer(65536);
    while (true) {
      const n = await gunzip.gzread(buffer);
      if (n <= 0) {
        break;
      }
      const chunk = new Uint8Array(n);
      chunk.set(new Uint8Array(buffer, 0, n));
      chunks.push(chunk);
      total += n;
    }
    await gunzip.gzclose();
  } finally {
    try {
      fileIo.unlinkSync(gzPath);
    } catch (e) {
      // ignore cleanup failures
    }
  }
  const out = new Uint8Array(total);
  let offset = 0;
  for (let i = 0; i < chunks.length; i++) {
    out.set(chunks[i], offset);
    offset += chunks[i].length;
  }
  return utf8Decode(out);
}

/** Response body is either plain JSON or base64(RC4(...)) of UTF-8 or gzip(JSON). */
export async function decryptResponse(ssecurity: string, nonce: string, payloadBase64: string,
  cacheDir: string): Promise<string> {
  const signed = await signedNonce(ssecurity, nonce);
  const raw = await rc4Decrypt(signed, payloadBase64);
  if (raw.length >= 2 && raw[0] === GZIP_MAGIC_0 && raw[1] === GZIP_MAGIC_1) {
    return await gunzipToText(raw, cacheDir);
  }
  return utf8Decode(raw);
}
