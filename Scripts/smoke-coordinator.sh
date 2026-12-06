#!/usr/bin/env bash
# 协调者集成冒烟测试：不用 Xcode、不用 GUI、不需要辅助功能权限。
#
#   ./Scripts/smoke-coordinator.sh
#
# 做三件事：把 Domain 编成静态库 → 用假的 Ports 编译协调者 → 跑一遍完整链路并断言。
# 之所以不用 xcodebuild：这个脚本要能在受限环境（CI / 沙箱）里跑，只需要 Swift 工具链。
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

SDK="$(xcrun --show-sdk-path)"
OUT="$ROOT/.build/smoke"
MODULE_CACHE="$OUT/modulecache"
TARGET="${SMOKE_TARGET:-arm64-apple-macos13.5}"
BIN="$OUT/CoordinatorSmoke"

mkdir -p "$OUT" "$MODULE_CACHE"

echo "▸ 编译 Domain 静态库"
swiftc -emit-library -static \
  -module-name HideWindowCore \
  -emit-module -emit-module-path "$OUT/HideWindowCore.swiftmodule" \
  -module-cache-path "$MODULE_CACHE" \
  -sdk "$SDK" -target "$TARGET" -swift-version 6 \
  -o "$OUT/libHideWindowCore.a" \
  Sources/HideWindowCore/*.swift

echo "▸ 编译协调者（假的 Ports 注入）"
swiftc \
  -module-cache-path "$MODULE_CACHE" \
  -sdk "$SDK" -target "$TARGET" -swift-version 5 -parse-as-library \
  -I "$OUT" -L "$OUT" -lHideWindowCore \
  -o "$BIN" \
  Tools/CoordinatorSmoke/main.swift \
  Sources/HideWindowApp/Log.swift \
  Sources/HideWindowApp/Ports.swift \
  Sources/HideWindowApp/AccessibilityPermission.swift \
  Sources/HideWindowApp/Adapters/AXWindow.swift \
  Sources/HideWindowApp/Coordinator/AnimationDriver.swift \
  Sources/HideWindowApp/Coordinator/HoverLoop.swift \
  Sources/HideWindowApp/Coordinator/DockCoordinator.swift

echo "▸ 运行"
"$BIN"
