# CS 1.6（AppID 10）7G100 硬件渲染排查 CHANGELOG

> 记录格式：按时间顺序，每条给出**命令/环境**、**原始输出**、**结论**。
> 结论性摘要见 [README.md](./README.md)。所有时间均为 2026-12-05（Asia/Shanghai）。

---

## 00:00 起点：Steam 启动 = 软件渲染

启动方式：`steam -applaunch 10`（scout-on-soldier 容器）。

证据（`hl_linux` 进程）：

```
/usr/lib/i386-linux-gnu/libgallium-25.2.8-0ubuntu0.24.04.5.so
/usr/lib/i386-linux-gnu/libLLVM.so.20.1
shadercache/10/mesa_shader_cache_sf/.../llvmpipe/index
CPU ≈ 600%，54 线程
```

- 无任何 gf 库（无 `gf_dri.so` / `libglapi_gf.so` / `libGLX_gf.so`）。
- 根因：游戏继承 Steam 客户端启动器的 CEF 规避环境
  `LIBGL_ALWAYS_SOFTWARE=1` + `__GLX_VENDOR_LIBRARY_NAME=mesa`；
  容器内 32 位 Mesa 拿不到厂商栈 ⇒ llvmpipe。

厂商栈只有 x86_64（`/usr/lib/i386-linux-gnu/` 下无 `libGLX_gf` / `libEGL_gf` /
`gf_dri.so` / `libvulkan_gf.so`）⇒ **32 位 OpenGL 无直连硬件路径**。

---

## 链路设计与组件核对

```
hl_linux(32 位 OpenGL)
  -> libGLX_mesa.so.0(32) -> zink_dri.so(32, 软链到 libdril_dri.so)
  -> libvulkan_virtio.so(32, Venus)
  -> vtest socket
  -> virgl_test_server(64 位, --no-virgl --venus, VK_ICD_FILENAMES=gf_icd.x86_64.json)
  -> libvulkan_gf.so(64) -> LISUAN 7G100
```

组件核对结果：

| 组件 | 路径 | 状态 |
| --- | --- | --- |
| 32 位 Venus ICD | `/usr/lib/i386-linux-gnu/libvulkan_virtio.so` | ok |
| ICD json | `/usr/share/vulkan/icd.d/virtio_icd.json`（`library_path: "libvulkan_virtio.so"`，soname 形式，32/64 位通吃） | ok |
| 32 位 zink | `/usr/lib/i386-linux-gnu/dri/zink_dri.so` → `libdril_dri.so` | ok |
| Venus 服务端 | `~/.local/share/l4d2-venus/build/vtest/virgl_test_server` + `build/server/virgl_render_server` | ok |
| 常驻服务 | `l4d2-venus.service`，socket `/run/user/1000/l4d2-venus.sock` | active |

---

## 链路两端单独验证

### 64 位 zink + gf ICD（基线）

```
env -u LIBGL_ALWAYS_SOFTWARE __GLX_VENDOR_LIBRARY_NAME=mesa \
    MESA_LOADER_DRIVER_OVERRIDE=zink \
    VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/gf_icd.x86_64.json glxinfo -B
```

```
Device: zink Vulkan 1.3(LISUAN 7G100 Series Graphics (MESA_RADV))
Accelerated: yes
OpenGL core profile version string: 3.0 (Core Profile) Mesa 25.2.8
OpenGL compatibility profile version string: 3.0 (Core Profile) Mesa 25.2.8
```

### 64 位 zink + Venus

```
env -u LIBGL_ALWAYS_SOFTWARE __GLX_VENDOR_LIBRARY_NAME=mesa \
    MESA_LOADER_DRIVER_OVERRIDE=zink \
    VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/virtio_icd.json \
    VTEST_SOCKET_NAME=/run/user/1000/l4d2-venus.sock glxinfo -B
```

```
Device: zink Vulkan 1.3(Virtio-GPU Venus (LISUAN 7G100 Series Graphics) (MESA_VENUS))
Accelerated: yes
```

