#!/usr/bin/env python3
"""Print the real catalogue/coverage numbers the README quotes."""

import io
import os
import sys

from lupa import LuaRuntime

ADDON_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ADDON_NAME = "SalvageDeals"


def read_text(path):
    with io.open(path, "r", encoding="utf-8-sig") as handle:
        return handle.read()


def toc_files():
    return [
        line.strip().replace("\\", "/")
        for line in read_text(os.path.join(ADDON_DIR, ADDON_NAME + ".toc")).splitlines()
        if line.strip() and not line.strip().startswith("#")
    ]


def main():
    lua = LuaRuntime(unpack_returned_tuples=True)
    lua.execute(read_text(os.path.join(ADDON_DIR, "tests", "mock_wow.lua")))
    lua.execute("_G.__SD_NS = {}")
    loader = lua.eval(
        """
        function(src, chunkname, addonName, nsTable)
            local chunk = assert(load(src, "@" .. chunkname))
            return chunk(addonName, nsTable)
        end
        """
    )
    namespace = lua.globals().__SD_NS
    for filename in toc_files():
        loader(read_text(os.path.join(ADDON_DIR, filename)), filename, ADDON_NAME, namespace)

    script = """
        local ADDON, ns = ...
        ns:DB()
        ns.Catalog:Load()
        ns:DB().settings.onlyProfitable = false
        ns.Model:Rebuild()
        local counts = ns.Model:Counts()
        local plan = ns.Catalog:PricePlan(false)
        local professions = ns.Catalog:ProfessionCounts()
        local names = {}
        for name, count in pairs(professions) do names[#names + 1] = name .. "=" .. count end
        table.sort(names)
        local deMissing = 0
        for _, row in ipairs(ns.Model.rows) do
            if row.flags.noDE then deMissing = deMissing + 1 end
        end
        return string.format(
            "recipes=%d rows=%d unknownDE=%d plan=%d priced=%d visible=%d professions=%s",
            #ns.Catalog:Records(), counts.total or -1, deMissing, #plan,
            (ns.Prices:Coverage()), counts.visible or -1, table.concat(names, ","))
    """
    script2 = """
        local ADDON, ns = ...
        for _, id in ipairs(ns.Catalog:ReagentIDs()) do
            ns:DB().prices[id] = { low = 100, levels = { { price = 100, qty = 100 } }, at = time() }
        end
        local start = os.clock()
        for _ = 1, 10 do ns.Model:Rebuild() end
        local elapsed = (os.clock() - start) / 10
        return string.format("rebuild_ms=%.2f", elapsed * 1000)
    """
    print(loader(script, "stats", ADDON_NAME, namespace))
    print(loader(script2, "stats2", ADDON_NAME, namespace))


if __name__ == "__main__":
    sys.exit(main())
