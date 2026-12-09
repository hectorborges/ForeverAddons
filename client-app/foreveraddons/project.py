"""Project-wide constants: where the public addon repository lives."""

from __future__ import annotations

GITHUB_OWNER = "hectorborges"
GITHUB_REPO = "ForeverAddons"
GITHUB_BRANCH = "main"

REPO_URL = f"https://github.com/{GITHUB_OWNER}/{GITHUB_REPO}"
REPO_CLONE_URL = f"{REPO_URL}.git"
RAW_BASE = f"https://raw.githubusercontent.com/{GITHUB_OWNER}/{GITHUB_REPO}/{GITHUB_BRANCH}"

MANIFEST_FILENAME = "manifest.json"
MANIFEST_URL = f"{RAW_BASE}/{MANIFEST_FILENAME}"
#: Fallback index hosts, tried in order when raw.githubusercontent is unreachable.
MANIFEST_URL_FALLBACK = (
    f"https://cdn.jsdelivr.net/gh/{GITHUB_OWNER}/{GITHUB_REPO}@{GITHUB_BRANCH}/"
    f"{MANIFEST_FILENAME}"
)
MANIFEST_URL_FALLBACK_2 = (
    f"https://raw.githack.com/{GITHUB_OWNER}/{GITHUB_REPO}/{GITHUB_BRANCH}/"
    f"{MANIFEST_FILENAME}"
)
