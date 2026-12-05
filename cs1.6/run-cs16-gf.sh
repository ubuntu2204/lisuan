#!/usr/bin/env bash
#
# 《反恐精英》(Counter-Strike 1.6, AppID 10) 显卡渲染启动器
#
# 链路：hl_linux(32 位 OpenGL) -> libGLX_mesa(32) -> zink_dri.so(32)
#       -> libvulkan_virtio.so(32, Venus) -> socket
#       -> virgl_test_server(64 位, --venus) -> gf Vulkan(64) -> 7G100
#
# 必须宿主直跑（不进 pressure-vessel 容器）：容器内 32 位 Mesa 拿不到厂商栈，
# 且 Steam 客户端启动器注入的 LIBGL_ALWAYS_SOFTWARE=1 会把游戏压成 llvmpipe。
# 本脚本只对游戏进程树注入变量，不改 Steam 客户端、不改全局 shell、不改游戏文件。
#
# 状态（2026-12-05）：链路已验证能走到 gf（窗口建立、CPU 3~5%、无 llvmpipe 线程、
# Venus socket ESTAB），但真实渲染开始后 **Venus 客户端 fence/ring 等待超时会 SIGABRT**
# （`MESA-VIRTIO: stuck in fence wait` → `aborting on expired ring alive status`，可稳定复现），
# 属厂商侧硬编码限制。当前硬件可玩路径已转为 ./run-cs16-virpipe.sh
# （ELF32 virpipe -> VirGL GL -> gf EGL），详见 cs1.6/README.md。
#
# 服务端策略（踩坑见 cs1.6/README.md「四、踩坑」）：
#   - 优先复用常驻 l4d2-venus.service 的 socket；同时存在两个 Venus 服务端时
#     只有一个能拿到 GPU worker，另一个的客户端会初始化失败。
#   - 自建服务端绝不能加 --no-loop-or-fork（服务完一个客户端就退出）。
#   - 与 L4D2 互斥：同一时间只能有一个 Venus 客户端。

set -euo pipefail

GAME_DIR="${CS16_GAME_DIR:-$HOME/.local/share/Steam/steamapps/common/Half-Life}"
# 宿主直跑缺 Steam 运行时提供的 32 位库（SDL2/udev 配对等），缺了会让 VGUI2 拿到空函数指针
# （CBaseUI::Start @ BaseUI_Interface.cpp:309 → eip=0）。这里让运行时 32 位库兜底，
# 同时把宿主 i386 目录排在前面，保证 GL 仍用宿主 Mesa（zink_dri.so）。
RUNTIME_ROOT="${CS16_RUNTIME_ROOT:-$HOME/.local/share/Steam/steamapps/common/SteamLinuxRuntime/steam-runtime}"
RUNTIME_I386_LIBS="$RUNTIME_ROOT/usr/lib/i386-linux-gnu:$RUNTIME_ROOT/lib/i386-linux-gnu"
HOST_I386_LIB="${CS16_HOST_I386_LIB:-/usr/lib/i386-linux-gnu}"
HOST_I386_DRI="${CS16_LIBGL_DRIVERS_PATH:-$HOST_I386_LIB/dri}"
# 宿主直跑会弹「Setlocale("en_US.UTF-8") failed」模态 Warning 并阻塞游戏：
# linux32/steamclient.so 会 setenv(LC_ALL,"C")，引擎随后查询发现不是 en_US.UTF-8 就弹框。
# 复用 left4dead2/setlocale-shim.c 的 32 位拦截器（只改 steamclient.so 的 LC_ALL=C/POSIX）。
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SHIM_SRC="${CS16_SHIM_SRC:-$REPO_ROOT/left4dead2/setlocale-shim.c}"
SHIM_SO="${CS16_SHIM_SO:-${XDG_DATA_HOME:-$HOME/.local/share}/cs1.6/setlocale-shim.so}"
L4D2_SHIM_SO="${CS16_L4D2_SHIM_SO:-${XDG_DATA_HOME:-$HOME/.local/share}/l4d2-venus/setlocale-shim.so}"
# Venus 桥由 left4dead2/vtest-forward/build-venus-bridge.sh 构建，这里直接复用其产物
BRIDGE_HOME="${CS16_VENUS_HOME:-${XDG_DATA_HOME:-$HOME/.local/share}/l4d2-venus}"
SERVER="$BRIDGE_HOME/build/vtest/virgl_test_server"
WORKER="$BRIDGE_HOME/build/server/virgl_render_server"
GF_ICD="${CS16_GF_ICD:-/usr/share/vulkan/icd.d/gf_icd.x86_64.json}"
VIRTIO_ICD="${CS16_VIRTIO_ICD:-/usr/share/vulkan/icd.d/virtio_icd.json}"
SOCKET="${CS16_VENUS_SOCKET:-${XDG_RUNTIME_DIR:-/tmp}/cs16-venus.sock}"
LOG="${XDG_STATE_HOME:-$HOME/.local/state}/cs16-venus/server.log"
SERVER_PID=""
GAME_PID=""

