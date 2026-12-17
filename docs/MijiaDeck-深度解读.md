# MijiaDeck 深度解读（面向纯血鸿蒙重写）

> 解读对象：https://github.com/Songmanual/MijiaDeck
> 解读时点：2026-12-15；本地参考克隆：`.workbuddy/ref/MijiaDeck`（main @ `4988f31`，最新 tag `v1.1.2`，2026-11-07）
> 参考的依赖源码：`.workbuddy/ref/mijia-api`（mijiaAPI `v5.0.0`，@ `2cc61f2`）
> 仓库状态：66 stars / 9 forks / 7 open issues（GitHub API，2026-12-15）

---

## 0. 一句话结论

MijiaDeck 是一个 **Python + PySide6 的 Windows 桌面壳**，自身不做协议，所有米家能力都来自 **mijiaAPI 5.x（GPL-3.0）** 这个 Python 库；摄像头是另一条独立链路，靠**随包附带的 Java 中继组件**（基于 `eugeneRover/micam`，上游无明确许可证）把米家 CS2 摄像头流转成 `127.0.0.1` 上的 MPEG-TS，再交给 Qt 播放。

因此对纯血鸿蒙（ArkTS/ArkUI + Stage 模型）而言：
- **UI、托盘、Qt 控件、SiliconUI 全部不可复用**，只能复刻行为与设计；
- **业务规则、数据模型、错误文案、测试用例、本地数据格式可高保真复用**；
- **真正的硬骨头是两件事**：① 用 ArkTS/NDK 重写 mijiaAPI 协议层（扫码登录、RC4/SHA 签名、端点、MIoT 规格解析）；② 摄像头（P7P7/CS2 + MISS + 本地 TS + H264/H265 解码 + 音频），且存在**许可证未决**风险；
- Windows 特有的“系统托盘 + 悬浮快捷窗”在鸿蒙上没有一一对应物，要 redesign 成 **服务卡片 / 通知 / 快捷方式 / 悬浮窗（需授权）/ 前台长时任务** 的组合。

---

## 1. 定位、版本、许可证

| 项 | 内容 |
|---|---|
| 名称 | MijiaDeck · 米家/小米智能设备 Windows 桌面控制台（非官方） |
| 来源 | 基于 `huanyuejue/MiHome-Windows` 改进，保留上游署名 |
| 许可证 | **GPL-3.0-or-later**；上游 micam 分发许可**未确认**（见 `THIRD_PARTY_NOTICES.md`） |
| 版本 | v1.1.2（v1.0.0 → v1.0.1 → v1.0.2 → v1.1.0 → v1.1.1 → v1.1.2） |
| 技术栈 | Python ≥3.10（开发用 3.12）、PySide6 6.8.3、mijiaAPI ≥5,<6、qrcode、qtawesome、numpy、typing_extensions |
| 摄像头 | Java 21 编译的 `camera-relay.jar` + `jlink` 裁剪的 Temurin JRE（随机端口本地 HTTP MPEG-TS + GOP 缓存补丁） |
| 打包 | PyInstaller 6.16 onedir（`tools/build_portable.py`，产出便携 ZIP + SHA256）；备用 Nuitka（`build.ps1`） |
| 平台 | Windows 10 1903+ / 11 x64（深度依赖 Win32 API：无边框窗口命中测试、DWM、注册表自启、系统托盘） |
| 代码量 | 自研：`app/core` 3.0k 行 + `app/ui` 10.2k 行；第三方 UI 框架 `app/siui` 14.0k 行；测试 28 文件 3.4k 行；`tools` 1.3k 行；`CameraRelay.java` 185 行 |
| 数据目录 | 打包态 `%LOCALAPPDATA%\MijiaDeck\`；源码运行在仓库根；登录凭据 `~/.config/mijia-api/auth.json` |

**许可证提醒（做鸿蒙版前必须定调）**：GPL-3.0 具有传染性。若直接移植其代码/设计并结合 mijiaAPI 代码，鸿蒙版需以 GPL-3.0 兼容方式开源，且应用市场分发、隐私合规、第三方声明都要提前评估。摄像头部分不能把 micam 代码“洗”进你的项目。

---

## 2. 功能全景

### 2.1 登录（`app/ui/login_dialog.py` + `service.qr_login_begin/qr_login_wait`）
- 三步式 UI：获取中 → 显示二维码（本地用 `qrcode` 渲染 `loginUrl`）→ 失败可“重新获取二维码”。
- 先尝试静默刷新 token；能刷新则 `refreshed=True` 直接免扫码。
- 扫码等待是**最长约 120s 的 HTTP 长轮询**，必须在后台线程跑；`login_dialog` 用 `_generation` 丢弃过期的长轮询回调。
- 认证文件损坏时自动隔离为 `auth.json.corrupt` 并降级为未登录（`MijiaService._init_api`）。

### 2.2 主界面（`app/ui/main_window.py`，1994 行）
- 自绘无边框标题栏（`WindowCaption`）、品牌区、最小化/最大化/关闭；通过 `WM_NCHITTEST` 做边缘缩放与标题栏拖动；Win32 双击最大化。
- 顶栏：家庭下拉切换（`我的家庭` 多家庭隔离）、设备统计胶囊（共 N 台 / M 台在线 + 绿点光晕）、刷新按钮（带旋转动画）、更多菜单（编辑卡片 / 设置 / 设备诊断报告 / 关于）。
- 房间 tab 条（横向滚动 + 右侧房间菜单，含各房间设备数）：顺序为「场景（可关）→ 全屋 → 各房间（按名称排序，排除未知）」。
- 设备卡片网格：基准卡宽 212、高 92、间距 8；列数按视口宽度自适应，余数像素均摊到各列；隐藏态不建网格，显示时重建；主题/家庭/房间变化重建；切换带 160ms 淡入。
- 启动页（`LoadingPage`）带进度（3/8/25/45/55/65/75/80/90/100），30s 看门狗超时；底栏 `FooterBar`（版本号=检查更新、发现新版按钮、进度条 112×4、状态文案、退出登录/登录账号）。
- 右下角小爱悬浮球 `VoiceFab`（可关）：点击向左展开内联输入条，打字机占位提示，回车提交；仅有在线小爱音箱且设置开启时显示。
- 网络监听 `NetworkMonitor`：每 5s 对 `https://api.io.mi.com/` 发 HEAD（2.5s 超时；任何 HTTP 响应即视为网络可用），叠加 `QNetworkInformation`；断网/恢复驱动访问状态机（`ready / loading / unavailable / offline / signed_out`）；非 ready 时禁用控制（`service.set_control_access(msg)`）。
- 多账号切换：先停止轮询、收起托盘/摄像头/语音，`jobs.cancel_pending()`，串行队列里跑 `logout`，成功后清空所有状态。

### 2.3 设备卡片（`app/ui/device_card.py`，`core/device_controls.py`）
- 结构：左侧类别图标（24px，按 model 关键字选 mdi 图标，真实图标异步到位后替换）；中间名称（`device_title`：多路面板且名字不以“面板”结尾则加“面板”后缀）+ 副标题；右侧三态圆形电源钮（仅当 `supports_card_power` 且探测到可写 `on` 属性时显示）+ 摄像头播放按钮（右上 CAMERA 角标）或可调灯角标。
- 副标题（`device_subtitle`）：
  - 离线 → `房间 · 离线`（且不叠加温湿度）
  - 多路面板 → `房间[ · 设备温度 xx]` + 换行 + `panel_status`（`状态待确认` / `全部关闭` / `全部开启 · N 路` / `部分开启 · N 路`）
  - 普通设备 → `房间 | 温湿度文案`
- 交互：点卡片空白（`has_device_details` 且在线）→ 灯打开灯光小窗，摄像头(.camera.)打开预览窗，其余无详情页；右键（`tray_eligible`）→ 加入/移出托盘窗口；电源钮读后写反转（同一串行任务内完成）。
- 点击后卡片 `set_busy` 防连点；回调前检查 `shiboken6.isValid`。

### 2.4 灯光小窗 / 托盘内嵌灯光页（`app/ui/light_controls.py`）
- 可用控件完全由设备实际可写属性决定（`light_controls(detail.props)`）；不显示任何不支持的项；普通开关灯只有一个 on 属性时，直接 `reject()` 不弹第二层页面。
- 支持三类：亮度（0–100 滑块，映射到 `range[0..max]`，按 step 对齐）、色温（0–1000 归一化映射到 `range[low..high]`，按 step 对齐）、颜色（系统取色器 → 24 位 RGB 整数）。
- 交互约束：只有电源状态明确为 `True` 才允许调亮度/色温/颜色；拖动过程仅预览，**松手才写**；每 2s 轮询属性（滑块按住/写入中/读请求在途时跳过）；写入成功后强制回读（灯可能自动点亮，不假设电源状态不变）；用 `_interaction_revision` 丢弃过期读数。
- 同一套控件既做独立对话框（480 宽），也可嵌入托盘快捷窗口作为子页（336 宽）。