### 32 位 vkcube + Venus

```
VTEST_SOCKET_NAME=/run/user/1000/l4d2-venus.sock VN_DEBUG=vtest \
VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/virtio_icd.json \
~/.local/share/Steam/steamapps/common/SteamLinuxRuntime/steam-runtime/i386/usr/bin/vkcube
```

```
Selected GPU 0: Virtio-GPU Venus (LISUAN 7G100 Series Graphics), type: DiscreteGpu
```

---

## 踩坑 1：自建 Venus 服务端不能带 `--no-loop-or-fork`

自建服务端（`/tmp/cs16-test.sock`）用了 `--no-loop-or-fork`（照抄
`left4dead2/vtest-forward/run-l4d2-venus.sh`），结果服务完一个客户端就退出，
socket 变残留文件。`l4d2-venus.service` 的注释已明确禁止该参数：

```
# 必须常驻 accept 循环（不加 --no-loop-or-fork，否则服务完一个客户端就退出）
```

**修法**：脚本改为优先复用常驻服务端；自建时只带
`--no-virgl --venus --rendernode <node> --socket-path <sock>`。

## 踩坑 2：两个 Venus 服务端互相抢 GPU worker

自建服务端存活期间，常驻服务端的客户端全部初始化失败：

```
vkcube: cube.c:3444: demo_init_vk: Assertion `!err' failed.
```

```
MESA: error: ZINK: vkEnumeratePhysicalDevices failed (VK_ERROR_INITIALIZATION_FAILED)
glx: failed to create drisw screen
failed to load driver: zink
Failed to create SDL Window
```

服务端日志（journal）此时**没有** `client context created`，即客户端根本没连上。
另外观察到 defunct worker：

```
43518 [virgl-1-gpu_ren] <defunct>
```

**修法**：只保留一个服务端（复用 `l4d2-venus.service`）。

## 踩坑 3：`VN_DEBUG=vtest` 必须带

同一 socket、同一命令，唯一差别是 `VN_DEBUG=vtest`：

| 条件 | 结果 |
| --- | --- |
| 带 `VN_DEBUG=vtest` | 每次成功（`Selected GPU 0: Virtio-GPU Venus (LISUAN 7G100 ...)`） |
| 不带 | 每次失败（`demo_init_vk: Assertion '!err' failed` / zink `vkEnumeratePhysicalDevices failed`） |

`left4dead2/vtest-forward/run-l4d2-venus.sh` 的可用配方本来就带它，脚本已对齐。
同时去掉 `VK_DRIVER_FILES`，只留 `VK_ICD_FILENAMES`（与 L4D2 配方一致）。

## 踩坑 4：对 vtest socket 做裸 `connect()` 会把服务端搞坏

排障时用 `python3` 直接 `connect('/run/user/1000/l4d2-venus.sock')` 探活，
服务端随后进入异常状态（后续客户端全部失败），只能 `systemctl --user restart` 恢复。
**探活只看 `ss -xl | grep venus` 是否 LISTEN。**

## 踩坑 5：`pkill -f` / `pgrep -f` 自杀

命令行里同时出现脚本路径或 socket 路径时，`pgrep -f "run-cs16-gf[.]sh"` /
`pgrep -f "cs16-virgl[.]sock"` 会匹配到自己这条 shell，`kill -9` 直接把当前命令杀掉
（表现为命令"失败"、后续步骤没执行）。**清理与启动必须分两条命令。**

## 踩坑 6：journal `--since` 过滤误判

曾用 `journalctl --user -u l4d2-venus.service --since "12:19"` 判断"服务端没有连接"，
实际是时间窗错位。**直接 `-n 6 --no-pager` 看尾部。**

## 附带事件：Steam 客户端在 12:07 退出

```
connection_log.txt: 12:07:14 Logged Off ... user initiated logoff
console-linux.txt: 同期无 crash / double free 记录
```

- Steam 进程全部消失，两个宿主直跑的 `hl_linux` 随之结束。
- 12:07 前后我在做 Venus 诊断（裸 `connect()`、kill 包装脚本与游戏进程），
  `l4d2-venus.service` 也在 12:07 换成新 PID。**时间相关，但因果无法证明**；
  记录为"正常登出退出，非崩溃转储"。
- 恢复方式：按仓库约定带
  `GBM_BACKEND=dri LIBGL_ALWAYS_SOFTWARE=1 __GLX_VENDOR_LIBRARY_NAME=mesa steam -cef-disable-gpu`
  重新启动并登录（未做自动重启/看门狗）。

---

## 崩溃 1：VGUI2 空函数指针（已修）

宿主直跑（无论 zink 还是 llvmpipe）都在打印 `GL_SIZES` 之后 SIGSEGV。

gdb 抓取：

```
cd ~/.local/share/Steam/steamapps/common/Half-Life
DISPLAY=:0 env -u LIBGL_ALWAYS_SOFTWARE LD_LIBRARY_PATH="$PWD" \
  __GLX_VENDOR_LIBRARY_NAME=mesa MESA_LOADER_DRIVER_OVERRIDE=zink \
  VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/virtio_icd.json \
  VTEST_SOCKET_NAME=/run/user/1000/l4d2-venus.sock VN_DEBUG=vtest \
  gdb -batch -ex 'set pagination off' -ex run -ex 'bt 20' -ex 'x/4i $pc' \
      -ex 'info registers eip esp' --args ./hl_linux -steam -game cstrike
