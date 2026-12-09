"""Client app backend: install and keep addons up to date."""

from __future__ import annotations

import sys
from pathlib import Path
from typing import Any
from urllib.parse import urlsplit

from .. import __version__, fsbrowse, project
from ..config import Config
from ..detect import detect_addons_dirs, resolve_addons_dir, validate_addons_dir
from ..httpclient import FetchError, cache_busted, fetch_json
from ..installer import InstallError, Installer
from ..jobs import Job, JobManager
from ..manifest import ManifestError, validate_manifest
from ..runtime import Application
from ..server import ApiError
from ..util import atomic_write_text, canonical_json, now_iso, read_json

CACHE_VERSION = 1


class ClientApp(Application):
    role = "client"
    title = "Forever Addons"
    window_size = (1340, 920)

    def __init__(self) -> None:
        super().__init__()
        self.config = Config.load(self.role)
        self.jobs = JobManager()

    # ------------------------------------------------------------------ routing

    def register(self) -> None:
        r = self.router
        r.get("/api/state", self.api_state)
        r.get("/api/addon", self.api_addon)
        r.get("/api/jobs", self.api_jobs)
        r.get("/api/backups", self.api_backups)
        r.post("/api/settings", self.api_settings)
        r.post("/api/detect", self.api_detect)
        r.post("/api/refresh", self.api_refresh)
        r.post("/api/install", self.api_install)
        r.post("/api/adopt", self.api_adopt)
        r.post("/api/uninstall", self.api_uninstall)
        r.post("/api/backup/restore", self.api_restore)
        r.post("/api/backup/delete", self.api_delete_backup)
        r.post("/api/open", self.api_open)
        r.get("/api/fs/list", fsbrowse.handler)
        r.post("/api/cache/clear", self.api_clear_cache)

    # ------------------------------------------------------------------ cache

    @property
    def _cache_path(self) -> Path:
        from .. import paths

        return paths.cache_dir() / "manifest-cache.json"

    def _read_cache(self) -> dict[str, Any] | None:
        data = read_json(self._cache_path, None)
        if not isinstance(data, dict) or data.get("version") != CACHE_VERSION:
            return None
        if not isinstance(data.get("manifest"), dict):
            return None
        return data

    def _write_cache(self, manifest: dict[str, Any], source_url: str) -> None:
        payload = {
            "version": CACHE_VERSION,
            "fetchedAt": now_iso(),
            "sourceUrl": source_url,
            "manifest": manifest,
        }
        atomic_write_text(self._cache_path, canonical_json(payload))

    # ------------------------------------------------------------------ helpers

    def _installer(self) -> Installer:
        return Installer(self.config.addons_dir, self.config.manifest_url)

    def _manifest(self) -> dict[str, Any] | None:
        cache = self._read_cache()
        return cache["manifest"] if cache else None

    def _last_good_url(self) -> str | None:
        """The mirror that worked last time, tried first next time."""
        cache = self._read_cache() or {}
        value = str(cache.get("sourceUrl") or "").strip()
        return value or None

    def _require_manifest(self) -> dict[str, Any]:
        manifest = self._manifest()
        if not manifest:
            raise ApiError(
                "No addon list yet. Press 'Check for updates' to download it.", status=409
            )
        return manifest

    def _overview(self) -> dict[str, Any]:
        manifest = self._manifest()
        cache = self._read_cache() or {}
        installer = self._installer()
        if manifest:
            data = installer.overview(manifest)
        else:
            data = {
                "addons": [],
                "unmanaged": [],
                "counts": {"total": 0, "upToDate": 0, "updates": 0, "notInstalled": 0, "other": 0},
                "addonsDir": str(self.config.addons_dir or ""),
                "addonsDirExists": bool(self.config.addons_dir and self.config.addons_dir.is_dir()),
            }
        data.update(
            {
                "appVersion": __version__,
                "platform": sys.platform,
                "manifestUrl": self.config.manifest_url,
                "manifestExists": bool(manifest),
                "manifestFetchedAt": cache.get("fetchedAt"),
                "manifestSource": cache.get("sourceUrl"),
                "manifestGenerated": (manifest or {}).get("generated"),
                "manifestName": (manifest or {}).get("name", "Forever Addons"),
                "manifestRepository": (manifest or {}).get("repository", project.REPO_URL),
                "settings": self.config.data,
                "needsAddonsDir": not bool(self.config.addons_dir),
                "backups": Installer(self.config.addons_dir, self.config.manifest_url).list_backups()[:60],
                "recentJobs": self.jobs.recent(5),
            }
        )
        return data

    # ------------------------------------------------------------------ endpoints

    def api_state(self, _query, _body):
        return self._overview()

    def api_settings(self, _query, body):
        body = body or {}
        if "addonsDir" in body:
            raw = str(body.get("addonsDir") or "").strip()
            if raw:
                resolved = resolve_addons_dir(Path(raw))
                if not resolved.is_dir():
                    raise ApiError(f"Folder does not exist: {raw}")
                info = validate_addons_dir(resolved)
                self.config.data["addonsDir"] = str(resolved)
                self.config.data["addonsDirHint"] = info.get("hint", "")
            else:
                self.config.data["addonsDir"] = ""
        if "manifestUrl" in body:
            url = str(body.get("manifestUrl") or "").strip()
            if url and not url.lower().startswith(("http://", "https://", "file://")):
                raise ApiError("The addon list address must start with https://")
            self.config.data["manifestUrl"] = url or project.MANIFEST_URL
        for key in ("autoCheck", "checkIntervalMinutes", "keepBackups"):
            if key in body:
                self.config.data[key] = body[key]
        self.config.save()
        return self._overview()

    def api_detect(self, _query, _body):
        candidates = detect_addons_dirs()
        return {
            "candidates": candidates,
            "current": str(self.config.addons_dir or ""),
        }

    def api_refresh(self, _query, _body):
        url = self.config.manifest_url

        def work(job: Job) -> dict[str, Any]:
            job.note(f"Checking {url}")
            job.report(0.15)
            manifest, used_url, errors = _fetch_manifest(
                url, job, preferred=self._last_good_url()
            )
            job.report(0.75, "Reading addon list...")
            self._write_cache(manifest, used_url)
            job.report(1.0, "Addon list updated")
            return {
                "count": len(manifest.get("addons", [])),
                "fetchedAt": now_iso(),
                "generated": manifest.get("generated"),
                "sourceUrl": used_url,
                "warnings": errors,
            }

        return {"jobId": self.jobs.start("refresh", "Checking for updates", work).id}

    def api_addon(self, query, _body):
        addon_id = query.get("id", "")
        manifest = self._require_manifest()
        addon = next((a for a in manifest.get("addons", []) if a["id"] == addon_id), None)
        if addon is None:
            raise ApiError(f"{addon_id} is not in the addon list.", status=404)
        installer = self._installer()
        info = installer.local_info(addon_id)
        local_files: dict[str, str] = {}
        if info["installed"] and self.config.addons_dir:
            folder = self.config.addons_dir / addon_id
            from ..addons import describe_addon_files

            try:
                local_files = {
                    entry["path"]: entry["sha256"] for entry in describe_addon_files(folder)
                }
            except OSError:
                local_files = {}
        files = []
        for item in addon.get("files", []):
            local = local_files.get(item["path"])
            files.append(
                {
                    **item,
                    "localState": "missing" if local is None else ("same" if local == item["sha256"] else "different"),
                }
            )
        extra = sorted(set(local_files) - {item["path"] for item in addon.get("files", [])})
        status = installer.status_for(addon)
        entry = installer.load_state()["addons"].get(addon_id) or {}
        return {
            "addon": addon,
            "status": status,
            "localVersion": info["version"],
            "localHash": info["hash"],
            "installed": info["installed"],
            "files": files,
            "extraFiles": extra,
            "installedAt": entry.get("installedAt"),
        }

    def api_install(self, _query, body):
        body = body or {}
        manifest = self._require_manifest()
        addon_ids = body.get("ids")
        adopt = bool(body.get("adopt"))
        if addon_ids:
            wanted = [str(i) for i in addon_ids]
            addons = [a for a in manifest.get("addons", []) if a["id"] in wanted]
            missing = set(wanted) - {a["id"] for a in addons}
            if missing:
                raise ApiError(f"Not in the addon list: {', '.join(sorted(missing))}")
        else:
            addons = list(manifest.get("addons", []))

        if not addons:
            raise ApiError("Nothing to install.")

        installer = self._installer()
        keep = int(self.config.get("keepBackups", 10) or 10)
        title = (
            f"Managing {len(addons)} addon(s)"
            if adopt
            else f"Installing {len(addons)} addon(s)"
        )

        def work(job: Job) -> dict[str, Any]:
            try:
                results = installer.install(addons, job=job, adopt=adopt)
            except InstallError as exc:
                if adopt or "do not match the addon list" not in str(exc):
                    raise
                # The manifest we had is older than the files on the server.
                # Re-fetch once and retry before bothering the user.
                job.note("Addon list was out of date - refreshing and retrying...")
                fresh_manifest, used_url, _errors = _fetch_manifest(
                    self.config.manifest_url, job, preferred=self._last_good_url()
                )
                self._write_cache(fresh_manifest, used_url)
                wanted = {a["id"] for a in addons}
                fresh = [a for a in fresh_manifest.get("addons", []) if a["id"] in wanted]
                if not fresh:
                    raise
                retry = Installer(self.config.addons_dir, self.config.manifest_url)
                results = retry.install(fresh, job=job, adopt=False)
            installer.prune_backups(keep)
            return {"count": len(results), "addons": results}

        return {"jobId": self.jobs.start("install", title, work).id}

    def api_adopt(self, _query, body):
        body = body or {}
        manifest = self._require_manifest()
        ids = [str(i) for i in (body.get("ids") or [])]
        addons = [a for a in manifest.get("addons", []) if a["id"] in ids]
        if not addons:
            raise ApiError("Nothing to manage.")
        installer = self._installer()

        def work(job: Job) -> dict[str, Any]:
            return {"addons": installer.install(addons, job=job, adopt=True)}

        return {"jobId": self.jobs.start("adopt", "Adding to managed addons", work).id}

    def api_uninstall(self, _query, body):
        body = body or {}
        ids = [str(i) for i in (body.get("ids") or [])]
        if not ids:
            raise ApiError("Nothing to remove.")
        installer = self._installer()

        def work(job: Job) -> dict[str, Any]:
            removed = installer.uninstall(ids, job=job)
            return {"removed": removed}

        return {"jobId": self.jobs.start("uninstall", f"Removing {len(ids)} addon(s)", work).id}

    def api_backups(self, _query, _body):
        installer = self._installer()
        return {"backups": installer.list_backups()}

    def api_restore(self, _query, body):
        body = body or {}
        name = str(body.get("name") or "")
        if not name:
            raise ApiError("No backup selected.")
        installer = self._installer()

        def work(job: Job) -> dict[str, Any]:
            job.note(f"Restoring {name}")
            result = installer.restore_backup(name)
            job.report(1.0, "Restored")
            return result

        return {"jobId": self.jobs.start("restore", "Restoring backup", work).id}

    def api_delete_backup(self, _query, body):
        body = body or {}
        name = Path(str(body.get("name") or "")).name
        if not name:
            raise ApiError("No backup selected.")
        from .. import paths

        target = paths.backups_dir() / name
        if not target.is_file():
            raise ApiError("That backup no longer exists.", status=404)
        target.unlink()
        return {"ok": True}

    def api_open(self, _query, body):
        body = body or {}
        kind = str(body.get("kind") or "")
        from ..browser import reveal_in_explorer

        if kind == "addons" and self.config.addons_dir:
            reveal_in_explorer(self.config.addons_dir)
            return {"ok": True}
        if kind == "backups":
            from .. import paths

            reveal_in_explorer(paths.backups_dir())
            return {"ok": True}
        if kind == "logs":
            from .. import paths

            reveal_in_explorer(paths.logs_dir())
            return {"ok": True}
        raise ApiError("Nothing to open.")

    def api_clear_cache(self, _query, _body):
        try:
            self._cache_path.unlink(missing_ok=True)
        except OSError:
            pass
        return {"ok": True}

    def api_jobs(self, query, _body):
        job_id = query.get("id", "")
        if job_id:
            snapshot = self.jobs.get(job_id)
            if snapshot is None:
                raise ApiError("Job not found.", status=404)
            return snapshot
        return {"jobs": self.jobs.recent(10)}