### 2.5 场景（`core/service.py: scene_list / run_scene`，`app/ui/scene_card.py`）
- 只读/执行米家 APP 中已有的**手动场景**：`GetSimpleSceneList` → `manual_scene_info_list` → `SceneInfo{scene_id,name,home_id,home_name}`；执行 `NewRunScene`，返回值为假即失败。
- 场景卡：名称 + 家庭副标题 + 圆形播放按钮，点击即执行（无二次确认），执行中置忙碌态；空态文案“暂无场景，可在米家 APP「智能」中添加”。
- 主页“场景”tab 位于最左侧（设置可关）；切家庭时场景缓存失效重拉；启动即预取。

### 2.6 小爱音箱（`core/models.py: is_speaker`，`ui/tray/audio_bar.py`，`voice_fab.py`，`quick_window.py`）
- 判定：`"wifispeaker" in model`（不限定 xiaomi 前缀）。
- 播放控制栏：标题按钮 = 当前受控音箱名（下拉切换：自动 = 第一个在线音箱，或固定某台；离线不可选；记住 `default_speaker_did`）；上一首/“播放暂停”/下一首 + 音量滑块。**注意：中间按钮实际是静音切换（写 `mute-2` 布尔值），图标按 muted 状态显示 play/pause，不是真正的播放/暂停状态。**
- 属性名解析（`audio_bar._fetch_state`）：先 `device_detail` 拿 spec；`volume` 取范围与名字；mute 优先 `mute-2`，否则首个以 `mute` 开头且可写、且不是 `mute-4`（麦克风）的属性；然后 `read_props([vol, mute])`。音量写入后 6s 内对回读值做“目标值确认”保护，避免云端缓存滞后导致滑块回跳。
- 动作：`previous` / `next`；文本指令 `execute-text-directive`（`_in=[text, 0]`，第二项 0=非静默）。
- 文字入口两处：主界面悬浮球、托盘快捷窗底部输入条；回车发送、清空输入、提示“已告诉小爱同学：xxx”；默认音箱离线自动回退并把偏好重置为“自动”。

### 2.7 托盘快捷窗口（`app/ui/tray/*`，Windows 差异化核心）
- `TrayController`：托盘图标（浅/深系统配色两套图标）、左键/双击切换快捷窗显隐（带双击去抖）、右键菜单（显示主窗口/编辑卡片/设置/托盘悬浮窗位置还原/退出）；首次运行有一次性引导 `tray_intro.py`。
- `TrayQuickWindow`（无边框置顶 Tool 窗，400 宽 + 阴影 pad，固定列表高 310，每行 58）：
  - 顶部音频栏（见 2.6）；无音箱时显示拖动把手；
  - 标题行“快捷控制”+ 单/双列切换按钮（写 `tray_columns` 1/2）+ 编辑卡片按钮；
  - 设备/场景混排网格（`tray_store` 的 `order` 统一排序；缺失兜底：设备在前场景在后）；设备行：状态点、名称/副标题（房间+温湿度/离线/面板状态，超宽省略）、电源钮、摄像头播放钮或可调灯角标；点击行内（可打开详情的在线设备）→ 灯在浮窗内嵌打开灯光页，摄像头关闭浮窗并打开预览窗；场景行：主题色点 + 名称/家庭 + 播放圆钮；右键“从托盘窗口移除”；
  - 底部小爱输入条（有在线音箱才显示）；“暂无卡片 / 点击右上角编辑图标添加”空态；
  - 拖动顶部空白/把手移动，按“屏幕名 + 逻辑坐标”存 `tray_position`，重启恢复；`reset_position` 还原；
  - 失焦/鼠标离开 300ms 后自动隐藏（但切换到本应用其他窗口时不隐藏）；窗口高度按子控件累加显式算出，避免闪烁。
- `TrayManagerDialog`：设备 / 场景双 tab，勾选加入 + 统一排序页拖拽排序；设备清单按 `tray_eligible` 过滤；场景需在线拉取。
- 托盘数据 `tray.json`：`{version:1, devices:[did], scenes:[{scene_id,name,home_id,home_name}], order:[{type,id}]}`；`set_device_selected` 保持三处顺序一致。

### 2.8 设置（`app/ui/settings_dialog.py`）
- 两个分类页：
  - **主题界面**：外观模式（跟随系统/浅色/深色）；主题色（绿 `#00cc92`、粉 `#db2777`、黄 `#eab308`、蓝 `#2563eb`，以及自定义 `#RRGGBB` + 取色器）；界面缩放（50%–200%，可编辑下拉，任意百分比，重启生效，可一键重启）；小爱悬浮球开关；显示场景选项卡开关。
  - **应用功能**：开机自启动（写 HKCU Run，仅打包版可用）；默认指挥的音箱；系统托盘开关（关闭窗口时最小化到托盘）；以系统托盘方式启动（依赖父开关；首次/新版本启动会先显示一次主界面）；隐藏无可控制功能的设备（无 spec 或无属性）；自动检测新版本（GitHub Releases，启动后延迟 3s，API 失败回退 releases/latest 重定向解析）。
- 主题切换是“重建式刷新”：全局 QSS 替换 + siui 色组切换 + 重建卡片网格/托盘整窗/各对话框。

### 2.9 设备诊断报告（`core/diagnostics.py`，`ui/diagnostic_dialog.py`）
- `schema: mijiadeck-device-diagnostic/1`，Markdown 包 JSON 代码块，用户自行复制到 GitHub Issue，不上传。
- 内容白名单：应用版本/OS、设备 model/spec_type/firmware/online/kinds/cloud_region、公共 MIoT 规格声明（服务/属性/动作/事件/范围/枚举）、SDK 缓存（无事件/notify/参数）、摄像头观测（阶段、错误码、时间线、vendor_id、协议、授权字段齐全性、http/cloud 码、是否收到视频、分辨率、编解码、GOP bootstrap、播放器错误分类）。
- 明确排除：凭据、did、名称、房间、密钥、媒体地址、画面、当前读数。
- 摄像头诊断阶段：`idle/power/authorization/relay/session_auth/media/decode/playing/stream`；错误码集合见 `diagnostics.CODES`。

### 2.10 外观体系
- 调色板由 `app/ui/si_theme.py` 统一导出（`SiColors` 全部是内联样式取值），`theme_service.py` 解析 system/light/dark，未知回退深色。
- 字体 `Microsoft YaHei UI`，正文 9–10.2pt；圆角卡片 14、托盘面板 6、托盘行 9。

---

## 3. 代码结构与分层

```
run.py                      入口：标准流修复 → 高 DPI → 主题 → 单实例(QLockFile+QLocalServer) → MainWindow → tray intro → start()
app/
  core/                     与 UI 无关的业务层（3.0k 行）
    service.py              唯一 import mijiaAPI 的适配层（1055 行）
    models.py               DeviceInfo / PropInfo / ActionInfo / DeviceDetail / SceneInfo
    device_controls.py      角色识别、卡片能力、托工资格、灯光/温湿度解析（纯函数为主）
    camera_access.py        CS2 授权：Curve25519 临时密钥 + miss_get_vendor + 字段校验
    camera_preview.py       CameraSession：拉起 Java 中继、解析 stdout 协议、命令/停止
    jobs.py                 JobExecutor：单线程串行优先级队列（generation 取消）
    availability.py         NetworkMonitor + 统一状态文案 + 音箱提示
    cache.py                devices_cache.json（v4：devices/known_power/metrics）
    settings_store.py       settings.json 读写、迁移、默认值、Windows 自启
    tray_store.py           tray.json 读写（devices/scenes/order）
    account_store.py        account_profiles.json：按账号隔离 tray/workbench/speaker
    _json_store.py          数据目录解析、旧目录迁移、原子写 JSON
    icon_store.py           device_icons.json + icons/<model>.png
    spec_zh.py              属性/动作中文兜底表（精确匹配 → 去尾号匹配）
    diagnostics.py          设备诊断报告生成（白名单、大小限制）
    update_checker.py       GitHub Releases 检查与版本比较
    http_timeout.py         给 SDK 的 requests 局部套 3.05s/8s 超时
  ui/                       PySide6 界面层（10.2k 行）+ siui 组件库（14.0k 行，第三方）
    main_window.py          主窗口/状态机/轮询/网格/多账号
    device_card.py, scene_card.py, power_button.py, camera_play_button.py
    light_controls.py, camera_preview.py, camera_canvas.py, device_dialog.py
    login_dialog.py, settings_dialog.py, about_dialog.py, diagnostic_dialog.py
    tray/controller.py, tray/quick_window.py, tray/audio_bar.py, tray/manager_dialog.py
    voice_fab.py, footer_bar.py, room_tabs.py, loading_page.py, toast.py, theme_service.py, si_theme.py
  siui/                     第三方 PySide6 组件/主题/动画框架（SiliconUI 派生，独立许可）
tests/                      28 个离线单测（界面交互、角色、拆分开关、托盘、摄像头拖动、诊断、更新…）
tools/                      打包、图标生成、截图、摄像头后端构建、便携包测试、站点生成
tools/camera_relay/         CameraRelay.java + stream_bootstrap_patch.py + README
docs/                       兼容性、诊断说明、依赖来源、各版本 release notes、官网静态页
```

