#!/usr/bin/env bash
#
# package-dmg.sh —— 构建 HideWindow.app 并打包为 DMG
#
# 默认走「本地 ad-hoc 签名 + 稳定指定要求」，用于自己验证安装流程；正式分发用
# --signing developer-id，需要时再加 --notarize 走公证。
#
# 用法：
#   Scripts/package-dmg.sh                        # ad-hoc（稳定 DR），Release 通用二进制
#   Scripts/package-dmg.sh --signing developer-id --identity "Developer ID Application: ..."
#   Scripts/package-dmg.sh --signing developer-id --notarize --notary-profile hide-window
#   Scripts/package-dmg.sh --signing legacy-adhoc # 旧式 ad-hoc（cdhash DR，仅排查用）
#   Scripts/package-dmg.sh --skip-build           # 复用上次构建产物，只重新签名打包
#
# 稳定 DR：ad-hoc 路径会显式嵌入 `designated => identifier "<bundle id>"`，
# 覆盖安装 / 重建后辅助功能（TCC）授权保留，不再需要重新授权。实现见
# Scripts/lib-signing.sh；原则见 ENVIRONMENT.md「签名与辅助功能授权」。
#
# 公证凭据（--notarize 时二选一）：
#   1. 预先存好的 notarytool keychain profile：--notary-profile <名字>
#   2. 环境变量：APPLE_ID、APPLE_TEAM_ID、APPLE_APP_PASSWORD
#      （密码必须是 App 专用密码，不是 Apple ID 登录密码）
#
# 产物：
#   dist/HideWindow-<版本>[-adhoc|-unsigned].dmg
#   dist/HideWindow-<版本>[-adhoc|-unsigned].dmg.sha256

set -euo pipefail

readonly SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$ROOT"
# shellcheck source=lib-signing.sh
source "$SCRIPT_DIR/lib-signing.sh"
readonly PROJECT="$ROOT/HideWindow.xcodeproj"
readonly SCHEME="HideWindow"
readonly APP_NAME="HideWindow"

SIGNING="adhoc"          # adhoc（稳定 DR） | legacy-adhoc（cdhash） | developer-id | none
IDENTITY=""
NOTARIZE=0
NOTARY_PROFILE="${NOTARY_PROFILE:-}"
VERSION=""
BUILD_NUMBER=""
OUTPUT_DIR="$ROOT/dist"
DO_BUILD=1
KEEP_STAGE=0

MOUNT_POINT=""
STAGE_DIR=""

log()  { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m警告:\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m错误:\033[0m %s\n' "$*" >&2; exit 1; }

usage() {
    awk 'NR > 1 {
        if ($0 ~ /^#/) { sub(/^# ?/, ""); print; next }
        exit
    }' "${BASH_SOURCE[0]}"
    exit 0
}

cleanup() {
    if [[ -n "$MOUNT_POINT" && -d "$MOUNT_POINT" ]]; then
        hdiutil detach "$MOUNT_POINT" -quiet -force >/dev/null 2>&1 || true
    fi
    if [[ -n "$STAGE_DIR" && -d "$STAGE_DIR" && "$KEEP_STAGE" -eq 0 ]]; then
        rm -rf "$STAGE_DIR"
    fi
    if [[ -n "${DMG_TMP:-}" && -f "$DMG_TMP" ]]; then
        rm -f "$DMG_TMP"
    fi
}
trap cleanup EXIT

while [[ $# -gt 0 ]]; do
    case "$1" in
        --signing)        SIGNING="${2:?--signing 需要参数}"; shift 2 ;;
        --identity)       IDENTITY="${2:?--identity 需要参数}"; shift 2 ;;
        --notarize)       NOTARIZE=1; shift ;;
        --notary-profile) NOTARY_PROFILE="${2:?--notary-profile 需要参数}"; shift 2 ;;
        --version)        VERSION="${2:?--version 需要参数}"; shift 2 ;;
        --build-number)   BUILD_NUMBER="${2:?--build-number 需要参数}"; shift 2 ;;
        --output)         OUTPUT_DIR="${2:?--output 需要参数}"; shift 2 ;;
        --skip-build)     DO_BUILD=0; shift ;;
        --keep-stage)     KEEP_STAGE=1; shift ;;
        -h|--help)        usage ;;
        *) die "未知参数：$1（--help 查看用法）" ;;
    esac
done

case "${SIGNING}" in
    adhoc|legacy-adhoc|developer-id|none) ;;
    *) die "--signing 只支持 adhoc / legacy-adhoc / developer-id / none" ;;
