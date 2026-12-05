# 本机砺算 7G100 原生运行 CS 1.6：四条路线计划

日期：2026-12-05。状态：已按本计划逐条实验：A1/A2 无进度并转 B，B（virpipe → gf GL）通过菜单/地图/输入验证；C 未获用户接受替代引擎，未执行；D 需求材料已并入 README/CHANGELOG。

## 1. 目标和边界

默认目标：Linux 原生运行、实际由本机 7G100 渲染、能够进入地图稳定游玩。
不使用 Windows 客户端、Wine 或 Proton；llvmpipe/lavapipe 仅可作为故障对照，不计成功。

“原生”分两档：

- **严格原版**：保留 Steam 官方 `hl_linux`、游戏逻辑和资源，允许 Linux 图形 API 转发。路线 A、B、D 属于这一档。
- **替代引擎**：使用原生 Linux 64 位重实现及兼容游戏模块。路线 C 单列，不能冒充官方 CS 1.6，也不承诺 Steam/VAC/官方服务器兼容。

本轮只新增计划，不修改启动器、系统库、Steam 配置或游戏目录，不启动或停止现有服务。

## 2. 本机事实与旧结论复核

本轮只读核查：

| 项目 | 结果 |
| --- | --- |
| 系统 | Ubuntu 24.04.5 LTS |
| GPU | PCI `05:00.0`，`4c54:5006`，内核驱动 `lisuan`；项目记录型号为 7G100 |
| 厂商包 | `lisuangpu-lib` / `lisuangpu-dkms`：`262.2.0.56`，amd64 |
| Mesa i386 | `25.2.8-0ubuntu0.24.04.5` |
| 游戏 | Steam `Half-Life/hl_linux` 为 ELF32 i386 |
| 厂商 GL 驱动 | `gf_dri.so` 为 ELF64；已有记录确认缺少 i386 厂商 GL/Vulkan 栈 |
| 可复用组件 | 已装 ELF32 Venus；现有 L4D2 Venus 服务端构建和 locale shim |

既有 CS 1.6 实测记录：Zink → Venus → gf 能建立连接，但继续初始化/渲染时
`expired ring alive status` 后 SIGABRT。**这证明发生了存活检测失败，尚不能独立证明
“gf 着色器编译慢”是唯一根因，也不能保证延长等待即可修复。**

本轮源码及已装二进制核查带来两个新入口：

1. `vn_common.c` 注册了 `VN_DEBUG=no_abort`，且超时分支检查该标志。
   已装 i386 `libvulkan_virtio.so` 也包含该选项。
   因此旧文档“客户端没有任何绕过选项”的结论不准确。
   这是诊断开关，不是已验证修复；它不跳过所有 fatal error，也不保证等待最终完成。
2. `sw_helper.h` 明确支持 `GALLIUM_DRIVER=virpipe`，经
   `virgl_vtest_winsys_wrap()` 走 vtest。已装 i386 Gallium 包含 `virpipe` 和
   `VTEST_SOCKET_NAME` 字符串。此前失败的是 `virtio_gpu` 的 DRI3 设备入口，
   不能据此排除 `drisw + virpipe` 路线；实际是否可出图仍需测试。

另需修正验收方法：加载 `libLLVM` 不等于软件光栅化，Zink 等组件也可能依赖 LLVM。
CPU 很低也可能只是卡住。须联合渲染器、客户端/服务端库映射、真实地图画面和运行表现判断。

## 3. 路线对比

时间为单人首轮可行性验证预算，不是完成或成功承诺。

| 路线 | 保留官方客户端 | 优势 | 主要不确定性 | 首轮预算 |
| --- | --- | --- | --- | --- |
| A. 修通 Zink + Venus | 是 | 已有最完整链路，可最快补齐证据 | 多 ring、同步、服务端阻塞或 gf Vulkan 问题 | 0.5–2 天 |
| B. VirGL/virpipe 转发到 64 位 GL | 是 | 绕开 Zink、Venus 和 gf Vulkan | drisw 呈现、VirGL 协议及厂商 GL 兼容性 | 1–3 天 |
| C. 64 位替代引擎直连 gf GL | 否 | 绕开 32 位驱动缺口，链路短 | 游戏模块 ABI、玩法、联网及长期稳定性 | 1–3 天；适配另计 |
| D. 厂商 i386 用户态驱动 | 是 | 长期最直接、维护成本最低 | 依赖厂商交付，当前无完整源码 | 资料准备 0.5 天；交付时间未知 |

