#!/usr/bin/env bash
# 至砺算：解压三款剑侠情缘游戏并初始化独立 Wine 11 前缀。
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SOURCE_DIR="${JXQY_SOURCE_DIR:-$HOME/development}"
PROTON="${JXQY_PROTON:-$HOME/.local/share/Steam/steamapps/common/Proton 11.0}"
PREFIX="${JXQY_PREFIX:-$HOME/.deepinwine/Jianxia-Qingyuan-wine11}"
SOURCE_DIR="${SOURCE_DIR/#\~/$HOME}"
PROTON="${PROTON/#\~/$HOME}"
PREFIX="${PREFIX/#\~/$HOME}"
WINE="$PROTON/files/bin/wine"
GAME_DIR="$SCRIPT_DIR/game"

die() { echo "错误：$*" >&2; exit 1; }
[[ -x "$WINE" ]] || die "找不到 Proton 11 Wine：$WINE"

UNRAR="$(command -v unrar || command -v unrar-nonfree || true)"
if [[ -z "$UNRAR" ]]; then
    local_tool="$SCRIPT_DIR/../_work/rar-tools/unrar-root/usr/bin/unrar-nonfree"
    [[ -x "$local_tool" ]] && UNRAR="$local_tool"
fi
[[ -n "$UNRAR" ]] || die "缺少 unrar；请安装 unrar 或把工具放在 _work/rar-tools"

archives=(
    "$SOURCE_DIR/3DMGAME-xjxqy.CHS.Green.rar"
    "$SOURCE_DIR/3DMGAME_moon2.CHS.Green.rar"
    "$SOURCE_DIR/3DMGAME_moondlc.CHS.Green.rar"
)
mkdir -p "$GAME_DIR"
for archive in "${archives[@]}"; do
    [[ -r "$archive" ]] || die "安装包不存在或不可读：$archive"
    "$UNRAR" t "$archive" >/dev/null || die "压缩包校验失败：$archive"
    "$UNRAR" x -o+ "$archive" "$GAME_DIR/" >/dev/null || die "解压失败：$archive"
    echo "[完成] $(basename "$archive")"
done

for main in \
    "$GAME_DIR/新剑侠情缘/新剑侠情缘.exe" \
    "$GAME_DIR/剑侠情缘2白金版/Sword2.exe" \
    "$GAME_DIR/剑侠情缘外传：月影传说/Sworda.exe"; do
    [[ -s "$main" && "$(head -c2 "$main")" == "MZ" ]] || die "主程序校验失败：$main"
done

mkdir -p "$PREFIX"
if [[ ! -f "$PREFIX/system.reg" ]]; then
    echo "[初始化] Wine 11 WoW64 前缀：$PREFIX"
    libs="$PROTON/files/lib/x86_64-linux-gnu:$PROTON/files/lib/i386-linux-gnu"
    env WINEPREFIX="$PREFIX" WINEARCH=win64 WINEDEBUG=-all PROTON_USE_WOW64=1 \
        LD_LIBRARY_PATH="$libs" WINEDLLOVERRIDES='mscoree=,mshtml=,winemenubuilder=' \
        "$WINE" wineboot -u
fi
[[ -f "$PREFIX/system.reg" ]] || die "Wine 前缀初始化失败：$PREFIX"

# Wine 11 的 wined3d 依赖这些 vkd3d DLL；仅设置 WINEDLLPATH 不会自动部署。
for dll in "$PROTON"/files/lib/vkd3d/i386-windows/*.dll; do
    cp --update=none "$dll" "$PREFIX/drive_c/windows/syswow64/"
done
for dll in "$PROTON"/files/lib/vkd3d/x86_64-windows/*.dll; do
    cp --update=none "$dll" "$PREFIX/drive_c/windows/system32/"
done

echo "[完成] 启动：$SCRIPT_DIR/run.sh {new|sword2|moon}"
echo "[完成] 桌面图标：$SCRIPT_DIR/install-desktop.sh"