esac

if [[ "$NOTARIZE" -eq 1 && "${SIGNING}" != "developer-id" ]]; then
    die "--notarize 只能配合 --signing developer-id 使用"
fi

# ---------- 预检 ----------

command -v xcodebuild >/dev/null || die "找不到 xcodebuild，请先安装 Xcode 命令行工具"
command -v hdiutil    >/dev/null || die "找不到 hdiutil"
command -v codesign   >/dev/null || die "找不到 codesign"

if [[ -z "$VERSION" ]]; then
    VERSION="$(sed -n 's/^[[:space:]]*MARKETING_VERSION = \(.*\);/\1/p' \
        "$PROJECT/project.pbxproj" | head -1)"
fi
[[ -n "$VERSION" ]] || die "无法从工程读取 MARKETING_VERSION，请用 --version 指定"

# 构建号默认用时间戳，与 MARKETING_VERSION 分离（见 docs/04 发布检查清单）
if [[ -z "$BUILD_NUMBER" ]]; then
    BUILD_NUMBER="$(date +%Y%m%d%H%M)"
fi

case "${SIGNING}" in
    adhoc)        DMG_SUFFIX="-adhoc" ;;
    legacy-adhoc) DMG_SUFFIX="-adhoc" ;;
    developer-id) DMG_SUFFIX="" ;;
    none)         DMG_SUFFIX="-unsigned" ;;
esac

readonly BUILD_ROOT="$ROOT/build/dmg"
readonly DERIVED_DATA="$BUILD_ROOT/DerivedData"
readonly APP_PATH="$DERIVED_DATA/Build/Products/Release/$APP_NAME.app"
readonly DMG_PATH="$OUTPUT_DIR/$APP_NAME-$VERSION$DMG_SUFFIX.dmg"
readonly DMG_TMP="$BUILD_ROOT/.$APP_NAME-$VERSION$DMG_SUFFIX.tmp.dmg"

mkdir -p "$OUTPUT_DIR" "$BUILD_ROOT"

log "版本 ${VERSION}（构建号 ${BUILD_NUMBER}），签名方式：${SIGNING}"

# Developer ID 未显式指定时自动挑第一张证书
if [[ "${SIGNING}" == "developer-id" && -z "$IDENTITY" ]]; then
    IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null \
        | sed -n 's/.*"\(Developer ID Application:.*\)"/\1/p' | head -1)"
    [[ -n "$IDENTITY" ]] || die "找不到 Developer ID Application 证书，请用 --identity 指定或先安装证书"
    log "自动选择签名身份：$IDENTITY"
fi

# ---------- 构建 ----------

if [[ "$DO_BUILD" -eq 1 ]]; then
    log "构建 Release 通用二进制（arm64 + x86_64）"
    # 先清掉旧产物，避免 --skip-build 误用上一次配置生成的 app
    rm -rf "$APP_PATH"

    # xcodebuild 的日志同时打到终端与文件：失败时才能回头判断是哪种失败。
    XCB_LOG="$BUILD_ROOT/xcodebuild.log"
    set +e
    xcodebuild \
        -project "$PROJECT" \
        -scheme "$SCHEME" \
        -configuration Release \
        -derivedDataPath "$DERIVED_DATA" \
        -packageCachePath "$DERIVED_DATA/package-cache" \
        -destination "generic/platform=macOS" \
        ARCHS="arm64 x86_64" \
        ONLY_ACTIVE_ARCH=NO \
        MARKETING_VERSION="$VERSION" \
        CURRENT_PROJECT_VERSION="$BUILD_NUMBER" \
        CODE_SIGNING_ALLOWED=NO \
        CODE_SIGNING_REQUIRED=NO \
        build 2>&1 | tee "$XCB_LOG" | tail -40
    XCB_STATUS="${PIPESTATUS[0]}"
    set -e

    if [[ "$XCB_STATUS" -ne 0 ]]; then
        # 受限终端 / 沙箱里最常见的失败：xcodebuild 解析本地 SwiftPM 包时要写
        # ~/Library/Caches/org.swift.swiftpm，被拒后整个构建就停在这里，
        # 表现为「脚本跑完没有 dmg」。这条诊断写死在这里，省得再猜。
        if grep -q "org.swift.swiftpm" "$XCB_LOG" 2>/dev/null; then
            die "$(printf '%s\n' \
                "xcodebuild 无法写入 ~/Library/Caches/org.swift.swiftpm，构建在第 0 步就失败了，所以没有 dmg。" \
                "这不是代码问题：该目录在沙箱 / 受限终端里不可写（SwiftPM 解析本地包要写清单缓存）。处理办法：" \
                "  1) 在普通「终端.app」里重跑：./Scripts/package-dmg.sh（推荐）" \
                "  2) 或用 xcodebuild 手动构建好 Release 产物后：./Scripts/package-dmg.sh --skip-build" \
                "  3) 只想要 .app（不出 dmg）：./Scripts/build-app.sh  # 产物 build/app/HideWindow.app" \
                "完整日志：${XCB_LOG}")"
        fi
        die "xcodebuild 构建失败（退出码 ${XCB_STATUS}），完整日志：${XCB_LOG}"
    fi
