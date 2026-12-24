# Crescent edges turn jagged again after switching to fill-by-area bands

## Failure mode

After the crescents switched to `BAND_MODE = "area"`, their edges looked stepped and jagged
again in game. It was most visible on the upper part of the crescent, even with the bar full.
The texture itself is smooth: its alpha channel has over 200 levels along the edges.

## Steps to reproduce

1. Generate the crescent with `BAND_MODE = "area"` in `Tools/gen_crescent.py` (before this fix).
2. In game, show the crescents (`/tui crescents preview`) at full health.
3. Zoom in on a screenshot of the upper half of the green crescent. The outer and inner edges
   are stepped instead of smoothly antialiased.

## Root cause

Each crescent is 32 horizontal bands. Each band is a clip frame (`SetClipsChildren`) holding a
StatusBar with the whole texture. Clipping works on whole pixel rows, but the band edges were at
fractional positions (`bandY * height` in UI units, at an arbitrary UI scale). When two
neighbouring bands rounded their shared edge differently, a row was drawn by both bands, or by
neither. On the soft edge pixels of the shape, a doubled row comes out darker and a missing row
leaves a notch. Together they break the antialiasing into steps.

In "arc" mode the bands were about 8 px tall, so this was rare once the band overlap was
removed (0003). In "area" mode the upper bands are only about 3 px tall, so a band edge crosses
the shape's edges every few rows and the steps return.

## Fix

`Crescents.lua`: `CrescentMixin:Layout()` places everything on whole physical pixels. The pixel
size in UI units is `768 / physical height / UIParent effective scale` (as in
`PixelUtil.GetPixelToUIUnitFactor`).

- The crescent's anchor offset is rounded to whole pixels.
- Every band's bottom and top edge is rounded to whole pixels. Neighbouring bands now share an
  exact pixel boundary, so each row is drawn once. A band that rounds to zero height is hidden.
- The fill mapping (`SetMax`) uses the rounded edges, so each band still fills exactly its own
  rows as the value crosses its share.

`Layout()` runs on creation, on `PLAYER_ENTERING_WORLD`, and on `UI_SCALE_CHANGED` and
`DISPLAY_SIZE_CHANGED`, since the pixel size depends on the UI scale and resolution. The unused
`BAND_OVERLAP` setting is removed.

## Outcome

The pixel alignment did not measurably change the edges. Screenshots before and after were
measured by tracing the subpixel position of the green edge on each row and taking the mean
absolute second difference (wobble from a smooth curve):

| Screenshot | Outer edge | Inner edge |
|---|---|---|
| Before the fix | 0.06 px | 0.08 px |
| After the fix | 0.06 px | 0.08 px |
| Earlier bevel version, judged clean | 0.18 px | 0.22 px |

So the root cause above was a hypothesis that did not hold for what the user saw. The edges
were already rendered smoothly. The jagged impression comes from the new flat, saturated shade:
a high-contrast edge shows the pixel staircase that any small antialiased curve has, while the
previous dark bevel had softened it. The pixel alignment stays in as a safeguard: it is correct
in principle, and it rules out that rounding as a cause. The look itself is addressed in the
texture (a softer, feathered edge).
