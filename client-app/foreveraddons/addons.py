"""Scanning addon folders on disk and hashing their contents."""

from __future__ import annotations

import os
from pathlib import Path

from .util import aggregate_hash, sha256_file
from .toc import Toc

#: Folders never treated as part of an addon.
IGNORED_DIRS = {
    ".git",
    ".svn",
    ".hg",
    "__pycache__",
    ".idea",
    ".vscode",
    "node_modules",
}

#: Files never treated as part of an addon (editor / OS litter).
IGNORED_FILES = {
    ".DS_Store",
    "Thumbs.db",
    "desktop.ini",
    ".gitkeep",
    ".gitignore",
    ".gitattributes",
}

IGNORED_SUFFIXES = {".tmp", ".temp", ".bak", ".orig", ".rej", ".pyc", ".swp", ".log"}

#: Development-only folders. They stay in the repository but are not shipped to
#: players (unless the ``.toc`` really does load something from them, in which
#: case we keep the folder so the addon cannot break).
EXCLUDED_PACKAGE_DIRS = {"tests", "tools"}


def iter_addon_files(addon_dir: Path) -> list[Path]:
    """Every file that belongs to an addon, sorted for deterministic hashing."""
    files: list[Path] = []
    for root, dirs, names in os.walk(addon_dir):
        dirs[:] = sorted(
            d for d in dirs if d not in IGNORED_DIRS and not d.startswith(".")
        )
        for name in sorted(names):
            if name in IGNORED_FILES or name.startswith("."):
                continue
            if Path(name).suffix.lower() in IGNORED_SUFFIXES:
                continue
            files.append(Path(root) / name)
    return files


def addon_files(addon_dir: Path) -> list[Path]:
    """The files that get packaged and hashed (development folders removed)."""
    files = iter_addon_files(addon_dir)
    if not EXCLUDED_PACKAGE_DIRS:
        return files

    loaded: set[str] = set()
    toc_path = find_toc(addon_dir)
    if toc_path:
        try:
            loaded = {
                name.replace("\\", "/").lower() for name in Toc.load(toc_path).body_files()
            }
        except OSError:
            loaded = set()
    # If the .toc loads anything from an excluded folder, ship that folder.
    keep_excluded = {
        part
        for part in EXCLUDED_PACKAGE_DIRS
        if any(name.split("/")[0] == part for name in loaded)
    }

    kept: list[Path] = []
    for path in files:
        rel = path.relative_to(addon_dir).as_posix()
        parts = rel.split("/")
        if len(parts) > 1 and parts[0].lower() in EXCLUDED_PACKAGE_DIRS:
            if parts[0].lower() in keep_excluded:
                kept.append(path)
            continue
        kept.append(path)
    return kept


def describe_addon_files(addon_dir: Path) -> list[dict]:
    entries: list[dict] = []
    for path in addon_files(addon_dir):
        rel = path.relative_to(addon_dir).as_posix()
        entries.append(
            {
                "path": rel,
                "size": path.stat().st_size,
                "sha256": sha256_file(path),
            }
        )
    entries.sort(key=lambda e: e["path"])
    return entries


def hash_addon_dir(addon_dir: Path) -> tuple[str, list[dict]]:
    entries = describe_addon_files(addon_dir)
    return aggregate_hash(entries), entries


def discover_addon_dirs(root: Path) -> list[Path]:
    """Folders directly under ``root`` that contain ``<folder>.toc``."""
    if not root or not root.is_dir():
        return []
    found = []
    try:
        children = sorted(root.iterdir(), key=lambda p: p.name.lower())
    except OSError:
        return []
    for child in children:
        if not child.is_dir():
            continue
        name = child.name
        if name.startswith(".") or name in IGNORED_DIRS:
            continue
        if (child / f"{name}.toc").is_file():
            found.append(child)
    return found


def find_toc(addon_dir: Path) -> Path | None:
    exact = addon_dir / f"{addon_dir.name}.toc"
    if exact.is_file():
        return exact
    matches = sorted(addon_dir.glob("*.toc"))
    return matches[0] if matches else None