建议：**先 A 的限时诊断；若确认不前进，转 B。D 同步准备反馈材料。
只有接受“非官方替代引擎”时才执行 C。**

## 4. 路线 A：保留原版，修通 Zink + Venus

```text
hl_linux ELF32 -> Mesa GLX/Zink ELF32 -> Venus ELF32
              -> Unix socket -> virglrenderer ELF64 -> gf Vulkan ELF64 -> 7G100
```

### 阶段 A1：区分“慢但能完成”和“永远不前进”

1. 记录客户端/服务端版本、现有服务参数、完整环境；确保 L4D2 和其他桥客户端未运行。
2. 复用现有库顺序及 locale 修复，保存未改动配方的一次失败日志和双方线程栈。
3. 在专用诊断启动入口中测试 `VN_DEBUG=vtest,no_abort`，设置外部 60–120 秒观察上限；
   到时采集线程栈、ring 进度、服务端最后处理的调用，再显式结束该次测试。
   外部限时不是自动重启，不能无限等待或吞掉退出码。
4. 比较独立缓存目录中的冷缓存与热缓存表现，不删除现有用户缓存。
   观察 pipeline 创建是否最终返回、ring 序号是否前进，而非只看“没有 abort”。

注意：现有 `run-cs16-gf.sh` 内部写死 `VN_DEBUG=vtest`，
仅在外层设置新值会被覆盖。执行阶段需要独立诊断入口或显式可配置参数；
不得在 Steam 全局注入。

### 阶段 A2：按证据收敛

- 若慢调用最终完成：测量耗时并定位调用；再评估私有 Mesa 中有上限的等待策略及缓存改善，
  不将永久 `no_abort` 当作生产修复。
- 若 ring 或线程互等：逐项测试当前版本支持的 `VN_PERF=no_multi_ring`、
  `no_fence_feedback`、`no_async_queue_submit`，每次只改一个因素；保留失败和成功配方。
- 若 worker 停在 gf 内部：记录 Vulkan 调用、输入参数及双方栈，准备最小复现提交厂商。
- 若需要改开源组件：私有构建 i386 Mesa/Venus 和独立版本服务端，不覆盖系统或 L4D2 产物。
  当前源码已在本机，但先核对其与已装二进制的版本/补丁对应关系。

**通过门槛**：不是只消除 SIGABRT，而是能进入 `de_dust2`，完成本地对局操作并通过统一验收。

**转向条件**：首轮预算内仍无命令进度，或必须关闭故障检测才能长期挂起，则保留证据、转 B。
不把故障直接归咎于厂商，也不做自动重启。

## 5. 路线 B：保留原版，走 VirGL 的 virpipe 入口

```text
hl_linux ELF32 -> Mesa GLX/drisw -> Gallium virpipe ELF32
              -> vtest socket -> virglrenderer ELF64 -> gf OpenGL ELF64 -> 7G100
```

与旧试验的区别：不强行把 `virtio_gpu_dri.so` 挂到真实砺算 DRM 设备，
而是从软件窗口系统入口选择 VirGL 转发器。客户端可能涉及 CPU 拷贝/显示上传，
但不必由 CPU 光栅化；最终是否硬件渲染以服务端证据为准。

### 验证步骤

1. 独立准备 64 位 VirGL GL 服务端，先用 `--use-glx` 验证 gf GL 上下文；
   服务端不继承客户端的软件入口变量，不携带 `--no-virgl`。
   若 GLX 确实失败再单独评估 EGL，不同时改多个后端。
