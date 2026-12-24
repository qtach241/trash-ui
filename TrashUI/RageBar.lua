local _, ns = ...

-- Warrior rage bar: semi-transparent black background, fills left to right with current rage (coloured
-- by stance), with tick marks
-- at important rage breakpoints. Not created at all for other classes.

local _, playerClass = UnitClass("player")
if playerClass ~= "WARRIOR" then
    return
end

local WIDTH = 300
local HEIGHT = 30
local TEXTURE = "Interface\\Buttons\\WHITE8X8"
local RAGE_COLOR = { 0.70, 0.00, 0.00 } -- default / berserker stance

-- Fill colour per stance, matched by the active stance's spell name (not spell ID: forever uses
-- its own IDs). Unknown or no stance uses RAGE_COLOR. Names are enUS.
local STANCE_COLORS = {
    ["Battle Stance"]    = { 0.70, 0.58, 0.00 }, -- yellow, darkened so the white ticks stand out
    ["Defensive Stance"] = { 0.00, 0.10, 0.45 }, -- dark navy blue
    ["Berserker Stance"] = RAGE_COLOR,           -- red
}

local BACKGROUND_COLOR = { 0.0, 0.0, 0.0, 0.5 }
local TEXT_PADDING = 4
local TEXT_SIZE = 14 -- GameFontHighlight default is 12
local TICK_COLOR = { 1.0, 1.0, 1.0, 0.8 }
local BORDER_COLOR = { 0.0, 0.0, 0.0, 1.0 }
local TICK_WIDTH = 1
local DEFAULT_MAX_RAGE = 100

-- Rage breakpoints marked with a tick.
local BREAKPOINTS = {
    25, -- max rage kept when switching stances
    40, -- overpower weave threshold (40 rage and below)
}

local POWER_TYPE = Enum.PowerType.Rage

local RageBar = ns:RegisterModule("rage", {})

-- Frame -----------------------------------------------------------------------

local bar = CreateFrame("StatusBar", "TrashUIRageBar", UIParent)
bar:SetSize(WIDTH, HEIGHT)
bar:SetPoint("CENTER", UIParent, "CENTER", 0, -150)
bar:SetFrameStrata("MEDIUM")
bar:SetStatusBarTexture(TEXTURE)
bar:SetStatusBarColor(RAGE_COLOR[1], RAGE_COLOR[2], RAGE_COLOR[3])
bar:SetOrientation("HORIZONTAL")
bar:SetMinMaxValues(0, DEFAULT_MAX_RAGE)
bar:SetValue(0)
ns.rageBar = bar

local background = bar:CreateTexture(nil, "BACKGROUND")
background:SetAllPoints()
background:SetColorTexture(BACKGROUND_COLOR[1], BACKGROUND_COLOR[2], BACKGROUND_COLOR[3], BACKGROUND_COLOR[4])

-- Ticks and text sit on a child frame so they draw above the status bar fill.
local overlay = CreateFrame("Frame", nil, bar)
overlay:SetAllPoints()
overlay:SetFrameLevel(bar:GetFrameLevel() + 1)

-- 1 physical pixel border just outside the bar, so the fill area is unchanged.
local borders = {}
for i = 1, 4 do
    local edge = overlay:CreateTexture(nil, "BORDER")
    edge:SetColorTexture(BORDER_COLOR[1], BORDER_COLOR[2], BORDER_COLOR[3], BORDER_COLOR[4])
    borders[i] = edge
end

local function LayoutBorder()
    local _, physicalHeight = GetPhysicalScreenSize()
    local px = 768 / physicalHeight / bar:GetEffectiveScale()
    local top, bottom, left, right = borders[1], borders[2], borders[3], borders[4]
    for _, edge in ipairs(borders) do
        edge:ClearAllPoints()
    end
    top:SetPoint("BOTTOMLEFT", bar, "TOPLEFT", -px, 0)
    top:SetPoint("BOTTOMRIGHT", bar, "TOPRIGHT", px, 0)
    top:SetHeight(px)
    bottom:SetPoint("TOPLEFT", bar, "BOTTOMLEFT", -px, 0)
    bottom:SetPoint("TOPRIGHT", bar, "BOTTOMRIGHT", px, 0)
    bottom:SetHeight(px)
    left:SetPoint("TOPRIGHT", bar, "TOPLEFT", 0, 0)
    left:SetPoint("BOTTOMRIGHT", bar, "BOTTOMLEFT", 0, 0)
    left:SetWidth(px)
    right:SetPoint("TOPLEFT", bar, "TOPRIGHT", 0, 0)
    right:SetPoint("BOTTOMLEFT", bar, "BOTTOMRIGHT", 0, 0)
    right:SetWidth(px)
end

