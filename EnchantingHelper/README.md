# EnchantingHelper

A small WoW Forever addon that automatically accepts the **"Do you want to replace ... with ...?"** confirmation shown when a new enchant is applied over an existing enchant.

It only handles the three enchant-replacement events:

- `REPLACE_ENCHANT` — normal item enchant replacement
- `TRADE_REPLACE_ENCHANT` — replacement while trading
- `REPLACE_TRADESKILL_ENCHANT` — replacement through the profession/tradeskill UI

No other static popup is clicked or hidden.

## Installation

Copy the `EnchantingHelper` folder into:

`World of Warcraft/_forever_/Interface/AddOns/EnchantingHelper`

Then restart or `/reload`.

## Commands

```text
/enchantinghelper            toggle all auto-accept
/enchantinghelper on|off
/enchantinghelper status
/enchantinghelper replace on|off
/enchantinghelper trade on|off
/enchantinghelper tradeskill on|off
/enchantinghelper notify on|off
/enchantinghelper help
```

Short alias: `/enh`

All replacement types are enabled by default. `notify` is off by default; turn it on if you want a chat line whenever a replacement is accepted.

## How it works

The addon listens for the game's replacement events and calls the same confirmation API that the dialog's **Yes** button calls:

- `C_Item.ReplaceEnchant()`
- `C_Item.ReplaceTradeEnchant()`
- `C_Item.ReplaceTradeskillEnchant()`

It deliberately does **not** synthesize a click on the protected confirmation dialog. Clicking the dialog from addon code can taint the action and produce **"Interface action failed because of an AddOn"**. If the default UI still shows the dialog, it is closed after the event is handled.

If a client build does not expose one of the replacement events, that replacement remains manual; the addon never clicks unrelated popups.

## Note

This is intentionally automatic. Disable it with `/enh off` if you want to review each replacement manually.

## Profit and sale demand

At the auctioneer, use `/dv ah` for Disenchant Deals or `/enh flips` for conversions. Margin divides profit after the seller cut by gross sale proceeds. Disenchant Deals uses the Alliance 5% cut. Quick Flips uses its selected 5% Alliance or 15% Blackwater setting.

Disenchant Deals values each item twice: **DE value** sells the drops as they come, and **Converted** sells them after using the essences to convert them (three lesser essences become one greater, or one greater becomes three lesser). Profit uses whichever is higher, and the converted number is green when converting pays more. Item tooltips show both values as well.

Quick Flips prices every conversion in the selected category from the live auction house: **Batch cost** is the cheapest way to buy the inputs for the chosen batch, **List total** is what the outputs sell for at the lowest listing, **Margin** is after-cut profit over that total, and **Best** (profit × margin) is the default sort. Click a column to sort by it, and change Batch or Cut at the top.

Demand compares the stronger-evidence purchases inferred over 24 hours with average listed units for US Normal. High means at least 0.5 purchased per unit of average supply, Medium at least 0.1, otherwise Low. For a disenchant, the score averages the material scores by drop chance. The estimate describes market turnover; your asking price, listing size and competing sellers affect your own sale.

The sample comes from https://auctionhouse.tk.gg/data/ and needs at least 18 hours of flow coverage. Missing data and samples over 48 hours old show Unknown. To update, run `python refresh_demand.py` from the EnchantingHelper directory (Python with requests), then `/reload`. Reloading alone refreshes the UI only.
