local _, ns = ...

-- =============================================================================
-- Timeline configuration: the boss health chart shown during encounters.
-- =============================================================================
--
-- When a raid boss encounter starts (ENCOUNTER_START in a raid instance), a chart of the boss's
-- health (up) over the fight (across) appears:
--   reference   a line: the boss's health in the most recent kill of this encounter, from
--               TimelineData.lua (built from your combat logs by Tools/build_timeline.py)
--   now         a vertical line sweeping left to right with the fight time, labelled with the
--               reference's health at this time (left, gold) and this pull's difference from it
--               (right, on top of this pull's bar): "-6%" means the boss is 6 points lower than
--               in the reference, so you're ahead of its pace
--   this pull   bars left behind by the now line: the boss's health at each moment of this
--               attempt. Below the reference line means you're ahead of the last kill's pace.
--   ideal casts the best times for the class's `timeline` cooldowns in the reference kill: a
--               line with the spell's icon at the top of the plot, over a bar as long as its
--               buff. They don't move: they come from the reference kill alone.
--   your casts  when you cast one of those cooldowns this pull, its icon at the bottom of the
--               plot, and this pull's bars in the cooldown's `activeColor` while its buff lasts
--               (Death Wish: pink instead of red).
-- The chart is as long as the reference kill plus `margin`, so a slower pull still fits (or
-- `noReference` s long for a boss with no reference kill yet). It stays up for `hold` s after
-- the encounter ends.
--
-- This pull's bars follow boss1, the unit the game gives an engaged raid boss (its boss frame),
-- so targeting an add doesn't change them. While boss1 is gone, the bars keep its last health.
--
-- Ideal casts: the last cast of a cooldown ends exactly as the reference boss dies, so it
-- covers the execute phase and what comes before it, with none of it wasted after the kill
-- (Death Wish, 30 s: cast 30 s before the kill). As many earlier casts as fit go as early as
-- they can: on the pull, then each time the cooldown is ready again (an 8 minute kill: Death
-- Wish at 0:00, 3:00 and 7:30). The earlier casts then never push the last one out: a pull
-- can be that much faster than the reference (here 1:30) and the last cast still fits.
-- In the class config (Config\Classes\<Class>.lua):
--   timeline = {
--       { name = "Death Wish", duration = 30, cooldown = 180, color = { r, g, b },
--         activeColor = { r, g, b } },
--   }
-- name (or spellIds) as in the other sections; duration and cooldown in s; color for its
-- markers; activeColor (optional) for this pull's bars while its buff lasts. Spells you don't
-- know are left out. `/tui timeline plan [encounterID]` prints the ideal casts.
--
-- Refresh the reference kills after a raid: run Tools/build_timeline.py (raid kills only) (advanced combat
-- logging on, logging started with /combatlog), then /reload.
--
-- `/tui timeline test [encounterID]` plays a sped-up sample pull; `/tui timeline list` lists the
-- reference kills; `/tui timeline debug` prints the chart's state.

ns.TimelineConfig = {
    layout = {
        -- The chart's center, from the screen center: in the upper left quadrant, left of the
        -- player UI.
        x = -560,
        y = 260,
        width = 480,        -- the plot area (the header and time labels sit outside it)
        height = 210,
    },
    margin = 0.15,          -- extra length past the reference kill, as a fraction of it
    noReference = 300,      -- s of chart for an encounter without a reference kill
    hold = 15,              -- s the chart stays up after the encounter ends
}
