#!/usr/bin/env bash
# 构建 HideWindow.app，并**复刻 Xcode 的签名设置**。
#
#   ./Scripts/build-app.sh                      # Debug，自动选择签名身份（没有就稳定 ad-hoc）
#   ./Scripts/build-app.sh --configuration Release
#   ./Scripts/build-app.sh --identity "Apple Development: 你的名字 (TEAMID)"
#   ./Scripts/build-app.sh --adhoc              # 强制 ad-hoc（嵌入稳定指定要求）
#   ./Scripts/build-app.sh --legacy-adhoc       # 旧式 ad-hoc（DR 是 cdhash，仅排查用）
#
# 为什么要这个脚本：Xcode 构建（xcodebuild）在受限环境里会因
# `~/Library/Caches/org.swift.swiftpm` 不可写而失败，手工用 swiftc 链接能绕开，
# 但**签名方式必须和 Xcode 保持一致**，否则辅助功能授权（TCC）会认为这是另一个应用。
#
# 签名的三条路（脚本会自动选）：
#   1. 钥匙串里有 Apple Development / Developer ID 证书 → 用它签名。
#      指定要求是"证书"级别的，**重建后辅助功能授权不会失效**。
#   2. 没有证书 → ad-hoc 签名，但**显式嵌入稳定指定要求**
#      `designated => identifier "<Info.plist 里的 bundle id>"`（见 Scripts/lib-signing.sh）。
#      TCC 按 identifier 记账而不是 cdhash，**重建 / 覆盖安装后授权同样保留**。
#   3. `--legacy-adhoc` → 退回旧的 ad-hoc 签名（DR 是 cdhash，每次重建都变），
#      仅用于排查对比，正常构建不要用。
#
# 注意：Xcode 的 "Sign to Run Locally" 默认仍是 cdhash。要让 Xcode 产物也稳定，
# 用 ./Scripts/sign-stable.sh <app> 补签，或直接用本脚本。原理见 ENVIRONMENT.md。
set -Eeuo pipefail   # -E（errtrace）：函数内部的失败也触发 ERR 陷阱，便于定位卡在哪一步

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$ROOT"

# shellcheck source=lib-signing.sh
source "$SCRIPT_DIR/lib-signing.sh"

CONFIGURATION="Debug"
IDENTITY=""
ADHOC=0
LEGACY_ADHOC=0
OUTPUT_DIR="$ROOT/build/app"
APP_NAME="HideWindow"
VERSION=""
BUILD_NUMBER=""

usage() {
    cat <<'USAGE'
用法：Scripts/build-app.sh [选项]

  --configuration Debug|Release   构建配置（默认 Debug）
  --identity <名字>               指定签名证书（默认自动检测钥匙串）
  --adhoc                         强制 ad-hoc 签名（嵌入稳定指定要求）
  --legacy-adhoc                  旧式 ad-hoc 签名（cdhash DR，仅排查用）
  --output <目录>                 产物目录（默认 build/app）
  --version <版本>                覆盖 CFBundleShortVersionString
  --build-number <构建号>         覆盖 CFBundleVersion
  -h, --help                      显示本帮助
USAGE
    exit 0
}

# 失败时把"哪一行、哪条命令、退出码"打到 stderr。
# 目的：编译器警告在终端里很长，失败原因有时被夹在中间看不清；
# 明确说明「这一步失败、产物没生成」比只留一句 error 更不容易被误读成"没出包但也不知道为什么"。
fail_report() {
    local status=$1 line=$2 cmd=$3 app="${APP:-}"
    printf '\n✗ 构建失败（退出码 %s），没有生成可用的 %s.app\n' "$status" "${APP_NAME:-HideWindow}" >&2
    printf '  位置：Scripts/build-app.sh:%s\n' "$line" >&2
    printf '  命令：%s\n' "$cmd" >&2
    # 清掉半成品：失败时 `rm -rf` + `mkdir` 已经建好空壳 .app（甚至可能带签名），
    # 留着会让人以为"出包了"，或被后续脚本当成可用产物。只删"没有可执行文件"的那种。
    if [[ -n "$app" && "$app" == *.app && -d "$app" ]] \
        && [[ ! -x "$app/Contents/MacOS/${APP_NAME:-HideWindow}" ]]; then
        rm -rf -- "$app"
        printf '  已清理半成品目录：%s\n' "$app" >&2
    fi
    exit "$status"
}
trap 'fail_report "$?" "$LINENO" "$BASH_COMMAND"' ERR

