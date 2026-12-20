local _, ns = ...

-- Combat / melee range indicator.
--   Out of combat              -> hidden
--   In combat, target in melee -> green
--   In combat, otherwise       -> red (out of range, or no target)

local RangeCheck = LibStub("LibRangeCheck-3.0")

local Melee = ns:RegisterModule("melee", {})

-- LibRangeCheck reports a spell with 0 range (true melee abilities) as maxRange = MeleeRange (2).
-- Classes without such a spell fall back to the closest checker available, so treat anything
-- with an upper bound within classic melee distance (5 yd) as "in melee".
local MELEE_MAX_RANGE = 5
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

local function IsTargetInMelee()
    if not UnitExists("target") or UnitIsDeadOrGhost("target") then
        return false
    end
    local _, maxRange = RangeCheck:GetRange("target", true)
    return maxRange ~= nil and maxRange <= MELEE_MAX_RANGE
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

frame:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_REGEN_DISABLED" then
        inCombat = true
    elseif event == "PLAYER_REGEN_ENABLED" then
        inCombat = false
    elseif event == "PLAYER_ENTERING_WORLD" then
        inCombat = UnitAffectingCombat("player") and true or false
    end
    Refresh()
end)

-- Slash -----------------------------------------------------------------------

function Melee:OnSlashCommand(args)
    if args and args:lower() == "preview" then
        preview = not preview
        ns:Print("melee indicator preview " .. (preview and "on" or "off"))
        Refresh()
    else
        ns:Print("usage: /trashui melee preview")
    end
end
