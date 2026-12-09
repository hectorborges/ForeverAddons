"""Publisher app backend: edit addons in your repo and push them out."""

from __future__ import annotations

import hashlib
import os
import re
import shutil
from collections import OrderedDict
from pathlib import Path
from typing import Any

from .. import __version__, fsbrowse, gitrepo, project
from ..addons import addon_files, describe_addon_files, discover_addon_dirs, find_toc
from ..browser import reveal_in_explorer
from ..config import Config
from ..detect import detect_addons_dirs, resolve_addons_dir
from ..jobs import Job, JobManager
from ..manifest import (
    MANIFEST_FILENAME,
    ManifestError,
    build_manifest,
    diff_manifests,
    load_manifest,
    manifest_text,
    private_ids,
    set_private,
)
from ..runtime import Application
from ..server import ApiError
from ..toc import HEADER_ORDER, Toc
from ..util import (
    aggregate_hash,
    atomic_write_text,
    bump_version,
    now_iso,
    rmtree_force,
    safe_rel_path,
)

ID_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9 _.-]{0,63}$")
FOLDER_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9_]{0,63}$")


class PublisherApp(Application):
    role = "publisher"
    title = "Forever Addons Publisher"
    window_size = (1460, 960)

    def __init__(self) -> None:
        super().__init__()
        self.config = Config.load(self.role)
        self.jobs = JobManager()
        # addon id -> (signature, info); avoids re-hashing on every poll
        self._source_cache: dict[str, tuple[str, dict[str, Any]]] = {}
        self._suggestion: dict[str, Any] | None = None

    # ------------------------------------------------------------------ routing

    def register(self) -> None:
        r = self.router
        r.get("/api/state", self.api_state)
        r.get("/api/addon", self.api_addon)
        r.get("/api/manifest/preview", self.api_preview)
        r.get("/api/jobs", self.api_jobs)
        r.get("/api/git/log", self.api_git_log)
        r.get("/api/source/status", self.api_source_status)
        r.get("/api/source/addons", self.api_source_addons)
        r.post("/api/settings", self.api_settings)
        r.post("/api/addon/save", self.api_addon_save)
        r.post("/api/addon/bump", self.api_addon_bump)
        r.post("/api/addon/create", self.api_addon_create)
        r.post("/api/addon/delete", self.api_addon_delete)
        r.post("/api/addon/private", self.api_addon_private)
        r.post("/api/addon/sync", self.api_sync)
        r.post("/api/source/detect", self.api_source_detect)
        r.post("/api/publish", self.api_publish)
        r.post("/api/git/pull", self.api_git_pull)
        r.post("/api/repo/clone", self.api_clone)
        r.post("/api/repo/setup", self.api_setup)
        r.post("/api/open", self.api_open)
        r.get("/api/fs/list", fsbrowse.handler)
        r.post("/api/suggest", self.api_suggest)

    # ------------------------------------------------------------------ helpers

    def _repo(self) -> Path:
        repo = self.config.repo_path
        if not repo or not repo.is_dir():
            raise ApiError(
                "Pick the folder that holds your addons first (a clone of "
                f"{project.REPO_URL}).",
                status=409,
            )
        return repo

    def _addon(self, addon_id: str) -> tuple[Path, Toc]:
        repo = self._repo()
        if not isinstance(addon_id, str) or not ID_RE.match(addon_id):
            raise ApiError("That addon name is not valid.")
        folder = repo / addon_id
        toc_path = find_toc(folder) if folder.is_dir() else None
        if not folder.is_dir() or not toc_path:
            raise ApiError(f"Addon {addon_id} was not found in the repository.", status=404)
        return folder, Toc.load(toc_path)

    def _published(self) -> tuple[dict[str, Any], dict[str, Any]]:
        repo = self.config.repo_path
        meta: dict[str, Any] = {"exists": False, "generated": None, "count": 0, "error": None}
        if not repo or not repo.is_dir():
            return {}, meta
        path = repo / MANIFEST_FILENAME
        if not path.is_file():
            return {}, meta
        try:
            data = load_manifest(path)
        except ManifestError as exc:
            meta["error"] = str(exc)
            return {}, meta
        meta.update(
            {"exists": True, "generated": data.get("generated"), "count": len(data.get("addons", []))}
        )
        return {a["id"]: a for a in data.get("addons", [])}, meta

    def _dirty_ids(self) -> set[str]:
        repo = self.config.repo_path
        if not repo or not gitrepo.is_repo(repo):
            return set()
        try:
            status = gitrepo.status(repo)
        except gitrepo.GitError:
            return set()
        dirty = set()
        for change in status.get("changes", []):
            head = change["path"].replace("\\", "/").split("/")[0]
            if head:
                dirty.add(head.lower())
        return dirty

    # ------------------------------------------------------------------ source folder

    def _source_dir(self) -> Path | None:
        raw = str(self.config.data.get("sourceDir") or "").strip()
        if not raw:
            return None
        path = Path(raw)
        return path if path.is_dir() else None

    def _source_signature(self, folder: Path) -> str:
        """Cheap fingerprint of an addon folder (names + sizes + mtimes)."""
        parts: list[str] = []
        try:
            for path in addon_files(folder):
                stat = path.stat()
                parts.append(
                    f"{path.relative_to(folder).as_posix()}|{stat.st_size}|{stat.st_mtime_ns}"
                )
        except OSError:
            return ""
        return hashlib.sha1("\n".join(parts).encode("utf-8")).hexdigest()

    def _source_info(self, addon_id: str) -> dict[str, Any]:
        source = self._source_dir()
        if not source:
            return {"state": "off", "version": "", "hash": "", "fileCount": 0, "size": 0}
        folder = source / addon_id
        if not folder.is_dir():
            return {"state": "missing", "version": "", "hash": "", "fileCount": 0, "size": 0}

        signature = self._source_signature(folder)
        cached = self._source_cache.get(addon_id)
        if cached and cached[0] == signature:
            return cached[1]

        entries = describe_addon_files(folder)
        toc_path = find_toc(folder)
        version = ""
        if toc_path:
            try:
                version = Toc.load(toc_path).version
            except OSError:
                version = ""
        info = {
            "state": "present",
            "hash": aggregate_hash(entries),
            "fileCount": len(entries),
            "size": sum(entry["size"] for entry in entries),
            "version": version,
        }
        self._source_cache[addon_id] = (signature, info)
        return info

    def _suggested_source(self) -> dict[str, Any]:
        """Cache one auto-detect scan so the first-run banner can offer a folder."""
        if self._suggestion is not None:
            return self._suggestion
        best: dict[str, Any] = {}
        try:
            candidates = detect_addons_dirs()
        except Exception:  # noqa: BLE001 - detection must never break the UI
            candidates = []
        for candidate in candidates:
            if candidate.get("addonCount"):
                best = candidate
                break
        self._suggestion = best
        return best

    def source_status(self, repo_hashes: dict[str, str] | None = None) -> dict[str, Any]:
        """Compare the addons you play with against the copies in the repo."""
        raw_configured = str(self.config.data.get("sourceDir") or "").strip()
        source = self._source_dir()
        payload: dict[str, Any] = {
            "configured": bool(raw_configured),
            "exists": bool(source),
            "sourceDir": str(source) if source else raw_configured,
            "suggested": None if raw_configured else self._suggested_source(),
            "addons": {},
        }
        if not source:
            return payload

        repo = self.config.repo_path
        folders = discover_addon_dirs(repo) if repo and repo.is_dir() else []
        hashes = dict(repo_hashes or {})
        for folder in folders:
            if folder.name not in hashes:
                try:
                    hashes[folder.name] = aggregate_hash(describe_addon_files(folder))
                except OSError:
                    continue
            info = self._source_info(folder.name)
            if info["state"] != "present":
                state = "missing"
            else:
                state = "same" if info["hash"] == hashes[folder.name] else "changed"
            payload["addons"][folder.name] = {
                "state": state,
                "version": info["version"],
                "hash": info["hash"],
                "fileCount": info["fileCount"],
                "size": info["size"],
            }
        return payload

    # ------------------------------------------------------------------ state

    def _state(self) -> dict[str, Any]:
        repo = self.config.repo_path
        repo_exists = bool(repo and repo.is_dir())
        published, manifest_meta = self._published()
        dirty = self._dirty_ids()
        git_info: dict[str, Any] = {
            "valid": False,
            "branch": "",
            "remote": "",
            "clean": True,
            "changes": [],
            "ahead": 0,
            "behind": 0,
        }
        if repo_exists and gitrepo.is_repo(repo):
            try:
                git_info = gitrepo.status(repo)
            except gitrepo.GitError as exc:
                git_info["error"] = str(exc)

        addons: list[dict[str, Any]] = []
        repo_hashes: dict[str, str] = {}
        private = private_ids(repo) if repo_exists else set()
        if repo_exists:
            for folder in discover_addon_dirs(repo):
                toc_path = find_toc(folder)
                if not toc_path:
                    continue
                try:
                    toc = Toc.load(toc_path)
                    files = describe_addon_files(folder)
                except OSError as exc:
                    addons.append(
                        {
                            "id": folder.name,
                            "title": folder.name,
                            "version": "",
                            "error": f"Could not read addon: {exc}",
                            "state": "error",
                        }
                    )
                    continue
                digest = _aggregate(files)
                repo_hashes[folder.name] = digest
                previous = published.get(folder.name)
                is_private = folder.name in private
                if is_private:
                    addon_state = "private"
                elif previous is None:
                    addon_state = "unpublished"
                elif previous.get("hash") != digest:
                    addon_state = "changed"
                else:
                    addon_state = "published"
                addons.append(
                    {
                        "id": folder.name,
                        "title": toc.title,
                        "version": toc.version or "0.0.0",
                        "author": toc.author,
                        "notes": toc.notes,
                        "interface": toc.interface,
                        "gameType": (toc.fields.get("AllowLoadGameType") or "").strip(),
                        "size": sum(f["size"] for f in files),
                        "fileCount": len(files),
                        "hash": digest,
                        "state": addon_state,
                        "private": is_private,
                        "publishedVersion": (previous or {}).get("version"),
                        "dirty": folder.name.lower() in dirty,
                        "tocFile": toc_path.name,
                    }
                )

        source = self.source_status(repo_hashes)
        for addon in addons:
            info = source["addons"].get(addon["id"]) or {}
            addon["sourceState"] = info.get("state", "off")
            addon["sourceVersion"] = info.get("version", "")

        return {
            "appVersion": __version__,
            "repoPath": str(repo) if repo else "",
            "repoExists": repo_exists,
            "isGit": bool(repo_exists and gitrepo.is_repo(repo)),
            "gitAvailable": bool(gitrepo.git_executable()),
            "git": git_info,
            "addons": addons,
            "source": source,
            "manifest": manifest_meta,
            "settings": self.config.data,
            "expectedRepoUrl": project.REPO_URL,
            "recentJobs": self.jobs.recent(6),
        }

    # ------------------------------------------------------------------ state

    def api_state(self, _query, _body):
        return self._state()

    def api_settings(self, _query, body):
        body = body or {}
        if "repoPath" in body:
            raw = str(body.get("repoPath") or "").strip()
            if raw:
                path = Path(raw)
                if not path.is_dir():
                    raise ApiError(f"Folder does not exist: {raw}")
                self.config.data["repoPath"] = str(path)
            else:
                self.config.data["repoPath"] = ""
        if "sourceDir" in body:
            raw = str(body.get("sourceDir") or "").strip()
            if raw:
                resolved = resolve_addons_dir(Path(raw))
                if not resolved.is_dir():
                    raise ApiError(f"Folder does not exist: {raw}")
                self.config.data["sourceDir"] = str(resolved)
            else:
                self.config.data["sourceDir"] = ""
            self._source_cache.clear()
        for key in ("autoBumpOnPublish", "autoBumpOnSync", "openFolderAfterPublish", "commitTemplate"):
            if key in body:
                self.config.data[key] = body[key]
        self.config.save()
        return self._state()

    def api_suggest(self, _query, _body):
        """Folders that look like a ForeverAddons checkout, for the first run."""
        candidates: list[str] = []
        seen: set[str] = set()

        def remember(path: Path | None) -> None:
            if not path:
                return
            try:
                if not path.is_dir():
                    return
                key = str(path.resolve()).lower()
            except OSError:
                return
            if key in seen:
                return
            seen.add(key)
            candidates.append(str(path.resolve()))

        env = os.environ.get("FOREVERADDONS_REPO")
        if env:
            remember(Path(env))
        remember(self.config.repo_path)
        cwd = Path.cwd()
        remember(cwd / project.GITHUB_REPO)
        remember(cwd)
        home = Path.home()
        for base in (home / "Documents", home / "Desktop", home / "source" / "repos",
                     home / "Documents" / "GitHub", home / "git", home / "dev"):
            remember(base / project.GITHUB_REPO)
            try:
                for child in sorted(base.iterdir()):
                    if child.is_dir() and discover_addon_dirs(child):
                        remember(child)
            except OSError:
                continue

        results = []
        for path in candidates:
            folder = Path(path)
            addon_count = len(discover_addon_dirs(folder))
            results.append(
                {
                    "path": path,
                    "addonCount": addon_count,
                    "isGit": gitrepo.is_repo(folder),
                    "looksRight": addon_count > 0,
                }
            )
        results.sort(key=lambda r: (r["looksRight"], r["isGit"]), reverse=True)
        return {"candidates": results[:8]}

    # ------------------------------------------------------------------ addon

    def api_addon(self, query, _body):
        addon_id = query.get("id", "")
        folder, toc = self._addon(addon_id)
        on_disk = {entry["path"]: entry for entry in describe_addon_files(folder)}
        load_files = toc.body_files()
        load_set = {name.replace("\\", "/") for name in load_files}

        files = []
        for name, entry in on_disk.items():
            files.append({**entry, "inToc": name in load_set})
        missing = sorted(name for name in load_set if name not in on_disk)
        unused = sorted(
            name for name in on_disk
            if name not in load_set and name.lower().endswith((".lua", ".xml"))
        )

        published, _meta = self._published()
        previous = published.get(addon_id)

        return {
            "id": addon_id,
            "folder": str(folder),
            "tocPath": str(find_toc(folder) or ""),
            "private": addon_id in private_ids(self._repo()),
            "fields": dict(toc.fields),
            "headerOrder": HEADER_ORDER,
            "files": files,
            "loadFiles": load_files,
            "missingFiles": missing,
            "unusedLua": unused,
            "published": previous is not None,
            "publishedVersion": (previous or {}).get("version"),
            "publishedHash": (previous or {}).get("hash"),
            "localHash": _aggregate(list(on_disk.values())),
            "issues": _issues(toc, missing, unused),
        }

    def api_addon_save(self, _query, body):
        body = body or {}
        addon_id = str(body.get("id") or "")
        folder, toc = self._addon(addon_id)
        fields = _clean_fields(body.get("fields"))
        if not fields.get("Title"):
            raise ApiError("Title cannot be empty.")
        files = body.get("files")
        if files is not None:
            if not isinstance(files, list):
                raise ApiError("File list must be a list.")
            cleaned: list[str] = []
            for item in files:
                try:
                    cleaned.append(safe_rel_path(str(item)))
                except ValueError as exc:
                    raise ApiError(f"Invalid file entry: {exc}") from None
            toc.set_files(cleaned)
        toc.save(fields)
        return {"ok": True, "version": toc.version, "addon": self.api_addon({"id": addon_id}, None)}

    def api_addon_bump(self, _query, body):
        body = body or {}
        addon_id = str(body.get("id") or "")
        level = str(body.get("level") or "patch").lower()
        if level not in ("major", "minor", "patch"):
            raise ApiError("Bump must be major, minor or patch.")
        _folder, toc = self._addon(addon_id)
        fields = dict(toc.fields)
        fields["Version"] = bump_version(fields.get("Version", "0.0.0"), level)
        toc.save(_clean_fields(fields))
        return {"ok": True, "version": fields["Version"]}

    def api_addon_create(self, _query, body):
        body = body or {}
        folder_name = str(body.get("folder") or "").strip()
        if not FOLDER_RE.match(folder_name):
            raise ApiError("Use letters, numbers and underscores for the folder name.")
        repo = self._repo()
        folder = repo / folder_name
        if folder.exists():
            raise ApiError(f"{folder_name} already exists in the repository.")
        title = str(body.get("title") or folder_name).strip() or folder_name
        version = str(body.get("version") or "1.0.0").strip()
        author = str(body.get("author") or "").strip()
        notes = str(body.get("notes") or "").strip()
        try:
            interface = int(body.get("interface") or 16001)
        except (TypeError, ValueError):
            interface = 16001

        folder.mkdir(parents=True)
        fields = OrderedDict(
            [
                ("Interface", str(interface)),
                ("Title", title),
                ("Notes", notes),
                ("Author", author),
                ("Version", version),
            ]
        )
        toc_path = folder / f"{folder_name}.toc"
        atomic_write_text(toc_path, "")  # placeholder so find_toc works
        toc = Toc.load(toc_path)
        toc.header_lines = [f"## {k}: {v}" for k, v in fields.items()] + [""]
        toc.body_lines = [f"{folder_name}.lua", ""]
        toc.save(fields)
        atomic_write_text(
            folder / f"{folder_name}.lua",
            f"-- {title}\n-- Created with Forever Addons Publisher\n\n",
        )
        if body.get("private"):
            set_private(repo, folder_name, True)
        return {"ok": True, "id": folder_name}

    def api_addon_delete(self, _query, body):
        body = body or {}
        addon_id = str(body.get("id") or "")
        if not body.get("confirm"):
            raise ApiError("Deletion needs confirmation.")
        folder, _toc = self._addon(addon_id)
        shutil.rmtree(folder)
        set_private(self._repo(), addon_id, False)
        self.log(f"Deleted addon folder {folder}")
        return {"ok": True, "id": addon_id}

    def api_addon_private(self, _query, body):
        """Mark an addon as private: it stays in the repo but is never shipped."""
        body = body or {}
        addon_id = str(body.get("id") or "")
        make_private = bool(body.get("private", True))
        repo = self._repo()
        self._addon(addon_id)  # validates the id exists
        try:
            remaining = set_private(repo, addon_id, make_private)
        except OSError as exc:
            raise ApiError(f"Could not save the setting: {exc}") from None
        self._source_cache.pop(addon_id, None)
        self.log(
            f"{'Made private' if make_private else 'Shared with players'}: {addon_id}"
        )
        return {"ok": True, "private": sorted(remaining), "state": self._state()}

    # ------------------------------------------------------------------ source folder

    def api_source_status(self, _query, _body):
        return self.source_status()

    def api_source_detect(self, _query, _body):
        candidates = detect_addons_dirs()
        return {"candidates": candidates, "current": str(self.config.data.get("sourceDir") or "")}

    def api_source_addons(self, _query, _body):
        """Addon folders in your AddOns folder that are not in the repo yet."""
        source = self._source_dir()
        if not source:
            raise ApiError("Choose the AddOns folder you play with first.", status=409)
        repo = self.config.repo_path
        in_repo = set()
        if repo and repo.is_dir():
            in_repo = {folder.name.lower() for folder in discover_addon_dirs(repo)}

        entries: list[dict[str, Any]] = []
        for folder in discover_addon_dirs(source):
            toc_path = find_toc(folder)
            if not toc_path:
                continue
            try:
                toc = Toc.load(toc_path)
            except OSError:
                continue
            entries.append(
                {
                    "id": folder.name,
                    "title": toc.title,
                    "version": toc.version,
                    "author": toc.author,
                    "notes": toc.notes,
                    "inRepo": folder.name.lower() in in_repo,
                }
            )
        entries.sort(key=lambda item: item["title"].lower())
        return {"addons": entries}

    def api_sync(self, _query, body):
        repo = self._require_repo_for_git()
        source = self._source_dir()
        if not source:
            raise ApiError(
                "Choose the AddOns folder you play with in Settings first.", status=409
            )
        body = body or {}
        ids = [str(item) for item in (body.get("ids") or [])]
        if not ids:
            raise ApiError("No addons to update.")
        publish = bool(body.get("publish", True))
        message = str(body.get("message") or "").strip()

        def work(job: Job) -> dict[str, Any]:
            return self._sync(repo, source, ids, job, publish=publish, message=message)

        title = f"Updating {len(ids)} addon(s)" if len(ids) > 1 else f"Updating {ids[0]}"
        return {"jobId": self.jobs.start("sync", title, work).id}

    def _sync(
        self,
        repo: Path,
        source: Path,
        ids: list[str],
        job: Job,
        *,
        publish: bool = True,
        message: str = "",
    ) -> dict[str, Any]:
        if not gitrepo.is_repo(repo):
            raise ApiError("The repository folder is not a git repository.", status=409)

        published, _meta = self._published()
        synced: list[str] = []
        total = max(1, len(ids))

        for index, addon_id in enumerate(ids):
            if not ID_RE.match(addon_id or ""):
                raise ApiError(f"Invalid addon name: {addon_id!r}")
            src_folder = source / addon_id
            if not src_folder.is_dir():
                raise ApiError(f"{addon_id} is not in your AddOns folder.")
            if not find_toc(src_folder):
                raise ApiError(f"{addon_id} has no .toc file, is it really an addon?")

            job.report(index / total, f"Copying {addon_id} from your AddOns folder...")
            dest = repo / addon_id
            if dest.exists():
                rmtree_force(dest)
            shutil.copytree(src_folder, dest)
            job.note(f"Copied {addon_id} into the repository")
            synced.append(addon_id)

            if self.config.get("autoBumpOnSync", True):
                self._bump_after_sync(source, repo, addon_id, published, job)

        if not publish:
            job.finish({"synced": synced, "published": False})
            return {"synced": synced, "published": False}

        job.report(0.5, "Publishing...")
        result = self._publish(repo, job, message)
        result["synced"] = synced
        return result

    def _bump_after_sync(
        self,
        source: Path,
        repo: Path,
        addon_id: str,
        published: dict[str, Any],
        job: Job,
    ) -> None:
        """Keep the version meaningful when files changed but the number did not."""
        repo_toc = find_toc(repo / addon_id)
        src_toc = find_toc(source / addon_id)
        if not repo_toc or not src_toc:
            return
        try:
            toc = Toc.load(repo_toc)
            digest = aggregate_hash(describe_addon_files(repo / addon_id))
        except OSError:
            return
        previous = published.get(addon_id)
        if previous is None:
            return  # first publish, keep the author's version
        if previous.get("hash") == digest:
            return  # nothing actually changed
        if previous.get("version") != toc.version:
            return  # the author bumped it deliberately

        new_version = bump_version(toc.version or "0.0.0", "patch")
        for path in (repo_toc, src_toc):
            try:
                current = Toc.load(path)
                fields = dict(current.fields)
                fields["Version"] = new_version
                current.save(_clean_fields(fields))
            except OSError:
                continue
        job.note(f"Bumped {addon_id} to {new_version} (in both folders)")

    # ------------------------------------------------------------------ publish

    def api_preview(self, _query, _body=None):
        repo = self._repo()
        try:
            current = build_manifest(
                repo, repository=gitrepo.remote_url(repo) or project.REPO_URL,
                branch=gitrepo.current_branch(repo) or project.GITHUB_BRANCH,
            )
        except OSError as exc:
            raise ApiError(f"Could not read the repository: {exc}") from None
        previous = None
        path = repo / MANIFEST_FILENAME
        if path.is_file():
            try:
                previous = load_manifest(path)
            except ManifestError:
                previous = None
        summary = diff_manifests(previous, current)
        git_info = {"clean": True, "changes": []}
        if gitrepo.is_repo(repo):
            try:
                git_info = gitrepo.status(repo)
            except gitrepo.GitError:
                pass
        return {
            "manifest": current,
            "summary": summary,
            "git": git_info,
            "unchangedSinceManifest": not summary["changed"],
            "manifestExists": previous is not None,
        }

    def api_publish(self, _query, body):
        repo = self._require_repo_for_git()
        body = body or {}
        message = str(body.get("message") or "").strip()

        def work(job: Job) -> dict[str, Any]:
            return self._publish(repo, job, message)

        job = self.jobs.start("publish", "Publishing to GitHub", work)
        return {"jobId": job.id}

    def _require_repo_for_git(self) -> Path:
        repo = self._repo()
        if not gitrepo.git_executable():
            raise ApiError(
                "Git is not installed. Install Git for Windows, then reopen this app."
            )
        if not gitrepo.is_repo(repo):
            raise ApiError(
                "This folder is not a git repository yet. Use 'Set up Git here' "
                "to connect it to GitHub.",
                status=409,
            )
        return repo

    def _publish(self, repo: Path, job: Job, message: str) -> dict[str, Any]:
        remote = gitrepo.remote_url(repo) or project.REPO_URL
        branch = gitrepo.current_branch(repo) or project.GITHUB_BRANCH
        manifest_path = repo / MANIFEST_FILENAME

        job.note("Reading addon folders...")
        previous = None
        if manifest_path.is_file():
            try:
                previous = load_manifest(manifest_path)
            except ManifestError as exc:
                job.note(f"Existing manifest could not be read ({exc}); it will be replaced.")
                previous = None

        if self.config.get("autoBumpOnPublish"):
            self._auto_bump(repo, previous, job)

        manifest = build_manifest(repo, repository=remote, branch=branch)
        summary = diff_manifests(previous, manifest)
        job.report(0.25, f"{len(manifest['addons'])} addons, {len(summary['updated'])} updated")

        content_changed = not _same_content(previous, manifest)
        if content_changed:
            atomic_write_text(manifest_path, manifest_text(manifest))
            job.note(f"Updated {MANIFEST_FILENAME}")
        else:
            job.note("Addon content is unchanged; leaving the manifest as is.")

        job.report(0.45, "Staging changes with git...")
        gitrepo.add_all(repo)
        status = gitrepo.status(repo)
        staged_count = len(status.get("changes", []))

        if not gitrepo.has_staged(repo):
            # Nothing new to commit - but a previous publish may have committed
            # locally and failed to push. Always leave the remote in sync.
            ahead = int(status.get("ahead") or 0)
            if ahead:
                job.note(f"No new changes, but {ahead} commit(s) from an earlier publish are still local.")
                job.report(0.7, f"Pushing {ahead} commit(s) to GitHub...")
                self._push(repo, job)
                job.report(1.0, "Pushed")
                return {
                    "published": True,
                    "pushedExisting": True,
                    "commit": gitrepo.head_hash(repo),
                    "message": f"{ahead} existing commit(s)",
                    "branch": branch,
                    "remote": remote,
                    "updated": [],
                    "added": [],
                    "removed": [],
                    "changedFiles": 0,
                }
            job.finish(
                {"published": False, "reason": "Nothing to publish - everything is up to date."}
            )
            return {"published": False, "reason": "Nothing to publish."}

        commit_message = message or _auto_message(summary, private_ids(repo))
        job.report(0.6, f"Committing {staged_count} change(s)...")
        commit_hash = gitrepo.commit(repo, commit_message)
        job.note(f"Committed {commit_hash}: {commit_message}")

        job.report(0.78, "Pushing to GitHub...")
        self._push(repo, job)

        job.report(1.0, "Published")
        return {
            "published": True,
            "commit": commit_hash,
            "message": commit_message,
            "branch": branch,
            "remote": remote,
            "updated": [a["id"] for a in summary["updated"]],
            "added": [a["id"] for a in summary["added"]],
            "removed": [a["id"] for a in summary["removed"]],
            "changedFiles": staged_count,
        }

    def _push(self, repo: Path, job: Job) -> None:
        """Push, and if the remote moved ahead, rebase once and push again."""
        try:
            gitrepo.push(repo)
            return
        except gitrepo.GitError as exc:
            job.note(f"First push failed ({exc}); syncing with origin and retrying...")
        try:
            gitrepo.fetch(repo)
            gitrepo.pull_rebase(repo)
            gitrepo.push(repo)
        except gitrepo.GitError as exc:
            raise ApiError(
                "Could not push to GitHub: "
                f"{exc}. Check your GitHub sign-in (Git Credential Manager), then press "
                "Publish again - the commit is already saved locally.",
                status=502,
            ) from None

    def _auto_bump(self, repo: Path, previous: dict[str, Any] | None, job: Job) -> None:
        published = {a["id"]: a for a in (previous or {}).get("addons", [])}
        for folder in discover_addon_dirs(repo):
            toc_path = find_toc(folder)
            if not toc_path:
                continue
            try:
                toc = Toc.load(toc_path)
                files = describe_addon_files(folder)
            except OSError:
                continue
            digest = _aggregate(files)
            old = published.get(folder.name)
            if old and old.get("hash") == digest:
                continue
            if old and old.get("version") == toc.version:
                fields = dict(toc.fields)
                fields["Version"] = bump_version(toc.version, "patch")
                toc.save(_clean_fields(fields))
                job.note(f"Auto-bumped {folder.name} to {fields['Version']}")

    # ------------------------------------------------------------------ git extras

    def api_git_log(self, _query, _body):
        repo = self.config.repo_path
        if not repo or not repo.is_dir():
            return {"entries": []}
        return {"entries": gitrepo.log(repo, 15)}

    def api_git_pull(self, _query, _body=None):
        repo = self._require_repo_for_git()

        def work(job: Job) -> dict[str, Any]:
            job.note("Fetching from origin...")
            gitrepo.fetch(repo)
            job.report(0.5, "Rebasing onto origin...")
            output = gitrepo.pull_rebase(repo)
            job.report(1.0, "Up to date")
            return {"pull": output}

        job = self.jobs.start("pull", "Pulling from GitHub", work)
        return {"jobId": job.id}

    def api_clone(self, _query, body):
        body = body or {}
        raw = str(body.get("path") or "").strip()
        if not raw:
            raise ApiError("Choose where to put the repository.")
        target = Path(raw)
        if (target / ".git").exists():
            self.config.update({"repoPath": str(target)})
            return {"ok": True, "repoPath": str(target), "alreadyExisted": True}

        def work(job: Job) -> dict[str, Any]:
            job.note(f"Cloning {project.REPO_URL} ...")
            job.report(0.2)
            gitrepo.clone(project.REPO_CLONE_URL, target)
            job.report(0.9, "Saving location...")
            self.config.update({"repoPath": str(target)})
            job.report(1.0, "Cloned")
            return {"repoPath": str(target)}

        job = self.jobs.start("clone", "Cloning repository", work)
        return {"jobId": job.id, "repoPath": str(target)}

    def api_setup(self, _query, body):
        """Turn an existing addon folder into a GitHub-connected repo."""
        body = body or {}
        repo = self._repo()
        if gitrepo.is_repo(repo):
            raise ApiError("This folder is already a git repository.")

        def work(job: Job) -> dict[str, Any]:
            job.note("Initialising git repository...")
            gitrepo._run_ok(repo, ["init", "-b", project.GITHUB_BRANCH])
            gitrepo._run_ok(repo, ["remote", "add", "origin", project.REPO_CLONE_URL])
            job.report(0.3, "Writing manifest...")
            manifest = build_manifest(repo, repository=project.REPO_URL, branch=project.GITHUB_BRANCH)
            atomic_write_text(repo / MANIFEST_FILENAME, manifest_text(manifest))
            ignore = repo / ".gitignore"
            if not ignore.exists():
                atomic_write_text(ignore, "Thumbs.db\n.DS_Store\ndesktop.ini\n")
            job.report(0.5, "Creating first commit...")
            gitrepo.add_all(repo)
            gitrepo.commit(repo, "Set up ForeverAddons repository")
            job.report(0.7, "Pushing to GitHub...")
            try:
                gitrepo._run_ok(repo, ["push", "-u", "origin", project.GITHUB_BRANCH], timeout=300)
            except gitrepo.GitError as exc:
                job.note(f"Push failed: {exc}")
                job.note("The repository is ready locally; push once GitHub credentials are set.")
            job.report(1.0, "Repository ready")
            return {"repoPath": str(repo)}

        job = self.jobs.start("setup", "Setting up repository", work)
        return {"jobId": job.id}

    # ------------------------------------------------------------------ misc

    def api_jobs(self, query, _body):
        job_id = query.get("id", "")
        if job_id:
            snapshot = self.jobs.get(job_id)
            if snapshot is None:
                raise ApiError("Job not found.", status=404)
            return snapshot
        return {"jobs": self.jobs.recent(10)}

    def api_open(self, _query, body):
        body = body or {}
        kind = str(body.get("kind") or "")
        from .. import paths

        if kind == "logs":
            reveal_in_explorer(paths.logs_dir())
            return {"ok": True}
        if kind == "backups":
            reveal_in_explorer(paths.backups_dir())
            return {"ok": True}
        raw = str(body.get("path") or "").strip()
        if not raw:
            raise ApiError("No path given.")
        target = Path(raw)
        if not target.exists():
            target = self.config.repo_path or Path.home()
        reveal_in_explorer(target)
        return {"ok": True}


