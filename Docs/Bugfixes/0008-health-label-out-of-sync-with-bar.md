# 0008 - Health percentage moves opposite to the health crescent

## Failure mode

On the health crescent, the fill and its percentage label sometimes moved in opposite
directions for a moment: the bar still going down while the number went up, or the reverse.

## Steps to reproduce

1. Take damage and get healed in quick succession (e.g. a hit followed by a heal well
   inside half a second).
2. Watch the health crescent: the fill keeps sliding toward the first value while the
   label already shows the second.

## Root cause

The bar and the label were fed the same value at the same moment, but the bar used
`Enum.StatusBarInterpolation.ExponentialEaseOut` and eased toward each new value over a
short time, while the label jumped straight to it. When a second change arrived during the
ease, the bar was still moving toward the old target. The label can't follow the animation:
`StatusBar:GetInterpolatedValue` is secret (forever API documentation, SimpleStatusBarAPI), so
the animated value can't be turned into a percentage.

## Fix

The crescents were rebuilt (Blizzard's GenericArc_05 shape, target health on the left).
The health fill is now set with `Enum.StatusBarInterpolation.Immediate`, so the bar and the
label always change together. The threat crescent, which is polled every 0.2 s, still eases
between polls but jumps on a target change.

This also retires the player health crescent's open issue from 0005 (the freeze at 88-89%):
that crescent no longer exists.
