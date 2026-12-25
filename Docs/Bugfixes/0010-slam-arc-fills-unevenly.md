# 0010 - The Slam arc fills unevenly

## Failure mode

The Slam cooldown arc is meant to fill from its center node out toward both tips at the same
rate. Instead the right side appeared to fill first and the left side only later. Pieces of
the arc's outer end showed up next to the center node, and the fill only matched the dark
background arc once it was full.

## Steps to reproduce

1. Log in on a warrior who knows Slam.
2. Run `/tui slam preview` (a 10 second fill, then 2 seconds ready, on a loop).
3. Watch the arc fill.

## Root cause

On this client a StatusBar always crops its fill texture from the texture's left edge,
whatever direction it fills in. With a plain left-to-right fill that is correct. With
`SetReverseFill(true)` or `SetFillStyle(Enum.StatusBarFillStyle.Center)`, the filled area is
in the right place (growing from the right, or outward from the center), but the texture drawn
in it is still the leftmost part. That is invisible on a solid colour bar and wrong for a
shaped texture like the arc. The forever API documentation doesn't mention this. It is
inferred from screen recordings, examined frame by frame (every third of a second).

Three versions were tried:

1. Two half bars, normal fill on the right and reverse fill on the left, animated with
   `SetTimerDuration`.
2. One bar with the Center fill style, animated with `SetTimerDuration`. The area grew
   symmetrically from the center, but at 30% it showed the arc's left tip next to the center
   node.
3. Two half bars again, driven by `SetValue` every frame. This version was based on a wrong
   diagnosis: that the timer animation was at fault. The recording showed the right half
   (normal fill) now correct, and the left half (reverse fill) showing the arc's outer tip by
   the center node. That ruled out the timer and pointed at the fill direction.

## Fix

The arc was removed and replaced with a simple Slam icon (`SlamIcon.lua`) that is visible
only while Slam is off cooldown. It needs no partial fill, so none of the above applies. The
icon's visibility is set through its alpha: `Frame:SetAlphaFromBoolean` takes the
cooldown's possibly secret "expired" flag directly.

A fourth arc version was tried before the removal; it is described below for reference. In
game it did not fill at all. That was not investigated further, because the arc was dropped.

The fourth version used no StatusBars. Each half is a background texture plus a fill texture
pinned to the center line. `SlamArc.lua` sets the fill's width and `SetTexCoord` crop itself
every frame: the right half shows texture coordinates 0..p, and the left half shows 1-p..1,
growing leftward from the center.

Cropping by hand needs a progress value the addon can read, and the cooldown may be secret in
combat. Progress comes from the Slam cooldown duration object when its values are readable
(`HasSecretValues()` is never secret). Otherwise it comes from the player's own Slam casts
(`UNIT_SPELLCAST_SUCCEEDED`) plus the known 10 second cooldown. `/tui slam debug` reports
which source is in use.