# --------------------------------------------------------------------------- helpers


def _aggregate(files: list[dict[str, Any]]) -> str:
    from ..util import aggregate_hash

    return aggregate_hash(files)


def _clean_fields(raw: Any) -> "OrderedDict[str, str]":
    if not isinstance(raw, dict):
        return OrderedDict()
    ordered: "OrderedDict[str, str]" = OrderedDict()
    flat: dict[str, str] = {}
    for key, value in raw.items():
        name = str(key).strip()
        if not name or ":" in name or len(name) > 60:
            continue
        text = str(value if value is not None else "").replace("\r", " ").replace("\n", " ").strip()
        flat[name] = text[:2000]
    for key in HEADER_ORDER:
        if key in flat:
            ordered[key] = flat.pop(key)
    for key, value in flat.items():
        ordered[key] = value
    return ordered


def _same_content(previous: dict[str, Any] | None, current: dict[str, Any]) -> bool:
    if previous is None:
        return False
    key = lambda m: sorted(
        (
            {
                "id": a["id"],
                "version": a.get("version"),
                "hash": a.get("hash"),
                "title": a.get("title"),
                "notes": a.get("notes"),
            }
            for a in m.get("addons", [])
        ),
        key=lambda a: a["id"],
    )
    return key(previous) == key(current)


