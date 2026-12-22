local _, ns = ...

-- Combat / melee range indicator.
--   Out of combat              -> hidden
--   In combat, target in melee -> green
--   In combat, otherwise       -> red (out of range, or no target)

local RangeCheck = LibStub("LibRangeCheck-3.0")

local Melee = ns:RegisterModule("melee", {})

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

local COLOR_IN_RANGE  = { 0.1, 0.9, 0.1, 0.9 }
local COLOR_OUT_RANGE = { 0.9, 0.1, 0.1, 0.9 }

local SIZE = 24
local BORDER = 2

-- Frame -----------------------------------------------------------------------

local frame = CreateFrame("Frame", "TrashUIMeleeIndicator", UIParent)
frame:SetSize(SIZE, SIZE)
frame:SetPoint("CENTER", UIParent, "CENTER", 0, -150)
frame:SetFrameStrata("MEDIUM")
frame:Hide()
ns.meleeIndicator = frame

local border = frame:CreateTexture(nil, "BACKGROUND")
border:SetAllPoints()
border:SetColorTexture(0, 0, 0, 1)

local fill = frame:CreateTexture(nil, "ARTWORK")
fill:SetPoint("TOPLEFT", BORDER, -BORDER)
fill:SetPoint("BOTTOMRIGHT", -BORDER, BORDER)

-- State -----------------------------------------------------------------------

local inCombat = false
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

local function UpdateColor()
    local c = IsTargetInMelee() and COLOR_IN_RANGE or COLOR_OUT_RANGE
    fill:SetColorTexture(c[1], c[2], c[3], c[4])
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
    if inCombat or preview then
        UpdateColor()
        frame:Show()
    else
        frame:Hide()
    end
end

-- OnUpdate only fires while the frame is shown, so polling stops out of combat.
frame:SetScript("OnUpdate", OnUpdate)

-- Events ----------------------------------------------------------------------

frame:RegisterEvent("PLAYER_ENTERING_WORLD")
frame:RegisterEvent("PLAYER_REGEN_DISABLED")
frame:RegisterEvent("PLAYER_REGEN_ENABLED")
frame:RegisterEvent("PLAYER_TARGET_CHANGED")
frame:RegisterEvent("SPELLS_CHANGED")

frame:SetScript("OnEvent", function(_, event)
    if event == "SPELLS_CHANGED" then
        BuildMeleeSpells()
    elseif event == "PLAYER_REGEN_DISABLED" then
        inCombat = true
    elseif event == "PLAYER_REGEN_ENABLED" then
        inCombat = false
    elseif event == "PLAYER_ENTERING_WORLD" then
        inCombat = UnitAffectingCombat("player") and true or false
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
        ns:Print("usage: /trashui melee preview | debug")
    end
end
