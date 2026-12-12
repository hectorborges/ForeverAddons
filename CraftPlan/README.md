# CraftPlan

Multiply a profession recipe: see every reagent you need for *N* crafts, then
click a reagent to buy the shortfall at the auction house — see which reagent is
driving the price, how far it is from normal, whether a cheap listing is only a
teaser, when the plan is usually cheapest, compare selling the crafted item with
disenchanting it, find the craft count that leaves the most profit at the
current prices, and see what each auction-house visit cost against what the
batch it bought should return.

Built for the **WoW: Forever** client (Interface `16001`), which runs the modern
retail professions and auction-house APIs.

Extract the zip into `_forever_/Interface/AddOns` so the manifest is at
`AddOns/CraftPlan/CraftPlan.toc`. Reload the UI and select a recipe in your
profession window. CraftPlan runs standalone. Auctionator enables the optional
shopping-list search. Use **Prices** at the auction house to build your first
price estimates.

---

## The panel

```
 [icon] Green Lens                     x5
        makes 5    2 short    ~3g 10s    DE +2g 50s
        +18% - Jade +4s 50c - 1 lowball
        SPENT 512g 40s  -  RETURNS 704g 10s
 CRAFT  [-][ 5 ][+]        1  5  10  25
 * Checking the price of 15 x Jade...
 ------------------------------------------
   REAGENT          MARKET    NEED     HAVE+MAIL
 | Jade               +38%      15       2 +15
 | ~1g 44s for 13
 | Wildvine           thin      10       0
 | ~2g 5s for 10
 ------------------------------------------
 [ Buy 15 x Jade  -  1g 24s ]
 [ Buy next ] [ Profit ] [ Market ] [ Prices ]
 [x] Check mail
```

`NEED` is how many the plan calls for, `HAVE+MAIL` is what you hold plus what is
waiting in the post or still on its way from a purchase you just made.

* **Quantity** — type it, use `+`/`-`, scroll the wheel over the box, or click a
  preset (the active preset is highlighted). A typed value applies **as you
  type** — it does not wait for Enter — and the whole bill, including the amount
  a click will buy, follows immediately.
* **Reagent rows** carry three signals at once: a coloured left accent (red =
  short, green = covered, amber = being looked up), a thin progress line showing
  how much of that reagent is held, and the numbers `have` / `+in the mail`.
* The **market line** under the header says why the total is where it is:
  `+18% - Jade +4s 50c - 1 lowball`. Hover a reagent for the depth-aware price,
  its normal price, and any teaser; click **Market** for the full table.
* The **profit line** beside the cost, for example `DE +2g 50s`, is the best
  route for the batch. Hover it for the sell-versus-disenchant split or click
  it for the full profit window; the **Profit** footer button and `/cp profit`
  do the same.
* The **session line** under the market line is this auction house visit:
  `SPENT 512g 40s  -  RETURNS 704g 10s`. Hover it for the breakdown, click it
  for the Session window with every purchase and the previous visits.
* The **MARKET** column on each reagent carries the short version: `+38%`,
  `-12%`, `short`, `thin`, `capped`, and so on. Hover or click the `MARKET`
  heading, use **Legend** in the Market window, or run
  `/cp markethelp` for the full legend.
* **Prices** — each reagent shows what the *shortfall* costs (`~1g 44s for 13`),
  and the header shows the total for the whole bill, both scaled by the craft
  count. The tooltip breaks it down: cheapest unit price, cost of the shortfall,
  and cost of the full requirement, plus the listings shown.
* **Bottom progress line** fills as the whole bill is satisfied.
* **Status line** always says what the auction house is doing — no need to read
  chat.
* **Check mail** adds mailbox stock and incoming purchases to the plan's
  `HAVE` column. Turn it off to use bag stock and any bank stock you enabled.
  Sale payments still count toward projected gold in the disenchant window.
  CraftPlan remembers this setting.
* Hover a row for exact counts; click to buy the shortfall; shift-click to only
  list the auctions.

## Prices

CraftPlan scans the auction house for reagents, interchangeable alternatives,
finished items and disenchant materials. It treats each answer as current for
10 minutes. Sale values always use auction prices.

For supplies sold by merchants, opening the shop teaches CraftPlan the gold
price, bundle size and available stock. Until then, common vendor supplies
use an estimate of four times the item's vendor sell value. A bundle of five
for 25c values seven units at 35c. Buying those seven from scratch requires
two bundles and 50c at checkout.

The answers are also **remembered across reloads** (per faction, for three days),
because the disenchant window is used away from the auction house. A remembered
price is simply older, not fresher: every place that shows one can say how old it
is — the reagent tooltip adds `prices checked 3h 12m ago` once a book is past its
10 minutes.

The cost of a quantity is worked out from the actual listings, cheapest first:
commodities are counted unit by unit, while stack items are counted in whole
stacks (because that is how they must be bought). `~` marks an estimate: either
the listings do not cover the quantity, or the price is older than the scan.

`Prices` in the footer (or `/cp prices`) forces a fresh scan.

## Why is it expensive? (Market)

The price line answers *how much*. The market line under the recipe answers
*why*:

```
+18% - Jade +4s 50c - 1 lowball
```

That is: the shortfall is 18% above normal, Jade is responsible for 4s 50c of
the excess, and one reagent has a cheap listing that is too small to be real.
Click **Market** in the footer (or `/cp market`) for the full table.

Each row tells you, for the quantity the plan actually needs:

* **COST** — what the shortfall really costs, worked out unit by unit. It is
  not "need x cheapest unit": if the first listing is one unit at 95c and the
  next is 1s 20c, a 15-unit purchase is priced at the 1s 20c units after the
  first one.
