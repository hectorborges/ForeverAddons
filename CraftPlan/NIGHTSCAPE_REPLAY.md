# Nightscape Pants purchase replay

The saved order was for 131 crafts of recipe 10548, using 1,834 Thick Leather and 524 Silken Thread. The expected result after the auction cut is **133g 04s 45c in proceeds**. Counting leather and the saved vendor rate for thread leaves **6g 54s 15c in expected profit**, or **5.17%** on the cost of the materials.

## Why the original estimates differed

The profession pane's 45s 52c matches 14 leather at 2s and four thread at 4s 38c. Those two prices match the minima in the separate Auctionator cache. The browse count of 37,289 covers all price levels. It gives no quantity guarantee at 2s. The saved data cannot establish the age of that 2s offer or how many units were ever available at that price.

CraftPlan saved 37,283 leather across 56 price levels about 147 seconds before the purchase. Its cheapest unit was 5s 66c. The planner walks the unit prices in ascending order and takes only the units needed at the last level for a commodity. For whole stacks it ranks by buyout per unit and requires enough cash for the full buyout. The auction house handles commodity matching. CraftPlan requests a quantity and confirms a quoted total.

## Cheapest-first replay

| Unit price | Listed | Taken | Subtotal in copper |
| ---: | ---: | ---: | ---: |
| 5s 66c | 411 | 411 | 232,626 |
| 5s 67c | 11 | 11 | 6,237 |
| 5s 68c | 137 | 137 | 77,816 |
| 5s 69c | 96 | 96 | 54,624 |
| 5s 70c | 82 | 82 | 46,740 |
| 5s 72c | 272 | 272 | 155,584 |
| 5s 75c | 94 | 94 | 54,050 |
| 5s 78c | 121 | 121 | 69,938 |
| 5s 79c | 744 | 610 | 353,190 |
| **Total** | | **1,834** | **1,050,805** |

- The planned average was 1,050,805 / 1,834 copper, about **5.72958015s** per leather.
- The single saved quote was 1,052,810 / 1,834 copper, about **5.74051254s** per leather. The quantity matched. The total was **20s 05c** above the scan, about 0.19%. No duplicate payment appeared in the ledger.
- A commodity quote supplies a total. The saved data cannot identify which individual listings changed or which sellers filled the order.
- Removing the 1,834 units leaves 35,449 units, with 134 at 5s 79c. Buying another 1,834 would cost 106g 40s 10c. The old Profit panel used this replacement cost even for the leather just bought. Adding 524 thread at 4s 05c reproduces the panel's 127g 62s 30c, or 97s 42c per craft when rounded.
- The old History entry counted only AH spend, yielding 27g 76s 35c before thread. Its separate material valuation of 132g 60s 10c reconciles to the replacement leather plus 524 thread at 5s. The last saved merchant price was 4s 05c. The original visit has no thread receipt, so the reconstruction uses the merchant rate and marks that cost as estimated.

## Disenchant calculation

The saved price for Dream Dust was 21s 94c, one copper above the earlier screenshot. The bracket model assumes a 50% chance of one additional dust or essence and no additional shard. There was no measured disenchant sample for this batch.

| Material | Expected units for 131 | Unit price |
| --- | ---: | ---: |
| Dream Dust | 196.50 | 21s 94c |
| Greater Nether Essence | 52.40 | 1g 69s 99c |
| Large Radiant Shard | 6.55 | 1g 20s |

| Batch amount | Value |
| --- | ---: |
| Gross disenchant value | 140g 04s 69c |
| Expected proceeds after 5% cut | 133g 04s 45c |
| Confirmed leather quote | 105g 28s 10c |
| Thread at 4s 05c | 21g 22s 20c |
| Total cost | 126g 50s 30c |
| Expected profit | **6g 54s 15c** |

Calculations retain fractions until display. Per craft, proceeds are about 101.56s and the cost is 96.57s. This projection assumes sales at the snapshot prices and excludes any separate cost of running the Salvager. Actual yields and sale prices can vary.

## Choosing how much to buy

The optimizer compares total profit at each quantity up to 999. It checks each additional craft against the ROI requirement and accounts for your gold, available units, paid materials, vendor bundles and spending ceilings. With empty bags, 130g, thread at 4s 05c and these saved prices, the best affordable batch was **134 crafts**. It required 1,876 leather and 536 thread, cost 129g 22s 03c and projected 6g 87s 10c in profit. The result changes with the book and the character's inventory.

- `/cp risk 10` allows up to 10% of scan profit to be lost on a higher quote. At 4s 05c per thread the scan projected 6g 74s 20c profit for 131. The leather quote could rise to 105g 75s 47c before crossing this limit. The recorded quote consumed about 2.97% of expected profit and would pass.
- Using 5s per thread and enough gold for 131, the scan profit drops to 1g 76s 40c. The same rule caps leather at 105g 25s 69c. The recorded quote would fail. This is a sensitivity test using the older implied rate.
- `/cp roi 10` requires 10% return on material cost after the cut, for both the batch and additional crafts that need a purchase. That rule would reject this order even with the cheaper thread. The default is 0% with a positive-profit requirement.
- Each new scan establishes a new baseline. When you change the quantity, the first complete plan for that quantity on the scan provides the reference. A quote gives a total only, so the marginal check scales the scanned price tiers proportionally. The full-order check uses the quoted total directly. A rejected order needs a new quote and confirmation. CraftPlan cannot stop purchases made through other buy buttons.

## Salvage Deals

With the same snapshot, 4s 05c thread, 130g and a 5% ROI floor, Salvage Deals
recommends 78 crafts. They cost 74g 77s 12c and project 4g 44s 61c profit.
Craft 79 adds 96s 79c to cost and earns about 4.93% ROI. An average over the
whole batch would have hidden that drop. The 134-craft example above uses a
0% floor. Recheck the selected row with **Verify** for current prices.

## Regression check

[The offline regression](tests/nightscape.lua) contains the anonymized price ladder and a simulation of the quote, confirmation, duplicate event, vendor purchase, History upgrade and reload. Run `python tests/run_tests.py` from the CraftPlan directory with Lupa installed. The test does not connect to the game or change the account's saved data.
