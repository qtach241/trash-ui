# 0009 - A full crescent cuts off the arc's top tip

## Failure mode

At 100% (e.g. a target at full health), the crescent's fill ended in a flat horizontal edge
a little below the top of the arc, with a strip of the dark background showing above it.
The bottom tip faded out smoothly as intended. Most visible on bright ground.

## Steps to reproduce

1. Target a unit at full health while standing on bright terrain.
2. Look at the top end of the left crescent: the fill stops at a straight line instead of
   fading out with the arc's tip.

## Root cause

`Tools/build_crescent.py` measured the fill range (`shape.bottom` .. `shape.top`) from rows
whose strongest pixel reached alpha 40 (about 16% opacity after the boost), and
`Crescents.lua` maps 100% to `shape.top`. The arc's tip keeps fading out for several pixels
above that row. A vertical StatusBar draws nothing above its fill line, so those pixels were
never drawn, even at 100%. At the bottom the same pixels are always drawn, since everything
below the fill line is shown, which is why only the top looked wrong.

## Fix

The threshold (`VISIBLE_ALPHA`) is now 8 (about 3% opacity), so the fill range reaches into
the faint end of both tips: the cut at 100% falls where the arc is effectively invisible. The
range grew by about 3.5% of the texture height at each end. A threshold of 1 was tried and
rejected: it takes in a near-invisible glow halo, which would make low values look empty.
The label, positioned relative to the fill range, moved up and inward by a few pixels.
