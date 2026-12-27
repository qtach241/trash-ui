local _, ns = ...

-- =============================================================================
-- Aura group configuration: the aura rows' layout and format.
-- =============================================================================
--
-- Each class's `auras` section (Config\Classes\<Class>.lua) is a list of ROWS.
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
}
