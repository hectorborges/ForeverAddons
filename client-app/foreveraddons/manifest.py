"""The update manifest - the single file the client reads to learn what exists.

Design notes
------------
* Addon folders in the repository are the source of truth; the manifest is a
  generated index of them (``manifest.json`` at the repo root).
* Every addon entry carries a per-file SHA-256 plus an aggregate ``hash`` so the
  client can tell "same version, different bytes" apart from "nothing changed".
* File download URLs are *derived* from the manifest URL, so the same manifest
  works from raw.githubusercontent.com, jsDelivr, or a local folder.
"""

from __future__ import annotations

import re
from pathlib import Path
from typing import Any
from urllib.parse import quote

from . import __version__
from .addons import describe_addon_files, discover_addon_dirs, find_toc
from .toc import Toc
from .util import (
    aggregate_hash,
    atomic_write_text,
    canonical_json,
    coerce_int,
    compare_versions,
    is_sha256,
    now_iso,
    read_json,
    safe_rel_path,
)

SCHEMA_VERSION = 1
MANIFEST_FILENAME = "manifest.json"
#: Repository-level settings (currently: addons that are private to the author).
CONFIG_FILENAME = ".foreveraddons.json"
CONFIG_SCHEMA = 1
_ID_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9 ._()-]{0,79}$")


class ManifestError(Exception):
    """Raised when a manifest is missing, malformed, or unsafe to install."""


# --------------------------------------------------------------------------- repo config


def repo_config_path(repo: Path) -> Path:
    return repo / CONFIG_FILENAME


def load_repo_config(repo: Path) -> dict[str, Any]:
    data = read_json(repo_config_path(repo), None)
    if not isinstance(data, dict) or data.get("schema") != CONFIG_SCHEMA:
        return {"schema": CONFIG_SCHEMA, "private": []}
    private = data.get("private")
    if not isinstance(private, list):
        private = []
    return {
        "schema": CONFIG_SCHEMA,
        "private": [entry for entry in private if isinstance(entry, str)],
    }


def save_repo_config(repo: Path, config: dict[str, Any]) -> None:
    private = sorted({entry for entry in config.get("private", []) if entry})
    atomic_write_text(
        repo_config_path(repo),
        canonical_json({"schema": CONFIG_SCHEMA, "private": private}),
    )


def private_ids(repo: Path) -> set[str]:
    """Addons that stay in the repo but are never shipped to players."""
    return set(load_repo_config(repo)["private"])


def set_private(repo: Path, addon_id: str, private: bool) -> list[str]:
    config = load_repo_config(repo)
    ids = set(config["private"])
    if private:
        ids.add(addon_id)
    else:
        ids.discard(addon_id)
    config["private"] = sorted(ids)
    save_repo_config(repo, config)
    return config["private"]


# --------------------------------------------------------------------------- build


def build_manifest(
    repo: Path,
    *,
    repository: str = "",
    branch: str = "main",
    name: str = "Forever Addons",
) -> dict[str, Any]:
    addons: list[dict[str, Any]] = []
    private = private_ids(repo)
    for folder in discover_addon_dirs(repo):
        if folder.name in private:
            continue  # private to the author: in the repo, never in the manifest
        toc_path = find_toc(folder)
        toc = Toc.load(toc_path) if toc_path else Toc(path=folder / f"{folder.name}.toc")
        files = describe_addon_files(folder)
        addons.append(
            {
                "id": folder.name,
                "folder": folder.name,
                "title": toc.title,
                "version": toc.version or "0.0.0",
                "author": toc.author,
                "notes": toc.notes,
                "interface": toc.interface,
                "gameType": (toc.fields.get("AllowLoadGameType") or "").strip(),
                "icon": (toc.fields.get("IconTexture") or "").strip(),
                "savedVariables": (toc.fields.get("SavedVariables") or "").strip(),
                "size": sum(f["size"] for f in files),
                "fileCount": len(files),
                "files": files,
                "hash": aggregate_hash(files),
            }
        )
    addons.sort(key=lambda a: a["id"].lower())
    return {
        "schema": SCHEMA_VERSION,
        "name": name,
        "generated": now_iso(),
        "generator": f"ForeverAddons {__version__}",
        "repository": repository,
        "branch": branch,
        "addons": addons,
    }


def manifest_text(manifest: dict[str, Any]) -> str:
    return canonical_json(manifest)


# --------------------------------------------------------------------------- validate