**线程模型（重要）**
- 所有米家网络调用进入唯一 `JobExecutor` 线程（`PriorityQueue`，priority 越小越先；默认 10，设备列表 0，加载阶段状态/读数 1，图标/名称 20）。原因：上游 `requests.Session` 无线程安全承诺且自带 0.5s 防限流延时；单线程天然节流。
- 结果经 Qt 信号回主线程执行回调；`generation` 在退出登录时自增，丢弃旧账号的排队任务与回调（在途任务自然跑完，退出任务排在其后）。
- 摄像头另起：`camera-relay-connect` 线程 + Java 子进程 + 状态读取线程；UI 用 `QMediaPlayer` 解码。
- 更新检查走独立线程，不占设备任务队列。

**启动与加载时序**
1. `MainWindow.start()` → 后台 `login_status()`（内部 `available` 有 60s 缓存，靠 `check_new_msg` 探活）。
2. 有登录：`account_store.activate(userId)`（按 sha256(userId) 切换账号配置）→ `_startup_load()`：有 `devices_cache.json` 立即渲染并后台刷新状态/读数；无缓存走全屏加载 `list_devices(progress)`。
3. 未登录：`LoginDialog` 模态扫码；成功后 `_after_login_check(True)`。
4. 3s 后后台检查更新（可关）。

**设备列表加载（`service.list_devices`）**
- `get_homes_list()`（`/v2/homeroom/gethome_merged`，含 `roomlist[].dids[]`）
- `get_devices_list()`（对每个 home 调 `/home/home_device_list`，limit 200，`start_did` 翻页）
- `get_shared_devices_list()`（`/v2/home/device_list_page`，仅取 `owner==True` 的项，`home_id="shared"`）
- 用 `roomlist[].dids` 反查 did → (家庭名, 房间名)，找不到则 `("未知","未知")`
- 产出 `DeviceInfo`，并顺手填充 `_device_index[did] = (model, spec_type, name)`
- 候选 = `is_light or is_status_candidate`；对候选按 spec_type 并发（≤8 线程、同 spec_type 去重）拉 spec；灯算 `light_features`；可读的 `temperature/relative-humidity/humidity` 写入 `metric_features`
- `prepare_device_cards()` 算 `switch_channels`（父 did 以 `.sN` 结尾的数字子设备）
- 结果按 `(home_name, room_name, name)` 排序

**缓存与持久化文件**
| 文件 | 位置 | 说明 |
|---|---|---|
| `auth.json` | `~/.config/mijia-api/` | 上游凭据：`ua, ssecurity, userId, cUserId, serviceToken, passToken, deviceId, pass_o, expireTime, saveTime` 等 |
| `<spec_type去冒号>.json` | 同 auth 目录 | mijiaAPI 规格缓存，`version=2` |
| `settings.json` | 数据目录 | 见 2.8；`version=1`，含 `tray_position`、`last_started_version` |
| `tray.json` | 数据目录 | 托盘设备/场景/顺序 |
| `workbench.json` | 数据目录 | 旧版遗留（账号隔离快照里会一起备份/恢复） |
| `devices_cache.json` | 数据目录 | v4：设备列表 + 开关记忆 + 温湿度文案 |
| `account_profiles.json` | 数据目录 | 多账号配置：`owner`(sha256 userId) + `profiles` 快照 |
| `device_icons.json` / `icons/` | 数据目录 | 图标 URL 映射与 PNG 文件（URL 为 9999 年过期 CDN 地址） |

原子写：同目录 `.tmp` + `os.replace`；读失败一律回默认值，缓存只加速不添堵。

---

## 4. 必须逐条复刻的业务规则（`device_controls.py` / `service.py`）

### 4.1 角色分类（只看云端 model 与 spec_type，不看可改名的 name）
```
kinds = set(model.lower().split('.')) ∪ { spec_type 中 ':device:([^:]+):' 捕获段 }
is_light        : ':device:light:' in spec_type 或 model 段含 light/lamp/bulb
is_switch       : ':device:switch:' in spec_type 或 '.switch.' in model
is_direct_power : is_switch 或 model 段含 plug/outlet 或 ':device:outlet:' in spec_type
is_camera       : kinds ∩ {camera, ip-camera}
supports_card_power: 有 switch_channels → False；灯/直控电源 → True；
                     否则 kinds ∩ {television,tv,washer,washing-machine,dryer,air-conditioner,
                     aircondition,airconditioner,fan,air-purifier,airpurifier,purifier,
                     humidifier,dehumidifier,heater,water-heater} 非空
tray_eligible   : 有 switch_channels 或 supports_card_power 或 is_camera 或
                  kinds∩{speaker,wifispeaker} 或 有温湿度读数(metric_features 非空)
is_status_candidate: kinds ∩ {sensor, temperature-humidity-sensor, temperature-sensor,
                  humidity-sensor, motion, motion-sensor, magnet, contact-sensor, door,
                  door-sensor, occupancy-sensor, occupancy, presence, presence-sensor, human,
                  air-monitor, smoke, smoke-sensor, gas-sensor, water-leak-sensor, waterleak,
                  plant-monitor, plantmonitor}
has_device_details: 有 switch_channels 或 is_direct_power → False；灯看 light_features 非空；否则 is_camera
```
- **路由器不提供快捷电源、不进托盘**（category 不在集合内）。
- 面板（多路开关）本体只展示各路状态，不提供本体开关，不能写；对面板调用 `write_prop/run_action` 直接报错“面板本体仅展示信息，请操作对应灯路”。

### 4.2 拆分通道（多路开关/面板）
- 云端会下发 `did = "<父did>.s<数字>"` 的独立子设备；`_device_address(did)` 拆为 `(父did, siid)`。
- 拉 spec 后按 `method.siid == siid` 过滤 `properties/actions`（不修改共享 spec 缓存）。
- 属性/动作请求一律用**父 did** 作为 `did`（`_build_shared_device` 里 `dev.did = 父did`），siid 即通道号。
- `switch_channels` 只收“父是 is_switch 且 did 前缀为 `父did.s` 且后缀纯数字”的子设备。
- 共享设备（上游 `mijiaDevice` 构造失败）用 `mijiaDevice.__new__` 手工组装，字段：`api, did(硬件地址), model, name, sleep_time=0.5, prop_list, action_list`；`prop_list` 同时注册 `-` 和下划线别名（同一对象，UI 按对象 id 去重）。

### 4.3 开关状态与轮询
- 主窗口 `_known_power: did -> True/False/None`；`None` 既可能“未探测/读失败”也可能“无能力”（UI 侧靠 `supports_card_power` 区分按钮是否显示）。
- `power_states(dids)`：先 `_supports_card_power` 过滤 → `_specs_for`（内存 spec 缓存 + 磁盘缓存；缺失才网络，8 线程并發、按 spec_type 去重）→ 找可写布尔属性且名字 `on` 或以 `on-` / `on_` 开头（`_find_on_method`；注意 `on-2` 在部分设备是“按键”，所以快捷电源只认 `on` 或 `on-*`，而 `_find_on_method` 未排除 `on-2`——移植时保持等价并留意）→ 拼批量查询 `{did: 硬件did, siid, piid}`，每批 **15** 条调 `get_devices_prop` → 按 `(did,siid,piid)` 映射回状态；`code != 0` 或无 value 记 `None`（下轮重试）。
- 轮询：主窗口每 **5s** 一次（`_POLL_INTERVAL_MS`），只查**当前可见且在线**的设备 + 这些设备的在线 `switch_channels`；`_poll_in_flight` 防重入；离线设备不查、不记忆（云端返回的是过期缓存）；失败只记日志。
- 温湿度每 **5min** 一次（`_METRICS_INTERVAL_MS`），只对可见在线且 `known_power[did] is None` 的设备（有开关的设备不读温湿度）。首次加载时先探测电源能力，再对剩余设备读读数。
- 快速开关 `toggle_power(did)`：读当前值 → 取反 → 写；读与写必须在同一串行任务里，避免轮询插入的读后写竞态。
- 写状态 `set_power_state` 直接用 spec method 拼 `set_devices_prop([{did: 硬件did, siid, piid, value: state}])`，不走 `mijiaDevice.set`（少网络往返）；返回值 `code ∈ (0,1)` 视为成功，否则报错。

### 4.4 温湿度与文案
- 指标名：`temperature`；湿度 `relative-humidity` 或 `humidity`；只读属性，每设备每个指标取第一个命中项。
- 单位换算启发式：温度 `abs(v) > 60` 则 `/10`；湿度 `> 100` 则 `/10`（有些设备以 0.1 步进存整数）。
- 文案：温度 `f"{v:.1f}°C"`，湿度 `f"{v:.0f}%"`，空格拼接；都无效返回 `None`。