say() { printf '[cs16-gf] %s\n' "$*"; }
die() { printf '[cs16-gf] ERROR: %s\n' "$*" >&2; exit 1; }

usage() {
    cat <<'EOF'
Usage:
  run-cs16-gf.sh --check         检查 Venus 桥、32 位 Venus/zink、gf ICD 是否齐备
  run-cs16-gf.sh [CS 1.6 参数...]  宿主直跑 CS 1.6（显卡渲染），阻塞到游戏退出

可选环境变量：
  CS16_GAME_DIR / CS16_VENUS_HOME / CS16_VENUS_SOCKET / CS16_RESIDENT_SOCKET
  CS16_GF_ICD / CS16_VIRTIO_ICD / CS16_RENDER_NODE
  CS16_VN_DEBUG（默认 vtest，诊断时可设 vtest,no_abort）
  CS16_VN_PERF（默认空，诊断时单次只设一个 VN_PERF 选项）

说明：优先复用常驻 l4d2-venus.service 的 socket；与 L4D2 互斥（同一时间只能有一个 Venus 客户端）。
CS16_VN_DEBUG / CS16_VN_PERF 只作用于本次游戏进程，不改变生产默认配方。
EOF
}

ensure_shim() {
    [ "${CS16_NO_SETLOCALE_SHIM:-0}" = "1" ] && { SHIM_SO=""; return 0; }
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
                || die "setlocale shim 构建失败（可设 CS16_NO_SETLOCALE_SHIM=1 跳过）"
        else
            say "警告：找不到 setlocale shim，游戏可能弹 locale Warning 并被阻塞"
            SHIM_SO=""
        fi
    fi
    return 0
}

check_files() {
    local failed=0
    for file in "$GAME_DIR/hl.sh" "$SERVER" "$WORKER" "$GF_ICD" "$VIRTIO_ICD" \
                /usr/lib/i386-linux-gnu/libvulkan_virtio.so \
                /usr/lib/i386-linux-gnu/dri/zink_dri.so \
                "$RUNTIME_ROOT/usr/lib/i386-linux-gnu" "$RUNTIME_ROOT/lib/i386-linux-gnu"; do
        if [ -e "$file" ]; then
            say "ok: $file"
        else
            printf '[cs16-gf] MISSING: %s\n' "$file" >&2
            failed=1
        fi
    done
    if [ ! -x "$SERVER" ]; then
        say "先构建 Venus 桥：$(dirname "$0")/../left4dead2/vtest-forward/build-venus-bridge.sh"
    fi
    return "$failed"
}

cleanup() {
    if [ -n "$GAME_PID" ] && kill -0 "$GAME_PID" 2>/dev/null; then
        kill -TERM -- "-$GAME_PID" 2>/dev/null || true
        wait "$GAME_PID" 2>/dev/null || true
    fi
    if [ -n "$SERVER_PID" ]; then
        kill "$SERVER_PID" 2>/dev/null || true
        wait "$SERVER_PID" 2>/dev/null || true
        rm -f "$SOCKET"
    fi
    return 0
}

socket_listening() {
    ss -xl 2>/dev/null | grep -q "LISTEN.*$1"
}

