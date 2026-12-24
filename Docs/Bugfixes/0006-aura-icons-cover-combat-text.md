# 0006 - Aura icons cover scrolling combat text

## Failure mode

Blizzard's scrolling combat text (proc names such as "Flurry", damage and heals)
is drawn behind the TrashUI aura icons, so text that scrolls across the aura rows
is hidden.

## Steps to reproduce

1. Enable scrolling combat text for self.
2. Gain a tracked buff (for example Flurry) so its icon shows in an aura row.
3. Watch the proc text scroll up through the aura rows: it disappears behind the icons.

## Root cause

The `CombatText` frame (Blizzard_CombatText/Shared/CombatText.xml) is parented to
UIParent with no explicit strata, so it is in MEDIUM, and its font strings are on
the BACKGROUND draw layer. The aura containers were also created on UIParent with
no strata, so both sit in MEDIUM and frame level decides the order. The aura
containers and their buttons, cooldowns and glows ended up with higher levels and
drew over the text.

## Fix

`AuraGroups.lua` `CreateRow` puts each aura container in the LOW strata. Child
buttons, cooldowns and glow holders inherit it, so the whole row now draws below
anything in MEDIUM, combat text included.
