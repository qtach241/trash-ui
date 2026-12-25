# 0007 - Second Holy Strength proc not shown when dual wielding

## Failure mode

With Crusader on both weapons, each weapon can proc Holy Strength (spell 20007), giving two
separate buffs at once. The aura row only ever shows one Holy Strength icon.

## Steps to reproduce

1. Dual wield two weapons enchanted with Crusader.
2. Fight until both weapons proc: the default buff frame shows two Holy Strength buffs.
3. The TrashUI aura row shows a single Holy Strength icon.

## Root cause

Each configured aura is its own AuraContainer aura group, created with `maxFrameCount = 1`.
Blizzard's container shows `math.min(auras:Size(), maxFrameCount)` frames per group
(Blizzard_AuraContainer/Blizzard_AuraContainerGroups.lua), so the second matching aura is
found but never drawn.

## Fix

New per-aura config field `maxCount` (default 1), passed as the group's `maxFrameCount`
in `AuraGroups.lua`. Holy Strength in `Config/Auras.lua` sets `maxCount = 2`, so both procs
show side by side, each with its own duration and sweep.
