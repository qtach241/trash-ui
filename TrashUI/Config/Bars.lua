local _, ns = ...

-- =============================================================================
-- Bars configuration: the resource bars and the swing bar.
-- =============================================================================
--
-- The resource bars stack in one block (sharing 1 px border lines) where the rage bar always
-- was; the swing bar and aura rows sit above the block, the cooldown rows and cast bar below
-- it. A class with no bars keeps an empty slot there, so the rest of the UI stays in place.
--
-- Per class (Config\Classes\<Class>.lua):
--   bars        the resource bars, top to bottom: "rage", "energy", "mana"
--   resources   per resource type, e.g. resources = { rage = { ticks = { 25, 40 } } }:
--                 ticks   values marked with a tick on that resource's bar
--                 height  the bar's height (default 30)
--                 color   { r, g, b } fill colour (defaults: rage red, energy yellow,
--                         mana blue)
--   swing       the swing timer above the bars; leave it out for no swing bar.
--                 queued  spells that replace the next swing (enUS names cover every
--                         rank), each with the colour { r, g, b } the bar takes while that
--                         spell is queued, e.g. queued = { ["Heroic Strike"] = YELLOW }
--
-- Check the bars with `/tui resources debug` and `/tui swing debug`.

ns.BarConfig = {
    layout = {
        width = 500,    -- the resource bars' and the swing bar's width
        -- The block's top edge, below the screen center: low enough that the swing bar and
        -- the two aura rows above it end about 90 px below center, with the cast history
        -- hanging below.
        top = -182,
    },
}
