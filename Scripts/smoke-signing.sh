#!/usr/bin/env bash
# smoke-signing.sh —— 签名稳定性回归测试。
#
# 验证「覆盖安装 / 重建后辅助功能授权不失效」的前提：两次独立构建出来的
# HideWindow.app，指定要求（DR）必须**完全相同**、**不含 cdhash**、等于
# `identifier "<Info.plist 里的 CFBundleIdentifier>"`，并且签名校验通过。
#
# 做法：用 Scripts/build-app.sh 构建到两个不同目录（各自重新编译、重新签名），
# 再比较 DR。ad-hoc 签名若退回默认的 cdhash，两次构建的 DR 必然不同 → 失败。
#
# 用法：
#   ./Scripts/smoke-signing.sh              # 构建两次后断言（约 20 秒）
#   ./Scripts/smoke-signing.sh --skip-build # 复用 build/smoke-signing/{a,b} 的产物
#
# 产物：build/smoke-signing/a/HideWindow.app、build/smoke-signing/b/HideWindow.app
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$ROOT"
# shellcheck source=lib-signing.sh
source "$SCRIPT_DIR/lib-signing.sh"

APP_NAME="HideWindow"
BASE="$ROOT/build/smoke-signing"
APP_A="$BASE/a/$APP_NAME.app"
APP_B="$BASE/b/$APP_NAME.app"
EXPECTED_BUNDLE_ID="com.kevin.hidewindow"
DO_BUILD=1

usage() {
    cat <<'USAGE'
用法：Scripts/smoke-signing.sh [--skip-build]

  --skip-build   不重新构建，直接校验 build/smoke-signing/{a,b} 里的产物
  -h, --help     显示本帮助
USAGE
    exit 0
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --skip-build) DO_BUILD=0; shift ;;
        -h|--help)    usage ;;
        *) printf '未知参数：%s（-h 查看用法）\n' "$1" >&2; exit 1 ;;
    esac
done

fail() {
    printf '✗ %s\n' "$*" >&2
    exit 1
}

if [[ "$DO_BUILD" -eq 1 ]]; then
    echo "▸ 第一次构建（Debug）→ $APP_A"
    "$SCRIPT_DIR/build-app.sh" --output "$BASE/a"
    echo
    echo "▸ 第二次构建（Debug）→ $APP_B"
    "$SCRIPT_DIR/build-app.sh" --output "$BASE/b"
    echo
fi

[[ -d "$APP_A" ]] || fail "缺少产物：$APP_A（不要加 --skip-build 先构建一次）"
[[ -d "$APP_B" ]] || fail "缺少产物：$APP_B（不要加 --skip-build 先构建一次）"

# 1) 两个产物都必须通过签名校验。
for app in "$APP_A" "$APP_B"; do
    codesign --verify --strict "$app" >/dev/null 2>&1 \
        || fail "签名校验未通过：$app"
done

# 2) DR 必须一致、稳定、且是 bundle id 级别的 identifier。
DR_A="$(hw_designated_requirement "$APP_A")" || fail "读不到第一次构建的 DR"
DR_B="$(hw_designated_requirement "$APP_B")" || fail "读不到第二次构建的 DR"
BUNDLE_ID="$(hw_resolve_bundle_id "$APP_A")" || fail "读不到 bundle id"
EXPECTED_DR="identifier \"${BUNDLE_ID}\""

echo "第一次 DR：${DR_A}"
echo "第二次 DR：${DR_B}"
echo "期望 DR  ：${EXPECTED_DR}"
echo

[[ "$BUNDLE_ID" == "$EXPECTED_BUNDLE_ID" ]] \
    || fail "bundle id 漂移：${BUNDLE_ID}（期望 ${EXPECTED_BUNDLE_ID}）"
[[ "$DR_A" == "$DR_B" ]] \
    || fail "两次构建的 DR 不一致：'${DR_A}' vs '${DR_B}'（ad-hoc 可能退回了 cdhash）"
case "$DR_A" in
    *cdhash*) fail "DR 含 cdhash：${DR_A}（重建后会变，TCC 授权会失效）" ;;
esac
[[ "$DR_A" == "$EXPECTED_DR" ]] \
    || fail "DR 不是预期的 identifier：'${DR_A}'（期望 '${EXPECTED_DR}'）"

echo "✅ smoke-signing 通过：两次构建 DR 相同、不含 cdhash、等于 '${EXPECTED_DR}'，且签名校验通过。"
echo "   结论：稳定指定要求生效，覆盖安装 / 重建后辅助功能授权无需重新授予。"