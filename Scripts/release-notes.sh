#!/usr/bin/env bash
#
# release-notes.sh —— 生成「简洁版」发布说明（GitHub Release 正文）
#
# 取数顺序：
#   1. CHANGELOG.md 的 [Unreleased] 段；为空时取 [<版本>] 段
#      → 每条变更只保留**标题**（加粗部分），按「新增 / 修复 / 变更 …」分组
#   2. 上面都没有时，退化为「上一个 tag 之后的 Conventional Commits」，
#      只取 feat / fix / perf / refactor（真正的行为变更）
#
# 用法：
#   Scripts/release-notes.sh --version 0.3.0 --build 2026120601 --tag v0.3.0
#   Scripts/release-notes.sh --version 0.3.0 --output build/release-notes.md
#   Scripts/release-notes.sh --version 0.3.0 --previous-tag v0.2.1 --max 5
#
# GitHub Actions 里额外读取：GITHUB_REPOSITORY / GITHUB_SERVER_URL / GITHUB_SHA
#
# 原则：Release 正文只回答「这次能用上什么、修了什么」，细节留在 CHANGELOG.md。
# Release Notes 的准确性取决于发布前把 [Unreleased] 提升为版本段（见 CONTRIBUTING.md）。

set -euo pipefail

readonly SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$ROOT"

readonly PROJECT="$ROOT/HideWindow.xcodeproj"
readonly CHANGELOG="$ROOT/CHANGELOG.md"

VERSION="${VERSION:-}"
BUILD="${BUILD:-}"
TAG="${TAG:-}"
OUTPUT="${OUTPUT:-}"
PREV_TAG="${PREV_TAG:-}"
MAX_ITEMS=8

log()  { printf '\033[1;34m==>\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m错误:\033[0m %s\n' "$*" >&2; exit 1; }

usage() {
    awk 'NR > 1 {
        if ($0 ~ /^#/) { sub(/^# ?/, ""); print; next }
        exit
    }' "${BASH_SOURCE[0]}"
    exit 0
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --version)      VERSION="${2:?--version 需要参数}"; shift 2 ;;
        --build)        BUILD="${2:?--build 需要参数}"; shift 2 ;;
        --tag)          TAG="${2:?--tag 需要参数}"; shift 2 ;;
        --output)       OUTPUT="${2:?--output 需要参数}"; shift 2 ;;
        --previous-tag) PREV_TAG="${2:?--previous-tag 需要参数}"; shift 2 ;;
        --max)          MAX_ITEMS="${2:?--max 需要参数}"; shift 2 ;;
        -h|--help)      usage ;;
        *) die "未知参数：$1（--help 查看用法）" ;;
    esac
done

[[ "$MAX_ITEMS" =~ ^[0-9]+$ ]] && [[ "$MAX_ITEMS" -gt 0 ]] \
    || die "--max 需要正整数"

# 版本默认从工程读，本地运行不必手写。
if [[ -z "$VERSION" ]]; then
    VERSION="$(sed -n 's/^[[:space:]]*MARKETING_VERSION = \(.*\);/\1/p' \
        "$PROJECT/project.pbxproj" | head -1)"
fi
[[ -n "$VERSION" ]] || die "读不到 MARKETING_VERSION，请用 --version 指定"

# Tag 默认 v<版本>；只用于文档里的链接，不创建/校验 tag。
if [[ -z "$TAG" ]]; then
    TAG="v$VERSION"
fi

HAS_GIT=0
if git rev-parse --git-dir >/dev/null 2>&1; then
    HAS_GIT=1
fi

# 上一个 tag：排除本次要发布的 tag，避免本地已打过 tag 时对比范围空掉。
if [[ -z "$PREV_TAG" && "$HAS_GIT" -eq 1 ]]; then
    if [[ -n "$TAG" ]]; then
        PREV_TAG="$(git describe --tags --abbrev=0 --exclude "$TAG" 2>/dev/null || true)"
    else
        PREV_TAG="$(git describe --tags --abbrev=0 2>/dev/null || true)"
    fi
