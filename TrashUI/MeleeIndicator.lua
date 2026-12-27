local _, ns = ...

-- Melee range indicator, in or out of combat.
--   No target                -> hidden
--   Target in melee range    -> green
--   Target out of melee range -> red
--
-- Sound (in combat only): when the target leaves melee range, the one change that needs your
-- attention (coming back into range means you've already fixed it). A change must hold for
-- SOUND_HOLD s before it plays, so standing at the edge of melee range doesn't stutter.
-- Changing target, or the target dying, takes the new state silently.

local RangeCheck = LibStub("LibRangeCheck-3.0")

local Melee = ns:RegisterModule("melee", {}, {
    { "preview", "toggle indicator preview without a target" },
    { "debug", "print range check results for current target" },
})

-- "In melee" means the player's own melee abilities would reach the target, so the primary check
-- asks the game via C_Spell.IsSpellInRange(spellID, "target") on a known melee ability.
--
-- Spell IDs are NOT hardcoded: the forever client uses its own spell IDs (e.g. 1259xxx), so
-- classic IDs don't match what the player knows. Instead the player's spellbook is scanned and
-- the real spellbook IDs are used (the same approach as Yara-addon: pass the known ID).
--
-- Candidates, in priority order:
--   1. spellbook spells whose name is in PREFERRED_MELEE_NAMES (in list order)
--   2. any other harmful, non-passive spellbook spell with maxRange <= MELEE_SPELL_MAX_RANGE
-- The first candidate whose range check is valid (non-nil) decides.
local PREFERRED_MELEE_NAMES = {
    -- Warrior: target-required instant abilities first; Heroic Strike (on next swing) last.
    "Bloodthirst", "Mortal Strike", "Hamstring", "Sunder Armor", "Rend", "Overpower",
    "Revenge", "Shield Bash", "Pummel", "Execute", "Heroic Strike",
    -- Rogue
    "Sinister Strike", "Backstab", "Kick", "Gouge", "Eviscerate",
    -- Hunter
    "Wing Clip", "Raptor Strike", "Mongoose Bite",
    -- Druid
    "Claw", "Shred", "Rake", "Maul", "Swipe",
    -- Paladin / Shaman
    "Crusader Strike", "Stormstrike",
}
local MELEE_SPELL_MAX_RANGE = 5

-- Fallback for classes / targets with no usable melee ability (casters, friendly targets):
-- LibRangeCheck's closest checker. This is an estimate, not true ability range.
local FALLBACK_MAX_RANGE = 5
local UPDATE_INTERVAL = 0.1

local SOUND_ENABLED = true
-- None; e.g. SOUNDKIT.UI_GARRISON_MISSION_COMPLETE_MISSION_SUCCESS for one.
local SOUND_IN_RANGE = nil
local SOUND_OUT_OF_RANGE = SOUNDKIT and SOUNDKIT.RAID_WARNING or 8959
local SOUND_CHANNEL = "SFX"
local SOUND_HOLD = 0.2                    -- s a range change must last before its sound plays

local COLOR_IN_RANGE  = { 0.1, 0.9, 0.1, 0.9 }
local COLOR_OUT_RANGE = { 0.9, 0.1, 0.1, 0.9 }

-- Crossed swords (PowerAuras "Aura19", as shipped with WeakAuras; white silhouette tinted per state).
local TEXTURE = "Interface\\AddOns\\TrashUI\\Media\\Aura19"
local SIZE = 64

-- Frame -----------------------------------------------------------------------

local frame = CreateFrame("Frame", "TrashUIMeleeIndicator", UIParent)
frame:SetSize(SIZE, SIZE)
frame:SetPoint("CENTER", UIParent, "CENTER", 0, 100)
ns.SetLayer(frame)
frame:Hide()
ns.meleeIndicator = frame

local icon = frame:CreateTexture(nil, "ARTWORK")
icon:SetAllPoints()
icon:SetTexture(TEXTURE)

-- State -----------------------------------------------------------------------

local preview = false
local elapsedSinceUpdate = 0

-- Resolved candidates: { id = spellID, name = string, maxRange = number }
local meleeSpells = {}

-- name, maxRange for a spell ID, or nil if unknown to the client.
local function GetSpellNameAndRange(spellID)
    if C_Spell and C_Spell.GetSpellInfo then
        local info = C_Spell.GetSpellInfo(spellID)
        if info then
            return info.name, info.maxRange
        end
        return nil
    end
    local name, _, _, _, _, maxRange = GetSpellInfo(spellID)
    return name, maxRange
end

local function IsSpellHarmfulCompat(spellID)
    if C_Spell and C_Spell.IsSpellHarmful then
        return C_Spell.IsSpellHarmful(spellID) == true
    end
    local result = IsHarmfulSpell(spellID)
    return result == true or result == 1
end

-- Calls fn(spellID) for every non-passive player spell in the spellbook.
-- Uses C_SpellBook skill lines where available, else the legacy spell tab API (classic era).
local function ForEachSpellBookSpell(fn)
    if C_SpellBook and C_SpellBook.GetNumSpellBookSkillLines then
        local bank = Enum.SpellBookSpellBank.Player
        for tab = 1, C_SpellBook.GetNumSpellBookSkillLines() do
            local line = C_SpellBook.GetSpellBookSkillLineInfo(tab)
            if line then
                for i = line.itemIndexOffset + 1, line.itemIndexOffset + line.numSpellBookItems do
                    local item = C_SpellBook.GetSpellBookItemInfo(i, bank)
                    if item and item.spellID and item.itemType == Enum.SpellBookItemType.Spell
                        and not item.isPassive then
                        fn(item.spellID)
                    end
                end
            end
        end
    else
        for tab = 1, GetNumSpellTabs() do
            local _, _, offset, numSpells = GetSpellTabInfo(tab)
            for i = offset + 1, offset + numSpells do
                local kind, spellID = GetSpellBookItemInfo(i, BOOKTYPE_SPELL)
                if kind == "SPELL" and spellID and not IsPassiveSpell(spellID) then
                    fn(spellID)
                end
            end
        end
    end
end

local function GetRawSpellInRange(spell, unit)
    if C_Spell and C_Spell.IsSpellInRange then
        return C_Spell.IsSpellInRange(spell, unit)
    end
    return IsSpellInRange(spell, unit)
end

-- Returns true / false, or nil if the range check was invalid (unknown spell, bad target).
-- The raw result is normalized strictly: depending on client build it may be a boolean or the
-- legacy 1 / 0 numbers, and 0 is truthy in Lua, so never return the raw value.
local function IsSpellInRangeCompat(spell, unit)
    local result = GetRawSpellInRange(spell, unit)
    if result == true or result == 1 then
        return true
    elseif result == false or result == 0 then
        return false
    end
    return nil
end

local preferredRank = {}
for i, name in ipairs(PREFERRED_MELEE_NAMES) do
    preferredRank[name] = i
end

local function BuildMeleeSpells()
    wipe(meleeSpells)
    local byName = {}
    ForEachSpellBookSpell(function(spellID)
        local name, maxRange = GetSpellNameAndRange(spellID)
        if not name then
            return
        end
        local rank = preferredRank[name]
        local generic = maxRange and maxRange <= MELEE_SPELL_MAX_RANGE and IsSpellHarmfulCompat(spellID)
        if rank or generic then
            -- Later spellbook entries for the same name are higher ranks; keep the last one.
            byName[name] = { id = spellID, name = name, maxRange = maxRange,
                             order = rank or (#PREFERRED_MELEE_NAMES + 1) }
        end
    end)
    for _, spell in pairs(byName) do
        meleeSpells[#meleeSpells + 1] = spell
    end
    table.sort(meleeSpells, function(a, b)
        if a.order ~= b.order then
            return a.order < b.order
        end
        return a.name < b.name
    end)
end

local function IsTargetInMelee()
    if not UnitExists("target") or UnitIsDeadOrGhost("target") then
        return false
    end

    for i = 1, #meleeSpells do
        local inRange = IsSpellInRangeCompat(meleeSpells[i].id, "target")
        if inRange ~= nil then
            return inRange
        end
    end

    local _, maxRange = RangeCheck:GetRange("target", true)
    return maxRange ~= nil and maxRange <= FALLBACK_MAX_RANGE
end

-- Range sounds ----------------------------------------------------------------

local heardInMelee                         -- the state last sounded (or taken silently); nil = none
local pendingInMelee, pendingSince         -- a change waiting out SOUND_HOLD

local function ResetSound()
    heardInMelee, pendingInMelee = nil, nil
end

local function UpdateSound(inMelee)
    if not (SOUND_ENABLED and UnitAffectingCombat("player"))
        or not UnitExists("target") or UnitIsDeadOrGhost("target") then
        ResetSound()
        return
    end
    if heardInMelee == nil then            -- new target, or just entered combat: no sound
        heardInMelee = inMelee
        return
    end
    if inMelee == heardInMelee then
        pendingInMelee = nil
        return
    end
    if pendingInMelee ~= inMelee then
        pendingInMelee, pendingSince = inMelee, GetTime()
        return
    end
    if GetTime() - pendingSince >= SOUND_HOLD then
        local sound = SOUND_OUT_OF_RANGE
        if inMelee then
            sound = SOUND_IN_RANGE
        end
        if sound then
            PlaySound(sound, SOUND_CHANNEL)
        end
        heardInMelee, pendingInMelee = inMelee, nil
    end
end

local function UpdateColor()
    local inMelee = IsTargetInMelee()
    local c = inMelee and COLOR_IN_RANGE or COLOR_OUT_RANGE
    icon:SetVertexColor(c[1], c[2], c[3], c[4])
    UpdateSound(inMelee)
end

local function OnUpdate(_, elapsed)
    elapsedSinceUpdate = elapsedSinceUpdate + elapsed
    if elapsedSinceUpdate < UPDATE_INTERVAL then
        return
    end
    elapsedSinceUpdate = 0
    UpdateColor()
end

local function Refresh()
    ResetSound()                           -- a new target's state is taken silently
    if UnitExists("target") or preview then
        UpdateColor()
        frame:Show()
    else
        frame:Hide()
    end
end

-- OnUpdate only fires while the frame is shown, so polling stops without a target.
frame:SetScript("OnUpdate", OnUpdate)

-- Events ----------------------------------------------------------------------

frame:RegisterEvent("PLAYER_ENTERING_WORLD")
frame:RegisterEvent("PLAYER_TARGET_CHANGED")
frame:RegisterEvent("SPELLS_CHANGED")

frame:SetScript("OnEvent", function(_, event)
    if event == "SPELLS_CHANGED" or event == "PLAYER_ENTERING_WORLD" then
        BuildMeleeSpells()
    end
    Refresh()
end)

-- Slash -----------------------------------------------------------------------

local function PrintDebug()
    ns:Print(("melee spell candidates: %d"):format(#meleeSpells))
    local hasTarget = UnitExists("target")
    for i = 1, #meleeSpells do
        local s = meleeSpells[i]
        local line = ("  %d. %s (id %d, maxRange %s)"):format(i, s.name, s.id, tostring(s.maxRange))
        if hasTarget then
            local raw = GetRawSpellInRange(s.id, "target")
            line = line .. (" -> raw %s (%s) -> %s"):format(tostring(raw), type(raw),
                tostring(IsSpellInRangeCompat(s.id, "target")))
        end
        ns:Print(line)
    end
    if not hasTarget then
        ns:Print("no target")
        return
    end
    local minRange, maxRange = RangeCheck:GetRange("target", true)
    ns:Print(("  LibRangeCheck -> %s - %s yd"):format(tostring(minRange), tostring(maxRange)))
    ns:Print("  in melee: " .. tostring(IsTargetInMelee()))
end

function Melee:OnSlashCommand(args)
    args = args and args:lower() or ""
    if args == "preview" then
        preview = not preview
        ns:Print("melee indicator preview " .. (preview and "on" or "off"))
        Refresh()
    elseif args == "debug" then
        PrintDebug()
    else
        ns:Print("usage: /tui melee preview | debug")
    end
end
