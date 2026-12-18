# Salvage Deals

Compare crafting equipment and buying it directly to disenchant. The ranking
uses the recipe catalogue, equipment prices and expected material proceeds
after the auction cut. The vendor tab compares merchant payouts.

Built for the **WoW: Forever** client (Interface `16001`, `AllowLoadGameType:
forever`). `/sd` opens it.

## Find the fastest disenchant deals

1. At the auction house type **`/sd top`**. This opens **Discover G/H**,
   clears its temporary search, includes both routes and sorts by estimated
   gold per active hour. **All deals** does the same in the window.
2. Set **Arcane Salvager** to match how you plan to disenchant. Enter your
   average seconds per purchase, craft and disenchant in the left panel.
   Press Enter for each change. Include the overhead you spend on each action.
3. Click **Scan prices**. Choose **Buy and DE** or **Craft and DE** for a
   temporary comparison within that route. Reopening Discovery resets the
   route, search and sort. **Filtered DE** keeps your usual filters.
4. Click **Verify top 10** to look up prices for up to ten visible rows
   in order. It skips recent full searches, shares lookups across rows,
   and spends no gold. Prices can move and the list reranks. Repeat to
   check additional rows, or select one row and click **Verify**.
5. Review the selected quantity, total investment, expected net profit and
   **Batch** gold/hour. This rate uses the selected quantity's cost across
   price tiers. The main table compares a single buy or a single craft.

| Marker | Meaning |
|---|---|
| `~` | Optimistic hourly estimate assuming the minimum input price holds across the whole recipe. Verify quantities first. |
| `!` | The deal appears profitable but exceeds a spending limit or misses a profit or ROI minimum. Hover for the reason. The purchase checks still apply. |
| `Craft?` | The addon hasn't confirmed that you know the recipe. Open the profession to check. Buying equipment needs no recipe. |
| Amber buy cost | The scan found a minimum price. Verify current auctions before sizing the purchase. |
| `Short` | The observed supply cannot cover one craft. No hourly rate is projected. |

Discovery looks for positive DE estimates among available recipes and priced
equipment in the catalogue. It includes deals outside the usual display
filters, even if `/sd buys off` is set for Filtered DE. It still needs input
prices and a disenchant estimate. Missing sale prices contribute zero and
suppress the hourly rate. For an absent result try `/sd why mithril`.

