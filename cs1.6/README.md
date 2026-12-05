# 《反恐精英》(Counter-Strike 1.6, AppID 10) 7G100 渲染说明

> 状态（2026-12-05）：**结论 = CS 1.6（32 位 OpenGL）在本机拿不到稳定硬件渲染**；
> 当前唯一可用路径仍是 **Steam 启动的软件渲染（llvmpipe）**。
> 已排除两个阻塞点并定位到厂商侧限制：
> 1. 宿主直跑 + zink → Venus → gf **链路已通到 gf**（窗口建出、CPU 3~5%、无 llvmpipe 线程、
>    Venus socket ESTAB），但真实渲染开始后 **Venus 客户端 fence/ring 等待超时 → SIGABRT**，可稳定复现。
> 2. virgl GL 直通（vtest）**客户端不可用**：32 位 Mesa GLX 无法为 `virtio_gpu` 建 dri3 screen。
> 启动器：[`./run-cs16-gf.sh`](./run-cs16-gf.sh)（宿主直跑 + zink → Venus → 64 位 gf；当前会在渲染开始后 abort）
> 依赖：`left4dead2/vtest-forward/build-venus-bridge.sh` 构建出的 Venus 桥与常驻
> `l4d2-venus.service`（socket `/run/user/1000/l4d2-venus.sock`）
>
> **不改** Steam 客户端文件、**不改** 全局 shell、**不改** 游戏目录；只对游戏进程树注入环境变量。

## 至砺算：官方实现什么可以让本方案退役

1. **发布 32 位（i386）用户态 GL / Vulkan 驱动**：现在厂商栈只有 x86_64，32 位 OpenGL 必须
   经 zink + Venus 绕到 64 位 gf；一旦有 i386 驱动，可整层跳过（也就没有下面的超时问题）。
2. **放宽 / 可配置 Venus 客户端的 fence 与 ring 等待超时**（当前硬编码）：
   真实渲染一开始就会 `stuck in fence wait` → `aborting on expired ring alive status` → SIGABRT，
   这是本游戏硬件渲染的**唯一剩余阻塞点**（同 `../left4dead2/README.md`「至砺算」3）。
3. **修正 Venus 服务端的 worker / 连接复用**：当前同一时间只有一个 worker 能拿到 GPU，
   第二个服务端或第二个客户端全部初始化失败（见「四、踩坑」2）。
4. **提供 virtio-gpu 设备或让 Mesa vtest 支持 GLX**：否则 virgl GL 直通这条路在宿主上
   永远卡在 `failed to create dri3 screen`（32 位 `virtio_gpu_dri.so` 无 vtest 通道）。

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

## 二、硬件渲染链路（本机唯一可行）

```
hl_linux(32 位 OpenGL)
  -> libGLX_mesa.so.0(32) -> zink_dri.so(32, 软链到 libdril_dri.so)
  -> libvulkan_virtio.so(32, Venus, /usr/share/vulkan/icd.d/virtio_icd.json)
  -> VTEST_SOCKET_NAME 指向的 vtest socket
  -> virgl_test_server(64 位, --no-virgl --venus, VK_ICD_FILENAMES=gf_icd.x86_64.json)
  -> libvulkan_gf.so(64) -> LISUAN 7G100
```

要点：

- **必须宿主直跑**：不进 pressure-vessel 容器（容器内 32 位 Mesa 无厂商栈，且 `/sys/bus/pci` 被隐藏）。
- zink 上限 **GL 3.0 Compat / GLSL 1.30**，GoldSrc（CS 1.6）需求远低于此，理论可用。
- **复用常驻 Venus 服务端**，不要另起第二个（见「四、踩坑」2）。
- 与 L4D2 **互斥**：同一时间只能有一个 Venus 客户端。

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
| 32 位 `hl_linux` + `MESA_LOADER_DRIVER_OVERRIDE=virtio_gpu`（virgl GL 直通） | **客户端不可用**：`glx: failed to create dri3 screen` → `failed to load driver: virtio_gpu` → 回落 drisw 软件渲染；服务端 `--use-glx` 正常但无客户端连接 |
| 32 位 `hl_linux` + zink + Venus（不带 `VN_DEBUG`） | `ZINK: vkEnumeratePhysicalDevices failed (VK_ERROR_INITIALIZATION_FAILED)` → `Failed to create SDL Window` |
| 32 位 `vkcube` + Venus（带 / 不带 `VN_DEBUG=vtest`） | 带：每次成功枚举 `Virtio-GPU Venus (LISUAN 7G100)`；不带：每次 `demo_init_vk: Assertion '!err' failed` |
| 宿主厂商 GLX（对照） | `glxinfo -B`：`LISUAN 7G100 Series Graphics`，direct rendering Yes，GL 4.6 |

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

## 五、用法

```bash
./cs1.6/run-cs16-gf.sh --check     # 检查 Venus 桥 / 32 位 Venus+zink / gf ICD 是否齐备
./cs1.6/run-cs16-gf.sh             # 宿主直跑 CS 1.6（显卡渲染），阻塞到游戏退出
```

可选环境变量：`CS16_GAME_DIR`、`CS16_VENUS_HOME`、`CS16_VENUS_SOCKET`、`CS16_GF_ICD`、`CS16_VIRTIO_ICD`。

**回滚**：本方案不改任何系统 / Steam / 游戏文件；直接用 Steam 启动即回到原软件渲染路径。

## 六、验证门槛（判定「硬件渲染成功」必须同时满足）

- 游戏进程 maps 出现 32 位 `libvulkan_virtio.so`，**没有** `libLLVM` / llvmpipe 着色器缓存；
- 常驻 Venus 服务端日志出现 `vtest_client_dispatch_commands: client context created.`；
- 与软件渲染对照，CPU 占用与帧率有可测量改善；
- 截图显示真实游戏内容，且窗口 `map_state == IsViewable`；
- 重复启动稳定（不做自动重启/看门狗，按 `.codebuddy/rules/崩溃处理约定.md`）。

## 七、待办 / 后续方向

- **当前可用路径**：Steam 启动（软件渲染）。`run-cs16-gf.sh` 会走到 gf，但渲染开始后必 abort，
  只作为「厂商修好超时后即可用」的配方保留。
- 待厂商放宽 Venus 客户端超时后，直接用 `run-cs16-gf.sh` 复测（无需再改脚本）。
- 未验证的替代方向：**无**。按项目规则，CS 1.6 本身有原生 Linux 版本，
  **不考虑 Wine/Proton 方案**（该方向已排除）。
- 崩溃根因定位前，**不要**用自动重启/重试循环掩盖（`.codebuddy/rules/崩溃处理约定.md`）。