2. 先用真正 ELF32 的 GL 探针，不用系统默认 ELF64 `glxinfo` 代替。
   候选客户端环境为 `__GLX_VENDOR_LIBRARY_NAME=mesa`、
   `LIBGL_ALWAYS_SOFTWARE=1`、`GALLIUM_DRIVER=virpipe`、`VTEST_SOCKET_NAME=<独立 socket>`；
   清掉旧 `MESA_LOADER_DRIVER_OVERRIDE=virtio_gpu/zink` 等干扰项。
3. 此处 `LIBGL_ALWAYS_SOFTWARE=1` 是选择 drisw 加载入口，**不是认可 llvmpipe**。
   必须确认真实后端为 virpipe，且服务端加载 gf、打开 GPU 节点；
   一旦回落 llvmpipe/softpipe 即判失败。
4. 按“纹理三角形 → 深度/混合/固定管线小场景 → 游戏菜单 → 地图”的顺序测试。
5. 系统构建若无法暴露所需入口，私有构建带 VirGL/vtest 的 i386 Mesa；
   只在单个游戏进程中指定库路径，不替换系统 Mesa。
6. 验证分辨率切换、全屏、鼠标锁定和画面上传性能。必要时从 1280×720 窗口化起步，
   再提高到 1920×1080。

**通过门槛**：官方原版进图，服务端确实使用 gf GL，且无软件光栅化回退。

**转向条件**：首轮内连 ELF32 小场景都无法正确显示，先停止游戏层调参；
定位到客户端呈现、协议或服务端 GL 的具体阻塞后，再决定是否投入源码修复。

## 6. 路线 C：原生 64 位替代引擎，直接使用厂商 GL

```text
64 位引擎 + 64 位客户端/服务端游戏模块
         -> SDL2/X11 + GLX -> gf OpenGL ELF64 -> 7G100
```

候选方向：Xash3D 系引擎及与所选版本匹配、能够编译为 x86_64 的 CS 兼容模块。
不得预先假定任意 `cs16-client` 分支支持所需 ABI。

本机已有 `games/CSMoE-master` 的历史验证报告：gf GL 路径和可见画面已验证，
但它是修改版，且报告仍有长期稳定性未验收项。只能作“64 位 GL 链路可行”的参考，
不能据此宣称官方 CS 1.6 已经跑通。

### 验证步骤

1. 先审查引擎和游戏模块来源、许可证、架构及构建支持；使用合法持有的游戏资源。
2. 引擎、客户端库、服务端库、UI 依赖全部统一 x86_64。
   64 位引擎不能直接加载官方 ELF32 `client.so`/游戏库，仅重编引擎不够。
3. 安装在独立目录，不覆盖 Steam 原版，不修改账号或认证机制。
4. 先用 gf GL 验证经典地图和基本规则，再查 HUD、购买、射击、命中、回合、
   声音和鼠标输入，明确与官方版本的行为差异。
5. 联网只在自建、允许该客户端的测试服务器上验证协议和同步；
   不承诺 VAC/Steam 正版认证兼容，不绕过反作弊或认证。

**通过门槛**：作为明确标注的“原生 64 位替代实现”通过游戏功能和稳定性验收。

**停止条件**：缺少合法可用的同 ABI 游戏模块，或用户要求严格官方客户端。
此时不把大规模重写客户端算作短期方案。

## 7. 路线 D：厂商提供 i386 用户态栈

优先索取完整 i386 OpenGL/GLX 栈及其依赖（包括所需编译器库），并确认能够与现有
64 位内核驱动和 amd64 桌面共存。若只能提供 i386 Vulkan，可评估
“原版 ELF32 → Zink ELF32 → gf Vulkan ELF32”，但仍需验证 Zink 兼容性。

1. 提交游戏 ELF 架构、系统/驱动版本、A/B 最小复现、错误栈及渲染能力查询结果。
2. 要求明确 32 位用户态与 64 位 KMD 的 ioctl/compat 支持、安装路径和 GLVND 分发方式。
3. 获得官方包后先在隔离测试目录或可回滚环境验证 ELF32 GL 探针，再验游戏。
4. 通过后去掉跨进程转发，记录可用驱动版本和回滚方式。

