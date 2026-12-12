"""Regenerate Salvage Deals' bundled catalogue.

Two sources, in this order of authority for *reagents*:

  1. wowforever.be /tradeskills/forever/<profession>/recipes/ - the site's
     client dump for the current build (1.60.1).  Its recipe rows carry the
     current reagent list and a learn-source, so it is what the game itself
     uses after a hotfix.  The auction-house feed lagged behind the 2026-12-08
     crafting-cost hotfix, which is why it is no longer trusted for reagents.
  2. auctionhouse.tk.gg/api/recipes - the catalogue's backbone: every recipe,
     its output item and every item's quality / class / item level / vendor
     price.  It covers the Camping and gathering recipes the site has no page
     for, and it supplies the item facts the disenchant model needs.

A recipe that the site does not list at all is not in this client build (the
2026-12-08 patch removed a batch of obsolete recipes, and the feed still mixes
in Season of Discovery recipes the Forever client never had).  Those rows are
kept - so the add-on can still show them behind a toggle and so a later patch
can revive them - but they are marked `available = 0`.

Output format:

    recipes[recipeID] = { outputItemID, madePerCraft, professionIndex,
                          categoryIndex, { reagentItemID, count, ... },
                          available }   -- 1 in this build, 0 not in it

Usage:  python tools/gen_data.py [--refresh]
"""

import json
import os
import re
import sys
import html
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
ADDON = os.path.dirname(HERE)
BUILD = os.path.join(ADDON, ".build")
OUT = os.path.join(ADDON, "Data.lua")
SITE = os.path.join(BUILD, "site")

FEED_URL = "https://auctionhouse.tk.gg/api/recipes"
SITE_URL = "https://wowforever.be/tradeskills/forever/%s/recipes/"
# Bump the stamp whenever Data.lua is regenerated: saved client recipe reads are
# invalidated by a change, so an updated file never loses to an older read.
STAMP = "2026-12-11"
CLIENT_BUILD = "1.60.1.70862"

PROFESSION_SLUG = {
    "Alchemy": "alchemy",
    "Blacksmithing": "blacksmithing",
    "Cooking": "cooking",
    "Enchanting": "enchanting",
    "Engineering": "engineering",
    "First Aid": "first-aid",
    "Fishing": None,          # gathering: no recipe page on the site
    "Herbalism": None,
    "Leatherworking": "leatherworking",
    "Mining": "mining",
    "Skinning": None,
    "Tailoring": "tailoring",
}

QUALITY = {"COMMON": 1, "UNCOMMON": 2, "RARE": 3, "EPIC": 4, "LEGENDARY": 5, "ARTIFACT": 6,
           "HEIRLOOM": 7, "WOW_PROJECT": 8}
CLASS = {"Consumable": 0, "Container": 1, "Weapon": 2, "Gem": 3, "Armor": 4, "Reagent": 5,
         "Projectile": 6, "Trade Goods": 7, "Recipe": 9, "Quiver": 11, "Quest": 12, "Key": 13,
         "Miscellaneous": 15}

# The feed's own item table is complete enough that a missing reagent should be
# added with neutral facts rather than dropped, but it is worth reporting.
DEFAULT_REAGENT_CLASS = 7      # Trade Goods
DEFAULT_REAGENT_QUALITY = 1


def fetch(url, path, refresh=False):
    if refresh or not os.path.exists(path):
        os.makedirs(os.path.dirname(path), exist_ok=True)
        print("downloading %s" % url)
        req = urllib.request.Request(url, headers={"User-Agent": "SalvageDeals-gen/1.0"})
        with urllib.request.urlopen(req, timeout=180) as response:
            data = response.read()
        with open(path, "wb") as handle:
            handle.write(data)
    with open(path, "rb") as handle:
        return handle.read()


def esc(text):
    return (text or "").replace("\\", "\\\\").replace('"', '\\"')


# ---------------------------------------------------------------------------
# wowforever.be recipe pages
# ---------------------------------------------------------------------------

