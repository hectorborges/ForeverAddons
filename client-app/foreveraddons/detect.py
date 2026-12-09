"""Find the WoW ``Interface\\AddOns`` folder without making the user hunt for it."""

from __future__ import annotations

import os
import string
import sys
from pathlib import Path

from .addons import find_toc

#: Sub-paths (relative to a game folder) that contain the AddOns directory.
LAYOUTS = [
    ("Interface", "AddOns"),
    ("_forever_", "Interface", "AddOns"),
    ("_retail_", "Interface", "AddOns"),
    ("_classic_", "Interface", "AddOns"),
    ("_classic_era_", "Interface", "AddOns"),
    ("_classic_ptr_", "Interface", "AddOns"),
    ("_ptr_", "Interface", "AddOns"),
    ("_xptr_", "Interface", "AddOns"),
    ("_anniversary_", "Interface", "AddOns"),
    ("_beta_", "Interface", "AddOns"),
    ("Game", "Interface", "AddOns"),
    ("Client", "Interface", "AddOns"),
    ("Wow", "Interface", "AddOns"),
]

#: Folder names worth descending into one more level when scanning.
GAME_HINTS = (
    "wow",
    "world of warcraft",
    "warcraft",
    "forever",
    "azeroth",
    "ascension",
    "turtle",
    "chromie",
    "epoch",
    "conquest",
    "elysium",
    "wotlk",
    "wrath",
    "cataclysm",
    "mists",
    "private",
    "client",
    "game",
    "games",
    "server",
    "addons",
)

#: Folders under the user profile that often hold a game install.
USER_FOLDER_NAMES = (
    "Documents",
    "Desktop",
    "Downloads",
    "Games",
    "OneDrive",
    "OneDrive/Documents",
    "OneDrive/Desktop",
)

SKIP_DIR_NAMES = {
    "windows",
    "windows.old",
    "programdata",
    "$recycle.bin",
    "system volume information",
    "recovery",
    "perflogs",
    "appdata",
    "node_modules",
    "venv",
    ".git",
    "onedrivetemp",
    "temp",
    "tmp",
    "packages",
}


def _drives() -> list[Path]:
    if os.name != "nt":
        roots: list[Path] = [Path("/")]
        volumes = Path("/Volumes")
        try:
            if volumes.is_dir():
                for entry in sorted(volumes.iterdir()):
                    if entry.is_dir() and not entry.is_symlink():
                        roots.append(entry)
        except OSError:
            pass
        return roots
    roots = []
    for letter in string.ascii_uppercase:
        root = Path(f"{letter}:\\")
        try:
            if root.exists():
                roots.append(root)
        except OSError:
            continue
    return roots


def _platform_roots(platform: str | None = None) -> list[Path]:
    """Places game clients live on this OS, outside the user profile."""
    platform = platform or ("win32" if os.name == "nt" else sys.platform)
    roots: list[Path] = []
    if platform == "darwin":
        roots.extend([Path("/Applications"), Path.home() / "Applications"])
    elif not platform.startswith("win"):
        roots.extend(
            [
                Path("/opt"),
                Path("/usr/local/games"),
                Path("/games"),
                Path.home() / "Games",
                Path.home() / ".local" / "share" / "Steam" / "steamapps" / "common",
            ]
        )
    return roots


def _user_roots() -> list[Path]:
    home = Path.home()
    out: list[Path] = []
    for name in USER_FOLDER_NAMES:
        candidate = home.joinpath(*name.split("/"))
        try:
            if candidate.is_dir():
                out.append(candidate)
        except OSError:
            continue
    return out


def _check(folder: Path) -> dict | None:
    for parts in LAYOUTS:
        addons = folder.joinpath(*parts)
        if addons.is_dir():
            return {
                "path": str(addons),
                "gameDir": str(folder),
                "addonCount": _count_addons(addons),
            }
    return None


def _count_addons(addons: Path, limit: int = 400) -> int:
    count = 0
    try:
        for child in addons.iterdir():
            if count >= limit:
                break
            if child.is_dir() and find_toc(child):
                count += 1
    except OSError:
        return count
    return count