```
+----------------------------------------------------------------------------------+
| [icon] SALVAGE DEALS                        1,214 crafts · 288/326 priced        |
|        craft it, break it, sell what falls out                    37 profitable    |
+-----------+----------------------------------------------------------------------+
| PROFESSION| [ Search item, reagent, profession ]        [Refresh] [Stop] [Scan]   |
|  All   2311|----------------------------------------------------------------------|
|  Alchemy 196| #  CRAFTED ITEM                 PROFESSION   COST   DE NET    PROFIT |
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
| In this build / this season? | the client's item database (`C_Item.GetItemInfoInstant`), the bundled build stamp, and `C_Seasons.GetActiveSeason()` | 159 recipes are not in the client build (128 Season of Discovery recipes the server never took, 31 removed by the patch), and another 159 are Season of Discovery recipes the client ships but a Forever realm does not release. All 318 are hidden by default and never scanned; on a real SoD realm the season check releases the 159 again. |
| Item facts | `C_Item` first, bundled catalogue second | quality, class, item level and vendor price decide the disenchant bracket and the vendor floor. |
| Disenchant odds | Classic/Forever bracket table in `Disenchant.lua` | The same table CraftPlan and Forever Disenchant Guide settled on after reconciling Auctionator's measured rows, Disenchant Buddy and the wiki; disputed rows are marked and surfaced in the tooltip. |
| Real results | the addon watches your own disenchants | A cast and a bag change identify the item. The loot message supplies the result. Variable brackets use the table until 100 matching observations. An item without a table can use recorded drops immediately. A fixed outcome wins over a contradictory observation. |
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

### Crafts that are not released here

The public feed mixes several game versions together, and the Forever client
ships Season of Discovery data that the realm never releases. Two groups are
therefore excluded:

* **Not in the client build** — 159 recipes: 128 Season of Discovery recipes the
  server never took, and 31 obsolete recipes the 2026-12-08 patch removed
  (Stormcloth, the Ironforge set, the gnomish/goblin radios, Onyxia Scale
  Breastplate, …).
* **Season of Discovery only** — 159 recipes the client ships with
  `SEASON OF DISCOVERY` data but that are not released on a Forever realm. They
  are released again automatically if the client reports an active
  Season of Discovery (`C_Seasons.GetActiveSeason() == SeasonOfDiscovery`), the
  same check AtlasLoot and Disenchant Buddy use.

That is 318 catalogued recipes, 230 of them disenchantable, hidden by default:

* **Released only** in the sidebar (was "In the game only"), or
  `/sd ingame on|off`;
* hidden crafts are left out of the scan plan too, so "Scan prices" no longer
  spends searches on their materials;
* the footer says how many are hidden (`... · 230 not released here`);
* the detail panel says *Season of Discovery only* for a SoD craft you choose to
  show;
* opening a profession window and seeing a missing recipe revives it - the
  client is always the authority;
* the client's item database is a second opinion: if the client does not know
  the output item, the row is treated as out of build even when the bundled
  snapshot thinks otherwise.

The build check is a snapshot: the sources age, and a later patch can add a
recipe the file has never seen. The client answer (profession window) fixes
that the moment you open it, and `tools/gen_data.py` refreshes the snapshot.

### Reading a price properly

Each item is stored as a small ladder of price levels, not one number, so
"buy 8 × Thick Leather" is priced against the actual listings — the 90c stack,
then the 1s 20c stack, and so on. If the ladder runs out, the missing units are
priced at the *deepest* price seen and the row is marked as a thin market
(amber). A recipe whose materials cannot be priced at all is kept out of the
ranking instead of being shown with a made-up cost.

Everything in the ladder is a **unit price**. That matters most for plain item
auctions (anything the auction house sells outside the commodity window): this
client reports the buyout as *the price of one item* together with how many are
on offer at that price, so a listing of 20 × Ornate Spyglass at 38s each comes
back as "20 available, 38s". Reading that buyout as a stack total and dividing
it by the quantity is what once turned 38s into 1s 90c — and a stack of 83
Copper Rods, 28c each with a 24c vendor price, into 0.34c each. The book
keeps up to 40 distinct price levels. Quantities beyond that cap do not
count toward the supply quoted at the last stored price.

## Scanning

Prices can only be read while the auction house is open. Press **Scan prices**.

### How the fast scan works

The price list includes reagents, disenchant materials and eligible finished
items when Buy rows are enabled. The fast scan uses the Buy tab's browse
query and asks for categories containing crafting materials first.

It does *not* ask for the whole auction house at once. The client builds and
sorts the entire result list before showing the first page, so a single
everything-now query freezes the frame on a busy realm. Instead the scan walks
the map one **class/subclass slice at a time** (Trade Goods alone is cloth,
leather, metal, herbs, enchanting, elemental...), reads each slice, and moves
on. Every query stays small enough for the client to answer without hitching,
the queries are unsorted (sorting a slice is the expensive part), and there is
a short pause between slices so the frame catches up. A slice that turns out to
be huge is cut off at a fixed row budget and the rest of it is left to the exact
scan.

* **Missing listings.** A complete sweep with good coverage removes old
  quotes for missing items. Exact searches check gaps. When more than 200
  items are missing, the automatic follow-up checks materials and any
  remaining cached prices. Use `/sd scan full` to check every eligible output.
* **Browse prices.** The summary gives a minimum unit price and total supply.
  Only some of those units may sell at the minimum. Confirm large purchases
  with an exact search. For a bare buyout with no unit field the scan tries
  the lot price first and uses the vendor value as a fallback check.

If the auction house never answers a browse query (some builds reject an empty
search), the scan notices within a few seconds and falls back to the exact
one-search-per-material sweep on its own. `/sd scan full` asks for that exact
sweep directly, and turning **fast scan** off (`/sd fast off`) keeps every price
on it.

* the first scan walks the current price list;
* **Scan prices** uses a fresh browse sweep when fast scan is enabled and
  supported. This picks up price changes even on recently searched gear.
  A changed minimum replaces older depth and requires a new quantity check.
  With only slow scanning available, the button fills missing and stale prices.
* `/sd scan` fills gaps and refreshes prices older than six hours.
* `/sd scan all` re-prices everything; `/sd scan full` does it the slow, exact
  way;
* the footer shows progress, and **Stop** cancels without losing what was priced.

When the fast scan checks gaps, the footer keeps the browse count visible.
The extra prices count covers only the follow-up searches. A completed
search without a buyout is counted separately from a failed request.

Exact searches are paced to stay under the client's documented limit
(~100/minute), retried once if the server drops one, and read in full when the
result set is paginated. Prices are remembered per realm and faction for 30 days;
the age of the oldest price behind a row is always shown.

## Protecting a purchase

1. Select the craft or finished item in `/sd`. The ranking is per craft or
   per item. **Verify** requests exact listings for the selection. A fast
   browse minimum can identify a candidate, but cannot establish the cost
   of buying every listed unit. Rows that need a quantity check say **Verify**.
2. Review **Use N** for the best affordable quantity. Press it to preview
   the full batch. You can also type `/sd batch 131` or select **x1**.
   The model walks ascending unit prices, checks every additional craft,
   and stops at the available listings, wallet, spending caps or profit
   floor. It considers up to 999 crafts or 40 direct purchases. It assumes
   a fresh order, with no credit for unrelated stock already in your bags.
3. Click the material or Buy button to request its current quote. Review the
   new cost and expected profit, then click again to buy. The addon checks
   prices, limits and quantity on both clicks and when the quote arrives.
   A stale price, missing price, changed order or excessive quote stops
   checkout. Verify again and review the new selection.
4. The selection retains receipts across row switches during this UI session.
   **New x1** starts a new batch. A UI reload also clears the working batch.
   Commodity orders pass their actual quote to CraftPlan's AH ledger when
   it is loaded. Vendor inputs use CraftPlan's learned merchant offers.
   Buy those supplies at the merchant. Purchases through other controls
   are outside Salvage Deals' protection.

The effective ROI floor is the higher of Salvage Deals' margin and
CraftPlan's minimum ROI. The maximum drop in expected profit defaults to
CraftPlan's setting or 10% when running standalone. A local `/sd risk 5`
can tighten that allowance. With a 10% allowance and 6g of projected profit,
all higher quotes in the selection together can consume up to 60s.
`/sd risk inherit` restores the inherited limit. A new verification
establishes a new reference.

Disenchant deals use Salvage Deals' own output prices, auction cut, Salvager
setting and measured yields. The panel shows the sample count for measured
values. Small samples can be misleading. Vendor flips use the merchant
payout. A commodity quote gives a total, so the marginal check scales the
verified price tiers proportionally. The batch cost uses the quoted total.

## The window
* **Discover G/H** compares both routes. **Filtered DE** uses your saved
  display filters. **Vendor flips** changes the payout column to `VENDOR`.
* **Profession rail** — every profession with its craft count, plus quality
  chips and the two filters that matter: profitable only, and recipes you have
  actually learned (that one only filters after a profession window has been
  verified).
* **Margin floor** defaults to 10% on a new profile. `/sd margin 0` clears
  the local floor. A higher CraftPlan minimum still applies.
* **Profit floor** — the `MIN PROFIT` box defaults to **1s**, so crafts that
  earn copper-level profits are hidden; the footer shows the active floors.
* **Columns** — cost, expected disenchant value after the 5% cut, profit,
  margin, and a confidence dot: green = fresh prices and an agreed disenchant
  bracket, amber = an estimate somewhere (thin market, stale price, disputed
  bracket), red = a price is missing.
* **BEST** multiplies profit by the absolute margin so losses stay negative.
  The best positive score on screen sets the scale at `100`.
* **DE NET** shows expected sale proceeds after the auction cut. Select a
  row to see the gross and net values per disenchant. Profit deducts the
  acquisition cost once. The modified Forever Disenchant Buddy tooltip
  shows base and Salvager gross values plus net for the selected mode.
  It shares the cut and bonus settings when Salvage Deals is loaded.
  Its material prices and drop table remain independent. If a complete
  Salvage Deals buy row has a different net value, both values appear.
* **GOLD/H** estimates net profit per hour of active work. Click the heading to
  sort, or use `/sd sort gph`. Hover a row for the seconds per cycle. A dash
  means cost or payout is incomplete. The rate uses the same net profit as
  the row, with the auction cut already applied to disenchant proceeds.
  Divide profit in copper by 10,000 and multiply by `3600 / seconds`.
  One cycle starts with either a purchase (2 seconds) or a craft including
  input handling (70 crafts per hour, about 51.43 seconds). Add 3 seconds
  per item disenchanted. Vendor flips skip this step. These times are
  adjustable assumptions. Use `/sd time` to inspect them and `/sd time 2 5 3`
  to set 2 seconds per buy, 5 per craft and 3 per disenchant.
  The rate assumes the same price for each cycle. Supply, travel, posting,
  sale delays and unsold materials can reduce actual earnings.
* **Price ceiling** rounds the net value down to whole copper. The craft
  ceiling covers materials for one craft, including every item it produces.
  The buy ceiling applies to one finished item. A browse summary only gives
  an upper bound on how many units are available below that price.
* **KIND — `Craft` or `Buy`** — the same item appears twice when the auction
  house is also selling it: once for making it and once for **buying it
  outright** and breaking that down. The `Buy` row costs what one of them costs
  on the auction house instead of what its materials cost, and its profit and
  margin follow from that price, so the pair answers "make it or buy it?"
  directly. An item with no auction price gets no `Buy` row (there is nothing to
  buy). `/sd buys off` hides them; `/sd buys on` brings them back. The price
  scan asks for the crafted items as well as the reagents, which is what makes
  the `Buy` side possible at all, and a `Buy` row is not a recipe row: *Recipes
  I know* and *Released only* do not hide it, because flipping an item does not
  need the recipe that makes it.
* **Sorting** — click a sortable column heading to rank by that metric.
  Click again to reverse the order. Discovery starts with the highest GOLD/H.
* **Arcane Salvager** — a tick box under the filters, on by default. On a
  **green** item the salvager's buff gives the material that dropped a second
  roll: +1 dust or essence at a chance (50% by default, a community estimate).
  The ranking therefore counts, per material type, `drop chance × bonus` more
  material — dust 75% becomes +0.375 a disenchant, essence 20% becomes +0.100,
  and shards are untouched because the buff does not roll them. Blue and purple
  items are unaffected, and measured disenchants are left exactly as observed
  (buff included or not). Untick it to rank greens without the buff;
  `/sd salvager bonus <pct>` changes the chance once better testing pins it
  down, and `/sd salvager on|off` does the same from chat.
* **Personal drops** stay saved. For items with a variable drop table, the
  addon waits for 100 matching casts of that item before using a personal
  average. This is a noise guard. Even 100 casts average only five hits of
  a 5% drop. For green gear the addon records the Salvager checkbox at cast
  start and keeps the two settings separate. The checkbox represents your
  assumption about the buff. Earlier untagged casts remain in your history
  and count toward neither setting. Measured averages include the actual
  drops and receive no further bonus.
* **Detail panel** — click a row: every material with its own price, the exact
  disenchant table with chances, the vendor floor, the sample count when the
  value is measured, and buttons that search the item or all of its materials in
  Auctionator (or the auction house search box). The panel grows with the
  recipe: a craft with eight materials shows eight rows, never a "(+4 more)".
* **Buy from the panel** offers the qualifying quantity and never forces a
  minimum order of one. Individual auctions are checked again by listing
  ID and price. Unverifiable lots open the game's own search for review.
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

**Search materials** puts both halves of the row into Auctionator's shopping
list: what the craft eats and what its disenchant gives back, so the value of
the output is on screen next to the cost of the input.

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
| `/sd top` | open Discover G/H with both routes and no saved display filters |
| `/sd scan` | price missing/stale materials (auction house open) |
| `/sd scan all` | price everything again (browse sweep) |
| `/sd scan full` | run an exact search for each item in the current price list |
| `/sd fast on\|off` | use the browse sweep for full scans (default on) |
| `/sd stop` | stop a running scan |
| `/sd view discover\|salvage\|vendor` | discovery, filtered disenchant ranking or vendor ranking |
| `/sd sort profit\|margin\|best\|gph\|value\|cost\|floor\|itemlevel\|name\|kind` | change the ranking |
| `/sd time [buy craft disenchant]` | show or set seconds per action |
| `/sd buys on\|off` | rank buying the item outright beside making it (default on) |
| `/sd why <item>` | why a row is (not) in the list, with its cost, break-even and the filter that hid it |
| `/sd margin 10` | require 10% ROI on material cost |
| `/sd risk 10` | allow a 10% profit drop, subject to any tighter CraftPlan limit |
| `/sd risk inherit` | follow the CraftPlan profit-drop limit |
| `/sd batch 131` | preview 131 crafts for the selected recipe |
| `/sd cut 5` | auction house cut used in the estimate |
| `/sd epics one\|classic` | epic iLvl 61+ disenchant count (one crystal here) |
| `/sd rares one\|classic` | rare iLvl 56-65 (one shard here, no crystal roll) |
| `/sd verify` | re-read the open profession window's recipes |
| `/sd ingame on\|off` | hide (or show) crafts that are not released on this realm |
| `/sd learn on\|off` | learn from real disenchants (default on) |
| `/sd forget [name]` | forget measured disenchant results (all, or one item) |
| `/sd salvager on\|off` | count the Arcane Salvager buff on greens (default on) |
| `/sd salvager bonus 50` | the bonus chance the salvager uses, in percent |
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
reagent lists, the removed recipes and the "not released here" flags all move
together. The `--refresh` flag is what you want after a hotfix. The client still
overrides the file recipe by recipe whenever a profession window is opened, so a
missed patch is corrected in game as soon as you look at that profession.

The generator needs only the Python standard library, and the two source
snapshots are cached in `.build/` so re-runs do not re-download.

## Companion API

`_G.SalvageDealsAPI` exposes the price book, model and settings for other addons. `DisenchantValue(itemID, cut)` returns the current disenchant value (net of the requested cut), the disenchant estimate, and a reason when no estimate exists. QuickBuy uses it for its More Info panel and its max-from-value buttons, so those numbers match this window.

## Tests

The maths, the catalogue, the filters, the loot parser, the buy-two-clicks
flow and the window's refresh path all run offline:

```
python tests/run_tests.py
```

Requires `lupa` (`pip install lupa`). The suite loads a mock Forever client,
then every file in the `.toc` in order. It runs the main suite, the batch and
purchase checks in `tests/protection.lua`, and the Runed Mithril Hammer and
Dazzling Mithril Rapier replay in `tests/flips.lua`.