* **AVG** — the average unit price that purchase would pay. Compare it with
  **COST** to see how much the cheap front of the book is distorting things.
* **NORMAL** — what that reagent usually costs for a purchase of this size.
  Every scan records a daily mean for 1, 10, 50, 200, 500, 1000 and 2000
  units; normal is the median of the previous 14 days' means, interpolated for
  the quantity you need. A single strange afternoon cannot move a median the
  way it moves an average.
* **VS** — how far today is from normal, coloured red for expensive and green
  for cheap. A `~` means the reference is weaker than a real baseline (today's
  own average, or the market core while history is still building).
* **Share bar** — how much of the total this reagent is responsible for, so the
  cost driver is obvious even when every reagent is near normal.

The advice line calls out the two things a price alone hides:

* **A lowball/teaser** — the first few units are far below the rest of the
  book. The row says `teaser`; hover it for the exact count, the price it steps
  up to, and what your actual purchase averages.
* **A short market** — fewer units are listed than the plan needs. The row says
  `short`, the cost is marked `~`, and the advice line says how many are
  missing rather than inventing a price for them.

### What the labels mean

The `MARKET` column beside each reagent is the short version; hover or click the
heading (or run `/cp markethelp`) to get this list in the game.

| Label | Meaning |
| --- | --- |
| `+18%` | You are paying 18% more than this reagent's normal price for the quantity you need. |
| `-12%` | You are paying 12% less than normal. |
| `0%` / `near normal` | Within 5% of normal. |
| `~+8%` | Approximate. There is no real history yet, so today's average or the market core is the reference. |
| `short` | Fewer units are listed than the plan needs. The cost covers only what is listed; the rest has no price. |
| `thin` | A cheap leading listing is too small to be the real price. The average for your actual quantity will be higher. |
| `capped` | The scan stopped at its read limit before the end of the listings. There may be more, so it is not called short. |
| `!` | Warning marker: hover the reagent for the full explanation. |
| `stale` | In the main market line: prices are older than ten minutes. Press `Prices` again. |
| `lowball` | In the main market line: how many reagents have a thin cheap listing. |
| `NEED` | Total units the plan requires, for all the crafts. |
| `HAVE+MAIL` | Units in your bags plus the mailbox and anything bought that is still on its way. |
| `~cost for N` | The price line: cost of the shortfall. `~` means estimate; `N` is how many units that cost covers. |

`NEXT` in the tooltip is what the same quantity would cost *after* this one. It
exists because the auction house has no memory: buying the cheap units changes
what the next purchase costs. The panel also watches purchases — its own,
Auctionator's, or the auction house's Buy button — and removes the bought units
from the live book immediately, so the next figure is not based on listings
that are already gone.

History is per faction and kept for 21 days. The first day is labelled
`learning normal`, because a baseline made only from today cannot tell you
anything about today. After a previous day exists it uses that; after a few
visits the median settles.

### Auctionator

`Prices` still scans every reagent the way it always did. When Auctionator is
installed it then opens Auctionator's **Shopping** tab with all of the plan's
reagents in one temporary list, using Auctionator's documented public
`MultiSearchExact` API. Exact search is deliberate: a loose search for `Jade`
also matches every item whose name contains "Jade", which is not the reagent
the plan is pricing. On an Auctionator build without `MultiSearchExact` it
falls back to `MultiSearch`. The search is queued until the price scan has
finished, because the auction house answers one query at a time and starting
both at once would make one of them lose its results.

The Market window has its own **Scan market** and **Auctionator search**
buttons. Clicking a reagent row searches just that reagent in Auctionator.

If Auctionator is not installed, or its API is unavailable, the buttons say so
and the rest of the panel keeps working. The scan is the source of truth; the
Auctionator search is the display.

## When to buy (timing)

The Market window also answers *when*, not only *how much*. Under the reagent
rows there is a **WHEN TO BUY** block:

```
 WHEN TO BUY                                      [Hours] [Days] [Trend]
 Sat 03:00-06:00 is about 6% cheaper than usual - rough guess.
 |        03:00-06:00 highlighted, 24 hourly bars          |
 00      06      12      18      23
 9 scans over 3 days; 2 of 24 hours measured. More scans per hour sharpen this.
```

It has three views of the same collected history, one chart at a time:

* **Hours** — every reagent's price grouped by the hour of the day it was seen.
  The cheapest measured window is highlighted. A window is never stretched over
  an hour that was not measured: with two scans a day the honest answer is one
  hour, not an invented three-hour block.
* **Days** — the same samples grouped by day of the week.
* **Trend** — what the plan's materials would have cost on each of the last
  market days, with the cheapest day highlighted. This covers the whole
  requirement, not just today's shortfall, so a plan whose reagents are already
  in the bags still has an answer.

The line under the header says the best window and the guess behind it. Click
the header (or **WHEN TO BUY**) to fold the block away; CraftPlan remembers the
choice, and the tab you were last on.

### How a guess is graded

| Label | What stands behind it |
| --- | --- |
| `not enough data` | Too few scans, one day only, or most of the bill has no timed prices. |
| `no clear pattern` | A difference exists, but it is smaller than the spread between the plan's reagents. |
| `rough guess` | A real difference, but fewer than about a dozen scans. |
| `fair guess` | Several days of scans, or a single-reagent plan. |
| `good guess` | At least a week, 30+ scans, and the reagents agree. |