while [[ $# -gt 0 ]]; do
    case "$1" in
        --configuration) CONFIGURATION="${2:?--configuration 需要 Debug 或 Release}"; shift 2 ;;
        --identity)      IDENTITY="${2:?--identity 需要证书名称}"; shift 2 ;;
        --adhoc)         ADHOC=1; shift ;;
        --legacy-adhoc)  ADHOC=1; LEGACY_ADHOC=1; shift ;;
        --output)        OUTPUT_DIR="${2:?--output 需要目录}"; shift 2 ;;
        --version)       VERSION="${2:?--version 需要参数}"; shift 2 ;;
        --build-number)  BUILD_NUMBER="${2:?--build-number 需要参数}"; shift 2 ;;
        -h|--help)       usage ;;
        *) echo "未知参数：$1（-h 查看用法）" >&2; exit 1 ;;
    esac
done

case "${CONFIGURATION}" in
    Debug|Release) ;;
    *) echo "--configuration 只能是 Debug 或 Release" >&2; exit 1 ;;
esac

# ---------------------------------------------------------------- 版本号
if [[ -z "${VERSION}" ]]; then
    VERSION="$(sed -n 's/^[[:space:]]*MARKETING_VERSION = \(.*\);/\1/p' \
        HideWindow.xcodeproj/project.pbxproj | head -1)"
fi
[[ -n "${VERSION}" ]] || { echo "读不到 MARKETING_VERSION，请用 --version 指定" >&2; exit 1; }
if [[ -z "${BUILD_NUMBER}" ]]; then
    if [[ "${CONFIGURATION}" == "Release" ]]; then
        BUILD_NUMBER="$(date +%Y%m%d%H%M)"
    else
        BUILD_NUMBER="$(sed -n 's/^[[:space:]]*CURRENT_PROJECT_VERSION = \(.*\);/\1/p' \
            HideWindow.xcodeproj/project.pbxproj | head -1)"
    fi
fi
[[ -n "${BUILD_NUMBER}" ]] || BUILD_NUMBER=1

# ---------------------------------------------------------------- 签名身份
detect_identity() {
    local name
    name="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development/ {print $2; exit}')"
    [[ -n "$name" ]] || name="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Developer ID Application/ {print $2; exit}')"
    [[ -n "$name" ]] || name="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Mac Developer/ {print $2; exit}')"
    printf '%s' "$name"
}

SIGN_IDENTITY="-"
if [[ "$LEGACY_ADHOC" -eq 1 ]]; then
    echo "▸ 按 --legacy-adhoc 使用旧式 ad-hoc 签名（指定要求是 cdhash，仅排查用）"
elif [[ "$ADHOC" -eq 1 ]]; then
    echo "▸ 按 --adhoc 强制使用 ad-hoc 签名（嵌入稳定指定要求）"
elif [[ -n "${IDENTITY}" ]]; then
    SIGN_IDENTITY="${IDENTITY}"
    echo "▸ 使用指定签名身份：${SIGN_IDENTITY}"
