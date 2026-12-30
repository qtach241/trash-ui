local _, ns = ...

-- =============================================================================
-- Unit frames configuration: the player, target, focus and target-of-target blocks.
-- =============================================================================
--
-- Health blocks replace Blizzard's player, target, target-of-target and focus frames. The
-- player's and target's flank the resource bars, the player's on the left and the target's on
-- the right, their top edges level with the swing bar's top edge. Smaller blocks for the focus
-- (outside the player's) and the target of target (outside the target's) sit level with their
-- tops. All fill left to right on a black background. The bar is the unit's class colour for
-- players; for anything else red if hostile, yellow if neutral, green if friendly, and grey if
-- someone else has tapped it. On the bar: "60 Name Surname" left-aligned and centred top to
-- bottom, the level coloured as Blizzard's target frame colours it (by difficulty for units
-- you can attack); "4724 · 100%" (23.5K above 10,000) right-aligned opposite it, at the same
-- size. Incoming heals show past the health fill on the player's and target's bars. The target
-- block has its power (mana, rage, energy) in a strip along its bottom, hidden for units
-- without power and for NPCs with rage. The small focus and target-of-target blocks show only
-- the name.
--
-- The target block shows the elite / rare icon over its top-right corner. The player block shows
-- the combat swords (or the resting Zzz) centred on its bottom edge and the leader crown inside
-- its top-left corner. Every block shows the unit's raid marker (skull, cross...) centred
-- on its top edge.
--
-- Clicking a block targets its unit; right-click opens the unit menu.
--
-- Stacked above the target block, the target's cast bar (yellow casts, green channels, grey
-- when it can't be interrupted). Under the target block, the target's auras in rows like
-- Blizzard's target frame: the debuffs, then the buffs on a new line, all one size. Debuffs
-- have Blizzard's dispel-type border.

ns.UnitFrameConfig = {
    width = 213,        -- the player's and target's blocks: 8 target auras a row (8 x 24 + 7 x 3)
    height = 52,
    gap = 5,            -- px between a block's border and its neighbour's border
    nameSize = 12,      -- level and name, and health and percent; the small blocks' names too
    powerHeight = 11,   -- the target's power strip, along the bottom of its block
    powerTextSize = 9,  -- on the strip: mana as a percent, rage and energy as the number
    small = {           -- the focus and target-of-target blocks: the name only
        width = 87,     -- 120 - 33, so the row of blocks keeps its overall width
        height = 30,
    },

    cast = {            -- the target's cast bar, stacked above its block, as wide as the block
        height = 18,
        textSize = 11,  -- spell name and seconds left
    },

    raidIconSize = 20,      -- the raid marker on the player's and target's blocks
    smallRaidIconSize = 14, -- on the focus and target-of-target blocks
    stanceSize = 32,        -- the stance icon over the player's block (class config stanceIcon)

    auras = {
        size = 24,      -- debuffs and buffs
        spacing = 3,    -- between icons and between rows
        offsetY = 4,    -- px between the target block's border and the first row
        maxDebuffs = 16,
        maxBuffs = 32,
    },
}
