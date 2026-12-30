local _, ns = ...

-- =============================================================================
-- Aura group configuration: the aura rows' layout and format.
-- =============================================================================
--
-- Each class's `auras` section (Config\Classes\<Class>.lua) is a list of ROWS.
-- One more row, `externals` below, is the same for every class.
-- A row watches one SOURCE (unit + aura filter)
-- and shows a centered, auto-growing row of icons. The rows stack upward from the
-- swing bar: the first row sits on it, the next on that one, and so on.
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
--             What each one means (with rare exceptions):
--               proc      a proc that enables a spell right now, e.g. Bloodthrill
--                         lets you use Overpower
--               autocast  a powerful, very important aura, e.g. a big cooldown such
--                         as Recklessness, or Sunder Armor at full stacks
--   fullStacks       optional stack count: the glow shows only at this many
--                    stacks or more (e.g. 5 for Sunder Armor); proc glow unless
--                    glow = "autocast"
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
        iconSize = 40,
        spacing = 1,      -- physical px between icons (1: neighbouring borders share one line)
        rowSpacing = 1,   -- physical px between rows (1: their borders share one line)
        offsetY = 1,      -- physical px between the swing bar and the first row (1: shared line)
    },

    -- Heals over time and other buffs others put on you, for every class: under the player
    -- block, the first icon at its bottom-left corner, growing right and wrapping at its width.
    -- A row as above, plus iconSize and offsetY. The spell IDs were checked against the
    -- ones SpellScribe and Yara have seen on Forever. Not seen yet, kept since extra IDs cost
    -- nothing: Rejuvenation 25299, Renew 25315, Blessing of Protection 5599, and Blessing of
    -- Sacrifice. Check one with `/tui auras scan` while the buff is up.
    externals = {
        unit = "player",
        filter = "HELPFUL",
        iconSize = 32,
        offsetY = 10,     -- px between the player block's border and the row's, clear of the
                          -- combat swords hanging off the block's bottom edge
        auras = {
            { name = "Rejuvenation",   spellIds = { 774, 1058, 1430, 2090, 2091, 3627, 8910,
                                                    9839, 9840, 9841, 25299 } },
            { name = "Regrowth",       spellIds = { 8936, 8938, 8939, 8940, 8941, 9750, 9856,
                                                    9857, 9858 } },
            { name = "Renew",          spellIds = { 139, 6074, 6075, 6076, 6077, 6078, 10927,
                                                    10928, 10929, 25315 } },
            { name = "Power Word: Shield", spellIds = { 17, 592, 600, 3747, 6065, 6066, 10898,
                                                        10899, 10900, 10901 } },
            { name = "Fear Ward",      spellIds = { 6346 } },
            { name = "Innervate",      spellIds = { 29166 } },
            { name = "Blessing of Freedom", spellIds = { 1044 } },
            { name = "Blessing of Sacrifice", spellIds = { 6940, 20729 } },
            { name = "Blessing of Protection", spellIds = { 1022, 5599, 10278 },
              glow = "autocast" },
            { name = "Power Infusion", spellIds = { 10060 }, glow = "autocast" },
        },
    },
}
