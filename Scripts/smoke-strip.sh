#!/usr/bin/env bash
# 条带浮层冒烟：真的建面板，并用窗口服务器复核层级 / 位置 / 可见性。
#
#   ./Scripts/smoke-strip.sh
#
# 不启动菜单栏应用、不请求辅助功能权限、不移动任何窗口；
# 会在屏幕上短暂显示两条带图标的细条（约 1 秒），然后自行消失。
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

SDK="$(xcrun --show-sdk-path)"
OUT="$ROOT/.build/smoke"
MODULE_CACHE="$OUT/modulecache"
TARGET="${SMOKE_TARGET:-arm64-apple-macos13.5}"
BIN="$OUT/StripOverlaySmoke"

mkdir -p "$OUT" "$MODULE_CACHE"

# Domain 改过就重编（只判模块文件存在会让脚本悄悄用旧模块）
if [[ ! -f "$OUT/HideWindowCore.swiftmodule" ]] ||    [[ -n "$(find Sources/HideWindowCore -name '*.swift' -newer "$OUT/HideWindowCore.swiftmodule" -print -quit)" ]]; then
  echo "▸ 编译 Domain 静态库"
  swiftc -emit-library -static \
    -module-name HideWindowCore \
    -emit-module -emit-module-path "$OUT/HideWindowCore.swiftmodule" \
    -module-cache-path "$MODULE_CACHE" \
    -sdk "$SDK" -target "$TARGET" -swift-version 6 \
    -o "$OUT/libHideWindowCore.a" \
    Sources/HideWindowCore/*.swift
fi

echo "▸ 编译条带浮层冒烟工具"
swiftc \
  -module-cache-path "$MODULE_CACHE" \
  -sdk "$SDK" -target "$TARGET" -swift-version 5 -parse-as-library \
  -I "$OUT" -L "$OUT" -lHideWindowCore \
  -o "$BIN" \
  Tools/StripOverlaySmoke/main.swift \
  Sources/HideWindowApp/Log.swift \
  Sources/HideWindowApp/Ports.swift \
  Sources/HideWindowApp/Adapters/AXWindow.swift \
  Sources/HideWindowApp/Adapters/StripOverlayController.swift

echo "▸ 运行"
"$BIN"
