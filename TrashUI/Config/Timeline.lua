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
--   projection  where this pull is heading, from its pace so far: a gold line at the projected
--               kill with the seconds left, and a line with the spell's icon and a countdown at
--               each ideal cast of the class's `timeline` cooldowns. They move as the pace
--               changes, and fade in over the first seconds (an early projection is noisy).
--               Cast when the icon meets the now line (countdown 0).
-- The chart is as long as the reference kill plus `margin`, so a slower pull still fits (or
-- `noReference` s long for a boss with no reference kill yet). It stays up for `hold` s after
-- the encounter ends.
--
-- This pull's bars follow boss1, the unit the game gives an engaged raid boss (its boss frame),
-- so targeting an add doesn't change them. While boss1 is gone, the bars keep its last health.
--
-- The projected kill: the reference kill stretched or squeezed to this pull's pace. If the
-- reference took 38 s to reach 60% and this pull got there in 30 s, this pull is going at
-- 30 / 38 of the reference's time, so the reference's 79 s kill projects to 79 * 30 / 38 =
-- 62 s. With no reference kill, the pace so far is taken to hold (60% left after 30 s: the
-- boss dies at 75 s).
--
-- Ideal casts: the last cast of a cooldown ends exactly as the boss dies, so it covers the
-- execute phase and the end of the fight (Death Wish, 30 s: cast at projected kill - 30).
-- Each earlier cast is one cooldown before the next, as many as fit the reference kill (an
-- 8 minute kill: Death Wish at 7:30, 4:30 and 1:30). In the class config
-- (Config\Classes\<Class>.lua):
--   timeline = {
--       { name = "Death Wish", duration = 30, cooldown = 180, color = { r, g, b } },
--   }
-- name (or spellIds) as in the other sections; duration and cooldown in s. Spells you don't
-- know are left out. `/tui timeline plan [encounterID]` prints the casts at a reference kill's
-- own pace.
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