### 4.5 灯光能力解析（`light_controls(props)`）
```
规范化属性名：name.replace('_','-') 再去掉尾部 -数字
brightness        → brightness
color-temperature → temperature
color / rgb       → color
仅保留 writable 且 type ∈ {uint,int,float}：
  brightness/temperature：需要 range 存在且 len>=2 且 range[0] < range[1]
  color：type ∈ {uint,int}，不能有 value-list，range（若有）必须覆盖 0..0xFFFFFF
每种 kind 只取第一个命中项（setdefault）
```
- 灯光详情用 `service.device_detail(did)` 走 `mijiaDevice` 路径（`prop_list` 按对象 id 去重），返回 `PropInfo{name, desc, type, readable, writable, range, value_list}` 与 `ActionInfo`。
- 写入前 `_require_control_access` 且经过 `mijiaDevice.set` 的类型/范围/枚举校验（bool 归一化、int/uint 范围与步长、float、string、value_list 校验）；属性 `range` 为三元组 `[min,max,step]`。

### 4.6 动作与 `_in`
- `run_action(did, name, params)`：对 `execute-text-directive / play-text / play-music / play-radio` 等文本类动作，用 `_in` 关键字传参：`params` 是 list/tuple 就用它，否则包成 `[params]`；`execute-text-directive` 只有一个元素时自动补 `0`（非静默）。其他动作：list/tuple 原样作 `value`，标量包成 `[params]`。
- 无参的 `execute-text-directive` / `play-text` 提前报“动作 X 需要文本参数”。
- 上游 `mijiaDevice.run_action(name, **kwargs)` 会把 `_in` 去掉下划线后放进请求字段。

### 4.7 图标与名称本地化
- 图标：对缺失的 model 调 `/v2/productconfig/get_icon`（POST，`{icon_name:"icon_real", model}`，**不跟随重定向**，只取 302 的 `Location`）→ 下载 PNG 缓存到 `icons/<安全文件名>.png`；失败仅内存记 None，本次会话不再重试。
- 名称本地化：云端 name 是纯 ASCII 时视为未改名 → ① 已缓存 spec 的中文 `name`（零网络）；② `https://home.miot-spec.com/p/<model>` 的页面 JSON（`script[data-page="app"]` → `props.product.name`，仅取含中文的）；失败也缓存 None（防止慢查询堵串行队列）；同型号多台重名时追加 `·<did 后 3 位>`。

### 4.8 设置默认值与边界
- `theme` 取值非法回退 `system`；`theme_color` 只认 `green/pink/yellow/blue` 或 `#rrggbb`；`ui_scale` 认档位或钳制到 `[0.5, 2.0]`；`tray_columns` 只认 1/2；`tray_position` 只认 `{screen:str, x:int, y:int}`。
- 托工资格裁剪 `prune_tray_selection`：删除明确不合格的已选设备，但保留“暂时缺失的设备”（列表没返回）与场景；`is_status_candidate` 且 `metric_features is None`（未验证）也保留。
- `should_start_hidden`：`start_minimized && minimize_to_tray && tray_intro_seen && last_started_version == 当前版本`，且无 `--show-main` 参数。

### 4.9 账号配置隔离（`account_store`）
- `account_profiles.json = {owner: sha256(userId), profiles: {hash: {tray.json内容, workbench.json内容, speaker}}}`。
- 首次升级：只写 owner，不删旧数据（接管现有配置）；切换：快照旧 owner → 恢复新 owner（或空默认，并删 `devices_cache.json`）→ 写新 owner；退出：快照当前 → owner=None → 清空托盘/工作台/音箱偏好。

---

## 5. 摄像头远程预览链路（最重、也最需要评估）

**结论：这是 MijiaDeck 里唯一无法“照着业务规则重写”就搞定的模块。**核心协议实现在 `eugeneRover/micam`（Java），MijiaDeck 只提供 185 行的 `CameraRelay.java` 适配器和一串补丁。

**流程（`camera_preview.py` + `CameraRelay.java`）**
1. 摄像头在线且电源状态不是 `False`（休眠）；电源属性读不到不阻塞预览（v1.1.1 修复：未知电源仍尝试视频授权并隐藏电源钮）。
2. `build_camera_source(did, model, cloud_request)`：
   - 本地生成 **Curve25519** 临时密钥对（`Crypto.PublicKey.ECC`），`app_pubkey = 公钥 raw hex`；
   - 云端只读 RPC `/v2/device/miss_get_vendor`，body `{did, app_pubkey, support_vendors:"TUTK_CS2_MTP"}`；
   - 要求 `vendor.vendor == 4`（否则 `VENDOR_UNSUPPORTED`：“当前远程预览仅支持 CS2 摄像头”）；
   - 取 `vendor_params.p2p_id`, `vendor_params.init_string`, `public_key`, `sign` 与本地 private seed；校验字段非空、≤16384、无换行，`device_public` 为 64 位 hex。
3. 启动 Java：`java -Xmx96m -cp camera-relay.jar CameraRelay`，**9 行字段从 stdin 传入**（端口、随机路径 `/camera-<32hex>.ts`、uid、init_string、client_public、client_private、device_public、sign、quality 0/1/2）；绝不进命令行参数或磁盘；`_MEIPASS` 下清 DLL 搜索路径；无窗口启动。
4. CameraRelay 内部步骤：
   - `PHASE RELAY`：`RelaySession(Uid.parse(uid), InitString.servers(init), null).connect(45s)`（P7P7 UDP 打洞/中继）
   - `PHASE AUTH`：`PpppConnection(relay.socket(), session.relay(), null).start()` → `MissClient(connection)` → `authenticate(clientPublic, sign, 15s)` → `useSessionKey(MissCrypto.sessionKey(clientPrivate, devicePublic))`（X25519）→ `startVideo(quality, audio)`
   - `PHASE MEDIA`：20s 内等首个 `isVideo() && isKeyframe()` 包；`HttpStreamServer(port, path, null)` 启动并先 `publish(first)`；报 `INFO GOP_BOOTSTRAP`、`READY`
   - `STREAM`：循环 `nextMedia(1s)`；视频包 `server.publish`，20s 无视频帧则抛错；音频（仅当 audio=true）：codec 1027(A-law)/1026(μ-law) → `AUDIO 8000 <base64 PCM>`；1032 → `NOTICE AUDIO_UNSUPPORTED` 并关闭音频
5. 本地 HTTP 流：`http://127.0.0.1:<随机端口>/camera-<32hex>.ts`（MPEG-TS 封装）；`stream_bootstrap_patch.py` 给 `HttpStreamServer` 加了**内存 GOP 缓存**（≤16MiB / ≤400 帧，只缓存从关键帧开始的完整 GOP，溢出即作废等下一个 IDR），新观看者先原子回放缓存 GOP——解决长 GOP 摄像头打开超时。不写磁盘。
6. UI：`QMediaPlayer` 播放该本地 URL，`QVideoSink` 取帧画到 `CameraCanvas`；超时 25s 等首帧；`on_audio` PCM 用 `QAudioSink`（8kHz mono Int16，0.8 音量）播放。
7. 控制命令（stdin 单行）：`QUALITY 0|1|2`（0 自动 / 1 流畅 / 2 高清；切换时本地播放器重开以对齐编解码）；`AUDIO 0|1`；`PTZ 1|2|3|4` → MISS 加密消息 `0x112` 负载 `{"operation":n}`；`STOP`。另有 `0x104`/`0x105` 用于音频开/关通知。
8. 云台手势（`camera_canvas.py`）：按住拖动；位移阈值 12px、最小间隔 0.4s、一次手势只发一步（`_gesture_sent`）；方向：`|dx|>=|dy|` 时 dx>0→2(右) 否则 1(左)；否则 dy>0→4(下) 否则 3(上)；拖动后 `drag_busy`，需 1.5s 冷却且**后续有解码帧到达**才解锁（无到位反馈的保守方案）。仅 `chuangmi.camera.029a02` 显示拖拽提示并启用拖动。
9. 状态/错误协议：stdout 只输出 `READY`、`PHASE RELAY|AUTH|MEDIA`、`INFO VIDEO_CODEC H264|H265`、`INFO GOP_BOOTSTRAP`、`NOTICE AUDIO_UNSUPPORTED|CONTROL_FAILED`、`AUDIO 8000 <b64>`、`ERROR CONFIG|RELAY|AUTH|MEDIA|STREAM`、`EXIT`；不打印 URL/key/响应。错误文案映射见 `camera_preview.ERRORS`；诊断码见 `diagnostics.CODES`。
10. 生命周期：默认静音、默认流畅；最小化保留会话；关闭窗口/切账号/隐藏（非最小化）→ `STOP` 并在 0.35s 内没退出则 terminate/kill；新建会话等待上限 90s（含 45s relay + 15s auth + 20s keyframe）；总 UI 等待 100s。

