#!/bin/bash
# 一键重新签名并安装到 iPhone（免费 Apple ID 签名每 7 天过期，过期后重跑本脚本即可）
# 全程后台静默：不启动 App、不抢前台焦点、不弹窗。
#
# 用法：
#   scripts/install_device.sh                 # 编译 + 签名 + 安装（不启动）
#   scripts/install_device.sh --launch        # 装完顺带在手机上启动一次（仅手机端，不影响 Mac）
#   MPDF_UDID=xxxx scripts/install_device.sh  # 指定设备
#   MPDF_TEAM=XXXX scripts/install_device.sh  # 指定签名 Team
set -e
cd "$(dirname "$0")/.."

TEAM="${MPDF_TEAM:-7WUJT9C5AA}"
LAUNCH=0
[ "$1" = "--launch" ] && LAUNCH=1

UDID="${MPDF_UDID:-}"
if [ -z "$UDID" ]; then
  UDID=$(xcrun devicectl list devices 2>/dev/null \
    | awk '/connected/ && /iPhone/ {for (i=1;i<=NF;i++) if ($i ~ /^[0-9A-F]{8}-[0-9A-F]{16}$/) {print $i; exit}}')
fi
if [ -z "$UDID" ]; then
  echo "❌ 没找到已连接的 iPhone（请插线并在手机上点「信任」）"; exit 1
fi
echo "📱 设备 $UDID · 签名 Team $TEAM"

# 1) 生成工程（TEAM 为空会写出非法 plist，必须带上）
MPDF_TEAM="$TEAM" python3 tools/gen_xcodeproj.py | tail -1

# 2) 编译 + 签名
echo "🔨 编译中…"
BUILD_LOG=$(mktemp)
xcodebuild -project mPDF.xcodeproj -scheme mPDF -configuration Debug \
  -destination "platform=iOS,id=$UDID" -allowProvisioningUpdates \
  -derivedDataPath /tmp/mpdf-dd build > "$BUILD_LOG" 2>&1 || true
grep -E "error:|BUILD" "$BUILD_LOG" | head -20
if ! grep -q "BUILD SUCCEEDED" "$BUILD_LOG"; then
  echo "❌ 编译失败，已中止（不会安装旧包）"; rm -f "$BUILD_LOG"; exit 1
fi
rm -f "$BUILD_LOG"

# 3) 覆盖安装（同 bundleID，App 容器内的文档数据保留）
echo "📥 安装中…"
xcrun devicectl device install app --device "$UDID" \
  /tmp/mpdf-dd/Build/Products/Debug-iphoneos/mPDF.app 2>&1 \
  | grep -E "installationURL|error" | head -3

# 4) 可选：手机上启动（不会把 Mac 上的任何窗口拉到前台）
if [ "$LAUNCH" = "1" ]; then
  xcrun devicectl device process launch --device "$UDID" --terminate-existing com.yin.mpdf.ios >/dev/null 2>&1 || true
  echo "🚀 已在手机上启动"
fi

echo "✅ 完成（描述文件已刷新为新的 7 天有效期）"
