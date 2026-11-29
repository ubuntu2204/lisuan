#!/usr/bin/env bash
# 兼容旧入口：统一委托给含退出收尾的启动器，避免两套逻辑行为不一致。
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec "$SCRIPT_DIR/run-fixed.sh" "$@"
