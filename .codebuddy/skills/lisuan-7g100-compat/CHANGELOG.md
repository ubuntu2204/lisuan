# .codebuddy/skills/lisuan-7g100-compat 变更记录

> 从仓库根 `CHANGELOG.md` 拆分而来（2026-11-19）。按时间倒序；历史条目保留当时的命令与路径。

## 2026.12.05 — 补充「能力与性能边界」（镜像 `.qoder/skills/lisuan-gpu-workflow`）

### 新增

- `references/boundaries.md`：GL/GLES 能力上限（厂商栈 GL 4.6 / GLES 3.2；系统 Mesa zink 仅 GL 3.0 Compat、core profile 0.0、GLES 2.0）、Vulkan ICD 1.3（无 32 位、缺 `VK_KHR_maintenance5`、GlobPool0 GPF）、32 位边界（厂商驱动只有 x86_64；32 位 zink 底座只有 32 位 lavapipe ⇒ 软件渲染）、显存 512MB、32 位地址空间、GBM ABI 漂移、Steam 客户端禁忌，附复核命令与证据索引。
- `SKILL.md`：新增「能力与性能边界（速查）」表；`Proton / Wine 任务` 补 new WoW64 不支持 32 位 OpenGL（须传统 WoW64，如 Proton 9.0 Beta）与 `WINEDLLOVERRIDES` 对 `d3d11`/`dxgi` 失效；参考资料列表加 `references/boundaries.md`。

### 来源与实测

- 与 `.qoder/skills/lisuan-gpu-workflow/references/boundaries.md` 同源（2026-12-05 汇总），两处内容需同步维护。
- 实测：32 位 GoldSrc（CSAE）在 Proton 11.0 下弹「进入OpenGL视频模式失败，请检查显卡驱动」，进程 maps 无任何 GL 库；`/usr/lib/i386-linux-gnu/` 下无 gf 的 GL/Vulkan 库；zink 配方下 `glxinfo -B` 报 compat 3.0 / core profile 0.0 / GLES 2.0。

## 2026.11.14 — 打通 Wayland 合成画面的非交互抓图通道

### 问题与误判纠正

- X11 抓图全黑曾被误判为「QtWebEngine 合成层没画进 X11 窗口」。
  按 `xwininfo` 真实坐标重抓后确认：`xwd`（窗口/root，报 `BadMatch`）、
  `ffmpeg -f x11grab`（窗口与 1920×1080 全屏）、PIL `ImageGrab` 全部拿不到
  合成后内容，连全屏都是纯黑——这是 XWayland 下 `XGetImage` 的全局限制，
  **不是应用渲染故障**。
- 已证伪通道：GNOME Shell `org.gnome.Shell.Screenshot` D-Bus
  （`AccessDenied: Screenshot is not allowed`）、`xdotool key shift+Print`
  （XTEST 到不了 Wayland 合成器，不落盘）、逐条 `gdbus call` 操作 ScreenCast
  （连接断开后 session 被 Mutter 回收）。

### 通道与工具

- 新增 `.codebuddy/skills/lisuan-7g100-compat/scripts/capture-wayland-screen.py`：
  在**同一条 D-Bus 连接**里完成 `org.gnome.Mutter.ScreenCast` 的
  `CreateSession → RecordMonitor('DP-1')` → 订阅 `PipeWireStreamAdded` →
  `Start` → `gst-launch-1.0 pipewiresrc path=<node_id> num-buffers=1 !
  videoconvert ! pngenc ! filesink` → `finally Stop`；`--check` 只读查依赖，
  `--connector` / `--timeout` 可覆盖，不留后台录屏、不自动重试。
- 实测首帧 1920×1080 / 34486 色，能看到桌面、任务栏与各窗口。
  抓图通道本身有效。
- 新增规则 `.codebuddy/rules/Wayland抓图约定.md`（禁用证伪通道、
  规定唯一通道与验收标准）；技能 `SKILL.md` 验证命令、
  `references/troubleshooting.md` §10、`references/conventions.md` 同步；
  `tests/test-repo-health.sh` 增加脚本与规则文件断言。
