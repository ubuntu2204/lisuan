# 砺算 7G100 能力与性能边界

> 汇总：2026-12-05。来源 = 本仓库分析文档 + 本机实测（Ubuntu 24.04 / 内核 7.0.0-44-generic /
> 系统 Mesa 25.2.8 / 厂商栈 Mesa 22.0.4 / 厂商 Vulkan ICD 1.3）。
> 原则：**驱动包版本、用户态 Vulkan 版本、内核模块版本是三层事实，不能互相替代**；每条边界都给出证据。

## 1. OpenGL / GLES

| 路径 | 能力上限 | 硬件加速 | 说明 |
| --- | --- | --- | --- |
| 厂商栈（默认，glvnd `10_gf.json` 优先） | **GL 4.6（Core + Compat）**、GLES 3.2 | ✅ gf | 宿主 `:0` 直连即可，**无需注入任何 gf 变量**；`glxinfo -B` 自报 `LISUAN 7G100 Series Graphics` |
| 系统 Mesa GLX（`__GLX_VENDOR_LIBRARY_NAME=mesa`） | **zink：仅 GL 3.0 Compat**；**core profile 0.0**；GLES 1.1 / **GLES 2.0**（本机 `glxinfo -B` 实测） | ✅（架在 64 位 `libvulkan_gf.so` 上） | 系统 Mesa **架构上无法加载** `gf_dri.so`（megadriver + 编译期静态 pipe 描述符表里没有 `gf`）；GLX 会自动回退 zink |
| 系统 Mesa EGL | ❌ 无 zink 回退（`failed to create dri2 screen`） | — | 容器内 glvnd EGL 默认落这里 ⇒ CEF / Steam GPU 进程初始化失败 |
| 32 位进程 | 厂商 `libGLX_gf` / `libEGL_gf` / `gf_dri.so` **都没有 i386 版本** | ❌ | 只能 32 位 Mesa → 32 位 zink → 底座只有 32 位 lavapipe ⇒ **纯软件**（见 §3） |

zink 配方（按需、**只注入目标进程树**）：

```bash
__GLX_VENDOR_LIBRARY_NAME=mesa \
__EGL_VENDOR_LIBRARY_FILENAMES=/usr/share/glvnd/egl_vendor.d/50_mesa.json \
GBM_BACKEND=dri            # 可选：规避厂商 gf_gbm.so 在系统 libgbm 25.x 下的段错误
```

- 前两个变量必需：glvnd 按 JSON 文件名排序，`10_gf.json` 优先于 `50_mesa.json`，不显式指定就会落回厂商栈。
- `mesa/CHANGELOG.md` 明确 zink 属"纯边缘实验/应急工具"：上限 GL 3.0，且底座 `libvulkan_gf.so` 有 GlobPool0 GPF 崩溃 bug。

## 2. Vulkan

- 厂商 ICD `gf_icd.x86_64.json` → `libvulkan_gf.so`，**Vulkan 1.3**；**没有 32 位 ICD**。
- 缺 `VK_KHR_maintenance5` ⇒ DXVK 2.5 / 2.7 / 3.x 会直接跳过 gf；**D3D11 / DXGI 用 DXVK 2.3**（D3D8 走 wined3d）。
- `starcraft-remastered` 实测：gf 原生 ICD **无法创建 Vulkan 1.1 instance** ⇒ 该项目默认 lavapipe。
- 已知崩溃：`libvulkan_gf.so` GlobPool0 GPF（underlords / 刀塔霸业）⇒ zink 与 ANGLE-Vulkan 的地基本身不稳。
- 容器（pressure-vessel）内 gf 不可用：需 os-release 重定向 + ICD 协商垫片 + `libSC.so` + 同时设 `VK_ICD_FILENAMES` 与 `VK_DRIVER_FILES`。

## 3. 32 位（本机最硬的边界）

| 事实 | 证据 |
| --- | --- |
| 厂商 GL / Vulkan 驱动只有 x86_64 | `/usr/lib/i386-linux-gnu/{libGLX_gf.so*,libEGL_gf.so*,libvulkan_gf.so*,dri/gf_dri.so}` **全部不存在** |
| 32 位 zink 可用 | `/usr/lib/i386-linux-gnu/dri/zink_dri.so → libdril_dri.so` |
| 32 位 Vulkan 只有 lavapipe | `lvp_icd.json` → `libvulkan_lvp.so`，i386（12.1 MB）与 x86_64（11.9 MB）都在；**无 i386 gf ICD** |
| ⇒ **32 位 OpenGL = 软件渲染** | 厂商栈不可用；系统 Mesa 32 位加载不了 `gf_dri.so`，只剩 32 位 zink，而 zink 必须架在 32 位 Vulkan ICD 上 ⇒ 落 lavapipe |
| 32 位 D3D→Vulkan 链已踩坑 | `war3`：继承宿主 64 位 gf ICD → 设备初始化失败后跳野地址 `0x35800000`；改 32 位 `lvp_icd.json` 后正常出窗 |
| 32 位 CEF / D3D8 链 | `cube`（32 位 CEF 用 lavapipe）、`11`（平台拉起的 32 位 War3 走 DXVK→Vulkan，gf 只有 64 位 ICD） |
| 32 位地址空间 | wine 占低 2GB ~1.7GB，`MAP_32BIT` 只剩 ~321MB ⇒ 需低 4GB 重映射 shim（`minion-masters`） |
| **Wine new WoW64 不支持 32 位 OpenGL** | 2026-12-05 实测：Proton 11.0 下 32 位 GoldSrc（CSAE）弹「进入OpenGL视频模式失败，请检查显卡驱动」，进程 maps 里**没有任何 GL 库**；Proton 11.0 / Experimental / KK HW / MM GF 的 `files/bin/wine` 都是 **ELF 64-bit** 且**无 `files/lib64/wine`** |
| 要跑 32 位 GL 必须传统 WoW64 | **Proton 9.0 (Beta)**：`files/bin/wine` 是 **ELF 32-bit**，且带 `wine64` / `wine-preloader` / `files/lib64/wine` |
| new WoW64 下 `WINEDLLOVERRIDES` 对 `d3d11`/`dxgi` 不生效 | `starcraft-remastered`：需在前缀注册表设 native 覆盖 |

