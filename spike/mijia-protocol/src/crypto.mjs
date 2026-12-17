// Clean-room implementation of the Mijia cloud request crypto.
// Protocol facts only; no code copied from GPL projects.
import crypto from 'node:crypto';
import zlib from 'node:zlib';

export const b64 = (buf) => Buffer.from(buf).toString('base64');
export const unb64 = (str) => Buffer.from(str, 'base64');

/** RC4 keystream cipher. `drop` discards the first N keystream bytes (Mijia uses 1024). */
export function rc4Crypt(key, data, { drop = 0 } = {}) {
  const S = new Uint8Array(256);
  for (let i = 0; i < 256; i++) S[i] = i;
  let j = 0;
  for (let i = 0; i < 256; i++) {
    j = (j + S[i] + key[i % key.length]) & 0xff;
    const t = S[i];
    S[i] = S[j];
    S[j] = t;
  }
  let i = 0;
  j = 0;
  const next = () => {
    i = (i + 1) & 0xff;
    j = (j + S[i]) & 0xff;
    const t = S[i];
    S[i] = S[j];
    S[j] = t;
    return S[(S[i] + S[j]) & 0xff];
  };
  for (let n = 0; n < drop; n++) next();
  const input = Buffer.isBuffer(data) ? data : Buffer.from(data);
  const out = Buffer.alloc(input.length);
  for (let k = 0; k < input.length; k++) out[k] = input[k] ^ next();
  return out;
}

export function rc4Encrypt(passwordB64, plaintext) {
  const key = unb64(passwordB64);
  return b64(rc4Crypt(key, Buffer.from(plaintext, 'utf8'), { drop: 1024 }));
}

export function rc4Decrypt(passwordB64, payloadB64) {
  const key = unb64(passwordB64);
  return rc4Crypt(key, unb64(payloadB64), { drop: 1024 });
}

/**
 * nonce = base64( 8 random bytes || minimal big-endian bytes of floor(ms / 60000) )
 */
export function genNonce(now = Date.now(), rand = crypto.randomBytes(8)) {
  const part2 = Math.floor(now / 60000);
  if (part2 <= 0) throw new Error('invalid clock');
  let hex = part2.toString(16);
  if (hex.length % 2) hex = '0' + hex;
  return b64(Buffer.concat([Buffer.from(rand), Buffer.from(hex, 'hex')]));
}

export function signedNonce(ssecurity, nonce) {
  const digest = crypto
    .createHash('sha256')
    .update(unb64(ssecurity))
    .update(unb64(nonce))
    .digest();
  return b64(digest);
}

export function encSignature(uri, method, signed, params) {
  const parts = [String(method).toUpperCase(), uri];
  for (const [k, v] of Object.entries(params)) parts.push(`${k}=${v}`);
  parts.push(signed);
  return b64(crypto.createHash('sha1').update(parts.join('&'), 'utf8').digest());
}

/**
 * Returns the final form fields in wire order:
 * data, rc4_hash__, signature, ssecurity, _nonce
 */
export function buildEncParams(uri, method, signed, nonce, params, ssecurity) {
  const out = { ...params };
  out.rc4_hash__ = encSignature(uri, method, signed, out);
  for (const k of Object.keys(out)) out[k] = rc4Encrypt(signed, String(out[k]));
  const signature = encSignature(uri, method, signed, out);
  out.signature = signature;
  out.ssecurity = ssecurity;
  out._nonce = nonce;
  return out;
}

/** Response body is either plain JSON or base64(RC4(...)) of UTF-8 or gzip(JSON). */
export function decryptResponse(ssecurity, nonce, payloadB64) {
  const raw = rc4Decrypt(signedNonce(ssecurity, nonce), payloadB64);
  try {
    return new TextDecoder('utf-8', { fatal: true }).decode(raw);
  } catch {
    return zlib.gunzipSync(raw).toString('utf8');
  }
}
