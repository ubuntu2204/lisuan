#!/usr/bin/env bash
# 至砺算：从三款游戏主程序提取官方图标，创建桌面和应用列表入口。
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$SCRIPT_DIR/.." && pwd)"
EXTRACTOR="$REPO/war3/extract-icon.py"
ICON_ROOT="${JXQY_ICON_ROOT:-$HOME/.local/share/icons}"
WORK_ICONS="$REPO/_work/jxqy-icons"
DESKTOP_DIR="$(xdg-user-dir DESKTOP 2>/dev/null || true)"
[[ -n "$DESKTOP_DIR" && "$DESKTOP_DIR" != "$HOME" ]] || DESKTOP_DIR="$HOME/Desktop"
APP_DIR="$HOME/.local/share/applications"
BACKUP_DIR="$HOME/.local/share/jianxia-qingyuan/desktop-backups"
RUN_BACKUP="$BACKUP_DIR/$(date +%Y%m%d-%H%M%S)"

games=(new sword2 moon)
names=("新剑侠情缘" "剑侠情缘2白金版" "剑侠情缘外传：月影传说")
english=("New Swordman" "Swordman II Platinum" "Swordman Legend: Moon Shadow")
mains=(
    "$SCRIPT_DIR/game/新剑侠情缘/新剑侠情缘.exe"
    "$SCRIPT_DIR/game/剑侠情缘2白金版/Sword2.exe"
    "$SCRIPT_DIR/game/剑侠情缘外传：月影传说/Sworda.exe"
)
ids=(jianxia-new jianxia-sword2 jianxia-moon)

mkdir -p "$ICON_ROOT" "$WORK_ICONS" "$APP_DIR" "$DESKTOP_DIR" "$BACKUP_DIR" "$RUN_BACKUP"
for i in "${!games[@]}"; do
    id="${ids[$i]}"
    main="${mains[$i]}"
    [[ -s "$main" ]] || { echo "错误：主程序缺失：$main" >&2; exit 1; }
    python3 "$EXTRACTOR" --exe "$main" --icons-dir "$WORK_ICONS" --name "$id" >/dev/null
    # 老游戏通常只带 32x32 图标，补齐桌面需要的其它尺寸。
    python3 - "$WORK_ICONS/256x256/apps/$id.png" "$WORK_ICONS" "$id" <<'PY'
import sys
from pathlib import Path
from PIL import Image
src, root, name = Path(sys.argv[1]), Path(sys.argv[2]), sys.argv[3]
with Image.open(src) as im:
    im = im.convert("RGBA")
    for size in (16, 24, 32, 48, 64, 96, 128, 256):
        dest = root / f"{size}x{size}" / "apps"
        dest.mkdir(parents=True, exist_ok=True)
        im.resize((size, size), Image.LANCZOS).save(dest / f"{name}.png", "PNG")
PY
    for size in 16x16 24x24 32x32 48x48 64x64 96x96 128x128 256x256; do
        src="$WORK_ICONS/$size/apps/$id.png"
        [[ -s "$src" ]] || { echo "错误：图标提取失败：$src" >&2; exit 1; }
        dest="$ICON_ROOT/hicolor/$size/apps"
        mkdir -p "$dest"
        if [[ -f "$dest/$id.png" ]]; then
            mkdir -p "$RUN_BACKUP/icons/$size/apps"
            cp -p "$dest/$id.png" "$RUN_BACKUP/icons/$size/apps/$id.png"
        fi
        cp "$src" "$dest/$id.png"
    done

    for dir in "$APP_DIR" "$DESKTOP_DIR"; do
        entry="$dir/$id.desktop"
        if [[ -f "$entry" ]]; then
            cp -p "$entry" "$RUN_BACKUP/$(basename "$dir")-$id.desktop.bak"
        fi
        cat > "$entry" <<EOF
[Desktop Entry]
Type=Application
Name=${names[$i]}
Name[en_US]=${english[$i]}
Comment=${names[$i]}（Wine 11 WoW64，32 位 lavapipe 软件渲染）
Exec="$SCRIPT_DIR/run-fixed.sh" ${games[$i]}
TryExec="$SCRIPT_DIR/run-fixed.sh"
Icon=$ICON_ROOT/hicolor/256x256/apps/$id.png
Terminal=false
Categories=Game;
Keywords=剑侠情缘;游戏;单机;
StartupNotify=false
EOF
        chmod 0755 "$entry"
        desktop-file-validate "$entry"
        gio set "$entry" metadata::trusted true
        echo "[完成] $entry"
    done
done

if command -v gtk-update-icon-cache >/dev/null 2>&1; then
    gtk-update-icon-cache -f -t "$ICON_ROOT/hicolor" 2>/dev/null || true
fi
