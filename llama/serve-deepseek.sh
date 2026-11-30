#!/usr/bin/env bash
# 通过局域网网页运行本地大模型，默认使用 2048 上下文和砺算 GPU 全层推理。
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec python3 "$SCRIPT_DIR/web_server.py" "$@"
