# Melee indicator shows green when out of melee range

## Failure mode

In combat, the melee range indicator showed green (in melee) even when the target was out of
range of the player's melee abilities. As a warrior, Bloodthirst, Hamstring and Sunder Armor
reported "out of range" while the indicator stayed green.

## Steps to reproduce

1. Log in on a warrior on the `_forever_` client (Interface 16001) with TrashUI 0.1.0.
2. Target a hostile mob and enter combat.
3. Back away until Hamstring / Sunder Armor show as out of range on the action bar, but stay
   within about 5 yards of the mob.
4. The indicator stays green instead of turning red.

## Root cause

`IsTargetInMelee` relied on `LibRangeCheck-3.0:GetRange("target")` and treated
`maxRange <= 5` as "in melee".

On Era/forever, LibRangeCheck has no 0-range (true melee) harm spell for warriors. Its warrior
harm list only has Taunt (30 yd), Intimidating Shout (8 yd), Charge (8–25 yd) and Throw
(5–30 yd). The closest hostile checker is therefore the 5 yd item check
(`IsItemInRange` on items such as Voodoo Charm), or 8 yd when no item data is cached. Those
checks measure a fixed distance. Real melee range in Classic depends on the combined combat reach
of the player and the target, so it doesn't line up with a 5 yd item check. The library's
answer was a distance bucket, not "can my melee abilities reach", so the indicator turned green
when the target was within the 5 yd bucket but outside actual melee reach.

## Fix

`TrashUI/MeleeIndicator.lua` now asks the game directly whether a melee ability would reach:

- A per-class list of melee abilities (`MELEE_SPELLS`). For warriors that's Heroic Strike,
  Hamstring, Sunder Armor, Bloodthirst and Mortal Strike.
- `C_Spell.IsSpellInRange(spellName, "target")` is checked for each, in order. The first non-nil
  result decides. The call takes spell names so the highest known rank is used. A nil result means
  the spell is unknown or the target is invalid, so the next spell is tried.
  (API: `Blizzard_APIDocumentationGenerated/SpellDocumentation.lua`, present on both `live` and
  `classic_era`.)
- Falls back to the old LibRangeCheck estimate only when no melee ability gives a result. That
  happens for casters with no melee abilities, and for friendly targets.
- The spell name list is rebuilt on `PLAYER_ENTERING_WORLD` and `SPELLS_CHANGED`.
- Added `/trashui melee debug` to print each check's result for the current target.
