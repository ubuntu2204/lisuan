# 《反恐精英》(Counter-Strike 1.6, AppID 10) 7G100 渲染说明

> 状态（2026-12-05）：**官方原版 CS 1.6 已由本机 7G100 渲染进入 `de_dust2`**。
> 可玩路径：[`./run-cs16-virpipe.sh`](./run-cs16-virpipe.sh)
> （ELF32 drisw/virpipe → VirGL GL 服务端 → gf EGL/GL → 7G100）；菜单、地图、输入、
> 1280×720/1920×1080/全屏均已实测出图。30 分钟连续运行与三次独立启动的验收结果见下。
> 旧路线 [`./run-cs16-gf.sh`](./run-cs16-gf.sh)（zink → Venus → gf Vulkan）仍会
> `stuck in fence/ring wait` → SIGABRT，已按计划判定不通，保留作诊断对照。
> 依赖：`left4dead2/vtest-forward/build-venus-bridge.sh` 构建出的 VirGL 桥
> （`virgl_test_server` 需带 `--use-egl-surfaceless`；该构建不支持 `--use-glx`）。
>
> **不改** Steam 客户端文件、**不改** 全局 shell、**不改** 系统 Mesa、**不改** 游戏目录；
> 变量只作用于目标游戏/服务端进程树，崩溃后直接退出。

## 至砺算：官方实现什么可以让本方案退役

1. **发布完整 i386 用户态 GL/GLX 栈（最好同时提供 i386 Vulkan）**：包括 `libGLX_gf`、
   `gf_dri.so`、依赖库及 GLVND 分发路径；并确认 32 位用户态与 64 位 KMD 的
   ioctl/compat 支持。这样可直接 `hl_linux → gf`，不再需要 virpipe/Venus 跨进程转发。
2. **放宽或可配置 Mesa Venus 客户端的 fence/ring 存活检测等待**：旧 zink → Venus 路线
   在渲染开始时 `stuck in fence/ring wait` → SIGABRT；`no_abort` 只去掉 abort、
   等待本身不会完成（见 CHANGELOG）。该问题仍阻塞 L4D2 风格 Venus 链，但不阻塞当前
   CS 可玩路径。
3. **提高 VirGL/vtest 服务端的 worker 与连接复用能力**：当前同一时间只有一个 worker
   能稳定拿到 GPU；两个服务端或客户端并发时初始化失败（见「四、踩坑」2）。
4. **保证 gf EGL/GL 在 virglrenderer 这类无窗口 surfaceless 上下文中的长期稳定性**：
   本机 virglrenderer 私有构建未编译 GLX 后端（`GLX is not supported on this platform`），
   当前靠 `--use-egl-surfaceless` 走 gf EGL；无需 virtio-gpu DRM 设备。

## 一、现状与根因（已实测）

Steam 内启动（`steam -applaunch 10`，scout-on-soldier 容器）：

- 游戏继承 Steam 客户端启动器的 CEF 规避环境 `LIBGL_ALWAYS_SOFTWARE=1` +
  `__GLX_VENDOR_LIBRARY_NAME=mesa`；容器内 32 位 Mesa 拿不到厂商栈 ⇒ 落 **llvmpipe**。
- 证据（`hl_linux` 进程）：maps 里有 `/usr/lib/i386-linux-gnu/libgallium-25.2.8-*.so`、
  `libLLVM.so.20.1`，着色器缓存目录 `shadercache/10/mesa_shader_cache_sf/.../llvmpipe/index`；
  **无任何 gf 库**；CPU ≈ 600%、54 线程。
- 厂商栈只有 x86_64：`/usr/lib/i386-linux-gnu/` 下没有 `libGLX_gf` / `libEGL_gf` /
  `gf_dri.so` / `libvulkan_gf.so` ⇒ 32 位 OpenGL 无直连硬件路径
  （边界结论见 `.qoder/skills/lisuan-gpu-workflow/references/boundaries.md` §32 位）。

## 二、两条硬件渲染链路

路线 B（当前可玩）：

```
hl_linux(ELF32 OpenGL)
  -> libGLX_mesa.so.0(32) -> swrast/drisw(32) -> GALLIUM_DRIVER=virpipe(32)
  -> VTEST_SOCKET_NAME 指向的 vtest socket
  -> virgl_test_server(64 位, --use-egl-surfaceless) -> gf EGL/GL(64) -> 7G100
```