local ticks = {}
for i in ipairs(BREAKPOINTS) do
    local tick = overlay:CreateTexture(nil, "OVERLAY")
    tick:SetColorTexture(TICK_COLOR[1], TICK_COLOR[2], TICK_COLOR[3], TICK_COLOR[4])
    tick:SetSize(TICK_WIDTH, HEIGHT)
    ticks[i] = tick
end

local valueText = overlay:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
valueText:SetPoint("RIGHT", overlay, "RIGHT", -TEXT_PADDING, 0)
valueText:SetJustifyH("RIGHT")
do
    local fontPath, _, fontFlags = valueText:GetFont()
    valueText:SetFont(fontPath, TEXT_SIZE, fontFlags)
end

-- Update ----------------------------------------------------------------------

local function IsSecret(v)
    return issecretvalue ~= nil and issecretvalue(v)
end

-- Plain max rage, or the default if it's unavailable or secret (ticks need a real number).
local function GetMaxRage()
    local max = UnitPowerMax("player", POWER_TYPE)
    if max == nil or IsSecret(max) or max <= 0 then
        return DEFAULT_MAX_RAGE
    end
    return max
end

local function LayoutTicks(maxRage)
    for i, tick in ipairs(ticks) do
        local value = BREAKPOINTS[i]
        tick:ClearAllPoints()
        if value < maxRage then
            local x = math.floor(WIDTH * value / maxRage + 0.5)
            tick:SetPoint("LEFT", overlay, "LEFT", x, 0)
            tick:Show()
        else
            tick:Hide()
        end
    end
end

local function UpdateMax()
    local maxRage = GetMaxRage()
    bar:SetMinMaxValues(0, maxRage)
    LayoutTicks(maxRage)
end

local function GetSpellNameCompat(spellID)
    if C_Spell and C_Spell.GetSpellName then
        return C_Spell.GetSpellName(spellID)
    end
    return (GetSpellInfo(spellID))
end

-- Returns stance bar index, spellID and name of the active stance, or nil if none.
-- GetShapeshiftForm() is the active stance bar row (plain in combat, per Yara-addon's notes);
-- GetShapeshiftFormID() is not used because it returns nil for warrior stances.
local function GetActiveStance()
    local index = GetShapeshiftForm()
    if not index or IsSecret(index) or index <= 0 then
        return nil
    end
    local _, _, _, spellID = GetShapeshiftFormInfo(index)
    if not spellID or IsSecret(spellID) then
        return index
    end
    return index, spellID, GetSpellNameCompat(spellID)
end

local function UpdateColor()
    local _, _, name = GetActiveStance()
    local c = (name and STANCE_COLORS[name]) or RAGE_COLOR
    bar:SetStatusBarColor(c[1], c[2], c[3])
end

local function UpdateValue()
    -- Passed straight through: StatusBar:SetValue and FontString:SetFormattedText accept secret
    -- values on clients that have them.
    local rage = UnitPower("player", POWER_TYPE)
    bar:SetValue(rage)
    valueText:SetFormattedText("%d", rage)
end

-- Events ----------------------------------------------------------------------

bar:RegisterEvent("PLAYER_ENTERING_WORLD")
bar:RegisterUnitEvent("UNIT_POWER_FREQUENT", "player")
bar:RegisterUnitEvent("UNIT_MAXPOWER", "player")
bar:RegisterEvent("UPDATE_SHAPESHIFT_FORM")
bar:RegisterEvent("UPDATE_SHAPESHIFT_FORMS")
bar:RegisterEvent("UI_SCALE_CHANGED")
bar:RegisterEvent("DISPLAY_SIZE_CHANGED")

bar:SetScript("OnEvent", function(_, event, _, powerToken)
    if event == "UI_SCALE_CHANGED" or event == "DISPLAY_SIZE_CHANGED" then
        LayoutBorder()
    elseif event == "PLAYER_ENTERING_WORLD" then
        LayoutBorder()
        UpdateMax()
        UpdateValue()
        UpdateColor()
    elseif event == "UPDATE_SHAPESHIFT_FORM" or event == "UPDATE_SHAPESHIFT_FORMS" then
        UpdateColor()
    elseif powerToken == "RAGE" then
        if event == "UNIT_MAXPOWER" then
            UpdateMax()
        end
        UpdateValue()
    end
end)

-- Slash -----------------------------------------------------------------------

function RageBar:OnSlashCommand(args)
    if args and args:lower() == "debug" then
        local value = UnitPower("player", POWER_TYPE)
        local max = UnitPowerMax("player", POWER_TYPE)
        ns:Print(("rage: %s / %s"):format(IsSecret(value) and "<secret>" or tostring(value),
            IsSecret(max) and "<secret>" or tostring(max)))
        local index, spellID, name = GetActiveStance()
        ns:Print(("stance: index %s, spellID %s, name %s -> %s"):format(tostring(index), tostring(spellID),
            tostring(name), (name and STANCE_COLORS[name]) and "stance colour" or "default colour"))
    else
        ns:Print("usage: /tui rage debug")
    end
end