### 关于"32 位运行 OpenGL 需要 Zink"

方向正确但**不充分**：

1. 32 位进程拿不到厂商 GL 栈（无 i386 `libGLX_gf` / `gf_dri.so`）；
2. 系统 Mesa 32 位**架构上**加载不了 `gf_dri.so`，所以 GLX 侧**只剩 32 位 zink**；
3. 但 zink 必须架在 **32 位 Vulkan ICD** 上，厂商只提供 64 位 ⇒ 实际落在 **32 位 lavapipe**。

**结论：除非厂商提供 32 位 Vulkan ICD（或 32 位 GL 驱动），否则 32 位 OpenGL 在本机没有硬件加速路径。**
new WoW64 的 thunk 只对 **Vulkan** 有意义（`PROTON_USE_WOW64=1`），对 OpenGL 无效。

## 4. 显存与性能参考

- `glxinfo -B`：`Video memory: 512MB`、`Unified memory: no` ⇒ 贴图/分辨率敏感场景按 512MB 预算。
- 硬件路径实测：`world-of-warships` 港口 ~77 FPS、CPU ~134%、llvmpipe 线程 0；CSMoE（原生 64 位 + GLX）菜单态 CPU ~8%、llvmpipe 命中 0。
- 32 位软件路径（llvmpipe，16 核）能跑老游戏，但**不得按硬件加速验收**。

## 5. 容器 / GBM / 客户端级地雷

- 厂商 `gf_gbm.so` 与系统 libgbm 25.x **ABI 漂移 → 段错误**；`GBM_BACKEND=dri` 规避（Steam CEF 必需）。
- Steam 客户端：`GBM_BACKEND=dri` + `LIBGL_ALWAYS_SOFTWARE=1` + `__GLX_VENDOR_LIBRARY_NAME=mesa` + `-cef-disable-gpu`；
  **禁止**全局 `lisuan_dri.so → gf_dri.so` 软链、**禁止**向 Steam wrap 注入 gf（→ double free，致命）。
- 驱动名：内核 DRM `lisuan` vs 用户态 `gf`，由厂商 drirc `/usr/share/drirc.d/01-gf_drv.conf` 映射；历史软链方案已废弃。
- 容器内 EGL 分发默认落系统 Mesa（无 zink 回退）⇒ 需显式指到厂商 EGL；GLX vendor 注册缺失已作为 bug 报给厂商。

## 6. 复核命令

```bash
# 厂商栈 / zink 能力上限
glxinfo -B                                   # 期望 LISUAN 7G100 Series Graphics / GL 4.6
__GLX_VENDOR_LIBRARY_NAME=mesa \
__EGL_VENDOR_LIBRARY_FILENAMES=/usr/share/glvnd/egl_vendor.d/50_mesa.json glxinfo -B
                                              # 期望 Mesa 25.2.8 / compat 3.0 / core 0.0 / GLES 2.0

# 32 位可用性
ls /usr/lib/i386-linux-gnu/libGLX_gf.so* /usr/lib/i386-linux-gnu/dri/gf_dri.so   # 期望都不存在
ls /usr/lib/i386-linux-gnu/dri/zink_dri.so /usr/lib/i386-linux-gnu/libvulkan_lvp.so
ls /usr/share/vulkan/icd.d/ | grep -i gf                                     # 期望只有 gf_icd.x86_64.json

# Wine loader 位数（决定 32 位 OpenGL 能不能跑）
file -b "$PROTON/files/bin/wine"; ls -d "$PROTON/files/lib64/wine"
```

## 7. 证据索引

- `mesa/system-mesa-analysis.md`（§3 架构级证据、§4 实测矩阵、§7 配方）
- `mesa/CHANGELOG.md`（zink GL 3.0 上限 + GlobPool0 地雷）
- `dkms/vendor-bug-report-gf-gbm-crash.md`（gf_gbm 段错误、容器 EGL 分发、GLX vendor 注册缺失）
- `war3/README.md`、`war3/CHANGELOG.md`（32 位 Vulkan 硬约束与野地址）
- `starcraft-remastered/README.md`（new WoW64 覆盖失效、gf ICD 无法创建 Vulkan 1.1 instance）
- `minion-masters/CHANGELOG.md`（32 位低地址映射、容器四件套）
- `world-of-warships/README.md`（硬件加速验收数据）
- `11/README.md`、`cube/README.md`（32 位 CEF / 32 位 D3D8 链）
- games 仓库：`CSMoE-master/logs/lisuan-run-report.md`、`csae/logs/`（2026-12-04/05 本机实测）
