# FishingBar

A compact, movable fishing toolbar for **WoW Forever 1.60.1 / Interface 16001**.

FishingBar is built around one-click secure actions: it never casts, equips, applies a lure, or reels in for you. Each action is a separate click, so it stays within normal addon rules.

## Features

- **Movable toolbar** — drag the title bar (or any empty part of the frame). Position and scale are saved per account.
- **Minimize to a tiny button** — the `-` header button shrinks the toolbar to a 22x22 fishing icon. Click it to reopen the bar or drag it anywhere on your UI. The tiny button pulses red when a fish is hooked, even while the full bar is hidden.
- **Best fishing pole** — scans your equipped pole and every bag, ranks poles by their fishing bonus (then quality/item level), and shows the best one. Click the pole icon to equip it.
- **Best fishing lure** — finds the strongest lure in your bags. Click the lure icon to apply it to your equipped pole.
- **Gear flyouts** — the arrow beside the pole icon lists every pole; the arrow beside the lure icon lists every lure. Click any row to equip/apply that item. The **Best** button in a flyout returns to the automatic recommendation.
- **Cast / Reel button** — one secure button:
  - not fishing: casts Fishing;
  - bobber out: retrieves the bobber;
  - no pole equipped but one in your bags: equips the selected pole first.
- **Fishing animation** — the status strip shows a bobbing float, expanding ripples, a water line, and a pulsing cast button while the line is out.
- **Hooked animation** — when a bite is detected, the toolbar pulses orange/red, the fish icon jumps, and the status reads **HOOKED - REEL IN!**.
- **Lure timer** — while a temporary weapon enchant is active, the lure slot counts down.
- **Lock / show / hide / scale** — slash commands for all of it.

## Installation

1. Copy the `FishingBar` folder into:

   `World of Warcraft/_forever_/Interface/AddOns/FishingBar`

2. Make sure the folder contains `FishingBar.toc` and `FishingBar.lua`.
3. Restart WoW or type `/reload`.
4. Use `/fishbar` if the toolbar is not visible.

## Usage

- **Drag** the title bar to move the toolbar.
- Click **`-`** in the header to minimize to the tiny draggable fishing button; click that tiny button to reopen the full toolbar.
- Click the **pole icon** to equip the selected pole.
- Click the **lure icon** to apply the selected lure.
- Click **CAST** to cast; the same button becomes **REEL** while the bobber is out.
- Click the arrows to open a gear list. Click **Best** in the list to return to the automatic recommendation.
- If no pole is equipped, the cast button reads **EQUIP** and equips your selected pole on the first click.

## Slash commands

| Command | Description |
| --- | --- |
| `/fishbar` or `/fbar` | Show / hide the toolbar |
| `/fishbar show` | Show the toolbar |
| `/fishbar hide` | Hide the toolbar (and tiny button) |
| `/fishbar minimize` or `/fishbar mini` | Minimize to the tiny draggable button |
| `/fishbar expand` or `/fishbar restore` | Reopen the full toolbar |
| `/fishbar lock` | Lock position |
| `/fishbar unlock` | Unlock position |
| `/fishbar reset` | Center the toolbar and reset scale |
| `/fishbar scale 1.0` | Set scale (0.65 - 1.60) |
| `/fishbar scan` | Rescan bags and equipped gear |
| `/fishbar debug` | Toggle debug messages |
| `/fishbar testhook` | Preview the hooked animation |

## How "best" is chosen

FishingBar reads the fishing bonus from each item's tooltip:

- **Poles:** highest fishing bonus first; ties go to higher quality, then higher item level.
- **Lures:** highest fishing bonus first; ties go to the larger stack.
- **Scope:** equipped main-hand/off-hand plus bags (including a reagent bag if present). Bank contents are intentionally not included because they cannot be equipped or used from the bank.
- **Manual choice:** picking a pole/lure from a flyout keeps that choice until it disappears or you press **Best**.

Classic/TBC/Wrath lure IDs are also recognized even before the client caches their tooltip, so the list is populated immediately after login.

## Hook detection note

The WoW client does not expose a direct "fish hooked" event to addons. FishingBar uses the signals that are available:

1. a downward movement of the fishing bobber (world or screen position), and
2. the known **Fishing Hooked** sound cue when the client fires it.

When one of these is observed, the toolbar switches to its hooked animation. This is a visual prompt only; it does not reel in, loot, or click anything. If a particular client build does not expose either signal, the fishing animation still works and the same button can always be clicked manually to reel in. The client's own splash sound remains the reliable cue.

## Compatibility

- WoW Forever **1.60.1**, Interface **16001**.
- No external libraries.
- Uses modern `C_Item`, `C_Container`, `C_Spell`, and `C_PlayerInteractionManager` APIs with classic fallbacks where practical.

## Files

- `FishingBar.toc` — addon manifest
- `FishingBar.lua` — UI, gear scanning, secure actions, animations, and events
- `README.md` — this file
