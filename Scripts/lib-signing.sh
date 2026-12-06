#!/usr/bin/env bash
# lib-signing.sh —— 签名辅助库，被 build-app.sh / package-dmg.sh / sign-stable.sh /
# smoke-signing.sh 用 `source` 引入。只定义函数，不改变调用方的 `set -o` 选项。
#
# 解决的问题
# ----------
# TCC（辅助功能授权）判定「这是不是同一个应用」看的是代码签名的**指定要求**
# （designated requirement，简称 DR）。ad-hoc 签名的默认 DR 是
#
#     designated => cdhash H"..."
#
# 即整个 app 的代码哈希：**每次重新构建 cdhash 都变**，旧授权记录的 DR 不再
# 匹配，于是覆盖安装 / 重建后要重新授权。
#
# 做法：ad-hoc 签名时用 `codesign --requirements <文件>` 显式嵌入一条与代码哈希
# 无关的稳定 DR：
#
#     designated => identifier "com.kevin.hidewindow"
#
# bundle id 从产物 Info.plist 的 CFBundleIdentifier 读取（本库不硬编码）。实测
# macOS 26 上 `codesign -d -r-` 输出 identifier、`codesign --verify --strict` 通过。
#
# 注意：Xcode 的 "Sign to Run Locally" 不会嵌入这条要求（默认仍是 cdhash）。
# Xcode 产物要用 sign-stable.sh 补签，或直接用 build-app.sh 构建。
#
# 兼容 macOS 自带 bash 3.2：不用关联数组 / mapfile，空数组展开一律
# `${arr[@]+"${arr[@]}"}`。

# 只允许被 source：直接执行时给出提示，避免有人把它当脚本跑。
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    echo "lib-signing.sh 是库文件，请用 source 引入（调用方见 Scripts/build-app.sh）" >&2
    exit 2
fi

# 可选的调用方旋钮（用变量而非参数，保持任务约定的函数签名）：
#   HW_SIGN_TIMESTAMP=1          证书签名时加 --timestamp（Developer ID 用；默认不加，离线可用）
#   HW_SIGN_REQUIREMENTS_DIR     稳定指定要求文件所在目录（默认 <app 所在目录>/.signing）
#   HW_SIGN_QUIET=1              不打印签名过程里的提示行
HW_SIGN_TIMESTAMP="${HW_SIGN_TIMESTAMP:-0}"
HW_SIGN_REQUIREMENTS_DIR="${HW_SIGN_REQUIREMENTS_DIR:-}"
HW_SIGN_QUIET="${HW_SIGN_QUIET:-0}"

# ---------------------------------------------------------------- 读取签名信息

# 打印产物的指定要求（DR）本体，例如 `identifier "com.kevin.hidewindow"`。
# 不同 macOS 版本的 codesign 会给非嵌入的 DR 行加 `# ` 前缀（cdhash 就是这种），
# 统一剥掉；stderr 里的 `Executable=` 等噪声一并过滤。
hw_designated_requirement() {
    local app="${1:?hw_designated_requirement 需要 app 路径}"
    if [[ ! -d "$app" ]]; then
        printf '找不到 app：%s\n' "$app" >&2
        return 1
    fi
    local raw line
    raw="$(codesign -d -r- "$app" 2>&1 || true)"
    line="$(printf '%s\n' "$raw" \
        | sed -n 's/^#\{0,1\}[[:space:]]*designated => //p' \
        | tail -1)"
    printf '%s\n' "$line"
}

# 判断一段 DR 文本是否稳定：非空且不含 cdhash 即为稳定。
hw_is_stable_requirement() {
    local requirement="${1:-}"
    [[ -n "$requirement" ]] || return 1
    case "$requirement" in
        *cdhash*) return 1 ;;
    esac
    return 0
}

