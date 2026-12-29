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
-- players, green for anything else. On the bar: "60 | Name Surname" right-aligned along the
-- top, the level coloured as Blizzard's target frame colours it (by difficulty for units you
-- can attack), and "4724 | 100%" (23.5K above 10,000) right-aligned near the bottom. Incoming
-- heals show past the health fill on the player's and target's bars. The target block has its
-- power (mana, rage, energy) in a strip along its bottom.
--
-- The target block shows the elite / rare icon on its top-left corner; the player block shows
-- the combat swords (or the resting Zzz) there, with the leader crown beside them.
--
-- Clicking a block targets its unit; right-click opens the unit menu.
--
-- Under the target block, the target's auras in rows like Blizzard's target frame: your own
-- debuffs first and larger, then the other debuffs, then the buffs on a new line. Debuffs have
-- Blizzard's dispel-type border.

ns.UnitFrameConfig = {
    width = 180,        -- the player's and target's blocks
    height = 52,
    gap = 5,            -- px between a block's border and its neighbour's border
    nameSize = 12,      -- level and name
    textSize = 14,      -- health and percent
    powerHeight = 11,   -- the target's power strip, along the bottom of its block
    powerTextSize = 9,  -- on the strip: mana as a percent, rage and energy as the number
    small = {           -- the focus and target-of-target blocks
        width = 120,
        height = 30,
        nameSize = 10,
        textSize = 12,
    },

    auras = {
        size = 20,      -- other debuffs and buffs
        largeSize = 26, -- your own debuffs
        spacing = 3,    -- between icons and between rows
        offsetY = 4,    -- px between the target block's border and the first row
        maxDebuffs = 16,
        maxBuffs = 32,
    },
}
