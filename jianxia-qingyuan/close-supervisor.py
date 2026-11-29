#!/usr/bin/env python3
"""等待剑侠情缘主窗口关闭；若 Wine 主进程未退出，仅终止本次启动的进程。

不重启、不拉起、不操作其它 Wine 前缀。窗口关闭后的宽限期用于容纳游戏自身
正常退出；期间若主窗口重新出现则取消清理。
"""
from __future__ import annotations

import argparse
import select
import signal
import subprocess
import time

from Xlib import X, display
from Xlib.error import XError


def matching_windows(root: display.Display, match: str) -> set[int]:
    found: set[int] = set()

    def walk(window) -> None:
        try:
            attrs = window.get_attributes()
            geo = window.get_geometry()
            wm_class = window.get_wm_class()
            class_name = wm_class[1] if wm_class else ""
            title = window.get_wm_name() or ""
            if (attrs.map_state == X.IsViewable and geo.width >= 320
                    and geo.height >= 240
                    and (match.lower() in class_name.lower()
                         or match.lower() in str(title).lower())):
                found.add(window.id)
        except (OSError, XError):
            return
        try:
            for child in window.query_tree().children:
                walk(child)
        except (OSError, XError):
            return

    walk(root)
    return found


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument('--match', default='Sword')
    parser.add_argument('--grace', type=float, default=2.0)
    parser.add_argument('command', nargs=argparse.REMAINDER)
    args = parser.parse_args()
    command = args.command[1:] if args.command[:1] == ['--'] else args.command
    if not command:
        parser.error('缺少游戏命令')

    dpy = display.Display()
    root = dpy.screen().root
    root.change_attributes(event_mask=X.SubstructureNotifyMask)
    dpy.sync()

    child = subprocess.Popen(command)
    tracked: set[int] = set()
    closing = False
    close_started = 0.0
    exit_requested = False
    try:
        while True:
            if child.poll() is not None:
                return child.returncode
            now = time.monotonic()
            current = matching_windows(dpy, args.match)
            if current:
                tracked = current
                if closing:
                    closing = False
                    exit_requested = False
            elif tracked:
                if not closing:
                    closing = True
                    close_started = now
                    print('[剑侠情缘] 主窗口已关闭，等待游戏自行退出…', flush=True)
                elif now - close_started >= args.grace:
                    print('[剑侠情缘] 游戏窗口关闭后进程未退出，终止本次游戏进程。', flush=True)
                    child.send_signal(signal.SIGTERM)
                    exit_requested = True
                    closing = False

            if exit_requested:
                try:
                    return child.wait(timeout=5.0)
                except subprocess.TimeoutExpired:
                    print('[剑侠情缘] SIGTERM 后进程仍未退出；保留现场，不自动强杀或重启。', flush=True)
                    return 124

            fd = dpy.fileno()
            ready, _, _ = select.select([fd], [], [], 0.2)
            if ready:
                while dpy.pending_events():
                    dpy.next_event()
    finally:
        dpy.close()


if __name__ == '__main__':
    raise SystemExit(main())
