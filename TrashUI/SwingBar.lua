local _, ns = ...

-- Swing timer, a thin bar just above the rage bar (so warrior only, like the rage bar).
--
-- Main hand: the bar fills left to right until the next main-hand swing, coloured by what is
-- queued on that swing: yellow for Heroic Strike, green for Cleave, grey for nothing.
--
-- Off hand: when dual wielding, a white tick marks where on the main-hand timeline the next
-- off-hand swing lands, so the off hand swings as the fill reaches the tick. The tick is
-- hidden while that swing comes after the next main-hand swing, and disappears on its own
-- when off-hand swings stop (no off-hand weapon), so no equipment check is needed.
--
-- APIs (forever API documentation):
--   PLAYER_SWING (swingDuration, swingType)  C_SwingTimer: fires on every swing, not secret
--   C_Spell.IsCurrentSpell(spell)            true while the spell is queued on the next swing
--   CURRENT_SPELL_CAST_CHANGED               fires when a spell is queued or unqueued
--   PLAYER_ENTER_COMBAT / PLAYER_LEAVE_COMBAT  auto-attack started / stopped (debug only)
--
-- Always visible, like the default UI's swing bar.

local rageBar = ns.rageBar
if not rageBar then
    return
end

local HEIGHT = 10
local TEXTURE = "Interface\\Buttons\\WHITE8X8"
local BACKGROUND_COLOR = { 0.0, 0.0, 0.0, 0.5 }
local BORDER_COLOR = { 0.0, 0.0, 0.0, 1.0 }
local IDLE_COLOR = { 0.55, 0.55, 0.55 }
-- Spells that replace the next swing, by name (enUS; names cover every rank). Only one can
-- be queued at a time.
local QUEUED_COLORS = {
    { spell = "Heroic Strike", color = { 0.80, 0.68, 0.10 } }, -- yellow
    { spell = "Cleave",        color = { 0.20, 0.65, 0.20 } }, -- green
}
local TICK_COLOR = { 1.0, 1.0, 1.0, 1.0 }
local TICK_WIDTH = 2
local TICK_OVERHANG = 2                   -- the tick sticks out this far above and below
local LINGER = 0.5                        -- seconds an overdue off-hand swing keeps its tick

local SwingType = Enum.PlayerSwingType or { MainHand = 0, OffHand = 1, Ranged = 2 }
local IsCurrentSpell = (C_Spell and C_Spell.IsCurrentSpell) or IsCurrentSpell

local function IsSecret(v)
    return issecretvalue ~= nil and issecretvalue(v)
end

local SwingBar = ns:RegisterModule("swing", {})

-- Frame -----------------------------------------------------------------------

local bar = CreateFrame("StatusBar", "TrashUISwingBar", UIParent)
ns.swingBar = bar
bar:SetHeight(HEIGHT)
bar:SetFrameStrata(rageBar:GetFrameStrata())
bar:SetStatusBarTexture(TEXTURE)
bar:SetStatusBarColor(IDLE_COLOR[1], IDLE_COLOR[2], IDLE_COLOR[3])
bar:SetMinMaxValues(0, 1)
bar:SetValue(0)

local background = bar:CreateTexture(nil, "BACKGROUND")
background:SetAllPoints()
background:SetColorTexture(BACKGROUND_COLOR[1], BACKGROUND_COLOR[2], BACKGROUND_COLOR[3], BACKGROUND_COLOR[4])

-- Border and tick on a child frame so they draw above the fill.
local overlay = CreateFrame("Frame", nil, bar)
overlay:SetAllPoints()
overlay:SetFrameLevel(bar:GetFrameLevel() + 1)

local LayoutBorder = ns.AddPixelBorder(bar, overlay,
    BORDER_COLOR[1], BORDER_COLOR[2], BORDER_COLOR[3], BORDER_COLOR[4])

-- Sits one physical pixel above the rage bar: both bars' borders are drawn outside them, so
-- this puts the swing bar's bottom border exactly on the rage bar's top border and the two
-- read as one block divided by a single 1px line.
local function Layout()
    local px = ns.PixelSize(bar)
    bar:ClearAllPoints()
    bar:SetPoint("BOTTOMLEFT", rageBar, "TOPLEFT", 0, px)
    bar:SetPoint("BOTTOMRIGHT", rageBar, "TOPRIGHT", 0, px)
    LayoutBorder()
end
Layout()