**已验证范围**：仅 `chuangmi.camera.029a02` 有实机使用反馈；其他型号（含其他 vendor）未支持。`vendor==4` 才当 CS2，其他保留数值并标记 `unrecognized`。

---

## 6. 米家云端 / 协议层（`mijiaAPI v5.0.0`，鸿蒙必须重写）

> 源码参考：`.workbuddy/ref/mijia-api/mijiaAPI/{apis.py, devices.py, miutils.py}`。许可证 GPL-3.0。

### 6.1 登录与认证
- 基址：`https://api.mijia.tech/app`（mijiaAPI v3.0.0 起由 `https://api.io.mi.com/app` 迁到此地址，changelog 明确说明）。
  - **实测对比（2026-12-15）**：两个域名解析到完全相同的一组小米云端 IP（`110.43.87.16 / 202.69.4.15 / 220.181.106.173`），响应头同为 `Server: Tengine`，未签名 POST 均返回相同的 `{"code":0,"message":"auth error"}`；TLS 证书均为 DigiCert DV（分别为 `*.api.mijia.tech` 与 `*.api.io.mi.com`）。`mijia.tech` 域名 2016 年注册。结论：**两者是同一套小米云网关的不同域名，`api.mijia.tech` 不是需自建/第三方中转的服务器**。补充证据：访问官方登录入口 `https://account.xiaomi.com/pass/serviceLogin?sid=mijia` 时，302 跳转的目标带着 `callback=https://sts.api.mijia.tech/mijia/sts`（小米自己的安全令牌服务域名）。鸿蒙端建议做成可配置 base URL：主用 `api.mijia.tech`（mijiaAPI 5.x 当前在用），备用 `api.io.mi.com`。
  - 海外账号可能对应区域域名（`de/us/sg/ru/in/i2/tw.api.io.mi.com`，见 MijiaDeck 的 `diagnostics.region_from_url`），后续按账号区域实测。
- 登录：`https://account.xiaomi.com/pass/serviceLogin?_json=true&sid=mijia&_locale=zh_CN`
  - 先带 cookie（`deviceId, pass_o, passToken, userId, cUserId, uLocale`）GET serviceLogin：`code==0` 则取 `location` 再 GET，若响应 `ok`，读 cookies 入 auth_data 并取 `ssecurity` → 刷新成功；
  - 否则拿 `location` 的 query 参数拼 `https://account.xiaomi.com/longPolling/loginUrl?...&theme=&bizDeviceType=&_hasLogo=false&_qrsize=240&_dc=<ms>` GET → 得 `loginUrl/qr/lp`；
  - 微信/米家 APP 扫码后长轮询 `lp`（timeout 120s）→ 得 `psecurity, nonce, ssecurity, passToken, userId, cUserId, location` → GET `location` 拿回调 cookies（`serviceToken, cUserId, ...`）→ 写 `expireTime = now + 30d`、`saveTime`。
- 响应格式：部分 passport 响应带 `&&&START&&&` 前缀需剥掉；错误码非 0 抛 `LoginError(code, desc)`。
- Token 探活 `available`：auth_data 含 `ua, ssecurity, userId, cUserId, serviceToken`；60s 缓存；通过 `check_new_msg(refresh_token=False)`（`/v2/message/v2/check_new_msg`，`{begin_at: now-3600}`）验证，任何异常即 False。
- 请求头：`User-Agent`（存 auth 的 Android 风格 UA 字符串）、`accept-encoding: identity`、`Content-Type: application/x-www-form-urlencoded`、`miot-accept-encoding: GZIP`、`miot-encrypt-algorithm: ENCRYPT-RC4`、`x-xiaomi-protocal-flag-cli: PROTOCAL-HTTP2`、Cookie（`cUserId; yetAnotherServiceToken; serviceToken; timezone_id; timezone=GMT±hh:mm; is_daylight; dst_offset; channel=MI_APP_STORE; countryCode; PassportDeviceId; locale`）。
  - 注意 `api.mijia.tech` 与官方 `api.io.mi.com` 的 cookie/UA 兼容性由 mijiaAPI 维护者适配；鸿蒙端若直连，需要实测两者差异；MijiaDeck 的诊断 `region_from_url` 仍按 `api.io.mi.com` 域名判断地区，对 `api.mijia.tech` 会返回 `unknown`。

### 6.2 请求签名 / 加密（`miutils.py`）
每个 `POST` 请求 body 是 form 表单（`application/x-www-form-urlencoded`）：
```
nonce        = base64( int64 随机有符号大端(8B) || 分钟计数的大端字节(变长) )
signed_nonce = base64( sha256( base64decode(ssecurity) || base64decode(nonce) ) )
params       = { "data": json.dumps(payload, separators=(',',':')) }
rc4_hash__   = b64( sha1( "POST&" + uri + "&" + "data=" + params.data + "&" + signed_nonce ) )   # 按 params 插入序
for k,v in params: params[k] = b64( RC4( b64decode(signed_nonce), 丢弃前 1024 字节, v ) )
signature    = b64( sha1( "POST&" + uri + "&" + k1=v1&k2=v2... 加密后的 params(含 rc4_hash__) + "&" + signed_nonce ) )
最终 body    = 加密后的 params + { signature, ssecurity, _nonce: nonce }
```
- 响应：先按明文 JSON 解析；失败则 `decrypt(ssecurity, nonce, text)`：RC4 解密（同样丢 1024 字节）→ UTF-8；若不是 UTF-8 则视为 gzip 解压再 UTF-8。`code != 0` 或缺 `result` 抛 `APIError(code, message)`。
- 鸿蒙实现提示：RC4 需自行实现或走 NDK（HarmonyOS CryptoFramework 不一定提供 RC4）；SHA-1/SHA-256/base64 可用系统能力；X25519 也需确认 CryptoFramework 支持情况，否则用 NDK（OpenSSL/libsodium）。
- 客户端常量：`api_base_url`、`locale`（`zh_CN`）、`deviceId`（16 位）、`pass_o`（16 位 hex）、`ua`（首次生成并持久化）等都要写入 auth 存储。

### 6.3 端点清单（MijiaDeck 实际用到）
| 用途 | URI / 方法 | 请求体要点 |
|---|---|---|
| 家庭列表 | `/v2/homeroom/gethome_merged` POST | `{fg:true, fetch_share:true, fetch_share_dev:true, fetch_cariot:true, limit:300, app_ver:7, plat_form:0}` → `result.homelist` |
| 家庭设备 | `/home/home_device_list` POST | `{home_owner:<home.uid>, home_id:<int>, limit:200, start_did, get_split_device:true, support_smart_home:true, get_cariot_device:true, get_third_device:true}` → `device_info[]`, `has_more`, `max_did` |
| 共享设备 | `/v2/home/device_list_page` POST | `{ssid:"<unknown ssid>", bssid:"02:00:00:00:00:00", getVirtualModel:true, getHuamiDevices:1, get_split_device:true, support_smart_home:true, get_cariot_device:true, get_third_device:true, get_phone_device:true, get_miwear_device:true}` → `list[]` 过滤 `owner==True` |
| 手动场景列表 | `/appgateway/miot/appsceneservice/AppSceneService/GetSimpleSceneList` POST | `{app_version:12, get_type:2, home_id:str, owner_uid}` → `manual_scene_info_list` |
| 执行场景 | `/appgateway/miot/appsceneservice/AppSceneService/NewRunScene` POST | `{scene_id, scene_type:2, phone_id:"null", home_id:str, owner_uid}` → bool |
| 读属性（批量） | `/miotspec/prop/get` POST | `{params:[{did,siid,piid},...], datasource:1}` → `[{did,siid,piid,value,code,updateTime}]` |
| 写属性（批量） | `/miotspec/prop/set` POST | `{params:[{did,siid,piid,value},...]}` → `code∈(0,1)` 成功 |
| 执行动作 | `/miotspec/action` POST | `{params:{did,siid,aiid, value?,[_in]?}}`，**逐条串行**请求。**核对上游 mijiaAPI 源码后的更正**：`mijiaDevice.run_action` 会把 `_in` 去掉下划线写成 **`in`**（即 `params:{did,siid,aiid,in:[text,0]}`），且响应是**单个对象** `{code,...}` 而非数组；鸿蒙端 `MijiaClient.runAction` 已按此实现 |
| 探活 | `/v2/message/v2/check_new_msg` POST | `{begin_at}` |
| 设备图标 URL | `/v2/productconfig/get_icon` POST | `{icon_name:"icon_real", model}` → 302 Location |
| 摄像头授权 | `/v2/device/miss_get_vendor` POST | `{did, app_pubkey, support_vendors:"TUTK_CS2_MTP"}` |
| 规格 | `https://miot-spec.org/miot-spec-v2/instance?type=<spec_type>` GET | 返回 `{description, services:[{iid,type,description,properties,actions,events}]}` |
| 产品中文名 | `https://home.miot-spec.com/p/<model>` GET | 解析 `script[data-page="app"]` JSON |