# 从产物 Info.plist 读 bundle id（不硬编码）。
hw_resolve_bundle_id() {
    local app="${1:?hw_resolve_bundle_id 需要 app 路径}"
    local plist="$app/Contents/Info.plist"
    local bundle_id=""
    if [[ ! -f "$plist" ]]; then
        printf '找不到 Info.plist：%s\n' "$plist" >&2
        return 1
    fi
    if [[ -x /usr/libexec/PlistBuddy ]]; then
        bundle_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$plist" 2>/dev/null || true)"
    fi
    if [[ -z "$bundle_id" ]]; then
        bundle_id="$(plutil -extract CFBundleIdentifier raw -o - "$plist" 2>/dev/null || true)"
    fi
    if [[ -z "$bundle_id" ]]; then
        printf 'Info.plist 里没有 CFBundleIdentifier：%s\n' "$plist" >&2
        return 1
    fi
    printf '%s\n' "$bundle_id"
}

# 打印签名摘要（签名方式、DR、稳定性），供脚本输出与 CI 断言。
# 最后一行以 `stable=yes` / `stable=no` 结尾，方便 grep。
hw_describe_signing() {
    local app="${1:?hw_describe_signing 需要 app 路径}"
    if [[ ! -d "$app" ]]; then
        printf '找不到 app：%s\n' "$app" >&2
        return 1
    fi
    local info authority requirement kind
    info="$(codesign -dvvv "$app" 2>&1 || true)"
    authority="$(printf '%s\n' "$info" | sed -n 's/^Authority=//p' | head -1)"
    case "$info" in
        *"Signature=adhoc"*) kind="ad-hoc" ;;
        *"Authority="*)      kind="证书" ;;
        *)                   kind="未签名" ;;
    esac
    requirement="$(hw_designated_requirement "$app")" || requirement=""

    printf '签名方式：%s\n' "$kind"
    if [[ -n "$authority" ]]; then
        printf '签名身份：%s\n' "$authority"
    fi
    if [[ -z "$requirement" ]]; then
        printf '指定要求：（读不到，可能未签名）\n'
        printf '稳定性：无法判断（stable=no）\n'
        return 0
    fi
    printf '指定要求：%s\n' "$requirement"
    if hw_is_stable_requirement "$requirement"; then
        printf '稳定性：稳定，重建/覆盖安装后辅助功能授权保留（stable=yes）\n'
    else
        printf '稳定性：不稳定，指定要求是 cdhash，每次重建都会变（stable=no）\n'
    fi
}

# DR 含 cdhash（或读不到）时非零退出。CI / smoke-signing 用它做断言。
hw_assert_stable_dr() {
    local app="${1:?hw_assert_stable_dr 需要 app 路径}"
    local requirement
    requirement="$(hw_designated_requirement "$app")" || return 1
    if [[ -z "$requirement" ]]; then
        printf '✗ 读不到指定要求（未签名？）：%s\n' "$app" >&2
        return 1
    fi
    if ! hw_is_stable_requirement "$requirement"; then
        printf '✗ 指定要求不稳定（含 cdhash）：%s\n' "$requirement" >&2
        printf '  每次重建 cdhash 都会变，TCC 辅助功能授权会失效。\n' >&2
        return 1
    fi
    return 0
}

# ---------------------------------------------------------------- 签名

# 内部：写稳定指定要求文件并打印路径。放在构建目录内（默认 <app 目录>/.signing），
# 不落在仓库根；同目录复用同一个文件，不随构建堆积。
_hw_prepare_requirements_file() {
    local app="$1" bundle_id="$2" dir req
    dir="${HW_SIGN_REQUIREMENTS_DIR:-$(dirname "$app")/.signing}"
    if ! mkdir -p "$dir" 2>/dev/null; then
        dir="${TMPDIR:-/tmp}/hide-window-signing"
        mkdir -p "$dir"
        printf '提示：%s 不可写，指定要求文件改放到 %s\n' \
            "$(dirname "$app")/.signing" "$dir" >&2
    fi
    req="$dir/requirements.txt"
    printf 'designated => identifier "%s"\n' "$bundle_id" > "$req"
    printf '%s\n' "$req"
}

