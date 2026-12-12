# WritCrate

A World of Warcraft: Forever addon that answers one question: **what is the
cheapest way to buy reputation with the trade faction, and how many do I still
need?**

It covers both halves of the supply-faction economy:

| | Writs | Crates |
|---|---|---|
| Item | Craftsman's Writ: *X* | Waylaid Crate: *X* |
| Pays | **reputation** (175 / 225 / 300) | **Merchant's Favor** (5–40) + a little silver |
| Repeatable | yes, but each *specific* writ can only be handed in once per reset | yes |
| Route | buy the writ + the crafted item it asks for | buy the empty crate + **one** of its bundles |

Reputation fed by writs goes to **Azeroth Commerce Authority** (Alliance,
faction 2586) or **Durotar Supply and Logistics** (Horde, faction 2587), on the
classic ladder: 3,000 / 9,000 / 21,000 / 42,000 for Friendly → Exalted.

Crates do **not** give reputation for a plain turn-in. They pay favor, which is
what buys the recipes. The only repeatable crate→reputation route is *Crate
Return*, 50 rep per crate for a 15-favor receipt — the addon says so in the
header rather than pretending otherwise.

## How to use it, day to day

1. **Open it** — click the coin beside your minimap, or type `/wc`.
2. **Look at the top two rows.** The header tells you where you stand
   (`Honored · 200 / 12,000 · Revered`, `11,800 to go`) and how much reputation
   is still on the table. Press **Target ▾** to aim at a different rank.
3. **Read the list.** The top row is the best value. `Cost/Rep` is green when it
   is cheap for the reputation it gives, red when it is not.
4. **Click a row.** The bottom panel lists exactly what to buy and what it
   costs, already netting off anything you are carrying.
5. **Buy it** — `Buy all`, or right-click the row. Press again on the next row.
   To buy just one thing, **click that line in the bottom panel**:
   - a **trade good** (bars, cloth, herbs, potions, bombs) is bought on the spot;
   - a **stack-listed item** — the writ itself, crafted gear — is *priced* on the
     first click and bought on the **second**, because the client only permits a
     purchase from inside a click and a search answers in an event. If the item
     was already looked up, one click is enough.
   - hover a line to see both hints; right click sets a manual price for it.
6. **Turn it in**, and the addon records it: the row greys out and the `Done`
   column updates. You cannot accidentally buy the same writ twice.

The footer shows the cheapest whole route at all times, e.g.
*"Cheapest route to Revered: 23 writs for 3,410g"*.

### Never doing the same writ twice

The addon keeps its **own turn-in history**, because the client's quest flag is
not enough on its own. Every `QUEST_TURNED_IN` is recorded with a count and a
timestamp (`WritCrateDB.turnedIn`), and `Done` shows what happened:

| Done column | Meaning |
|---|---|
| `today` (green) | already turned in since today's daily reset |
| `3×` (grey) | turned in 3 times in total, last one before today |
| `done` (red) | the client says this one is flagged complete |
| `—` | never turned in as far as the addon knows |

`Already turned in:` in Settings cycles how those are treated:

- **hide today** (default) — today's writs are hidden, so each reset you get a
  fresh list of what is still worth doing.
- **hide ever** — anything ever turned in is hidden. Use this if a given writ
  really is a one-off for you, or if you want to work through the whole pool.
- **show all** — nothing hidden; the `Done` column tells the story.

`Clear history` in Settings (or `/wc mark` and `/wc unmark` on a selected row)
lets you fix up the record by hand — useful if you turned something in while the
addon was disabled.

History is per character, keyed on the quest id, so it follows the writ rather
than the item you happened to buy.

### One trip at a time

Writs are handed in at **101 different NPCs across 31 zones**, so a flat list
means flying back and forth. The list is therefore **grouped by hand-in NPC**:

```
Spek · Riverglades (76.9, 54.1) · 5 writs · 585 rep · 2,140g
   Black Mageweave Vest     225 rep    420g   ...
   Mana Potion              225 rep    510g   ...
Swift Boots · Riverglades · ...
```

- Headings are ordered **zone by zone**, so the list reads like a route.
- Inside each heading the writs stay **cheapest first**, so you know which of
  that NPC's writs to buy first.
- **Left click a heading** to show only that NPC; the button next to the search
  box says which one you are focused on, and `All turn-ins` clears it.
- **Right click a heading** to copy a `/way Dustwallow Marsh 76.9 54.1` line for
  TomTom or the chat box.
- The **`All turn-ins ▾`** dropdown filters by whole zone, for when you want one
  trip per zone rather than one per NPC.
- Settings → **Group by** cycles *hand-in NPC / zone / off*.

The footer's cheapest-route plan respects the filter, so focusing one NPC tells
you what that NPC's batch costs.

## What the window does

- **Sortable table**, cheapest first by default (cost per reputation, cost per
  favor). Click any column header to sort by cost, reputation, level, name, the
  number needed or the total to your target; click again to reverse.
- **Your standing, live**: rank, progress inside the rank, and what is still
  missing to the target you pick (defaults to the next rank / next favor price).
- **How many you need**: for every row, the number of writs or crates it would
  take to reach the target and what that costs at *that* row's price.
- **The cheapest whole route** in the footer, computed best-value-first. Writs
  are counted once each, so it never plans to hand in the same one twice.
