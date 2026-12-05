#!/usr/bin/env bash
# 《反恐精英》1.6（官方 ELF32 客户端）经 VirGL virpipe 到 7G100 的启动器
#
# hl_linux(ELF32) -> libGLX_mesa(32) -> swrast/drisw(32) -> virpipe(32)
#   -> vtest socket -> virgl_test_server(64, --use-egl-surfaceless) -> gf EGL/GL -> 7G100
#
# 与 run-cs16-gf.sh（zink -> Venus -> gf Vulkan）互斥：两者不能同时占用 GPU 桥。
# 只对游戏进程树设置 drisw/virpipe 变量；不修改 Steam、系统 Mesa 或游戏文件。
# 崩溃后直接退出，不重启、不守护、不重试。

set -euo pipefail

GAME_DIR="${CS16_VIRPIPE_GAME_DIR:-$HOME/.local/share/Steam/steamapps/common/Half-Life}"
RUNTIME_ROOT="${CS16_VIRPIPE_RUNTIME_ROOT:-$HOME/.local/share/Steam/steamapps/common/SteamLinuxRuntime/steam-runtime}"
RUNTIME_I386_LIBS="$RUNTIME_ROOT/usr/lib/i386-linux-gnu:$RUNTIME_ROOT/lib/i386-linux-gnu"
HOST_I386_LIB="${CS16_VIRPIPE_HOST_I386_LIB:-/usr/lib/i386-linux-gnu}"
HOST_I386_DRI="${CS16_VIRPIPE_LIBGL_DRIVERS_PATH:-$HOST_I386_LIB/dri}"
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SHIM_SRC="${CS16_VIRPIPE_SHIM_SRC:-$REPO_ROOT/left4dead2/setlocale-shim.c}"
SHIM_SO="${CS16_VIRPIPE_SHIM_SO:-${XDG_DATA_HOME:-$HOME/.local/share}/cs1.6/setlocale-shim.so}"
L4D2_SHIM_SO="${CS16_VIRPIPE_L4D2_SHIM_SO:-${XDG_DATA_HOME:-$HOME/.local/share}/l4d2-venus/setlocale-shim.so}"
BRIDGE_HOME="${CS16_VIRPIPE_HOME:-${XDG_DATA_HOME:-$HOME/.local/share}/l4d2-venus}"
SERVER="$BRIDGE_HOME/build/vtest/virgl_test_server"
WORKER="$BRIDGE_HOME/build/server/virgl_render_server"
SOCKET="${CS16_VIRPIPE_SOCKET:-${XDG_RUNTIME_DIR:-/tmp}/cs16-virpipe.sock}"
LOG="${CS16_VIRPIPE_LOG:-${XDG_STATE_HOME:-$HOME/.local/state}/cs16-virpipe/server.log}"
SERVER_PID=""
GAME_PID=""
CLEANED=0

say() { printf '[cs16-virpipe] %s\n' "$*"; }
die() { printf '[cs16-virpipe] ERROR: %s\n' "$*" >&2; exit 1; }

usage() {
    cat <<'EOF'
Usage:
  run-cs16-virpipe.sh --check        检查 ELF32 virpipe、VirGL 桥和 gf EGL 组件
  run-cs16-virpipe.sh [游戏参数...]  宿主直跑原版 CS 1.6（virpipe -> gf GL），阻塞到退出

常用：
  run-cs16-virpipe.sh +map de_dust2
  CS16_VIRPIPE_W=1920 CS16_VIRPIPE_H=1080 run-cs16-virpipe.sh +map de_dust2
  CS16_VIRPIPE_FULLSCREEN=1 run-cs16-virpipe.sh +map de_dust2

可选环境变量：
  CS16_VIRPIPE_SOCKET / CS16_VIRPIPE_GAME_DIR / CS16_VIRPIPE_HOME
  CS16_VIRPIPE_W / CS16_VIRPIPE_H / CS16_VIRPIPE_FULLSCREEN
  CS16_VIRPIPE_SHIM_SO / CS16_VIRPIPE_NO_SETLOCALE_SHIM

注意：不可与 l4d2-venus.service（Venus 桥）或 run-cs16-gf.sh 同时运行。
本脚本不自动重启崩溃的游戏；退出码原样返回。
EOF
}

check_files() {
    local failed=0
    for file in "$GAME_DIR/hl.sh" "$SERVER" "$WORKER" \
                "$HOST_I386_DRI/swrast_dri.so" \
                "$RUNTIME_ROOT/usr/lib/i386-linux-gnu" "$RUNTIME_ROOT/lib/i386-linux-gnu"; do
        if [ -e "$file" ]; then
            say "ok: $file"
        else
            printf '[cs16-virpipe] MISSING: %s\n' "$file" >&2
            failed=1
        fi
    done
    local libgallium virpipe_hits
    libgallium="$(ls "$HOST_I386_LIB"/libgallium-*.so 2>/dev/null | head -1)"
    virpipe_hits="$(strings "$libgallium" 2>/dev/null | grep -c '^virpipe$' || true)"
    if [ "${virpipe_hits:-0}" -gt 0 ]; then
        say "ok: virpipe in $libgallium"
    else
        say "MISSING: ELF32 Gallium virpipe entry"
        failed=1
    fi
    local help
    help="$(timeout 5 "$SERVER" --help 2>&1 || true)"
    case "$help" in
        *--use-egl-surfaceless*) say "ok: server supports --use-egl-surfaceless" ;;
        *) say "MISSING: virgl_test_server 缺少 EGL surfaceless 后端"; failed=1 ;;
    esac
    return "$failed"
}

