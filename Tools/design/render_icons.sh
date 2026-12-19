#!/bin/sh
# 由矢量源重新生成六端图标与电视横幅。
#
# 源文件：
#   Tools/design/luma-icon.svg    方形图标（1024 画布，圆角 210）
#   Tools/design/luma-banner.svg  电视横幅（1280×720）
#
# 用法：sh Tools/design/render_icons.sh
# 依赖：macOS 自带 qlmanage / sips / iconutil，无第三方工具。
set -eu

ROOT=$(cd "$(dirname "$0")/../.." && pwd)
SVG="$ROOT/Tools/design/luma-icon.svg"
BANNER="$ROOT/Tools/design/luma-banner.svg"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# 把 svg 渲染成 png：qlmanage 出图，sips 统一成 PNG
render() {
    src="$1"; size="$2"; out="$3"
    qlmanage -t -s "$size" -o "$TMP" "$src" >/dev/null 2>&1
    shot="$TMP/$(basename "$src").png"
    [ -f "$shot" ] || { echo "渲染失败：$src" >&2; exit 1; }
    sips -s format png "$shot" --out "$out" >/dev/null
}

# 先出一张 2048 母版，再按需降采样，保证小尺寸边缘干净
render "$SVG" 2048 "$TMP/master.png"
scale() { sips -z "$1" "$1" "$TMP/master.png" --out "$2" >/dev/null; }

# qlmanage 会把 SVG 的透明区域填成白底，导出的图标会多出一圈白框。
# 这里按矢量源里的圆角矩形（68,68,888×888, r=210）重建 alpha 蒙版，把框外压回透明。
round_mask() {
    python3 - "$1" <<'PY'
import sys
from PIL import Image, ImageDraw
p = sys.argv[1]
im = Image.open(p).convert("RGBA")
w, h = im.size
k = 4
m = w * 68 / 1024
r = w * 210 / 1024
mask = Image.new("L", (w * k, h * k), 0)
d = ImageDraw.Draw(mask)
d.rounded_rectangle([m * k, m * k, (w - m) * k, (h - m) * k], radius=r * k, fill=255)
im.putalpha(mask.resize((w, h), Image.LANCZOS))
im.save(p)
PY
}

echo "→ macOS 图标"
scale 1024 "$ROOT/Resources/icon_1024.png"
round_mask "$ROOT/Resources/icon_1024.png"

ICONSET="$TMP/AppIcon.iconset"
mkdir -p "$ICONSET"
for spec in 16:icon_16x16 32:icon_16x16@2x 32:icon_32x32 64:icon_32x32@2x \
            128:icon_128x128 256:icon_128x128@2x 256:icon_256x256 512:icon_256x256@2x \
            512:icon_512x512 1024:icon_512x512@2x; do
    size=${spec%%:*}
    name=${spec#*:}
    scale "$size" "$ICONSET/$name.png"
    round_mask "$ICONSET/$name.png"
done
iconutil -c icns "$ICONSET" -o "$ROOT/Resources/AppIcon.icns"

echo "→ Android 图标与横幅"
for app in mobile tv; do
    for spec in mdpi:48 hdpi:72 xhdpi:96 xxhdpi:144 xxxhdpi:192; do
        dpi=${spec%%:*}
        size=${spec#*:}
        out="$ROOT/Luma.Android/$app/src/main/res/mipmap-$dpi/ic_launcher.png"
        [ -d "$(dirname "$out")" ] || mkdir -p "$(dirname "$out")"
        scale "$size" "$out"
        # 同样的白底问题：不重建 alpha 的话，图标在电视/手机桌面上会多出一层白底板
        round_mask "$out"
    done
done

render "$BANNER" 1280 "$TMP/banner-square.png"
# 横幅源是 1280×1280（正文在 y=280…1000），这里裁回 16:9 的 1280×720
python3 - "$TMP/banner-square.png" "$TMP/banner.png" <<'PY'
import sys
from PIL import Image
im = Image.open(sys.argv[1]).convert("RGB")
im.crop((0, 280, 1280, 1000)).save(sys.argv[2])
PY
for spec in xhdpi:320x180 xxhdpi:480x270 xxxhdpi:640x360; do
    dpi=${spec%%:*}
    dims=${spec#*:}
    w=${dims%x*}
    h=${dims#*x}
    out="$ROOT/Luma.Android/tv/src/main/res/drawable-$dpi/tv_banner.png"
    [ -d "$(dirname "$out")" ] || continue
    sips -z "$h" "$w" "$TMP/banner.png" --out "$out" >/dev/null
done

echo "→ 官网图标"
[ -d "$ROOT/website/assets" ] && {
    render "$SVG" 1024 "$TMP/web.png"
    sips -z 512 512 "$TMP/web.png" --out "$ROOT/website/assets/luma-icon-512.png" >/dev/null
    sips -z 180 180 "$TMP/web.png" --out "$ROOT/website/assets/luma-icon-180.png" >/dev/null
    round_mask "$ROOT/website/assets/luma-icon-512.png"
    round_mask "$ROOT/website/assets/luma-icon-180.png"
}

echo "→ iOS 图标（满版无透明，系统自己上圆角）"
IOS_ICON="$ROOT/Sources/LumaMobile/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png"
if [ -d "$(dirname "$IOS_ICON")" ]; then
    render "$ROOT/Tools/design/luma-icon-square.svg" 1024 "$IOS_ICON"
    # iOS 图标不允许带 alpha 通道：压平到纸色底上（源图本身满版，压平不改变画面）
    python3 - "$IOS_ICON" <<'PY' 2>/dev/null || true
import sys
from PIL import Image
p = sys.argv[1]
im = Image.open(p).convert("RGBA")
bg = Image.new("RGB", im.size, (246, 243, 236))
bg.paste(im, mask=im.split()[3])
bg.save(p, "PNG")
PY
fi

echo "完成：Resources/icon_1024.png · Resources/AppIcon.icns · Android TV mipmap / tv_banner · website/assets · iOS AppIcon"