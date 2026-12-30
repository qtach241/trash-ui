local _, ns = ...

-- =============================================================================
-- Warrior: everything TrashUI shows for this class.
-- =============================================================================
--
-- Each section's format is described in:
--   bars, resources, swing   Config\Bars.lua
--   auras                    Config\Auras.lua
--   cooldowns                Config\Cooldowns.lua
--   alerts                   Config\CdAlerts.lua
--   castSounds               CastSounds.lua
--   castTimers               CastTimers.lua
--   stanceIcon               UnitFrames.lua (Stance icon)
--   timeline                 Config\Timeline.lua
-- Leave a section out and that feature shows nothing for this class.

local YELLOW = { 0.80, 0.68, 0.10 }
local GREEN = { 0.20, 0.65, 0.20 }
local ORANGE = { 1.00, 0.55, 0.10 }
local PINK = { 1.00, 0.40, 0.75 }

ns.Classes.WARRIOR = {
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

    auras = {
        {
            unit = "player",
            filter = "HELPFUL",
            auras = {
                { name = "Shield Wall",    spellIds = { 871 }, glow = "autocast" },
                { name = "Last Stand",     spellIds = { 12976 }, glow = "autocast" },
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
                -- Shared debuff, so anyone's copy counts; the autocast glow shows at 5 stacks.
                { name = "Sunder Armor",   spellIds = { 11597, 11596, 8380, 7405, 7386 },
                  filter = "HARMFUL", fullStacks = 5, glow = "autocast" },
            },
        },
    },

    -- The stance selected on the stance bar, over the player block.
    stanceIcon = { source = "shapeshift" },

    -- Self-buffs this client files as debuffs, which no aura row can show.
    castTimers = {
        { name = "Death Wish", spellIds = { 12328 }, duration = 30, glow = "autocast" },
    },

    cooldowns = {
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
            "Pummel",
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

    alerts = {
        -- Improved Slam on _forever_: 1 s cast, doesn't reset the swing, 10 s cooldown.
        { name = "Slam", announce = true, cooldown = 10 },
    },

    castSounds = {
        "Death Wish",
        "Recklessness",
        "Sweeping Strikes",
    },

    timeline = {
        { name = "Death Wish", duration = 30, cooldown = 180, color = ORANGE, activeColor = PINK },
    },
}