start_server() {
    check_files >/dev/null || die "Venus 桥前置条件不完整（先跑 --check）"

    # 1) 优先复用常驻 Venus 服务端（l4d2-venus.service）
    local resident="${CS16_RESIDENT_SOCKET:-${XDG_RUNTIME_DIR:-/tmp}/l4d2-venus.sock}"
    if [ "$SOCKET" != "$resident" ] && socket_listening "$resident"; then
        say "复用常驻 Venus 服务端：$resident"
        SOCKET="$resident"
        return 0
    fi
    # 2) 本脚本之前自建的服务端仍在监听也直接复用
    if socket_listening "$SOCKET"; then
        say "复用已在监听的 Venus 服务端：$SOCKET"
        return 0
    fi

    mkdir -p "$(dirname "$LOG")"
    rm -f "$SOCKET"

    local node="${CS16_RENDER_NODE:-/dev/dri/renderD128}"
    [ -c "$node" ] || node="$(ls /dev/dri/renderD* 2>/dev/null | head -1)"
    [ -c "$node" ] || die "找不到 /dev/dri/renderD*"

    say "启动 64 位 Venus 服务端（gf ICD，rendernode $node，socket $SOCKET）"
    # 不要加 --no-loop-or-fork：必须常驻 accept 循环，否则服务完一个客户端就退出
    env \
        RENDER_SERVER_EXEC_PATH="$WORKER" \
        VK_ICD_FILENAMES="$GF_ICD" \
        "$SERVER" \
            --no-virgl \
            --venus \
            --rendernode "$node" \
            --socket-path "$SOCKET" >"$LOG" 2>&1 &
    SERVER_PID=$!

    for _ in $(seq 1 100); do
        [ -S "$SOCKET" ] && return 0
        if ! kill -0 "$SERVER_PID" 2>/dev/null; then
            cat "$LOG" >&2
            die "Venus 服务端未创建 socket 就退出了"
        fi
        sleep 0.05
    done
    die "等待 $SOCKET 超时"
}

run_game() {
    local rc
    local -a preload_env=()
    local -a perf_env=()
    [ -n "${CS16_VN_PERF:-}" ] && perf_env=(VN_PERF="$CS16_VN_PERF")
    start_server
    ensure_shim
    [ -n "$SHIM_SO" ] && preload_env=(LD_PRELOAD="$SHIM_SO")
    say "宿主直跑 CS 1.6（32 位 GL -> zink -> Venus -> 64 位 gf）"
    (
        cd "$GAME_DIR"
        # 与 left4dead2/vtest-forward/run-l4d2-venus.sh 的可用配方保持一致：
        # 只设 VK_ICD_FILENAMES，并带 VN_DEBUG=vtest（不带时 vtest 握手在本机不稳定）。
        # LD_LIBRARY_PATH：游戏目录 -> 宿主 i386 -> Steam 运行时 i386（兜底 SDL2/udev 等）。
        exec setsid env \
            -u LIBGL_ALWAYS_SOFTWARE \
            LD_LIBRARY_PATH="$GAME_DIR:$HOST_I386_LIB:$RUNTIME_I386_LIBS" \
            LIBGL_DRIVERS_PATH="$HOST_I386_DRI" \
            "${preload_env[@]}" \
            "${perf_env[@]}" \
            __GLX_VENDOR_LIBRARY_NAME=mesa \
            MESA_LOADER_DRIVER_OVERRIDE=zink \
            VK_ICD_FILENAMES="$VIRTIO_ICD" \
            VTEST_SOCKET_NAME="$SOCKET" \
            VN_DEBUG="${CS16_VN_DEBUG:-vtest}" \
            ./hl.sh -steam -game cstrike "$@"
    ) &
    GAME_PID=$!

    set +e
    wait "$GAME_PID"
    rc=$?
    set -e
    GAME_PID=""
    return "$rc"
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
        [ "$mode" = "--game" ] && shift || true
        export DISPLAY="${DISPLAY:-:0}"
        trap cleanup EXIT INT TERM
        run_game "$@"
        ;;
esac
