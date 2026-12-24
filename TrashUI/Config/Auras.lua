local _, ns = ...

-- =============================================================================
-- Aura group configuration: the one place to add or remove tracked auras.
-- =============================================================================
--
-- Each class has a list of ROWS. A row watches one SOURCE (unit + aura filter)
-- and shows a centered, auto-growing row of icons below the class resource bar.
-- Icons appear in the order listed here.
--
-- Row fields:
--   unit    "player", "target", "focus", "pet"
--   filter  aura filter string, e.g.
--             "HELPFUL"        buffs
--             "HARMFUL"        debuffs
--             "HARMFUL|PLAYER" debuffs you cast (e.g. Sunder Armor on target)
--   auras   list of aura entries (below)
--
-- Aura entry fields:
--   name      label for this file / debug output only (matching uses spellIds)
--   spellIds  REQUIRED. Every spell ID that counts as this aura (all ranks).
--             Forever uses its own spell IDs: get them in game with
--             `/tui auras scan` while the aura is up, out of combat.
--   glow      optional glow while the aura is active:
--               "proc"       Blizzard's action button proc glow (also: true)
--               "autocast"   Blizzard's pet autocast sparkles
--   flash     optional, true: one-shot flash when the aura is gained
--   sound     optional, SOUNDKIT id: played when the aura is gained
--             (experimental, may be blocked in combat by the client)
--
-- Every icon shows the remaining duration centered (if it has one), the stack
-- count bottom right (if it stacks), and an orange border while in its
-- pandemic refresh window.

ns.AuraConfig = {
    layout = {
        iconSize = 48,
        spacing = 1,      -- gap between icons
        rowSpacing = 6,   -- gap between rows
        offsetY = 6,      -- gap between the resource bar and the first row
    },

    classes = {
        WARRIOR = {
            {
                unit = "player",
                filter = "HELPFUL",
                auras = {
                    { name = "Flurry",         spellIds = { 12966 } },
                    { name = "Enrage",         spellIds = { 12880 } },
                    { name = "Holy Strength",  spellIds = { 20007 } },
                    { name = "Recklessness",   spellIds = { 1719 }, glow = "proc" },
                    { name = "Shield Wall",    spellIds = { 871 } },
                    { name = "Last Stand",     spellIds = { 12976 } },
                    { name = "Elune's Light",  spellIds = { 1259799 }, glow = "autocast" },
                },
            },
            {
                unit = "target",
                filter = "HARMFUL|PLAYER",
                auras = {
                    -- { name = "Sunder Armor", spellIds = { } },
                    -- { name = "Rend",         spellIds = { } },
                },
            },
        },

        -- Other classes: add a block keyed by class token, e.g.
        -- ROGUE = { { unit = "player", filter = "HELPFUL", auras = { ... } } },
    },
}
