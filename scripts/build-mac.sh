#!/usr/bin/env bash
# 在 Mac（已安装 DevEco Studio）上构建两个产品：
#   beta    -> cn.izifeng.www.mijiaBeta  debug 构建（测试签名）
#   default -> cn.izifeng.www.mijia      release 构建（上架签名）
# 用法：bash scripts/build-mac.sh                        # 先校验签名再构建
#       SKIP_SIGN_CHECK=1 bash scripts/build-mac.sh     # 跳过签名校验（仅验证能否编译，产物为 unsigned）
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

DEVECO="/Applications/DevEco-Studio.app/Contents"
export DEVECO_SDK_HOME="$DEVECO/sdk"
export PATH="$DEVECO/tools/hvigor/bin:$DEVECO/tools/ohpm/bin:$DEVECO/sdk/default/openharmony/toolchains:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:$PATH"

if ! command -v hvigorw >/dev/null 2>&1; then
  echo "未找到 hvigorw（期望在 $DEVECO/tools/hvigor/bin）。请确认已安装 DevEco Studio。"
  exit 1
fi

echo "== 1. 校验工程前提与签名 =="
if [ "${SKIP_SIGN_CHECK:-0}" = "1" ]; then
  echo "（已跳过签名校验）"
elif ! node scripts/verify-signing.mjs; then
  echo
  echo "签名尚未配置完成。若只想先验证编译，可用：SKIP_SIGN_CHECK=1 bash scripts/build-mac.sh"
  exit 1
fi

echo "== 2. 构建 beta（debug / 测试签名） =="
hvigorw assembleHap --mode module -p product=beta -p buildMode=debug --no-daemon

echo "== 3. 构建 default（release / 上架签名） =="
hvigorw assembleHap --mode module -p product=default -p buildMode=release --no-daemon

echo "== 4. 产物 =="
find entry/build -name "*.hap" -type f -print 2>/dev/null || true
