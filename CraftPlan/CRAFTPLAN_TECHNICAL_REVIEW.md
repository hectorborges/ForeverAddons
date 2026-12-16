# CraftPlan 1.27.0 | Technical handoff and calculation audit

**Review snapshot · 14 December 2026 · WoW Forever interface 16001**

This document follows the installed Lua from recipe selection through purchase, History and liquidation. It includes the Nightscape Pants evidence, a reproducible calculation, and review questions about behavior that can affect gold. A second document, `SALVAGE_DEALS_TECHNICAL_REVIEW.md`, covers the independent deal finder.

All source paths in this guide are relative to the `CraftPlan` add-on directory unless otherwise stated. Line references identify the reviewed snapshot. Search by the function name if lines move. The two add-ons exchange a small set of functions through `_G.CraftPlanPricing`. They have separate price books, measurement records and calculation paths.

**Where to start**

| Review question | Sections |
|---|---|
| Why did the original numbers differ? | [Findings](#1-executive-findings) and [the full 131-craft replay](#11-numerical-reconstruction-of-nightscape-pants) |
| How does a recipe become a bill? | [Code and data](#2-source-map-and-persistent-state), [inventory](#3-from-recipe-to-shopping-list) and [price books](#4-auction-and-merchant-pricing) |
| What does Profit subtract? | [Acquisition costs](#5-acquisition-accounting-and-the-profit-window) and [output EV](#6-expected-output-and-route-selection) |
| What limits a purchase? | [Batch optimizer](#7-how-the-quantity-optimizer-works) and [quote protection](#8-quote-protection-and-the-purchase-ledger) |
| What did the player actually spend or recover? | [History](#9-session-accounting-history-and-migration) and [mail, salvage and proceeds](#10-what-happens-after-buying) |
| What should another agent investigate? | [Salvage Deals integration](#12-communication-with-salvage-deals) and [tests and open questions](#13-how-to-reproduce-and-challenge-this-behavior) |

## 1. Executive findings

The most important question for a purchase is how much the **next craft** costs once the cheaper listings are gone. CraftPlan calculates full material value, remaining checkout and expected revenue separately. The best-batch search evaluates quantities up to 999 and checks each additional craft against an ROI floor. A second limit controls how much of the scanned batch profit a higher live quote may consume.

The reported Nightscape discrepancy had several causes.

| Observation | Explanation supported by the available evidence |
|---|---|
| Profession display showed 45s 52c | This reproduces exactly with 14 leather at 2s and 4 thread at 4s 38c. Those values matched a separate Auctionator price cache. The screenshot alone cannot establish who rendered the price, the age of the minimum or how much leather was available at that price. |
| Browse showed 37,289 leather | A browse total covers multiple price levels. CraftPlan's separate saved search had 37,283 units. Its cheapest retained level was 5s 66c. |
| 1,834 leather cost 105g 28s 10c | The saved cheapest-first replay totals 105g 08s 05c. The live quote was 20s 05c higher. The saved purchase ledger has one matching entry. |
| Profit displayed about 97s 42c per craft after buying | Replacing the same leather from the remaining listings plus 524 thread at 405c gives 1,276,230c for 131, or 9,742.21c each. Repricing a completed purchase from the remaining supply distorted the earlier estimate. |
| Owned materials appeared to make the full sale proceeds profit | A fully supplied batch has zero remaining checkout. The cash comparison excludes earlier spending. The protected recommendation values the materials consumed. |
| Old History reported roughly 27g 76s profit | That figure subtracted the leather payment alone. Including thread at the last learned merchant price reduces projected profit to about 6g 54s. |

The solved numerical comparison is **126g 50s 30c in estimated total cost, 133g 04s 45c in expected proceeds and 6g 54s 15c in expected profit, or 5.17% ROI**. The leather total comes from the recorded quote. The thread cost comes from the merchant rate because there is no contemporaneous thread receipt in that historical visit. The proceeds depend on disenchant yields and future sales.

The earlier screenshot of 135 crafts is a different quantity. Its 131g 54s material value and 137g 10s projected return cannot be reconciled directly against a 131-craft receipt. The 285-craft example assumed a flat 45s 52c input price for every pair. It never demonstrated that enough units were purchasable at that rate.

## 2. Source map and persistent state

`CraftPlan.toc` gives the load order. Files receive the add-on name and a private namespace, conventionally `ns`. The following entry points cover the principal decisions.

| File and anchors | Responsibility |
|---|---|
| `Core.lua`, defaults near line 18, `CharState`, `Quantity`, `Incoming`, event handler near 800 | Settings, recipe focus, inventory helpers, incoming purchases, command parsing and refresh scheduling. |
| `Bill.lua`, `Fetch` 32, `Build` 130 | Normalize a recipe, merge identical slots, count holdings and generate requirements. |
| `Price.lua`, `Listing` 49, `Restore` 162, `CostFor` 212, `Scan` 295, `OnSearchResults` 368 | Read, sort, age, store and restore the auction book. |
| `Market.lua`, `Fill` 285, `BookFor` 344, `Baseline` 433, `Capture` 526, `OnPurchase` 590, `Timing` 1057, `Analyze` 1330 | Quantity pricing, merged offers, history and timing, remaining supply. |
| `Vendor.lua`, `OrderSize` 155, `Click` 169, `Confirm` 206, `UnitPrice` 326, `Learn` 352 | Merchant prices, bundles, actual offers and checkout. |
| `Disenchant.lua`, green armor bracket near 78, `Estimate` 446 | Probability tables, overrides, measured yields and Salvager. |
| `Profit.lua`, `ReagentCosts`, `Materials` 138, `BestReturn` 233, `Analyze` 242, `BestCrafts` 429, `CheckOrder` 748 | Material valuation, the two exits, quantity selection and purchase gates. |
| `Auction.lua`, `InstallHooks` 178, `Book` 220, `RequestQuote` 423, `Confirm` 472, `OnPriceUpdated` 527 | Two-click orders, confirmation, estimated external payments and duplicate event handling. |
| `Session.lua`, `Record` 150 through `Restore` 753 | Acquisition cost, visit accounting, vendor adjustments, retention and migration. |
| `Mail.lua`, `Proceeds.lua`, `Salvage.lua`, `Sell.lua` | Mail inventory, owned auctions and receipts, cast tracking, projected wealth and posting. |
| `UI.lua`, `MarketUI.lua`, `ProfitUI.lua`, `SessionUI.lua`, `MailUI.lua`, `SellUI.lua` | Present the calculations and route clicks into the modules above. |

### Storage boundaries

- `CraftPlanDB` contains account settings, learned vendor offers, price snapshots, market observations and disenchant data. `CraftPlanDBChar` is also declared in the TOC. Check `Core.lua` before assuming a character's visit data lives in the separate per-character file.
- `ns:CharState()` indexes `CraftPlanDB.charState` by a character and realm key. Relevant fields include the saved schematic, inventory-related snapshots, owned auction proceeds and `sessions`. Session storage holds an open visit, filed history and the active recipe's paid stock.
- `Price:SavedStore()` partitions the book by faction. Saved prices carry a wall-clock timestamp. Runtime price age is reconstructed against `GetTime()`. A reload preserves elapsed age.
- The reference-profit table, pending quotes, transient activity and best-batch cache are runtime state. A reload can file an open visit and lose its active benchmark. The saved book and historical ledger have different lifetimes.
- An external reviewer needs only the two source directories and the tests for the deterministic replay. Share redacted extracts of saved variables if investigating another live incident. Character names, account directories and unrelated purchases add no value to this calculation.

### Settings and units

| Setting | Default | Meaning |
|---|---:|---|
| `qty` | 5 | Current craft count before a selection changes it. |
| `includeBank` / `checkMail` | false / true | Include bank inventory and mailbox or incoming stock in the corresponding bill. |
| `ahCut` | 5 | Percentage points. `GetCut` clamps 0 through 50 and divides by 100. |
| `salvager` / `salvagerBonus` | true / 0.5 | Enable the modeled green-item bonus with a fractional probability. |
| `ownedFree` | false | Enables a cash-only comparison in Profit. |
| `minROI` | 0 | Percentage points per additional purchase-dependent craft and for the batch. |
| `profitRisk` | 10 | Maximum percentage of reference profit that may be lost. |
| `ceilingOn` | false | Enables cash caps. Both `ceilingCopper` and `ceilingTotalCopper` default to zero, meaning uncapped. |

One gold is 10,000 copper. One silver is 100 copper. Cost and revenue calculations below use **copper** unless marked otherwise. ROI is profit divided by input cost. A reported 10% ROI means 10c of profit per 100c of cost. A 10% profit-drop limit protects 90% of the original expected profit. These percentages have different denominators.

## 3. From recipe to shopping list

### Schematic acquisition

`Bill:Fetch` first checks its in-memory recipe cache. It can fall back to a saved schematic for the same recipe and client build when the profession API is unavailable or incomplete. It reads `C_TradeSkillUI.GetRecipeSchematic(recipeID, false)`, resolves the output item from the schematic or item link, and retains required positive-quantity slots. Explicitly optional slots are skipped. A missing required flag is treated as required for older schemas.

The initial yield is the minimum output, bounded below by one. A successful `GetRecipeNumItemsProduced` call can replace the yield and provide a maximum. CraftPlan multiplies the selected yield by the number of crafts. It does not simulate the distribution between the minimum and maximum. An incomplete set of ingredients can set `reagentsPending` and prevent a purchase. Required non-gold currency inputs prevent a complete copper valuation.

### Count and identity rules

For slot group `j`, let `r_j` be the number consumed by one craft, `N` the requested count and `m` the output per craft.

```
units_needed_j = N × r_j
outputs         = N × m
effective_j     = held_j + mailbox_j + outstanding_orders_j
missing_j       = max(0, units_needed_j − effective_j)
```

Single-item slots use the item ID as the grouping key. Multi-item alternatives use a sorted list of IDs. Two identical sets in different orders therefore share one requirement. The bill counts each acceptable item toward that group's stock. Two sets with partial overlap deserve a separate allocation test. Grouping equal sets alone does not solve every overlapping inventory problem.

Held inventory includes the bank only when enabled. With Check mail turned off, the ordinary bill excludes mailbox counts and recorded goods in transit. A bill explicitly built with `countOwned=true` also checks mail and adds active listed units from `Proceeds:ListedQuantity`. Such listings can sell or expire before the player brings them back. That expanded definition belongs to the owned-free comparison.

The incoming ledger in `Core.lua` records orders immediately. Its two-hour expiry, three-second bag-gain grace period and reconciliation with mailbox observations reduce the chance of buying the same materials twice. `Mail:Reconcile` and `Incoming:SeenInMail` transfer evidence from incoming orders to visible mail. Inventory counts and expense records serve different purposes. Removing an item from the incoming list does not refund its cost.

## 4. Auction and merchant pricing

### Reading and aging a book

CraftPlan searches individual items through the auction APIs. `Price:NeedsScan` can skip vendor-priced inputs while still requesting an auction price for an item needed as a sale output. Automatic scans have a four-second cooldown. A single requested item has a six-second timeout. The freshness horizon is 600 seconds and persisted books can be restored for up to 259,200 seconds, or three days.

A scan reads at most 4,000 rows per search and retains up to 250 levels. Commodity rows are grouped by unit price and ordered cheapest first. Account-owned rows are excluded and owned quantities are removed when available. Item search results are ordered by unit price, with the smaller quantity winning an equal-price tie. The code interprets an item search `buyoutAmount` as a unit price on interface numbers from 16000 through 19999. The fallback for other interfaces can divide a whole-lot buyout by quantity. The Forever rule is specific to the search result path. Applying another division there would underprice stacks.

`Price:Restore` rejects invalid quantities and prices and sorts restored levels. Legacy multi-unit item listings without the expected Forever price-format marker can be discarded. A book can be fresh yet incomplete or truncated. Age describes time since observation. It does not reserve the listing for the buyer.

### Exact fill and weighted average

For a commodity with ascending unit prices `p_i`, available units `q_i` and target `Q`, the fill is

```
remaining_0 = Q
take_i      = min(q_i, remaining_(i−1))
remaining_i = remaining_(i−1) − take_i
checkout    = Σ take_i × p_i
average     = checkout / Q                    when the target is filled
```

`Market:Fill` also handles whole auction stacks and repeating vendor bundles. It returns checkout, units covered, whether the purchase is complete and the last price used. The optimizer can carry forward cursors to avoid restarting each increasing fill.

For a target covered by an indivisible final lot, `Profit.lua` computes the cost assigned to the craft as

```
consumed_cost = checkout + (requested − covered) × last_unit_price
```

Buying two bundles of five at 25c per bundle to consume seven units requires 50c in cash. The craft consumes 35c in materials. Three units worth 15c remain. If visible supply falls short, the valuation path can extend the last observed price and mark the cost partial. A protected order checks for partial pricing. The extrapolated number is an estimate only.

The cheapest-unit-first ordering is a greedy rule. It can require a larger immediate checkout than another combination of indivisible lots. A 100-unit stack at 10c each costs 1,000c up front. Buying one unit at 11c would tie up less cash if the recipe needs just one. This distinction matters when interpreting the word “best.”

### Vendor offers and alternatives

`Vendor:UnitPrice` uses a learned offer's price divided by its bundle size, including any known stock restriction. Older numeric records are flagged as estimates. For recognized supplies with no observed shop offer, the code can estimate four times the item's vendor sell value. A visit to the merchant replaces that assumption with the observed offer. Merchant discounts can materially change a thin-margin plan.

`Market:BookFor` prefers the available vendor book for an item with a vendor price. It does not run a general optimization across a vendor and every competing auction for the same ID. Multiple acceptable IDs can be merged into one ordered book, retaining whole-lot and bundle behavior. The guard and buy click still have an item identity. A reviewer should verify how a merged plan is executed when its cheapest fill spans several IDs.

### Market history and timing

The Market panel prices the outstanding shopping list. Its normal-price comparison is advisory. `Market:Capture` keeps daily information over 21 days, with quantity bands of 1, 10, 50, 200, 500, 1,000 and 2,000. An approximate normal price for a requested quantity interpolates the daily band means. A day with inadequate average supply can be excluded. `Baseline` takes the median of eligible prior days over a 14-day window and reports quartiles. It can fall back to today's own mean with a weak-history flag.

`CorePrice` looks up the price at depth `min(available, max(needed, 10))`. `ThinInfo` checks for a run of small early levels, each no larger than `max(2, ceil(0.05 × needed))` and priced below 92% of that core price. Its lowball flag also checks the relative price gap and whether the quantity average exceeds the minimum by more than 3%.

Timed samples use a ten-unit reference band, a 14-day horizon and a cap of 400 observations. `ItemTiming` normalizes prices by the item's sample median and aggregates ratios by hour and weekday. The window search uses up to three hours and thresholds including six scans, two days and a 2% effect. The timing score is separate from the live acquisition quote. A cheap historical hour cannot authorize a purchase.

## 5. Acquisition accounting and the Profit window

### One bill, two questions

`Profit:Materials(bill, receipts, crafts, quote)` is the common material valuation path for a current plan, a live quote or a filed subset of crafts. It returns line-level details alongside aggregate values.

| Field | Interpretation |
|---|---|
| `fullCost` | Value of the materials consumed, using eligible historical payments and current prices for the remainder. |
| `cashCost` | Additional checkout needed to obtain the shortfall, with full bundle and lot costs. |
| `receiptCost` | Portion of consumed material value covered by the eligible paid lots. |
| `vendorCost` | Remaining vendor allowance for unreceipted direct vendor inputs. |
| `inputs` | One line per bill entry, carrying needed, held and missing amounts, planned checkout, any substituted quote and the resulting cost per unit. |
| `fullCostComplete`, `cashCostComplete` | Price availability and validity flags. Check `materialPartial` separately because a displayed full cost can include extrapolation. |
| `receiptEstimate`, `vendorEstimate` | Provenance warnings. A guessed external purchase blocks protected buying. A vendor estimate raises uncertainty and is handled differently. |

`Profit:ReceiptPool` aggregates positive payments by item. `PaidLot` combines matching IDs and uses a weighted average. For an active plan it limits eligible units to the matching quantity still held. A history calculation supplies a pool derived from that visit and values the subset of units consumed. In shorthand,

```
paid_unit_j  = sum(recorded copper for eligible receipts) / sum(recorded units)
paid_used_j  = min(need_j, eligible receipt units, counted holdings)
full_cost_j  = paid_used_j × paid_unit_j + consumed_fill(need_j − paid_used_j)
cash_cost_j  = checkout_fill(missing_j)
```

The two fill calls answer different questions. Owned units without a matching cost record are valued at the current replacement schedule in the full-cost view. Cash still uses only the shortfall. A combined replacement fill can traverse a different set of price tiers from the shortfall fill.

The active pool belongs to a recipe. `Session:AddStock` can replace it when a new recipe starts acquiring stock. `ReconcileStock` runs on bag changes, uses an expanded one-craft bill and reduces recorded quantities and costs proportionally when holdings shrink. The current reduction logic is limited to single-ID slots. This is pooled average-cost accounting. It cannot identify which specific leather stack was consumed first.

### Substituting a live quote

For a quote covering `U` purchased units at total `T`, the portion consumed by a shorter requirement is `T × min(U, missing) / U`. The routine subtracts the previous fill for those same units before adding the live amount. The cash calculation substitutes the entire quoted checkout for the previous checkout of the replaced portion. A vendor bundle can therefore add more cash than consumed cost.

A repeated receipt must never be added on top of the same scanned quantity. During review, compare `line.planned`, `line.quoted`, `line.total`, `line.lot`, `result.fullCost` and `result.cashCost` before and after confirmation. An approved order can change from quote to paid lot without changing the expected total material expense.

### Reading the interface

- **CURRENT PLAN** describes the selected count. **Spend** is the next checkout. **Cost** is the material value. Hovering the line reveals the weighted averages and confirmations.
- **SELL** and **DISENCHANT** are separate revenue and profitability calculations for that same count. With **Owned mats free** checked, these comparisons are labeled as cash. Prior payments are excluded in that comparison.
- The recommendation and **Use N** button describe an independently selected count. While purchase protection is active, this result and the main panel's decision use full material cost. A displayed 131-craft plan can coexist with a recommendation for a smaller or larger count.
- The Market window focuses on remaining requirements. The cheapest-unit tooltip, the current plan average, the cost to replace every unit and the normal historical price can all legitimately differ.

## 6. Expected output and route selection

### Choosing the disenchant distribution

`Disenchant:Estimate` resolves item information and any explicit override. It rejects unsupported weapons such as wands along the ordinary eligibility path. The relevant inputs to a bracket are quality, item class and item level. Required character level can be different.

The precedence in this snapshot is an item-specific override, an accepted measured or provisional yield, then the bracket table. The measured source comes from `Salvage:AverageYield`, which divides accumulated eligible materials by the observed cast count and has a legacy fallback. A measured result that contradicts a fixed single-outcome bracket can be discarded. Measured rows can retain table chances beside measured quantities for comparison. The quantity used in value calculations is `perItem`.

For a bracket with outcomes indexed by `k`, an outcome producing quantity `a_k` with probability `p_k` contributes `p_k × a_k` expected units. For material `j`,

```
type_chance_j = Σ p_k for outcomes giving material j
base_yield_j  = Σ p_k × a_k for those outcomes
yield_j       = base_yield_j + type_chance_j × b     for eligible table rows
yield_j       = base_yield_j                         otherwise
```

Here `b` is the configured chance of one extra eligible unit. The code uses an explicit dust and essence ID set for green quality. Shards and crystals receive no increment. The modeled bonus applies only to ordinary table estimates. Measured results already include whatever happened when the casts were observed. An item-specific override follows its own data.

A table is an assumption about random outcomes. The configured 50% chance is a model input. The replay does not independently verify this server mechanic. CraftPlan tags uncertainty for table-derived yields, small measured samples and other weak data. A low sample count can still affect the point estimate. The uncertainty indicator does not insert a numerical safety discount.

### Turning drops into copper

`SaleValue` reads the current minimum auction posting price, floors it to whole copper per unit and uses at least one copper for a valid positive price. Competitor listing volume supplies no information about future buyer demand. Let `s` be the finished item's unit price, `p_j` a material posting price, `f` the auction cut as a fraction, and `C` the chosen cost basis.

```
sell_gross = N × m × s
sell_net   = sell_gross × (1 − f)
DE_gross   = N × m × Σ(yield_j × p_j)
DE_net     = DE_gross × (1 − f)
profit     = route_net − C
ROI        = profit / C                  when C > 0
```

The optimizer assumes that the per-craft net return stays fixed as quantity grows. The acquisition side is quantity dependent. The sale side assumes all outputs sell at the chosen price. Time, failed auctions, relisting losses, storage, a separate Salvager charge and a statistical penalty for random drops are absent from this profit expression.

`BestReturn` compares net proceeds, with selling winning a tie. The disenchant route requires complete pricing of positive-yield outputs and must pass the Enchanting check. An explicit negative response from `HasEnchanting` removes it. The UI can still show the breakdown. A subtotal with missing outputs is insufficient for a complete DE route. A valid sale route can remain.

**CraftPlan uses the better eligible exit for its purchase decision.** A profitable sale of the pants can justify a purchase even when the disenchant route misses the desired ROI. Always record `bestRoute` as well as `deProfit` in an audit. Salvage Deals on its salvage tab evaluates disenchanting specifically.

## 7. How the quantity optimizer works

`Profit:BestCrafts` builds a fresh one-craft bill and valuation. It obtains a per-craft return `V` from the selected route, constructs a list of materials and prices the increasing quantities with separate cursors for full cost, checkout and a possible quote adjustment. Its cache key includes book version, recipe and outputs, route values, wallet, caps, floor, quote adjustment, held quantities and receipt characteristics. Changes in price age can update warnings independently of the batch choice.

The upper bound is the requested search cap clamped to 1 through 999, further bounded by available units and counted holdings for each material. Missing prices, currency requirements or unavailable output can prevent optimization. For a material consumed `r` at a time, the usual physical bound is `floor((listed depth + usable held units) / r)`. There are extra rules for a line with no remaining market book and stock priced only by receipts.

Define `C(n)` as full cost, `K(n)` as checkout, `G` as available gold in copper, `H` as a positive total ceiling and `h` as a positive per-craft cash ceiling. An inactive cap is omitted. When `GetMoney` cannot be read the optimizer treats the wallet bound as infinite.

```
budget(n)       = min(G, H, n × h)
increment(n)    = C(n) − C(n−1)
batch_profit(n) = n × V − C(n)
required_ratio  = 1 + minROI / 100
```

With a guard enabled, the protected path does the following.

1. Compute the full consumed cost and the remaining checkout for `n` crafts.
2. When checkout is positive, stop if pricing is partial or `V + 0.000001 < increment(n) × required_ratio`. The small tolerance is in copper and handles floating-point noise.
3. Check the whole batch against the same ROI requirement when it requires cash. The zero-checkout path has an explicit exception in the optimizer. The final order check also verifies an actual positive profit before spending.
4. Compare checkout with the applicable budget. Cash must cover whole bundles. A per-craft cap is an average allowance of `n × h` for the group.
5. Track the largest eligible affordable count, the highest profitable eligible count without a budget restriction and the highest profitable affordable count. Keep the smaller profitable count on near ties.
6. The protected UI recommends the most profitable affordable choice. The buy guard limits its search to the intended count and can require a reduction. It does not increase the player's order to a more profitable quantity without a separate action.

When both `/cp roi off` and `/cp risk off` are set, `CheckOrder` returns early. The unprotected UI can use the cash-only objective and, with an active ceiling, recommend the largest batch fitting the ceiling. An active risk limit with the ROI control off still selects a zero-percent floor for the optimizer. Numeric zero and a disabled setting differ in Lua.

The stopping rule is a policy applied to a sequence of increasing counts. It is strongest when marginal prices rise monotonically. Inventory valuation, bought lots, incomplete depth and bundle effects can break ideal monotonicity. It does not solve a global allocation across several recipes, bag slots, future auctions or expected hours worked.

## 8. Quote protection and the purchase ledger

### Reference profit and allowable deterioration

`Price:Scan` advances `scanID`. A completed scan calls `Profit:RememberScan`, clears earlier references and attempts to capture the current recipe and quantity. `Reference` associates a benchmark with recipe, count and scan. A newly selected count can use its first eligible valuation on that scan. The table stores the route, but the comparison uses the amount of best profit. The guard does not explicitly require the original route to remain the winner.

```
reference_profit = P0
allowed_drop     = d / 100
protected_profit = max(0, P0 × (1 − allowed_drop))
live_profit      = latest best net return − latest full cost
```

A live order must stay profitable, meet the ROI condition and leave at least the protected profit. The protection applies to the original profit amount for the retained reference. Repeated increases consume a shared allowance. Recomputing the benchmark from each successive quote would permit a larger cumulative drop.

For one changed input, unchanged revenue and other costs, the risk-only maximum additional cost is `P0 × d / 100`. For a whole-order ROI floor `r` as a fraction, total allowed input cost is at most `net return / (1 + r)`. Marginal ROI, wallet, ceilings, price freshness and supportable supply can impose lower limits.

### What the quote tells us

The commodity API supplies a quantity and quoted total without a seller-level allocation. For a scanned order cost `S` and quoted total `T`, the code computes `rate = T / S − 1`. The optimizer applies that proportional adjustment to the relevant scanned tiers for the newly quoted units. Held units are excluded from this scaling. The full-order calculation substitutes `T` directly.

This separates an exact observed total from an inferred shape of prices inside it. A seller removing the lowest tier and another seller raising the last tier can produce the same quote but different costs for a smaller order. The system cannot infer a newly reduced order's exact quote from that total. It needs another request.

### Sequence for a commodity

| Stage | Code path and checks |
|---|---|
| Request | `Auction:RequestQuote` calls `Profit:AllowOrder`. The bill must match the selected recipe, the item and the shortfall. It checks for a scan in progress, stale inputs, missing prices, estimated earlier receipts, depth and economics. |
| Price reply | `OnPriceUpdated` attaches the returned unit and total, reevaluates the plan, and exposes a quote only if approved. The requested-quote timeout is six seconds. |
| Second click | `Auction:Confirm` rechecks time, booking status, current bill, reference identity, planned cost, budget and both profit limits. CraftPlan uses a 45-second local quote lifetime. |
| Client call | The post-hook is suppressed during the add-on's own confirmation. Protected-call errors and explicit refusals are handled. A successful call books the exact quoted total and preserves the scan estimate separately. |
| Bookkeeping | `Auction:Book` records incoming items, calls `Session:Record`, then removes the purchased quantity from the front of the local price book. `Market:OnPurchase` updates the book version and saves the adjusted book. |

`Auction:RememberConfirmation` remembers an item ID and quantity for the quote lifetime to suppress duplicate success events after a real confirmation. Another actual confirmation can still book the same size. An event-only fallback also suppresses repeated same-frame notifications. Item and quantity plus time are weaker than a unique transaction ID. This client's success events are described in the source as unreliable, so the normal accounting point is the accepted call.

For an external commodity order observed through the hook without a supplied quote, the ledger can estimate from the current book before subtracting supply. Such a line is marked estimated. If even that pricing is unavailable, the ledger can retain an unpriced line. A manual auction-house buy or an unrelated add-on is outside CraftPlan's veto path. The Salvage Deals integration has an explicit receipt handoff described below.

For an item sold through item listings, `Auction:Click` can open the search. CraftPlan does not place a general automatic stack bid based on its optimizer's fill. A price estimate for an indivisible lot and the ability to buy that lot are separate concerns.

### Vendor checkout

`Vendor:Click` reads the merchant offering, rounds to a legal bundle count and considers stock. A pending merchant order has a 60-second lifetime. The guard permits necessary bundle overage but rejects a vendor quantity below the current requirement. `Confirm` resolves the item again, checks bundle size, price and availability, reevaluates the guard and calls `BuyMerchantItem` in legal chunks. The fallback per-call quantity is 200. It records the successful chunk count through `Session:VendorPurchase`.

An accepted merchant call is the add-on's evidence of a purchase. The audit should distinguish local API return handling from settlement confirmed independently through inventory and wallet changes.

## 9. Session accounting, History and migration

### What a visit covers

The first recorded purchase opens a visit. Closing the auction house files it. `Session:Restore` can close an unfinished saved visit on login. A visit stores individual payments and a raw AH sum in `spend`. `Session:View` exposes that sum as `spent`. The cost object and projected proceeds answer separate questions.

`PurchasedCrafts` groups actual quantities by item. For each matching reagent with positive purchased units it calculates how many complete crafts that purchase could cover. The minimum across those positive matches, capped by the intended plan, is attributed to this visit. For a group with `B_j` purchased units,

```
covered_crafts = min(N, min over positive matches of floor(B_j / r_j + 0.0001))
```

Unpurchased requirements do not reduce this count to zero. They might already be held, or the player might buy them later from a merchant. They still carry a cost. A purchase unrelated to every ingredient should not create output revenue. Test a visit buying two disjoint subsets of one recipe on separate trips. Computing a coverage count independently for each visit can attribute overlapping output to both trips. The Nightscape ledger itself contains one matching receipt.

### Assigning cost and revenue

`Session:BatchCost` uses the visit's receipt pool and the shared material calculation for the covered count. It consumes only the units required by that subset. It stores the rounded total, the vendor allowance, a list of outstanding supplies and estimate flags. For a supply that was valued at anticipated cost `A` for `Q` units, a later matching CraftPlan merchant purchase of `u` outstanding units at unit price `p` changes the allowance by

```
delta = u × (p − A / Q)
new_total = old_total + delta
```

The merchant purchase replaces the anticipated value for those units. `VendorPurchase` targets the latest corresponding filed visit using the selected recipe, stock visit marker and outstanding quantities, with no active AH visit. It can reduce the estimate flag once all outstanding supplies are actually covered and no other estimate remains. A vendor purchase through another interface may leave an allowance in place.

`Session:Projection` gets revenue from `Profit:Analyze` and `BestReturn` and scales the linear output side to the covered count. The cost side uses `BatchCost` or recomputes the smaller quantity. Multiplying the full order's average input price by the fraction of crafts can be wrong when tiers change. The saved gross and return are rounded to whole copper. A one-copper difference between a rounded receipt presentation and a calculation using fractional EV is possible.

`Session:Cost` returns an unknown result when a purchase is unpriced. Where present, `entry.cost.total` supplies the crafting expense. Older ended visits without the accounting version can retain AH spend but lack a supported total. `HistoryTotals` sums known costs on the cost side. It only accumulates returns and profit for visits with both a cost and a return. Consequently the header's aggregate return minus aggregate cost can differ from aggregate profit when coverage differs.

The newest 40 visits are retained for up to 120 days. A filed visit keeps up to 12 individual purchase lines and records overflow. The open visit can calculate costs before trimming. Clearing History removes filed visits and leaves the current visit and plan alone.

### Legacy recovery

`Session:Restore` attempts to reconstruct the most recent unversioned row only when it matches the saved schematic and output, has a positive craft count and has no omitted purchase lines. It rebuilds the bill, computes the best supported material cost, marks it estimated and sets `accountingVersion = 2`. The raw AH payment and saved return remain intact. A subsequent reload should not apply the reconstruction a second time. Older entries without enough evidence remain uncertain.

## 10. What happens after buying

### Mail and physical capacity

`Mail:Scan` records readable attachments and sale mail. A saved mailbox read has a six-hour trust window. `BuildPlan`, `SlotForecast` and `FitCrafts` consider actual bags, stack sizes, compatible bag slots, required materials and output space. Mail pickup is a constrained operation because an attachment can be larger than the requested shortfall. The take loop rechecks the selected attachment, avoids COD and unreadable purchases, and waits for evidence of a transfer. Constants include an eight-second take timeout and a maximum of 80 takes per run. The maximum order that can be afforded and the batch that can be held at once can differ.

### Learning and the separate Salvage window

The CraftPlan Salvage window belongs to `Salvage.lua`. It is distinct from the separate Salvage Deals add-on. It watches disenchant spell 13262, item changes and loot messages. The source item, eligible materials and cast completion must be reconciled. Inspect `BagSnapshot`, `ResolveDisenchant`, `FinishCastWatch` and `RecordDisenchant` when a sample looks implausible. A cast count and its material totals must refer to the same set of casts.

`Salvage:Estimate` has multiple projections. Remaining items include bagged and mailed source items plus outputs of the crafts being considered. It can also show the value of already earned materials. Its inventory-based projected gold calculation uses physical craftable outputs and loose materials left after allocating ingredients. The simplified expression is

```
inventory_net  = floor((projected DE value of physical outputs + loose value) × (1 − cut))
projected_gold = wallet + inventory_net + active_auctions + pending_sales + ready_mail
```

The add-on tracks incomplete inventory, unknown prices, stale books and partial sale snapshots separately. Projected gold is a balance forecast. Adding the earlier profit figure to that forecast again would double count value.

### Posting and proceeds

`Sell:BasePrice` uses the current price book. `Sell:Duration` selects the longest available posting duration, with an 86,400-second fallback. `Sell:Post` addresses an actual bag slot and sends a unit price for a commodity or total lot price for an item. Certain client flows still require the auction house's own confirmation.

`Proceeds:Estimate` reconciles owned auction rows with incoming sale mail. It separates active, sold but pending, and ready money, and tracks incomplete data and unknown deposits. For a remaining portion of a priced auction row it uses proportional gross and deposit and a floored cut. A returned deposit belongs to that cash reconciliation. The Profit panel's simplified successful-sale EV assumes the deposit is refunded. Both places should be reviewed before comparing posted proceeds to wallet changes.

## 11. Numerical reconstruction of Nightscape Pants

### Fixed test inputs

| Input | Value |
|---|---:|
| CraftPlan recipe ID in replay | 10548 |
| Output item ID | 8193 |
| Count and output yield | 131 crafts × 1 |
| Thick Leather, item 4304 | 14 × 131 = 1,834 |
| Silken Thread, item 4291 | 4 × 131 = 524 |
| Learned vendor unit, assumed for reconstruction | 405c |
| Dust, essence, shard posting prices | 2,194c, 16,999c, 12,000c |
| AH cut and Salvager probability | 5% and 50% |
| Model source for this replay | Green armor, item level 46–50, bracket table |

Use item 8193 plus the 14 and 4 requirement counts to match this recipe across add-ons. The bundled Salvage Deals test identifies its recipe as 5685. A raw recipe-key join would miss this pair.

### Replay the input ladder

The saved CraftPlan book was observed approximately 147 seconds before the purchase. It contained 56 retained price levels. Only the first nine are required to reproduce this order. The complete anonymized ladder appears in `tests/nightscape.lua`.

| Unit c | Available | Bought in simulation | Cumulative units | Subtotal c |
|---:|---:|---:|---:|---:|
| 566 | 411 | 411 | 411 | 232,626 |
| 567 | 11 | 11 | 422 | 6,237 |
| 568 | 137 | 137 | 559 | 77,816 |
| 569 | 96 | 96 | 655 | 54,624 |
| 570 | 82 | 82 | 737 | 46,740 |
| 572 | 272 | 272 | 1,009 | 155,584 |
| 575 | 94 | 94 | 1,103 | 54,050 |
| 578 | 121 | 121 | 1,224 | 69,938 |
| 579 | 744 | 610 | 1,834 | 353,190 |
| **Total** | | **1,834** | | **1,050,805** |

```
scanned average  = 1,050,805 / 1,834 = 572.958015267c per leather
quoted average   = 1,052,810 / 1,834 = 574.051254089c per leather
quote difference = 2,005c = 20s 05c
remaining depth  = 37,283 − 1,834 = 35,449 units
```

The replay leaves 134 units at 579c. Repeating the order on the adjusted book costs 1,064,010c. That is a replacement calculation. Seller-level matching and the precise cause of the 2,005c change cannot be recovered from the aggregate quote. The 2s price from the other display never occurs in this snapshot.

### Compute the disenchant EV

The table splits Dream Dust between 37.5% for one and 37.5% for two. Greater Nether Essence has 10% for one and 10% for two. Large Radiant Shard has 5% for one. The expected bonus adds the material-type probability multiplied by 0.5 to the two eligible types.

| Material | Base per item | Expected bonus | Total per item | Expected batch | Gross value c |
|---|---:|---:|---:|---:|---:|
| Dream Dust, 11176 | 1.125 | 0.375 | 1.50 | 196.50 | 431,121.0 |
| Greater Nether Essence, 11175 | 0.300 | 0.100 | 0.40 | 52.40 | 890,747.6 |
| Large Radiant Shard, 11178 | 0.050 | 0 | 0.05 | 6.55 | 78,600.0 |
| **Total** | | | | | **1,400,468.6** |

```
net per pair      = (1.5 × 2,194 + 0.4 × 16,999 + 0.05 × 12,000) × 0.95
                  = 10,156.07c
net for 131       = 1,330,445.17c
thread allowance  = 524 × 405 = 212,220c
scan cost         = 1,050,805 + 212,220 = 1,263,025c
scan profit       = 1,330,445.17 − 1,263,025 = 67,420.17c
reconstructed cost = 1,052,810 + 212,220 = 1,265,030c
expected profit   = 1,330,445.17 − 1,265,030 = 65,415.17c
expected ROI      = 65,415.17 / 1,265,030 × 100 = 5.171037%
```

The earlier screenshot used 2,193c per dust. That gives 106.891s gross and 101.54645s after cut per pair. With a hypothetical 45.52s constant cost, the resulting profit is 56.02645s. The saved replay's dust price is one copper higher. That small change contributes only 186.675c of extra after-cut value across 131 pairs. The main discrepancy is the input cost.

### Recover the historical displays

| Calculation | Copper | What it explains |
|---|---:|---|
| 14 × 200 + 4 × 438 | 4,552 | Profession price using the cached minima. |
| 1,064,010 + 524 × 405 | 1,276,230 | Earlier replacement-cost Profit display at the later vendor rate. |
| 1,064,010 + 524 × 500 | 1,326,010 | Older saved material valuation. The 500c thread rate is inferred from this equality. |
| 1,330,445 − 1,052,810 | 277,635 | Older History result before thread. |
| 1,330,445 − 1,265,030 | 65,415 | Whole-copper reconstructed History profit. |

### Test the protective limits independently

With a 10% drop allowance and 405c thread, the original profit can fall by 6,742.017c. The risk-only maximum leather quote is `floor(1,050,805 + 6,742.017) = 1,057,547c`. The recorded quote uses about 2.974% of the scan profit and passes this particular limit. A 2% drop allowance rejects it. A separate 10% ROI floor rejects the economics even at the scanned leather cost.

At 500c thread, scan profit is only 17,640.17c. If enough gold is available, the same 10% drop allowance permits at most 1,052,569c for leather. The 1,052,810c quote fails. The test raises the wallet to 140g for this case so a 130g budget does not reject the order before the profit test.

With empty inventory, 130g, 405c thread and a zero-percent floor, the saved ladder supports a best affordable batch of 134. It consumes 1,876 leather and 536 thread. Cost is 1,292,203c and expected profit is 68,710.38c. The same prices with a 5% marginal floor support 78. Craft 79 costs 9,679c and returns 10,156.07c, an incremental ROI of about 4.93%. Both quantities belong to this historical scenario.

## 12. Communication with Salvage Deals

The bridge is defined in `Profit.lua` near 688. It exposes the following calls.

| Export | What crosses the boundary |
|---|---|
| `Limits()` | CraftPlan minimum ROI and profit-drop limit in percentage points, then enabled per-craft and total cash limits in copper. |
| `VendorPrice(id)` | Merchant unit, whether learned, bundle size and any stock restriction. |
| `ProtectedProfit(profit, risk)` | Common arithmetic for the minimum retained profit. |
| `BeginReceipt()` | If available and clear to proceed, clears CraftPlan's pending auction state and sets its confirmation suppression flag. |
| `EndReceipt(ok, id, amount, total, planned)` | Releases the flag and, after an accepted call, remembers the confirmation and books the commodity once with its quote and plan amount. |

The receipt call carries **no Salvage Deals recipe ID, batch count, route, sale price or expected yield**. CraftPlan can therefore record the correct AH cash amount while its own selected bill is different. Verify the selected recipe, output, quantity and exit before attributing a Salvage Deals receipt to a CraftPlan History projection. An item bid through Salvage Deals' `PlaceBid` path does not use this commodity handoff.

The bridge does not export the full optimizer. Salvage Deals computes its own expected proceeds and price-depth curves. It imports limits and applies its own local requirements. It can use a different cut, a measured drop distribution or a later price snapshot. A matching item name is insufficient for comparing the panels.

## 13. How to reproduce and challenge this behavior

Run from the CraftPlan directory with Python and Lupa available. These tests use local mocked APIs. They do not send orders to the game.

```powershell
python tests/run_tests.py
python -c "from lupa.lua51 import LuaRuntime; LuaRuntime().execute('dofile([[tests/nightscape.lua]])')"
```

The reviewed suite contains 25 Lua test files. `tests/nightscape.lua` includes the 56-level fixture, both thread rates, the penny boundary on the quote, 134 affordable crafts, a 10% ROI rejection, risk changes while a quote is open, invalidation on rescan, adjusted book persistence, a duplicate success event, migration, vendor checkout, a steep second craft, stale prices and the cross-add-on receipt handoff. `tests/optimizer.lua`, `tests/profit.lua`, `tests/prices.lua`, `tests/purchases.lua`, `tests/session*.lua` and `tests/vendor*.lua` isolate related behavior. Mail, projected gold, salvage and sale mail also have their own checks.

### Review priorities

These are questions and edge cases for the next reviewer. Where an issue is conditional, establish a failing fixture before deciding on a change.

1. **Exit mismatch.** Give the finished item a high sale price and a weak DE return. Check whether a player intending only DE could pass CraftPlan's best-exit guard. Compare with the Salvage Deals salvage tab.
2. **Reference lifetime.** Alter quantity, cut, enabled Salvager, inventory, learned output or recipe while a quote waits. Distinguish a new scan, a different reference object and a new valuation under the same reference. Verify that an expired or superseded quote cannot be confirmed.
3. **Receipt pooling versus marginal tiers.** Price a cheap first tier followed by an expensive second tier, buy it, then raise the price of another ingredient. CraftPlan averages paid lots. Salvage Deals remembers tier allocations within its working batch. Compare the final incremental ROI.
4. **Cross-visit attribution.** Buy one reagent on visit A and a different reagent on B. Inspect total projected crafts across the two visits. Repeat with several recipes in one AH visit, including an unrelated Salvage Deals purchase.
5. **Inventory reconciliation.** Simulate partial mail collection, bag updates during a transfer, sold auctions, bank visibility changes and duplicate observations. Check whether a shrinking stock pool can be reduced too soon or consumed twice.
6. **Merchant bundles and missing prices.** Test a vendor offer that becomes limited or changes after a quote, a rounded last bundle, and an earlier external purchase with no known total. Confirm the UI distinguishes estimated cost, unknown cost and paid cost.
7. **Mixed alternatives.** Include repeated, overlapping and differently ordered ingredient sets. Check whether a merged cheap fill can be purchased with the actual item IDs requested by the UI.
8. **Execution uncertainty.** Simulate an API call that appears accepted followed by an asynchronous failure. Trace incoming counts, stock, quote flags, local supply and visit lines. The current client-call model deserves scrutiny wherever final delivery is uncertain.
9. **Market effects outside the model.** Recalculate a lower realized output price, a failed auction, a Salvager expense and a small sample of lucky or unlucky casts. Keep projected EV separate from realized profit and wallet movement.

For each finding, report the minimal input data, actual return values, expected arithmetic, relevant function and line, and an offline regression case. Preserve the original scan, quote and receipt separately so another reviewer can reproduce the decision without a live purchase.
