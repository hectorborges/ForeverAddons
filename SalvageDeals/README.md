# Salvage Deals

Ranks every craftable item in the game two ways, from the same live price book:

* **Salvage deals** — what its disenchant materials actually sell for, so "craft
  it, break it, sell what falls out" stops being a trick you know about one item.
* **Vendor flips** — what a vendor pays for the finished item, minus the cost of
  the materials, for **every** recipe including the ones that cannot be
  disenchanted (potions, food, bags, wands).

Built for the **WoW: Forever** client (Interface `16001`, `AllowLoadGameType:
forever`). `/sd` opens it.

```
+----------------------------------------------------------------------------------+
| [icon] SALVAGE DEALS                        1,344 crafts · 288/326 priced        |
|        craft it, break it, sell what falls out                    37 profitable    |
+-----------+----------------------------------------------------------------------+
| PROFESSION| [ Search item, reagent, profession ]        [Refresh] [Stop] [Scan]   |
|  All   2311|----------------------------------------------------------------------|
|  Alchemy 196| #  CRAFTED ITEM                 PROFESSION   COST   DE VALUE  PROFIT |
|  Blacksm 507| 1  [i] Green Lens · 49          Engineering  3g 10s   8g 55s  +5g 45s |
|  ...       | 2  [i] Bloodvine Lens · 65      Engineering  4g 20s  11g 02s  +6g 82s |
|            | ...                                                                  |
| QUALITY    |----------------------------------------------------------------------|
| Any Uncom | Green Lens · Engineering                                            |
| Rare Epic  | MATERIALS                       DISENCHANTS INTO                    |
|            | [i] Thick Leather   x8   4g     [i] Large Radiant Shard  1.00x  8g   |
| ONLY SHOW  | [i] Jade            x3   30s                                        |
| Profitable | Cost 3g 10s · DE 8g 55s net · profit +5g 45s (+176%) · table iLvl 46-50 |
| Known only |                                    [Search item] [Search materials] |
| Hide thin  |                                                                      |
| MIN PROFIT |                                                                      |
| [ 0g     ] |                                                                      |
| BUDGET     |                                                                      |
| [ no limit]|                                                                      |
+-----------+----------------------------------------------------------------------+
| 42 crafts ranked · 1g 44s to buy every one      288/326 priced · last scan 12m ago|
+----------------------------------------------------------------------------------+
```

## Why this exists

Green Lens is the classic example: an Engineering craft whose disenchant is
worth more than the crystal it is made from. The trick works because nobody
prices the *output* of a craft against the *inputs* — the auction house only
knows about items, not about recipes.

This addon does that comparison for **every** disenchantable craft at once, with
the live auction house as the only price source:

```
profit = (expected disenchant materials × their market price × 0.95) − material cost
```

and ranks the results, so the Green Lens of the week floats to the top by itself.

## Where the numbers come from

| Layer | Source | Why |
|---|---|---|
| Recipe catalogue | bundled `Data.lua` generated from **wowforever.be's client recipe dump** (`/tradeskills/forever/<profession>/recipes/`, build 1.60.1.70862) plus the server's public crafting feed (`auctionhouse.tk.gg/api/recipes`) | The site is scraped from the client itself, so it carries the **2026-12-08 crafting-cost hotfix** that changed the reagents of 191 recipes. The auction-house feed still served the pre-hotfix numbers, so it is only trusted for items now (quality, class, item level, vendor price) and for the Camping/gathering recipes the site has no page for. |
| Recipe truth | the client's `C_TradeSkillUI.GetRecipeSchematic` | Opening any profession window re-reads every recipe in it and replaces the bundled row. A read is stamped with the client build **and** the data snapshot, so a patch or a data update invalidates yesterday's reads instead of letting their old reagent counts win. |
| In this build? | the client's item database (`C_Item.GetItemInfoInstant`) and the bundled build stamp | 159 of the 2,494 catalogued recipes are not in this client build - Season of Discovery recipes the Forever client never took, and recipes the 2026-12-08 patch removed. They are hidden by default and never scanned. |
| Item facts | `C_Item` first, bundled catalogue second | quality, class, item level and vendor price decide the disenchant bracket and the vendor floor. |
| Disenchant odds | Classic/Forever bracket table in `Disenchant.lua` | The same table CraftPlan and Forever Disenchant Guide settled on after reconciling Auctionator's measured rows, Disenchant Buddy and the wiki; disputed rows are marked and surfaced in the tooltip. |
| Real results | the addon watches your own disenchants | A cast plus a bag diff identifies the item, the `You receive loot:` line gives the exact result, and the average replaces the table for that item. Custom items with no table can be *taught*. A bracket with a fixed outcome (one shard at 100%) is never overruled by a contradicting measurement — batched loot can inflate a count, so the table wins and the tooltip says so. |
| Prices | the live auction house, `C_AuctionHouse` | This client has no external price feed, so a typed-in or third-party price would invent deals. |

