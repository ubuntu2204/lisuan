#!/usr/bin/env python3
"""兼容旧入口：统一使用 exit-guard.py 的退出收尾逻辑。"""
from exit_guard import main

if __name__ == '__main__':
    raise SystemExit(main())
