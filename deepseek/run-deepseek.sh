#!/usr/bin/env bash
# 至砺算：默认通过 Vulkan 使用砺算 GPU 全层运行本地 DeepSeek 模型。
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec python3 "$SCRIPT_DIR/run-deepseek.py" "$@"