### 6.4 MIoT 规格扁平米家属性/动作（`devices.get_device_info`）
- 只请求一次实例 JSON；跳过 `type` 第 4 段为 `device-information` 的服务。
- 属性：
  - `name = type.split(':')[3]`
  - `description = f"{description} / {comment}".rstrip(" / ")`（`spec_zh.apply_fallback` 再兜底中文）
  - `type`：`format` 以 `int` 开头→`int`；`uint` 开头→`uint`；否则原样（`bool/float/string`）
  - `rw`：`read→r`、`write→w` 拼接
  - `range = value-range`（`[min,max,step]` 或 `[min,max]`），`value-list = [{value, description, desc_zh_cn?}]`
  - `method = {siid, piid}`
- 动作：`name = type.split(':')[3]`，`method={siid, aiid}`，描述同上。
- 重名去重 `_deduplicate_names`：先重名加 `-{siid}`，仍重名加 `-{iid}`（piid/aiid）。所以属性名会出现 `on-2`、`mode-3` 这类后缀。
- 缓存文件：`<auth目录>/<spec_type.replace(':','_')>.json`，`{version:2, name, spec_type, properties, actions}`；版本不符重拉。并发拉同 spec 会写坏缓存——MijiaDeck 在 `_specs_for` 按 spec_type 去重并清损坏缓存重试。
- 中文兜底表 `spec_zh.py`：`PROPERTY_ZH` / `ACTION_ZH`；查询先精确、未中才去掉尾部 `-数字` 再查；`description` 已有中文不动；无描述只放中文，有英文则 `英文 / 中文`。

### 6.5 设备对象与节流
- `mijiaDevice` 每次 `get/set/run_action` 成功后 `time.sleep(0.5)`；`get` 读 `code!=0` 抛错、`set/run_action` 允许 `code==1`（网关已接收）并继续。鸿蒙重写时建议保留 0.5s 节流或改为令牌桶，防止触发云端限流。
- `mijiaAPI.run_action` 对列表是**逐条**发请求（不是批量）。

---

## 7. 迁移到纯血鸿蒙：复用矩阵与能力映射

### 7.1 可直接复用（不需要写代码，作为规格/资产）
- 业务规则（第 4 节）、错误文案、诊断 schema、数据格式（第 3 节表）、接口端点/签名算法（第 6 节）。
- **测试用例作为验收清单**：`tests/card_roles_test.py`、`device_controls_test.py`、`split_switch_test.py`、`refresh_queue_test.py`、`audio_sync_test.py`、`camera_drag_test.py`、`diagnostics_test.py`、`update_checker_test.py` 等 28 个文件描述的行为。
- 视觉规范：卡片 212×92、圆角 14、主题色值、浅/深色语义。

### 7.2 必须重写（无代码可搬）
| 层 | Windows 实现 | 鸿蒙（Stage 模型）建议 |
|---|---|---|
| UI 框架 | PySide6 + siui + 内联 QSS | ArkUI 声明式（ArkTS）+ `@Builder`/自定义组件；Navigation/Stack 做页面，Tabs + Scroll 做房间条，Grid/List 做卡片；`CustomDialog`/半模态做设置/灯光/诊断；SVG 或 SymbolGlyph 做图标（不能再用 qtawesome 字体） |
| 主题 | QSS 全局替换 + siui 色组 + 重建式刷新 | 语义色 token（`$r('app.color.xxx')` 或自定义 Theme 管理器 + AppStorage）；`@StorageLink` 驱动重绘；深浅色跟随系统 `ConfigurationConstant.ColorMode` |
| 并发/网络 | JobExecutor 单线程队列 + requests | 单例串行 AsyncQueue（Promise 链）+ `@ohos.net.http`（或 `@ohos.remoteCommunication` 的 rcp）；长轮询用裸 http 设 120s 超时；状态用 `@State`/`@Observed` |
| 加密 | PyCryptodome（RC4/ECC）+ hashlib | `@ohos.security.cryptoFramework`（SHA/HMAC/对称/非对称，需确认 RC4 与 X25519 支持）；不支持的部分用 NDK C++（OpenSSL/libsodium）并 NAPI 暴露；RC4 本身几十行可用 ArkTS 实现 |
| 本地存储 | json 文件（settings/tray/devices_cache/account_profiles/icon_store） | `@ohos.data.preferences` 存设置；`fileIo` 写 JSON 到 `context.filesDir`（保持文件名/结构，便于迁移与测试）；auth 存 **Asset Store Kit / HUKS 加密** 后再落盘，不要明文 |
| 登录 | 本地生成二维码图片 + 轮询 | 两种：页面内用 Canvas 画二维码（可复用 `qrcode` 算法或轻量 JS 库），或调用系统扫码能力直接扫登录链接（注意保持 `lp` 轮询） |
| 托盘/悬浮快捷窗 | QSystemTrayIcon + 置顶 Tool 窗 | 无系统托盘概念，需 redesign：① **服务卡片（FormExtensionAbility）** 展示常用设备/场景快捷开关（2×2/2×4）；② **通知**（常驻通知/操作按钮，受权限与系统风格约束）；③ **应用图标长按快捷方式**（shortcuts_config.json）；④ 悬浮球/悬浮窗需声明 `ohos.permission.SYSTEM_FLOAT_WINDOW` 且用户授权（可用 `window.createWindow` 子窗 + `windowStage.createSubWindow`，或 `overlay`）；⑤ 应用内“快捷控制”页复刻浮窗布局（1/2 列、音频栏、小爱输入条、拖拽排序），数据层直接复用 tray.json 语义 |
| 后台轮询 | 每 5s 定时器常驻 | 鸿蒙后台不保证 5s 定时：前台/可见时用 `setInterval`，退后台用 **长时任务/WorkScheduler/服务卡片刷新策略** 或在卡片事件/通知点击时按需刷新；不要承诺后台 5s 实时同步 |
| 语音输入 | 文本框 + 回车 | 同类 TextInput + 键盘发送；后续可接 Core Speech Kit（语音识别）但 MijiaDeck 本身没有 ASR |
| 摄像头 | Java CameraRelay + QMediaPlayer | **最难**：P7P7/CS2 UDP 中继 + PPPP + MISS 协议需 ArkTS（`@ohos.net.socket` UDP/TCP）或 C++ NDK 重写；MPEG-TS 解复用 + H264/H265 用 `@ohos.multimedia.media` AVCodec/AVPlayer；G.711 解码 + AudioRenderer；**且 micam 无明确许可证，不能直接搬代码**，需先解决授权或找替代实现/暂缓 |
| 开机自启 | HKCU Run | 鸿蒙无通用自启；可接入系统“开机自启动”能力（视 API/设备策略）或引导用户添加服务卡片 |
| 更新 | GitHub Releases + 下载 ZIP | 鸿蒙应用市场更新为主；如需自更新需评估签名/安装权限，不建议首版做 |
| 单实例/关闭隐藏 | QLockFile/QLocalServer + closeEvent | 鸿蒙是单 Ability 生命周期，天然单实例；返回桌面即后台，无需“最小化到托盘” |

### 7.3 建议的鸿蒙工程模块（ArkTS）
```
entry/src/main/ets/
  entryability/EntryAbility.ets
  pages/Index.ets                      // 主页（家庭/房间/场景/卡片网格/加载态）
  pages/DeviceControlPage.ets          // 灯光控制（可同时用于内嵌/全屏）
  pages/CameraPreviewPage.ets
  pages/SettingsPage.ets
  pages/DiagnosticsPage.ets
  pages/TrayQuickPage.ets              // 快捷控制（对应托盘浮窗）
  components/DeviceCard.ets  SceneCard.ets  PowerButton.ets  RoomTabs.ets  VoiceBar.ets  AudioBar.ets
  core/api/MijiaClient.ets             // 签名/加密/请求/登录（对应 mijiaAPI）
  core/api/MiUtils.ets                 // RC4/SHA/nonce/signed_nonce
  core/api/Endpoints.ets
  core/model/Models.ets                // DeviceInfo/PropInfo/ActionInfo/SceneInfo
  core/DeviceControls.ets              // 角色分类/灯光/托工资格/文案（纯函数）
  core/MiotSpecRepository.ets          // miot-spec 拉取/扁平化/中文兜底/缓存
  core/MijiaService.ets                // listDevices/powerStates/readMetrics/readProps/writeProp/runAction/scenes/icons/camera source
  core/SerialQueue.ets                 // 串行任务队列
  core/store/{SettingsStore,TrayStore,DeviceCache,AccountStore,IconStore}.ets
  core/Diagnostics.ets
  core/camera/...                      // CameraSession/Relay（后期）
  form/QuickCardFormAbility.ets        // 服务卡片
  resources/base/element/color.json    // 主题色 token
```
**迁移策略**：先把 `app/core` 的纯规则用单元测试逐条钉死（可在电脑上用 Python 原版跑出“输入→输出”向量），ArkTS 侧复刻并用同一批向量做单元测试（Hypium），再接 UI。协议层可先写一个最小的“登录→列设备→读/写一个属性”脚本（ArkTS 或 Python/Node 验证签名算法），跑通再铺开。

