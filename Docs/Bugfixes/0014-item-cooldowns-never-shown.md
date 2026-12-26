# 0014 - Cooldown rows: item cooldowns never shown

Found in testing the cooldown rows (`TrashUI/CooldownRows.lua`) after they were committed.

## Failure mode

Using Blackhand's Breadth (an on-use trinket on _forever_) never started a cooldown sweep or
timer on its icon in the extended row, and the icon was never desaturated. The Mighty Rage
Potion's cooldown didn't show either. Spell cooldowns were unaffected.

## Steps to reproduce

1. Equip Blackhand's Breadth, which the extended row lists.
2. Use it: the icon stays as if it were ready, with no sweep or countdown.
3. `/tui cooldowns debug` reports the item as "on cooldown false".

## Root cause

Every API call in `CooldownRows.lua` goes through a `Call` helper that wraps it in `pcall`.
The helper returned only the first two results (`local ok, a, b = pcall(...)`, then
`return a, b`). `GetInventoryItemCooldown` returns start, duration, enable and isOnGCD, and
`C_Item.GetItemCooldown` returns start, duration and enableCooldownTimer, so `enable` was
always nil. `SetItemCooldown` treated that as a disabled cooldown and cleared the sweep every
time.

A first attempt drove the item from its use spell's cooldown (`C_Item.GetItemSpell`, spell
1318944), as the cooldown manager tries first. The debug output showed that spell's
cooldown as inactive while the trinket was cooling down, so that attempt was dropped.

## Fix

`Call` now returns all of the function's results. Every other caller only assigns or
compares the results, so nothing else changes.

Also in this change:

- A trinket swapped out into the bags stays in the row with its cooldown running, so you
  can see when to swap it back in. Its carried count is no longer shown: only items that
  aren't equipment, such as potions, show a count.
- `/tui cooldowns debug` prints what the item cooldown API returns for each item (or that
  the values are secret), and any error from setting the sweep.
