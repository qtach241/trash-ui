local _, ns = ...

-- Resource bars and the layout anchor.
--
-- ns.layoutAnchor is an invisible frame every class gets, where the rage bar always was
-- (BAR_WIDTH wide, its top fixed at ANCHOR_TOP). The class's resource bars (Config\Bars.lua)
-- fill it top to bottom, sharing 1 px border lines like the swing bar and the rage bar always
-- did; with no bars it keeps one EMPTY_HEIGHT slot. The rest of the UI hangs off it: the swing
-- bar and aura rows above its top, the cooldown rows and cast bar below its bottom. So a class
-- without a rage bar keeps the same layout.
--
-- Each bar shows one power type, filling left to right, with the current value on the right
-- and a tick at each configured breakpoint below the bar's max.
--
-- APIs (forever API documentation): UnitPower / UnitPowerMax (values may be secret: they only
-- go to the StatusBar and the font string, which accept them), UNIT_POWER_FREQUENT and
-- UNIT_MAXPOWER (unit, powerType token).

local BAR_WIDTH = 500
local DEFAULT_HEIGHT = 30
local EMPTY_HEIGHT = 30
-- The anchor's top edge, below the screen center: the rage bar's old place (centered 197 below,
-- 30 tall), low enough that the swing bar and the two aura rows above it end about 90 px below
-- center, with the cast history hanging below.
local ANCHOR_TOP = -182
local TEXT_PADDING = 4
local TEXT_SIZE = 14 -- GameFontHighlight default is 12
local TICK_COLOR = { 1.0, 1.0, 1.0, 0.8 }
local TICK_WIDTH = 1
local DEFAULT_MAX = 100

-- What each bar name shows: its power type, the UNIT_POWER token, and the default colour.
local POWERS = {
    rage   = { type = Enum.PowerType.Rage,   token = "RAGE",   color = { 0.70, 0.00, 0.00 } },
    energy = { type = Enum.PowerType.Energy, token = "ENERGY", color = { 0.85, 0.75, 0.10 } },
    mana   = { type = Enum.PowerType.Mana,   token = "MANA",   color = { 0.10, 0.35, 0.85 } },
}

local config = ns.BarConfig
local _, playerClass = UnitClass("player")
local classConfig = config and config.classes and config.classes[playerClass] or {}
local resources = classConfig.resources or {}

local ResourceBars = ns:RegisterModule("resources", {})

local function IsSecret(v)
    return issecretvalue ~= nil and issecretvalue(v)
end

-- Anchor ----------------------------------------------------------------------

local anchor = CreateFrame("Frame", "TrashUILayoutAnchor", UIParent)
anchor:SetWidth(BAR_WIDTH)
anchor:SetHeight(EMPTY_HEIGHT)
anchor:SetPoint("TOP", UIParent, "CENTER", 0, ANCHOR_TOP)
ns.layoutAnchor = anchor

-- Bars ------------------------------------------------------------------------

local bars = {}

local function CreateResourceBar(name)
    local power = POWERS[name]
    if not power then
        ns:Print(("bars: unknown resource bar %q"):format(tostring(name)))
        return nil
    end
    local settings = resources[name] or {}
    local height = settings.height or DEFAULT_HEIGHT
    local frame, overlay, layoutBorder = ns.CreateBar(
        "TrashUI" .. name:gsub("^%l", string.upper) .. "Bar", UIParent, height,
        settings.color or power.color)
    frame:SetWidth(BAR_WIDTH)

    local entry = {
        name = name,
        power = power,
        frame = frame,
        height = height,
        breakpoints = settings.ticks or {},
        ticks = {},
        layoutBorder = layoutBorder,
    }
    for i in ipairs(entry.breakpoints) do
        local tick = overlay:CreateTexture(nil, "OVERLAY")
        tick:SetColorTexture(TICK_COLOR[1], TICK_COLOR[2], TICK_COLOR[3], TICK_COLOR[4])
        tick:SetSize(TICK_WIDTH, height)
        entry.ticks[i] = tick
    end
    entry.overlay = overlay

    local text = overlay:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    text:SetPoint("RIGHT", overlay, "RIGHT", -TEXT_PADDING, 0)
    text:SetJustifyH("RIGHT")
    local fontPath, _, fontFlags = text:GetFont()
    text:SetFont(fontPath, TEXT_SIZE, fontFlags)
    entry.text = text
    return entry