A cheap hour is only called cheap when the difference clears 2% **and** is
larger than 1.5x the spread across the plan's reagents. Two reagents pulling in
opposite directions therefore read `no clear pattern`, not a recommendation.
Hover any bar for the exact saving, the number of scans and the days behind it.

### What is recorded, and what could not be recovered

Every auction-house scan leaves one timed sample per reagent per hour: the hour
of day, the day of the week, and the unit price of a **10-unit buy** (a fixed
reference, so the hour-to-hour comparison is not confused by the quantity the
plan happened to need). A second scan in the same hour is averaged into that
hour's sample. Samples are kept for 14 days (at most 400 per reagent) and are
per faction, like the rest of the market history.

**A daily mean cannot tell you what hour it was taken**, so the hours and the
weekday start with your first scan after this update. The days you have already
collected are not lost: the **Trend** view reads the same daily means that power
`normal`, so a full history of days appears immediately, while the hour and
weekday bars fill in as you scan.

Hours are shown in the clock you play by (your local time). Trend labels are
whole market days (server time), because the auction house's own day boundary
is what the daily means were bucketed on. When a day could not price at least
half the bill it is left out of the trend rather than drawn as a partial total.

The block describes the plan's **material basket**, not only what is missing
today, so it is still there when every reagent is already in your bags. It hides
only when there is neither a price nor a timed sample for the plan to show. It
also appears in the reagent tooltips (the best hours for that one reagent) and in
chat with `/cp timing`.

## Profit: sell it or disenchant it

The recipe line now ends with the best route for the batch:

```
makes 5    2 short    ~3g 10s    DE +2g 50s
```

Hover that line for the breakdown, or click it (or `/cp profit`) for the full
**Craft Plan - Profit** window.

The line ends with the margin on the material cost (`DE +2g 50s (34%)`), and the
Profit window shows the same percentage beside both routes' profit — over the
full material cost, or over the cash spent when *owned materials are free* is on. The Market window's **Profit** button opens the
same window.

The window answers four separate questions:

1. **What do the materials cost?**
   * `Materials` is the full cost of all N crafts at today's prices. Held
     materials are valued at what they would cost to replace, so profit is
     economic profit, not “free because it was already in my bags”.
   * `cash now` is only the shortfall you would actually buy. That is the money
     leaving your pocket today.
2. **What would selling the item pay?**
   * Projected proceeds use the Sell panel’s base posting price per unit for
     every crafted item, after the auction house cut. This assumes all items
     sell at that price. A successful sale refunds its deposit.
3. **What would disenchanting pay?**
   * The expected materials per disenchant, times N, each material valued at its
     own base posting price and then reduced by the same auction house cut.
   * The **possible materials and chances** are listed: item, table chance,
     quantity range, expected per disenchant, batch quantity, unit value and
     total value.
   * **Arcane Salvager** - the tick box beside *Check mail*, on by default.
     On a green item the buff gives the material that dropped a second roll:
     one more dust or essence at a chance (50% by default, a community
     estimate), so the estimate adds `drop chance x chance` for each of those
     two materials - a 75% dust bracket becomes 1.875 + 0.375 dust per
     disenchant. Shards are untouched, blue and purple items are untouched,
     and a measured average is left exactly as observed. The window says
     `with Arcane Salvager` on the source line when it is counted; untick the
     box (or `/cp salvager off`) to use the plain table, and
     `/cp salvager bonus <pct>` changes the chance.
   * The source is stated: `measured` when CraftPlan has watched real
     disenchants of that item, `bracket estimate` before that, and `old rough
     table` for the pre-existing cumulative table. A sample that contradicts
     a fixed result is ignored when pricing.
   * CraftPlan uses Salvage Deals' Forever defaults for rare gear at item
     levels 56–65 (one Large Brilliant Shard) and epics at 61–88 (one
     Nexus Crystal). It excludes wands from disenchant projections.
   * The table is split by quality, armour/weapon, and item level; it covers
     green iLvl 5–65, blue 1–65 and epic 1–88. A green item outside that range
     has no honest estimate, and the window says so rather than guessing.
   * Some items have an item-specific result that overrides the generic
     bracket. **Green Lens** is one of them: it always produces one **Large
     Radiant Shard**, not the generic 46–50 armour dust/essence mix.
   * Learned disenchant data is filtered to actual enchanting materials and to
     the item-specific result set, so unrelated loot (armour, gems, leather)
     picked up near a disenchant cannot inflate the value. On login the saved
     tables are pruned of old pollution once; `/reload` after updating runs
     that cleanup immediately.
   * Both routes use the same `AH cut` (default **5%**, set with
     `/cp cut <0-50>`). Actual proceeds depend on the posting price and whether the items sell.
