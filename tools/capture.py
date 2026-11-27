"""Record the Stellar Blade window and export sampled frames and an overview."""

import argparse
import ctypes
import json
import math
import re
import shutil
import subprocess
import sys
import tempfile
import time
from ctypes import wintypes
from datetime import datetime
from pathlib import Path, PureWindowsPath


ROOT = Path(__file__).resolve().parents[1]
GAME_EXE = "sb-win64-shipping.exe"
WINDOW_QUERY = r"""
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
$titles = @(Get-Process -Name 'SB-Win64-Shipping' -ErrorAction SilentlyContinue |
    Where-Object { $_.MainWindowHandle -ne 0 -and $_.MainWindowTitle } |
    Select-Object -ExpandProperty MainWindowTitle)
ConvertTo-Json -InputObject $titles -Compress
"""


def game_window() -> str | None:
    completed = subprocess.run(
        ["powershell.exe", "-NoLogo", "-NoProfile", "-NonInteractive", "-Command", WINDOW_QUERY],
        check=True, capture_output=True, encoding="utf-8",
    )
    titles = json.loads(completed.stdout)
    return titles[0] if titles else None


def visible_titles() -> list[str]:
    user32 = ctypes.WinDLL("user32", use_last_error=True)
    callback_type = ctypes.WINFUNCTYPE(wintypes.BOOL, wintypes.HWND, wintypes.LPARAM)
    user32.EnumWindows.argtypes = [callback_type, wintypes.LPARAM]
    user32.EnumWindows.restype = wintypes.BOOL
    user32.IsWindowVisible.argtypes = [wintypes.HWND]
    user32.IsWindowVisible.restype = wintypes.BOOL
    user32.GetWindowTextLengthW.argtypes = [wintypes.HWND]
    user32.GetWindowTextLengthW.restype = ctypes.c_int
    user32.GetWindowTextW.argtypes = [wintypes.HWND, wintypes.LPWSTR, ctypes.c_int]
    user32.GetWindowTextW.restype = ctypes.c_int
    titles = []

    @callback_type
    def append(hwnd, _):
        if user32.IsWindowVisible(hwnd):
            length = user32.GetWindowTextLengthW(hwnd)
            if length > 0:
                title = ctypes.create_unicode_buffer(length + 1)
                if user32.GetWindowTextW(hwnd, title, length + 1):
                    titles.append(title.value)
        return True

    ctypes.set_last_error(0)
    if not user32.EnumWindows(append, 0):
        error = ctypes.get_last_error()
        if error:
            raise ctypes.WinError(error)
    return titles


def ffmpeg(ffmpeg_path: str, *arguments) -> None:
    subprocess.run(
        [ffmpeg_path, "-hide_banner", "-loglevel", "error", "-nostdin", "-n", *map(str, arguments)],
        check=True,
    )


def foreground_game() -> int | None:
    """Return the foreground HWND when it belongs to the game process."""
    user32 = ctypes.WinDLL("user32", use_last_error=True)
    kernel32 = ctypes.WinDLL("kernel32", use_last_error=True)
    user32.GetForegroundWindow.restype = wintypes.HWND
    user32.GetWindowThreadProcessId.argtypes = [wintypes.HWND, ctypes.POINTER(wintypes.DWORD)]
    user32.GetWindowThreadProcessId.restype = wintypes.DWORD
    kernel32.OpenProcess.argtypes = [wintypes.DWORD, wintypes.BOOL, wintypes.DWORD]
    kernel32.OpenProcess.restype = wintypes.HANDLE
    kernel32.QueryFullProcessImageNameW.argtypes = [
        wintypes.HANDLE, wintypes.DWORD, wintypes.LPWSTR, ctypes.POINTER(wintypes.DWORD)
    ]
    kernel32.QueryFullProcessImageNameW.restype = wintypes.BOOL
    kernel32.CloseHandle.argtypes = [wintypes.HANDLE]
    kernel32.CloseHandle.restype = wintypes.BOOL
    window = user32.GetForegroundWindow()
    pid = wintypes.DWORD()
    if not window or not user32.GetWindowThreadProcessId(window, ctypes.byref(pid)):
        return None
    process = kernel32.OpenProcess(0x1000, False, pid.value)
    if not process:
        return None
    try:
        size = wintypes.DWORD(32768)
        name = ctypes.create_unicode_buffer(size.value)
        if kernel32.QueryFullProcessImageNameW(process, 0, name, ctypes.byref(size)):
            if PureWindowsPath(name.value).name.casefold() == GAME_EXE:
                return window
        return None
    finally:
        kernel32.CloseHandle(process)