def parse_site_profession(page):
    """One row per recipe: { item?, name, reagents[(id, count)], src }."""
    rows = []
    for row in re.findall(r"<tr\b.*?</tr>", page, re.S):
        if "wf-ts__item" not in row:
            continue
        index = row.find("wf-ts__item")
        start = row.rfind("<a", 0, index)
        end = row.find("</a>", index)
        if start < 0 or end < 0:
            continue
        anchor = row[start:end + 4]
        link = re.search(r'href="https://www\.wowhead\.com/forever/(item|spell)=(\d+)"', anchor)
        if not link:
            continue
        kind, ident = link.group(1), int(link.group(2))
        name_match = re.search(r"<span[^>]*>([^<]*)</span>", anchor)
        name = html.unescape(name_match.group(1)).strip() if name_match else ""

        reagents = []
        cell = re.search(r'<td class="wf-ts__reagents".*?</td>', row, re.S)
        if cell:
            for entry in re.findall(r"<a\b[^>]*>.*?</a>", cell.group(0), re.S):
                item = re.search(r"item=(\d+)", entry)
                if not item:
                    continue
                label = re.search(r'title="([^"]*)"', entry)
                text = re.search(r"<span[^>]*>([^<]*)</span>", entry)
                visible = html.unescape(text.group(1)) if text else ""
                count_match = re.match(r"\s*(\d+)\s*[\u00d7xX]", visible)
                count = int(count_match.group(1)) if count_match else 1
                reagent_name = (html.unescape(label.group(1)) if label
                                else re.sub(r"^\s*\d+\s*[\u00d7xX]\s*", "", visible))
                reagents.append((int(item.group(1)), max(1, count), reagent_name))
        src = re.search(r'data-src="([^"]*)"', row)
        rows.append({"kind": kind, "id": ident, "name": name,
                     "src": src.group(1) if src else "", "reagents": reagents})
    return rows


def load_site(refresh=False):
    by_item, by_name = {}, {}
    slugs = {slug for slug in PROFESSION_SLUG.values() if slug}
    for slug in sorted(slugs):
        path = os.path.join(SITE, slug + ".html")
        try:
            page = fetch(SITE_URL % slug, path, refresh).decode("utf-8", "replace")
        except Exception as error:  # network is optional once cached
            print("  no %s: %s" % (slug, error))
            continue
        rows = parse_site_profession(page)
        print("  %-14s %d recipes" % (slug, len(rows)))
        for row in rows:
            row["prof"] = slug
            if row["kind"] == "item":
                by_item.setdefault(row["id"], []).append(row)
            by_name.setdefault((slug, normalize(row["name"])), []).append(row)
    return by_item, by_name


def normalize(text):
    text = (text or "").replace("\u2019", "'").replace("\u2018", "'")
    text = text.replace("\u2013", "-").replace("\u2014", "-")
    return re.sub(r"\s+", " ", text).strip().lower()


# ---------------------------------------------------------------------------
# Merge
# ---------------------------------------------------------------------------

def select_variant(options, record):
    """Different recipes can share the output, even within one profession."""
    if not options:
        return None
    if len(options) == 1:
        return options[0]
    name = normalize(record.get("name"))
    named = [row for row in options if normalize(row["name"]) == name]
    candidates = named or options
    if len(candidates) == 1:
        return candidates[0]

    # Same-name seasonal variants can differ by only one reagent. Use the
    # older feed to identify the variant, but take counts from the client.
    ids = sorted(int(r[0]) for r in record.get("r") or [])
    matches = [row for row in candidates if sorted(r[0] for r in row["reagents"]) == ids]
    if len(matches) == 1:
        return matches[0]
    return candidates[0]


