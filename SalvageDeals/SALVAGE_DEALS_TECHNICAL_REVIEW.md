# Salvage Deals 1.8.0 | Technical handoff and calculation audit

**Review snapshot · 14 December 2026 · WoW Forever interface 16001**

This is a standalone guide to the installed `SalvageDeals` add-on. It explains how a craft or direct purchase gets into the ranking, how a selected batch gets priced, and what must be true before the add-on calls the auction API. It includes a reconstruction of Nightscape Pants and the boundaries of the CraftPlan integration. The companion guide is `CRAFTPLAN_TECHNICAL_REVIEW.md`.

Paths are relative to `SalvageDeals` except where another add-on is named. Function names are the durable references. Line numbers refer to the reviewed files. The arithmetic describes this implementation and the supplied data. A computed average cannot verify a random game mechanic or a future auction sale.

**Where to start**

| Review question | Sections |
|---|---|
| Which deal is being valued? | [Row and exit types](#1-what-question-each-part-answers), [source map](#2-code-and-storage-map) and [catalog](#3-how-the-catalog-becomes-rows) |
| Can a cheap-looking listing supply the order? | [Price collection](#4-where-prices-come-from) and [ranking](#5-the-one-unit-ranking-model) |
| How does the add-on predict drops? | [Disenchant math and learning](#6-disenchant-mathematics-and-measurement-quality) |
| How much can the player buy? | [Shared limits](#7-the-selected-plan-and-the-craftplan-bridge), [batch math](#8-how-the-optimizer-determines-how-much-to-buy) and [confirmation](#9-from-the-first-click-to-a-recorded-payment) |
| Why do the Nightscape examples differ? | [Original replay](#10-original-nightscape-pants-replay) and [later measured snapshot](#11-later-saved-salvage-deals-observation) |
| How can another agent verify the claims? | [Controls](#12-operational-walkthrough-for-a-reviewer) and [tests and review priorities](#13-regression-tests-and-independent-checks) |

## 1. What question each part answers

Salvage Deals considers two ways to obtain an output and two ways to turn it into gold.

| Selected tab | Craft row | Buy row |
|---|---|---|
| Salvage deals | Acquire the ingredients for one craft. Disenchant all its outputs. Value the expected materials after the auction cut. | Acquire one finished item at auction. Disenchant it. Value the expected materials after the auction cut. |
| Vendor flips | Acquire the ingredients. Sell all crafted outputs to a merchant for their vendor sell value. | Acquire a finished item at auction and sell it to a merchant. |

A **Craft** row and a **Buy** row for the same item can have different costs, quantities, margins and stop prices. The vendor that supplies thread belongs on the input side. A vendor buying finished pants belongs on the revenue side. Confusing those two prices changes both the units and the economics.

There are three levels of decision.

1. **The ranking** compares a single craft or a single finished item across a large catalog. The user can sort by profit, margin, cost or another metric. A row marked **Verify** needs a stronger price observation.
2. **The selected plan** checks the available units at increasing prices. It evaluates profit on each additional unit and chooses the highest total expected profit within the permitted prefix. A craft order can reach 999 crafts. A direct Buy selection is capped at 40 items.
3. **The live order** requests a quote or locates one listing eligible for an individual bid. It checks the selected batch again at the offered price and immediately before the confirming click. The player still makes the purchase decision.

The principal bug under review was using a browse minimum as though the total advertised quantity were available at that minimum. The revised exact path requires a fresh input ladder. A second issue was a minimum Buy quantity of one even when no item qualified. An ineligible current selection now returns zero through `UI:BuyQuantity`.

## 2. Code and storage map

| Source | Entry points and review purpose |
|---|---|
| `SalvageDeals.toc` and `Core.lua` | Load order, version, optional CraftPlan and Auctionator dependencies, settings, database migration, market key, item cache and rebuild events. |
| `Data.lua` and `tools/gen_data.py` | Bundled normalized catalog and the tool used to generate it. Offline review can use the installed data unchanged. |
| `Catalog.lua` | `FromData` 54, `FromClient` 89, `Build` 165, `PricePlan` 293, `ReadSchematic` 361, `VerifyOpenProfession` 462. |
| `Disenchant.lua` | `ApplySalvager` 61, green armor table near 132, `Find` 328, `Aggregate` 363, `Estimate` 398, `Value` 506, learner near 599–705. |
| `Prices.lua` | `Vendor` 94, `Input` 99, `Consume` 108, `Depth` 131, `Affordable` 169, `BuildLadder` 292, result parsers 323 and 352, `Enqueue` 623, `onResults` 737. |
| `FastScan.lua` | `rowOf` 132, `keep` 155, class-based grouping 208, exact follow-up 299, `Start` 460. |
| `Model.lua` | `SlotCost` 39, `RowFor` 71, `BuyRow` 278, `SORTS` 375, `PassesFilter` 451, `Build:Add` 618, `Build:Commit` 682. |
| `Plan.lua` | `Limits` 13, `fresh` 31, `Select` 43, `Verify` 64, `fill` 91, `Evaluate` 126, `Check` 221, `Record` 252. This is the selected-batch engine. |
| `Purchase.lua` | `State` 63, `SingleItemAuction` 118, `Cheapest` 130, `Ready` 167, `CheckResults` 220, `Click` 275, `Buy` 352 and `OnQuote` 445. |
| `UI.lua`, `Theme.lua`, `AHBar.lua` | Ranking, search, filters, details, order controls, slash commands and auction-house integration. `UI:RefreshDetail` is where the scan, selected count, recommendation and pending quote meet. |
| `tests/test_suite.lua`, `tests/protection.lua`, `tests/mock_wow.lua`, `tests/run_tests.py` | Deterministic tests, client substitutes and the test loader. |

### Persistent state

`SalvageDealsDB` is the saved variable. Its main sections include `settings`, `prices`, `measured`, `client` and `meta`. They hold the user's configuration, auction observations, observed disenchant yields, client-confirmed recipe data and scan or migration metadata.

`Core.lua` initializes defaults without replacing explicit settings. A price-schema migration handles older ambiguous stack pricing. The depth migration marks older browse records as summaries and can restrict an ambiguous final level from a previously capped book. `MarketKey` combines realm and faction. A mismatch clears the saved price table. The catalog and the measurement table have different lifetimes from the price cache.

The working purchase state is separate. `Plan.orders` holds batches with payments in memory, keyed by row key. `Plan.active` refers to the current selection. `Purchase.lua` holds per-item states and the current search and commodity quote. A UI reload clears these runtime structures. A changed price book can survive the reload through saved variables. The working batch's per-tier cost attribution does not survive in Salvage Deals.

### Configuration and units

All monetary calculations below use copper. One silver is 100 copper and one gold is 10,000 copper. Settings with similar names can have different units in the two add-ons.

| Input | New profile | Meaning |
|---|---:|---|
| `settings.cut` | 0.05 | Fraction deducted from proceeds on the salvage route. |
| `settings.minMargin` | 0.10 | Fractional ROI threshold. The observed player profile used 0.05. |
| `settings.minProfit` | 100 | Minimum absolute profit in copper, applied in filtering and to each incremental unit in the planner. |
| `settings.maxCost` | 0 | Per-craft budget in copper. Zero means no local cap. |
| `settings.profitRisk` | `inherit` | Use the available CraftPlan profit-drop percentage, or a 10% default when standalone. Numeric overrides use percentage points. |
| `settings.salvager` / `salvagerBonus` | true / 0.5 | Model an eligible green item receiving one extra dust or essence with the configured fractional probability. |
| `view` / `sort` / `desc` | salvage / profit / true | Default exit, ranking key and direction. |
| `onlyProfitable` / `knownOnly` / `inGameOnly` | true / false / true | Initial screening of the catalog. |
| `showBuys` / `fastScan` / `autoScan` / `learn` | true | Enable direct-item candidates, browse discovery, automatic scanning and measurement. |

The commands `/sd margin 5` and `/cp roi 5` mean the same percentage but store it as 0.05 and 5 respectively. The bridge divides CraftPlan's ROI by 100 before comparison. `/sd risk 5` and `/cp risk 5` both use percentage points and refer to the fraction of projected profit a price increase may consume.

## 3. How the catalog becomes rows

### Recipe sources

The bundled data record is indexed by recipe key. Its array supplies output item ID, units made, profession index, category index, a flat ingredient sequence and availability information. `FromData` reads pairs of ingredient ID and quantity into slots. `FromClient` normalizes required slots from a prior client read and preserves alternatives. `Catalog:Build` favors a valid client record for the same recipe key, falls back to the bundle and also admits client-only recipes.

The trusted recipe stamp combines the current client build and bundled data stamp. A mismatch invalidates the saved client read. A profession window can trigger a new schematic verification, processed in chunks of 25 with a 900-second verification-session lifetime. Recipe verification determines what the recipe uses. The **Verify** button in the deal panel requests auction prices for the current selection. These are different operations.

`Core.lua` resolves item facts from the client and bundled data. The ordinary disenchant class check permits quality 2 through 4 and class 2 or 4. Wands are excluded using the client weapon subclass or a subclass name match. Vendor deals can include items with a positive merchant payout even when they cannot be disenchanted. Availability, client recognition and Season of Discovery status affect which crafts are treated as released.

The craft key is `craft:<recipeID>`. The direct item key is `buy:<itemID>`. The builder keeps one Buy candidate for a given output while allowing several recipes that produce it. A Buy row does not require knowing the crafting recipe. For a cross-add-on comparison, match the output ID, units made and normalized ingredients. In the Nightscape fixtures CraftPlan uses recipe 10548 and the Salvage Deals bundle uses 5685. Both produce one item 8193 from 14 units of 4304 and four of 4291.

### How the work is scheduled

`Model:Rebuild` can build synchronously. The asynchronous path uses slices with approximate targets of five milliseconds outside combat and two in combat, with a minimum of 20 and maximum of 250 records per step. The completed tables are swapped into the model in `Build:Commit`. The UI resolves selection by key against these new rows. A catalog row kept from a previous render should not be assumed to be the current model object.

`Build:Add` contains protected calls around row construction. A broken row can disappear while the remainder of the catalog builds. When investigating a missing deal, inspect availability, `Model.WhyExcluded`, `Model:RowByKey`, `allRows`, and any exception in a protected row builder. A successful rebuild alone does not prove every expected recipe was evaluated.

## 4. Where prices come from

### Planning a scan

`Catalog:PricePlan` collects ingredient IDs, possible disenchant materials and eligible finished items for Buy rows when enabled. It deduplicates IDs. An “only missing” plan includes an item when its price is absent or older than six hours.

`Prices:ScanAll` can choose a browse scan if the API is available, fast scanning is enabled, the requested set contains at least 60 IDs and either more than 200 IDs are requested or there has been no browse in the last 600 seconds. A smaller or targeted search uses the item-by-item queue. `Prices:ScanVisible` collects IDs from current rows. `Plan:Verify` constructs a narrower queue for the selected deal.

The age limits answer different questions.

| Limit | Use in the code |
|---|---|
| 600 seconds | Maximum age for an eligible order price in `Plan.fresh`. Also used by separate recent-browse logic. |
| 2 hours | Ranking confidence threshold in `Model.lua`. |
| 6 hours | Missing-price refresh planning. |
| 24 hours | Old-price classification on a model row. |
| 30 days | Long-term price record pruning. |

A row can remain visible and have a favorable-looking confidence indicator after its order eligibility has expired. A manual targeted **Verify** is the most direct way to get current market evidence.

### Browse discovery

`FastScan.lua` scans auction-house browse pages. It can group items by item class and real client subclass. Groups containing more ingredients are prioritized. The scan has bounds for pages, row processing, unproductive updates and elapsed time. Constants include 80 pages, a 1,500-row bound, a 180-second deadline and five seconds for a first answer.

`rowOf` ignores owner and account listings. It favors an explicit unit price or minimum. With a bare buyout and a quantity larger than one, the browse parser can try dividing by quantity and comparing against a vendor-sell floor. That is a heuristic specific to those ambiguous browse fields. The exact item search parser has a different unit-price rule.

The scanner deduplicates explicit auction IDs and summary keys that recur in multiple result payloads. When the row supplies a minimum and a total quantity larger than one, it sets the summary flag. A broad result is only treated as sufficiently complete to retire missing prices under additional coverage checks, including a 40% plan-coverage threshold. A follow-up exact search checks unseen items. For a very large gap it can focus on materials and previously cached items first.

A browse total can combine stock at many prices. One low minimum and a large quantity do not encode a complete price curve. The current implementation handles that limitation in several places.

- A fresh, complete, detailed book can survive a newer summary-only browse result.
- `Prices:Depth` refuses an executable multi-unit price from a summary. `Prices:Affordable` reports zero units for a summary.
- `SlotCost` can form a provisional lower bound of minimum times count to discover candidates. It retains the shortage and summary flag. This upper bound on profit can influence discovery filters. The UI marks the cost **Verify** and suppresses the unverified profit, margin and score for an incomplete craft.
- A one-unit minimum can still inform a one-item ranking. The order path rejects browse-sourced input books, including many that do not need to be labeled multi-unit summaries.

### Exact and passive item searches

`Prices:Enqueue` starts or updates a queue. The current constants use a 0.35-second gap, a local 75-send window over 60 seconds, eight-second timeouts, two tries, up to three requests for more results and bounded waits for unready item keys. The auction house can throttle more strictly.

For commodities the parser reads unit price and quantity. It removes owner quantities and excludes account rows. For item search results on this client the preferred price is `unitPrice`, with `buyoutAmount` used as a per-unit fallback. Dividing that field again by stack quantity can manufacture an impossible profit.

`BuildLadder` sorts prices, merges equal-price tiers and keeps up to 40 distinct levels. The unretained tail is flagged as truncated. It records fields including `low`, `median`, `mean`, `units`, `listings`, `levels`, `source`, `at` and completeness metadata where supplied. Total units in the original result can exceed the sum of units retained in the first 40 levels. The selected optimizer stops at available retained evidence.

Search events from other UI activity can also populate the book as `passive`. Partial results should not displace a complete record. A lookup in progress for a specific single-item purchase avoids overwriting the reference book with its live listing. A failed search can mark an earlier record failed. A complete empty result can remove an old book. These transitions matter when a row appears to change without a manual Salvage Deals scan.

## 5. The one-unit ranking model

### Ingredient choice and cost

`Model.RowFor` computes the cost of **one craft** before choosing which route to display. For a requirement of `r` units and ascending price tiers `(p_i, q_i)`,

```
take_i = min(q_i, max(0, r − units_already_filled))
cost   = Σ take_i × p_i
average_unit = cost / r                     for a complete fill
```

`Prices:Depth` can extrapolate the last retained price when an ordinary detailed ladder is short. It returns actual filled units and a thin flag alongside the estimate. The special summary rule takes precedence for a multi-unit summary. The selected batch's `fill` function requires actual supply and stops on a missing level.

For an ingredient that can be sourced from a known merchant, `Prices:Input` can use CraftPlan's merchant price. A projected craft consumes the units required. The plan later considers the full bundles that must be purchased. A positive known vendor offer with stock takes precedence for the chosen item. The direct Buy row uses auction depth for the finished item even if that finished item also has a merchant price.

For interchangeable ingredients the slot scorer evaluates each acceptable ID and prefers a complete option over an incomplete one, then the least expensive option within a completeness class. The model records the chosen ID. It does not optimize an arbitrary mixture of IDs over the eventual batch. The selected planner groups repeated chosen IDs and increases their common requirement. A cheaper alternative for 100 crafts can differ from the alternative that won for one.

### Gross value, net value and ROI

Let `m` be the number of outputs per craft, `y_j` the expected quantity of material `j` from one disenchant, `s_j` its unit sale price, `f` the fractional auction cut and `C` the one-craft material cost.

```
DE gross per item = Σ y_j × s_j
DE net per item   = DE gross per item × (1 − f)
craft DE value    = m × DE net per item
craft vendor value = m × vendor sell price of one output
profit            = selected value − C
ROI               = profit / C                        if C > 0
BEST score        = profit × abs(ROI)                  when defined
```

The score preserves a loss's negative sign and is scaled for display relative to the highest positive score on screen. It is a ranking metric. It does not express gold per hour, expected value across an entire book, a confidence interval or a probability of success.

For a Buy row, `m = 1` and acquisition cost is the finished item's auction price. A craft producing multiple outputs can have a larger revenue figure than the corresponding single-item Buy row. The model can also calculate a sale-on-AH comparison when the crafted item's listing price is known. That informational number does not switch the selected plan away from the current salvage or vendor tab.

### Break-even and the stop price

For expected per-item payout `V` and minimum return `r` expressed as a fraction,

```
(V − price) / price ≥ r
price ≤ V / (1 + r)
```

This is the unit-price threshold behind the stop price. The display also has whole-copper break-even fields. `Prices:Affordable` walks ascending levels and counts units priced no higher than the threshold. On a craft row this particular affordable count refers to buying the finished item outright. It is not the number of crafts that its component books support. A threshold based only on ROI can still be too high once the absolute profit floor, quote deterioration, supply and wallet are checked.

### Filters, sorting and confidence

The model screens view eligibility, recipe availability, profession, quality, learned status, thin-market preferences and the search text. It then applies profitability, the effective ROI floor, the absolute profit floor and per-craft cost restrictions. Some inputs used as lower bounds remain useful for discovery. A summary-only candidate must pass the selected planner before it can be bought.

The comparator prioritizes complete costs before applying the requested sort. Common sorts include profit, margin, cost, value, vendor profit, item level, name, score and kind. The single-unit confidence rules look at unavailable prices, depth, summary status, age, disputed tables and missing disenchant prices. The model can count a missing DE output as zero in a flagged subtotal. The order planner requires a complete positive payout. The catalog's visible or profitable row counts are therefore insufficient evidence of executable orders.

## 6. Disenchant mathematics and measurement quality

### Table estimates

`Disenchant:Find` selects an item-level bracket using item quality and class. Green armor and green weapons have separate tables. Blue and epic items have their own brackets and selected rules. A specific item can have an override. In this snapshot Green Lens, item 10504, has a fixed Large Radiant Shard override.

For each table outcome `k` with probability `p_k` and amount `a_k` of material `j`, `Aggregate` groups the contributions into a row with its chance and expected units. Table probabilities in the source are percentage values and must be divided by 100.

```
P(j)           = Σ p_k                      across outcomes giving j
base_yield(j)  = Σ p_k × a_k               across the same outcomes
bonus_yield(j) = P(j) × b                   for eligible green dust or essence
expected(j)    = base_yield(j) + bonus_yield(j)
```

For an eligible material, the additional quantity is one unit conditional on a successful Salvager roll. The default bonus probability `b` is 0.5. With a 75% dust outcome, the expected extra dust is 0.375 per disenchant. Multiplying the original expected dust quantity by 1.5 would implement a different mechanic. The code excludes shards, crystals and ineligible item qualities from the bonus. The bonus is a configured model assumption.

The bundled Forever rules include a default single Nexus Crystal for epic item levels 61–88 and a single Large Brilliant Shard for rare 56–65. `/sd epics classic` and `/sd rares classic` select alternate distributions. These statements describe the add-on's configuration. The code and replay do not independently prove the server probabilities.

### Measured yields and their precedence

The learner keeps a count of casts and material totals per source item. `Learn:OnCastStart` captures relevant bag counts. `Learn:OnLoot` checks a 12-second window, parses eligible loot and looks for exactly one source item ID whose bag count dropped by one. Ambiguous evidence leaves the attribution unresolved. A supported match increments the recorded cast count and material totals, then clears the pending cast.

For a measured source with `k` casts, the estimated units of material `j` are

```
measured_yield(j) = accumulated_quantity(j) / k
```

A measurement can supersede a multivariate table even with a very small sample. A deterministic single-outcome bracket rejects a contradictory measurement. For example, a supposed 75 shards from 49 casts on an item defined to yield exactly one is treated as inconsistent. Eligible measured results receive no extra simulated Salvager increment. The item was observed in whatever buff state existed during the cast.

For a measured variable distribution, materials never observed can be absent from the returned rows. A price check can therefore be complete for the measured rows even when the underlying bracket includes additional possible outcomes. Zero observed shards in two casts says little about the true shard probability.

**The cast count is essential context.** No automatic confidence interval, shrinkage toward the table, lower confidence bound or minimum sample threshold is applied to this measured average. The selected panel reports the sample count. The financial guard protects the point estimate it receives. It cannot correct an optimistic yield model.

### Turning expected units into proceeds

`Disenchant:Value` multiplies the expected amount of each material by the provided price lookup. It computes the gross sum and applies the auction cut once to that sum. The model can display partial data. In the selected plan, the lookup requires acceptable output prices for every returned row and rejects an incomplete payout. A Buy row uses one disenchant. A craft row multiplies by the number made.

The projected proceeds assume the entire output sells at the current price. There is no demand curve, time-to-sale model, deposit-loss allowance, independent Salvager operation cost, or capital charge for waiting. If the player expects any of those costs, they must be incorporated separately when reviewing the true economic result. The user may choose tighter limits, but those limits do not estimate the omitted expenses.

## 7. The selected plan and the CraftPlan bridge

### Reading effective settings

`Plan:Limits` queries `_G.CraftPlanPricing` when it exists. The installed CraftPlan 1.27.0 defines that API in `../CraftPlan/Profit.lua` near line 688. It supplies ROI and profit-drop percentages, two optional cash ceilings, merchant prices, a protected-profit helper and a commodity receipt handoff.

```
effective_ROI = max(0, SD.minMargin, CP.minROI / 100)
per_limit     = smaller positive value of SD.maxCost and CP.perCraftCeiling
total_limit   = enabled CP.totalCeiling, otherwise zero
```

For the risk allowance, a **smaller** percent is stricter. A numeric local value is combined with a numeric CraftPlan limit by taking their minimum. With `inherit` the numeric CraftPlan value is used when present. Without a bridge and without a numeric local value, the fallback is 10%. If a bridge exists and its drop limit is explicitly disabled, an inherited setting has no numeric drop allowance check. Margin, positive-profit, supply and budget checks still apply.

| Local margin | CraftPlan minimum ROI | Local drop setting | CraftPlan drop | Effective result |
|---:|---:|---|---:|---|
| 5% | 0% | inherit | 10% | Require 5% ROI, allow up to 10% profit erosion. |
| 5% | 10% | inherit | 10% | Require 10% ROI, allow up to 10% erosion. |
| 10% | 5% | 2% | 10% | Require 10% ROI, allow up to 2% erosion. |
| 0% | 0% | 25% | 10% | Require positive profit and the absolute floor, allow up to 10% erosion. |
| 5% | absent | inherit | absent | Require 5% ROI and use the standalone 10% drop setting. |

The two add-ons do **not** share a wallet ledger, selected recipe, position in the purchase sequence, complete price book, measured samples, auction cut or Salvager configuration through this API. Their exit choices differ. A stricter common guard can operate on different projections.

### Selection and verification

`Plan:Select` cancels held Salvage Deals quote state and restores any paid batch stored under the row key. Changing the selected count or view can reset the baseline. A new craft selection normally starts at one craft. For a Buy selection the planner can choose its best affordable amount, up to 40. The detail panel initially shows a selected count and a separate **Use N** recommendation. Pressing **Use N** selects the quantity. It does not submit an order.

`/sd batch 131` sets the selected count directly for a craft row. The command validates the integer and the view's maximum. Selecting `x1` or `New x1` explicitly starts a new single-unit plan and clears the working receipt history for that row. The regular Use button is disabled while a quote is pending or materials have already been bought. An active paid selection limits the ordinary recommendation to the current count.

`Plan:Verify` performs the following actions.

1. For a direct Buy row, include the finished item. For a Craft row, include each accepted ingredient ID unless the merchant lookup supplies a vendor price.
2. On the salvage tab, add the material IDs currently in the row's disenchant breakdown. Vendor flips need no DE output prices.
3. Deduplicate IDs and enqueue an exact replacement scan. A successful enqueue invalidates held Salvage Deals quote state and clears the selected reference profit.
4. Rebuild the model and detail when the new book is usable. A new scan generation makes older quote references invalid. The first usable projection for the chosen count establishes the new profit reference.

The narrow Verify action and every possible background price event do not have identical effects. `Plan:Check` binds an order to a generation and references to the relevant books. `Plan:Verify` explicitly clears a batch baseline. Review rescan, passive-search and selection transitions separately when tracing a changed comparison price.

### Freshness and usable supply

`Plan.fresh` requires a record with a timestamp, age from zero through 600 seconds, no failure flag, and no explicit `complete=false`. A nil completeness field is not an explicit rejection under this predicate. Inputs additionally require a nonempty detailed ladder, no summary flag and a source other than `browse`. The output lookup uses the general freshness checks and can use a recent posting minimum without an input-style depth requirement.

An exact, learned vendor unit can substitute for an input book. The plan also keeps the merchant bundle size and stock limit. An estimated vendor price triggers a request to visit the merchant before protected use. A merchant ingredient is labeled in the detail table and the auction click is removed. A missing CraftPlan bridge means this code has no merchant price provider and ordinarily uses Salvage Deals' auction records.

For a material already bought in full within this batch, the recorded tiers can value those units even if the live book is empty. Any additional required quantity still needs valid supply.

## 8. How the optimizer determines how much to buy

### The inputs of one evaluation

`Plan:Evaluate(row, batch, limit, offer)` validates the active row key and view and refuses to plan during a scan. It obtains the current settings, selected payout and prices. It groups repeated selected material IDs into a single line with a per-craft requirement. It collects reference objects or vendor signatures for later validation.

The planner assumes a fresh acquisition for the deal except for **receipts attached to this working order**. It does not credit unrelated bag stock, bank contents, the mailbox, goods on the way from previous sessions or the user's other active auctions. A CraftPlan bill can credit those sources and display a different remaining checkout for the same recipe.

For each ingredient `j` and candidate count `n`,

```
required_j(n) = n × requirement_per_craft_j
covered_j(n)  = min(required_j(n), quantity_paid_in_this_batch_j)
missing_j(n)  = required_j(n) − covered_j(n)
```

Paid quantities are valued against stored tiers. Pending quantities walk the current ladder cheapest first. The implementation advances cursors while counts increase, so it does not have to replay the entire book from the beginning for every additional craft. Cursors are local to the evaluation. A later evaluation reconstructs them.

### Merchant cost, cash and overage

At merchant unit price `u` and bundle size `b`, a need for `Q` additional units produces

```
merchant_units    = ceil(Q / b) × b
merchant_checkout = merchant_units × u
merchant_expense  = Q × u
```

If the rounded order exceeds a finite stock limit, that count cannot be supplied. The difference between cash and expense belongs to unused stock. A seven-unit requirement with a bundle size of five and unit price of 5c consumes 35c of inputs and requires a 50c checkout. The user still needs to purchase vendor supplies at the merchant. Salvage Deals does not provide a merchant-buy button.

### Cost curves and marginal return

The implementation evaluates craft counts from one through the smaller of the caller's bound and 999. A direct Buy row has a ceiling of 40. Write `V` for the selected net payout per craft or item, `C(n)` for the consumed value of all inputs, `K(n)` for remaining checkout, and `A(n)` for the portion already paid for the candidate.

```
incremental_cost(n)   = C(n) − C(n−1)
incremental_profit(n) = V − incremental_cost(n)
batch_profit(n)       = n × V − C(n)
batch_ROI(n)          = batch_profit(n) / C(n)
```

The first candidate uses `C(0) = 0`. At each count the planner applies the following tests, with a floating-point allowance of approximately one millionth of a copper where used.

| Decision | Condition |
|---|---|
| Physical supply | All required units are covered by recorded quantities and available levels or merchant stock. |
| Wallet | `K(n) ≤ current GetMoney()`. If the API is unavailable the wallet bound is effectively infinite. |
| Optional total budget | `K(n) + A(n) ≤ total_limit`. A paid first ingredient cannot restart the budget. |
| Positive incremental gain | `V > incremental_cost(n)` with the code's small tolerance. |
| Minimum incremental ROI | `V ≥ incremental_cost(n) × (1 + effective_ROI)`. |
| Minimum incremental copper profit | `V − incremental_cost(n) ≥ settings.minProfit`. |
| Per-craft budget | `K(n) + A(n) ≤ n × per_limit` when enabled. |
| Choose the result | Keep a qualifying result only if total profit exceeds the current best by more than the tolerance. |

A shortage, wallet or total-budget failure, nonpositive additional profit, ROI failure or absolute-profit failure stops the search. A per-craft budget failure can be skipped because sharing a bundle across more crafts may lower average checkout. This distinction is visible in the loop in `Plan.lua`.

The selected planner enforces ROI on every incremental unit. Adding those inequalities gives the batch ROI inequality under the constant-payout model. A separate batch-average check alone would allow early cheap inputs to hide weak late crafts. The higher-margin first units cannot subsidize the expensive tail under this policy.

For an ordinary sorted input ladder and fixed output price, every included unit contributes positive profit. The highest-profit eligible prefix is often the longest qualifying one. The policy deliberately gives up some positive expected gold when the player requires a return higher than break-even. It does not allocate the wallet among different recipes, optimize production time or prove buyer demand.

### Why the original scan profit is a separate limit

Let `P0` be the reference profit for the selected quantity and `d` the allowed percentage drop. The protected threshold is

```
retained_profit = max(0, P0 × (1 − d / 100))
```

A 10% allowance lets a 1g expected gain lose 10s and a 10g expected gain lose 1g. The absolute tolerance grows with expected earnings. Keeping a 10% share of the original profit would mean allowing a 90% drop, a very different setting.

`UI:RefreshDetail` can establish the baseline as soon as a selection has a usable result. `Plan:Check` can initialize it at first request if needed. Confirmed payments alter the current cost. They do not automatically grant a new percentage allowance for the next ingredient.

Suppose a vendor exit pays 3,000c. Two ingredients were expected to cost 1,000c each. The original profit is 1,000c. At a 10% loss allowance the batch must retain 900c. The first ingredient at 1,060c leaves 940c. The second at 1,060c would leave 880c and is blocked. The second price increase is only 60c. It is the cumulative 120c that crosses the limit.

## 9. From the first click to a recorded payment

### State machine

`Purchase.lua` holds one active search or commodity request, plus item-indexed row states. The main states are `looking`, `ready`, `lot`, `failed` and `bought`. A looking state has an eight-second local timeout and a ready listing has a 30-second local lifetime. These timers are independent of CraftPlan's quote timers.

1. `Purchase:Click` requires a selected deal, a positive integer quantity and an open auction house. A new request clears competing pending states. A second click on a ready row must still refer to the same batch and requested quantity.
2. `Plan:Check(state, true)` evaluates the entire intended order, including the other ingredients. It requires the requested material to be a non-vendor input and the requested quantity to equal the current remaining requirement. It captures price references, payout and scan generation.
3. For a commodity, `StartCommoditiesPurchase` requests the exact amount. For an item listing, `Lookup` requests the auction list and checks for a usable single-item listing. If the commodity classification is uncertain, the code contains fallback paths between these mechanisms.
4. `Purchase:Ready` attaches the live offer and calls `Plan:Check` again before displaying the buyable state. A failed price or eligibility check sets the failed phase and records a reason. The selected panel can show live batch cost and profit while the quote is current.
5. `Purchase:Buy` requires the same ready state object and an open AH, then runs `Plan:Check` again. A new scan, changed source reference, different payout, changed count, changed floor or inadequate wallet can stop the purchase.
6. The client confirmation call runs during the user's click. A thrown error, explicit false return or nonempty error string prevents normal success booking. On an accepted call, `Plan:Record` records the amount and `Prices:Consume` removes the purchased quantity from the local ladder. The row becomes bought.

The scanner can replace a book table. `Plan:Check` compares the stored object reference to the current object, or a signature of merchant unit, bundle and stock. Equality of table references is not a deep hash of price contents. The guard also recomputes the economics, so review both mechanisms when testing changes made in place.

### Commodity quotes and reconstructed tiers

The client returns a total. Salvage Deals does not receive the allocation of this order among sellers. Let `Q` be the requested quantity, `S` the scanned cost of those units and `T` the live quotation. For those units,

```
factor = T / S
adjusted_unit_price_i = scanned_unit_price_i × factor
```

The fill routine applies the factor only to the quoted portion of each tier. Unquoted units retain their original price. For a full fill the scaled totals add back up to the exact quoted total, subject to floating-point tolerance. Future smaller quantities still need their own live quote. A price shock concentrated at the end of the original order can have a different marginal effect from proportional scaling.

`Plan:Record` stores the paid quantity and total, then appends tier boundaries and adjusted unit prices. The running tier records use cumulative `through` quantities. The fill routine replays those paid tiers before asking for more units. At the full paid quantity it uses the recorded total to avoid accumulating rounding drift.

This distinction matters when a second ingredient changes. Suppose two units of ingredient A cost 1,000c and 1,950c, ingredient B originally costs 1,000c per craft and each output pays 3,000c. Buying A first creates an average A cost of 1,475c. If B rises to 1,060c, the second craft now costs 3,010c. Averaging A would incorrectly portray both crafts as profitable. The preserved tiers let the second craft fail even while total profit remains positive.

`Prices:Consume` reduces the cheapest known quantities after a confirmed purchase, updates the minimum and units, and invalidates mean and median statistics. When all known levels are exhausted the record is removed. The operation is a local approximation to how remaining supply changed. The server can receive new listings or fills from other players at the same time.

### Single-item bids and ambiguous lots

`Purchase:Cheapest` inspects up to 200 search results, skips owner or account rows and uses `SingleItemAuction` to select an auction with exactly one unit and a readable positive buyout. The held listing includes its auction ID and price. Immediately before `PlaceBid` the buyer resolves the cheapest single again and requires the ID and price to match. An order asking for several units can therefore acquire one at a time. Subsequent units require another purchase action.

A multi-item lot with uncertain total cost is sent to the ordinary auction search for manual review. The add-on does not infer a safe bid from a unit-price field alone. Purchases made through the game's own controls are outside Salvage Deals' quote protection. A generic auction-completed event is insufficient to attribute a payment to the held row. The code clears an unverified ready state instead of manufacturing a receipt.

### Handoff to CraftPlan

For a commodity confirmation, `Purchase:Buy` checks for both `BeginReceipt` and `EndReceipt` on the optional CraftPlan API. If tracking starts, CraftPlan suppresses its usual post-hook while Salvage Deals makes the API call. Salvage Deals then passes success, item ID, quantity, exact total and the scanned amount. CraftPlan can book one exact payment and recognize a later duplicate notification. An explicit refusal releases suppression without recording the purchase.

This handoff is restricted to the commodity path. The single-auction bid branch records the acquisition locally. CraftPlan's History is separate from the local working order. The handoff omits the Salvage Deals recipe, plan count, chosen exit, sampled distribution and projected revenue. A correct leather payment in CraftPlan History can still be paired with an unrelated active selection or no priced return. Check that context before using History to validate a Salvage Deals decision.

There is no independent bank-statement reconciliation in this path. An accepted client call provides the success signal used for local booking. Late asynchronous failure, unrelated quote events and interruptions between the two add-ons deserve explicit failure tests.

## 10. Original Nightscape Pants replay

This scenario fixes recipe, yield distribution, unit prices, wallet and order book to isolate the decision logic. Section 11 uses a separate later saved observation.

### Recipe and yield

| Parameter | Fixed value |
|---|---:|
| Craft key | `craft:5685` |
| Finished item | Nightscape Pants, 8193 |
| Output per craft | 1 |
| Thick Leather, 4304 | 14 per craft |
| Silken Thread, 4291 | 4 per craft |
| Thread merchant rate | 405c each |
| Dream Dust / Greater Nether Essence / Large Radiant Shard | 2,194c / 16,999c / 12,000c |
| Cut, Salvager chance and starting wallet | 5%, 50%, 130g |

For the 46–50 green armor table, the dust splits are 37.5% for one and 37.5% for two. Essence splits are 10% for one and 10% for two. The remaining 5% yields one shard. Therefore,

```
dust    = 0.375 × 1 + 0.375 × 2 + 0.75 × 0.50 = 1.50
essence = 0.10 × 1 + 0.10 × 2 + 0.20 × 0.50   = 0.40
shard   = 0.05 × 1                            = 0.05

gross per pair = 1.50 × 2,194 + 0.40 × 16,999 + 0.05 × 12,000
               = 10,690.60c
net per pair   = 10,690.60 × 0.95 = 10,156.07c
```

The 131-craft order requires 1,834 leather and 524 thread. Its total expected DE output is 196.5 dust, 52.4 essence and 6.55 shards. Fractional units are expectations across possible outcomes.

### Auction replay

The first nine tiers of the original detailed snapshot suffice to reproduce the order.

| Unit c | Listed | Used | Cost c |
|---:|---:|---:|---:|
| 566 | 411 | 411 | 232,626 |
| 567 | 11 | 11 | 6,237 |
| 568 | 137 | 137 | 77,816 |
| 569 | 96 | 96 | 54,624 |
| 570 | 82 | 82 | 46,740 |
| 572 | 272 | 272 | 155,584 |
| 575 | 94 | 94 | 54,050 |
| 578 | 121 | 121 | 69,938 |
| 579 | 744 | 610 | 353,190 |
| **Total** | | **1,834** | **1,050,805** |

The scan average is 572.958015c per leather. The live receipt of 1,052,810c implies 574.051254c. Its quantity matched the request. The receipt was 2,005c above the scan. The older profession display's 2s leather price and the browse count of 37,289 cannot establish a 1,834-unit fill at 200c. The saved detailed book used here had 37,283 total units and began at 566c.

| Result | Scan | Recorded quote plus estimated thread |
|---|---:|---:|
| Leather | 1,050,805c | 1,052,810c |
| Thread | 212,220c | 212,220c |
| Full expense | 1,263,025c | 1,265,030c |
| Net DE proceeds | 1,330,445.17c | 1,330,445.17c |
| Expected profit | 67,420.17c | 65,415.17c |

The actual recorded commodity checkout plus the learned vendor valuation yields about **6g 54s 15c expected profit and 5.17% ROI**. This is a historical reconstruction. The old order was not placed by the newly guarded Salvage Deals code.

### The difference between a batch-average floor and the implemented rule

The saved player profile's local floor was 5%. At that setting, the maximum incremental input expense is

```
maximum next craft cost = 10,156.07 / 1.05 = 9,672.447619c
maximum leather spend   = 9,672.447619 − 4 × 405 = 8,052.447619c
maximum leather average = 8,052.447619 / 14 = 575.174830c
```

The first 78 crafts consume 1,092 leather and 312 thread. There are 1,103 leather through the 575c tier. The 79th craft needs 11 units at 575c and three at 578c.

```
cost of craft 79 = 11 × 575 + 3 × 578 + 4 × 405 = 9,679c
profit on 79     = 10,156.07 − 9,679 = 477.07c
ROI on 79        = 477.07 / 9,679 × 100 = 4.928918%
```

The 79th craft makes positive expected gold, but falls below the 5% requirement. The selected plan stops at **78 crafts**. Those cost 747,712c and project 44,461.46c profit, or 5.9463%. An average-only check would also have accepted the original 131-craft quoted order at 5.17%. The incremental rule is what changes the suggested quantity.

With a zero-percent ROI floor and the normal 100c absolute profit floor, the test's 130g wallet supports **134 crafts** at 1,292,203c cost and 68,710.38c projected profit. With a 10% ROI floor, even the first craft at `14 × 566 + 4 × 405 = 9,544c` fails. Its expected 612.07c profit is only about 6.41% of cost. The chosen limits matter as much as the source data.

### Isolating the 10% drop test

To test quote deterioration on 131 crafts, the regression lowers the ROI floor so the incremental gate does not stop the order first. At 405c thread, the reference profit of 67,420.17c allows a reduction of 6,742.017c. The largest whole-copper leather quote under this limit is 1,057,547c. The next copper is refused. The original 1,052,810c would pass this test and consume roughly 2.97% of the reference profit.

With 500c thread, the scan profit becomes 17,640.17c. The maximum leather quote falls to 1,052,569c. The historical quote is now excessive. The test raises the wallet to 140g and removes the 100c absolute profit floor for that branch. Otherwise a different check could stop the batch first.

## 11. Later saved Salvage Deals observation

This observation comes from a different local price snapshot. It is included to show why two panels can disagree even after the acquisition-cost correction. The replay uses the observation time for freshness and a hypothetical 130g wallet. It does not claim those prices are currently available.

The observed Salvage Deals settings were a 5% cut, 5% ROI floor, 100c minimum profit and an enabled 50% Salvager setting. CraftPlan supplied a learned 405c vendor unit for thread. The saved Salvage Deals thread browse result was 449c. The active merchant integration takes precedence over that browse minimum.

### Different input depth

The later leather book had 35,429 units reported in total. Its first 29 units were only 521c. At 14 leather per pair, the displayed first craft could cost `14 × 521 + 4 × 405 = 8,914c`. Repeating that single-craft cost 131 times would ignore the following tiers.

| Price c | Available | Used for 131 | Cumulative leather cost c |
|---:|---:|---:|---:|
| 521 | 29 | 29 | 15,109 |
| 537 | 598 | 598 | 336,235 |
| 538 | 152 | 152 | 418,011 |
| 539 | 120 | 120 | 482,691 |
| 540 | 115 | 115 | 544,791 |
| 542 | 20 | 20 | 555,631 |
| 545 | 301 | 301 | 719,676 |
| 546 | 218 | 218 | 838,704 |
| 549 | 82 | 82 | 883,722 |
| 573 | 54 | 54 | 914,664 |
| 574 | 83 | 83 | 962,306 |
| 575 | 66 | 62 | 997,956 |

The 1,834-unit average is 544.141767c. Add 212,220c for thread to obtain **1,210,176c** in projected cost, or 121g 01s 76c. That is the cost from the later ladder. It does not alter the earlier receipt.

### Different return evidence

The saved measurement for item 8193 had **two casts**, two Dream Dust, one Greater Nether Essence and no recorded shard. The measured average was therefore one dust and half an essence per pair. The corresponding saved output prices were 2,199c, 17,500c and 12,497c. With the measured branch active,

```
gross per item    = 1 × 2,199 + 0.5 × 17,500 = 10,949c
net per item      = 10,949 × 0.95 = 10,401.55c
131 net proceeds  = 1,362,603.05c
131 profit        = 1,362,603.05 − 1,210,176 = 152,427.05c
131 ROI           = 12.595445%
```

The same prices with the original bracket yields would give `(1.5 × 2,199 + 0.4 × 17,500 + 0.05 × 12,497) × 0.95 = 10,377.1825c` per pair. The difference in this observation is 24.3675c per pair, or 3,192.1425c on 131 pairs. It could be much larger for a different two-cast sample.

In an offline run with those later data and the 130g wallet assumption, the best affordable quantity was 140. To extend the table from 1,834 to 1,960 leather, take the four remaining at 575c, then seven at 580c and 115 of the 400 available at 584c. Add 560 thread at 405c. The total is 1,298,276c with projected profit of 157,941c. The next 14 leather at 584c plus four thread would bring the cost to 1,308,072c, exceeding the wallet. This result combines different input prices, different output prices and a different yield source. The original 78-craft result held those inputs at the earlier scenario's values. No historical payment should be rewritten to the later hypothetical cost.

## 12. Operational walkthrough for a reviewer

A reviewer can evaluate the logic without executing any real purchase. Use controlled fixtures first. If inspecting an existing game session, record displayed values before triggering a new scan. Scanning can replace the evidence being investigated.

| Control or command | What to inspect |
|---|---|
| `/sd` | Select the proper tab, profession, row kind, recipe and output. Capture one-unit cost, projected proceeds and source. |
| **Verify** | Request fresh input levels and applicable payout prices for that selection. Inspect `record.source`, `record.at`, `record.complete`, `record.summary`, `record.failed` and the usable levels. |
| **Use N** | Preview the recommended quantity, ingredient totals and expected profit. This selects a quantity without confirming an order. |
| `/sd batch 131` | Force the selected target for comparison. Review a smaller recommendation or refusal when the requested count is ineligible. |
| `/sd margin 5` | Set the local minimum to 5%. A higher CraftPlan floor still controls the effective decision. |
| `/sd risk 2` or `/sd risk inherit` | Tighten local profit retention or resume the inherited limit. |
| `/sd view salvage` and `/sd view vendor` | Test how the selected exit changes the return and eligibility. |
| `/sd scan full` | Run the full exact search path when a broader reconstruction is necessary. |
| `/sd why` with the relevant query | Check why a catalog candidate is missing from the current filtered view. |

The regular money formatter rounds to whole copper before showing a compact representation. `ns.MoneyExact` includes the copper component. Use raw values for threshold tests. A visually rounded margin of 5% can lie on either side of the actual 5% condition.

The detail table shows material counts for the selected plan and an average unit value in the row tooltip. The remaining request can be smaller than the displayed total requirement after a partial purchase. The DE breakdown is a per-disenchant breakdown. The summary's aggregate net proceeds include all outputs and the selected quantity.

## 13. Regression tests and independent checks

From the Salvage Deals directory with Python and Lupa installed, run

```powershell
python tests/run_tests.py
```

The runner loads the mock client, loads add-on files in TOC order and runs each suite in an isolated Lua runtime. The general suite produced **321 passing checks** during this review. The additional `tests/protection.lua` suite completed separately. Both also passed under Lua 5.1. The tests substitute local API functions. They make no live purchases.

### What the targeted suite exercises

- A 200c browse minimum with a 37,289-unit total cannot supply a verified 1,834-unit cost. The order stays blocked until a suitable price book exists.
- The Verify button requests the non-vendor input and the three DE output prices in the Nightscape fixture. An unsorted price reply is turned into a cheapest-first ladder.
- The original price ladder yields 78 crafts at 5% marginal ROI, with the exact cost and profit asserted. With the floor removed it yields 134 crafts at 130g. A selected count of 131 uses the correct ingredient totals.
- A quote one copper above the risk boundary is rejected. A permitted quote supplies the projected total expense and expected profit. Changing the CraftPlan ROI or profit-drop setting after pricing blocks confirmation when appropriate.
- A new scan generation invalidates the pending order. A successful quote consumes supply, preserves paid tiers, records one commodity handoff and does not request the same leather again after switching rows.
- A higher merchant price can turn the same commodity total into an unacceptable order. A fresh, profitable Buy row can recommend four items and stop before an expensive fifth. A zero-quantity deal remains blocked.
- Two ingredient price increases consume one cumulative allowance. A partial purchase cannot restart a total budget. Previously paid tiers remain relevant to the next ingredient's marginal profitability.
- An individual auction whose price has changed between clicks fails before a bid.

The bridge in this suite is a test substitute. The real CraftPlan receipt implementation is also exercised from `../CraftPlan/tests/nightscape.lua` with a simulated post-hook and success event. The two sides being tested separately is useful evidence, but it cannot reproduce every client event ordering.

### Review priorities and remaining questions

1. **Measurement confidence.** Test one or two unusually valuable drops and an observed distribution missing a low-probability material. Decide how much evidence the point estimate should require before it influences real purchases. The current behavior can switch immediately.
2. **Exit consistency.** Force selling a crafted output to be profitable while disenchanting is unprofitable. Confirm Salvage Deals stays on the selected tab and CraftPlan chooses its own eligible route. Check that the user can see which payout supports a recommendation.
3. **Alternatives and repeated requirements.** Give two interchangeable ingredients inverse price curves. Verify whether selecting a single winner at one craft misses a cheaper combination for a large order. Also test a chosen ID repeated in several slots.
4. **Summary and completeness semantics.** Try incomplete detailed replies, a missing completeness flag, a truncated 40-level book, stale passive data and a complete reply with no listings. Separate a catalog candidate from a purchasable batch in every assertion.
5. **Reference changes.** Change the count, switch tabs, use New x1, return to a paid row, begin a full scan, verify only the selection, and change prices through a passive search. Record when the reference profit is captured and when an old order becomes invalid.
6. **Receipt lifetime and ownership.** Use purchases made outside the current working order, change the active CraftPlan recipe, reload the UI and revisit the same row. Check that quantities already paid for cannot silently turn into duplicate shopping requests. Salvage Deals has no general inventory reconciliation in this planner.
7. **Live quote ambiguity.** Simulate two different changes in the underlying price tiers that produce the same aggregate quote. Verify the exact order total. Treat estimates for smaller quantities as model-dependent until the server prices the smaller request.
8. **Two add-ons and one AH.** Interleave requests from CraftPlan, Salvage Deals and the game's Buy tab. Verify which module owns a reply that contains only a unit and total, what happens to cleared pending state, and how each module handles explicit refusal and delayed failure.
9. **After-sale reality.** Compare predicted ROI with actual disenchant results, unsold output, auction receipts, actual merchant spending and wallet movement. Do not use an expected-value History row as independent proof that an output sold.

A useful issue report includes the two add-on versions, selected tab, row key, normalized recipe, settings in their native units, timestamped normalized levels, wallet, active paid tiers, reference profit, quoted total, guard result and expected arithmetic. Provide a minimal mock test for any reproducible defect. Avoid sharing account identifiers or unrelated saved data.
