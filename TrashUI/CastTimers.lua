local _, ns = ...

-- Cast timers: large icons for self-buffs that this client files as debuffs on the player
-- (Death Wish), which no aura row can show: an AuraContainer never shows the player's own
-- debuffs under any filter (Yara-addon probe round 70; EllesmereUI's ForeverLinkedAura notes
-- the same), and in combat every other aura read is refused. So an icon runs for a fixed time
-- from the cast instead.
--
-- Each class's `castTimers` section (Config\Classes\<Class>.lua) lists them:
--   { name = "Death Wish", spellIds = { 12328 }, duration = 30, glow = "autocast" }
--     name      for messages
--     spellIds  the casts that start it, and the aura it corrects itself from out of combat;
--               the first one's icon is shown
--     duration  seconds from the cast
--     glow      optional, "proc" or "autocast" (as on the aura rows) while shown
--
-- The icons sit in a row of their own just left of the left crescent, RAISE above its mid
-- height, the first one nearest the crescent. A recast while an icon is up keeps the first
-- start. Out of combat the real aura is read on UNIT_AURA, so the time is corrected, and an
-- icon whose spell didn't land (immune) goes away.
--
-- Show every icon for its duration with `/tui casttimers test` (the real aura doesn't correct
-- a test).
--
-- APIs (forever API documentation):
--   UNIT_SPELLCAST_SUCCEEDED (unit, castGUID, spellID)  spellID is plain for the player's casts
--   C_UnitAuras.GetPlayerAuraBySpellID(spellID)  AuraData; refused (secret) in combat
--   C_Spell.GetSpellTexture(spellID)

local ICON_SIZE = 64
local SPACING = 1             -- physical px between icons (1: neighbouring borders share a line)
local GAP = -10               -- px from the left crescent's outer edge (at mid height) to the icon
local RAISE = 118             -- px the row sits above the crescent's mid height
local DURATION_FONT_SIZE = 26

local entries = ns.ClassConfig("castTimers")
if not entries or #entries == 0 then
    return
end

local CastTimers = ns:RegisterModule("casttimers", {}, {
    { "test", "show every cast timer for its duration" },
})

local IsSecret = ns.IsSecret
local GetSpellTexture = C_Spell and C_Spell.GetSpellTexture
local GetPlayerAuraBySpellID = C_UnitAuras and C_UnitAuras.GetPlayerAuraBySpellID

local icons = {}   -- in config order
local bySpell = {} -- spell ID -> its icon
local borders = {} -- { texture, icon }: each icon's 1 px border, redone on scale changes

-- "10" under a minute, "2m" from a minute, rounded up (as the aura rows).
local function FormatLeft(left)
    if left >= 60 then
        return ("%dm"):format(math.ceil(left / 60))
    end
    return ("%d"):format(math.ceil(left))
end

-- Layout ---------------------------------------------------------------------------

-- The icons that are up, right to left from just left of the left crescent's outer edge, RAISE
-- above its mid height, on whole physical pixels.
local function Layout()
    local crescent = ns.dpsCrescent
    local shape = ns.CrescentShape
    local px = ns.PixelSize(UIParent)
    local function Snap(value)
        return math.floor(value / px + 0.5) * px
    end
    local x = Snap(shape.outerX * crescent:GetWidth() - GAP)
    local y = Snap(shape.innerY * crescent:GetHeight() + RAISE)
    local previous
    for _, icon in ipairs(icons) do
        if icon:IsShown() then
            icon:ClearAllPoints()
            if previous then
                icon:SetPoint("RIGHT", previous, "LEFT", -SPACING * px, 0)
            else
                icon:SetPoint("RIGHT", crescent, "BOTTOMLEFT", x, y)
            end
            previous = icon
        end
    end
end

local function LayoutBorders()
    for _, entry in ipairs(borders) do
        ns.OutlinePixel(entry[1], entry[2])
    end
    Layout()
end

-- Icons ----------------------------------------------------------------------------

local function Stop(icon)
    icon.expires, icon.castAt, icon.testing = nil, nil, nil
    icon.cooldown:Clear()
    if icon.glow then
        icon.glow:Stop()
    end
    icon:Hide()
    Layout()
end

-- Shows the icon until `expires`, the sweep over `duration`.
local function Start(icon, expires, duration)
    icon.expires = expires
    icon.cooldown:SetCooldown(expires - duration, duration)
    icon.shownText = nil
    if not icon:IsShown() then
        icon:Show()
        if icon.glow then
            icon.glow:Play()
        end
        Layout()
    end
end

local function UpdateText(icon)
    local left = icon.expires and icon.expires - GetTime()
    if not left or left <= 0 then
        Stop(icon)
        return
    end
    local text = FormatLeft(left)
    if text ~= icon.shownText then
        icon.shownText = text
        icon.text:SetText(text)
    end
end

