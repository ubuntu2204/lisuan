#!/bin/bash
# use-codebuddy.sh - CodeBuddy 国内版 (Electron) 启动 wrapper, 砾算 7G100 + Ubuntu 24.04
#
# 复用 use-electron-gf.sh 的通用 Electron 修复 + gf 硬件加速。
# 默认启用 gf 加速; 若界面白屏/花屏, 加 --no-hw 回退软件渲染:
#   bash use-codebuddy.sh --no-hw
#
# 若 CodeBuddy 安装在非标准路径, 用环境变量覆盖:
#   CODEBUDDY_CMD=/opt/codebuddy/codebuddy bash use-codebuddy.sh
# 或把桌面项指到本 wrapper:
#   bash use-codebuddy.sh --install-desktop

set -u

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SELF="$(readlink -f "${BASH_SOURCE[0]}" 2>/dev/null || echo "$DIR/use-codebuddy.sh")"

# 让通用脚本的 --install-desktop/--uninstall-desktop 把桌面项 Exec 写成/还原为
# 本脚本；否则 exec 后 $0 会变成 use-electron-gf.sh，桌面图标又绕过本入口。
export GF_WRAPPER_SELF="$SELF"

# gf ICD 协商垫片已迁入仓库，旧默认值 $HOME/gf-compat/gf_icd.json 已不存在。
GF_SHIM_DEFAULT="$(readlink -f "$DIR/../minion-masters/gf-compat/gf_icd.json" 2>/dev/null || echo "$DIR/../minion-masters/gf-compat/gf_icd.json")"
export GF_VK_ICD_SHIM="${GF_VK_ICD_SHIM:-$GF_SHIM_DEFAULT}"

export CODEBUDDY_CMD="${CODEBUDDY_CMD:-}"
if [ -n "${CODEBUDDY_CMD:-}" ]; then
  exec "$DIR/use-electron-gf.sh" --cmd "$CODEBUDDY_CMD" "$@"
else
  exec "$DIR/use-electron-gf.sh" --app codebuddy "$@"
fi