### The brackets this server changes

Two published-table quirks do not happen here:

* **Epic gear at item level 61+** always gives **one Nexus Crystal**. The
  Classic tables split it 50/50 between one and two (and stop at item level 80);
  `/sd epics classic` restores that split if you ever see a double.
* **Rare gear at 56-65** always gives **one Large Brilliant Shard**. The
  published table spends 0.5% of that roll on a Nexus Crystal instead, which is
  what made blues look like they could return two different things;
  `/sd rares classic` restores the crystal chance.

**Wands cannot be disenchanted at all** on this client, whatever their quality,
so they are never ranked - including the Enchanting-made wands. Everything else
follows the published table, and the tooltip always says which row was used and
why.

### Crafts that are not in this build

The public feed mixes several game versions together. 159 of the 2,494 recipes
it lists are **not in the Forever client**: Season of Discovery recipes the
server never took, and the batch of obsolete recipes the 2026-12-08 patch
removed. Ranking them invented deals for items nobody could craft, so the
bundled catalogue now marks every recipe as in this build or not, and the
window hides the rest by default:

* **In the game only** in the sidebar, or `/sd ingame on|off`;
* hidden crafts are left out of the scan plan too, so "Scan prices" no longer
  spends searches on their materials;
* the footer says how many are hidden (`... · 100 not in this build` in the
  salvage view, out of 159 catalogued recipes);
* opening a profession window and seeing one of them revives it immediately -
  the client is always the authority;
* the client's item database is a second opinion: if the client does not know
  the output item, the row is treated as out of build even when the bundled
  snapshot thinks otherwise.

The check is a snapshot: the two DBC sources age, and a later patch can add a
recipe the file has never seen. The client answer (profession window) fixes
that the moment you open it, and `tools/gen_data.py` refreshes the snapshot.

### Reading a price properly

Each item is stored as a small ladder of price levels, not one number, so
"buy 8 × Thick Leather" is priced against the actual listings — the 90c stack,
then the 1s 20c stack, and so on. If the ladder runs out, the missing units are
priced at the *deepest* price seen and the row is marked as a thin market
(amber). A recipe whose materials cannot be priced at all is kept out of the
ranking instead of being shown with a made-up cost.

## Scanning

Prices can only be read while the auction house is open. Press **Scan prices**:

* the first scan prices every material in the catalogue (552 items, about four
  minutes at the client's own search throttle);
* after that, **Scan prices** only refreshes what is missing or older than six
  hours, so a routine visit takes seconds;
* `/sd scan all` forces a full refresh;
* the footer shows progress, and **Stop** cancels without losing what was priced.

Searches are paced to stay under the client's documented limit (~100/minute),
retried once if the server drops one, and read in full when the result set is
paginated. Prices are remembered per realm and faction for 30 days; the age of
the oldest price behind a row is always shown.

## The window

* **Two tabs** — `Salvage deals` and `Vendor flips` under the title. The tab
  changes which profit the whole window ranks: disenchant value or vendor
  payout. The `DE VALUE` column becomes `VENDOR`.
* **Profession rail** — every profession with its craft count, plus quality
  chips and the two filters that matter: profitable only, and recipes you have
  actually learned (that one only filters after a profession window has been
  verified).
* **Margin floor** — the toolbar's `MARGIN >=` box defaults to **10%**, so a
  craft that earns 2% on its materials is hidden rather than ranked. Set it to
  `0` (or `/sd margin 0`) to see everything.
* **Profit floor** — the `MIN PROFIT` box defaults to **1s**, so crafts that
  earn copper-level profits are hidden; the footer shows the active floors.
* **Columns** — cost, expected disenchant value after the 5% cut, profit,
  margin, and a confidence dot: green = fresh prices and an agreed disenchant
  bracket, amber = an estimate somewhere (thin market, stale price, disputed
  bracket), red = a price is missing.
* **Sorting** — click any column header. Profit is the default; margin answers
  "what is the best use of 100g".
* **Detail panel** — click a row: every material with its own price, the exact
  disenchant table with chances, the vendor floor, the sample count when the
  value is measured, and buttons that search the item or all of its materials in
  Auctionator (or the auction house search box).
* **Search** — matches the item, the profession, the category and the reagents,
  so "jade" finds everything that uses Jade.
* **Shift-click** a row with the chat box open to insert an item link;
  right-click puts the link in the chat box.

## Vendor flips

Every recipe whose output has a vendor price is ranked by `vendor pays × items
made − material cost`. The vendor price is fixed, there is no auction house cut
and no deposit, so the number is what you get — the trade-off is that vendor
flips are usually thin and limited by how much you want to craft.

It also catches the recipes the salvage view cannot see: potions, food, bags,
rods and the Enchanting wands (which cannot be disenchanted at all, but can be
vendored). `/sd view vendor` switches without touching the mouse.

## In the auction house

A small **TOOLS** strip sits next to Auctionator's **Disenchant** button on the
Shopping tab: **Salvage Deals** and **Undercut Lab**. Each button toggles its
window and carries a gold underline while that window is open.

The button is found by walking Auctionator's frames for the Disenchant label
(with or without a count suffix) - nothing is hooked or wrapped, so a different
Auctionator build still works, and the search is retried while the tab is being
built. Without Auctionator the same strip parks at the bottom-left of the
auction house frame.

## Commands

| Command | Effect |
|---|---|
| `/sd` | show or hide the window |
| `/sd scan` | price missing/stale materials (auction house open) |
| `/sd scan all` | price everything again |
| `/sd stop` | stop a running scan |
| `/sd view salvage\|vendor` | disenchant ranking or craft-to-vendor ranking |
| `/sd sort profit\|margin\|value\|cost\|floor\|itemlevel\|name` | change the ranking |
| `/sd margin 10` | minimum margin on material cost (0 shows everything) |
| `/sd cut 5` | auction house cut used in the estimate |
| `/sd epics one\|classic` | epic iLvl 61+ disenchant count (one crystal here) |
| `/sd rares one\|classic` | rare iLvl 56-65 (one shard here, no crystal roll) |
| `/sd verify` | re-read the open profession window's recipes |
| `/sd ingame on\|off` | hide (or show) crafts that are not in this client build |
| `/sd learn on\|off` | learn from real disenchants (default on) |
| `/sd forget [name]` | forget measured disenchant results (all, or one item) |
| `/sd prices` | forget every stored price |
| `/sd data` | catalogue and price coverage |
| `/sd debug` | client capabilities, scan state and what is saved |
| `/sd reset` | restore defaults and put the window back in the middle |

## Honest limits

* **The auction house cut is 5%** by default (`/sd cut`). Deposits are ignored:
  they are refunded when the auction sells, so they do not change the profit of
  a sale that happens.
* **Disenchants are random.** The value is the long-run average; one batch lands
  either side of it. Rows built on the bracket table say so, and rows built on
  your own casts show the sample size. Fixed outcomes (a rare shard, an epic
  crystal) always show exactly one item, even if a measurement disagrees.
* **45 recipes sit above the last verified bracket** (rare items above item
  level 65). They are listed with no estimate rather than a guess — disenchant
  one and the addon learns the real result for that item.
* **Vendor flips have no market risk but a hard ceiling.** The vendor price does
  not move, so the profit per craft is exact; the limit is how many you care to
  craft and the fact that anyone else can see the same flip.
* **Sell-through is not modelled.** Profit per craft is not profit per day; a
  deep market for the dust and a dead market for the item look the same here.
* **Thin markets are labelled, not filled in.** If the listings cannot cover the
  recipe, the cost is an estimate at the deepest price and the row is amber.
* **The catalogue is a snapshot.** The client overrides it recipe by recipe
  whenever a profession window is opened; `/sd verify` does it on demand. A
  recipe the snapshot marks as out of build is hidden until the client shows it.
  Because client reads are stamped with the build that made them, a game patch
  invalidates the whole stored set - open a profession window to rebuild it.

## Regenerating the catalogue

`tools/gen_data.py` scrapes wowforever.be's recipe pages, merges them with the
auction-house feed and rewrites `Data.lua`:

```
python tools/gen_data.py            # uses the cached pages in .build/
python tools/gen_data.py --refresh  # re-downloads the pages and the feed
```

Re-run it after a content patch: the site follows the client build, so the
reagent lists, the removed recipes and the "not in this build" flags all move
together. The `--refresh` flag is what you want after a hotfix. The client still
overrides the file recipe by recipe whenever a profession window is opened, so a
missed patch is corrected in game as soon as you look at that profession.

The generator needs only the Python standard library, and the two source
snapshots are cached in `.build/` so re-runs do not re-download.

## Tests

The maths, the catalogue, the filters, the loot parser and the window's refresh
path all run offline:

```
python tests/run_tests.py
```

Requires `lupa` (`pip install lupa`). The suite loads a mock Forever client,
then every file in the `.toc` in order, then 167 assertions.