路线 A（诊断用，不通）：

```
hl_linux(32 位 OpenGL)
  -> libGLX_mesa.so.0(32) -> zink_dri.so(32, 软链到 libdril_dri.so)
  -> libvulkan_virtio.so(32, Venus, /usr/share/vulkan/icd.d/virtio_icd.json)
  -> VTEST_SOCKET_NAME 指向的 vtest socket
  -> virgl_test_server(64 位, --no-virgl --venus, VK_ICD_FILENAMES=gf_icd.x86_64.json)
  -> libvulkan_gf.so(64) -> 7G100
```

要点：

- **必须宿主直跑**：不进 pressure-vessel 容器（容器内 32 位 Mesa 无厂商栈，且 `/sys/bus/pci` 被隐藏）。
- B 路线中 `LIBGL_ALWAYS_SOFTWARE=1` 仅用于选择 drisw 入口，**不是 llvmpipe**；
  真实后端由 `GALLIUM_DRIVER=virpipe` 决定，需以 ELF32 探针/服务端 gf 映射确认。
- 当前 virglrenderer 构建不支持 `--use-glx`（源码编译开关缺失），只能用 `--use-egl-surfaceless`。
- A 路线与 B 路线、L4D2 Venus 桥**互斥**：同一时间只能有一个转发桥/一个 GPU worker。
- 启动器不会复用 `l4d2-venus.service` 的 Venus socket 给 virpipe（协议不同）。

## 三、已验证事实（2026-12-05）

| 验证项 | 结果 |
| --- | --- |
| 64 位 `glxinfo` + zink + **gf ICD** | `zink Vulkan 1.3(LISUAN 7G100 Series Graphics (MESA_RADV))`，Accelerated yes，GL 3.0 Compat |
| 64 位 `glxinfo` + zink + **Venus** | `zink Vulkan 1.3(Virtio-GPU Venus (LISUAN 7G100 Series Graphics) (MESA_VENUS))`，Accelerated yes，GL 3.0 Compat |
| 32 位 `vkcube` + Venus（服务端独占） | `Selected GPU 0: Virtio-GPU Venus (LISUAN 7G100 Series Graphics), type: DiscreteGpu` |
| 32 位 `vkcube` + Venus（同时存在第二个自建服务端） | `demo_init_vk: Assertion '!err' failed`（客户端初始化失败） |
| 32 位 `hl_linux` 宿主直跑（**缺运行时 32 位库**） | **VGUI2 空函数指针**：`CBaseUI::Start @ BaseUI_Interface.cpp:309` → `eip=0` SIGSEGV（与 GL 驱动无关，llvmpipe 下同样崩） |
| 同上 + `LD_LIBRARY_PATH` 追加 Steam 运行时 i386 目录 | **不再崩**：窗口 `Counter-Strike` 1920×1080 建立，着色器缓存 `.../zink/index`，线程 `WSI swapchain q/e`、无 llvmpipe 线程，Venus socket ESTAB，CPU 3~5%（软件渲染时 600%）→ 确认真走 gf |
| 同上（未注入 setlocale shim） | 被模态框阻塞：`Setlocale("en_US.UTF-8") failed. Using "C".`（截图确认） |
| 同上 + 32 位 `setlocale-shim.so`（复用 L4D2 的） | 模态框消失，随后 **Venus 客户端 abort**：`MESA-VIRTIO: stuck in fence wait with iter at 1024` → `stuck in ring seqno wait with iter at 4096` → `aborting on expired ring alive status` → `SIGABRT in libvulkan_virtio.so`（线程 `hl_linux:zcq0`），**可稳定复现** |
| 32 位 `hl_linux` + `MESA_LOADER_DRIVER_OVERRIDE=virtio_gpu`（旧 DRI3 入口） | **客户端不可用**：`glx: failed to create dri3 screen` → `failed to load driver: virtio_gpu`；这不能排除 drisw + `virpipe` 入口（见下） |
| 32 位 `hl_linux` + zink + Venus（不带 `VN_DEBUG`） | `ZINK: vkEnumeratePhysicalDevices failed (VK_ERROR_INITIALIZATION_FAILED)` → `Failed to create SDL Window` |
| 32 位 `vkcube` + Venus（带 / 不带 `VN_DEBUG=vtest`） | 带：每次成功枚举 `Virtio-GPU Venus (LISUAN 7G100)`；不带：每次 `demo_init_vk: Assertion '!err' failed` |
| 宿主厂商 GLX（对照） | `glxinfo -B`：`LISUAN 7G100 Series Graphics`，direct rendering Yes，GL 4.6 |
| ELF32 GLX 三角形探针 + virpipe | `GL_RENDERER=virgl (LISUAN 7G100 Series Graphics)`，`CENTER_PIXEL=255,51,26,255`；默认配方则为 `llvmpipe` |
| VirGL 服务端 worker 映射 | `/proc/<worker>/maps` 含 `gf_dri.so` + `libEGL_gf.so.0.0.0`，`LIBGL_ALWAYS_SOFTWARE=0`，无 `swrast_dri.so` 映射 |
| 原版 `hl_linux` + virpipe | 进入主菜单与 `de_dust2`；截图显示真实贴图；`w` + 鼠标输入后画面实时变化 |
| 分辨率 / 全屏 | 1280×720、1920×1080 窗口与 `-fullscreen`（1920×1080 at 0,0）均出图；冷缓存目录可正常渲染 |
| FPS 与 CPU（对照用，非预报成绩） | 控制台 `cl_showfps 1`：菜单 ≈80 fps、地图 ≈59 fps；游戏 CPU ≈55%（客户端上传/转发），gf GL 渲染在服务端 worker |
| 30 分钟连续运行 | 外部 1800s 上限结束（rc=124，非崩溃），日志 157 行稳定，无 SIGABRT/SIGSEGV，无残留进程 |
| 交付脚本冒烟 | `run-cs16-virpipe.sh` 自建 GL 服务端并进入地图；外部超时后游戏与自建服务端均被清理；无自动重启 |
| A 路线 `no_abort` / `VN_PERF` 单因素 | 去掉 abort 后 ring/fence 迭代仍停在 16384/4096；3 个 `VN_PERF` 选项均无命令进度 → A 不通 |