# --------------------------------------------------------------------------- fetching


def _mirror_variants(url: str) -> list[str]:
    """The same manifest on the other hosts, for networks that block one of them."""
    parsed = urlsplit(url)
    parts = [part for part in parsed.path.split("/") if part]
    host = (parsed.netloc or "").lower()
    owner = repo = branch = ""
    rest = ""
    if host == "raw.githubusercontent.com" and len(parts) >= 4:
        owner, repo, branch, rest = parts[0], parts[1], parts[2], "/".join(parts[3:])
    elif host == "cdn.jsdelivr.net" and len(parts) >= 4 and parts[0] == "gh":
        owner = parts[1]
        repo, _, branch = parts[2].partition("@")
        rest = "/".join(parts[3:])
        branch = branch or project.GITHUB_BRANCH
    elif host == "raw.githack.com" and len(parts) >= 4:
        owner, repo, branch, rest = parts[0], parts[1], parts[2], "/".join(parts[3:])
    if not (owner and repo and branch and rest):
        return []
    return [
        f"https://raw.githubusercontent.com/{owner}/{repo}/{branch}/{rest}",
        f"https://cdn.jsdelivr.net/gh/{owner}/{repo}@{branch}/{rest}",
        f"https://raw.githack.com/{owner}/{repo}/{branch}/{rest}",
    ]


