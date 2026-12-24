# Incoming heal bar leaves a gap, and the health crescent freezes

## Failure mode

With the first anchored version of the incoming heal bar on the health crescent:

1. A strip of black background showed between the top of the green health fill and the
   start of the light green incoming heal bar.
2. After being healed to full, the health crescent and its label stayed at 88%.

## Steps to reproduce

1. Be below full health on the `_forever_` client with the crescents loaded.
2. Have someone cast a cast-time heal on you (e.g. Flash Heal).
3. During the cast, a gap appears between the health fill and the incoming bar. After the heal
   lands, the health crescent and its percentage stay at the old value.

## Root cause

1. **Gap.** The incoming bar was anchored to the fill texture of one fixed band in the middle
   of the crescent, using that band's value-to-height scale. `CrescentMixin:Layout()` rounds
   each band's edges to whole pixels and maps the value onto the rounded edges. With bands
   about 8 px tall, that rounding changes a band's scale by up to roughly 10%. So the middle
   band is exact only within its own strip. Read as a ruler elsewhere, its fill line was off
   by a few pixels, and the bar started above the real health line.
2. **Freeze.** `UpdateHealth` set the incoming heal bar first, then the health bands, then the
   label, all in one function with no error isolation. An error in the incoming heal step
   stopped the rest, so health and its label stopped updating. The exact error was not
   captured (Lua errors are not shown by default).

## Fix

`Crescents.lua`:

1. The incoming bar anchors to a **ruler**: an invisible vertical StatusBar over the whole
   crescent with the exact, unrounded linear scale (value 0 at the shape's bottom, max at its
   top), fed the same health value. Its fill top is the true fill line, within half a pixel of
   the visible band fill.
2. `UpdateHealth` runs three independent steps through `Try` (pcall): health and ruler, label,
   and incoming heals. A failure in one can't freeze the others. Each distinct error is printed
   once in chat, to find the underlying cause.
3. The health value (secret) is no longer passed through `a and b or c`, which would test a
   secret's truthiness in the percent fallback path.

### Follow-up: remaining 1 px gap

The ruler shrank the gap to about 1 px. The remaining offset came from the band edges still
being rounded to whole pixels while the ruler was not. Fix: `Layout()` now snaps only the
crescent's anchor to the physical pixel grid and leaves band edges unrounded, and the ruler
and incoming bar textures are unsnapped (`SetSnapToPixelGrid(false)`,
`SetTexelSnappingBias(0)`) like the bands. Confirmed in game: the gap is gone at rest.

### Follow-up: gap while the health fill animates

The health bands ease to a new value (`ExponentialEaseOut`), but the ruler was set
instantly, so the incoming bar jumped to the new health line before the visible fill got
there, briefly showing background between them. Fix: the ruler is set with the same
interpolation as the bands, so both move together.

Status: the gap at rest is confirmed fixed. The easing fix and the freeze are awaiting
in-game confirmation; `/tui crescents debug` prints event counts, the health values and any
errors to help diagnose the freeze if it recurs.
