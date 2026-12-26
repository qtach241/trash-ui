local _, ns = ...

-- Warrior rage bar: semi-transparent black background, fills left to right with current rage in
-- red, with tick marks at important rage breakpoints. Not created at all for other classes.
-- (Stance is shown by Blizzard's cooldown manager, so the bar no longer changes colour by stance.)

local _, playerClass = UnitClass("player")
if playerClass ~= "WARRIOR" then
    return
end

local WIDTH = 500
local HEIGHT = 30
local TEXTURE = "Interface\\Buttons\\WHITE8X8"
local RAGE_COLOR = { 0.70, 0.00, 0.00 } -- red, in every stance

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
-- Low enough that the swing bar and the two aura rows stacked on it end where the cast history
-- used to (the debuff row's top about 90 px below center); the history now hangs below.
bar:SetPoint("CENTER", UIParent, "CENTER", 0, -197)
ns.SetLayer(bar)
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
local LayoutBorder = ns.AddPixelBorder(bar, overlay,
    BORDER_COLOR[1], BORDER_COLOR[2], BORDER_COLOR[3], BORDER_COLOR[4])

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
bar:RegisterEvent("UI_SCALE_CHANGED")
bar:RegisterEvent("DISPLAY_SIZE_CHANGED")

bar:SetScript("OnEvent", function(_, event, _, powerToken)
    if event == "UI_SCALE_CHANGED" or event == "DISPLAY_SIZE_CHANGED" then
        LayoutBorder()
    elseif event == "PLAYER_ENTERING_WORLD" then
        LayoutBorder()
        UpdateMax()
        UpdateValue()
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
    else
        ns:Print("usage: /tui rage debug")
    end
end