def _fallback_urls(url: str) -> list[str]:
    """Alternate mirrors for a GitHub-hosted manifest, skipping the one asked for."""
    variants = _mirror_variants(url)
    if not variants:
        if url == project.MANIFEST_URL:
            variants = [project.MANIFEST_URL_FALLBACK, project.MANIFEST_URL_FALLBACK_2]
        else:
            return []
    return [candidate for candidate in variants if candidate != url]


def _fetch_manifest(
    url: str, job: Job, preferred: str | None = None
) -> tuple[dict[str, Any], str, list[str]]:
    """Try the configured URL, the last host that worked, then the mirrors."""
    errors: list[str] = []
    attempts: list[str] = []
    for candidate in (preferred, url, *_fallback_urls(url)):
        if candidate and candidate not in attempts:
            attempts.append(candidate)

    for index, candidate in enumerate(attempts):
        if index:
            job.note(f"Trying mirror: {candidate}")
        try:
            data = fetch_json(cache_busted(candidate), retries=1, timeout=15)
        except FetchError as exc:
            errors.append(f"{candidate}: {exc}")
            job.note(f"  failed: {exc}")
            continue
        try:
            manifest = validate_manifest(data)
        except ManifestError as exc:
            errors.append(f"{candidate}: {exc}")
            job.note(f"  invalid: {exc}")
            continue
        return manifest, candidate, errors

    raise ApiError(
        "Could not download the addon list.\n" + "\n".join(errors[:4]), status=502
    )
