local _, ns = ...

-- =============================================================================
-- Bars configuration: which resource bars each class shows, their tick marks, and the swing
-- bar.
-- =============================================================================
--
-- bars        the resource bars, top to bottom: "rage", "energy", "mana". They stack in one
--             block (sharing 1 px border lines) where the rage bar always was; the swing bar
--             and aura rows sit above the block, the cooldown rows and cast bar below it.
-- resources   per resource type:
--               ticks   values marked with a tick on that resource's bar
--               height  the bar's height (default 30)
--               color   { r, g, b } fill colour (defaults: rage red, energy yellow, mana blue)
-- swing       the swing timer above the bars; leave it out for no swing bar.
--               queued  spells that replace the next swing (enUS names cover every rank),
--                       each with the colour the bar takes while that spell is queued
--
-- A class with no block here gets no resource bars and no swing bar; the rest of the UI keeps
-- its place.

local YELLOW = { 0.80, 0.68, 0.10 }
local GREEN = { 0.20, 0.65, 0.20 }

ns.BarConfig = {
    classes = {
        WARRIOR = {
            bars = { "rage" },
            resources = {
                rage = {
                    ticks = {
                        25, -- max rage kept when switching stances
                        40, -- overpower weave threshold (40 rage and below)
                    },
                },
            },
            swing = {
                queued = {
                    ["Heroic Strike"] = YELLOW,
                    ["Cleave"] = GREEN,
                },
            },
        },
    },
}
