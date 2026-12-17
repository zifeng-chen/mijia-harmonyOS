# 方案 A：官方网页登录（单手机可用的短信验证码登录）— 已实测通过

用系统 Edge（`playwright-core` 驱动）打开小米官方登录页完成登录，再把浏览器里的登录态换成米家云 API 可用的
`ssecurity + serviceToken`。全程直连小米，无任何自建服务器；脚本不读取输入框、不打印任何 token 明文。

## 运行

```bash
cd spike/web-login
npm install
node web-login.mjs        # 弹出 Edge 窗口 → 用户用手机号+短信验证码（或密码）登录 → 自动完成后续
node get-auth.mjs         # 复用已保存的浏览器配置，无需再次登录即可重新拿 ssecurity + serviceToken
```

成功后登录态写入 `spike/mijia-protocol/.auth/auth.json`，随后可运行：

```bash
cd spike/mijia-protocol
node src/cli.mjs homes
node src/cli.mjs devices
node src/cli.mjs scenes
node src/cli.mjs get <did> <siid> <piid>
```

## 已验证结论（2026-12-15）

1. 打开 `https://account.xiaomi.com/pass/serviceLogin?sid=mijia&_locale=zh_CN`，302 到官方登录页；登录完成后浏览器停在 `https://sts.api.mijia.tech/mijia/sts`，下发 cookie：`passToken, cUserId, userId, passInfo, identity_session`（`.account.xiaomi.com`）与 `serviceToken`（`sts.api.mijia.tech`，**session cookie，浏览器关闭即失效**）。
2. 用**核心 cookie 子集** `deviceId, passToken, cUserId, userId, uLocale` + **浏览器 UA** 请求 `GET /pass/serviceLogin?_json=true&sid=mijia&_locale=zh_CN` → 返回 `code=0, ssecurity, passToken, nonce, location`。
   - 若把 `serviceToken / passInfo / identity_session` 也带上，返回的是 `psecurity` 版响应（`result=ok, pwd=1`），**没有 `ssecurity`**。
   - 若换成 Android UA，返回 `70016 登录验证失败`。
3. 用同一组核心 cookie GET 第 2 步返回的 `location` → 文本 `ok`，`Set-Cookie` 下发新的 `serviceToken`（host-only 于 `sts.api.mijia.tech`，我们直接取其值用于 API Cookie 头）。
4. 用 `ua/ssecurity/serviceToken/cUserId/passToken/deviceId/pass_o` 走与扫码登录完全相同的 RC4+SHA1 签名请求：
   - `/v2/homeroom/gethome_merged` ✅
   - `/home/home_device_list`、`/device_list_page` ✅
   - `GetSimpleSceneList` ✅
   - `/miotspec/prop/get`（只读）✅
5. token 刷新：把 `serviceToken` 改成无效值后调用 CLI，`ensureSession` 自动用 `passToken` 重新走 `serviceLogin` → 跟随 `location` 拿新 `serviceToken` → 接口恢复正常 ✅。

## 对鸿蒙 ArkWeb 的实现映射

- ArkWeb 加载 `https://account.xiaomi.com/pass/serviceLogin?sid=mijia&_locale=zh_CN`，用户用短信验证码/密码/第三方登录；官方页自带滑块/二次验证，App 不接触密码。
- 登录完成（可监听 URL 到 `sts.api.mijia.tech/mijia/sts`）后，用 `webview.WebCookieManager.fetchCookie(url)` 读取 `.account.xiaomi.com` / `.xiaomi.com` 的 `deviceId, passToken, cUserId, userId, uLocale`（注意：读不到或不需要 `serviceToken`）。
- 用这 5 个 cookie + 浏览器 UA 调 `serviceLogin?_json=true` 取 `ssecurity` 与 `location`，再 GET `location` 取 `Set-Cookie: serviceToken`（若 ArkWeb 能直接读 `sts.api.mijia.tech` 的 cookie 也可）。
- 之后与扫码登录共用同一个 `MijiaClient`（`ua` 使用 WebView 的 UA 即可）。
- 登录态落盘用 Asset Store Kit / HUKS 加密；`serviceToken` 失效时用 `passToken` 走刷新流程。

## 文件

- `web-login.mjs`：完整交互流程（弹 Edge → 登录 → 换 token → 调 API 验证 → 保存 auth.json）
- `get-auth.mjs`：复用已登录的浏览器 profile，无需交互地重新获取 ssecurity + serviceToken
- `.edge-profile/`：浏览器配置（含登录 cookie，**已 gitignore，勿提交/勿分享**）
- `../mijia-protocol/.auth/auth.json`：登录态（**已 gitignore**）