# 内部：codesign 公共参数。requirements_file 为空表示不嵌入（证书签名 / 旧式 ad-hoc）。
_hw_codesign_bundle() {
    local app="$1" identity="$2" entitlements="$3" requirements_file="$4"
    local -a args
    args=(--force --options runtime)
    if [[ "${HW_SIGN_TIMESTAMP}" == "1" ]]; then
        args+=(--timestamp)
    else
        args+=(--timestamp=none)
    fi
    if [[ -n "$entitlements" ]]; then
        if [[ ! -f "$entitlements" ]]; then
            printf '找不到 entitlements 文件：%s\n' "$entitlements" >&2
            return 1
        fi
        args+=(--entitlements "$entitlements")
    fi
    if [[ -n "$requirements_file" ]]; then
        if [[ ! -f "$requirements_file" ]]; then
            printf '找不到 requirements 文件：%s\n' "$requirements_file" >&2
            return 1
        fi
        args+=(--requirements "$requirements_file")
    fi
    args+=(--sign "$identity" "$app")
    codesign "${args[@]}"
}

# 内部：签名后 strict 校验。
_hw_verify_strict() {
    local app="$1"
    if codesign --verify --strict "$app" 2>/dev/null; then
        return 0
    fi
    printf '签名校验失败：%s\n' "$app" >&2
    codesign --verify --strict --verbose=2 "$app" >&2 || true
    return 1
}

# 给 app 签名。
#   hw_sign_app <app> <identity|-> [entitlements]
#
# identity 为 "-"：ad-hoc 签名，并从 Info.plist 的 bundle id 生成稳定 DR 嵌入。
# identity 为证书名：按证书签名（证书级 DR 本身稳定，不嵌入自定义 requirements）。
# 成功后一定跑一次 `codesign --verify --strict`。
hw_sign_app() {
    local app="${1:?hw_sign_app 需要 app 路径}"
    local identity="${2:?hw_sign_app 需要签名身份（ad-hoc 用 -）}"
    local entitlements="${3:-}"
    if [[ ! -d "$app" ]]; then
        printf '找不到 app：%s\n' "$app" >&2
        return 1
    fi
    # 相对路径先转绝对：requirements 目录取 dirname，不能在仓库根留下 ./.signing。
    if [[ "$app" != /* ]]; then
        app="$(cd "$(dirname "$app")" && pwd)/$(basename "$app")"
    fi

    if [[ "$identity" == "-" ]]; then
        local bundle_id requirements_file
        bundle_id="$(hw_resolve_bundle_id "$app")" || return 1
        requirements_file="$(_hw_prepare_requirements_file "$app" "$bundle_id")" || return 1
        if [[ "${HW_SIGN_QUIET}" != "1" ]]; then
            printf '  ad-hoc 稳定指定要求：identifier "%s"（%s）\n' \
                "$bundle_id" "$requirements_file"
        fi
        _hw_codesign_bundle "$app" "-" "$entitlements" "$requirements_file" || return 1
    else
        _hw_codesign_bundle "$app" "$identity" "$entitlements" "" || return 1
    fi

    _hw_verify_strict "$app" || return 1
    return 0
}

# 旧式 ad-hoc 签名：不嵌入 requirements，DR 就是 cdhash。
# **仅用于排查对比**（--legacy-adhoc），或复现历史行为。
hw_sign_app_legacy() {
    local app="${1:?hw_sign_app_legacy 需要 app 路径}"
    local entitlements="${2:-}"
    if [[ ! -d "$app" ]]; then
        printf '找不到 app：%s\n' "$app" >&2
        return 1
    fi
    _hw_codesign_bundle "$app" "-" "$entitlements" "" || return 1
    _hw_verify_strict "$app" || return 1
    return 0
}

# 先签 app 内部嵌套的 framework / dylib（由深到浅），供签名顺序要求使用。
# 嵌套代码不需要稳定 DR（TCC 只看主 app），沿用调用方的身份与时间戳设置。
hw_sign_nested_code() {
    local app="${1:?hw_sign_nested_code 需要 app 路径}"
    local identity="${2:--}"
    local -a args
    args=(--force --options runtime)
    if [[ "${HW_SIGN_TIMESTAMP}" == "1" ]]; then
        args+=(--timestamp)
    else
        args+=(--timestamp=none)
    fi
    args+=(--sign "$identity")

    local nested
    while IFS= read -r -d '' nested; do
        codesign "${args[@]}" "$nested"
    done < <(find "$app/Contents" -depth \
        \( -name '*.framework' -o -name '*.dylib' \) -print0 2>/dev/null)
    return 0
}