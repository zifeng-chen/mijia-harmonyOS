# 米家助手 · 纯血鸿蒙客户端（从 0 重写）

基于 [MijiaDeck](https://github.com/Songmanual/MijiaDeck) 的功能与业务规则，**clean-room 全部重写**的 HarmonyOS NEXT 客户端。
不自建服务器：客户端直连小米云（网页/扫码登录 → `api.mijia.tech`）。

- 目标形态：手机 / 平板 / PC / 折叠屏；服务卡片
- 测试包：`cn.izifeng.www.mijiaBeta`（product `beta`，debug，测试签名）
- 上架包：`cn.izifeng.www.mijia`（product `default`，release，上架签名）
- 工程基线：HarmonyOS Stage 模型，**最低兼容 HarmonyOS 6**（`compatibleSdkVersion` / `targetSdkVersion` = `6.0.0(20)`，API 20）

## 文档

- **[项目交接文档](docs/项目交接文档.md)** ← **换环境/换人接手先看这篇**（现状、架构地图、协议要点、从零跑起来、待办、踩坑）
- [鸿蒙工程与签名指南](docs/鸿蒙工程与签名指南.md) ← **Mac 构建 / 签名先看这篇**
- [Mac 构建机连接说明](docs/MAC_SSH.md)（`scripts/mac.py` 远程同步 / 构建 / 自检）
- [MijiaDeck 深度解读](docs/MijiaDeck-深度解读.md)（业务规则、协议、摄像头链路、鸿蒙映射、方案 A 实测）
- [摄像头技术方案（原项目提取）](docs/摄像头技术方案-原项目提取.md)（MijiaDeck 如何接入摄像头、如何看实时画面、命令/补丁/诊断与鸿蒙拆解）
- [网页登录可行性实测（方案 A）](spike/web-login/README.md)
- [协议 Spike（Node，clean-room）](spike/mijia-protocol/README.md)

## 当前已实现（2026-12-16，最新状态见交接文档）

- 协议层（ArkTS，`entry/src/main/ets/core/`）：RC4/SHA 签名、网页登录 cookie 换 `ssecurity`/`serviceToken`、token 探活与静默刷新、家庭/设备/场景、开关批量读写、属性读写、动作（含小爱文字指令 `in=[text,0]`）、温湿度批量读数、`miot-spec.org` 规格解析。
- 登录策略（按 `deviceInfo.deviceType`，已在 5 种模拟器上实测）：
  | 设备形态 | deviceType | 登录方式 |
  |---|---|---|
  | 手机 / 折叠屏 / 三折叠 | `phone`（含 foldable/triplefold，系统上报均为 phone） | **手机号登录**：小米官方网页登录页（ArkWeb，唯一 WebView），短信验证码 / 密码 |
  | 平板 | `tablet` | **扫码登录**：原生 `QrLoginView`（Canvas 自绘二维码 + 长轮询，无 WebView） |
  | PC | `2in1` | **扫码登录**：同平板，桌面窗口形态 |
  DEBUG 包两种登录页都有「预览界面」入口（release 不显示）。截图：`docs/screenshots/{tablet-qr,pc-qr,trifold-login,foldable-login}.jpg`。
- 原生页面：
  - 主页：家庭、房间/场景 tab、响应式网格、5 秒状态轮询、5 分钟温湿度、点卡片进详情
  - 设备详情：灯光（亮度/色温/颜色预设，松手写+回读）、多路面板（子路开关）、传感器读数、小爱音箱（音量/静音/切歌/文字指令）、摄像头占位与信息、诊断报告弹层
  - 快捷控制：小爱文字指令 + 常用设备 + 场景
  - 设置：账号摘要、自动刷新、版本信息、退出登录
  - 服务卡片（FormExtensionAbility）：2*4 / 4*4，显示在线统计与最多 4 个设备开关，支持刷新消息与切换开关，点击打开快捷控制
  - 系统返回键逐层关闭弹层/页面
- DEBUG 包在登录页有「预览界面」入口（离线示例数据，`release` 不显示），可直接在模拟器验证全部页面；截图见 `docs/screenshots/`。

## 快速开始（Mac + DevEco Studio）

1. DevEco Studio 打开本仓库根目录，等待同步完成。
2. 按 `docs/鸿蒙工程与签名指南.md` 第 4 节配置 `beta`（测试签名）与 `default`（上架签名）。
3. 校验并构建：

```bash
node scripts/verify-signing.mjs
bash scripts/build-mac.sh
```

## 目录

```
AppScope/ entry/ hvigor/          # HarmonyOS 工程骨架
build-profile.json5 ...           # 双产品（default / beta）与 bundleName
signing/                          # 签名材料（gitignore；只保留说明与模板）
scripts/                          # 签名写入/校验、Mac 构建脚本
docs/                             # 解读、工程与签名指南
spike/                            # 协议验证（Node / Playwright，不参与鸿蒙构建）
```