## 四、踩坑

1. **自建服务端不能带 `--no-loop-or-fork`**：该参数让服务端服务完一个客户端就退出；
   `l4d2-venus.service` 的注释已明确禁止，必须常驻 accept 循环。
2. **不能同时存在两个 Venus 服务端**：只有一个能拿到 GPU worker，其余客户端
   一律初始化失败（vkcube 断言 / zink `failed to choose pdev`）。⇒ 复用常驻服务端。
3. **不要对 vtest socket 做裸 `connect()` 探活**：无握手连接会让服务端进入异常状态；
   探活只看 `ss -xl | grep venus` 是否 LISTEN。
4. **`pkill -f <脚本名>` 会匹配到自己的 shell 命令行并自杀**；
   需要按名杀脚本时用 `pgrep -f "run-cs16-gf[.]sh"` 这类不会自匹配的写法。
5. **宿主直跑的游戏进程依赖 Steam 会话**：Steam 客户端登出/退出后游戏进程随之结束，
   需重新登录 Steam（客户端必须带 `GBM_BACKEND=dri LIBGL_ALWAYS_SOFTWARE=1`
   `__GLX_VENDOR_LIBRARY_NAME=mesa steam -cef-disable-gpu`）。
6. **`VN_DEBUG=vtest` 必须带**：不带时 32 位 Venus 客户端握手在本机不稳定
   （vkcube 断言失败、zink `vkEnumeratePhysicalDevices` 失败）；带上后每次成功。
   `left4dead2/vtest-forward/run-l4d2-venus.sh` 的可用配方本来就带它，本脚本已对齐。
7. **必须先清理残留 `hl_linux`**：上一次失败运行会留下僵持实例（`do_wait`，SIGTERM 有时无效，
   需 `pkill -9 -x hl_linux`）；新旧两个实例同时存在会互相干扰（Steam 会话 + Venus 连接）。
8. **`pkill -f` 自杀陷阱**：命令行里同时出现脚本路径时，`pgrep -f "run-cs16-gf[.]sh"`
   也会匹配到自己这条 shell；清理与启动必须分两条命令执行。
9. **看 Venus 日志别加错的 `--since`**：曾因过滤时间窗错位误判「服务端没有连接」；
   直接 `journalctl --user -u l4d2-venus.service -n 6 --no-pager` 看尾部。