```

```
#0  0x00000000 in ?? ()
#1  CBaseUI::Start (...) at ../engine/vgui2/BaseUI_Interface.cpp:309
#2  VGuiWrap2_Startup () at ../engine/vgui_intwrap2.cpp:95
#3  VGui_Startup () at ../engine/vgui_int.cpp:22
#4  Host_Init (...) at ../engine/host.c:1922
eip = 0x0
```

**结论**：不是 GL 驱动问题（llvmpipe 下同样崩），是 VGUI2 拿到空函数指针。

`LD_DEBUG=libs` 观察到的缺失符号（来自 pid 44302 子进程，主进程 44301 无）：

```
./hl_linux: error: symbol lookup error: undefined symbol: cgGLEnableProgramProfiles (fatal)
./hl_linux: error: symbol lookup error: undefined symbol: glxewInit (fatal)
./hl_linux: error: symbol lookup error: undefined symbol: _Z7ssgInitv (fatal)
/lib/i386-linux-gnu/libSDL2-2.0.so.0: error: symbol lookup error: undefined symbol: _udev_device_get_action (fatal)
/lib/i386-linux-gnu/libSDL2-2.0.so.0: error: symbol lookup error: undefined symbol: udev_device_get_action (fatal)
```

（宿主 32 位 `libudev.so.1` 确实导出 `udev_device_get_action`，`nm -D` 计数为 1；
说明问题在库配对/加载顺序，而不是符号本身。）

**修法（有效）**：宿主直跑时把 Steam 运行时 32 位库目录追加进 `LD_LIBRARY_PATH`，
宿主 i386 目录排在前面以保证 GL 仍用宿主 Mesa：

```bash
RT=~/.local/share/Steam/steamapps/common/SteamLinuxRuntime/steam-runtime
LD_LIBRARY_PATH="$GAME_DIR:/usr/lib/i386-linux-gnu:$RT/usr/lib/i386-linux-gnu:$RT/lib/i386-linux-gnu"
LIBGL_DRIVERS_PATH=/usr/lib/i386-linux-gnu/dri
```

> 未逐个二分定位具体是哪个库生效；整体追加运行时 i386 目录后不再崩。

修完后确认**真走 gf**：

```
窗口：Counter-Strike 1920x1080
着色器缓存：shadercache/10/mesa_shader_cache_sf/.../zink/index
线程：hl_linux:gl0 / gdrv0 / zcfq0 / zcq0 / zfq0 / WSI swapchain q / WSI swapchain e
      （无 llvmpipe 光栅线程）