else
    DETECTED="$(detect_identity)"
    if [[ -n "${DETECTED}" ]]; then
        SIGN_IDENTITY="${DETECTED}"
        echo "▸ 自动选用钥匙串里的签名身份：${SIGN_IDENTITY}"
        # "Apple Development: 张三 (ABCDE12345)" → 提醒把同一个 Team 配进工程，
        # 这样 Xcode 构建与脚本产物用的是同一个证书，TCC 授权才能共享。
        TEAM_ID="$(printf '%s' "${SIGN_IDENTITY}" | sed -n 's/.*(\([A-Z0-9]*\))$/\1/p')"
        if [[ -n "${TEAM_ID}" ]]; then
            echo "  提示：把 Xcode 工程的 Team 设为 ${TEAM_ID}，Xcode 构建就会用同一张证书"
        fi
    else
        echo "▸ 钥匙串里没有代码签名证书，改用 ad-hoc 签名 + 稳定指定要求（identifier）"
    fi
fi

# ---------------------------------------------------------------- 构建
SDK="$(xcrun --show-sdk-path)"
BUILD_ROOT="$ROOT/build/swiftc/${CONFIGURATION}"
MODULE_CACHE="${BUILD_ROOT}/modulecache"
APP="${OUTPUT_DIR}/${APP_NAME}.app"
TARGET="${BUILD_TARGET:-arm64-apple-macos13.5}"
SWIFT_FLAGS=(-swift-version 6)
APP_SWIFT_FLAGS=(-swift-version 5 -parse-as-library)
if [[ "${CONFIGURATION}" == "Release" ]]; then
    SWIFT_FLAGS+=(-O -wmo)
    APP_SWIFT_FLAGS+=(-O -wmo)
fi

mkdir -p "${BUILD_ROOT}" "${MODULE_CACHE}" "${OUTPUT_DIR}"
rm -rf "${APP}"
mkdir -p "${APP}/Contents/MacOS" "${APP}/Contents/Resources"

