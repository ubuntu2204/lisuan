#!/usr/bin/env bash
# 至砺算：安装剑侠情缘原生运行时的桌面/应用列表入口。
# 只做一次性直接启动，不做存活检测、自动重启或守护式拉起。
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NATIVE="$SCRIPT_DIR/JXQY-all-in-one"
ID="jxqy-all-in-one-native"
LAUNCHER="$NATIVE/run(put this out of bin).sh"
ICON="$NATIVE/bin/linux/share/icons/hicolor/256x256/apps/jxqy-all-in-one.png"
RESOURCE_ID="${JXQY_RESOURCE_ID:-JXQY2}"
LAUNCH_ARGS="--resource-id $RESOURCE_ID --skip-startup-video"
APP_DIR="$HOME/.local/share/applications"
DESKTOP_DIR="$(xdg-user-dir DESKTOP 2>/dev/null || true)"
[[ -n "$DESKTOP_DIR" && "$DESKTOP_DIR" != "$HOME" ]] || DESKTOP_DIR="$HOME/Desktop"
BACKUP_DIR="$HOME/.local/share/jianxia-qingyuan/desktop-backups"

die() { echo "错误：$*" >&2; exit 1; }

case "${1:-}" in
    --help|-h)
        echo "用法：$0 [--status|--uninstall]"
        exit 0 ;;
    --status)
        rc=0
        [[ -x "$LAUNCHER" ]] && echo "[OK] 启动器：$LAUNCHER" || { echo "[--] 启动器缺失或不可执行：$LAUNCHER"; rc=1; }
        [[ -s "$ICON" ]] && echo "[OK] 图标：$ICON" || { echo "[--] 图标缺失：$ICON"; rc=1; }
        for dir in "$APP_DIR" "$DESKTOP_DIR"; do
            entry="$dir/$ID.desktop"
            if [[ -f "$entry" ]]; then
                echo "[OK] 入口：$entry"
            else
                echo "[--] 入口缺失：$entry"
                rc=1
            fi
        done
        exit "$rc" ;;
    --uninstall)
        for dir in "$APP_DIR" "$DESKTOP_DIR"; do
            entry="$dir/$ID.desktop"
            if [[ -f "$entry" ]]; then
                rm -f "$entry"
                echo "[移除] $entry"
            fi
        done
        exit 0 ;;
    "")
        ;;
    *)
        die "未知参数：$1（可用 --status / --uninstall）" ;;
esac

[[ -x "$LAUNCHER" ]] || die "启动器缺失或不可执行：$LAUNCHER"
[[ -s "$ICON" ]] || die "图标缺失：$ICON"

RUN_BACKUP="$BACKUP_DIR/$(date +%Y%m%d-%H%M%S)"
mkdir -p "$APP_DIR" "$DESKTOP_DIR" "$BACKUP_DIR"
for dir in "$APP_DIR" "$DESKTOP_DIR"; do
    entry="$dir/$ID.desktop"
    if [[ -f "$entry" ]]; then
        mkdir -p "$RUN_BACKUP/$(basename "$dir")"
        cp -p "$entry" "$RUN_BACKUP/$(basename "$dir")/$ID.desktop.bak"
    fi
    cat > "$entry" <<EOF
[Desktop Entry]
Type=Application
Name=剑侠情缘 All-in-One
Name[en_US]=JXQY All-in-One
Comment=原生 Linux 运行时（本机编译，直接进入剑侠情缘二）
Exec="$LAUNCHER" $LAUNCH_ARGS
TryExec=$LAUNCHER
Path=$NATIVE
Icon=$ICON
Terminal=false
Categories=Game;
Keywords=剑侠情缘;游戏;原生;
StartupNotify=false
StartupWMClass=jxqy-all-in-one
EOF
    chmod 0755 "$entry"
    desktop-file-validate "$entry"
    gio set "$entry" metadata::trusted true
    echo "[完成] $entry"
done