fi

RANGE="HEAD"
if [[ -n "$PREV_TAG" ]]; then
    RANGE="$PREV_TAG..HEAD"
fi

# ---------------------------------------------------------------- CHANGELOG

# 取 CHANGELOG 的某个 `## [key]` 段（不含下一个 `## [` 标题）。
changelog_section() {
    local key="$1"
    [[ -f "$CHANGELOG" ]] || return 0
    awk -v key="[$key]" '
        /^## \[/ {
            if (inside) exit
            if (index($0, key) > 0) { inside = 1 }
            next
        }
        inside { print }
    ' "$CHANGELOG"
}

# 只留标题、分组、去重、每类最多 MAX_ITEMS 条。
condense_changelog() {
    awk -v max="$MAX_ITEMS" -v order="新增|修复|变更|移除|安全|废弃|其他" '
        function trim(s) {
            sub(/^[ \t]+/, "", s)
            sub(/[ \t]+$/, "", s)
            return s
        }
        function label(heading,   h) {
            h = heading
            sub(/^###[ \t]+/, "", h)
            h = trim(h)
            if (h ~ /^(Added|新增)/)   return "新增"
            if (h ~ /^(Fixed|修复)/)   return "修复"
            if (h ~ /变更|Changed|优化/) return "变更"
            if (h ~ /^(Removed|移除|删除)/) return "移除"
            if (h ~ /^(Security|安全)/) return "安全"
            if (h ~ /^(Deprecated|废弃)/) return "废弃"
            return "其他"
        }
        /^### / { cat = label($0); next }
        /^- / {
            line = substr($0, 3)
            title = ""
            if (match(line, /\*\*[^*]+\*\*/)) {
                title = substr(line, RSTART + 2, RLENGTH - 4)
            } else if (line ~ /^`[^`]+`[[:space:]]*：/ \
                    || line ~ /^`[^`]+`[[:space:]]*:/) {
                # 形如 `Scripts/xxx.sh`：说明 —— 路径本身没信息量，取冒号后的短说明
                title = line
                sub(/^`[^`]+`[[:space:]]*：/, "", title)
                sub(/^`[^`]+`[[:space:]]*:/, "", title)
                sub(/——.*$/, "", title)
                sub(/。.*$/, "", title)
                sub(/；.*$/, "", title)
                sub(/;.*$/, "", title)
            } else {
                # 没加粗时取冒号前的短短语
                title = line
                sub(/：.*$/, "", title)
                sub(/:.*$/, "", title)
            }
            sub(/（用户报告）[[:space:]]*$/, "", title)
            sub(/，+$/, "", title)
            sub(/,+$/, "", title)
            sub(/、+$/, "", title)
            title = trim(title)
            # 「文档 / 测试 / 构建」不是功能变更点，省略
            if (title == "" || title == "文档" || title == "测试" \
                || title == "构建" || title == "CI" || seen[title]) next
            seen[title] = 1
            if (cat == "") cat = "其他"
            if (count[cat] >= max) next
            count[cat]++
            item[cat, count[cat]] = title
            if (!(cat in printed)) {
                printed[cat] = 1
                cats[++ncats] = cat
            }
        }
        END {
            n = split(order, names, "|")
            for (i = 1; i <= n; i++) {
                c = names[i]
                if (count[c] > 0) {
                    print "### " c
                    for (j = 1; j <= count[c]; j++) print "- " item[c, j]
                    print ""
                }
            }
            # 不在固定顺序里的分组（例如 CHANGELOG 自造的标题）放最后
            for (k = 1; k <= ncats; k++) {
                c = cats[k]
                listed = 0
                for (i = 1; i <= n; i++) if (names[i] == c) listed = 1
                if (listed || count[c] == 0) continue
                print "### " c
                for (j = 1; j <= count[c]; j++) print "- " item[c, j]
                print ""
            }
        }
    '
}

# ---------------------------------------------------------------- 提交兜底

condense_commits() {
    awk -v max="$MAX_ITEMS" -v order="新增|修复|优化|其他" '
        {
            subject = $0
            sub(/\r$/, "", subject)
            if (subject == "" || subject ~ /\[skip ci\]/) next

            type = ""
            if (match(subject, /^[A-Za-z]+(\([^)]*\))?!?: /)) {
                type = substr(subject, 1, RLENGTH)
                subject = substr(subject, RLENGTH + 1)
                sub(/[(!:].*$/, "", type)
            }
            if (type == "feat")                       cat = "新增"
            else if (type == "fix")                   cat = "修复"
            else if (type == "perf" || type == "refactor") cat = "优化"
            else if (type == "docs" || type == "test" || type == "chore" \
                     || type == "build" || type == "ci" || type == "style") next
            else                                      cat = "其他"

            if (subject == "" || seen[subject]) next
            seen[subject] = 1
            if (count[cat] >= max) next
            count[cat]++
            item[cat, count[cat]] = subject
        }
        END {
            n = split(order, names, "|")
            for (i = 1; i <= n; i++) {
                c = names[i]
                if (count[c] > 0) {
                    print "### " c
                    for (j = 1; j <= count[c]; j++) print "- " item[c, j]
                    print ""
                }
            }
        }
    '
}

changelog_body="$(changelog_section Unreleased)"
if [[ -z "${changelog_body//[[:space:]]/}" ]]; then
    changelog_body="$(changelog_section "$VERSION")"
fi

items=""
source=""
if [[ -n "${changelog_body//[[:space:]]/}" ]]; then
    items="$(printf '%s\n' "$changelog_body" | condense_changelog)"
    [[ -n "$items" ]] && source="CHANGELOG.md"
fi

if [[ -z "$items" && "$HAS_GIT" -eq 1 ]]; then
    items="$(git log --no-merges --pretty=format:'%s' "$RANGE" 2>/dev/null \
        | condense_commits || true)"
    [[ -n "$items" ]] && source="提交记录（${RANGE}）"
fi

# ---------------------------------------------------------------- 拼装正文

short_sha="${GITHUB_SHA:-}"
if [[ -n "$short_sha" ]]; then
    short_sha="${short_sha:0:7}"
else
    short_sha="$(git rev-parse --short HEAD 2>/dev/null || echo unknown)"
fi

render() {
    printf '## 功能变更（简洁版）\n\n'
    if [[ -n "$items" ]]; then
        printf '%s\n\n' "$items"
    else
        printf '### 变更\n- 本次没有可列出的功能变更（仅文档 / 构建 / 测试调整）。\n\n'
    fi

    printf -- '---\n\n'
    printf -- '- 版本：`%s`' "$VERSION"
    if [[ -n "$BUILD" ]]; then
        printf '（构建 `%s`）' "$BUILD"
    fi
    printf '\n- 提交：`%s`\n' "$short_sha"

    local repo_url=""
    if [[ -n "${GITHUB_REPOSITORY:-}" ]]; then
        repo_url="${GITHUB_SERVER_URL:-https://github.com}/${GITHUB_REPOSITORY}"
        printf -- '- [完整更新日志](%s/blob/%s/CHANGELOG.md)\n' "$repo_url" "$TAG"
        if [[ -n "$PREV_TAG" ]]; then
            printf -- '- [对比 %s...%s](%s/compare/%s...%s)\n' \
                "$PREV_TAG" "$TAG" "$repo_url" "$PREV_TAG" "$TAG"
        fi
    fi

    printf '\n### 安装\n\n'
    printf '1. 下载下方 DMG，打开后把 HideWindow 拖进「应用程序」。\n'
    printf '2. 当前发布包为 ad-hoc 签名（未公证），首次打开请右键 →「打开」。\n'
    printf '3. 首次启动按提示授予「辅助功能」权限，然后重启应用。\n'
}

if [[ -n "$OUTPUT" ]]; then
    mkdir -p "$(dirname "$OUTPUT")"
    render > "$OUTPUT"
    log "已生成：${OUTPUT}（来源：${source:-无}）"
else
    render
fi