4. **How many crafts make the most profit right now?**
   * The recommendation above the material table is three sentences, one after
     the other:

     ```
     Materials for 47 crafts are worth 1g 20s
     You sell the crafted items for 13g 50s
     You make 12g 30s in profit
     ```
   * With owned materials free, the first line shows the cash needed for
     missing supplies. For recipes with variable yields the plan uses the
     minimum output per craft.
   * The optimizer compares total expected profit for each supported craft count
     up to 999. Each extra craft pays the reagent prices at its depth in the
     listings. The disenchant route requires Enchanting.
   * A slot that accepts any of several interchangeable reagents is priced from
     the cheapest mix of their listings, and the scan prices every one of them.
     The Market window marks such a row `alt` and its tooltip lists the
     alternatives. A scan that stopped at its read cap leaves the supply limit a
     lower bound; the best-batch tooltip says so instead of pretending the
     listed depth is the whole market.
   * Available materials and buyable reagent supply limit the batch. Competing
     output listings supply a posting price. Their quantities do not measure
     buyer demand. When every affordable batch breaks even or loses gold, the
     window gives no batch recommendation.
   * It also checks your **gold**. Only the missing part of each reagent counts
     as cash. Whole-stack purchases require the full buyout, including units
     left over after crafting. Bags and mail are already paid for. If the
     unconstrained best batch costs more than you have, the recommendation is
     the best affordable batch, and the tooltip says what the best overall batch
     would have been and what it would cost.
   * The footer shows your current gold and the sale-price assumption.
   * **Use 47** (or clicking the line) sets the plan to that craft count. If
     gold is the limiting factor, it uses the best affordable count.
   * **Owned mats free** (the second tick-box) decides the best count on cash:
     only the materials you still have to buy count, and the ones you own —
     including active auctions — are free up to what the batch consumes. See
     "Owned materials are free" below.
   * The recommendation does not depend on the number currently typed in the
     plan; it updates when prices are scanned or a purchase changes the books.
     While a scan is running the sentences say it is updating rather than
     showing a stale answer. The disenchant source line above the table says
     whether that value is measured or still an estimate.

The **CURRENT PLAN** line and the SELL / DISENCHANT lines describe the plan's
current craft count; the three sentences are the recommendation. Press **Scan
prices** to refresh every reagent, the crafted item and its disenchant
materials; it deliberately does not switch to Auctionator.

### Spend ceiling

Tick **Ceiling** (or run `/cp ceiling 1 58`) to cap the spend at a gold/silver
amount. There are two rows, both optional and both **cash** limits:

- **Per craft** caps each craft's share of the checkout (the average when a
  whole-stack buyout is shared across the batch).
- **Total cap** caps the whole batch's checkout.

`0` means no cap on that row. The recommendation above the table then becomes
the **largest batch that satisfies both caps**, still limited by your gold and
the listings:

```
You buy 78 crafts for 94g 59s
You sell the disenchant materials for 125g 55s
You make 30g 96s in profit
```

Neither cap charges for materials already in your bags: per-craft 1g 58s with
the total at 0 lets a large batch of cheap-to-restock crafts through, while a
total of 50g stops the batch at 50g even if each craft is cheap. Click the
sentences to use that count. `/cp ceiling total 50` changes only the total row,
`/cp ceiling per 1 58` changes only the per-craft row, and `/cp ceiling off`
clears both.

### Owned materials are free

Tick **Owned mats free** (next to the ceiling) to decide the best batch on
**cash** instead of replacement value. Reagents you already own are free up to
the amount the batch consumes — extra stock you happen to hold is simply not part
of the sum — and only the shortfall you must buy is charged:

```
You buy 120 crafts for 0c
You sell the crafted items for 18g 40s
You make 18g 40s in profit
```

That can turn a batch that looks unprofitable at market prices into the right one
to make. It works with the ceiling: the ceiling batch is chosen and priced the
same way, so its "you buy ... for" is the real checkout. **Owned** means the bags,
the bank when the plan counts it, the mailbox (even when **Check mail** is off)
and your own active auctions. The auction part is the snapshot from the last
visit to the Auction house's Auctions tab; listings that sold or expired are not
stock any more, so they do not count.

The switch applies to the whole window: the three sentences and the
**CURRENT PLAN** spend are cash, while the materials figure beside the spend is
still the full replacement value.




## Taking a batch from the mail

Buying 100 crafts' worth of materials is easy; holding it is not. So when you
open your mailbox with a plan selected, **Craft Plan - Mail** appears. The order
does not matter: open the mailbox first and it waits for you to pick a recipe in
your profession window, or open the profession window first and it appears as
soon as the mailbox opens. It shows once per mailbox session, so closing it keeps
it closed until you next open the mail.

```
 [icon] Green Lens                     x15
        bags + mail cover 41   peak 15 slots, 22 free
 CRAFT  [-][15][+]        5  10  25  50
 * Ready - 15 crafts' worth from the mail
 ------------------------------------------
 | Jade            need 45
 | mail 120   take 60 in 2 stacks   +15
 | Thick Leather   need 150
 | mail 300   take 150 in 3 stacks
 ------------------------------------------
 [ Take materials ] [ Max that fits (21) ] [ Close ]
```

Pick how many crafts you want **right now**, and it takes only that much out of
the mailbox, one attachment at a time, stopping as soon as each reagent is
covered. The row tells you exactly what will come out.

The header shows the peak number of extra slots the batch needs while collecting
and crafting. Each Green Lens needs its own ordinary bag slot. Stackable outputs
can use space in existing matching stacks. CraftPlan checks space for the full
output before each cast and keeps one ordinary slot free after each craft.
CraftPlan projects when each reagent stack empties from the quantities in your
bags, the incoming mail stacks, and the recipe's cost per craft. With full
stacks of 20 in ordinary bags, Green Lens frees its first leather slot after
craft 3 and its second after craft 5. Jade and Aquamarine each free a slot
after craft 7. The forecast assumes the game finishes one stack of an item
before drawing on another and budgets for larger stacks being spent first.
Hover **Max that fits** for the
ordinary slots expected to be free after pickup and after crafting, the reagent
bag's free and total slots, and the number of complete sets in bags and visible
mail. CraftPlan checks the fit again after the last attachment arrives.
Mail counts the stacks physically in your carried bags, including the reagent
bag. If the profession can use additional stored reagents, those units can delay
when CraftPlan credits an empty bag slot.
Mail pickups fill matching partial stacks first. New stacks of crafting reagents
can use the equipped reagent bag, up to its actual free capacity. Profession
bags can take items from their supported item families. Each empty slot is
allocated once across the whole batch. A finished reagent can also use a
compatible bag. A finished Green Lens needs ordinary bag space.