---

## 8. 推荐实施顺序（从 0 到可用）

1. **阶段 0 · 协议可行性（1 个 spike）**
   - 在鸿蒙端实现：QR 登录（长轮询）、auth 持久化、token 刷新、签名/RC4 加密、`gethome_merged`、`home_device_list`、`miotspec/prop/get`、`/set`、`/action`、`GetSimpleSceneList`、`NewRunScene`。
   - 用真实账号/设备验证读开关、开灯、执行场景、发 `execute-text-directive`。这是最大未知，失败则后续全停。
2. **阶段 1 · 数据与规则层**
   - 移植 `Models/DeviceControls/MiotSpecRepository/MijiaService` 的只读部分：设备列表、角色、卡能力、温湿度、多路拆分、spec 缓存、中文兜底、图标缓存。
   - 移植 `device_controls_test / split_switch_test / refresh_queue_test` 等断言为 Hypium 单测。
3. **阶段 2 · 核心 UI（MVP）**
   - 登录页 → 主页（家庭切换、房间 tab、场景 tab、设备网格、在线统计、刷新、底栏）→ 电源快速开关（5s 轮询 + 读后写）→ 场景执行 → 设置（主题/缩放/场景 tab/隐藏无功能设备）→ 退出登录/多账号隔离。
4. **阶段 3 · 增强**
   - 灯光控制页（亮度/色温/颜色 + 2s 回读 + 写后回读）；小爱音箱（选择/播放控制/音量/文字指令，主界面与快捷页共享选择）；设备图标与中文名本地化；诊断报告页；关于/更新提示（可延后）。
5. **阶段 4 · “桌面感”替代**
   - 服务卡片（常用设备/场景快捷开关）、快捷控制页、应用内悬浮球、通知提醒；根据目标设备形态决定是否做悬浮窗。
6. **阶段 5 · 摄像头（单独立项）**
   - 先解决许可证与协议实现两条前置；建议先做“授权 + 中继 + 首帧”三步验证，再做播放器 UI/云台/音频/画质。可先只支持 `chuangmi.camera.029a02`（MijiaDeck 的唯一已验证型号）。

---

## 9. 风险与坑（动手前看一遍）

| 风险 | 说明 | 对策 |
|---|---|---|
| GPL-3.0 传染 | MijiaDeck、MiHome-Windows、mijiaAPI 均为 GPL；直接抄代码/移植需整体开源并满足分发要求 | 尽早确定开源策略；如不想开源，需做 clean-room 重写（只借鉴协议事实，不复制代码）并咨询法务 |
| micam 许可证未决 | 上游无明确 license；MijiaDeck 自己都注明“分发许可未确认” | 不要复制其代码/JAR 进鸿蒙项目；联系上游或找可商用替代/自研协议栈；必要时摄像头延后 |
| API 基址 `api.mijia.tech` | mijiaAPI 已从官方 `api.io.mi.com` 迁到该第三方代理域名；账号安全/可用性/区域支持需自行评估 | spike 阶段验证；必要时实现官方 `api.io.mi.com` 直连（需重新验证 cookie/header/签名） |
| 接口非官方、随时变更 | 米家云端接口/风控/验证码可能变化 | 协议层单独封装、错误码可观测、保留诊断与降级；不要把 5s 轮询做成强依赖 |
| 非标准 RC4/X25519 | 鸿蒙系统加密框架覆盖范围需实测 | 先拿官方测试向量校验；不行用 NDK（OpenSSL/libsodium） |
| 后台保活 | 鸿蒙无法像 Windows 托盘那样常驻 5s 轮询 | 用服务卡片/通知/短时刷新替代实时性；页面可见时才高频轮询 |
| 摄像头性能 | UDP 中继 + 加解密 + TS 解复用 + 视频解码在 ArkTS 层易卡顿/耗电 | 核心链路放 C++ NDK；或首版放弃摄像头 |
| 设备兼容性 | 大量规则是“按型号试探”，实机覆盖有限（温湿度 3 款、摄像头 1 款、多路开关 1 款有反馈） | 保留诊断报告与“未验证”标注；不要宣称全型号兼容 |
| 时间/量级误判 | MijiaDeck 自研 1.3 万行 Python 是 6 个版本迭代出来的；鸿蒙还要加协议栈与鸿蒙特有的卡片/权限 | 按阶段交付，先验证阶段 0 再投入 UI |

---

## 10. 源码速查索引

| 关注点 | 文件 |
|---|---|
| 应用入口 / 单实例 / 启动 | `run.py` |
| 服务适配层（登录、设备、属性、场景、图标、规格、摄像头授权） | `app/core/service.py` |
| 角色/能力/文案规则 | `app/core/device_controls.py` |
| 数据模型 | `app/core/models.py` |
| 串行任务队列 | `app/core/jobs.py` |
| 网络可用性 | `app/core/availability.py` |
| 设置/托盘/缓存/账号/图标存储 | `app/core/{settings_store,tray_store,cache,account_store,icon_store,_json_store}.py` |
| 中文兜底 | `app/core/spec_zh.py` |
| 诊断 | `app/core/diagnostics.py`、`docs/DEVICE-DIAGNOSTICS.md` |
| 摄像头授权/会话/UI/画布 | `app/core/{camera_access,camera_preview}.py`、`app/ui/{camera_preview,camera_canvas,device_dialog}.py` |
| 摄像头 Java 中继 | `tools/camera_relay/{CameraRelay.java,stream_bootstrap_patch.py,README.md}`、`tools/install_camera_backend.py` |
| 主窗口状态机 | `app/ui/main_window.py` |
| 卡片/灯光/场景 | `app/ui/{device_card,light_controls,scene_card,power_button}.py` |
| 托盘 | `app/ui/tray/{controller,quick_window,audio_bar,manager_dialog}.py` |
| 设置/主题 | `app/ui/{settings_dialog,theme_service,si_theme}.py` |
| 语音输入 | `app/ui/{voice_fab,typewriter}.py` |
| 更新 | `app/core/update_checker.py`、`app/ui/{update_flow,footer_bar,about_dialog}.py` |
| 上游协议实现（参考） | `.workbuddy/ref/mijia-api/mijiaAPI/{apis.py,devices.py,miutils.py}` |
| 行为测试（验收清单） | `tests/*.py` |
| 打包/发布 | `tools/build_portable.py`、`.github/workflows/release-windows.yml` |
| 兼容性/版本说明 | `docs/COMPATIBILITY.md`、`docs/release-v1.*.md` |

---

## 11. 开始鸿蒙开发前需要拍板的 5 个问题

1. **目标 API 版本与设备形态**：~~HarmonyOS NEXT（API 12+？）手机 / 平板 / 2in1？是否必须支持服务卡片与悬浮窗？~~ → 已确认：**手机 / 平板 / PC / 折叠屏全适配，必须服务卡片；最低兼容 HarmonyOS 6（API 20）**。
2. **摄像头是否进第一期**：如果进，先解决 micam 授权/替代协议；如果不进，明确“后续能力”。
3. **开源许可策略**：是否接受 GPL-3.0 开源？还是要求 clean-room（只复用规则/协议事实，不复制代码）？
4. **API 基址路线**：沿用 `api.mijia.tech` 还是直连官方 `api.io.mi.com`（并自验区域/账号）？
5. **语言边界**：纯 ArkTS 能否接受（RC4/网络/视频），还是一开始就引入 C++ NDK 层（推荐用于协议与摄像头）。

---

## 12. 决策记录（2026-12-15 用户确认）

| 决策项 | 结论 | 对方案的影响 |
|---|---|---|
| 目标形态 | **手机 / 平板 / PC / 折叠屏全适配**；**必须提供服务卡片** | 使用 ArkUI 响应式布局（断点 + 栅格），避免固定 212px 卡片宽；快捷控制主入口改为 FormExtensionAbility 服务卡片 + 应用内快捷页；不能依赖“系统托盘”心智 |
| 摄像头 | **纳入范围（第一期）** | 需要 clean-room 自研 P7P7/CS2 中继 + PPPP + MISS 会话 + 本地 TS/H264/H265 解码 + G.711 音频；不能引用 micam 代码/JAR；协议细节需另行研究并实机验证（仅先支持 `chuangmi.camera.029a02` 覆盖） |
| 代码策略 | **全部重写（clean-room）** | 不复制 MijiaDeck / MiHome-Windows / mijiaAPI 的 GPL 代码；只复用业务规则、协议事实、数据格式、错误文案与测试用例作为规格；协议层与 UI 全部用 ArkTS（必要时 C++ NDK）独立实现 |
| API 路线 | **不自建服务器，客户端直连小米云** | 主用 `https://api.mijia.tech/app`，备用 `https://api.io.mi.com/app`（实测同网关不同域名）；登录直连 `account.xiaomi.com`；规格直连 `miot-spec.org`；摄像头直连小米 P2P 中继。无任何自有后端 |
| 功能边界 | 目标是“米家 APP 的全部功能” | 需澄清：MijiaDeck 只实现了其中一部分（设备列表/控制/灯光/场景/小爱文字/摄像头预览）。米家 APP 的配网添加设备、自动化/定时编辑、固件升级、成员管理、消息通知、摄像头回放/存储等不在 MijiaDeck 与已知云端接口覆盖内，需逐项评估可行性与工作量；首期以“MijiaDeck 全功能对等 + 鸿蒙服务卡片”为基线，再扩展 |

