import json, collections, os

BUILD = r"C:\Users\hecto\OneDrive\Documents\World of Warcraft\_forever_\Interface\AddOns\SalvageDeals\.build"
OUT = r"C:\Users\hecto\OneDrive\Documents\World of Warcraft\_forever_\Interface\AddOns\SalvageDeals\Data.lua"

SRC_JSON = os.path.join(BUILD, "recipes.json")
if not os.path.exists(SRC_JSON):
    import urllib.request
    os.makedirs(BUILD, exist_ok=True)
    print("downloading the crafting feed...")
    urllib.request.urlretrieve("https://auctionhouse.tk.gg/api/recipes", SRC_JSON)

d = json.load(open(SRC_JSON, encoding="utf-8"))
recs = d["recipes"]
items = {int(k): v for k, v in d["items"].items()}

QUALITY = {"COMMON": 1, "UNCOMMON": 2, "RARE": 3, "EPIC": 4, "LEGENDARY": 5, "ARTIFACT": 6,
           "HEIRLOOM": 7, "WOW_PROJECT": 8}
CLASS = {"Consumable": 0, "Container": 1, "Weapon": 2, "Gem": 3, "Armor": 4, "Reagent": 5,
         "Projectile": 6, "Trade Goods": 7, "Recipe": 9, "Quiver": 11, "Quest": 12, "Key": 13,
         "Miscellaneous": 15}

# subclass catalogue: keep the client's display name, index is just a small int
subs = []
sub_index = {}
def sub_id(name):
    if not name:
        name = "Misc"
    if name not in sub_index:
        subs.append(name)
        sub_index[name] = len(subs)
    return sub_index[name]


def esc(text):
    return text.replace("\\", "\\\\").replace('"', '\\"')


professions = sorted({r["prof"] for r in recs if r.get("prof")})
prof_index = {p: i for i, p in enumerate(professions)}

categories = sorted({r.get("cat") or "Misc" for r in recs})
cat_index = {c: i for i, c in enumerate(categories)}

used_items = set()
for r in recs:
    if r.get("item"):
        used_items.add(r["item"])
    for row in r.get("r") or []:
        used_items.add(row[0])

lines = []
w = lines.append
w("--[[--------------------------------------------------------------------------")
w("Salvage Deals - bundled crafting catalogue.")
w("")
w("Generated %s from the public WoW Forever recipe feed" % "2026-12-01")
w("(auctionhouse.tk.gg/api/recipes), which is scraped from the live server's")
w("crafting data.  It covers every profession the server has, including the")
w("server's own custom recipes and reagents that no Classic database knows about.")
w("")
w("The client is still the authority: whenever a profession window is opened the")
w("addon re-reads the real recipe schematic and replaces the bundled row, so a")
w("hotfix is picked up without shipping a new file.  Bundled data only fills in")
w("what has never been seen in game.")
w("")
w("items[itemID]     = { name, quality, classID, subclassIndex, itemLevel, vendorSell }")
w("recipes[recipeID] = { outputItemID, madePerCraft, professionIndex, categoryIndex,")
w("                      { reagentItemID, count, ... } }")
w("---------------------------------------------------------------------------]]--")
w("")
w("local ADDON, ns = ...")
w("ns = ns or {}")
w("")
w("local D = {}")
w("ns.Data = D")
w("")
w('D.stamp = "2026-12-01"')
w('D.source = "auctionhouse.tk.gg/api/recipes"')
w("D.generated = true")
w("")
w("D.professions = {")
for p in professions:
    w('    "%s",' % esc(p))
w("}")
w("")
w("D.categories = {")
for c in categories:
    w('    "%s",' % esc(c))
w("}")
w("")
w("D.items = {")
for iid in sorted(used_items):
    m = items.get(iid)
    if not m:
        continue
    name = m.get("name") or ("item " + str(iid))
    q = QUALITY.get(m.get("q"), 1)
    c = CLASS.get(m.get("cls"), 0)
    s = sub_id(m.get("sub") if c else None) if m.get("sub") else 0
    lvl = int(m.get("lvl") or 0)
    sell = int(m.get("sell") or 0)
    w('    [%d] = {"%s",%d,%d,%d,%d,%d},' % (iid, esc(name), q, c, s, lvl, sell))
w("}")
w("")
w("D.subclasses = {")
for s in subs:
    w('    "%s",' % esc(s))
w("}")
w("")
w("D.recipes = {")
for r in recs:
    rid = r.get("id")
    if not isinstance(rid, int):
        continue
    out = r.get("item") or 0
    made = r.get("qty") or 1
    made_s = ("%g" % made)
    prof = prof_index.get(r.get("prof"), 0) + 1
    cat = cat_index.get(r.get("cat") or "Misc", 0) + 1
    flat = []
    for row in r.get("r") or []:
        if len(row) >= 2:
            flat.append("%d,%g" % (row[0], row[1]))
    w("    [%d] = {%d,%s,%d,%d,{%s}}, -- %s" % (rid, out, made_s, prof, cat, ",".join(flat), esc(r.get("name") or "")))
w("}")
w("")

text = "\n".join(lines) + "\n"
with open(OUT, "w", encoding="utf-8", newline="\n") as fh:
    fh.write(text)

print("professions", len(professions), professions)
print("categories", len(categories))
print("subclasses", len(subs))
print("items", len(used_items))
print("recipes", len(recs))
print("bytes", len(text.encode("utf-8")))