**Max that fits** shows how many crafts the current bags and readable mail can
support within that space. A count such as `12+` means CraftPlan can verify
twelve crafts while more mail or item details are loading. The button updates
as those details arrive. CraftPlan saves the selected recipe's reagent list on
this character so it can do the calculation after you close the profession or
reload at the mailbox. Press the button to set the quantity and start collecting. A
whole attachment can exceed the exact reagent requirement. The row shows that
excess as `+15`, for example.

CraftPlan confirms each transfer in the bags and inbox before taking the next
stack. It checks the available space again and stops if the new pull would
exceed the quantities shown. Closing the panel cancels the remaining takes.
Attachments with unknown quantities stay in the inbox.

`/cp mail` opens the window manually.

## Disenchanting what you made

When a new batch of the plan's crafted item lands in your bags, a small
**Craft Plan - Disenchant** window appears — but only if the item is a green or
better weapon/armour and you have Enchanting.

```
 [icon] Green Lens
        In bags: 0   In mail: 0
        Materials for 7 more
 --------------------------------------------
 DISENCHANTING 7 MORE
 [ic] Large Radiant Shard       x7        ~14g
 Earned so far                              ~0g
 Expected remaining                        ~14g
 Expected batch total                      ~14g
 Plan bags + mail                          ~20g
 Listed at AH (2)                       ~3g 80s
 Sold, uncollected                      ~1g 90s
 Current gold                              100g
 Projected gold                       ~124g 70s
 [           Disenchant           ]
```

* **Expected remaining** values the copies in your bags and counted mail, plus the
  copies you could make from the materials in the plan's `HAVE+MAIL` column.
  The material rows show the projected quantities for those copies.
* **Earned so far** values the actual drops from this item's watched disenchants
  during the current session. It resets on reload. **Expected batch total** adds
  those earnings to the expected remaining value.
* **Plan bags + mail** values the finished items, the items you can make from
  complete reagent sets in your bags and mailbox, and the actual materials this
  item can disenchant into that you already hold there. Each physical unit counts
  once. Extra leather or gems that cannot complete another craft add nothing.
  Turn off **Check mail** to value bags alone. Open the mailbox to refresh its
  saved contents.
* **Listed at AH** estimates the payout from this character's listings of the
  crafted item and its disenchant materials. It assumes they sell at their
  listed prices, subtracts your configured auction cut, and includes deposit
  refunds when the client reports them.
* **Sold, uncollected** includes confirmed sales waiting for delivery and
  payout letters with money still attached. Collecting a payout moves it into
  **Current gold**.
* **Projected gold** adds your current gold, the value of your plan inventory
  after the AH cut, your listed auctions' estimated payouts, and your
  uncollected sales. Open the auction house and mailbox to update those amounts.
  A partial total means some information is missing. Hover the totals to see
  pending and available payouts and when CraftPlan last checked each source.

In the example, seven complete sets of Green Lens ingredients would produce
seven Large Radiant Shards worth 2g each. Three shards already in your mailbox
bring your plan inventory to 20g. Crafting one lens leaves one finished lens and
six complete reagent sets. Disenchanting it moves 2g from **Expected remaining**
to **Earned so far**. The plan inventory stays at 20g until stock or prices change.

Green Lens uses its item-specific yield of one Large Radiant Shard. Other items
use the average from observed casts, earlier records marked `rough`, or the
disenchant table when the player has no observations. The cast bar tracks the
next bag item as it disenchants. The window stays open after the final cast so
the resulting materials and their value remain visible. Open it with `/cp de`
to see craftable value before you make the first item.

Prices are the same auction-house scan the panel uses, so they are only as good as
the last scan: an estimate built on prices older than ten minutes is coloured amber
and labelled stale, and a material with no scan at all reads `no price` instead of
a made-up number. While the auction house is open the window quietly prices what it
needs, and it keeps using what it last saw for three days, so a reload does not
blind it. The figure is **before** the auction house cut, and it is an average —
real disenchant yields are random, so a given batch lands a little either side of
it.

The cast is a secure macro button (`/cast Disenchant` + `/use bag slot`), because
Disenchant is a protected spell that addon code cannot call directly. For the
same reason the window is inert in combat: it will not open, close, or re-target
until combat ends.

`/cp de` opens it manually.

## Selling what you made

Open the auction house and **Craft Plan - Sell** appears (it is offered once per
AH visit, and `/cp sell` opens it any time):

```
 Green Lens                            AH open
 ----------------------------------------------
 | [icon] Green Lens           have 15
 | [icon] Strange Dust         have 96
 | [icon] Lesser Magic Essence have 4
 ----------------------------------------------
 PRICE [ 0 ]g [ 24 ]s [ 0 ]c   [ Use base ]
 QTY   [ 15 ]  [ All ]        15 x Green Lens = 3g 60s
              [ Post crafted item ]
 base price 24s each - edit it or post as is
```

- Rows are the **crafted item** and the **items it actually disenchanted into**.
  The disenchant results are *learned*: after you disenchant with the window
  open, the addon diffs your bags and remembers what appeared, so it only ever
  offers things this recipe really produced.
- **Base price** is the cheapest listing the auction house is currently showing
  for that item (the same scan the main panel prices with). `Use base` fills the
  price in; you can type any gold/silver/copper instead.