def _auto_message(summary: dict[str, Any], private: set[str] | None = None) -> str:
    added = summary.get("added", [])
    updated = summary.get("updated", [])
    removed = summary.get("removed", [])
    private = private or set()

    if added and not updated and not removed:
        names = [f"{a['id']} {a['version']}" for a in added]
        head = ", ".join(names[:5])
        more = f" (+{len(names) - 5} more)" if len(names) > 5 else ""
        label = "addon" if len(added) == 1 else "addons"
        return f"Publish {len(added)} {label}: {head}{more}"[:200]

    parts: list[str] = []
    for addon in added[:4]:
        parts.append(f"add {addon['id']} {addon['version']}")
    for addon in updated[:6]:
        if addon.get("versionChanged"):
            parts.append(f"{addon['id']} {addon['version']}")
        else:
            parts.append(f"update {addon['id']}")
    for addon in removed[:4]:
        if addon["id"] in private:
            parts.append(f"make {addon['id']} private")
        else:
            parts.append(f"remove {addon['id']}")
    if not parts:
        return f"Update manifest ({now_iso()})"
    return ("Publish " + ", ".join(parts))[:200]


def _issues(toc: Toc, missing: list[str], unused: list[str]) -> list[dict[str, str]]:
    issues: list[dict[str, str]] = []
    if not toc.version:
        issues.append({"level": "warn", "message": "No Version in the .toc file."})
    if not toc.fields.get("Interface"):
        issues.append({"level": "warn", "message": "No Interface version in the .toc file."})
    for name in missing:
        issues.append({"level": "error", "message": f"Listed in .toc but missing on disk: {name}"})
    for name in unused:
        if name.lower().endswith(".lua") and name not in toc.body_files():
            issues.append(
                {"level": "info", "message": f"{name} is not loaded by the .toc (fine for libraries)."}
            )
    return issues