end

for _, name in ipairs(classConfig.bars or {}) do
    local entry = CreateResourceBar(name)
    if entry then
        bars[#bars + 1] = entry
    end
end

-- Plain max, or the default if it's unavailable or secret (ticks need a real number).
local function GetMax(entry)
    local max = UnitPowerMax("player", entry.power.type)
    if max == nil or IsSecret(max) or max <= 0 then
        return DEFAULT_MAX
    end
    return max
end

local function LayoutTicks(entry, max)
    for i, tick in ipairs(entry.ticks) do
        local value = entry.breakpoints[i]
        tick:ClearAllPoints()
        if value < max then
            tick:SetPoint("LEFT", entry.overlay, "LEFT", math.floor(BAR_WIDTH * value / max + 0.5), 0)
            tick:Show()
        else
            tick:Hide()
        end
    end
end

local function UpdateMax(entry)
    local max = GetMax(entry)
    entry.frame:SetMinMaxValues(0, max)
    LayoutTicks(entry, max)
end

local function UpdateValue(entry)
    -- Passed straight through: StatusBar:SetValue and FontString:SetFormattedText accept secret
    -- values on clients that have them.
    local value = UnitPower("player", entry.power.type)
    entry.frame:SetValue(value)
    entry.text:SetFormattedText("%d", value)
end

-- Stacks the bars down from the anchor's top: each bar's top border shares the line of the
-- bar above's bottom border, one physical pixel apart. The anchor is sized to the block.
local function Layout()
    local px = ns.PixelSize(anchor)
    local y = 0
    for i, entry in ipairs(bars) do
        if i > 1 then
            y = y - px
        end
        entry.frame:ClearAllPoints()
        entry.frame:SetPoint("TOP", anchor, "TOP", 0, y)
        entry.layoutBorder()
        y = y - entry.height
    end
    anchor:SetHeight(#bars > 0 and -y or EMPTY_HEIGHT)
end
Layout()

-- Events ----------------------------------------------------------------------

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("UI_SCALE_CHANGED")
events:RegisterEvent("DISPLAY_SIZE_CHANGED")
if #bars > 0 then
    events:RegisterUnitEvent("UNIT_POWER_FREQUENT", "player")
    events:RegisterUnitEvent("UNIT_MAXPOWER", "player")
end

events:SetScript("OnEvent", function(_, event, _, powerToken)
    if event == "UI_SCALE_CHANGED" or event == "DISPLAY_SIZE_CHANGED" then
        Layout()
    elseif event == "PLAYER_ENTERING_WORLD" then
        Layout()
        for _, entry in ipairs(bars) do
            UpdateMax(entry)
            UpdateValue(entry)
        end
    else
        for _, entry in ipairs(bars) do
            if entry.power.token == powerToken then
                if event == "UNIT_MAXPOWER" then
                    UpdateMax(entry)
                end
                UpdateValue(entry)
            end
        end
    end
end)

-- Slash -----------------------------------------------------------------------

function ResourceBars:OnSlashCommand(args)
    if args and args:lower() == "debug" then
        if #bars == 0 then
            ns:Print(("resources: no bars configured for %s"):format(tostring(playerClass)))
        end
        for _, entry in ipairs(bars) do
            local value = UnitPower("player", entry.power.type)
            local max = UnitPowerMax("player", entry.power.type)
            ns:Print(("%s: %s / %s"):format(entry.name,
                IsSecret(value) and "<secret>" or tostring(value),
                IsSecret(max) and "<secret>" or tostring(max)))
        end
    else
        ns:Print("usage: /tui resources debug")
    end
end