- Post sends a commodity at the unit price, or a stack with a buyout for items.
  The status line reports what happened, including the client's own error text if
  it refuses.

Press the button for each auction you want to post; the counts and the row list
refresh as the bags change.

## Buying

Commodities are bought in two clicks, because this client requires it:

1. **Click a reagent** — asks the client to quote the shortfall. The status line
   shows *Checking the price of 15 × Jade…* with animated dots and the row turns
   amber.
2. **Click the Buy bar** — shows the real total (`1g 24s`) and buys at that
   price. The bar pulses while the quote is live, and the quote expires after
   ~45 seconds.

`Buy next missing` walks the short reagents; when a price is already quoted it
becomes `Confirm buy`.

### From a vendor instead

Some reagents are sold by a vendor (a thread, a flux, a vial, a dye). Open that
vendor and the same click buys from them, with no auction house involved:

1. **Hover a reagent** the open vendor sells — the tooltip adds *This vendor
   sells it: 1s 25c* and says the row buys it here.
2. **Click the row** — the Buy bar offers `Buy 285 x Silken Thread from vendor  -
   3g 56s 25c`. The amount is the shortfall, rounded up to whole vendor stacks
   (a vendor selling in fives will not sell three) and capped by what is on the
   shelf.
3. **Click the bar** — `BuyMerchantItem` runs inside that click and the chat
   line says what was bought for how much.

Shift-click still only searches, a shelf that cannot cover a whole stack falls
through to the auction house, and a purchase paid for with tokens is never
treated as a gold purchase. `Buy next missing` prefers the vendor too when it
sells the reagent it was about to shop for.

Bought commodities arrive **by mail**, so bag counts do not move immediately.
The panel counts them from the moment of the purchase: the row shows `have 2 +28`
in blue and the shortfall drops straight away, so the bar goes green as soon as
you have bought enough — no trip to the mailbox needed. Then when you collect the
post the `+` figure disappears and `have` rises. That reconciliation is
automatic.

A purchase is noticed by **hooking the auction house call itself**
(`C_AuctionHouse.ConfirmCommoditiesPurchase`), not by waiting for an event. That
matters on this client: it does not deliver the `COMMODITY_*` events to addons at
all, so an event-driven version never learned that anything had been bought. The
hook fires for every caller — the panel's own Buy bar, the auction house's Buy
button, and Auctionator — so it does not matter where you click. `/cp debug`
reports whether the hook and the events are available.

The `+` figure is made of two things, and the tooltip separates them:

* **In the mail** — what the last mailbox read saw.
* **On the way** — what you bought and the post has not shown you yet. It is
  added to the post count rather than replaced by it, so a purchase is never
  hidden behind an older, larger mailbox figure.

A purchase keeps counting until a mailbox read actually *explains* it, or until
your bags gain it — never merely because a read happened. Opening the mailbox
while the goods are still in flight therefore leaves the figure alone instead of
snapping it back.

### The mail check

The first time you open the mailbox after buying, the addon compares what it
booked against what the post actually holds. The result is one line in chat:

```
CraftPlan Mail check: 13 x Jade, 60 x Thick Leather arrived - confirmed.
CraftPlan Mail check: 20 of 60 x Thick Leather - the rest is still on the way.
```

What a read *explains* is the amount **above what the box held when you bought**,
not simply everything in it. A box that already had 40 Thick Leather before the
purchase is not evidence that the new 60 arrived; if it still shows 40, nothing
has been delivered and the purchase keeps counting. Without that comparison a
read taken right after a purchase handed the order over to the old stock, and the
figure fell straight back to what it was before the buy.

## What a visit cost and returns (Session)

Buying enough for 45 crafts has two numbers that only make sense together: what
you paid, and what those 45 crafts are expected to pay back. The panel's session
line shows both. Click the line (or run `/cp session`) for the window:

```
 This visit | History
 ----------------------------------------------------------------
 [icon] Green Lens                                          x45
        Started 19:42  -  32m ago  -  13 purchases
 SPENT              512g 40s        13 purchases
 WILL RECEIVE      ~704g 10s        sell, 5% cut
 CASH PROFIT       +191g 70s        return minus spend
 BOUGHT THIS VISIT
 REAGENT                            QTY                 PAID
 | Jade                             x180            302g 40s
 | Thick Leather                    x300            210g 0s
 [ Scan prices ]                                        [ Close ]
```

A **visit** starts with your first purchase at the auction house and is filed
when the auction house closes. Each purchase is booked from the auction house
call itself, so it does not matter whether the click was the panel's Buy bar,
the auction house's Buy button or Auctionator: one purchase, one line, counted
the moment it happens.

* **Spent** is cash - what the auction house actually charged. When the purchase
  went through a quote this addon asked for, that is the exact total. A purchase
  made another way has no quote on this side, so it is priced from the same
  cheapest-first book the panel prices with and marked `~`. A purchase that
  cannot be priced at all shows `?`; the total is then a lower bound and the
  status line says so.
* **Will receive** is what the visit's purchases can make, cashed out the better
  way: the crafted item at its posting price, or its disenchant materials, after
  the auction house cut. The batch is the **scarcest reagent the visit bought**:
  buy three reagents for 45 crafts and it reads 45; buy half the leather today
  and it shows the crafts that half covers, with the next visit showing the
  rest. A reagent that was already in your bags does not shrink it, because the
  visit did not have to buy that one. Raising the craft count above what was
  bought does not invent crafts - the return is capped at the batch. It is a
  projection, not a payment: the items still have to sell.
