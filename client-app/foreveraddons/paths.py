"""Filesystem locations used by both apps (Windows, macOS and Linux)."""

from __future__ import annotations

import os
import sys
from pathlib import Path

APP_NAME = "ForeverAddons"
ENV_HOME = "FOREVERADDONS_HOME"


def _home_for(platform: str, home: Path) -> Path:
    """Per-user data directory for ``platform`` (``win32``, ``darwin``, other)."""
    if platform.startswith("win"):
        base = os.environ.get("APPDATA")
        return Path(base) / APP_NAME if base else home / "AppData" / "Roaming" / APP_NAME
    if platform == "darwin":
        return home / "Library" / "Application Support" / APP_NAME
    base = os.environ.get("XDG_DATA_HOME")
    return Path(base) / APP_NAME if base else home / ".local" / "share" / APP_NAME


def home_dir() -> Path:
    """Root folder for all per-user data (settings, state, backups, logs)."""
    override = os.environ.get(ENV_HOME)
    if override:
        root = Path(override)
    else:
        platform = "win32" if os.name == "nt" else sys.platform
        root = _home_for(platform, Path.home())
    root.mkdir(parents=True, exist_ok=True)
    return root


def _sub(name: str) -> Path:
    d = home_dir() / name
    d.mkdir(parents=True, exist_ok=True)
    return d


def logs_dir() -> Path:
    return _sub("logs")


def backups_dir() -> Path:
    return _sub("backups")


def cache_dir() -> Path:
    return _sub("cache")


def tmp_dir() -> Path:
    return _sub("tmp")


def config_file(role: str) -> Path:
    return home_dir() / f"{role}.json"


def state_file(role: str) -> Path:
    return home_dir() / f"{role}-state.json"


def port_file(role: str) -> Path:
    return home_dir() / f"{role}.port"


def resource_dir() -> Path:
    """Directory that holds package data (``ui/``) in source or frozen builds."""
    if getattr(sys, "frozen", False):
        base = getattr(sys, "_MEIPASS", None)
        if base:
            return Path(base) / "foreveraddons"
        return Path(sys.executable).resolve().parent / "foreveraddons"
    return Path(__file__).resolve().parent


def ui_dir() -> Path:
    return resource_dir() / "ui"