def main():
    refresh = "--refresh" in sys.argv
    os.makedirs(BUILD, exist_ok=True)

    feed_path = os.path.join(BUILD, "recipes.json")
    feed = json.loads(fetch(FEED_URL, feed_path, refresh).decode("utf-8"))
    records = feed["recipes"]
    items = {int(key): value for key, value in feed["items"].items()}

    print("site catalogue:")
    site_items, site_names = load_site(refresh)

    professions = sorted({r["prof"] for r in records if r.get("prof")})
    prof_index = {name: index for index, name in enumerate(professions)}
    categories = sorted({r.get("cat") or "Misc" for r in records})
    cat_index = {name: index for index, name in enumerate(categories)}

    used_items = set()
    for record in records:
        if record.get("item"):
            used_items.add(record["item"])
        for row in record.get("r") or []:
            used_items.add(row[0])

    # --- choose the reagent list per recipe ---------------------------------
    matched, unavailable, changed, added_items = 0, 0, 0, {}
    merged = []
    for record in records:
        recipe_id = record.get("id")
        if not isinstance(recipe_id, int):
            continue
        output = record.get("item") or 0
        profession = record.get("prof") or ""
        slug = PROFESSION_SLUG.get(profession)

        candidate = None
        if output and site_items.get(output):
            options = [row for row in site_items[output] if row["prof"] == slug]
            candidate = select_variant(options, record)
        if candidate is None and slug:
            options = site_names.get((slug, normalize(record.get("name"))))
            candidate = select_variant(options, record)

        flat = []
        if candidate is not None:
            matched += 1
            for item_id, count, name in candidate["reagents"]:
                flat.append((item_id, count))
                used_items.add(item_id)
                if item_id not in items:
                    added_items[item_id] = name
                    items[item_id] = {"name": name, "q": DEFAULT_REAGENT_QUALITY,
                                      "cls": DEFAULT_REAGENT_CLASS, "sub": "", "lvl": 0, "sell": 0}
            if [(int(r[0]), int(r[1])) for r in (record.get("r") or [])] != flat:
                changed += 1
            available = 1
        else:
            # No page exists for the gathering/Camping recipes; keep them.
            if profession in ("Fishing", "Herbalism", "Skinning") or record.get("cat") == "Camping":
                available = 1
            else:
                available = 0
                unavailable += 1
            for row in record.get("r") or []:
                flat.append((int(row[0]), int(row[1])))

        merged.append((recipe_id, output, record.get("qty") or 1, profession,
                       record.get("cat") or "Misc", flat, available,
                       record.get("name") or ""))

    # --- emit -------------------------------------------------------------
    subs, sub_index = [], {}

    def sub_id(name):
        name = name or "Misc"
        if name not in sub_index:
            subs.append(name)
            sub_index[name] = len(subs)
        return sub_index[name]

    lines = []
    write = lines.append
    write("--[[--------------------------------------------------------------------------")
    write("Salvage Deals - bundled crafting catalogue.")
    write("")
    write("Generated %s from wowforever.be's client recipe dump (%s) and the" % (STAMP, CLIENT_BUILD))
    write("public crafting feed (auctionhouse.tk.gg/api/recipes).  Reagents follow")
    write("the client dump, which carries the 2026-12-08 crafting-cost hotfix; the")
    write("feed, which the add-on used to trust for reagents, still had the old")
    write("numbers.  The feed still supplies every item's quality, class, item level")
    write("and vendor price.")
    write("")
    write("recipes[...][6] is 1 when the recipe exists in this client build and 0")
    write("when it does not (Season of Discovery recipes the Forever client never")
    write("had, and recipes the 2026-12-08 patch removed).  Rows with 0 are hidden")
    write("unless the player asks for them, and opening a profession window can")
    write("revive a row the moment the client verifies it.")
    write("")
    write("items[itemID]     = { name, quality, classID, subclassIndex, itemLevel, vendorSell }")
    write("recipes[recipeID] = { outputItemID, madePerCraft, professionIndex, categoryIndex,")
    write("                      { reagentItemID, count, ... }, available }")
    write("---------------------------------------------------------------------------]]--")
    write("")
    write("local ADDON, ns = ...")
    write("ns = ns or {}")
    write("")
    write("local D = {}")
    write("ns.Data = D")
    write("")
    write('D.stamp = "%s"' % STAMP)
    write('D.clientBuild = "%s"' % CLIENT_BUILD)
    write('D.source = "wowforever.be/tradeskills + auctionhouse.tk.gg/api/recipes"')
    write("D.generated = true")
    write("")

    write("D.professions = {")
    for name in professions:
        write('    "%s",' % esc(name))
    write("}")
    write("")
    write("D.categories = {")
    for name in categories:
        write('    "%s",' % esc(name))
    write("}")
    write("")

    write("D.items = {")
    for item_id in sorted(used_items):
        meta = items.get(item_id)
        if not meta:
            continue
        name = meta.get("name") or ("item " + str(item_id))
        quality = QUALITY.get(meta.get("q"), 1)
        class_id = CLASS.get(meta.get("cls"), 0)
        subclass = sub_id(meta.get("sub") if class_id else None) if meta.get("sub") else 0
        level = int(meta.get("lvl") or 0)
        sell = int(meta.get("sell") or 0)
        write('    [%d] = {"%s",%d,%d,%d,%d,%d},' % (item_id, esc(name), quality, class_id,
                                                     subclass, level, sell))
    write("}")
    write("")

    write("D.subclasses = {")
    for name in subs:
        write('    "%s",' % esc(name))
    write("}")
    write("")

    write("D.availability = {")
    write('    checked = "%s",' % STAMP)
    write('    source = "wowforever.be client recipe dump (%s)",' % CLIENT_BUILD)
    write("    unavailable = %d," % unavailable)
    write("}")
    write("")

    write("D.recipes = {")
    for recipe_id, output, made, profession, category, flat, available, name in merged:
        prof = prof_index.get(profession, 0) + 1
        cat = cat_index.get(category, 0) + 1
        reagents = ",".join("%d,%g" % (int(item_id), int(count)) for item_id, count in flat)
        write("    [%d] = {%d,%g,%d,%d,{%s},%d}, -- %s" % (recipe_id, output, made, prof, cat,
                                                          reagents, available, esc(name)))
    write("}")
    write("")

    text = "\n".join(lines) + "\n"
    with open(OUT, "w", encoding="utf-8", newline="\n") as handle:
        handle.write(text)

    print("")
    print("recipes           %d" % len(merged))
    print("  matched to site %d" % matched)
    print("  unavailable     %d" % unavailable)
    print("  reagents changed %d" % changed)
    print("  extra item meta %d" % len(added_items))
    print("items             %d" % len(used_items))
    print("bytes             %d" % len(text.encode("utf-8")))


if __name__ == "__main__":
    main()
