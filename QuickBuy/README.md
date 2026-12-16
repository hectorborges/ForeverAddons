# QuickBuy 1.2 for WoW Forever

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

You can change the max at any time. Click a displayed price to set it as your max or click **X** next to the price field to clear it. A malformed price blocks buying. QuickBuy remembers the last item and optional price. The old order counter and spending balance are ignored.

## Shortcuts

- `/qb 7944` searches for Dazzling Mithril Rapier with no price limit.
- `/qb 7944 2g 50s` sets a 2 gold 50 silver maximum per item.
- `/qb Thick Leather` searches by name with no price limit.
- A key can be assigned under Key Bindings → AddOns → QuickBuy.

## Buying

With no max, repeated clicks can move into higher prices. Check the Buy button as you go. If the displayed auction disappears and the replacement is more expensive during an uncapped click, QuickBuy shows the new price and waits for another click. With a max set, the next eligible single can be submitted on the same click.

Commodities require a server quote and a separate confirmation. Click to quote one unit. Shift-click to quote all affordable units at the lowest listed price. Review the amount and click Buy to confirm. The mouse wheel only submits individual equipment buyouts.

QuickBuy checks current gold for each purchase, skips submitted auction IDs, own listings, bids and multi-unit equipment stacks, and uses the rows returned by the auction house. Results expire after 25 seconds. Choose Find to refresh a single item. In Find all, the next click or scroll on an expired match refreshes it without submitting a purchase. Server throttling and competing buyers can cause requests to fail.

QuickBuy runs independently of CraftPlan and Salvage Deals. It does not apply their profit rules.