def _looks_like_game_folder(folder: Path) -> bool:
    name = folder.name.lower()
    if any(hint in name for hint in GAME_HINTS):
        return True
    try:
        return (folder / "Interface").is_dir()
    except OSError:
        return False


def detect_addons_dirs(extra_roots: list[Path] | None = None) -> list[dict]:
    """Best-effort scan for game folders. Returns the best candidates first."""
    roots: list[Path] = []
    seen_roots: set[str] = set()

    def add_root(path: Path) -> None:
        try:
            key = str(path.resolve()).lower()
        except OSError:
            return
        if key not in seen_roots and path.is_dir():
            seen_roots.add(key)
            roots.append(path)

    for value in (
        os.environ.get("USERPROFILE"),
        os.environ.get("LOCALAPPDATA"),
        os.environ.get("APPDATA"),
    ):
        if value:
            add_root(Path(value))
    for folder in _user_roots():
        add_root(folder)
    for folder in _platform_roots():
        add_root(folder)
    for folder in _drives():
        add_root(folder)
    for folder in extra_roots or []:
        add_root(Path(folder))

    results: list[dict] = []
    seen: set[str] = set()

    def remember(hit: dict) -> None:
        key = hit["path"].lower()
        if key in seen:
            return
        seen.add(key)
        results.append(hit)

    for root in roots:
        for candidate in _shallow_folders(root):
            hit = _check(candidate)
            if hit:
                remember(hit)

    # One level deeper, e.g. D:\Games\WoW\_retail_\Interface\AddOns
    for root in roots:
        for candidate in _shallow_folders(root):
            if not _looks_like_game_folder(candidate):
                continue
            for nested in _shallow_folders(candidate, limit=150):
                hit = _check(nested)
                if hit:
                    remember(hit)

    def score(hit: dict) -> tuple:
        name = os.path.basename(hit["gameDir"]).lower()
        hinted = any(hint in name for hint in GAME_HINTS)
        return (hit["addonCount"] > 0, hinted, hit["addonCount"])

    results.sort(key=score, reverse=True)
    return results


def _shallow_folders(parent: Path, limit: int = 600) -> list[Path]:
    out: list[Path] = []
    try:
        with os.scandir(parent) as entries:
            for entry in entries:
                if not entry.is_dir(follow_symlinks=False):
                    continue
                if entry.name.startswith((".", "$")) or entry.name.lower() in SKIP_DIR_NAMES:
                    continue
                out.append(Path(entry.path))
                if len(out) >= limit:
                    break
    except OSError:
        return out
    return out


def resolve_addons_dir(path: Path) -> Path:
    """Accept a game folder / ``Interface`` / ``AddOns`` and return AddOns."""
    path = Path(path)
    if not path.is_dir():
        return path
    if path.name.lower() == "addons":
        return path
    if path.name.lower() == "interface" and (path / "AddOns").is_dir():
        return path / "AddOns"
    direct = path / "Interface" / "AddOns"
    if direct.is_dir():
        return direct
    for name in (
        "_forever_",
        "_retail_",
        "_classic_",
        "_classic_era_",
        "_classic_ptr_",
        "_ptr_",
        "_xptr_",
        "_anniversary_",
        "_beta_",
    ):
        candidate = path / name / "Interface" / "AddOns"
        if candidate.is_dir():
            return candidate
    return path


def validate_addons_dir(path: Path) -> dict:
    """Explain whether a folder the user picked looks like an AddOns directory."""
    if not path.exists():
        return {"ok": False, "reason": "That folder does not exist."}
    if not path.is_dir():
        return {"ok": False, "reason": "That path is a file, not a folder."}
    addon_count = _count_addons(path)
    if path.name.lower() == "addons":
        return {"ok": True, "addonCount": addon_count, "hint": ""}
    if addon_count:
        return {
            "ok": True,
            "addonCount": addon_count,
            "hint": f"Found {addon_count} addon folder(s) here.",
        }
    return {
        "ok": True,
        "addonCount": 0,
        "hint": "Folder is empty - it will be used as your AddOns folder.",
    }
