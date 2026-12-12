# EZBuy

Drag a vendor's item into the slot, type how many you want, then **scroll to
buy**. A small panel next to the merchant window:

```
+----------------+
| [item] Max Buy:|
|        [ 25 ]  |
|  Scroll to buy |
+----------------+
|   Bought All!  |
|   [Buy More]   |
+----------------+
```

* **Drop an item** from the vendor's list onto the slot. Dropping an item out of
  your bags works too.
* **Max Buy** is the ceiling: how many of that item you want in total.
* **Scroll** on the panel to buy towards the ceiling. One scroll buys the whole
  remainder, in the vendor's own stack multiples (the client caps how much one
  purchase can take, so it is split into a few calls when needed). With the
  ceiling at **0**, one scroll buys a single purchase unit.
* When the ceiling is reached the panel says **Bought All!** and stops buying;
  **Buy More** resets it for another batch.
* Clicking the slot empties it. The panel remembers both the ceiling and the
  item between visits and reloads.

## Commands

| Command | What it does |
| --- | --- |
| `/ezbuy` | report the ceiling, the item in the slot and the gesture |
| `/ezbuy 25` | set the ceiling from chat (`0` = one unit per scroll) |

## Install

```
World of Warcraft\_forever_\Interface\AddOns\EZBuy\
    EZBuy.toc
    EZBuy.lua
    README.md
    tests\            (development only, the game ignores it)
```

`/reload`, open any merchant, drag an item in and scroll. Interface `16001`.

## Ported to Forever

The addon was written against a 20.x client. Three things had to change and the
behaviour otherwise is the original's:

* **The icon.** `GetItemIcon` no longer exists on this client; the icon comes
  from `C_Item.GetItemIconByID`, falling back to `GetItemInfo`'s texture.
* **The saved variable.** `local EZBuyDB = { ... }` shadowed the real
  `EZBuyDB`, so "Max Buy" was lost on every reload. The addon now reads and
  writes the actual SavedVariables table, and remembers the slotted item too.
* **Merchant data.** Item data is read the way this client answers it (the
  classic `GetMerchantItemInfo`, then `C_MerchantFrame.GetItemInfo`), the
  merchant slot is found by its item link (or `GetMerchantItemID`), and
  `GetMerchantItemMaxStack` is optional — when the client cannot say how much
  one purchase may take, the addon uses a safe chunk size.

## Development

```
cd Interface\AddOns\EZBuy
python tests\run_tests.py
```

27 assertions against a mock client cover the panel appearing with the
merchant, dropping a vendor item (and clearing the cursor), clicking the slot to
empty it, one-unit scrolling with no ceiling, a ceiling bought in stack
multiples with the client's cap, Bought All! and Buy More, refusing an item the
vendor does not sell, refusing to buy with no merchant open, the ceiling and
item surviving a reload, and the slash command. Needs `lupa`.
