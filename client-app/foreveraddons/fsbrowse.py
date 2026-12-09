"""A small filesystem browser so the UI can pick folders without native dialogs."""

from __future__ import annotations

import os
import string
import sys
from pathlib import Path
from typing import Any

from .server import ApiError

_SKIP_NAMES = {
    "$recycle.bin",
    "system volume information",
    "recovery",
    "perflogs",
    "$windows.~bt",
    "$windows.~ws",
    "config.msi",
    "__pycache__",
    "node_modules",
    ".git",
}

_FILE_ATTRIBUTE_HIDDEN = 0x2
_FILE_ATTRIBUTE_SYSTEM = 0x4


def _quick_places() -> list[dict[str, str]]:
    home = Path.home()
    wanted: list[tuple[str, Path]] = [
        ("Home", home),
        ("Documents", home / "Documents"),
        ("Desktop", home / "Desktop"),
        ("Downloads", home / "Downloads"),
        ("Games", home / "Games"),
    ]
    if sys.platform == "darwin":
        wanted.insert(0, ("Applications", Path("/Applications")))
        wanted.append(("Applications (you)", home / "Applications"))
    elif os.name == "nt":
        wanted.append(("Program Files", Path(os.environ.get("ProgramFiles", r"C:\Program Files"))))
        wanted.append(
            ("Program Files (x86)", Path(os.environ.get("ProgramFiles(x86)", r"C:\Program Files (x86)")))
        )

    places: list[dict[str, str]] = []
    seen: set[str] = set()
    for label, path in wanted:
        try:
            if path.is_dir():
                key = str(path)
                if key not in seen:
                    seen.add(key)
                    places.append({"name": label, "path": key})
        except OSError:
            continue
    return places


def _drives(platform: str | None = None) -> list[dict[str, str]]:
    platform = platform or ("win32" if os.name == "nt" else sys.platform)
    out: list[dict[str, str]] = []
    if not platform.startswith("win"):
        out.append({"name": "Computer", "path": "/"})
        volumes = Path("/Volumes")
        try:
            if volumes.is_dir():
                for entry in sorted(volumes.iterdir()):
                    if entry.is_dir() and not entry.is_symlink():
                        out.append({"name": entry.name, "path": str(entry)})
        except OSError:
            pass
        return out
    for letter in string.ascii_uppercase:
        root = f"{letter}:\\"
        try:
            if os.path.isdir(root):
                out.append({"name": f"Local Disk ({letter}:)", "path": root})
        except OSError:
            continue
    return out


def _is_hidden(entry: os.DirEntry) -> bool:
    attrs = getattr(entry.stat(follow_symlinks=False), "st_file_attributes", 0)
    return bool(attrs & (_FILE_ATTRIBUTE_HIDDEN | _FILE_ATTRIBUTE_SYSTEM))


def list_folder(raw_path: str = "") -> dict[str, Any]:
    """List sub-folders of ``raw_path`` (or the drives when empty)."""
    raw = (raw_path or "").strip().strip('"')
    payload: dict[str, Any] = {
        "path": raw,
        "parent": None,
        "entries": [],
        "drives": _drives(),
        "places": _quick_places(),
        "error": "",
    }
    if not raw:
        return payload

    path = Path(raw)
    if not path.exists():
        payload["error"] = "That folder does not exist."
        return payload
    if not path.is_dir():
        payload["error"] = "That is a file, not a folder."
        return payload

    try:
        resolved = path.resolve()
    except OSError:
        resolved = path
    payload["path"] = str(resolved)
    parent = resolved.parent
    payload["parent"] = None if parent == resolved else str(parent)

    entries: list[dict[str, str]] = []
    try:
        with os.scandir(resolved) as iterator:
            for entry in iterator:
                try:
                    if not entry.is_dir(follow_symlinks=False):
                        continue
                    name = entry.name
                    if name.startswith((".", "$")) or name.lower() in _SKIP_NAMES:
                        continue
                    if os.name == "nt" and _is_hidden(entry):
                        continue
                    entries.append({"name": name, "path": entry.path})
                except OSError:
                    continue
    except PermissionError:
        payload["error"] = "Windows will not let this app read that folder."
        return payload
    except OSError as exc:
        payload["error"] = f"Could not read that folder: {exc}"
        return payload

    entries.sort(key=lambda item: item["name"].lower())
    payload["entries"] = entries
    return payload


def handler(query: dict[str, str], _body: Any) -> dict[str, Any]:
    try:
        return list_folder(query.get("path", ""))
    except Exception as exc:  # noqa: BLE001
        raise ApiError(f"Could not browse that folder: {exc}") from None