**登录方式备选（2026-12-15 追加调研）**
- MijiaDeck / mijiaAPI 5.x 只支持扫码登录；mijiaAPI v2 曾支持账号密码，v3 起移除；其 FAQ 原文：“账号密码登录失败：现在登录似乎 100% 遇到验证码，建议使用扫码登录。”
- 第三方“账密 + 短信/邮箱 OTP 两步验证”存在开源实现（Yonsm/MiService 的 MiAccount）：`serviceLogin?sid=mijia` → `serviceLoginAuth2`（`user` + `MD5(password)` 大写 + `qs` + `_sign` + `callback`）→ 若返回 `notificationUrl` → `/identity/list` → `/identity/auth/verifyPhone` → POST `/identity/auth/sendPhoneTicket` 发短信 → 提交 `ticket` → 跟随 location → 重新 `serviceLogin` 拿 `ssecurity/passToken` → 换 `serviceToken`。前提仍是账号密码，且第一步就可能被验证码/风控拦住。
- 官方 App 的“手机号 + 短信验证码”主登录：协议未公开，mijiaAPI 无、暂无公开稳定第三方实现。
- **第三条路（✅ 2026-12-15 实测通过）**：内嵌官方网页登录页 `https://account.xiaomi.com/pass/serviceLogin?sid=mijia&_locale=zh_CN`，让用户在官方页面用手机号+短信验证码/密码登录；App 读取浏览器 cookie 后换取 `ssecurity + serviceToken`，之后与扫码共用同一签名 API。**详见第 13 节。**
- 手机端“自己扫自己屏幕”的兜底：保存二维码到相册让米家 APP 扫一扫从相册识别（待实测），或用平板/PC 显示二维码、手机米家扫码。
- **单手机登录方案（2026-12-15）**：
  - **方案 A（首选，已实测通过）**：官方网页登录 → 取核心 cookie → 换 `ssecurity`/`serviceToken` → 同扫码 API 层。实测返回正常：家庭/设备/场景列表、`/miotspec/prop/get` 读取、以及 `serviceToken` 失效后的 `passToken` 静默刷新均通过。实现脚本 `spike/web-login/web-login.mjs`，技术结论见第 13 节。
  - 方案 B：小窗/分屏自扫（鸿蒙小窗显示二维码，米家扫一扫对屏幕扫）；或截图后米家扫一扫从相册识别（部分版本支持，待实测）；或第二台设备显示。
  - 另实测：把 `loginUrl`（二维码内容）用浏览器 UA 打开会 302 → `account.xiaomi.com/pass/serviceLogin?...&callback=.../longPolling/login?ticket=lp_...`（`_json=true` 返回 70016 与 `/fe/service/login` 的 location，sid=passport、`onetime_forceLogin=true`），说明在 WebView 里打开二维码链接并完成网页登录，也可能直接确认该二维码 ticket（备选）。

**现阶段落地物**：
- `spike/mijia-protocol/`（Node ESM，clean-room）：4 项跨语言加密向量测试通过；扫码登录已实测可取 `loginUrl`；**网页登录拿到的登录态已实测跑通 `homes / devices / scenes / get`**。
- `spike/web-login/`（Playwright 驱动系统 Edge）：`web-login.mjs` 完整交互登录；`get-auth.mjs` 复用已登录浏览器配置无交互刷新；`README.md` 记录已验证结论与鸿蒙 ArkWeb 映射。

---

## 13. 方案 A 实测结论：官方网页登录 → 米家 API（2026-12-15）

**结论：可行。** 单手机无需扫码、无需第二设备、无需自建服务器：在 App 内打开的官方网页里用手机号+短信验证码（或密码）完成登录，之后与扫码登录使用同一套签名 API。

### 实测流程（Playwright + Edge，全部直连小米）

1. 打开 `https://account.xiaomi.com/pass/serviceLogin?sid=mijia&_locale=zh_CN` → 302 到官方登录页 `/fe/service/login`（用户实际在短信/密码页完成登录）。
2. 登录成功后浏览器停在 `https://sts.api.mijia.tech/mijia/sts`，下发 cookie：
   - `.account.xiaomi.com`：`passToken, cUserId, userId, passInfo, identity_session`（`passToken` 持久；`serviceToken` 实际落在 `sts.api.mijia.tech` 且为 **session cookie**）
   - `sts.api.mijia.tech`：`serviceToken`
3. 用**核心 cookie 子集** `deviceId, passToken, cUserId, userId, uLocale` + **浏览器 UA** 请求 `GET https://account.xiaomi.com/pass/serviceLogin?_json=true&sid=mijia&_locale=zh_CN`：
   - 返回 `code=0, ssecurity, passToken, nonce, location`（`location` 指向 `https://sts.api.mijia.tech/mijia/sts?...`）。
   - **坑 1**：若把 `serviceToken / passInfo / identity_session` 一起放进 Cookie 头，返回的是 `psecurity` 版响应（`result=ok, pwd=1, child=0`），**没有 `ssecurity`**。
   - **坑 2**：换成 Android UA 请求此接口返回 `70016 登录验证失败`（网页会话绑定浏览器 UA）。
4. 用同一组核心 cookie `GET location` → 返回文本 `ok`，`Set-Cookie` 下发新的 `serviceToken`（host-only 于 `sts.api.mijia.tech`，取该值放进后续 API 的 Cookie 头即可）。
5. 构造 auth：`ua`（浏览器 UA）、`ssecurity`、`userId`、`cUserId`、`passToken`、`serviceToken`、`deviceId`、`pass_o`；之后与扫码登录完全相同的 RC4/SHA1 签名请求：
   - `/v2/homeroom/gethome_merged` ✅
   - `/home/home_device_list` + `/v2/home/device_list_page`（`getDevices`）✅
   - `GetSimpleSceneList`（`getScenes`）✅
   - `/miotspec/prop/get` 读取属性 ✅（返回值正常）
6. 刷新：把 `serviceToken` 改为无效值后调用，客户端 `ensureSession` 用 `passToken` 重新 `serviceLogin → 跟随 location` 拿到新 `serviceToken`，接口恢复正常 ✅。
7. 登录态保存在 `spike/mijia-protocol/.auth/auth.json`（已 gitignore；仅本机，含 token 勿分享）。

### 鸿蒙 ArkWeb 落地要点

- 登录页：ArkWeb 加载 `https://account.xiaomi.com/pass/serviceLogin?sid=mijia&_locale=zh_CN`；短信验证码、密码、滑块/二次验证全由官方页处理；可监听导航 URL 到达 `sts.api.mijia.tech/mijia/sts` 视为登录完成。
- 取 cookie：`webview.WebCookieManager.fetchCookie(url)` 读取 `.account.xiaomi.com` / `.xiaomi.com` 的 `deviceId, passToken, cUserId, userId, uLocale`（不需要读 `serviceToken`）。
- 探测接口与跟随 location 可在 ArkTS 侧用 `@ohos.net.http` 完成（带用户 UA 与核心 Cookie）；若无法获取 `Set-Cookie`，可让 ArkWeb 直接访问 `location` 后用 CookieManager 读 `sts.api.mijia.tech` 的 `serviceToken`。
- 之后全部复用 `MijiaClient`；`ua` 使用 ArkWeb 的 UA 字符串（与登录探测时一致）；`serviceToken` 失效用 `passToken` 刷新。
- 凭据落盘用 Asset Store Kit / HUKS 加密；不记录密码/验证码/短信内容。

### 已验证的自动化脚本

- `spike/web-login/web-login.mjs`：弹 Edge → 用户名/短信登录 → 自动探测 → 换 token → 调 API 验证 → 保存 `auth.json`。
- `spike/web-login/get-auth.mjs`：复用已登录的浏览器 profile，无需交互重新拿 `ssecurity + serviceToken`（依赖 `passToken` 持久 cookie）。
- `spike/web-login/README.md`：完整结论与鸿蒙映射。

> 本文件会随新发现更新；源码参考克隆在 `.workbuddy/ref/`，不纳入你的鸿蒙工程。
