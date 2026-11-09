# BuffHelper

A small, movable bar with one secure button per buff. It can minimize to a tiny draggable buff icon. Clicking a buff button casts that buff on the **next eligible target**, in this order:

1. **You**
2. **Party / raid members**
3. Your friendly **player target**
4. **Nearby friendly players** visible through nameplates

A target is skipped when:

- it is dead, disconnected, or not friendly;
- it is out of range;
- it already has the buff with **75% or more** of its duration left.

A target with no buff, or with **less than 75%** remaining, is refreshed.

## Important: one cast per click

WoW only allows one spell cast per click/key press. BuffHelper therefore advances **one target per click**; it does not cast the whole group automatically. Click the button repeatedly to work through the list.

## Installation

Copy the `BuffHelper` folder into:

`World of Warcraft/_forever_/Interface/AddOns/BuffHelper`

Then restart or `/reload`.

## Minimize

Click the **`-`** button in the header to shrink BuffHelper into a tiny 22x22 buff icon. The icon can be dragged anywhere, and clicking it reopens the bar. Its position is saved separately.

Minimizing or reopening is blocked during combat because the bar contains secure buttons; the game does not allow those frames to be hidden or shown from addon code in combat.

## Commands

```text
/bh                     show / hide
/bh show | hide
/bh minimize | expand
/bh lock | unlock
/bh add <spell name>    add a buff button (shift-click a spell into chat)
/bh remove <spell name>
/bh list
/bh reset               restore your class defaults and position
/bh scale 0.65-1.60
/bh debug               print current candidates and next target
/bh help
```

Short alias: `/buffhelper`

The first run creates class-appropriate default buttons. A default button is hidden if you do not know that spell. Use `/bh add` for anything missing; `/bh reset` restores the class defaults.

## Self-only buffs

Some buffs are cast on yourself even though they help the group: Thorns, Aspect of the Pack/Wild, Battle Shout, Commanding Shout, and the various armor/shield buffs. BuffHelper only selects you for those spells; selecting a party member would make the secure cast fail.

## Combat

The buttons use secure action attributes. The game does not let addons retarget those attributes during combat, so the target shown by a button is locked until combat ends. The buttons still cast on the target selected before combat.

## Nearby players

Nearby friendly players are found through visible nameplates. If friendly nameplates are disabled in the client, BuffHelper can only see your group and current friendly target. Enable friendly nameplates if you want it to include nearby non-group players.

## Why a target is skipped

`/bh debug` lists the candidates BuffHelper currently sees and the next unit selected for each buff. This is the quickest way to tell whether a group member is out of range, already buffed, or not visible as a nameplate.