32 位库：libvulkan_virtio.so、libvulkan.so.1.3.275、libgallium-25.2.8、libLLVM.so.20.1
Venus：ss -x 显示 /run/user/1000/l4d2-venus.sock ESTAB
CPU：3.1% ~ 4.5%（软件渲染对照 600%）
```

---

## 崩溃 2：locale 模态框（已修）

截图（`capture-wayland-screen.py`，本机 `xwd`/`x11grab`/PIL 全黑，不可用）内容：

```
Setlocale("en_US.UTF-8") failed. Using "C".
You may have limited glyph support.
Please install "en_US.UTF-8" locale.
[OK]
```

游戏被模态框阻塞（背景全黑）。根因与 L4D2 相同：
`linux32/steamclient.so` 会 `setenv(LC_ALL, "C")`，引擎随后查询发现不是 `en_US.UTF-8` 就弹框。

**修法**：复用 `left4dead2/setlocale-shim.c` 的 32 位拦截器（只改 steamclient.so 的
`LC_ALL=C/POSIX` → `en_US.UTF-8`，`dlsym` 回退保证不递归），通过 `LD_PRELOAD` 注入：

```bash
gcc -m32 -fPIC -O2 -fno-stack-protector -fno-builtin -c setlocale-shim.c -o setlocale-shim.o
ld -m elf_i386 -shared -z noexecstack -o setlocale-shim.so setlocale-shim.o
# 现成产物：~/.local/share/l4d2-venus/setlocale-shim.so
# 调试日志：L4D2_SETLOCALE_LOG=/tmp/setlocale.log
```

副作用：32 位 `.so` 被 64 位进程（bash/上传器）预加载时会打印
`wrong ELF class: ELFCLASS32`（`ignored`，不影响）。

---

## 崩溃 3（当前阻塞点）：Venus 客户端 fence/ring 等待超时 → SIGABRT

注入 shim 后模态框消失，游戏继续往前走，随后在渲染开始后 abort。

gdb（对 inferior 单独设 `LD_PRELOAD`，避免污染 64 位 gdb 自身）：

```
gdb -batch -ex 'set pagination off' \
  -ex 'set environment LD_PRELOAD /home/ubuntu/.local/share/l4d2-venus/setlocale-shim.so' \
  -ex run -ex 'bt 15' -ex 'x/4i $pc' --args ./hl_linux -steam -game cstrike
```

stderr 原始输出：

```
MESA-VIRTIO: debug: stuck in fence wait with iter at 1024
MESA-VIRTIO: debug: stuck in ring seqno wait with iter at 4096
MESA-VIRTIO: debug: aborting on expired ring alive status at iter 4096
→ SIGABRT in libvulkan_virtio.so（线程 hl_linux:zcq0）
```

回溯（线程 `hl_linux:zcq0`）：

```
#0  ... in libvulkan_virtio.so
SIGABRT
```

**可稳定复现**：第二次用同一配方（`run-cs16-gf.sh`，宿主 gf 着色器缓存已 21M）仍在
`GL_SIZES` 之后约 6 秒 abort，并生成新的 breakpad dump：

```
/tmp/dumps/crash_20261205122658_2.dmp
/tmp/dumps/crash_20261205121552_2.dmp
```

服务端侧无 worker 报错，journal 只有成对的连接/断开：

```
vtest_client_dispatch_commands: client context created.
client: VTEST_CLIENT_DISCONNECTED
```

**结论**：Venus 客户端的 fence / ring 等待迭代上限是硬编码的（本机无对应环境变量，
`strings` 只找到 `VTEST_SOCKET_NAME`），服务端（gf）在限定迭代内没回完命令就 abort。
这与 `left4dead2/README.md`「至砺算」第 3 条（Mesa Venus 客户端硬编码 8 秒 fence 超时）
是同一类厂商侧限制，**当前无法在客户端绕过**。

---

## 备选路线：virgl GL 直通（客户端不可用）

服务端 GL 模式可用（`virgl_test_server --help` 有 `--use-glx` / `--use-egl-surfaceless` /
`--use-gles` / `--multi-clients` / `--no-virgl` / `--venus`）：

```bash
BR=~/.local/share/l4d2-venus/build
DISPLAY=:0 env RENDER_SERVER_EXEC_PATH=$BR/server/virgl_render_server \
  $BR/vtest/virgl_test_server --use-glx --socket-path /run/user/1000/cs16-virgl.sock
