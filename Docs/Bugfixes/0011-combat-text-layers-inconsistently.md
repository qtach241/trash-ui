# 0011 - Scrolling combat text layers inconsistently across the HUD

## Failure mode

Scrolling combat text passes over the TrashUI aura icons and cast history, but under the
icons of Blizzard's cooldown manager right next to them. The same text goes in front of one
set of icons and behind the other, which looks wrong.

## Steps to reproduce

1. Enable scrolling combat text for self and show some cooldown manager icons near the
   TrashUI aura rows.
2. Gain a tracked buff, or take damage, so text scrolls across both.
3. The text is drawn over the TrashUI icons and under the cooldown manager's.

## Root cause

Fix 0006 put the aura rows (and later the cast history) in the LOW strata so the combat text
would show in front of them. The cooldown manager does the opposite. Its viewers
(Blizzard_CooldownViewer/CooldownViewer.xml, forever branch) are UIParent children with no
explicit strata, so they are in MEDIUM, and their icons are set to frame level 512. The
`CombatText` frame (Blizzard_CombatText/Shared/CombatText.xml) is also a MEDIUM child of
UIParent, at a default frame level, so the cooldown manager's icons draw over it. The rest of
TrashUI (bars, crescents, range indicator, Slam icon) was in MEDIUM at default levels, where
its order against the text was left to chance.

## Fix

The HUD now follows the cooldown manager instead of 0006. `Core.lua` defines one layer,
`ns.FRAME_STRATA` (MEDIUM) and `ns.FRAME_LEVEL` (500), and `ns.SetLayer(frame)`. Every
top-level TrashUI frame calls it right after it is created, before its children are made:
the aura containers, rage bar, swing bar, cast history row and staging slot, crescents, melee
range indicator and Slam icon. Child frames sit above their parent's level, so glows,
borders and swipes keep their order. The whole HUD now draws in front of the combat text,
like the cooldown manager.

`CombatText` is marked toplevel, so the game may raise its frame level. If the text ever
shows in front of the HUD again, check it with
`/run print(CombatText:GetFrameStrata(), CombatText:GetFrameLevel())` and raise
`ns.FRAME_LEVEL` above it.
