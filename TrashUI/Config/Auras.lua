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
--   filter    optional, overrides the row's filter for this aura only, e.g.
--             "HARMFUL" on a "HARMFUL|PLAYER" row to show anyone's copy of a
--             shared debuff such as Sunder Armor
--   glow      optional glow while the aura is active:
--               "proc"       Blizzard's action button proc glow (also: true)
--               "autocast"   Blizzard's pet autocast sparkles
--   fullStacks       optional stack count: the proc glow shows only at this many
--                    stacks or more (e.g. 5 for Sunder Armor)
--   flash     optional, true: one-shot flash when the aura is gained
--   maxCount  optional, how many copies to show side by side when the aura is up
--             more than once (default 1), e.g. 2 for a weapon enchant proc that can
--             trigger once per weapon when dual wielding
--
-- Sounds are not possible: the client refuses addon scripts on aura icons.
--
-- Every icon shows the remaining duration centered (if it has one), the stack
-- count bottom right (if it stacks), a cooldown sweep, and Blizzard's cooldown
-- manager pandemic effect (a flash on entering the refresh window, then a
-- looping border while in it).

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
                    { name = "Shield Wall",    spellIds = { 871 } },
                    { name = "Last Stand",     spellIds = { 12976 } },
                    { name = "Invulnerability", spellIds = { 3169 } }, -- Limited Invulnerability Potion
                    { name = "Recklessness",   spellIds = { 1719 }, glow = "autocast" },
                    { name = "Elune's Light",  spellIds = { 1259799 }, glow = "autocast" },
                    { name = "Bloodthrill",    spellIds = { 1289681 }, glow = "proc" },
                    { name = "Sweeping Strikes", spellIds = { 12292 } },
                    { name = "Flurry",         spellIds = { 12966 } },
                    { name = "Enrage",         spellIds = { 12880 } },
                    { name = "Holy Strength",  spellIds = { 20007 }, maxCount = 2 }, -- Crusader, one per weapon
                    { name = "Destiny",        spellIds = { 17152 } },
                },
            },
            {
                unit = "target",
                filter = "HARMFUL|PLAYER",
                auras = {
                    { name = "Rend",           spellIds = { 772, 6546, 6547, 6548, 11572, 11573, 11574 } },
                    -- Sunder Armor is tracked with Blizzard's cooldown manager for now (it has
                    -- alerts). To bring it back here (shared debuff, so anyone's copy counts):
                    -- { name = "Sunder Armor", spellIds = { 11597, 11596, 8380, 7405, 7386 },
                    --   filter = "HARMFUL", fullStacks = 5 },
                },
            },
        },

        -- Other classes: add a block keyed by class token, e.g.
        -- ROGUE = { { unit = "player", filter = "HELPFUL", auras = { ... } } },
    },
}
