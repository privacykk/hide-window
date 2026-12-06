#!/usr/bin/env bash
# 给已有的 .app 补稳定签名（例如 Xcode 构建产物）。
#
# Xcode 的 "Sign to Run Locally" 生成的是 ad-hoc 签名，指定要求（DR）是
# `cdhash H"..."`：每次构建都变，TCC 辅助功能授权就会失效。本脚本按
# Scripts/lib-signing.sh 的方式重新签名，并嵌入稳定 DR
# `designated => identifier "<Info.plist 里的 CFBundleIdentifier>"`；
# 原有 entitlements 会原样保留（Xcode Debug 的 get-task-allow 不会丢）。
#
# 用法：
#   ./Scripts/sign-stable.sh build/app/HideWindow.app
#   ./Scripts/sign-stable.sh ~/Library/Developer/Xcode/DerivedData/.../HideWindow.app
#   ./Scripts/sign-stable.sh <app> --identity "Apple Development: 名字 (TEAMID)"
#
# 注意：补签后需要退出并重新打开应用（TCC 对已运行的进程不生效）。
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
# shellcheck source=lib-signing.sh
source "$SCRIPT_DIR/lib-signing.sh"

APP=""
IDENTITY=""

usage() {
    cat <<'USAGE'
用法：Scripts/sign-stable.sh <App.app> [--identity <证书名>]

  <App.app>          要补签的应用（可以是 Xcode 构建产物）
  --identity <名字>  用证书签名（默认 ad-hoc + 稳定指定要求）
  -h, --help         显示本帮助
USAGE
    exit 0
}

die() { printf '错误：%s\n' "$*" >&2; exit 1; }

while [[ $# -gt 0 ]]; do
    case "$1" in
        --identity)  IDENTITY="${2:?--identity 需要证书名称}"; shift 2 ;;
        -h|--help)   usage ;;
        --*)         die "未知参数：$1（-h 查看用法）" ;;
        *)
            [[ -z "$APP" ]] || die "只能指定一个 app：$APP"
            APP="$1"; shift ;;
    esac
done

[[ -n "$APP" ]] || die "请指定要补签的 .app 路径（-h 查看用法）"
[[ "$APP" == /* ]] || APP="$(cd "$(dirname "$APP")" && pwd)/$(basename "$APP")"
[[ -d "$APP" ]] || die "找不到 app：$APP"
[[ -f "$APP/Contents/Info.plist" ]] || die "不是 app bundle（缺 Info.plist）：$APP"

BUNDLE_ID="$(hw_resolve_bundle_id "$APP")"

# 应用在跑就提醒一句：签名可以照签，但权限变更要重启才生效。
EXECUTABLE="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' \
    "$APP/Contents/Info.plist" 2>/dev/null || true)"
if [[ -n "$EXECUTABLE" ]] && pgrep -x "$EXECUTABLE" >/dev/null 2>&1; then
    echo "⚠️  ${EXECUTABLE} 正在运行：补签后请退出并重新打开，授权状态才会刷新。"
fi

# 保留原有 entitlements：Xcode Debug 产物带 get-task-allow，直接重签会丢。
ENTITLEMENTS=""
cleanup() {
    if [[ -n "$ENTITLEMENTS" ]]; then
        rm -f "$ENTITLEMENTS"
    fi
}
trap cleanup EXIT

ent_tmp="$(mktemp "${TMPDIR:-/tmp}/hidewindow-entitlements.XXXXXX")"
if codesign -d --entitlements :- "$APP" >"$ent_tmp" 2>/dev/null && [[ -s "$ent_tmp" ]]; then
    ENTITLEMENTS="$ent_tmp"
    echo "▸ 保留原有 entitlements"
else
    rm -f "$ent_tmp"
fi

SIGN_IDENTITY="${IDENTITY:--}"
echo "▸ 补签：$APP"
echo "▸ 签名身份：${SIGN_IDENTITY}（bundle id：${BUNDLE_ID}）"

# 先签嵌套代码（framework / dylib），最后签外层 app 并嵌入稳定 DR。
hw_sign_nested_code "$APP" "$SIGN_IDENTITY"
hw_sign_app "$APP" "$SIGN_IDENTITY" "$ENTITLEMENTS"

codesign --verify --deep --strict --verbose=2 "$APP" 2>&1 | sed 's/^/    /'
hw_describe_signing "$APP"
hw_assert_stable_dr "$APP" \
    || die "稳定指定要求没有生效，请检查 Scripts/lib-signing.sh"

echo
echo "✅ 已补签：重建 / 覆盖安装后辅助功能授权保留（DR 为 identifier，不再绑定 cdhash）。"
echo "   首次迁移：若系统设置里已有旧的 hide-window 条目（cdhash 签名留下的），"
echo "   执行一次「tccutil reset Accessibility ${BUNDLE_ID}」再重新授权即可长期有效。"
echo "   补签后请退出并重新打开应用。"