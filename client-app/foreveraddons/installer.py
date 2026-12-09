"""Install / update / remove addons, with backups and a managed-state file."""

from __future__ import annotations

import os
import re
import shutil
import uuid
import zipfile
from datetime import datetime
from pathlib import Path
from typing import Any

from . import paths
from .addons import find_toc, hash_addon_dir, iter_addon_files
from .httpclient import FetchError, download_file
from .jobs import Job
from .manifest import addon_file_url
from .toc import Toc
from .util import (
    atomic_write_text,
    canonical_json,
    now_iso,
    read_json,
    rmtree_force,
    safe_rel_path,
)

STATUS_NOT_INSTALLED = "not-installed"
STATUS_UP_TO_DATE = "up-to-date"
STATUS_UPDATE = "update"
STATUS_MODIFIED = "modified"
STATUS_EXTERNAL = "external"
STATUS_EXTERNAL_MATCH = "external-match"

STATUS_LABELS = {
    STATUS_NOT_INSTALLED: "Not installed",
    STATUS_UP_TO_DATE: "Up to date",
    STATUS_UPDATE: "Update available",
    STATUS_MODIFIED: "Modified locally",
    STATUS_EXTERNAL: "Installed (not managed)",
    STATUS_EXTERNAL_MATCH: "Installed (can be managed)",
}

STATE_SCHEMA = 1


class InstallError(Exception):
    """A human readable failure the UI can show as-is."""


def _safe_component(text: str) -> str:
    return re.sub(r"[^A-Za-z0-9._-]+", "_", text).strip("_") or "addon"


