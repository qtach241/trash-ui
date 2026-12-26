# 0013 - Cast bar: no latency zone, and a red ghost bar after cancelling

Both were found in testing the first version of the custom cast bar (`TrashUI/CastBar.lua`),
before it was committed.

## Failure mode

1. The latency zone, the region at the end of a cast where moving or cancelling no longer
   stops the spell, never showed.
2. After cancelling a cast (moving during Slam), the bar showed "Interrupted" correctly, but
   then a red, "ghost" bar kept animating instead of fading away cleanly.

## Steps to reproduce

1. Cast a spell with a cast time (Slam) and watch the right end of the cast bar: no red zone.
2. Cast Slam and move part way through to cancel it. Watch the bar after "Interrupted".

## Root cause

1. Latency was measured as the time from `UNIT_SPELLCAST_SENT` to `UNIT_SPELLCAST_START`.
   Forever, like retail, starts the player's cast bar without waiting for the server, so the
   two events come practically together and the measured latency was close to zero. The
   zone was drawn, but zero pixels wide.
2. Not confirmed in game. The bar's fill is driven by the game from the cast's duration
   object (`StatusBar:SetTimerDuration`), and a status bar has no way to clear a timer, so
   after a cancel the fill went on moving to the cast's planned end. The interrupted state
   was drawn on top of it, and the frame was hidden only when its fade animation reported
   finishing. The likely cause is that the moving fill showed through, or the frame stayed up
   when the fade did not finish as expected. After the fix below the ghost no longer appears.

## Fix

1. The latency is now `GetNetStats()`'s world latency, the number the game menu shows,
   or the `SENT -> START` gap if that is ever longer. It is passed as a plain value to a
   right-to-left status bar whose range is the cast's secret total duration, so the game
   works out the zone's width.
2. When a cast ends, the timer-driven fill texture is set to alpha 0, so it cannot show
   however the timer carries on. It is set back to 1 at the next cast start. A `C_Timer`
   also hides the frame once the hold and fade time have passed, in case the fade's
   `OnFinished` never runs. `/tui castbar debug` now reports each part's visibility, the
   frame's alpha and fade state, the latency sources and Blizzard's bar, to pin down any
   recurrence.
