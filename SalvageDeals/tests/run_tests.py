#!/usr/bin/env python3
"""Offline test runner for Salvage Deals.

Loads the mock Forever client, then every file listed in the .toc in order, then
the test suite.  Requires `lupa` (pip install lupa).

Usage:  python tests/run_tests.py [-v]
"""

import io
import os
import sys

from lupa import LuaRuntime

ADDON_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ADDON_NAME = "SalvageDeals"
TOC_PATH = os.path.join(ADDON_DIR, ADDON_NAME + ".toc")


def read_text(path):
    with io.open(path, "r", encoding="utf-8-sig") as handle:
        return handle.read()


def toc_files():
    files = []
    for raw in read_text(TOC_PATH).splitlines():
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        files.append(line.replace("\\", "/"))
    return files


def run_suite(suite):
    lua = LuaRuntime(unpack_returned_tuples=True)
    lua.execute(read_text(os.path.join(ADDON_DIR, "tests", "mock_wow.lua")))
    lua.execute("_G.__SD_NS = {}")

    loader = lua.eval(
        """
        function(src, chunkname, addonName, nsTable)
            local chunk, err = load(src, "@" .. chunkname)
            if not chunk then error(err) end
            return chunk(addonName, nsTable)
        end
        """
    )

    namespace = lua.globals().__SD_NS
    buddy_dir = os.path.join(os.path.dirname(ADDON_DIR), "DisenchantBuddy")
    if suite == "tooltip.lua" and os.path.isfile(os.path.join(buddy_dir, "AddDisenchantInfo.lua")):
        lua.globals().__SD_BUDDY_DIR = buddy_dir.replace("\\", "/")

    for filename in toc_files():
        path = os.path.join(ADDON_DIR, filename)
        if not os.path.isfile(path):
            print("MISSING FILE listed in .toc: %s" % filename)
            return 2
        try:
            loader(read_text(path), filename, ADDON_NAME, namespace)
        except Exception as error:  # noqa: BLE001 - report the Lua error verbatim
            print("ERROR loading %s: %s" % (filename, error))
            return 2

    print("loaded %d addon files" % len(toc_files()))

    try:
        report = loader(
            read_text(os.path.join(ADDON_DIR, "tests", suite)),
            "tests/" + suite,
            ADDON_NAME,
            namespace,
        )
    except Exception as error:  # noqa: BLE001
        print("ERROR running the suite: %s" % error)
        return 2

    print(report)
    return 0 if "FAIL" not in str(report) else 1


if __name__ == "__main__":
    sys.exit(max(run_suite(name) for name in ("test_suite.lua", "protection.lua", "flips.lua", "tooltip.lua")))
