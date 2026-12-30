# 0017 - Unit frames: players on the target-of-target block not in class colour

Found in testing the unit frames (`TrashUI/UnitFrames.lua`) after they were committed.

## Failure mode

A player shown on the target-of-target block was coloured as an NPC, by reaction, instead of
in their class colour. With a mob targeting you, the block showed your name in friendly green
while your own block showed the warrior's class colour.

## Steps to reproduce

1. Target a hostile mob that is attacking you, so you are its target.
2. Before the fix, the target-of-target block shows you in friendly green, not in your class
   colour.
3. `/tui unitframes debug` prints the target of target's values: "is player true, class
   <secret>, reaction 5, is you <secret>".

## Root cause

`UnitClass` is secret whenever unit identity is restricted (`SecretWhenUnitIdentityRestricted`
in the forever branch's `UnitDocumentation.lua`), and it was secret for the target of target.
The colour code made the class plain first (`Plain`), so a secret class became nil and the
block fell back to the reaction colours. `UnitIsUnit("targettarget", "player")` was secret too,
so the block couldn't tell it was you either. `UnitIsPlayer` stayed plain.

The target's class was also secret in the same test (for a mob, which takes the reaction
colours anyway), so an enemy player on the target block could fall back to red in the same way.

## Fix

`C_ClassColor.GetClassColor` accepts a secret class from addon code (`SecretArguments =
"AllowedWhenTainted"`, `ClassColorDocumentation.lua`, forever branch). For a player, the class
now goes to it without being compared, and the colour goes straight to
`SetStatusBarColor`. That covers every block, not just the target of target. If any step fails
(no class, or a colour the bar won't take), the block keeps the reaction colours as before.

The debug command also prints the target of target's values now.

Verified in game: with a mob attacking you, the target-of-target block shows you in your class
colour.
