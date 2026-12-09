"""Read and write WoW ``.toc`` files without disturbing anything we don't own.

A ``.toc`` is a header of ``## Key: Value`` lines followed by the list of Lua
files to load (plus free-form ``#`` comments). We only ever rewrite header keys
that the editor knows about, keep every other line byte-for-byte, and preserve
the original line endings and BOM.
"""

from __future__ import annotations

import re
from collections import OrderedDict
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

from .util import read_text_auto

#: Header fields the UI edits, in the order new ones are appended.
HEADER_ORDER = [
    "Interface",
    "Title",
    "Notes",
    "Author",
    "Version",
    "SavedVariables",
    "SavedVariablesPerCharacter",
    "IconTexture",
    "AllowLoadGameType",
    "LoadOnDemand",
    "DefaultState",
    "Dependencies",
    "OptionalDeps",
    "RequiredDeps",
    "X-Category",
    "X-Website",
]

_FIELD_RE = re.compile(r"^##\s*([^:]+?)\s*:\s*(.*?)\s*$")


@dataclass
class Toc:
    path: Path
    fields: "OrderedDict[str, str]" = field(default_factory=OrderedDict)
    header_lines: list[str] = field(default_factory=list)
    body_lines: list[str] = field(default_factory=list)
    newline: str = "\n"
    bom: bool = False
    loaded: bool = False

    # ------------------------------------------------------------------ loading

    @classmethod
    def load(cls, path: Path) -> "Toc":
        toc = cls(path=path)
        if not path.is_file():
            return toc
        text, newline, bom = read_text_auto(path)
        toc.newline = newline
        toc.bom = bom
        # Editors (and occasional hand edits) leave mixed CRLF/LF files behind.
        # Normalise when reading so a stray "\r" can never swallow the header.
        normalised = text.replace("\r\n", "\n").replace("\r", "\n")
        lines = normalised.split("\n")
        index = 0
        while index < len(lines):
            stripped = lines[index].strip()
            if stripped == "" or stripped.startswith("#"):
                index += 1
                continue
            break
        toc.header_lines = lines[:index]
        toc.body_lines = lines[index:]
        for line in toc.header_lines:
            match = _FIELD_RE.match(line.strip())
            if match:
                toc.fields[match.group(1).strip()] = match.group(2)
        toc.loaded = True
        return toc

    # ------------------------------------------------------------------ accessors

    @property
    def stem(self) -> str:
        return self.path.stem

    @property
    def title(self) -> str:
        return (self.fields.get("Title") or "").strip() or self.stem

    @property
    def version(self) -> str:
        return (self.fields.get("Version") or "").strip()

    @property
    def author(self) -> str:
        return (self.fields.get("Author") or "").strip()

    @property
    def notes(self) -> str:
        return (self.fields.get("Notes") or "").strip()

    @property
    def interface(self) -> int:
        try:
            return int((self.fields.get("Interface") or "").strip())
        except ValueError:
            return 0

    def body_files(self) -> list[str]:
        """Files named in the body, in load order (comments/blanks dropped)."""
        out = []
        for line in self.body_lines:
            stripped = line.strip()
            if not stripped or stripped.startswith("#"):
                continue
            out.append(stripped)
        return out

    # ------------------------------------------------------------------ rendering

    def render(self, fields: dict[str, str] | None = None) -> str:
        """Serialise with ``fields`` replacing the header (``None`` = current)."""
        desired = OrderedDict(self.fields if fields is None else fields)
        out: list[str] = []
        seen: set[str] = set()
        for line in self.header_lines:
            match = _FIELD_RE.match(line.strip())
            if not match:
                out.append(line)
                continue
            key = match.group(1).strip()
            seen.add(key)
            value = desired.get(key, "")
            if value == "":
                continue  # field removed by the editor
            out.append(f"## {key}: {value}")

        for key in HEADER_ORDER:
            if key in desired and key not in seen and desired[key] != "":
                out.append(f"## {key}: {desired[key]}")
        for key, value in desired.items():
            if key not in seen and key not in HEADER_ORDER and value != "":
                out.append(f"## {key}: {value}")

        out.extend(self.body_lines)
        text = self.newline.join(out)
        if not text.endswith(self.newline):
            text += self.newline
        return text

    def save(self, fields: dict[str, str] | None = None) -> None:
        text = self.render(fields)
        data = text.encode("utf-8")
        if self.bom:
            data = b"\xef\xbb\xbf" + data
        tmp = self.path.with_name(self.path.name + ".tmp-toc")
        tmp.write_bytes(data)
        tmp.replace(self.path)
        if fields is not None:
            self.fields = OrderedDict(fields)
        # Re-read so the next render sees our own output.
        reloaded = Toc.load(self.path)
        self.header_lines = reloaded.header_lines
        self.body_lines = reloaded.body_lines
        self.newline = reloaded.newline
        self.bom = reloaded.bom

    def set_files(self, files: list[str]) -> None:
        """Replace the load list, keeping leading blank/comment lines."""
        body = list(self.body_lines)
        first_file = None
        for index, line in enumerate(body):
            stripped = line.strip()
            if stripped and not stripped.startswith("#"):
                first_file = index
                break
        if first_file is None:
            prefix = body
            suffix: list[str] = []
        else:
            prefix = body[:first_file]
            suffix = [l for l in body[first_file:] if l.strip().startswith("#")]
        cleaned: list[str] = []
        for name in files:
            name = (name or "").strip().replace("\\", "/")
            if name and name not in cleaned:
                cleaned.append(name)
        self.body_lines = prefix + cleaned + (suffix if suffix else [""])

    # ------------------------------------------------------------------ helpers

    def as_dict(self) -> dict[str, Any]:
        return {
            "fields": dict(self.fields),
            "files": self.body_files(),
            "title": self.title,
            "version": self.version,
            "notes": self.notes,
            "author": self.author,
            "interface": self.interface,
        }


def new_toc_text(title: str, version: str = "1.0.0", interface: int = 16001,
                 author: str = "", notes: str = "") -> str:
    lines = [
        f"## Interface: {interface}",
        f"## Title: {title}",
        f"## Notes: {notes}",
        f"## Author: {author}",
        f"## Version: {version}",
        "",
    ]
    return "\r\n".join(lines)
