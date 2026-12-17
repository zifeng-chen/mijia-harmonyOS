# 签名材料目录（不要提交到 git）

这个目录已被根 `.gitignore` 忽略（只保留本说明与 `signing.example.json`）。推荐的目录结构：

```
signing/
  beta/        # 测试签名：cn.izifeng.www.mijiaBeta
    mijiaBeta.p12
    mijiaBeta.cer
    mijiaBeta.p7b
  release/     # 上架签名：cn.izifeng.www.mijia
    mijia.p12
    mijia.cer
    mijia.p7b
  signing.json # 本地填写（由 signing.example.json 复制），不要提交
```

- **测试签名（beta）**：bundleName `cn.izifeng.www.mijiaBeta`，用调试证书 + 调试 Profile（手动 Profile 需要把测试设备 UDID 加进 AGC 设备列表；用 DevEco「自动签名」最省事）。
- **上架签名（release）**：bundleName `cn.izifeng.www.mijia`，用发布证书 + 发布 Profile（不需要设备 UDID）。

在 Mac 上二选一：

1. **DevEco Studio 界面配置**（推荐）：File → Project Structure → Signing Configs，为 `beta` / `default` 产品分别配置测试签名与上架签名；配完运行 `node scripts/verify-signing.mjs` 校验 profile 里的 `bundle-name` 是否与产品一致。
2. **脚本配置**：`cp signing/signing.example.json signing/signing.json` 填好路径与口令 → `node scripts/apply-signing.mjs` → `node scripts/verify-signing.mjs`。

> 注意：`apply-signing.mjs` 会把口令写入 `build-profile.json5`；若用脚本方式，请不要把带口令的 `build-profile.json5` 提交到仓库。DevEco 界面保存的口令通常是其加密后的形式，两者不冲突，以 DevEco 能成功构建为准。
