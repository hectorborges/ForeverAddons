"""Launching the UI in a chromeless browser window that behaves like an app."""

from __future__ import annotations

import os
import shutil
import subprocess
import sys
import webbrowser
from pathlib import Path

from . import paths

WINDOWS_BROWSERS = [
    (r"Google\Chrome\Application\chrome.exe", "chrome"),
    (r"Microsoft\Edge\Application\msedge.exe", "edge"),
    (r"BraveSoftware\Brave-Browser\Application\brave.exe", "brave"),
    (r"Vivaldi\Application\vivaldi.exe", "vivaldi"),
]

MAC_BROWSERS = [
    ("/Applications/Google Chrome.app/Contents/MacOS/Google Chrome", "chrome"),
    ("~/Applications/Google Chrome.app/Contents/MacOS/Google Chrome", "chrome"),
    ("/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge", "edge"),
    ("/Applications/Brave Browser.app/Contents/MacOS/Brave Browser", "brave"),
    ("/Applications/Vivaldi.app/Contents/MacOS/Vivaldi", "vivaldi"),
    ("/Applications/Chromium.app/Contents/MacOS/Chromium", "chromium"),
    ("~/Applications/Chromium.app/Contents/MacOS/Chromium", "chromium"),
]

LINUX_BROWSERS = [
    ("google-chrome", "chrome"),
    ("google-chrome-stable", "chrome"),
    ("chromium", "chromium"),
    ("chromium-browser", "chromium"),
    ("microsoft-edge", "edge"),
    ("brave-browser", "brave"),
    ("vivaldi", "vivaldi"),
]


def _expand(pattern: str) -> Path:
    if pattern.startswith("~/"):
        return Path.home() / pattern[2:]
    return Path(pattern)


def _candidates(platform: str | None = None) -> list[tuple[Path, str]]:
    platform = platform or ("win32" if os.name == "nt" else sys.platform)
    found: list[tuple[Path, str]] = []
    seen: set[str] = set()

    def remember(candidate: Path, kind: str) -> None:
        key = str(candidate).lower()
        if key in seen:
            return
        try:
            if candidate.is_file():
                seen.add(key)
                found.append((candidate, kind))
        except OSError:
            return

    if platform == "darwin":
        for pattern, kind in MAC_BROWSERS:
            remember(_expand(pattern), kind)
    elif platform.startswith("win"):
        env = os.environ
        for root in (
            env.get("ProgramFiles", r"C:\Program Files"),
            env.get("ProgramFiles(x86)", r"C:\Program Files (x86)"),
            env.get("LOCALAPPDATA", ""),
        ):
            if not root:
                continue
            for relative, kind in WINDOWS_BROWSERS:
                remember(Path(root) / relative, kind)
    else:
        for command, kind in LINUX_BROWSERS:
            location = shutil.which(command)
            if location:
                remember(Path(location), kind)
    return found


def find_browser() -> tuple[Path, str] | None:
    candidates = _candidates()
    return candidates[0] if candidates else None


def profile_dir(role: str) -> Path:
    directory = paths.home_dir() / f"window-profile-{role}"
    directory.mkdir(parents=True, exist_ok=True)
    return directory


def open_window(url: str, *, role: str, size: tuple[int, int] = (1420, 940)):
    """Open ``url`` as an app window. Returns the process, or ``None``."""
    found = find_browser()
    if not found:
        webbrowser.open(url)
        return None
    exe, _kind = found
    args = [
        str(exe),
        f"--app={url}",
        f"--window-size={size[0]},{size[1]}",
        f"--user-data-dir={profile_dir(role)}",
        "--no-first-run",
        "--no-default-browser-check",
        "--disable-features=Translate,msEdgeSidebarV2,msImplicitSignin",
        "--disable-sync",
        "--disable-background-networking",
        "--disable-component-update",
        "--disable-features=OptimizationHints",
    ]
    try:
        return subprocess.Popen(
            args,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            stdin=subprocess.DEVNULL,
        )
    except OSError:
        webbrowser.open(url)
        return None


def reveal_in_explorer(path: Path) -> None:
    """Show a folder (or select a file) in the platform file manager."""
    path = Path(path)
    if sys.platform == "darwin":
        if path.exists() and path.is_file():
            subprocess.Popen(["open", "-R", str(path)])
        elif path.exists():
            subprocess.Popen(["open", str(path)])
        else:
            subprocess.Popen(["open", str(path.parent if path.parent.exists() else Path.home())])
        return
    if os.name != "nt":
        target = path if path.exists() else (path.parent if path.parent.exists() else Path.home())
        subprocess.Popen(["xdg-open", str(target)])
        return
    if path.exists() and path.is_dir():
        subprocess.Popen(["explorer", str(path)])
    elif path.exists():
        subprocess.Popen(["explorer", "/select,", str(path)])
    else:
        parent = path.parent if path.parent.exists() else Path.home()
        subprocess.Popen(["explorer", str(parent)])