class Installer:
    def __init__(self, addons_dir: Path | None, manifest_url: str, *, state_role: str = "client"):
        self.addons_dir = addons_dir
        self.manifest_url = manifest_url
        self.state_path = paths.state_file(state_role)

    # ------------------------------------------------------------------ state

    def load_state(self) -> dict[str, Any]:
        data = read_json(self.state_path, None)
        if not isinstance(data, dict) or data.get("schema") != STATE_SCHEMA:
            return {"schema": STATE_SCHEMA, "addons": {}}
        if not isinstance(data.get("addons"), dict):
            data["addons"] = {}
        return data

    def save_state(self, state: dict[str, Any]) -> None:
        atomic_write_text(self.state_path, canonical_json(state))

    # ------------------------------------------------------------------ status

    def _status(self, addon: dict[str, Any], entry: dict[str, Any] | None,
                local_hash: str | None) -> str:
        if local_hash is None:
            return STATUS_NOT_INSTALLED
        if not entry:
            return STATUS_EXTERNAL_MATCH if local_hash == addon.get("hash") else STATUS_EXTERNAL
        if local_hash != entry.get("hash"):
            return STATUS_MODIFIED
        if local_hash == addon.get("hash"):
            return STATUS_UP_TO_DATE
        return STATUS_UPDATE

    def status_for(self, addon: dict[str, Any]) -> str:
        info = self.local_info(addon["id"])
        entry = self.load_state()["addons"].get(addon["id"])
        return self._status(addon, entry, info["hash"])

    def local_info(self, addon_id: str) -> dict[str, Any]:
        if not self.addons_dir:
            return {"installed": False, "hash": None, "version": "", "files": 0}
        folder = self.addons_dir / addon_id
        if not folder.is_dir():
            return {"installed": False, "hash": None, "version": "", "files": 0}
        try:
            digest, files = hash_addon_dir(folder)
        except OSError:
            return {"installed": True, "hash": None, "version": "", "files": 0}
        version = ""
        toc_path = find_toc(folder)
        if toc_path:
            try:
                version = Toc.load(toc_path).version
            except OSError:
                version = ""
        return {"installed": True, "hash": digest, "version": version, "files": len(files)}

    def overview(self, manifest: dict[str, Any]) -> dict[str, Any]:
        state = self.load_state()
        entries = state["addons"]
        addons: list[dict[str, Any]] = []
        known: set[str] = set()

        for addon in manifest.get("addons", []):
            addon_id = addon["id"]
            known.add(addon_id.lower())
            info = self.local_info(addon_id)
            entry = entries.get(addon_id)
            status = self._status(addon, entry, info["hash"])
            addons.append(
                {
                    "id": addon_id,
                    "title": addon.get("title") or addon_id,
                    "version": addon.get("version", "0.0.0"),
                    "author": addon.get("author", ""),
                    "notes": addon.get("notes", ""),
                    "interface": addon.get("interface", 0),
                    "gameType": addon.get("gameType", ""),
                    "size": addon.get("size", 0),
                    "fileCount": addon.get("fileCount", 0),
                    "hash": addon.get("hash", ""),
                    "status": status,
                    "statusLabel": STATUS_LABELS.get(status, status),
                    "localVersion": info["version"],
                    "localHash": info["hash"],
                    "managed": bool(entry),
                    "installedAt": (entry or {}).get("installedAt"),
                }
            )

        extras: list[dict[str, Any]] = []
        if self.addons_dir and self.addons_dir.is_dir():
            for child in sorted(self.addons_dir.iterdir(), key=lambda p: p.name.lower()):
                if not child.is_dir() or child.name.startswith("."):
                    continue
                if child.name.lower() in known:
                    continue
                toc_path = find_toc(child)
                if not toc_path:
                    continue
                try:
                    toc = Toc.load(toc_path)
                    version = toc.version
                    title = toc.title
                except OSError:
                    version, title = "", child.name
                extras.append(
                    {"id": child.name, "title": title, "version": version, "folder": child.name}
                )

        counts = {"total": len(addons), "upToDate": 0, "updates": 0, "notInstalled": 0, "other": 0}
        for item in addons:
            if item["status"] == STATUS_UP_TO_DATE:
                counts["upToDate"] += 1
            elif item["status"] == STATUS_UPDATE:
                counts["updates"] += 1
            elif item["status"] == STATUS_NOT_INSTALLED:
                counts["notInstalled"] += 1
            else:
                counts["other"] += 1

        return {
            "addons": addons,
            "unmanaged": extras,
            "counts": counts,
            "addonsDir": str(self.addons_dir) if self.addons_dir else "",
            "addonsDirExists": bool(self.addons_dir and self.addons_dir.is_dir()),
        }

    # ------------------------------------------------------------------ backups

    def backup_folder(self, folder: Path) -> Path:
        backups = paths.backups_dir()
        stamp = datetime.now().strftime("%Y%m%d-%H%M%S")
        version = ""
        toc_path = find_toc(folder)
        if toc_path:
            try:
                version = Toc.load(toc_path).version
            except OSError:
                version = ""
        name = f"{_safe_component(folder.name)}__{_safe_component(version or 'unknown')}__{stamp}.zip"
        dest = backups / name
        counter = 1
        while dest.exists():
            dest = backups / name.replace(".zip", f"-{counter}.zip")
            counter += 1
        with zipfile.ZipFile(dest, "w", zipfile.ZIP_DEFLATED) as archive:
            for root, dirs, files in os.walk(folder):
                dirs[:] = [d for d in dirs if d not in (".git", "__pycache__")]
                for filename in files:
                    source = Path(root) / filename
                    arcname = f"{folder.name}/{source.relative_to(folder).as_posix()}"
                    try:
                        archive.write(source, arcname)
                    except OSError:
                        continue
        return dest

    def list_backups(self) -> list[dict[str, Any]]:
        backups = paths.backups_dir()
        items: list[dict[str, Any]] = []
        for path in sorted(backups.glob("*.zip"), key=lambda p: p.stat().st_mtime, reverse=True):
            stem = path.stem
            parts = stem.split("__")
            addon_id = parts[0] if parts else stem
            version = parts[1] if len(parts) > 1 else ""
            stamp = parts[2] if len(parts) > 2 else ""
            try:
                created = datetime.strptime(stamp.split("-")[0] + stamp.split("-")[1], "%Y%m%d%H%M%S")
                created_text = created.strftime("%Y-%m-%d %H:%M")
            except (ValueError, IndexError):
                created_text = datetime.fromtimestamp(path.stat().st_mtime).strftime("%Y-%m-%d %H:%M")
            items.append(
                {
                    "name": path.name,
                    "addonId": addon_id,
                    "version": version,
                    "created": created_text,
                    "size": path.stat().st_size,
                }
            )
        return items

    def prune_backups(self, keep: int) -> None:
        if keep <= 0:
            return
        by_addon: dict[str, list[Path]] = {}
        for path in paths.backups_dir().glob("*.zip"):
            addon_id = path.stem.split("__")[0]
            by_addon.setdefault(addon_id, []).append(path)
        for group in by_addon.values():
            group.sort(key=lambda p: p.stat().st_mtime, reverse=True)
            for stale in group[keep:]:
                try:
                    stale.unlink()
                except OSError:
                    pass

    def restore_backup(self, name: str) -> dict[str, Any]:
        if not self.addons_dir:
            raise InstallError("Choose your AddOns folder first.")
        safe_name = Path(name).name
        archive_path = paths.backups_dir() / safe_name
        if not archive_path.is_file():
            raise InstallError(f"Backup not found: {safe_name}")
        try:
            archive = zipfile.ZipFile(archive_path)
        except zipfile.BadZipFile:
            raise InstallError("That backup file is damaged.") from None
        with archive:
            members = archive.namelist()
            if not members:
                raise InstallError("That backup is empty.")
            root = members[0].split("/")[0]
            if not root:
                raise InstallError("That backup has an unexpected layout.")
            target = self.addons_dir / root
            if target.exists():
                self.backup_folder(target)
                rmtree_force(target)
            for member in members:
                rel = safe_rel_path(member)
                if not rel.startswith(root + "/") and rel != root:
                    raise InstallError(f"Backup contains an unsafe path: {member}")
                destination = self.addons_dir / Path(rel)
                if member.endswith("/"):
                    destination.mkdir(parents=True, exist_ok=True)
                    continue
                destination.parent.mkdir(parents=True, exist_ok=True)
                with archive.open(member) as source, open(destination, "wb") as sink:
                    shutil.copyfileobj(source, sink)

        info = self.local_info(root)
        state = self.load_state()
        toc_path = find_toc(self.addons_dir / root)
        version = Toc.load(toc_path).version if toc_path else ""
        state["addons"][root] = {
            "version": version,
            "hash": info["hash"],
            "installedAt": now_iso(),
            "restoredFrom": safe_name,
        }
        self.save_state(state)
        return {"id": root, "version": version, "hash": info["hash"]}

    # ------------------------------------------------------------------ install

    def install(
        self,
        addons: list[dict[str, Any]],
        *,
        job: Job | None = None,
        adopt: bool = False,
    ) -> list[dict[str, Any]]:
        if not self.addons_dir:
            raise InstallError("Choose your AddOns folder first.")
        self.addons_dir.mkdir(parents=True, exist_ok=True)
        state = self.load_state()

        if adopt:
            results = []
            for addon in addons:
                info = self.local_info(addon["id"])
                if info["hash"] != addon.get("hash"):
                    raise InstallError(
                        f"{addon['id']}: files on disk do not match the manifest, cannot adopt."
                    )
                state["addons"][addon["id"]] = {
                    "version": addon.get("version", ""),
                    "hash": addon["hash"],
                    "installedAt": now_iso(),
                }
                results.append({"id": addon["id"], "version": addon.get("version", ""), "adopted": True})
                if job:
                    job.note(f"Now managing {addon['id']} {addon.get('version', '')}")
            self.save_state(state)
            return results

        total_bytes = sum(int(a.get("size") or 0) for a in addons) or 1
        done_bytes = 0
        results: list[dict[str, Any]] = []
        tmp_root = paths.tmp_dir() / f"install-{uuid.uuid4().hex[:8]}"
        staging_root = tmp_root / "staging"
        old_root = tmp_root / "old"
        staging_root.mkdir(parents=True, exist_ok=True)
        old_root.mkdir(parents=True, exist_ok=True)

        try:
            for addon in addons:
                addon_id = addon["id"]
                if job:
                    job.note(f"Downloading {addon.get('title') or addon_id} {addon.get('version', '')}")
                staging = staging_root / addon_id
                for item in addon["files"]:
                    rel = safe_rel_path(item["path"])
                    destination = staging / Path(rel)
                    url = addon_file_url(
                        self.manifest_url, addon_id, rel, token=str(addon.get("hash", ""))[:12]
                    )
                    base = done_bytes
                    size = int(item.get("size") or 0)

                    def on_progress(fraction: float, _url: str, base=base, size=size) -> None:
                        if job:
                            overall = (base + fraction * size) / total_bytes
                            job.report(min(0.99, overall))

                    try:
                        download_file(
                            url,
                            destination,
                            expected_sha256=item.get("sha256"),
                            on_progress=on_progress if job else None,
                        )
                    except FetchError as exc:
                        if "Checksum mismatch" in str(exc):
                            raise InstallError(
                                f"{addon_id}: the files on the server do not match the addon "
                                "list yet (the list is probably a few minutes old). "
                                "Press 'Check for updates' and try again."
                            ) from None
                        raise InstallError(f"{addon_id}: {exc}") from None
                    done_bytes += size

                target = self.addons_dir / addon_id
                backup = None
                if target.exists():
                    backup = self.backup_folder(target)
                    if job:
                        job.note(f"Backed up existing {addon_id} ({backup.name})")
                old = old_root / addon_id
                moved = False
                if target.exists():
                    shutil.move(str(target), str(old))
                    moved = True
                try:
                    shutil.copytree(staging, target)
                except Exception:
                    shutil.rmtree(target, ignore_errors=True)
                    if moved and old.exists():
                        shutil.move(str(old), str(target))
                    raise
                if moved:
                    shutil.rmtree(old, ignore_errors=True)

                state["addons"][addon_id] = {
                    "version": addon.get("version", ""),
                    "hash": addon.get("hash", ""),
                    "installedAt": now_iso(),
                    "files": len(addon.get("files", [])),
                }
                self.save_state(state)
                results.append(
                    {
                        "id": addon_id,
                        "version": addon.get("version", ""),
                        "backup": backup.name if backup else None,
                    }
                )
                if job:
                    job.note(f"Installed {addon_id} {addon.get('version', '')}")
        finally:
            shutil.rmtree(tmp_root, ignore_errors=True)

        if job:
            job.report(1.0, "All addons installed")
        return results

    def uninstall(self, addon_ids: list[str], *, job: Job | None = None) -> list[str]:
        if not self.addons_dir:
            raise InstallError("Choose your AddOns folder first.")
        state = self.load_state()
        removed: list[str] = []
        for addon_id in addon_ids:
            folder = self.addons_dir / addon_id
            if folder.is_dir():
                backup = self.backup_folder(folder)
                rmtree_force(folder)
                if job:
                    job.note(f"Removed {addon_id} (backup {backup.name})")
            else:
                if job:
                    job.note(f"{addon_id} was not installed")
            state["addons"].pop(addon_id, None)
            removed.append(addon_id)
        self.save_state(state)
        return removed

    # ------------------------------------------------------------------ verify

    def verify(self, addon: dict[str, Any]) -> dict[str, Any]:
        info = self.local_info(addon["id"])
        if info["hash"] is None:
            return {"id": addon["id"], "ok": False, "reason": "not installed"}
        if info["hash"] == addon.get("hash"):
            return {"id": addon["id"], "ok": True, "reason": "matches published files"}
        return {"id": addon["id"], "ok": False, "reason": "files differ from published version"}