-- Looks like the aura icons: border, icon, reverse sweep, centred time left, and the entry's
-- glow while shown.
local function CreateIcon(entry)
    local icon = CreateFrame("Frame", nil, UIParent)
    ns.SetLayer(icon)
    icon:SetSize(ICON_SIZE, ICON_SIZE)
    icon:Hide()
    icon.entry = entry

    local border = icon:CreateTexture(nil, "BACKGROUND")
    border:SetColorTexture(0, 0, 0, 1)
    ns.OutlinePixel(border, icon)
    borders[#borders + 1] = { border, icon }

    local texture = icon:CreateTexture(nil, "ARTWORK")
    texture:SetAllPoints()
    texture:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    local ok, file = pcall(GetSpellTexture, entry.spellIds[1])
    texture:SetTexture(ok and file or 134400) -- the question mark if the spell is unknown

    local cooldown = CreateFrame("Cooldown", nil, icon, "CooldownFrameTemplate")
    cooldown:SetAllPoints(texture)
    cooldown:SetDrawEdge(false)
    cooldown:SetReverse(true)
    cooldown:SetHideCountdownNumbers(true)
    icon.cooldown = cooldown

    local overlay = CreateFrame("Frame", nil, icon)
    overlay:SetAllPoints()
    overlay:SetFrameLevel(cooldown:GetFrameLevel() + 2)
    local text = overlay:CreateFontString(nil, "OVERLAY", "GameFontHighlightOutline")
    text:SetPoint("CENTER", icon, "CENTER")
    ns.SetFont(text, DURATION_FONT_SIZE)
    icon.text = text

    if entry.glow then
        icon.glow = ns.AddAuraGlow(icon, ICON_SIZE, entry.glow, cooldown:GetFrameLevel() + 1)
        if not icon.glow then
            ns:Print(("casttimers: '%s' has unknown glow '%s' (use \"proc\" or \"autocast\")")
                :format(tostring(entry.name), tostring(entry.glow)))
        end
    end

    icon:SetScript("OnUpdate", UpdateText)
    return icon
end

-- Timing ---------------------------------------------------------------------------

-- The player cast one of the timed spells: its icon runs for its duration. A recast while it is
-- up keeps the first start.
local function OnCast(spellID)
    local icon = not IsSecret(spellID) and bySpell[spellID]
    if not icon then
        return
    end
    local now = GetTime()
    if icon.expires and icon.expires > now then
        return
    end
    icon.castAt = now
    Start(icon, now + icon.entry.duration, icon.entry.duration)
end

-- Out of combat the real aura can be read: its time corrects the icon, and an icon whose aura
-- isn't there (the spell didn't land, or was removed) goes away, a second after the cast so the
-- aura has time to arrive. In combat the reads are refused, so the cast timer stands.
-- The icon's aura on the player: true and the AuraData (nil if it isn't up), or false if the
-- read was refused.
local function ReadAura(icon)
    for _, id in ipairs(icon.entry.spellIds) do
        local ok, aura = pcall(GetPlayerAuraBySpellID, id)
        if not ok or IsSecret(aura) then
            return false
        end
        if aura then
            return true, aura
        end
    end
    return true, nil
end

local function Sync()
    if InCombatLockdown() or not GetPlayerAuraBySpellID then
        return
    end
    local now = GetTime()
    for _, icon in ipairs(icons) do
        local readable, found = false, nil
        if not icon.testing then
            readable, found = ReadAura(icon)
        end
        if readable then
            local expires, duration = found and found.expirationTime, found and found.duration
            if found and not IsSecret(expires) and not IsSecret(duration)
                and type(expires) == "number" and type(duration) == "number"
                and duration > 0 and expires > now then
                -- A refreshed aura's duration is its time left: the sweep runs over the full time.
                Start(icon, expires, math.max(duration, icon.entry.duration))
            elseif not found and icon.expires and not (icon.castAt and now - icon.castAt < 1) then
                Stop(icon)
            end
        end
    end
end

local function StopAll()
    for _, icon in ipairs(icons) do
        if icon:IsShown() then
            Stop(icon)
        end
    end
end

-- Construction ---------------------------------------------------------------------

local function Build()
    for i, entry in ipairs(entries) do
        local name = tostring(entry.name or i)
        if type(entry.spellIds) ~= "table" or #entry.spellIds == 0 then
            ns:Print(("casttimers: '%s' has no spellIds, skipped"):format(name))
        elseif type(entry.duration) ~= "number" or entry.duration <= 0 then
            ns:Print(("casttimers: '%s' needs a duration in seconds, skipped"):format(name))
        else
            local icon = CreateIcon(entry)
            icons[#icons + 1] = icon
            for _, id in ipairs(entry.spellIds) do
                bySpell[id] = icon
            end
        end
    end
    LayoutBorders()
    Sync()
end

-- Events ---------------------------------------------------------------------------

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("PLAYER_REGEN_ENABLED")
events:RegisterEvent("PLAYER_DEAD")
events:RegisterEvent("UI_SCALE_CHANGED")
events:RegisterEvent("DISPLAY_SIZE_CHANGED")
events:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
events:RegisterUnitEvent("UNIT_AURA", "player")

events:SetScript("OnEvent", function(_, event, ...)
    if event == "UNIT_SPELLCAST_SUCCEEDED" then
        OnCast(select(3, ...))
    elseif event == "UNIT_AURA" or event == "PLAYER_REGEN_ENABLED"
        or event == "PLAYER_ENTERING_WORLD" then
        Sync()
    elseif event == "PLAYER_DEAD" then
        StopAll()
    elseif event == "PLAYER_LOGIN" then
        Build()
    else -- the UI scale or display size changed
        LayoutBorders()
    end
end)

function CastTimers:OnSlashCommand(args)
    if args == "test" then
        local now = GetTime()
        for _, icon in ipairs(icons) do
            icon.castAt, icon.testing = nil, true
            Start(icon, now + icon.entry.duration, icon.entry.duration)
        end
    else
        ns:Print("usage: /tui casttimers test  - show every cast timer for its duration")
    end
end
