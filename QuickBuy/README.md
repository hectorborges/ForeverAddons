# QuickBuy 1.5 for WoW Forever

Open the auction house and type `/qb` to toggle QuickBuy.

## Buy across matching names

1. Type `Diamond-Tip` or a narrower phrase such as `Diamond-Tip Bludgeon`.
2. Set **Max each** to `2g 50s` or leave it blank for no limit.
3. Click **Find all** once. Click or scroll on **Buy next** to submit one
   auction per input. The same button moves through the variants for you.

Find all uses a case-insensitive text match anywhere in the name. It can
include different base items, levels and suffixes. Use a specific phrase.
It skips commodities and pets. Use **Find** for one exact item, an ID,
an item link or a commodity.

The list shows the cheapest remaining price for each matching name.
`~` is a browse estimate. QuickBuy looks up individual auctions in order
of their browse minimum and checks upcoming matches while you buy. If a
price changes, the list can reorder. The displayed quantity at a checked
price counts single auctions at that price. Clicking a row sets the cap.

The cap includes its exact price. **Max reached** means the next known
price is higher. Raise or clear the cap to continue the list. If the
market moves or any names were unchecked, click **Find all** to rescan.
The submitted count tracks buy requests. Check your mail for actual wins.

## Buy one exact item

1. Enter an item name, link or ID. You can also drop an item onto the panel or choose **Use AH item** for your last auction search.
2. Leave **Max each** empty for no price limit, or enter a price such as `2g 50s` or `2.50`. A bare number is gold. Click **Find**.
3. Click or scroll over **Buy** for one equipment auction per input. Stop when you have enough. There is no target count or spending total.

You can change the max at any time. Click a displayed price to set it as your max or click **X** next to the price field to clear it. The **10s** and **5s** buttons under **Value minus** set **Max each** to the Salvage Deals disenchant value (after its AH cut, 5% by default) minus 10 silver or 5 silver. If Salvage Deals has no complete value for the item, the buttons leave the max alone and say why. A malformed price blocks buying. QuickBuy remembers the last item and optional price. The old order counter and spending balance are ignored.

## More Info side panel

Click **More Info** next to **Value minus** to open the side panel. Click it again, or close QuickBuy, to hide it. It follows the item QuickBuy would buy next (or the exact item searched for) and shows:

- your gold on hand and the current **Max each**;
- how many you can buy with your gold within the max, and what that max buy costs;
- the expected profit of buying as many as that gold and max allow;
- the current price, Salvage Deals disenchant value after its AH cut, profit per buy, profit margin and profit per hour;
- **Estimated Profits** at the bottom: a running total and **N bought** count for buys QuickBuy submitted in the current search.

The running total adds each submitted buy at the price actually paid, then values it with the current Salvage Deals disenchant value. Refreshing the same search keeps the total; searching different text starts a fresh one. It uses `~` when a bought item has a partial value, and shows `-` with a note if a bought item has no disenchant value. The count follows QuickBuy's submitted-buy convention: check mail for actual wins.

The value uses Salvage Deals' current material prices and cut setting. `~` marks a browse estimate or a partial disenchant value with missing material prices. The note at the bottom calls out stale listings, missing values and other reasons a line is blank. Gold per hour uses Salvage Deals' buy and disenchant time settings. The **Value minus** buttons and the Salvage Deals lines need Salvage Deals; the gold, price and buying counts still work without it.

## Shortcuts

- `/qb 7944` searches for Dazzling Mithril Rapier with no price limit.
- `/qb 7944 2g 50s` sets a 2 gold 50 silver maximum per item.
- `/qb Thick Leather` searches by name with no price limit.
- A key can be assigned under Key Bindings → AddOns → QuickBuy.

## Buying

With no max, repeated clicks can move into higher prices. Check the Buy button as you go. If the displayed auction disappears and the replacement is more expensive during an uncapped click, QuickBuy shows the new price and waits for another click. With a max set, the next eligible single can be submitted on the same click.

Commodities require a server quote and a separate confirmation. Click to quote one unit. Shift-click to quote all affordable units at the lowest listed price. Review the amount and click Buy to confirm. The mouse wheel only submits individual equipment buyouts.

QuickBuy checks current gold for each purchase, skips submitted auction IDs, own listings, bids and multi-unit equipment stacks, and uses the rows returned by the auction house. Results expire after 25 seconds. Choose Find to refresh a single item. In Find all, the next click or scroll on an expired match refreshes it without submitting a purchase. Server throttling and competing buyers can cause requests to fail.

QuickBuy's buying rules are independent of CraftPlan and Salvage Deals. Only the optional More Info panel and the Value minus buttons read Salvage Deals' disenchant value and time settings.
