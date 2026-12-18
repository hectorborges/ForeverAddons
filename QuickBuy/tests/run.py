"""Run from any directory with Python and lupa.lua51 installed."""
from pathlib import Path
from lupa.lua51 import LuaRuntime
import os
import time

os.chdir(Path(__file__).resolve().parents[1])
for suite in ["test", "matches", "info"]:
    lua = LuaRuntime(unpack_returned_tuples=True)
    lua.globals().clock = time.perf_counter
    lua.execute(Path("tests/mock.lua").read_text(encoding="utf-8"))
    for entry in Path("QuickBuy.toc").read_text().splitlines():
        if entry.endswith(".lua"):
            lua.execute("assert(loadfile(...))('QuickBuy', Q)", entry)
    lua.execute("dofile(...)", "tests/" + suite + ".lua")
print("QuickBuy standalone client simulation passed")