def validate_manifest(data: Any) -> dict[str, Any]:
    if not isinstance(data, dict):
        raise ManifestError("Manifest is not a JSON object.")
    schema = data.get("schema")
    if schema != SCHEMA_VERSION:
        raise ManifestError(
            f"Unsupported manifest schema {schema!r} (this app understands "
            f"{SCHEMA_VERSION}). Update the app."
        )
    addons = data.get("addons")
    if not isinstance(addons, list):
        raise ManifestError("Manifest has no addon list.")

    seen: set[str] = set()
    for entry in addons:
        if not isinstance(entry, dict):
            raise ManifestError("Manifest contains a malformed addon entry.")
        addon_id = entry.get("id")
        if not isinstance(addon_id, str) or not _ID_RE.match(addon_id):
            raise ManifestError(f"Invalid addon id: {addon_id!r}")
        if addon_id.lower() in seen:
            raise ManifestError(f"Duplicate addon id: {addon_id}")
        seen.add(addon_id.lower())
        entry.setdefault("folder", addon_id)
        entry.setdefault("title", addon_id)
        entry.setdefault("version", "0.0.0")
        entry.setdefault("author", "")
        entry.setdefault("notes", "")
        files = entry.get("files")
        if not isinstance(files, list) or not files:
            raise ManifestError(f"Addon {addon_id} has no files.")
        total = 0
        for item in files:
            if not isinstance(item, dict):
                raise ManifestError(f"Addon {addon_id} has a malformed file entry.")
            item["path"] = safe_rel_path(item.get("path"))
            if not is_sha256(item.get("sha256")):
                raise ManifestError(
                    f"Addon {addon_id} file {item['path']} has an invalid SHA-256."
                )
            size = coerce_int(item.get("size"), -1)
            if size < 0:
                raise ManifestError(f"Addon {addon_id} file {item['path']} has a bad size.")
            item["size"] = size
            total += size
        entry["size"] = total
        entry["fileCount"] = len(files)
        if not is_sha256(entry.get("hash")):
            entry["hash"] = aggregate_hash(files)
    return data


def load_manifest(path: Path) -> dict[str, Any]:
    import json

    try:
        with open(path, "r", encoding="utf-8-sig") as fh:
            data = json.load(fh)
    except FileNotFoundError:
        raise ManifestError(f"No manifest found at {path}") from None
    except ValueError as exc:
        raise ManifestError(f"Manifest is not valid JSON: {exc}") from None
    return validate_manifest(data)


# --------------------------------------------------------------------------- urls


def base_url_for(manifest_url: str) -> str:
    """``.../main/manifest.json`` -> ``.../main/``."""
    text = manifest_url.split("?", 1)[0].split("#", 1)[0]
    if "/" not in text:
        return text
    return text.rsplit("/", 1)[0] + "/"


def addon_file_url(
    manifest_url: str, addon_id: str, rel_path: str, token: str = ""
) -> str:
    base = base_url_for(manifest_url)
    path = "/".join(quote(part) for part in rel_path.replace("\\", "/").split("/"))
    url = f"{base}{quote(addon_id)}/{path}"
    # A content token makes every distinct file version its own CDN cache entry,
    # so a fresh manifest never pairs with a stale cached file.
    if token and base.lower().startswith(("http://", "https://")):
        url = f"{url}?v={quote(token)}"
    return url


# --------------------------------------------------------------------------- diff


def diff_manifests(old: dict[str, Any] | None, new: dict[str, Any]) -> dict[str, Any]:
    """Compare two manifests at the addon level (used by the publisher preview)."""
    old_map = {a["id"]: a for a in (old or {}).get("addons", [])}
    new_map = {a["id"]: a for a in new.get("addons", [])}
    added, updated, removed, unchanged = [], [], [], []
    for addon_id, entry in new_map.items():
        previous = old_map.get(addon_id)
        if previous is None:
            added.append(_brief(entry))
        elif previous.get("hash") != entry.get("hash"):
            updated.append(
                {
                    **_brief(entry),
                    "previousVersion": previous.get("version", ""),
                    "versionChanged": previous.get("version") != entry.get("version"),
                }
            )
        else:
            unchanged.append(_brief(entry))
    for addon_id, entry in old_map.items():
        if addon_id not in new_map:
            removed.append(_brief(entry))
    changed = bool(added or updated or removed)
    return {
        "changed": changed,
        "added": added,
        "updated": updated,
        "removed": removed,
        "unchanged": unchanged,
        "needsPublish": changed,
    }


def _brief(entry: dict[str, Any]) -> dict[str, Any]:
    return {
        "id": entry["id"],
        "title": entry.get("title", entry["id"]),
        "version": entry.get("version", ""),
        "size": entry.get("size", 0),
        "fileCount": entry.get("fileCount", len(entry.get("files", []))),
    }


def sort_addons(addons: list[dict[str, Any]]) -> list[dict[str, Any]]:
    return sorted(addons, key=lambda a: (a.get("title") or a["id"]).lower())


def needs_update(installed_version: str, remote: dict[str, Any]) -> bool:
    return compare_versions(remote.get("version"), installed_version) > 0