```

客户端侧（32 位 `libgallium-25.2.8` 里**确实有** `VTEST_SOCKET_NAME`，
但 32 位 `virtio_gpu_dri.so` 自身无 vtest/socket 字符串）：

```bash
env -u LIBGL_ALWAYS_SOFTWARE \
  LD_LIBRARY_PATH="$PWD:/usr/lib/i386-linux-gnu:$RT/usr/lib/i386-linux-gnu:$RT/lib/i386-linux-gnu" \
  LIBGL_DRIVERS_PATH=/usr/lib/i386-linux-gnu/dri \
  LD_PRELOAD=$HOME/.local/share/l4d2-venus/setlocale-shim.so \
  __GLX_VENDOR_LIBRARY_NAME=mesa \
  MESA_LOADER_DRIVER_OVERRIDE=virtio_gpu \
  VTEST_SOCKET_NAME=/run/user/1000/cs16-virgl.sock \
  ./hl_linux -steam -game cstrike
```

原始输出：

```
glx: failed to create dri3 screen
failed to load driver: virtio_gpu
MESA: error: ZINK: failed to choose pdev
glx: failed to create drisw screen
GL_SIZES: r:8 g:8 b:8 a:0 depth:24
```

**结论**：GLX 加载器无法为 `virtio_gpu` 建 dri3 screen（宿主没有 virtio-gpu DRM 设备），
回落后游戏以 drisw 软件渲染运行；服务端日志为空（无客户端连接）。该路线在宿主上不通。

---

## 收尾与环境恢复

- 试验进程（`hl_linux`、GL 模式 virgl 服务端）全部清理，`/tmp` 测试 socket 已删。
- `l4d2-venus.service` 已重启为 active（socket 恢复 LISTEN）。
- 仓库只新增 `cs1.6/README.md`、`cs1.6/CHANGELOG.md`、`cs1.6/run-cs16-gf.sh`；
  未改 Steam 客户端文件、全局 shell、游戏目录。
- 结论：**CS 1.6 当前可玩路径 = Steam 启动的软件渲染**；
  硬件渲染等厂商放宽 Venus 客户端 fence/ring 超时后，直接用 `run-cs16-gf.sh` 复测。
- 按项目规则，CS 1.6 有原生 Linux 版本，**不考虑 Wine/Proton 方案**。

---

## 复现用完整配方（当前最优，会在渲染开始后 abort）

```bash
RT=~/.local/share/Steam/steamapps/common/SteamLinuxRuntime/steam-runtime
GAME=~/.local/share/Steam/steamapps/common/Half-Life
cd "$GAME"
DISPLAY=:0 env -u LIBGL_ALWAYS_SOFTWARE \
  LD_LIBRARY_PATH="$GAME:/usr/lib/i386-linux-gnu:$RT/usr/lib/i386-linux-gnu:$RT/lib/i386-linux-gnu" \
  LIBGL_DRIVERS_PATH=/usr/lib/i386-linux-gnu/dri \
  LD_PRELOAD=$HOME/.local/share/l4d2-venus/setlocale-shim.so \
  __GLX_VENDOR_LIBRARY_NAME=mesa \
  MESA_LOADER_DRIVER_OVERRIDE=zink \
  VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/virtio_icd.json \
  VTEST_SOCKET_NAME=/run/user/1000/l4d2-venus.sock \
  VN_DEBUG=vtest \
  ./hl_linux -steam -game cstrike
