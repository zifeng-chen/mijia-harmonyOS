import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';
import {
  b64,
  buildEncParams,
  decryptResponse,
  encSignature,
  genNonce,
  rc4Crypt,
  signedNonce,
} from '../src/crypto.mjs';

const here = path.dirname(fileURLToPath(import.meta.url));
const vectors = JSON.parse(fs.readFileSync(path.join(here, 'fixtures/vectors.json'), 'utf8'));

test('rc4 matches the standard test vector', () => {
  const v = vectors.rc4_rfc;
  const out = rc4Crypt(Buffer.from(v.key_utf8), Buffer.from(v.plaintext_utf8), { drop: 0 });
  assert.equal(out.toString('hex'), v.cipher_hex);
});

test('nonce composition matches the independent Python oracle', () => {
  const v = vectors.nonce;
  const nonce = genNonce(v.now_ms, Buffer.from(v.rand_hex, 'hex'));
  assert.equal(nonce, v.nonce);
});

test('signed nonce / request fields match the oracle', () => {
  const r = vectors.request;
  const signed = signedNonce(r.ssecurity, r.nonce);
  assert.equal(signed, r.signed_nonce);
  assert.equal(encSignature(r.uri, r.method, signed, { data: r.data }), r.rc4_hash);
  const fields = buildEncParams(
    r.uri,
    r.method,
    signed,
    r.nonce,
    { data: r.data },
    r.ssecurity,
  );
  assert.deepEqual(fields, r.params);
  assert.deepEqual(Object.keys(fields), ['data', 'rc4_hash__', 'signature', 'ssecurity', '_nonce']);
});

test('response decryption handles plain UTF-8 and gzip payloads', () => {
  const v = vectors.response;
  assert.equal(decryptResponse(v.ssecurity, v.nonce, v.cipher_b64), v.plaintext);
  assert.equal(decryptResponse(v.ssecurity, v.nonce, v.cipher_gz_b64), v.plaintext_gz);
});