- **Warn when it is impossible**: if the reputation left in the writs you have
  not turned in cannot cover the gap, the header turns red and says so.
- **Turn-in history** in the `Done` column, the detail pane and the tooltip.
- **Detail pane** listing exactly what to buy (and what you already have in your
  bags), with **Buy all**, **Auctionator list** and **Copy list**.

## Buying

Click **Buy all** (or right-click a row) and the addon:

1. counts the items it needs — empty crate/writ plus the materials or the
   crafted item, minus whatever is already in your bags;
2. **if every item is bulk-buyable** (a trade good — bars, cloth, herbs, and
   potions/bombs), buys them one after another through the client's own
   commodity purchase, so you can keep pressing the same button;
3. **otherwise** hands the whole basket to **Auctionator's Buy tab** in one
   search.

The distinction matters: the writ itself and most crafted gear are *not*
bulk-buyable, so they are bought as an individual auction instead — see below.
A basket that mixed the two used to buy the trade good and quietly drop the
writ, so the queue now only runs when it can buy **everything**. If the
Auctionator list is unavailable or refuses, the addon buys what trade goods it
can and says exactly what is left for you to buy by hand.

### Buying the writ itself

The writ is sold as an individual auction, so the addon buys it with a real bid
rather than a search. On this client `C_AuctionHouse.PlaceBid` is *protected* —
it is refused when called from an event or a timer and only works inside your
own click. A search answers in an event, so the two cannot happen in one click:

1. **first click** on the writ line searches it; the line turns **red** and says
   `looking up…`,
2. the answer is picked up by the browse event *or* by the addon's own short
   poll (the client does not always announce an item search), and the line turns
   **green** with the cheapest buyout,
3. **second click** buys that listing.

If the answer never comes the line stops being red after a few seconds and says
so, rather than sitting there. If a previous search left results cached, the
first click buys straight away. Nothing is bought from a stale listing: a price
is held for 30 seconds and then released.

**Auctionator list** always takes route 3. **Copy list** puts the plain
`20x Copper Ore` shopping list on the clipboard.

Crafted items (armour, weapons) are sold as stacks rather than as commodities,
so they always go through the Auctionator list.

Auctionator has changed the shape of its list call between releases, so both are
tried in turn — `MultiSearchAdvanced` with structured terms (which carries the
quantity), then `MultiSearch` with plain item names. If neither accepts the
list, the footer says so, chat prints the underlying error, and the
`Copy list` button still gives you the shopping list to paste. `/wc debug`
reports which list calls your Auctionator offers and the last failure reason.

## Prices

Prices come from **Auctionator's published API**
(`Auctionator.API.v1.GetAuctionPriceByItemID`) — the addon only reads that one
documented entry point, never Auctionator's internals. If Auctionator is missing
or has not scanned recently, prices can be typed in by hand: open **Settings**
and either set a manual price or use the `/wc prices` report.

## Commands

```
/wc                      open or close
/wc writs | crates       switch tab
/wc sort cost|rep|favor|ratio|level|name|total|done
/wc hide                 cycle turned-in filtering (today / ever / show all)
/wc group                cycle grouping (hand-in NPC / zone / off)
/wc all                  clear the turn-in filter
/wc mark | /wc unmark    record or remove the selected writ by hand
/wc minimap              show or hide the minimap button
/wc prices               which price source is in use
/wc reset                clear settings, manual prices and history
```

## Settings

- count the writ/crate itself in the price (off if you already own one)
- skip items already in your bags
- use Auctionator prices
- buy through the commodity queue (off = always use the Auctionator list)
- show the minimap button
- **Already turned in** — cycle hide today / hide ever / show all
- **Group by** — hand-in NPC / zone / off
- **Reputation bonus %** — for Diplomat-style legacy perks, applied to the
  reputation each writ shows
- **Reset prices** / **Clear history**

## Install

The folder is already in `Interface\AddOns\WritCrate`. Restart the client or
`/reload`, and enable **WritCrate** on the addon list. It loads with **no
required dependencies**; Auctionator is optional but recommended.

## Development

```powershell
python tests/run_tests.py
```

`tests/run_tests.py` compiles every `.lua` file with a real Lua runtime and then
runs two suites against a stubbed client:

- `tests/logic_test.lua` — catalogue size, cost maths, cheapest-bundle
  selection, sorting, planning, turn-in history and its three hide modes,
  filtering, money formatting (82 checks).
- `tests/ui_test.lua` — replays start-up, builds the window, refreshes both
  tabs, sorts by every column, selects rows, records and clears turn-ins, drives
  the minimap button, opens settings/dialogs and runs the slash commands
  (85 checks).

`tools/gen_data.py` regenerates `Data.lua` from the recorded game data
(150 writs, 30 crate types, 96 material ids). Do not edit `Data.lua` by hand.

## Data notes

Every number in `Data.lua` is game data: quest ids, item ids, bundle sizes,
reputation values, required levels and turn-in zones. Reputation per writ is
175 / 225 / 300 for the Journeyman / Expert / Artisan ranks, and the minimum
player level is 10 / 20 / 35. Crate favor is 5/10, 10/20, 15/30 and 20/40 by
tier and quality, where the green (crafted-material) families pay double.
