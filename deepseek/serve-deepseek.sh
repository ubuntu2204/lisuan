#!/usr/bin/env bash
# 通过局域网网页运行本地 DeepSeek，默认使用 16K 输出和砺算 GPU/CPU 混合推理。
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec python3 "$SCRIPT_DIR/web_server.py" "$@"