else
    log "跳过构建，复用 $APP_PATH"
    [[ -d "$APP_PATH" ]] || die "--skip-build 需要已有构建产物：$APP_PATH"
fi

[[ -d "$APP_PATH" ]] || die "构建完成但找不到 $APP_PATH"

ARCHS_FOUND="$(lipo -archs "$APP_PATH/Contents/MacOS/$APP_NAME")"
log "可执行文件架构：$ARCHS_FOUND"
[[ "$ARCHS_FOUND" == *arm64* && "$ARCHS_FOUND" == *x86_64* ]] \
    || die "产物不是 arm64 + x86_64 通用二进制（实际：${ARCHS_FOUND}）"

# 图标：Xcode 路径由 Resources/Assets.xcassets 编译成 Assets.car；build-app.sh 路径是 AppIcon.icns。
# 缺图标时 Finder / Dock 会显示系统默认图标，属于「看起来没装好」的低级问题，直接拦住。
if [[ -f "$APP_PATH/Contents/Resources/Assets.car" ]]; then
    log "应用图标：Assets.car（来自 Resources/Assets.xcassets）"
elif [[ -f "$APP_PATH/Contents/Resources/AppIcon.icns" ]]; then
    log "应用图标：AppIcon.icns"
else
    die "产物里没有应用图标（Assets.car / AppIcon.icns 都缺）；先运行 ./Scripts/generate-icon.sh"
fi

# ---------- 签名 ----------

# Developer ID 签名要安全时间戳（联网）；其余路径不联网，保持 --timestamp=none。
# 库通过这个变量决定 codesign 参数（见 Scripts/lib-signing.sh）。
if [[ "${SIGNING}" == "developer-id" ]]; then
    HW_SIGN_TIMESTAMP=1
else
    HW_SIGN_TIMESTAMP=0
fi

if [[ "${SIGNING}" != "none" ]]; then
    sign_target="$IDENTITY"
    if [[ "${SIGNING}" == "adhoc" || "${SIGNING}" == "legacy-adhoc" ]]; then
        sign_target="-"
    fi

    log "签名（${SIGNING}）：${APP_NAME}.app"
    # 顺序：先嵌套的 framework / dylib，最后外层 app（带稳定指定要求）。
    hw_sign_nested_code "$APP_PATH" "$sign_target"
    if [[ "${SIGNING}" == "legacy-adhoc" ]]; then
        hw_sign_app_legacy "$APP_PATH"
    else
        hw_sign_app "$APP_PATH" "$sign_target"
    fi

    codesign --verify --deep --strict --verbose=2 "$APP_PATH" 2>&1 | sed 's/^/    /'
    hw_describe_signing "$APP_PATH" | sed 's/^/    /'
    if [[ "${SIGNING}" != "legacy-adhoc" ]]; then
        hw_assert_stable_dr "$APP_PATH" \
            || die "稳定指定要求没有生效（应为 identifier 而不是 cdhash）"
    fi
else
    warn "跳过签名（--signing none），产物无法在干净机器上直接运行"
fi

# ---------- 制作 DMG ----------

STAGE_DIR="$BUILD_ROOT/stage"
rm -rf "$STAGE_DIR"
mkdir -p "$STAGE_DIR"

log "准备 DMG 内容（应用 + /Applications 快捷方式）"
# 用 ditto 而不是 cp -R，保留签名与扩展属性
ditto "$APP_PATH" "$STAGE_DIR/$APP_NAME.app"
ln -s /Applications "$STAGE_DIR/Applications"

rm -f "$DMG_TMP"

log "创建磁盘映像"
# 先写到临时文件，成功后再替换，避免打包失败把上一份可用 DMG 删掉
hdiutil create \
    -volname "hide-window $VERSION" \
    -srcfolder "$STAGE_DIR" \
    -fs HFS+ \
    -format UDZO \
    -ov \
    "$DMG_TMP"