10. 本机 `xwd` / `ffmpeg x11grab` / PIL 抓图全是黑的，**不能**据此判定渲染故障；
    取证用 `.codebuddy/skills/lisuan-7g100-compat/scripts/capture-wayland-screen.py`
    或 `.qoder/skills/lisuan-gpu-workflow/scripts/capture_x11.py`。
11. 当前 VirGL 桥构建**不支持 `--use-glx`**（`GLX is not supported on this platform`），
    必须用 `--use-egl-surfaceless`；不要把宿主 `glxinfo -B` 成功误当成服务端 GLX 后端可用。
12. virpipe 与 Venus 是两种协议：不能把 `l4d2-venus.service` 的 socket 直接交给
    `GALLIUM_DRIVER=virpipe` 的客户端；启动器会检测并拒绝这种配置。
13. 长时诊断用外部 `timeout` 结束运行后，游戏进程可能因 `hl.sh`  forks 而残留；
    按 PID 精确清理本次进程树，不把“残留进程存在”当成功。

## 五、用法

```bash
./cs1.6/run-cs16-virpipe.sh --check                     # 检查 ELF32 virpipe / VirGL GL 桥 / gf EGL 组件
./cs1.6/run-cs16-virpipe.sh +map de_dust2               # 可玩路径：宿主直跑，阻塞到游戏退出
CS16_VIRPIPE_W=1920 CS16_VIRPIPE_H=1080 \
  ./cs1.6/run-cs16-virpipe.sh +map de_dust2
CS16_VIRPIPE_FULLSCREEN=1 ./cs1.6/run-cs16-virpipe.sh +map de_dust2

./cs1.6/run-cs16-gf.sh --check                          # 仅诊断旧 zink/Venus 路线（当前会 abort）
```

可选环境变量：`CS16_VIRPIPE_SOCKET`、`CS16_VIRPIPE_GAME_DIR`、`CS16_VIRPIPE_HOME`、
`CS16_VIRPIPE_W` / `CS16_VIRPIPE_H` / `CS16_VIRPIPE_FULLSCREEN`、`CS16_VIRPIPE_SHIM_SO`。

**互斥**：运行 virpipe 前先显式停止 `l4d2-venus.service` / 旧 `run-cs16-gf.sh`；
启动器检测到 Venus socket 在监听会报错退出，不自动停止服务。

**回滚**：本方案不改任何系统 / Steam / 游戏文件；结束脚本与自建 GL 服务端后，
直接用 Steam 启动即回到原软件渲染路径。

## 六、验证门槛（判定「硬件渲染成功」必须同时满足）

- 游戏进程环境含 `GALLIUM_DRIVER=virpipe`、`VTEST_SOCKET_NAME`，不设 `MESA_LOADER_DRIVER_OVERRIDE`；
- ELF32 GLX 探针报告 `virgl (LISUAN 7G100 Series Graphics)`，三角形像素正确；
- VirGL worker 映射 `gf_dri.so` + `libEGL_gf.so.0.0.0`，`LIBGL_ALWAYS_SOFTWARE=0`，
  服务端日志出现 `vtest_client_dispatch_commands: client context created.`；
- 截图显示真实菜单/地图内容，输入后画面实时变化；窗口 `map_state == IsViewable`；
- 与软件渲染对照，CPU 占用与帧率可测量；三次独立启动（含一次独立冷缓存）稳定；
- 连续运行达到约定时长，且不做自动重启/看门狗（按 `.codebuddy/rules/崩溃处理约定.md`）。

## 七、待办 / 后续方向

- **当前可玩路径**：`run-cs16-virpipe.sh`（原版 ELF32 客户端 + gf GL 硬件渲染），
  已实测菜单、`de_dust2`、输入、分辨率与全屏；长时/重复启动结果见 CHANGELOG 与
  `native-routes-plan.md` 勾选状态。
- `run-cs16-gf.sh`（zink → Venus）保留作诊断对照：渲染开始后必 abort；
  `no_abort` 与三个 `VN_PERF` 单因素测试均不能推进，不能当作生产修复。
- 路线 C（非官方 64 位替代引擎）本轮未获用户接受，未执行；按项目规则也不考虑 Wine/Proton。
- 路线 D 需厂商提供 i386 用户态栈；最小复现与能力清单见上文「至砺算」和 CHANGELOG。
- 崩溃或超时后一律显式退出并保留日志；**不要**用自动重启/重试循环掩盖
  （`.codebuddy/rules/崩溃处理约定.md`）。
