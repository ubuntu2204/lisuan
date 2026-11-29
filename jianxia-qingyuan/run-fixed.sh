#!/usr/bin/env bash
# 至砺算：剑侠情缘系列启动器（含退出收尾）。
# Wine 11 WoW64 + 32 位 lavapipe；不自动重启、不做存活拉起。
# 除窗口关闭外，也识别主菜单“离开游戏”后的黑屏退出，避免 Wine 进程残留。
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROTON="${JXQY_PROTON:-$HOME/.local/share/Steam/steamapps/common/Proton 11.0}"
PREFIX="${JXQY_PREFIX:-$HOME/.deepinwine/Jianxia-Qingyuan-wine11}"
PROTON="${PROTON/#\~/$HOME}"
PREFIX="${PREFIX/#\~/$HOME}"
WINE="$PROTON/files/bin/wine"
ICD="${JXQY_VK_ICD:-/usr/share/vulkan/icd.d/lvp_icd.json}"

die() { echo "错误：$*" >&2; exit 1; }
select_game() {
    case "$1" in
        new|new-sword|xinjianxia)
            GAME_DIR="$SCRIPT_DIR/game/新剑侠情缘"; MAIN="$GAME_DIR/新剑侠情缘.exe"; TITLE="新剑侠情缘" ;;
        sword2|jxqy2)
            GAME_DIR="$SCRIPT_DIR/game/剑侠情缘2白金版"; MAIN="$GAME_DIR/Sword2.exe"; TITLE="剑侠情缘2白金版" ;;
        moon|yueying)
            GAME_DIR="$SCRIPT_DIR/game/剑侠情缘外传：月影传说"; MAIN="$GAME_DIR/Sworda.exe"; TITLE="剑侠情缘外传：月影传说" ;;
        *) die "未知游戏：$1（可选 new / sword2 / moon）" ;;
    esac
}
case "${1:-}" in
    --help|-h) echo "用法：$0 {new|sword2|moon} [游戏参数...]"; exit 0 ;;
    --status)
        rc=0
        [[ -x "$WINE" ]] && echo "[OK] Wine：$WINE" || { echo "[--] Wine 缺失"; rc=1; }
        [[ -f "$ICD" ]] && echo "[OK] Vulkan ICD：$ICD" || { echo "[--] ICD 缺失"; rc=1; }
        [[ -f "$PREFIX/system.reg" ]] && echo "[OK] 前缀：$PREFIX" || { echo "[--] 前缀缺失"; rc=1; }
        for game in new sword2 moon; do
            select_game "$game"
            [[ -s "$MAIN" ]] && echo "[OK] $TITLE" || { echo "[--] $TITLE 缺失"; rc=1; }
        done
        exit "$rc" ;;
esac
[[ $# -ge 1 ]] || die "缺少游戏名"
select_game "$1"; shift
[[ -x "$WINE" ]] || die "Wine 缺失"
[[ -f "$PREFIX/system.reg" ]] || die "请先运行 install.sh"
[[ -s "$MAIN" ]] || die "主程序缺失：$MAIN"
libs="$PROTON/files/lib/x86_64-linux-gnu:$PROTON/files/lib/i386-linux-gnu"
[[ -n "${LD_LIBRARY_PATH:-}" ]] && libs="$libs:$LD_LIBRARY_PATH"
cd "$GAME_DIR"
exec env \
    WINEPREFIX="$PREFIX" PROTON_USE_WOW64=1 \
    VK_ICD_FILENAMES="$ICD" VK_DRIVER_FILES="$ICD" \
    LD_LIBRARY_PATH="$libs" \
    WINEDLLPATH="$PROTON/files/lib/vkd3d:$PROTON/files/lib/wine" \
    WINEDLLOVERRIDES='mscoree=,mshtml=,winemenubuilder=' \
    LIBGL_ALWAYS_SOFTWARE=1 __GLX_VENDOR_LIBRARY_NAME=mesa \
    WINEDEBUG="${JXQY_WINEDEBUG:--all}" \
    python3 "$SCRIPT_DIR/exit-guard.py" --match Sword --grace "${JXQY_EXIT_GRACE:-2}" \
        --black-exit-grace "${JXQY_BLACK_EXIT_GRACE:-2}" -- \
        "$WINE" "$MAIN" "$@"