```

或直接 `./cs1.6/run-cs16-gf.sh`（等价，并自动复用/拉起 Venus 服务端）。

---

## 2026-12-05 16:58–17:20：按 `native-routes-plan.md` 逐条实验

所有诊断日志/截图/私有工具在仓库外 `~/.local/state/cs16-routes/`；没有改动 Steam 客户端、
系统 Mesa、全局 shell 或游戏目录。驱动基线仍为 262.2.0.56（技能脚本复核通过）。

### A1 基线（原配方，未改动）

- 命令：`run-case.sh a1-baseline 60 vtest '' hot`（内部复用
  `l4d2-venus.service`，外部 60s 上限；每次仅启动一次，无重启/守护）。
- 原始输出（runner_rc=134）：
  ```
  GL_SIZES:  r:8 g:8 b:8 a:0 depth:24
  MESA-VIRTIO: debug: stuck in fence wait with iter at 1024
  MESA-VIRTIO: debug: stuck in ring seqno wait with iter at 4096
  MESA-VIRTIO: debug: aborting on expired ring alive status at iter 4096
  ```
- gdb 从父进程启动同一配方并在 `abort` 断点取栈：线程 `hl_linux:zcq0` 的 `#3 abort`
  → `#4..#7 libvulkan_virtio.so`；`zcfq0`/`gl0` 停在 gallium 条件变量，
  `gdrv0` 在 syscall；其余为 CEF/Pulse/SDL 等常规等待线程。
- 证据文件：`a1-baseline/game.log`、`a1-baseline/gdb-abort.txt`。
- 结论：旧记录可稳定复现；之前外部 `gdb -p` 取栈失败是 ptrace 策略/breakpad 已附加，
  改用 gdb 作为父进程可正常取证。

### A1 `no_abort` 对照与冷缓存

- 命令：`run-case.sh a1-noabort 90 'vtest,no_abort' '' hot`、
  `run-case.sh a1-cold 60 'vtest,no_abort' '' cold`（冷缓存目录独立，不删除现有缓存）。
- 原始输出（两者 runner_rc 均为 124=外部限时）：
  ```
  stuck in fence wait with iter at 1024 / 2048 / 3072 / 4096
  stuck in ring seqno wait with iter at 4096 / 8192 / 12288 / 16384
  ```
  之后日志不再增长；窗口仍在、CPU ≈ 5%，但没有进入地图。
- 结论：`no_abort` 只去掉 SIGABRT，未让等待完成；冷/热缓存表现一致。
  不能把“进程还活着”当作修复。Wayland ScreenCast 与单窗口 xwd 当时均未取得可用画面，
  不以黑色抓图判定渲染状态。

### A2 单因素 `VN_PERF`

- 命令（各一次，外部 45s 上限，均带 `vtest,no_abort`）：
  `run-case.sh a2-no_multi_ring ... no_multi_ring hot`、
  `run-case.sh a2-no_fence_feedback ... no_fence_feedback hot`、
  `run-case.sh a2-no_async_queue_submit ... no_async_queue_submit hot`。
- 结果：三者 runner_rc 全为 124，ring/fence 迭代仍停在
  `fence 4096 / ring 16384`（`no_fence_feedback` 与 `no_async_queue_submit`
  只有 ring 警告），都没有命令进度；无一次进入地图。
- 结论：路线 A 在首轮预算内没有前进证据，按计划转 B；不把故障单独归咎于厂商，
  也不启用永久 `no_abort`。

### B：virpipe → VirGL GL → gf（通过）

- 服务端 GLX 先试失败：`virgl_test_server --use-glx` 启动后报
  `GLX is not supported on this platform`；源码
  `vrend/vrend_winsys.c:91` 说明该私有构建编译时未开 `HAVE_EPOXY_GLX_H`，
  不是 X Display 或 gf GLX 本身的问题（宿主 `glxinfo -B` 仍为 LISUAN 7G100）。