local tick = overlay:CreateTexture(nil, "OVERLAY")
tick:SetColorTexture(TICK_COLOR[1], TICK_COLOR[2], TICK_COLOR[3], TICK_COLOR[4])
tick:SetSize(TICK_WIDTH, HEIGHT + 2 * TICK_OVERHANG)
tick:Hide()

-- State -----------------------------------------------------------------------

local autoAttacking = false
local mhStart, mhDuration                 -- last main-hand swing: time and next swing's duration
local ohStart, ohDuration
local lastEvents = {}                     -- for /tui swing debug

local function UpdateColor()
    local color = IDLE_COLOR
    if IsCurrentSpell then
        for _, entry in ipairs(QUEUED_COLORS) do
            local ok, current = pcall(IsCurrentSpell, entry.spell)
            if ok and not IsSecret(current) and current then
                color = entry.color
                break
            end
        end
    end
    bar:SetStatusBarColor(color[1], color[2], color[3])
end

local function UpdateTick(now)
    if ohStart and mhStart then
        local ohNext = ohStart + ohDuration
        if now <= ohNext + LINGER then
            local x = (ohNext - mhStart) / mhDuration
            if x >= 0 and x <= 1 then
                tick:ClearAllPoints()
                tick:SetPoint("CENTER", bar, "LEFT", x * bar:GetWidth(), 0)
                tick:Show()
                return
            end
        end
    end
    tick:Hide()
end

-- Always shown, like the default UI's swing bar: between swings it stays full (swing ready),
-- and empty until the first swing after login.
bar:SetScript("OnUpdate", function()
    local now = GetTime()
    local progress = 0
    if mhStart then
        progress = math.min((now - mhStart) / mhDuration, 1)
    end
    bar:SetValue(progress)
    UpdateTick(now)
end)

-- Events ----------------------------------------------------------------------

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("UI_SCALE_CHANGED")
events:RegisterEvent("DISPLAY_SIZE_CHANGED")
events:RegisterEvent("PLAYER_SWING")
events:RegisterEvent("PLAYER_ENTER_COMBAT")
events:RegisterEvent("PLAYER_LEAVE_COMBAT")
events:RegisterEvent("CURRENT_SPELL_CAST_CHANGED")

events:SetScript("OnEvent", function(_, event, ...)
    if event == "PLAYER_SWING" then
        local duration, swingType = ...
        lastEvents[#lastEvents + 1] = { GetTime(), duration, swingType }
        if #lastEvents > 6 then
            table.remove(lastEvents, 1)
        end
        if IsSecret(duration) or IsSecret(swingType) or not duration or duration <= 0 then
            return
        end
        if swingType == SwingType.MainHand then
            mhStart, mhDuration = GetTime(), duration
        elseif swingType == SwingType.OffHand then
            ohStart, ohDuration = GetTime(), duration
        else
            return -- ranged: not shown
        end
        UpdateColor() -- a queued Heroic Strike / Cleave is used up by the main-hand swing
    elseif event == "CURRENT_SPELL_CAST_CHANGED" then
        UpdateColor()
    elseif event == "PLAYER_ENTER_COMBAT" then
        autoAttacking = true -- only reported by /tui swing debug
        UpdateColor()
    elseif event == "PLAYER_LEAVE_COMBAT" then
        autoAttacking = false
    else -- PLAYER_ENTERING_WORLD, UI scale or display size change
        Layout()
    end
end)

-- Slash -----------------------------------------------------------------------

function SwingBar:OnSlashCommand(args)
    if args and args:lower() == "debug" then
        local function describe(v)
            return IsSecret(v) and "<secret>" or tostring(v)
        end
        ns:Print(("swing: auto-attacking %s, main hand %s, off hand %s"):format(tostring(autoAttacking),
            mhDuration and ("%.2fs"):format(mhDuration) or "none",
            ohDuration and ("%.2fs"):format(ohDuration) or "none"))
        if #lastEvents == 0 then
            ns:Print("  no PLAYER_SWING events yet")
        end
        local now = GetTime()
        for _, e in ipairs(lastEvents) do
            ns:Print(("  %.1fs ago: PLAYER_SWING duration %s, type %s"):format(now - e[1],
                describe(e[2]), describe(e[3])))
        end
        for _, entry in ipairs(QUEUED_COLORS) do
            local ok, current = pcall(IsCurrentSpell, entry.spell)
            ns:Print(("  %s queued: %s"):format(entry.spell, ok and describe(current) or "error"))
        end
    else
        ns:Print("usage: /tui swing debug")
    end
end