* **Cash profit** is the return minus the spend. It excludes earlier purchases
  already in your bags. If any purchase is unpriced or the visit cannot be
  matched to a recipe, cash profit stays unknown and contributes nothing to
  the history profit total.

A `~` on the return means the figure rests on a table estimate, an old price, or
a disenchant material with no price. The tooltip names the reason, the pre-cut
total and the materials' value at today's prices.

When the auction house closes, the same two numbers go to chat once:

```
CraftPlan Session: Green Lens x45 - spent 512g 40s - returns 704g 10s - cash +191g 70s
```

### History

The **History** tab is a row per closed visit, newest first, with the numbers
frozen at the close - today's prices cannot retroactively change what last
Tuesday's visit cost:

```
 3 visits  -  spent 712g 40s  -  returned 855g 0s  -  cash +222g 60s
 2 of 3 visits priced  -  newest first
 WHEN        RECIPE          CRAFTS    SPENT    RETURN    RESULT
 Tue 19:42   Green Lens          45  512g 40s  704g 10s  +191g 70s
 Mon 21:10   Green Lens          30  120g 0s   150g 90s   +30g 90s
 Sun 18:02   Thick Leather       60   80g 0s        -         -
```

Hover a row for the cut, the pre-cut total, what the materials were worth and
the purchases behind it. A visit that bought part of a batch shows the crafts it
covered of the plan it was buying for - `25/45` - so a batch split over two
visits adds up instead of claiming its whole return twice. **Clear history**
forgets the filed visits; the visit in progress and the plan are untouched.
History is per character and kept for 120 days or 40 visits, whichever comes
first.

A visit whose recipe changed before it closed keeps its spend but no return: it
is never paired with another recipe's output. The row says so, and the return
reads `-` rather than a number that was never bought for.

## Following the count

The ledger prints every change to `what is on the way` in grey, because a count
that moves on its own is otherwise impossible to explain:

```
trace booked 13 x Jade (bags 2, post 15)
trace post shows 15 x Jade (was 15), hands over 0 of 13
trace bags gained 13 x Jade - taken off what is on the way
```

`/cp trace` turns that off or on. It is on after this update.

## Install

Already in place:

```
World of Warcraft\_forever_\Interface\AddOns\CraftPlan\
```

`/reload` or restart. No dependencies.

## Commands

