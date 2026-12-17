"""Independent Python oracle for the Mijia request crypto (stdlib only).

Used only to generate cross-language test vectors for the Node/ArkTS spike.
Not part of any product code.
"""
import base64
import gzip
import hashlib
import json


def rc4(key: bytes, data: bytes, drop: int = 0) -> bytes:
    s = list(range(256))
    j = 0
    for i in range(256):
        j = (j + s[i] + key[i % len(key)]) & 255
        s[i], s[j] = s[j], s[i]
    i = j = 0
    out = bytearray()
    for byte in data:
        i = (i + 1) & 255
        j = (j + s[i]) & 255
        s[i], s[j] = s[j], s[i]
        out.append(byte ^ s[(s[i] + s[j]) & 255])
    if drop:
        # Re-key and discard `drop` keystream bytes before emitting output.
        return _rc4_drop(key, drop, data)
    return bytes(out)


def _rc4_drop(key: bytes, drop: int, data: bytes) -> bytes:
    s = list(range(256))
    j = 0
    for i in range(256):
        j = (j + s[i] + key[i % len(key)]) & 255
        s[i], s[j] = s[j], s[i]
    i = j = 0

    def nxt() -> int:
        nonlocal i, j
        i = (i + 1) & 255
        j = (j + s[i]) & 255
        s[i], s[j] = s[j], s[i]
        return s[(s[i] + s[j]) & 255]

    for _ in range(drop):
        nxt()
    return bytes(b ^ nxt() for b in data)


def b64(data: bytes) -> str:
    return base64.b64encode(data).decode()


def signed_nonce(ssecurity: str, nonce: str) -> str:
    digest = hashlib.sha256(base64.b64decode(ssecurity) + base64.b64decode(nonce)).digest()
    return b64(digest)


def enc_signature(uri: str, method: str, signed: str, params: dict) -> str:
    parts = [method.upper(), uri]
    parts += [f"{k}={v}" for k, v in params.items()]
    parts.append(signed)
    return b64(hashlib.sha1("&".join(parts).encode()).digest())


def build_params(uri, method, signed, nonce, params, ssecurity):
    params = dict(params)
    params["rc4_hash__"] = enc_signature(uri, method, signed, params)
    for k in list(params):
        params[k] = b64(_rc4_drop(base64.b64decode(signed), 1024, params[k].encode()))
    params["signature"] = enc_signature(uri, method, signed, params)
    params["ssecurity"] = ssecurity
    params["_nonce"] = nonce
    return params


def gen_nonce(now_ms: int, rand8: bytes) -> str:
    part2 = now_ms // 60000
    size = max(1, (part2.bit_length() + 7) // 8)
    return b64(rand8 + part2.to_bytes(size, "big"))


def main():
    ssecurity = b64(bytes(range(32)))
    nonce = b64(bytes([1, 2, 3, 4, 5, 6, 7, 8, 0x01, 0xC8, 0xA1, 0xB2]))
    uri = "/miotspec/prop/get"
    data = json.dumps(
        {"params": [{"did": "123", "siid": 2, "piid": 1}], "datasource": 1},
        separators=(",", ":"),
    )
    signed = signed_nonce(ssecurity, nonce)
    params = build_params(uri, "POST", signed, nonce, {"data": data}, ssecurity)

    sample = json.dumps(
        {"code": 0, "result": [{"did": "123", "siid": 2, "piid": 1, "code": 0, "value": True}]},
        separators=(",", ":"),
    )
    key = base64.b64decode(signed)
    cipher = b64(_rc4_drop(key, 1024, sample.encode()))
    gz_sample = json.dumps({"code": 0, "result": {"ok": 1}}, separators=(",", ":"))
    cipher_gz = b64(_rc4_drop(key, 1024, gzip.compress(gz_sample.encode())))

    vectors = {
        "rc4_rfc": {
            "key_utf8": "Key",
            "plaintext_utf8": "Plaintext",
            "cipher_hex": _rc4_drop(b"Key", 0, b"Plaintext").hex(),
        },
        "nonce": {
            "now_ms": 1765795200000,
            "rand_hex": "0001020304050607",
            "nonce": gen_nonce(1765795200000, bytes(range(8))),
        },
        "request": {
            "ssecurity": ssecurity,
            "nonce": nonce,
            "uri": uri,
            "method": "POST",
            "data": data,
            "signed_nonce": signed,
            "rc4_hash": enc_signature(uri, "POST", signed, {"data": data}),
            "params": params,
        },
        "response": {
            "ssecurity": ssecurity,
            "nonce": nonce,
            "cipher_b64": cipher,
            "plaintext": sample,
            "cipher_gz_b64": cipher_gz,
            "plaintext_gz": gz_sample,
        },
    }
    print(json.dumps(vectors, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
