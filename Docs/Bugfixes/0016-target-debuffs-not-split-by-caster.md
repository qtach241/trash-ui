# 0016 - Unit frames: target debuffs not split by caster

Found in testing the target block's aura rows (`TrashUI/UnitFrames.lua`) after the unit frames
were committed.

## Failure mode

The target's debuffs were meant to show in two groups: yours first at a larger size (26), then
other players' at 20. In game every debuff showed at the same size.

A first fix moved your debuffs to the `HARMFUL|PLAYER` filter. Your debuffs then showed large,
but other players' debuffs disappeared from the target frame.

## Steps to reproduce

1. Group with another player who debuffs mobs (for example, a warlock with Curse of Agony).
2. Apply your own debuff (Sunder Armor or Rend) to the same target.
3. Before the fix, both debuffs show at the same size. With the first fix attempt, only yours
   shows.

## Root cause

The two groups were split by the aura container's `isFromPlayerOrPlayerPet` candidate filter
(`AuraContainerUtil.DoesAuraPassCandidateFilters`, Blizzard_AuraContainer, forever branch).
Groups aren't exclusive: each group checks every aura on its own. Every debuff landed in
exactly one group, and nothing showed twice, so the flag in the aura data must have had the
same value for your debuffs and for others'. With `= false` on the "others" group, that group
matched nothing once your debuffs moved to `HARMFUL|PLAYER`.

Aura data can't be read by addons in combat on this client, and the debuffs couldn't be read
out of combat either, so the flag's actual value couldn't be inspected. The game has no
"not mine" counterpart to the `PLAYER` filter, so no other filter can pick out only other
players' debuffs.

## Fix

The target's debuffs are one group (`HARMFUL`, no candidate filter), all at the same size as
the buffs (20). Every debuff is shown once. Your debuffs are no longer larger. The
`largeSize` setting is removed.