| Command | Effect |
| --- | --- |
| `/cp` | show or hide the panel |
| `/cp qty 20` | crafts in the plan |
| `/cp bank` | include bank contents in "have" |
| `/cp checkmail` | count the mailbox (and what is on its way) or not |
| `/cp trace` | print every change to what is on its way |
| `/cp auto` | open the panel with the profession window |
| `/cp prices` | rescan reagent prices at the auction house (and open Auctionator's shopping search) |
| `/cp market` | open the market breakdown window |
| `/cp timing` | print the best hours, weekdays and daily trend for the plan |
| `/cp markethelp` | print what `MARKET`, `short`, `thin`, `0%` and the other labels mean |
| `/cp marketclear` | forget the learned normal prices |
| `/cp profit` | open the sell/disenchant profit breakdown |
| `/cp session` | the auction house visit: spent, returning, and previous visits |
| `/cp session history` | open the visit window on the History tab |
| `/cp session clear` | forget the filed visits (the visit in progress stays) |
| `/cp ceiling 1 58` | cap the spend per craft at 1g 58s (both rows optional) |
| `/cp ceiling total 50` | cap the whole batch at 50g |
| `/cp ceiling off` | clear both ceilings |
| `/cp cut 5` | auction house cut used by the profit estimate |
| `/cp mail` | open the mailbox batch window |
| `/cp de` | disenchant window for the crafted item |
| `/cp sell` | sell window for the crafted item / disenchant mats |
| `/cp list <text>` | find a recipe's ID |
| `/cp pin <id>` | lock one recipe |
| `/cp unpin` | follow the profession window again |
| `/cp debug` | capability + state report |
| `/cp reset` | restore defaults |

Drag the title bar to move it; the position is remembered. Close it with the **X**
in the corner, **Escape**, or `/cp`.

The panel is lifted above the profession and auction-house windows, so nothing
covers it or eats clicks meant for it.

## How it works

* **Recipe data** — `C_TradeSkillUI.GetRecipeSchematic(recipeID, false)`:
  `reagentSlotSchematics[i].quantityRequired` is per craft, `slot.reagents` lists
  interchangeable items, and `C_TradeSkillUI.GetRecipeNumItemsProduced` gives the
  yield per craft. Saved schematics are stamped with the client build
  (`GetBuildInfo`), so a patch that changes a recipe's materials invalidates the
  old copy instead of billing it; the live schematic always wins.
* **Selection** follows the recipe displayed in the profession crafting form.
  CraftPlan remembers it when you close the profession window. Use `/cp pin`
  to lock a recipe and `/cp unpin` to follow the form again.
* **Buying** is quote → confirm. `StartCommoditiesPurchase(id, qty)` only quotes;
  the price arrives as `COMMODITY_PRICE_UPDATED(unitPrice, totalPrice)` and
  `ConfirmCommoditiesPurchase(id, qty)` buys while it is fresh. Both are
  *protected*: refused from timers and event handlers, accepted from a real
  click — so each step is its own click. A refusal often comes back as a *string*
  rather than an error, which is handled explicitly.
* **Searching** (items sold as whole stacks) uses `SendSearchQuery` and reports
  the result count and cheapest unit price in the status line when the answers
  arrive.
* **Session spend** rides on the same purchase notice. The quote's `totalPrice`
  is the receipt; a purchase with no quote (the auction house's own Buy button,
  Auctionator) is priced from the cheapest-first book immediately before the
  bought units are taken out of it. The visit is filed on `AUCTION_HOUSE_CLOSED`
  - and at login, when a reload ended a visit without that event.
* **Disenchanting** uses the player's cast, the consumed bag item and the loot
  message to record the actual yield. If the client omits the loot message,
  CraftPlan checks which disenchant materials appeared in the bags.

## If something looks wrong

`/cp debug` prints the detected APIs, the selected recipe, the `CraftingPage`
children, the AH state (`open=`, `quote=`, `waiting=`) and the computed bill.

1. **"No recipe selected"** — `/cp list <name>` then `/cp pin <id>`.
2. **Status sticks on "Checking the price…"** — no quote came back; the addon
   clears it after 6s and reports it.
3. **Status says the client blocked the call** — that is the protected-function
   rule; click again (the call must come from a click).
4. **Nothing listed after a search** — the item is not a commodity, so it can
   only be shown as stacks on the Buy tab.

## Limits

* Quantities are **crafts**: a recipe yielding 2 per craft shows "makes 10" for
  `x5`.
* "Have" includes **your mailbox** from the last inbox read for up to six hours,
  plus purchases still on their way. Looting or disenchanting an item leaves the
  saved mail count intact. The next inbox read picks up collections and new mail.
* Bank counts are only as fresh as the last time the bank was open.
* Optional reagent slots (`required == false`) are excluded — they are not needed.
* Disenchant figures use gross auction prices. A missing price or yield gives
  `unknown` when nothing can be valued, or a subtotal marked `>=` when part of
  the value is known. Actual drops can differ from the expected average.
* The addon never buys on its own: it quotes, shows the price, and waits for your
  click.
* **Market normal** is learned from your own scans. It needs at least one
  previous day before it will call anything "normal"; before that it compares
  against the market core (the price at the depth you need) and labels the
  figure with a `~` or `learning normal`. Daily means are kept for 21 days and
  the normal itself uses the previous 14. A very shallow day is ignored for a
  large quantity rather than allowed to drag the baseline down.
* **Buy timing** is learned from timed samples of your own scans: one per
  reagent per hour, 14 days, at most 400 per reagent. It needs a few scans on
  several days before it will name a window, and it never stretches a window
  over an hour it did not measure. An hour that was only scanned on one day is
  `not enough data`, not a pattern. The hours are your local clock; the daily
  trend is bucketed on the server's market day. A day that could not price at
  least half the bill is left out of the trend instead of being drawn short.
* **Lowball detection** looks for a leading run of listings each no larger than
  5% of the quantity you need, priced at least 8% below the market core, and
  only when the purchase average is more than 3% above the cheapest unit. A
  market that is simply cheap all the way down is not flagged as a teaser.
* **Auctionator** is optional. The bridge uses
  `Auctionator.API.v1.MultiSearchExact` (or `MultiSearch` on builds without it)
  only; no Auctionator internals are read. The search is delayed until the
  CraftPlan scan finishes so the two do not fight over the auction house's
  single query slot. If the client refuses the tab switch, the chat line says
  so and the scan results are unaffected.
* **Deep books** are read up to 4,000 listings (collapsed into at most 250
  price levels, so a large purchase does not need thousands of saved entries).
  If the plan needs more than was read, the row says `capped` rather than
  claiming the market is short, and that row is left out of the normal-price
  comparison.
* **Profit** uses the full material cost, not just the cash shortfall. Projected
  sales use the current base posting price and the configured auction cut.
  A completed auction refunds its deposit. Disenchant value is an
  average: real yields are random, and a table estimate is replaced by measured
  casts as soon as CraftPlan has watched one. The disenchant route also needs an
  enchanter; the window warns if the current character has no Enchanting.
* **Spend ceiling** has a **per-craft** row and a **total** row, both in cash:
  they compare each craft's / the batch's missing-materials checkout
  (whole-stack buyouts included), not the replacement value of materials you
  already hold. While a cap is on, the recommendation is the largest batch that
  satisfies both; it may still lose money on the sale, and the tooltip says what
  the most profitable batch would be. Your gold caps the batch either way.
* **Owned materials free** switches the whole Profit window to cash: the three
  sentences, the CURRENT PLAN spend and the ceiling charge only the shortfall,
  with bags, bank (when enabled), mailbox and the last owned-auction snapshot as
  stock. Reopen the Auctions tab to refresh that snapshot; sold and expired
  listings are not counted. The materials figure still shows the full
  replacement value beside the cash spend.
* **Session spend** is cash spent at the auction house, so it counts only what
  was actually charged: materials already in your bags are not in it, and a
  purchase that could not be priced shows `?` instead of being guessed at. It is
  booked from `C_AuctionHouse.ConfirmCommoditiesPurchase`, the call every buyer
  goes through on this client, so the panel's Buy bar, the auction house's Buy
  button and Auctionator are all counted - but a stack item bought through a
  different flow is not, because this client does not route it through that
  call. A purchase has to happen while you are at the auction house for the
  visit to exist; a purchase made elsewhere in the world starts a visit too, but
  ends it at the next auction house close.
* **Session return** is a projection, not a payment: it uses the current posting
  price of the crafted item (or of the disenchant materials) after the
  configured cut, and assumes the batch sells. The batch is what the visit
  bought - the scarcest reagent's share of the plan - so a partially bought plan
  returns a share of its output rather than the whole batch. Unsold listings,
  undercuts and a price that moves before you post are not in it. The figure is
  frozen into History when the visit closes, so later scans cannot rewrite it.
