# Mijia 协议 Spike（Node ESM，clean-room）

目的：在写鸿蒙 ArkTS 之前，用 Node 把"扫码登录 → 列家庭/设备 → 读/写属性 → 场景"这条链路跑通。
实现只依据公开协议事实独立编写，**不复制** MijiaDeck / mijiaAPI 等 GPL 项目的代码；后续会 1:1 迁到 ArkTS。

## 用法

```bash
cd spike/mijia-protocol
npm install
node src/cli.mjs login     # 终端二维码，米家 APP 扫码；凭据存到 .auth/auth.json（勿提交）
node src/cli.mjs homes     # 家庭列表
node src/cli.mjs devices   # 设备列表（含 did / model / spec_type）
node src/cli.mjs scenes    # 手动场景
node src/cli.mjs get  <did> <siid> <piid>
node src/cli.mjs set  <did> <siid> <piid> <jsonValue>
npm test                   # 加密向量测试（4 项）
```

API 基址默认 `https://api.mijia.tech/app`，可用环境变量 `MIJIA_API_BASE=https://api.io.mi.com/app` 覆盖（实测二者是同网关不同域名）。
如终端二维码不便扫描，运行 `node src/cli.mjs qr` 可只打印 `loginUrl`，自行生成二维码。

## 已验证

- `npm test`：4/4 通过——RC4 标准向量、nonce 组合、签名字段与表单键序、响应解密（明文 UTF-8 + gzip）。
  测试向量由 `spike/tools/oracle.py`（纯 Python 标准库独立实现）生成，双语言交叉校验。
- `node src/cli.mjs qr`：实测能从 `account.xiaomi.com` 取到 `loginUrl` 与 `qr`。

## 真实账号实测（2026-12-15）

- 登录：扫码 `qr` 可取 `loginUrl`；**网页登录**（见 `spike/web-login/`）拿到的登录态已跑通全部只读接口（详见 `spike/web-login/README.md`）。
- `homes` / `devices` / `scenes`：2 个家庭、99 台设备（含多路开关子设备）、16 个手动场景。
- `/miotspec/prop/get`：读取开关 on、音箱 volume/mute、摄像头 on 均成功。
- 设备在线字段坑：云端列表字段是 `isOnline`，已统一映射为 `online`。
- 摄像头 `/v2/device/miss_get_vendor` 用网页登录态调用返回 `throttle deny (-12)`（限频/风控或会话类型限制），待用 App 会话或降低频率再验证。
- 登录态失效后 `passToken` 静默刷新通过。
- 写操作（`set` / `action`）尚未在真实设备上验证（避免未经同意控制真实设备）。

## 文件

- `src/crypto.mjs`：RC4（带 1024 字节热身）、nonce、signed_nonce、签名、加密表单、响应解密
- `src/client.mjs`：CookieJar、扫码登录、token 探活/刷新、签名请求、主要端点
- `src/cli.mjs`：命令行入口
- `test/crypto.test.mjs` + `test/fixtures/vectors.json`：跨语言向量测试
- `../tools/oracle.py`：仅测试用的独立 Python 参考实现
