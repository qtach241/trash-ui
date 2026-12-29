# 0015 - Unit frames: health text blank after adding incoming heals

Found in testing the unit frame blocks (`TrashUI/UnitFrames.lua`) before they were committed.

## Failure mode

After the incoming-heal bars were added, the player and target blocks no longer showed their
"health | percent" text. Chat printed, once per unit:

    TrashUI: unitframes: player health failed: Interface/AddOns/TrashUI/UnitFrames.lua:442: attempt to call a nil value

The health bar fill itself still updated.

## Steps to reproduce

1. `/reload` with the unit frames enabled.
2. The player block shows its name but no health text, and the error above is printed.

## Root cause

`UpdateHealth` called the `Try` helper to update the incoming-heal bar. `Try` is a file
local defined further down the file, after `UpdateHealth`. In Lua a local is only in scope
after its declaration, so inside `UpdateHealth` the name resolved to the global `Try`, which
doesn't exist. The call raised an error before the health text was written. The outer `Try`
caught the error and printed it.

The Lua check didn't flag it: its output is filtered to hide `undefined-global` warnings,
because those are normally WoW API names.

## Fix

`Try` is now defined above all the update functions. The Lua check's `undefined-global` list
was compared with every local name in the addon, and no other local is used before its
declaration.
