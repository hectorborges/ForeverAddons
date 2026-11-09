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
