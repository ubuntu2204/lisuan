# 剑侠情缘目录

本目录并存两套运行方式：

| 路径 | 方式 | 说明 |
| --- | --- | --- |
| `game/`、`run.sh`、`install.sh` | Wine 11 WoW64 + lavapipe | 运行 3DM 绿色版原版《新剑侠情缘》《剑侠情缘2 白金版》《月影传说》；游戏文件仅本机保留，见根目录 `.gitignore` |
| `JXQY-all-in-one/` | 原生 Linux 构建 | 第三方开源 C++17 运行时（SDL3 + FFmpeg），本文件重点说明 |

## 第三方代码来源

`JXQY-all-in-one/` 是上游 [JXQY-all-in-one](https://github.com/Upwinded/JXQY-all-in-one) 的源码快照，
commit `f123af4634f6b1c65dd278777775557ec50dc610`（dev 分支，2026-12-02，引擎版本 1.2.8），
去掉 `.git` 后整体放入本仓库作为第三方代码。许可证为 GPL-3.0，见该目录 `LICENSE`。
Gitee 镜像的 master/dev 仍停在 1.2.1；线上程序目录当前已是 1.2.8，故以 GitHub dev 为准。
上游源码仅有一处本机构建适配：`linux/build-dependencies.sh` 的 FFmpeg configure
增加 `--disable-asm`（FFmpeg 5.1.2 的内联汇编在 GCC 13 下报 `operand type mismatch for 'shr'`）。
其余本机适配只通过外部依赖、环境变量和本目录文档记录。

`ThirdParty/lua`、`ThirdParty/minilzo`、`ThirdParty/miniz` 对应上游 `.gitmodules` 锁定的提交：

- lua `e3716ee161bb5416b5eb846eff6039d61954cfbd`
- minilzo `0cb716665fb1026555a3fb8cc0b2b30655b766a6`
- miniz `77d0dce8627735138c51770d1799a1ef48f2117d`

这三个目录随仓库入库（源码小、许可证宽松），因此不需要在本机再初始化 submodule。

## 不入库的本地依赖

下列内容只在本机存在，用 `.gitignore` 排除，原因是第三方预编译产物/构建输出，
不作为源码分发；获取方式如下：

| 路径 | 是什么 | 为何不入库 | 获取方式 |
| --- | --- | --- | --- |
| `JXQY-all-in-one/ThirdParty/devel/linux/x86_64/` | SDL3 3.4.18、SDL3_image 3.4.8、SDL3_ttf 3.2.2、SDL3_mixer 3.2.4、FFmpeg 5.1.2 头文件与 `.so` | 第三方预编译二进制，体积大且平台相关 | `linux/build-dependencies.sh` 按 `linux/dependencies.lock` 的 URL 与 SHA-256 从源码构建；缓存包在 `build/linux-dependencies/downloads/` |
| `JXQY-all-in-one/build/` | CMake 构建树、依赖源码缓存 | 本地构建输出 | `linux/build.sh` 生成 |
| `JXQY-all-in-one/bin/linux/lib/`、`bin/linux/jxqy-all-in-one*` | 运行时库副本与可执行文件 | 构建输出 | `linux/build.sh` 生成 |
| `JXQY-all-in-one/assets/` 下的游戏资源包 | 官方资源集合 | 第三方资源，非源码 | 从 `https://cnb.cool/upwinded/jxqy-all-in-one/-/releases/download/resources/` 下载 `common-*.zip` 与各游戏 zip 解压到 `assets/`；`assets/engine/` 与 `assets/resources.ini` 已随源码入库 |

本机 GitHub 直连超时，下载时可用 `https://gh-proxy.com/<原始 GitHub URL>` 代理；
cnb.cool、ffmpeg.org、download.savannah.gnu.org、gitee.com 可直连。
依赖构建脚本需要 `patchelf`，无 root 权限时可用
`python3 -m pip install --user --break-system-packages patchelf` 安装到 `~/.local/bin`。
游戏本体还需要 libcurl 开发头文件；本机无 root 权限，采用用户级解包而不改系统：

```sh
mkdir -p "$HOME/.local/jxqy-deps/curl" /tmp/jxqy-curl-dev
cd /tmp/jxqy-curl-dev
apt-get download libcurl4-openssl-dev=8.5.0-2ubuntu10.16
dpkg-deb -x ./*.deb "$HOME/.local/jxqy-deps/curl"
cp /usr/lib/x86_64-linux-gnu/libcurl.so.4.8.0 \
   "$HOME/.local/jxqy-deps/curl/usr/lib/x86_64-linux-gnu/"
```

最后一步是必需的：dev 包里的 `libcurl.so` 指向未随包提供的 `libcurl.so.4.8.0`，
不补齐会让 CMake 回退到静态库并因缺少 GSSAPI 符号链接失败。

## 本机构建

```sh
cd /home/ubuntu/project/lisuan/jianxia-qingyuan/JXQY-all-in-one
export PATH="$HOME/.local/bin:$PATH"
export CMAKE_PREFIX_PATH="$HOME/.local/jxqy-deps/curl/usr"
export PKG_CONFIG_PATH="$HOME/.local/jxqy-deps/curl/usr/lib/x86_64-linux-gnu/pkgconfig"
JXQY_BUILD_JOBS=8 bash linux/build.sh
```

`linux/build.sh` 先校验/构建私有依赖，再执行 CMake 构建，
输出到 `bin/linux/jxqy-all-in-one`，并把运行库复制到 `bin/linux/lib/`。
首次构建会因编译 SDL3 与 FFmpeg 耗时较长；缓存命中后重复构建只编译游戏本体。

## 本机运行

```sh
cd /home/ubuntu/project/lisuan/jianxia-qingyuan/JXQY-all-in-one
./'run(put this out of bin).sh'
```

脚本设置 `LD_LIBRARY_PATH` 后直接执行游戏。本机已安装官方 `jxqy2.zip` 到 `assets/jxqy2/`，
可直接进入《剑侠情缘二》主菜单：

```sh
./'run(put this out of bin).sh' --resource-id JXQY2 --skip-startup-video
```

`--resource-id` 跳过资源选择页，`--skip-startup-video` 跳过片头；两者都是上游支持的正式参数。
无 `--resource-id` 时会进入资源选择界面，可切换其他资源包。

## 桌面快捷方式

```sh
cd /home/ubuntu/project/lisuan
bash jianxia-qingyuan/install-native-desktop.sh
bash jianxia-qingyuan/install-native-desktop.sh --status
bash jianxia-qingyuan/install-native-desktop.sh --uninstall
```

脚本把入口写到 `~/.local/share/applications/jxqy-all-in-one-native.desktop`
和 `xdg-user-dir DESKTOP` 返回的桌面目录（本机为 `~/桌面`），
设置 `metadata::trusted true`，覆盖前自动备份到 `~/.local/share/jianxia-qingyuan/desktop-backups/`。
入口默认带 `--resource-id JXQY2 --skip-startup-video`，需要换资源时可用
`JXQY_RESOURCE_ID=<资源 Id> bash jianxia-qingyuan/install-native-desktop.sh` 重装。
入口只执行启动脚本，不做存活检测、自动重启或守护式拉起。

## 本机验证（2026-12-02）

- 已升级到 1.2.8（`f123af46`），`linux/build.sh` 成功生成
  `bin/linux/jxqy-all-in-one` 与 `bin/updater/linux/jxqy-program-updater`，`ldd` 无 `not found`。
- `jxqy2.zip` 经 CRC32 校验后解压到 `assets/jxqy2/`；日志确认
  `selected resource pack by id JXQY2`、`Begin Game Title`、`Title: playing title music`。
- 用 `gio launch` 模拟点击桌面入口，Wayland 合成抓图显示《剑侠情缘二》主菜单
  （重新开始 / 读取进度 / 制作人员 / 离开游戏），无更新提示、非黑屏。
- 与 1.2.1 相比，线上程序目录已升到 1.2.8，因此不再弹「确认更新主程序」。

本项目约定：崩溃后不使用看门狗、自动重启或守护式拉起，失败直接退出并保留日志现场。