mv -f "$DMG_TMP" "$DMG_PATH"

# Developer ID 时给 DMG 本身也签名，公证才认
if [[ "${SIGNING}" == "developer-id" ]]; then
    log "签名 DMG"
    codesign --force --timestamp --sign "$IDENTITY" "$DMG_PATH"
fi

# ---------- 公证（可选） ----------

if [[ "$NOTARIZE" -eq 1 ]]; then
    command -v xcrun >/dev/null || die "找不到 xcrun，无法公证"

    if [[ -n "$NOTARY_PROFILE" ]]; then
        notary_args=(--keychain-profile "$NOTARY_PROFILE")
    else
        : "${APPLE_ID:?--notarize 需要 --notary-profile 或环境变量 APPLE_ID}"
        : "${APPLE_TEAM_ID:?--notarize 需要 --notary-profile 或环境变量 APPLE_TEAM_ID}"
        : "${APPLE_APP_PASSWORD:?--notarize 需要 --notary-profile 或环境变量 APPLE_APP_PASSWORD}"
        notary_args=(--apple-id "$APPLE_ID" --team-id "$APPLE_TEAM_ID" --password "$APPLE_APP_PASSWORD")
    fi

    log "提交公证（notarytool，等待结果）"
    xcrun notarytool submit "$DMG_PATH" "${notary_args[@]}" --wait

    log "装订公证票据（stapler）"
    xcrun stapler staple "$DMG_PATH"
fi

# ---------- 验证 ----------

log "校验磁盘映像"
hdiutil verify "$DMG_PATH" >/dev/null

log "挂载验证"
MOUNT_POINT="$(mktemp -d "$BUILD_ROOT/mnt.XXXXXX")"
hdiutil attach -nobrowse -readonly -mountpoint "$MOUNT_POINT" "$DMG_PATH" -quiet

[[ -d "$MOUNT_POINT/$APP_NAME.app" ]] || die "DMG 内缺少 $APP_NAME.app"
[[ -L "$MOUNT_POINT/Applications" ]] || die "DMG 内缺少 /Applications 快捷方式"

if [[ "${SIGNING}" != "none" ]]; then
    codesign --verify --deep --strict "$MOUNT_POINT/$APP_NAME.app" \
        || die "DMG 内应用签名校验失败"
    hw_describe_signing "$MOUNT_POINT/$APP_NAME.app" | sed 's/^/    /'
    if [[ "${SIGNING}" != "legacy-adhoc" ]]; then
        hw_assert_stable_dr "$MOUNT_POINT/$APP_NAME.app" \
            || die "DMG 内应用的指定要求不稳定（应为 identifier 而不是 cdhash）"
    fi
fi

DMG_APP_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' \
    "$MOUNT_POINT/$APP_NAME.app/Contents/Info.plist")"
[[ "$DMG_APP_VERSION" == "$VERSION" ]] \
    || die "版本号不一致：DMG 内 ${DMG_APP_VERSION}，期望 ${VERSION}"

hdiutil detach "$MOUNT_POINT" -quiet
MOUNT_POINT=""

# ---------- 收尾 ----------

if [[ "$NOTARIZE" -eq 1 ]]; then
    log "Gatekeeper 评估"
    spctl -a -vv -t open --context context:primary-signature "$DMG_PATH" 2>&1 | sed 's/^/    /' \
        || die "公证后 Gatekeeper 评估仍未通过"
elif [[ "${SIGNING}" == "adhoc" ]]; then
    warn "ad-hoc 签名（已嵌入稳定指定要求）：其他 Mac 首次打开仍需右键「打开」；"
    warn "辅助功能授权在覆盖安装 / 重建后保留，不需要重新授权。"
elif [[ "${SIGNING}" == "legacy-adhoc" ]]; then
    warn "旧式 ad-hoc 签名（cdhash DR）：其他 Mac 首次打开需右键「打开」，"
    warn "且每次重新构建后辅助功能授权都要重新授予（仅排查用）。"
fi

log "计算校验和"
(
    cd "$OUTPUT_DIR"
    shasum -a 256 "$(basename "$DMG_PATH")" > "$(basename "$DMG_PATH").sha256"
)

SIZE="$(du -h "$DMG_PATH" | awk '{print $1}')"

printf '\n'
log "完成：${DMG_PATH}（${SIZE}）"
log "校验：$DMG_PATH.sha256"
if [[ "$KEEP_STAGE" -eq 1 ]]; then
    log "保留的暂存目录：$STAGE_DIR"
fi