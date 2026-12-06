#!/usr/bin/env bash
# 从 Tools/IconGen/main.py 重新生成 hide-window 的全部图标产物。
#
#   ./Scripts/generate-icon.sh                # 用精修方案 final 生成
#   ./Scripts/generate-icon.sh --concept a    # 换成其它概念（a/b/c）出图
#
# 产物（全部由脚本覆盖写，可反复执行、结果确定性一致）：
#   Resources/AppIcon.png                               1024x1024 主图（透明背景）
#   Resources/Assets.xcassets/AppIcon.appiconset/       10 张 macOS 尺寸 + Contents.json
#   Resources/Assets.xcassets/Contents.json
#   Resources/AppIcon.icns                              iconutil 打包的 10 尺寸 icns
#   Resources/icon-preview.png                          自评 / 深浅桌面 / 16px 放大预览
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

CONCEPT="final"
while [[ $# -gt 0 ]]; do
    case "$1" in
        --concept) CONCEPT="${2:?--concept 需要 a/b/c/final}"; shift 2 ;;
        -h|--help) sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "未知参数：$1（-h 查看用法）" >&2; exit 1 ;;
    esac
done
case "$CONCEPT" in
    a|b|c|final) ;;
    *) echo "--concept 只能是 a / b / c / final" >&2; exit 1 ;;
esac

OUTDIR="Resources"
WORK=".tmp/icongen"
ICONSET="$WORK/AppIcon.iconset"

# Pillow 12 的固定解释器；找不到就退回 PATH 里的 python3
PY="${ICON_PYTHON:-/Users/kevin/.dsh/dsh-runtimes/dsh-primary-runtime/dependencies/python/bin/python3}"
if [[ ! -x "$PY" ]]; then
    PY="$(command -v python3 || true)"
fi
[[ -n "$PY" && -x "$PY" ]] || { echo "找不到可用的 python3（可用 ICON_PYTHON 指定）" >&2; exit 1; }
command -v iconutil >/dev/null || { echo "找不到 iconutil（需要 macOS 命令行工具）" >&2; exit 1; }

echo "▸ 解释器：$PY"
"$PY" - <<'PYCHECK'
import sys
try:
    import PIL, numpy  # noqa: F401
except Exception as exc:  # pragma: no cover
    sys.exit(f"缺少依赖：{exc}")
from PIL import __version__ as v
print(f"  Pillow {v}，numpy 就绪")
PYCHECK

echo "▸ 绘制（方案 ${CONCEPT}）"
"$PY" Tools/IconGen/main.py --mode all --concept "$CONCEPT" --outdir "$OUTDIR"

echo "▸ 打包 icns"
rm -rf "$ICONSET"
mkdir -p "$ICONSET"
for f in icon_16x16.png icon_16x16@2x.png icon_32x32.png icon_32x32@2x.png \
         icon_128x128.png icon_128x128@2x.png icon_256x256.png icon_256x256@2x.png \
         icon_512x512.png icon_512x512@2x.png; do
    src="$OUTDIR/Assets.xcassets/AppIcon.appiconset/$f"
    [[ -f "$src" ]] || { echo "缺少 $src" >&2; exit 1; }
    cp "$src" "$ICONSET/$f"
done
# iconutil 要求 .iconset 目录里只有 icon_*.png（不能有 Contents.json），所以先做中转目录。
iconutil -c icns "$ICONSET" -o "$OUTDIR/AppIcon.icns"

echo "▸ 校验"
"$PY" - <<PYVERIFY
from pathlib import Path
from PIL import Image

out = Path("$OUTDIR")
main = Image.open(out / "AppIcon.png")
assert main.size == (1024, 1024), main.size
assert main.mode == "RGBA", main.mode
assert main.getpixel((1, 1))[3] == 0, "主体以外必须透明"
bbox = main.getchannel("A").getbbox()
assert bbox == (97, 97, 927, 927), bbox

expect = [16, 32, 32, 64, 128, 256, 256, 512, 512, 1024]
names = ["icon_16x16.png", "icon_16x16@2x.png", "icon_32x32.png", "icon_32x32@2x.png",
         "icon_128x128.png", "icon_128x128@2x.png", "icon_256x256.png",
         "icon_256x256@2x.png", "icon_512x512.png", "icon_512x512@2x.png"]
iset = out / "Assets.xcassets/AppIcon.appiconset"
for name, size in zip(names, expect):
    im = Image.open(iset / name)
    assert im.size == (size, size), (name, im.size)
    assert im.mode == "RGBA", (name, im.mode)

icns = out / "AppIcon.icns"
assert icns.is_file() and icns.stat().st_size > 10_000, icns.stat().st_size
preview = out / "icon-preview.png"
assert preview.is_file() and preview.stat().st_size > 10_000
print(f"  主图 1024 主体 bbox={bbox}，10 个尺寸齐全，icns {icns.stat().st_size} 字节，"
      f"预览 {preview.stat().st_size} 字节")
PYVERIFY

echo "✅ 完成：$OUTDIR/AppIcon.png · $OUTDIR/AppIcon.icns · $OUTDIR/Assets.xcassets/AppIcon.appiconset · $OUTDIR/icon-preview.png"