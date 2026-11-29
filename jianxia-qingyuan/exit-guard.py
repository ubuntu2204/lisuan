#!/usr/bin/env python3
"""剑侠情缘退出收尾：主窗口关闭或主菜单退出淡出黑屏后，仅终止本次进程。

不重启、不拉起、不操作其它 Wine 前缀。宽限期用于等待游戏自行退出；期间
主窗口若重新出现则取消窗口关闭收尾。SIGTERM 后仍不退出时保留现场，不自动强杀。
"""
from __future__ import annotations

import argparse
import select
import signal
import subprocess
import time

from Xlib import X, display
from Xlib.error import XError


def matching_windows(root, match: str) -> dict[int, object]:
    found: dict[int, object] = {}
    title_only: dict[int, object] = {}

    def walk(window, depth: int = 0) -> None:
        try:
            attrs = window.get_attributes()
            geo = window.get_geometry()
            wm_class = window.get_wm_class()
            class_name = wm_class[1] if wm_class else ""
            title = window.get_wm_name() or ""
            class_matches = match.lower() in class_name.lower()
            title_matches = match.lower() in str(title).lower()
            if (attrs.map_state == X.IsViewable and geo.width >= 320
                    and geo.height >= 240
                    and (class_matches or title_matches)):
                if class_matches:
                    # Wine 客户区的 WM_CLASS 比 Mutter 外框标题更可靠；找到后不再下钻。
                    found[window.id] = window
                    return
                title_only[window.id] = window
        except (OSError, XError):
            return
        try:
            if depth >= 2:
                return
            for child in window.query_tree().children:
                walk(child, depth + 1)
        except (OSError, XError):
            return

    walk(root)
    return found or title_only


def window_is_black(window) -> bool:
    """抽样判断游戏客户区是否已淡出为黑屏，忽略鼠标指针造成的少量亮点。"""
    try:
        geo = window.get_geometry()
        image = window.get_image(0, 0, geo.width, geo.height, X.ZPixmap, 0xFFFFFFFF)
    except (OSError, XError):
        return False
    data = image.data
    if len(data) < 12:
        return False
    # 每次最多检查约 4096 个像素；32 位 X 图像为 BGRX 小端排列。
    step = max(4, (len(data) // 4096 // 4) * 4)
    total = 0
    lit = 0
    for offset in range(0, len(data) - 2, step):
        total += 1
        if data[offset] > 16 or data[offset + 1] > 16 or data[offset + 2] > 16:
            lit += 1
    return total > 0 and lit / total < 0.005


def is_exit_menu_click(x: int, y: int, window) -> bool:
    """《新剑侠情缘》主菜单“离开游戏”位于画面中下部；只将该区域的点击视为退出意图。"""
    try:
        geo = window.get_geometry()
    except (AttributeError, OSError, XError):
        return False
    return (geo.width * 0.35 <= x <= geo.width * 0.65
            and geo.height * 0.62 <= y <= geo.height * 0.76)


def terminate_and_wait(child) -> int:
    print('[剑侠情缘] 游戏未自行退出，终止本次游戏进程。', flush=True)
    child.send_signal(signal.SIGTERM)
    try:
        return child.wait(timeout=5.0)
    except subprocess.TimeoutExpired:
        print('[剑侠情缘] SIGTERM 后仍未退出；保留现场，不自动强杀或重启。', flush=True)
        return 124


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument('--match', default='Sword')
    parser.add_argument('--grace', type=float, default=2.0)
    parser.add_argument('--black-exit-grace', type=float, default=2.0,
                        help='点击主菜单退出区域并淡出黑屏后，等待游戏自行退出的秒数；0 表示禁用')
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
    tracked: dict[int, object] = {}
    closing = False
    close_started = 0.0
    mouse_was_down = False
    exit_clicked_at: float | None = None
    black_since: float | None = None
    try:
        while True:
            if child.poll() is not None:
                return child.returncode
            now = time.monotonic()
            pointer = root.query_pointer()
            mouse_is_down = bool(pointer.mask & X.Button1Mask)
            if mouse_is_down and not mouse_was_down and tracked and args.black_exit_grace > 0:
                for window in tracked.values():
                    coords = window.translate_coords(root, pointer.root_x, pointer.root_y)
                    geo = window.get_geometry()
                    if (0 <= coords.x < geo.width and 0 <= coords.y < geo.height
                            and is_exit_menu_click(coords.x, coords.y, window)):
                        exit_clicked_at = now
                        black_since = None
                        print('[剑侠情缘] 已点击主菜单退出区域，等待游戏淡出并退出…', flush=True)
                        break
            mouse_was_down = mouse_is_down

            current = matching_windows(root, args.match)
            if current:
                tracked = current
                if closing:
                    closing = False
            elif tracked:
                if not closing:
                    closing = True
                    close_started = now
                    print('[剑侠情缘] 主窗口已关闭，等待游戏自行退出…', flush=True)
                elif now - close_started >= args.grace:
                    return terminate_and_wait(child)

            if exit_clicked_at is not None:
                if now - exit_clicked_at > 15.0:
                    exit_clicked_at = None
                    black_since = None
                elif args.black_exit_grace > 0 and tracked:
                    if all(window_is_black(window) for window in tracked.values()):
                        if black_since is None:
                            black_since = now
                        elif now - black_since >= args.black_exit_grace:
                            return terminate_and_wait(child)
                    else:
                        black_since = None

            ready, _, _ = select.select([dpy.fileno()], [], [], 0.05)
            if ready:
                while dpy.pending_events():
                    dpy.next_event()
    finally:
        dpy.close()


if __name__ == '__main__':
    raise SystemExit(main())