- 单独改 EGL 后端（不同时改其他因素）：
  ```
  RENDER_SERVER_EXEC_PATH=<bridge>/server/virgl_render_server \
  <bridge>/vtest/virgl_test_server --use-egl-surfaceless \
      --socket-path /run/user/1000/cs16-virgl.sock
  ```
  服务端日志出现 `MESA-LOADER: dlopen(.../dri/gf_dri.so)`；
  活动 worker 的 `/proc/<pid>/maps` 含 `gf_dri.so`、`libEGL_gf.so.0.0.0`，
  环境 `LIBGL_ALWAYS_SOFTWARE=0`，无 `swrast_dri.so`/llvmpipe DRI 映射。
- ELF32 GLX 三角形探针（`~/.local/state/cs16-routes/probe/glx_probe.c`，私有构建）：
  ```
  GL_RENDERER=virgl (LISUAN 7G100 Series Graphics)
  CENTER_PIXEL=255,51,26,255 GL_ERROR=0x0
  ```
  同一探针默认配方为 `llvmpipe (LLVM 20.1.2, 256 bits)`，可区分后端。
- 游戏启动配方（只作用于游戏进程树）：保留 Steam 运行时 i386 库路径以避开 VGUI2 空指针；
  `LIBGL_ALWAYS_SOFTWARE=1` 只选 drisw 入口；`GALLIUM_DRIVER=virpipe`；
  `VTEST_SOCKET_NAME` 指向独立 GL 桥；不设 `MESA_LOADER_DRIVER_OVERRIDE`、
  `VK_ICD_FILENAMES`、`VN_DEBUG`。
- 结果：官方 `hl_linux` 进入主菜单和 `de_dust2`，截图见
  `b-menu/shot.png`、`b-map/shot-map.png`、`b-1080p/shot-1080p.png`；
  发送 `w` 与鼠标点击后画面明显变化，说明输入与实时渲染有效。
  1280×720、1920×1080 窗口与 `-fullscreen`（1920×1080 at 0,0）均能出图；
  冷缓存独立目录可正常渲染。控制台 `cl_showfps 1` 显示菜单 ≈80 fps、地图 ≈59 fps，
  游戏进程 CPU ≈55%（客户端上传/转发开销），服务端 worker 承担 gf GL 渲染。
- 结论：路线 B 通过“ELF32 小场景 → 菜单 → 地图 → 输入”四级测试；
  已固化启动器 `run-cs16-virpipe.sh`。
- 统一验收：独立启动 7 次以上（菜单、地图、独立冷缓存、1080p、全屏、worker 取证、
  交付脚本冒烟），无一次崩溃/自动拉起；`b-30min` 于 17:17:39 启动，
  17:47:42 按外部 1800s 上限结束（runner_rc=124，非崩溃），日志 157 行稳定，
  无 SIGABRT/SIGSEGV，进程退出后无残留。地图内 `cl_showfps 1` ≈59 fps。
- 交付脚本：第一次 `final-script-smoke` 发现外部超时后 `hl.sh` fork 的 `hl_linux` 残留；
  已修 `cleanup()`（启动时拒绝并发游戏，退出时按 PID 精确清理本次进程树），
  `final-script-smoke2` 复测 rc=124（外部 90s 上限），无游戏/自建服务端残留。
- 环境恢复：私有测试 VirGL 服务端已停止，socket 已删除；实验前显式暂停的
  `l4d2-venus.service` 已手工恢复 active（非自动重启策略）。

### C / D 处理

- C：未经用户明确接受“非官方替代引擎”，未执行；`games/CSMoE-master` 的历史报告
  只作为“64 位 gf GL 链路可用”的旁证，不冒充官方 CS 1.6。
- D：厂商材料要点已并入 README「至砺算」：需要 i386 GL/GLX 栈（最好含 Vulkan），
  32 位用户态与 64 位 KMD 的 ioctl/compat 支持、安装路径与 GLVND 分发方式；
  最小复现为官方 ELF32 `hl_linux` + zink/Venus + gf Vulkan 的 fence/ring 超时日志。
