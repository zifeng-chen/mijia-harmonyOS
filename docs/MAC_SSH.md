# 连 Mac 构建机（本项目）

> 一句话：**SSH，用户 `chen`，密钥 `~/.ssh/id_ed25519_mac`，当前 IP `192.168.100.138`（DHCP，会变）。**

## 基本信息

| 项 | 值 |
|---|---|
| 主机名 | `chendeMacBook-Pro.local`（mDNS，比 IP 稳） |
| 当前 IP | **`192.168.100.138`**（DHCP，会变；旧值 .191 / .236 / .227 已过时） |
| 端口 / 账号 | 22 / `chen` |
| 认证 | 密钥 `~/.ssh/id_ed25519_mac`（Windows 在 `C:\Users\chaof\.ssh\id_ed25519_mac`，无口令）；无密钥时用环境变量 `MAC_PW` |
| 系统 / 工具 | macOS 27.2.1 arm64 / Xcode 27.2 / **DevEco Studio（鸿蒙 SDK 6.0.31，hvigor 6.23.6，ohpm 6.1.1.830）** |
| 模拟器 | 已装并运行：`Emulator -start Pilot -hdcPort 10001`，`hdc list targets` → `127.0.0.1:10001` |
| 远端工程目录 | `/Users/chen/mijia-harmonyOS` |

工具路径（SSH 非交互 shell 默认 PATH 里没有，`mac.py` 已自动注入）：

```bash
export DEVECO_SDK_HOME=/Applications/DevEco-Studio.app/Contents/sdk
export PATH=/Applications/DevEco-Studio.app/Contents/tools/hvigor/bin:\
/Applications/DevEco-Studio.app/Contents/tools/ohpm/bin:\
/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains:$PATH
```

## 现成工具 `scripts/mac.py`（已按本项目适配）

```bash
python scripts/mac.py ping                        # 连通性 + 环境自检（版本/Xcode/DevEco/模拟器/签名）
python scripts/mac.py run  'cd /Users/chen/mijia-harmonyOS && hvigorw assembleHap --mode module -p product=beta -p buildMode=debug --no-daemon'
python scripts/mac.py put  local.txt /Users/chen/mijia-harmonyOS/local.txt
python scripts/mac.py get  /Users/chen/mijia-harmonyOS/out.bin ./out.bin
MSYS_NO_PATHCONV=1 python scripts/mac.py sync . /Users/chen/mijia-harmonyOS   # 上传工程（跳过构建产物/签名材料/浏览器 profile）
python scripts/mac.py find                        # 扫 192.168.100.1-254，认 chendeMacBook-Pro.local
```

可用环境变量覆盖默认值：`MAC_HOST=192.168.100.x MAC_USER=chen MAC_KEY=~/.ssh/id_ed25519_mac ...`。
`mac.py` 已内置 `DEVECO_SDK_HOME` 与 DevEco 工具 PATH，直接调 `hvigorw` / `ohpm` / `hdc` 即可。

同步行为：
- 跳过 `node_modules / oh_modules / .hvigor / build / .workbuddy / .auth / .edge-profile` 与 `*.p12 *.cer *.p7b *.hap *.app`；
- 远端 `build-profile.json5` 一旦被写入签名（含 `storePassword`），本地同步**不会覆盖它**（保护 Mac 上的签名配置）。

## 实测记录（2026-12-15）

- `python scripts/mac.py ping` 通过：`chendeMacBook-Pro.local` / 27.2.1 / arm64 / Xcode 27.2；模拟器 `Pilot` 在 `127.0.0.1:10001`。
- 同步 46 个文件到 `/Users/chen/mijia-harmonyOS`。
- 修正 `entry/build-profile.json5` 的 `apiType` 为 `stageMode` 后：
  - `hvigorw assembleHap --mode module -p product=beta -p buildMode=debug --no-daemon` → **BUILD SUCCESSFUL**，产物 `entry/build/beta/outputs/default/entry-default-unsigned.hap`，`pack.info` 里 `bundleName=cn.izifeng.www.mijiaBeta`，`compatible/target=20`。
  - `hvigorw assembleHap --mode module -p product=default -p buildMode=release --no-daemon` → **BUILD SUCCESSFUL**，产物 `entry/build/default/outputs/default/entry-default-unsigned.hap`，`bundleName=cn.izifeng.www.mijia`。
- 唯一警告：`No signingConfig found for product beta/default`（签名未配置，产物为 unsigned，不能安装到模拟器/真机）。

## 两个注意事项

1. **Git Bash 会改写以 `/` 开头的参数**：调用 `sync/get/put` 时加 `MSYS_NO_PATHCONV=1`；`mac.py` 里也有 `_norm_remote` 拦截检查。
2. **模拟器 hdc 僵死过**：kill 掉 Emulator 后用 `Emulator -start Pilot -hdcPort 10001` 重启（当前已是此参数）；操作 hdc 前先 `hdc list targets` 确认为 `127.0.0.1:10001`。
3. 下一步要跑模拟器需要在 Mac 的 DevEco 里给 `beta` 产品做一次「自动签名」（需要华为开发者账号登录），或在 `signing/` 放好测试签名材料后 `node scripts/apply-signing.mjs`。