仓库已有 KMD 源码不等于完整用户态驱动源码；不能靠给内核模块加 `-m32`，
或把 ELF64 驱动软链到 i386 目录来解决。当前不计划逆向重写整套 GPU 驱动。

## 8. 统一验收与隔离

- A/B/D 保留官方游戏文件；C 使用独立目录并标记替代实现。
- 初始测试固定地图、分辨率、画质、垂直同步及 FPS 上限；避免把菜单空闲当性能数据。
- 核对客户端 renderer、进程库映射及服务端 renderer/DRM 句柄；转发链不能只检查游戏进程。
- 实际进图、移动、射击、切图，核验贴图、深度、透明混合、HUD、鼠标与音频。
- 首轮连续游玩至少 30 分钟；主动独立启动至少 3 次，至少 1 次使用独立冷缓存。
  不实现重试循环；任一次失败都保留现场。
- 记录平均 FPS、帧时间分位数（工具可用时）、CPU 和可取得的 GPU 指标。
  建议首轮以 1280×720、60 FPS 为体验目标，再测 1080p；这不是预报实测成绩。
- 截图使用本机已验证的桌面合成器捕获方式；历史上 XWayland 的黑色抓图不能证明游戏黑屏。
- 全部变量只作用于目标进程；不污染 Steam CEF，不修改全局软链或 ld 配置。
- A/B 测试不得并行占用现有桥。需要暂停 L4D2 服务时先确认空闲，并明确记录暂停与恢复；
  不在诊断脚本中自动重启现有服务。
- 私有构建、缓存、调试日志存放于工作区外的专用目录；
  最终脚本/补丁/验收文档再纳入项目，保留版本和一键回滚说明。

## 9. 下一步执行清单

- [x] 只读核对硬件、系统、游戏架构、Mesa 及厂商包版本。
- [x] 核对旧失败记录，确认 `no_abort` 与 `virpipe` 的源码/二进制入口。
- [x] A1：一次基线取证、一次有限时 `no_abort` 对照、冷/热缓存对照（均无命令进度）。
- [x] A2：三个 `VN_PERF` 单因素测试（`no_multi_ring` / `no_fence_feedback` / `no_async_queue_submit`），均未前进，按计划转 B。
- [x] B：ELF32 GLX 探针确认 `virgl (LISUAN 7G100 Series Graphics)`；服务端 worker 映射 `gf_dri.so`；原版客户端进入菜单与 `de_dust2`；已固化 `run-cs16-virpipe.sh`。
- [x] D：汇总最小复现与厂商 i386 用户态栈需求（见 README/CHANGELOG）。
- [ ] C：仅在接受替代引擎后做来源、ABI 和玩法兼容性验证（本轮未接受，未执行）。
- [x] 对通过的路线完成统一验收，更新 README/CHANGELOG：7 次以上独立启动（含独立冷缓存）、30 分钟连续运行（外部上限结束，非崩溃）、分辨率/全屏/输入与 gf worker 证据齐全；交付脚本超时清理已复测。

## 10. 本地依据

- [CS 1.6 现状](./README.md)及[原始排查记录](./CHANGELOG.md)：历史实测，不代表本轮复测。
- [现有启动器](./run-cs16-gf.sh)：库顺序、locale shim、写死的 `VN_DEBUG`。
- [L4D2 原生 Venus 链](../left4dead2/README.md)：可复用组件，不能直接证明 GoldSrc 兼容。
- [Mesa Venus 源码](../_work/mesa-src/mesa-25.2.8/src/virtio/vulkan/vn_common.c)：
  `no_abort`、`VN_PERF` 选项及 `vn_relax()` 存活检测。
- [Gallium 软件窗口系统入口](../_work/mesa-src/mesa-25.2.8/src/gallium/auxiliary/target-helpers/sw_helper.h)：
  `virpipe` 与 vtest 创建路径。`_work` 为本机资料，不保证随仓库分发。
- 64 位替代引擎历史报告：
  `/home/ubuntu/project/games/CSMoE-master/logs/lisuan-run-report.md`。
