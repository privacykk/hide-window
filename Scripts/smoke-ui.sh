#!/usr/bin/env bash
# 界面冒烟测试：验证「设置窗口能显示」与「轻提示浮层能正常构建」。
#
#   ./Scripts/smoke-ui.sh
#
# 不启动菜单栏应用、不请求辅助功能权限、不移动任何窗口；
# 只是在一个独立进程里创建窗口并断言可见性，适合开发期与 CI。
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

SDK="$(xcrun --show-sdk-path)"
OUT="$ROOT/.build/smoke"
MODULE_CACHE="$OUT/modulecache"
TARGET="${SMOKE_TARGET:-arm64-apple-macos13.5}"
BIN="$OUT/SettingsWindowSmoke"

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

echo "▸ 编译界面冒烟工具"
swiftc \
  -module-cache-path "$MODULE_CACHE" \
  -sdk "$SDK" -target "$TARGET" -swift-version 5 -parse-as-library \
  -I "$OUT" -L "$OUT" -lHideWindowCore \
  -o "$BIN" \
  Tools/SettingsWindowSmoke/main.swift \
  Sources/HideWindowApp/Log.swift \
  Sources/HideWindowApp/Ports.swift \
  Sources/HideWindowApp/Adapters/AXWindow.swift \
  Sources/HideWindowApp/AccessibilityPermission.swift \
  Sources/HideWindowApp/SettingsWindowController.swift \
  Sources/HideWindowApp/SettingsView.swift \
  Sources/HideWindowApp/Adapters/FeedbackHUD.swift

echo "▸ 运行"
"$BIN"