def capture_game_clip(destination: Path, seconds: float = 12, fps: float = 30,
                      output_index: int = 0) -> None:
    """Capture a DX12 clip, discarding it whenever the game loses focus."""
    if sys.platform != "win32":
        raise ValueError("Desktop Duplication capture requires Windows.")
    window = foreground_game()
    if window is None:
        raise ValueError("The game is not the foreground window.")
    executable = shutil.which("ffmpeg")
    if executable is None:
        raise FileNotFoundError("ffmpeg was not found on PATH.")
    filter_spec = (f"ddagrab=output_idx={output_index}:framerate={fps:g}:draw_mouse=0,"
                   "hwdownload,format=bgra,scale=1280:-2")
    with tempfile.TemporaryDirectory(prefix=".capture-", dir=destination.parent) as directory:
        clip = Path(directory) / "clip.mp4"
        start = time.monotonic()
        command = [executable, "-hide_banner", "-loglevel", "error", "-nostdin", "-n",
                   "-filter_complex", filter_spec, "-t", str(seconds), "-an", "-c:v", "libx264",
                   "-preset", "veryfast", "-pix_fmt", "yuv420p", str(clip)]
        with subprocess.Popen(command, creationflags=subprocess.CREATE_NO_WINDOW) as process:
            try:
                while True:
                    try:
                        code = process.wait(timeout=0.1)
                        break
                    except subprocess.TimeoutExpired:
                        if foreground_game() != window:
                            raise ValueError("The game lost focus during capture.")
                        if time.monotonic() - start > seconds + 10:
                            raise ValueError("Desktop Duplication capture timed out.")
            finally:
                if process.poll() is None:
                    process.terminate()
                    process.wait()
        if foreground_game() != window:
            raise ValueError("The game lost focus during capture.")
        if code or not clip.is_file() or clip.stat().st_size == 0:
            raise ValueError(f"Desktop Duplication capture failed (exit {code}).")
        clip.rename(destination)


def export_samples(ffmpeg_path: str, clip: Path, output: Path, sample_fps: float) -> int:
    frame_directory = output / "frames"
    frame_directory.mkdir()
    sequence = frame_directory / "frame-%06d.png"
    ffmpeg(ffmpeg_path, "-i", clip, "-vf", f"fps={sample_fps:g}:start_time=0:round=up", sequence)
    count = sum(1 for _ in frame_directory.glob("frame-*.png"))
    if count == 0:
        raise ValueError("No frames could be sampled from the captured clip.")
    rows = (count + 3) // 4
    montage = f"scale=320:-2,tile=4x{rows}:nb_frames={count}:padding=4:margin=4"
    ffmpeg(ffmpeg_path, "-framerate", f"{sample_fps:g}", "-i", sequence,
           "-vf", montage, "-frames:v", 1, output / "overview.png")
    return count


def capture(args: argparse.Namespace) -> int:
    title = game_window()
    if title is None:
        print("Stellar Blade's main window was not found. Visible window titles:", file=sys.stderr)
        for entry in visible_titles() or ["(none)"]:
            print(f"  {entry}", file=sys.stderr)
        return 1

    executable = shutil.which("ffmpeg")
    if executable is None:
        raise FileNotFoundError("ffmpeg was not found on PATH.")
    captures = ROOT / ".lab" / "captures"
    output = captures / args.name
    if not captures.resolve().is_relative_to(ROOT):
        raise ValueError(f"Capture directory resolves outside the repository: {captures}")
    if output.exists() or output.is_symlink():
        raise FileExistsError(f"Capture already exists: {output}")
    captures.mkdir(parents=True, exist_ok=True)
    print(f"Recording {title!r} to {output / 'clip.mp4'}", flush=True)
    with tempfile.TemporaryDirectory(dir=captures, prefix=".capture-") as directory:
        stage = Path(directory) / "capture"
        stage.mkdir()
        clip = stage / "clip.mp4"
        capture_game_clip(clip, args.seconds, args.fps, args.output_index)
        count = export_samples(executable, clip, stage, args.sample_fps)
        stage.rename(output)
    print(f"Exported {count} frames and {output / 'overview.png'}")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("name", nargs="?", default=datetime.now().strftime("%Y%m%d-%H%M%S"),
                        help="Capture folder name (defaults to the current timestamp)")
    parser.add_argument("--seconds", type=float, default=8, help="Recording duration (default: 8)")
    parser.add_argument("--fps", type=float, default=60, help="Recording frame rate (default: 60)")
    parser.add_argument("--sample-fps", type=float, default=10, help="PNG sampling rate (default: 10)")
    parser.add_argument("--output-index", type=int, default=0,
                        help="Desktop Duplication monitor index (default: 0)")
    args = parser.parse_args()
    if (not args.name or args.name.endswith((" ", ".")) or PureWindowsPath(args.name).is_reserved()
            or re.search(r'[<>:"/\\|?*\x00-\x1f]', args.name)):
        parser.error("The capture name must be one Windows folder name.")
    if any(not math.isfinite(value) or value <= 0 for value in (args.seconds, args.fps, args.sample_fps)):
        parser.error("Duration and frame rates must be positive, finite numbers.")
    if args.output_index < 0:
        parser.error("The monitor index must be nonnegative.")
    try:
        return capture(args)
    except subprocess.CalledProcessError as error:
        print(f"Capture failed (exit {error.returncode}).", file=sys.stderr)
        if error.stderr:
            print(error.stderr.strip(), file=sys.stderr)
        return 1
    except (OSError, ValueError) as error:
        print(f"Capture failed: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
