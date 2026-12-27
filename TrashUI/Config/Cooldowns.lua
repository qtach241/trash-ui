local _, ns = ...

-- =============================================================================
-- Cooldown rows configuration: the one place to choose the tracked cooldowns.
-- =============================================================================
--
-- Two rows hang flush below the resource bars, sharing 1 px border lines with them and
-- with each other, like the aura rows above the swing bar:
--   core      the first row, right under the resource bars (bigger icons)
--   extended  the second row, under core
-- Each row is centered and only shows spells you know, in the order listed here,
-- closing up around unlearned ones (e.g. the talents of another spec).
--
-- Entries are spell names (enUS), so whichever rank you know is used:
--   "Mortal Strike"
-- or a table when a name is ambiguous or needs specific IDs:
--   { name = "Mortal Strike", spellIds = { 12294, 21551, 21552, 21553 } }
--   (the first of spellIds you know is used)
-- or an item, by name and / or item IDs: equipped (a trinket), or carried in your bags
-- (a potion, with the count you carry); shown only while equipped or carried:
--   { item = "Blackhand's Breadth" }
--   { item = "Mighty Rage Potion", itemIds = { 13442 } }
-- Check what each entry resolved to with `/tui cooldowns debug`.
--
-- Each icon behaves like Blizzard's cooldown manager:
--   - cooldown sweep with the seconds left; the GCD shows as a sweep only
--   - desaturated while on its actual cooldown (not for the GCD), and the
--     cooldown manager's "ready" flash when that cooldown ends
--   - red when the target is out of range, blue when you lack rage, dark grey
--     when it can't be used now (e.g. wrong stance)
--   - the proc glow while the game lights the spell up (a proc enabling it)
--   - the charge count, for spells with charges

ns.CooldownConfig = {
    layout = {
        coreSize = 42,      -- icon size of the core row
        extendedSize = 36,  -- icon size of the extended row
    },

    classes = {
        WARRIOR = {
            core = {
                "Spearing Strike",
                "Overpower",
                "Mortal Strike",
                "Bloodthirst",
                "Slam",
                "Whirlwind",
                "Sweeping Strikes",
                "Reckless Swings",
                "Berserker Rage",
                "Bloodrage",
            },
            extended = {
                "Elune's Light",
                "Death Wish",
                "Recklessness",
                "Retaliation",
                "Shield Wall",
                { item = "Blackhand's Breadth" }, -- trinket
                { item = "Mighty Rage Potion", itemIds = { 13442 } }, -- potion cooldown
            },
        },

        -- Other classes: add a block keyed by class token, e.g.
        -- ROGUE = { core = { "Sinister Strike", ... }, extended = { "Kick", ... } },
    },
}