echo "▸ 编译 Domain（${CONFIGURATION}）"
swiftc -emit-library -static \
    -module-name HideWindowCore \
    -emit-module -emit-module-path "${BUILD_ROOT}/HideWindowCore.swiftmodule" \
    -module-cache-path "${MODULE_CACHE}" \
    -sdk "${SDK}" -target "${TARGET}" "${SWIFT_FLAGS[@]}" \
    -o "${BUILD_ROOT}/libHideWindowCore.a" \
    Sources/HideWindowCore/*.swift

echo "▸ 链接 App"
swiftc -module-name "${APP_NAME}" \
    -module-cache-path "${MODULE_CACHE}" \
    -sdk "${SDK}" -target "${TARGET}" "${APP_SWIFT_FLAGS[@]}" \
    -I "${BUILD_ROOT}" -L "${BUILD_ROOT}" -lHideWindowCore \
    -o "${APP}/Contents/MacOS/${APP_NAME}" \
    $(find Sources/HideWindowApp -name '*.swift')

# 兜底断言：链接"看似成功"却没产出可执行文件（例如 -o 指向被删掉的目录）时立刻报错，
# 不要带着一个空壳 .app 走到签名步骤——那会让人以为"没出包"却又不知道为什么。
if [[ ! -x "${APP}/Contents/MacOS/${APP_NAME}" ]]; then
    printf '\n✗ 链接没有产出可执行文件：%s\n' "${APP}/Contents/MacOS/${APP_NAME}" >&2
    exit 1
fi

# Info.plist：键与 Xcode 工程里的 GENERATE_INFOPLIST_FILE + INFOPLIST_KEY_* 一一对应。
cat > "${APP}/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key><string>zh-Hans</string>
	<key>CFBundleExecutable</key><string>${APP_NAME}</string>
	<key>CFBundleIdentifier</key><string>com.kevin.hidewindow</string>
	<key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
	<key>CFBundleName</key><string>${APP_NAME}</string>
	<key>CFBundlePackageType</key><string>APPL</string>
	<key>CFBundleShortVersionString</key><string>${VERSION}</string>
	<key>CFBundleVersion</key><string>${BUILD_NUMBER}</string>
	<key>LSMinimumSystemVersion</key><string>13.5</string>
	<key>LSUIElement</key><true/>
	<key>NSHumanReadableCopyright</key><string>Copyright © 2026 kevin. MIT License.</string>
	<key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST

# ---------------------------------------------------------------- 应用图标
# Resources/AppIcon.icns 由 `./Scripts/generate-icon.sh`（Tools/IconGen/main.py）生成，
# 与 Xcode 路径的 Resources/Assets.xcassets 同源。必须在签名之前放进 bundle：
# 资源变更会改变 cdhash，签名后再加会让 --verify 失败。
ICON_SRC="$ROOT/Resources/AppIcon.icns"
if [[ -f "$ICON_SRC" ]]; then
    cp -p "$ICON_SRC" "${APP}/Contents/Resources/AppIcon.icns"
    /usr/libexec/PlistBuddy -c 'Add :CFBundleIconFile string AppIcon' \
        "${APP}/Contents/Info.plist" >/dev/null
    echo "▸ 嵌入应用图标：Resources/AppIcon.icns"
else
    echo "⚠️  找不到 Resources/AppIcon.icns，产物会用系统默认图标；" >&2
    echo "   先运行 ./Scripts/generate-icon.sh 生成图标资源。" >&2
fi

# 签名：Debug 带 get-task-allow（与 Xcode 一致，方便调试器附加），Hardened Runtime 与工程设置一致。
ENTITLEMENTS="${BUILD_ROOT}/entitlements.plist"
SIGN_ENTITLEMENTS=""
if [[ "${CONFIGURATION}" == "Debug" ]]; then
    cat > "${ENTITLEMENTS}" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>com.apple.security.get-task-allow</key>
	<true/>
</dict>
</plist>
PLIST
    SIGN_ENTITLEMENTS="${ENTITLEMENTS}"
fi

echo "▸ 签名（${SIGN_IDENTITY}）"
# 稳定 DR 的生成、临时 requirements 文件位置、签名后校验都在 lib-signing.sh 里。
if [[ "$LEGACY_ADHOC" -eq 1 ]]; then
    hw_sign_app_legacy "$APP" "$SIGN_ENTITLEMENTS"
else
    hw_sign_app "$APP" "$SIGN_IDENTITY" "$SIGN_ENTITLEMENTS"
fi

# ---------------------------------------------------------------- 结果
BUNDLE_ID="$(hw_resolve_bundle_id "$APP")"
echo
echo "产物：${APP}"
echo "版本：${VERSION}（构建号 ${BUILD_NUMBER}，${CONFIGURATION}）"
if [[ -f "${APP}/Contents/Resources/AppIcon.icns" ]]; then
    echo "图标：AppIcon.icns（已嵌入）"
else
    echo "图标：未嵌入（系统默认）"
fi
hw_describe_signing "$APP"
echo
if [[ "$LEGACY_ADHOC" -eq 1 ]]; then
    echo "⚠️  旧式 ad-hoc 签名（--legacy-adhoc）：指定要求是 cdhash，每次重建都会变。"
    echo "   覆盖安装 / 重建后需要重新授予辅助功能权限，仅用于排查对比。"
elif [[ "$SIGN_IDENTITY" == "-" ]]; then
    hw_assert_stable_dr "$APP" \
        || { echo "✗ 稳定 ad-hoc 签名没有生效，请检查 Scripts/lib-signing.sh" >&2; exit 1; }
    echo "✅ 稳定签名：重建 / 覆盖安装后辅助功能授权保留，不需要重新授权。"
    echo "   首次迁移：若系统设置里已有旧的 hide-window 条目（cdhash 签名留下的），"
    echo "   执行一次「tccutil reset Accessibility ${BUNDLE_ID}」再重新授权即可长期有效。"
else
    echo "✅ 证书级签名：重建后辅助功能授权不会失效。"
fi