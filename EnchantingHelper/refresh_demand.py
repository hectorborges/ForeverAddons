"""Refresh the US Normal demand sample. Run with Python, then /reload in WoW."""

from pathlib import Path
import re
import requests

here = Path(__file__).resolve().parent
recipes = (here.parent / "QuickFlips" / "Recipes.lua").read_text(encoding="utf-8-sig")
ids = {int(n) for n in re.findall(r'\{"[^"]+", (\d+),', recipes)}
ids.update([10940,11083,11137,11176,16204,10938,10939,10998,11082,11134,11135,
            11174,11175,16202,16203,10978,11084,11138,11139,11177,11178,14343,14344,20725])
lines = ["-- US Normal. Entries contain inferred purchases and average listed units over 24h.",
         "EnchantingHelperDemandData = {"]
for cut, house in [(5,111),(15,117)]:
    with requests.get(f"https://auctionhouse.tk.gg/api/m/us-2-{house}", timeout=30) as response:
        response.raise_for_status()
        market = response.json()
    lines.append(f"    [{cut}] = {{ stamp = {market['t']//1000},")
    for item in market["items"]:
        if item["id"] not in ids:
            continue
        row = dict(zip(market["f"], item["o"]))
        sure, listed = row["sure24"], row["avgListed24"]
        if sure is not None and listed and (row["flowHours"] or 0) >= 18:
            lines.append(f"        [{item['id']}] = {{{sure}, {listed}}},")
    lines.append("    },")
lines.append("}")
dest = here / "DemandData.lua"
tmp = dest.with_suffix(".tmp")
tmp.write_text("\n".join(lines)+"\n", encoding="utf-8")
tmp.replace(dest)

