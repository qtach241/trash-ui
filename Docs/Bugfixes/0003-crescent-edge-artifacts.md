# Crescent bars look jagged and speckled along their edges

## Failure mode

In game, the health and threat crescents did not look smooth. Two effects showed:

- Choppy, stepped edges. These were worse than in the offline previews, where the crescents
  looked clean.
- Darker specks along the outer edge of the filled part, like dirt. They were most visible as the
  bar filled.

## Steps to reproduce

1. Load TrashUI on the `_forever_` client with the first crescent version (commit 74b2494).
2. Show the crescents with `/tui crescents preview`, or enter combat.
3. Look closely at the outer edge of the green health crescent. The outline is stepped and has
   darker specks at regular intervals.

## Root cause

Three things stacked. The third caused the specks.

1. **Pixel snapping.** A crescent is a background texture plus 32 band textures. With the
   default pixel snapping, the game nudged each of them to whole pixels separately, so the bands
   did not line up exactly.
2. **In-game downscaling.** The texture was 256x512, but on screen the crescent is about 132x264
   physical pixels (`/tui crescents preview` prints this). The game's quick filter broke up the
   fine details: the hairline ridge and the thin point.
3. **Band overlap.** `BAND_OVERLAP = 1` extended each band's clip rect 1 px into the band above,
   to hide possible seams. The crescent's outline is antialiased: its edge pixels are
   semi-transparent. On each overlapping row those pixels were drawn twice, so they came out
   darker and more opaque than their neighbours. With 32 bands over about 264 px, that left a
   speck roughly every 8 px along the edge. It showed as the bar filled because each band's own
   fill line moves through its rows.

## Fix

- `Crescents.lua`: every crescent texture (background and each band's bar texture) gets
  `SetSnapToPixelGrid(false)` and `SetTexelSnappingBias(0)`.
- `Tools/gen_crescent.py`: the shape is still designed at 256x512. It is now saved at 128x256,
  close to the on-screen size, after downscaling with a Lanczos filter. The ridge line's design
  width is doubled, so it stays at least one screen pixel wide. (The ridge line and bevel were
  later dropped for a single flat shade.) `/tui crescents preview` prints
  the on-screen size, to regenerate at the right resolution if the crescent size or UI scale
  changes.
- `Crescents.lua`: `BAND_OVERLAP = 0`. Adjacent band clip rects share their boundary exactly, so
  each pixel is drawn once. No seams appeared without the overlap.

The user confirmed in game that the edges are smooth after the last change.