ensure_shim() {
    if [ "${CS16_VIRPIPE_NO_SETLOCALE_SHIM:-0}" = 1 ]; then
        SHIM_SO=""
        return 0
    fi
    if [ ! -f "$SHIM_SO" ]; then
        if [ -f "$L4D2_SHIM_SO" ]; then
            SHIM_SO="$L4D2_SHIM_SO"
            say "复用 L4D2 的 setlocale shim：$SHIM_SO"
        elif [ -f "$SHIM_SRC" ]; then
            mkdir -p "$(dirname "$SHIM_SO")"
            say "构建 32 位 setlocale shim -> $SHIM_SO"
            gcc -m32 -fPIC -O2 -fno-stack-protector -fno-builtin -c "$SHIM_SRC" -o "$SHIM_SO.o" \
                && ld -m elf_i386 -shared -z noexecstack -o "$SHIM_SO" "$SHIM_SO.o" \
                && rm -f "$SHIM_SO.o" \
                || die "setlocale shim 构建失败"
        else
            die "找不到 setlocale shim（可设 CS16_VIRPIPE_NO_SETLOCALE_SHIM=1 跳过）"
        fi
    fi
}

socket_listening() {
    ss -xl 2>/dev/null | grep -q "LISTEN.*$1"
}

start_server() {
    check_files >/dev/null || die "前置条件不完整（先跑 --check）"
    if socket_listening "$SOCKET"; then
        say "复用已在监听的 virpipe socket：$SOCKET"
        return 0
    fi
    if socket_listening "${XDG_RUNTIME_DIR:-/tmp}/l4d2-venus.sock"; then
        die "检测到 Venus 桥在监听；virpipe 与 Venus 不能并行，先显式停止该服务"
    fi
    mkdir -p "$(dirname "$LOG")"
    rm -f "$SOCKET"
    say "启动 VirGL GL 服务端（EGL surfaceless，socket $SOCKET）"
    env -u LIBGL_ALWAYS_SOFTWARE -u GALLIUM_DRIVER -u MESA_LOADER_DRIVER_OVERRIDE \
        RENDER_SERVER_EXEC_PATH="$WORKER" \
        "$SERVER" --use-egl-surfaceless --socket-path "$SOCKET" >"$LOG" 2>&1 &
    SERVER_PID=$!
    for _ in $(seq 1 100); do
        [ -S "$SOCKET" ] && return 0
        if ! kill -0 "$SERVER_PID" 2>/dev/null; then
            cat "$LOG" >&2
            die "VirGL 服务端未创建 socket 就退出（见 $LOG）"
        fi
        sleep 0.05
    done
    die "等待 $SOCKET 超时"
}

cleanup() {
    [ "$CLEANED" = 1 ] && return 0
    CLEANED=1
    if [ -n "$GAME_PID" ]; then
        kill -TERM "$GAME_PID" 2>/dev/null || true
        wait "$GAME_PID" 2>/dev/null || true
    fi
    # hl.sh 会 fork 出 hl_linux；本脚本启动时已拒绝并发游戏，这里只清理本次进程。
    local stale
    stale="$(pgrep -x hl_linux || true)"
    if [ -n "$stale" ]; then
        kill -TERM $stale 2>/dev/null || true
        sleep 1
        stale="$(pgrep -x hl_linux || true)"
        [ -n "$stale" ] && kill -KILL $stale 2>/dev/null || true
    fi
    if [ -n "$SERVER_PID" ]; then
        kill -TERM "$SERVER_PID" 2>/dev/null || true
        wait "$SERVER_PID" 2>/dev/null || true
        rm -f "$SOCKET"
    fi
}

mode="${1:---game}"
case "$mode" in
    --check)
        check_files
        ;;
    --help|-h)
        usage
        ;;
    *)
        pgrep -x hl_linux >/dev/null && die "已有 hl_linux 在运行，先显式处理后再启动"
        export DISPLAY="${DISPLAY:-:0}"
        trap 'cleanup; exit 143' INT TERM
        trap cleanup EXIT
        start_server
        ensure_shim
        local_preload=()
        [ -n "$SHIM_SO" ] && local_preload=(LD_PRELOAD="$SHIM_SO")
        window_args=(-window -w "${CS16_VIRPIPE_W:-1280}" -h "${CS16_VIRPIPE_H:-720}")
        [ "${CS16_VIRPIPE_FULLSCREEN:-0}" = 1 ] && window_args=(-fullscreen)
        [ "$mode" = "--game" ] && shift || true
        say "宿主直跑原版 CS 1.6（ELF32 virpipe -> gf GL）"
        (
            cd "$GAME_DIR"
            exec env \
                -u VK_ICD_FILENAMES -u VN_DEBUG -u MESA_LOADER_DRIVER_OVERRIDE \
                -u LIBGL_ALWAYS_SOFTWARE \
                LD_LIBRARY_PATH="$GAME_DIR:$HOST_I386_LIB:$RUNTIME_I386_LIBS" \
                LIBGL_DRIVERS_PATH="$HOST_I386_DRI" \
                "${local_preload[@]}" \
                __GLX_VENDOR_LIBRARY_NAME=mesa \
                LIBGL_ALWAYS_SOFTWARE=1 \
                GALLIUM_DRIVER=virpipe \
                VTEST_SOCKET_NAME="$SOCKET" \
                ./hl.sh -steam -game cstrike "${window_args[@]}" "$@"
        ) &
        GAME_PID=$!
        set +e
        wait "$GAME_PID"
        rc=$?
        set -e
        GAME_PID=""
        exit "$rc"
        ;;
esac
