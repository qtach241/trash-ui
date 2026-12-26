# 0012 - Aura icon borders overlap the swing bar and double up between icons

## Failure mode

The buff row sits directly on the swing bar, and their borders are meant to share one 1 px
line. Instead:

- Under the buff icons the black line was 2 px thick and took a row of the swing bar's fill,
  so the swing bar was 1 px thinner under the icons than beside them.
- The line between two neighbouring auras was 2 px wide (3 px before the spacing was counted
  in pixels) instead of one shared line.

## Steps to reproduce

1. Play at a UI scale where one UI unit is not one screen pixel (here 2560x1440, where one
   unit is 1.2 px).
2. Have two or more tracked buffs up.
3. Take a screenshot and zoom in on the buff row and the swing bar's top edge. Measure the
   black lines under and between the icons.

## Root cause

Two separate causes:

1. Units. The bars' borders are 1 physical pixel (`ns.AddPixelBorder`), and the rows are
   placed in physical pixels, but the aura and cast history icon borders were offset 1 UI
   unit (`SetPoint("TOPLEFT", -1, 1)`). At 1.2 px per unit the icon border reached past the
   shared line and rounded to 2 px. The spacing between icons was also 1 UI unit, which can
   round to a 2 px line.
2. Doubled spacing. Blizzard's flow layout moves its cursor by `elementSpacing` after every
   icon, including the last icon of a group, and then adds `groupSpacing` before the next
   group (`AnchorUtil.ApplyFlowLayout`, Blizzard_SharedXMLBase/AnchorUtil.lua, forever
   branch). Every tracked aura is its own group, and both were set to the configured
   spacing, so the gap between auras was twice the spacing.

## Fix

- `Core.lua` adds `ns.OutlinePixel(texture, frame)`, which lays a texture out exactly one
  physical pixel outside a frame. The aura icon borders (`AuraGroups.lua`) and the cast
  history icon borders (`CastHistory.lua`) use it and are redone on UI scale and display
  size changes.
- The spacing between icons (`spacing` in `Config/Auras.lua`, `SPACING` in
  `CastHistory.lua`) is now in physical pixels. The cast history places its icons in
  `Layout()`, so it follows scale changes. Blizzard's aura container keeps the spacing it
  was built with, so after a UI scale change the aura gaps are exact again only after a
  `/reload`.
- The aura groups use `elementSpacing = spacing` and `groupSpacing = 0`, so auras are
  exactly `spacing` apart, and so are two copies of one aura (Holy Strength on both
  weapons).

Verified on a screenshot at 2560x1440. The lines under the buffs, between the buffs and
between the debuff and buff rows are each 1 px, and the icons are exactly 48 px wide.
