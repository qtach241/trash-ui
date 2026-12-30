local _, ns = ...

-- Player cast bar, replacing Blizzard's (PlayerCastingBarFrame, which is silenced below).
-- WIDTH wide (a bit narrower than the resource and swing bars), centered ROWS_GAP below the
-- cooldown rows under the resource bars (CAST_GAP below them without rows): the spell icon
-- on the left, then the bar in the class colour, with the spell name on the left and the
-- seconds left on the right. Channels drain right to left. A latency zone at the end of a cast
-- shows how much of it falls within your latency: the server is that far behind what you see,
-- so moving or cancelling once the fill is in the zone no longer stops the cast.
--
-- Secret values: the player's cast info is secret while spell casts are restricted, so Lua
-- never compares or does arithmetic on it. Everything goes straight to widgets instead:
--   fill       StatusBar:SetTimerDuration(UnitCastingDuration("player")): the game drives
--              the bar from the cast's duration object
--   time left  FontString:SetFormattedText("%.1f", duration:GetRemainingDuration()) each frame
--   name/icon  UnitCastingInfo's displayName / textureID into SetText / SetTexture
--   latency    a second, right-to-left StatusBar with min/max 0..duration:GetTotalDuration()
--              (secret) and value = the latency in seconds (plain): the game works out the
--              fraction. The latency is GetNetStats' world latency (what the game menu shows),
--              or the UNIT_SPELLCAST_SENT -> START gap if that is longer. On its own that gap is
--              no good: the client starts the cast bar without waiting for the server, so it
--              comes out near zero.
-- Start, stop, delay and interrupt events are paired by castBarID, which is never secret.
-- Blizzard's own bar (Blizzard_UIPanels_Game/Shared/CastingBarFrame.lua, forever branch) does
-- arithmetic on UnitCastingInfo's times, which only untainted Blizzard code may do.
--
-- Hiding Blizzard's bar: its events are unregistered, so its code never runs, and it is hidden.
-- Nothing of ours writes to its Lua fields, which would taint its code. SetUnit (the only place
-- it registers events again) is hooked to unregister them again.
--
-- APIs (forever API documentation):
--   UnitCastingInfo / UnitChannelInfo(unit)  secret when spell casts are restricted
--   UnitCastingDuration / UnitChannelDuration(unit)  duration objects
--   StatusBar:SetTimerDuration(duration, interpolation, direction)  accepts secrets
--   StatusBar:SetMinMaxValues / SetValue  accept secrets
--   LuaDurationObject:GetRemainingDuration / GetTotalDuration  secret with secret durations
--   UNIT_SPELLCAST_* (unit, castGUID, spellID[, interruptedBy], castBarID)  castBarID never secret
--   GetNetStats()  bandwidthIn, bandwidthOut, latencyHome, latencyWorld (ms), as in
--       Blizzard_MicroMenu/Mainline/MainMenuBarMicroButtons.lua

local WIDTH = 420                          -- icon and bar together, narrower than the resource bars
local HEIGHT = 30
-- From the cooldown rows' bottom line to the bar's top border. 27.5 = 33 px at 1.2 px per unit:
-- with the cast history now flush under the bar, it keeps the history where it was.
local ROWS_GAP = 27.5
local CAST_GAP = 80                        -- from the resource bars' bottom edge, without cooldown rows
local FALLBACK_Y = -307                    -- bar center without the layout anchor (where it would be)
local TEXTURE = "Interface\\Buttons\\WHITE8X8"
local BACKGROUND_COLOR = { 0, 0, 0, 0.5 }
local BORDER_COLOR = { 0, 0, 0, 1 }
local INTERRUPTED_COLOR = { 0.80, 0.10, 0.10 }
local LATENCY_COLOR = { 1, 0.15, 0.15, 0.55 }
local SPARK_COLOR = { 1, 1, 1, 0.9 }
local SPARK_WIDTH = 2
local TEXT_SIZE = 14
local TEXT_PADDING = 6
local MAX_LATENCY = 1                      -- s; longer SENT -> START gaps aren't latency
local FINISH_HOLD = 0                      -- s the finished bar stays before fading
local FINISH_FADE = 0.25
local INTERRUPT_HOLD = 0.3
local INTERRUPT_FADE = 0.3
-- s after a cast stops in which an INTERRUPTED / FAILED for it still counts. Later ones are
-- ignored: the API docs don't say whether castBarID is unique per cast, and a failed press
-- reusing the ID must not turn a finished cast red.
local LATE_INTERRUPT = 0.2
-- Interrupt shake, as Blizzard's (InterruptShakeAnim in
-- Blizzard_UIPanels_Game/Mainline/CastingBarFrame.xml, forever branch): after SHAKE_DELAY, a
-- jump to each point of SHAKE_PATH (x, y in UI units, y up), SHAKE_STEP s apart, ending back
-- in place. Blizzard's offsets are scaled by SHAKE_SCALE for a bar this much wider. Plays only
-- while the ShakeStrengthUI setting is above 0, as Blizzard's does.
local SHAKE_DELAY = 0.1
local SHAKE_STEP = 0.05
local SHAKE_PATH = { { -1, 1 }, { 0, -1 }, { 1, 1 }, { 0, 0 } }
local SHAKE_SCALE = 2
local PREVIEW_CAST = 2.5                   -- s, the preview's looping fake cast
local PREVIEW_LATENCY = 0.12
local HIDE_BLIZZARD_BAR = true

local playerClass = ns.playerClass
local classColor = (C_ClassColor and C_ClassColor.GetClassColor(playerClass))
    or (RAID_CLASS_COLORS and RAID_CLASS_COLORS[playerClass])
    or { r = 1, g = 0.7, b = 0 }

local ELAPSED = Enum.StatusBarTimerDirection and Enum.StatusBarTimerDirection.ElapsedTime or 0
local REMAINING = Enum.StatusBarTimerDirection and Enum.StatusBarTimerDirection.RemainingTime or 1
local IMMEDIATE = Enum.StatusBarInterpolation and Enum.StatusBarInterpolation.Immediate or 0

-- Roboto Condensed Bold (Media\Fonts), as the unit frames use, keeping the template's outline;
-- the template's own font if the file can't be loaded.
local FONT = "Interface\\AddOns\\TrashUI\\Media\\Fonts\\RobotoCondensed-Bold.ttf"

local function SetFontSize(fontString, size)
    local path, _, flags = fontString:GetFont()
    if not fontString:SetFont(FONT, size, flags) then
        fontString:SetFont(path, size, flags)
    end
end

-- Frames ------------------------------------------------------------------------------

-- Container: icon and bar, with one 1 px border around both.
local frame = CreateFrame("Frame", "TrashUICastBar", UIParent)
frame:SetSize(WIDTH, HEIGHT)
ns.SetLayer(frame)
frame:Hide()
ns.castBar = frame

local icon = frame:CreateTexture(nil, "ARTWORK")
icon:SetPoint("TOPLEFT")
icon:SetSize(HEIGHT, HEIGHT)
icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)  -- trim the icon's built-in border

local bar = CreateFrame("StatusBar", nil, frame)
bar:SetPoint("TOPRIGHT")
bar:SetPoint("BOTTOMRIGHT")
bar:SetStatusBarTexture(TEXTURE)
bar:SetStatusBarColor(classColor.r, classColor.g, classColor.b)
bar:SetMinMaxValues(0, 1)
bar:SetValue(0)

local background = bar:CreateTexture(nil, "BACKGROUND")
background:SetAllPoints()
background:SetColorTexture(BACKGROUND_COLOR[1], BACKGROUND_COLOR[2], BACKGROUND_COLOR[3],
    BACKGROUND_COLOR[4])

-- Latency zone: fills from the right, above the cast fill.
local latency = CreateFrame("StatusBar", nil, bar)
latency:SetAllPoints()
latency:SetFrameLevel(bar:GetFrameLevel() + 1)
latency:SetStatusBarTexture(TEXTURE)
latency:SetStatusBarColor(LATENCY_COLOR[1], LATENCY_COLOR[2], LATENCY_COLOR[3], LATENCY_COLOR[4])
latency:SetReverseFill(true)
latency:SetMinMaxValues(0, 1)
latency:SetValue(0)

-- Finished / interrupted: a full-width fill over the bar (a timer bar can't be told to stop).
local overlay = CreateFrame("Frame", nil, frame)
overlay:SetAllPoints()
overlay:SetFrameLevel(latency:GetFrameLevel() + 1)

local finishFill = overlay:CreateTexture(nil, "BACKGROUND")
finishFill:SetAllPoints(bar)
finishFill:SetColorTexture(1, 1, 1, 1)
finishFill:Hide()

local spark = overlay:CreateTexture(nil, "ARTWORK")
spark:SetColorTexture(SPARK_COLOR[1], SPARK_COLOR[2], SPARK_COLOR[3], SPARK_COLOR[4])
spark:SetBlendMode("ADD")
spark:SetWidth(SPARK_WIDTH)
spark:SetPoint("TOP", bar:GetStatusBarTexture(), "TOPRIGHT")
spark:SetPoint("BOTTOM", bar:GetStatusBarTexture(), "BOTTOMRIGHT")

local LayoutBorder = ns.AddPixelBorder(frame, overlay,
    BORDER_COLOR[1], BORDER_COLOR[2], BORDER_COLOR[3], BORDER_COLOR[4])

local divider = overlay:CreateTexture(nil, "BORDER")
divider:SetColorTexture(BORDER_COLOR[1], BORDER_COLOR[2], BORDER_COLOR[3], BORDER_COLOR[4])

local timeText = overlay:CreateFontString(nil, "OVERLAY", "GameFontHighlightOutline")
timeText:SetPoint("RIGHT", bar, "RIGHT", -TEXT_PADDING, 0)
timeText:SetJustifyH("RIGHT")
SetFontSize(timeText, TEXT_SIZE)

local nameText = overlay:CreateFontString(nil, "OVERLAY", "GameFontHighlightOutline")
nameText:SetPoint("LEFT", bar, "LEFT", TEXT_PADDING, 0)
nameText:SetPoint("RIGHT", timeText, "LEFT", -TEXT_PADDING, 0)
nameText:SetJustifyH("LEFT")
nameText:SetWordWrap(false)
SetFontSize(nameText, TEXT_SIZE)

-- Translations in one group add up, so each moves from the previous point to the next.
local shake = frame:CreateAnimationGroup()
do
    local lastX, lastY = 0, 0
    for i, point in ipairs(SHAKE_PATH) do
        local x, y = point[1] * SHAKE_SCALE, point[2] * SHAKE_SCALE
        local step = shake:CreateAnimation("Translation")
        step:SetOrder(i)
        step:SetDuration(0)
        step:SetStartDelay(i == 1 and SHAKE_DELAY or SHAKE_STEP)
        step:SetOffset(x - lastX, y - lastY)
        lastX, lastY = x, y
    end
end

local function PlayShake()
    local strength = tonumber(GetCVar("ShakeStrengthUI"))
    if strength == nil or strength > 0 then
        shake:Stop()
        shake:Play()
    end
end

local fade = frame:CreateAnimationGroup()
local fadeOut = fade:CreateAnimation("Alpha")
fadeOut:SetFromAlpha(1)
fadeOut:SetToAlpha(0)
fade:SetScript("OnFinished", function()
    frame:Hide()
end)

local function Layout()
    local px = ns.PixelSize(frame)
    local function Snap(value)
        return math.floor(value / px + 0.5) * px
    end
    -- The bar starts one physical pixel right of the icon; that pixel is the shared divider.
    bar:SetPoint("TOPLEFT", icon, "TOPRIGHT", px, 0)
    divider:ClearAllPoints()
    divider:SetPoint("TOPLEFT", icon, "TOPRIGHT")
    divider:SetPoint("BOTTOMLEFT", icon, "BOTTOMRIGHT")
    divider:SetWidth(px)
    frame:ClearAllPoints()
    local depth = ns.cooldownRowsDepth     -- set by CooldownRows.lua, 0 without rows
    local anchor = ns.layoutAnchor          -- the resource bars' block (ResourceBars.lua)
    if anchor and depth and depth > 0 then
        -- The bar's 1 px top border (just outside it) starts ROWS_GAP below the rows.
        frame:SetPoint("TOP", anchor, "BOTTOM", 0, -(depth + Snap(ROWS_GAP) + px))
    elseif anchor then
        frame:SetPoint("TOP", anchor, "BOTTOM", 0, -Snap(CAST_GAP))
    else
        frame:SetPoint("CENTER", UIParent, "CENTER", 0, FALLBACK_Y)
    end
    LayoutBorder()
end
ns.LayoutCastBar = Layout                  -- the cooldown rows call this after their layout

-- Blizzard's bar ------------------------------------------------------------------------

local function SilenceBlizzardBar()
    local blizzard = PlayerCastingBarFrame
    if not (HIDE_BLIZZARD_BAR and blizzard) then
        return
    end
    blizzard:UnregisterAllEvents()
    blizzard:Hide()
end

if HIDE_BLIZZARD_BAR and PlayerCastingBarFrame and PlayerCastingBarFrame.SetUnit then
    hooksecurefunc(PlayerCastingBarFrame, "SetUnit", SilenceBlizzardBar)
end

-- Cast state ----------------------------------------------------------------------------

local cast                                 -- { castBarID, channel, duration, state }
local sentTime                             -- GetTime() of the last UNIT_SPELLCAST_SENT
local preview = false
local previewStart = 0
local lastLatency, lastGap, lastWorld       -- s, for /tui castbar debug
local endTimer                             -- hides the frame if the fade never finishes

-- World latency in seconds, or nil.
local function WorldLatency()
    if not GetNetStats then
        return nil
    end
    local ok, _, _, _, world = pcall(GetNetStats)
    if ok and type(world) == "number" and world > 0 then
        return world / 1000
    end
end

local function ShowLatency(duration, channel)
    local gap = sentTime and (GetTime() - sentTime) or nil
    sentTime = nil
    if gap and gap > MAX_LATENCY then
        gap = nil
    end
    local world = WorldLatency()
    local lag = math.max(gap or 0, world or 0)
    lastGap, lastWorld, lastLatency = gap, world, lag
    if channel or lag <= 0 then
        latency:Hide()
        return
    end
    local ok = pcall(latency.SetMinMaxValues, latency, 0, duration:GetTotalDuration())
    if ok then
        latency:SetValue(lag)
        latency:Show()
    else
        latency:Hide()
    end
end

-- Runs the bar from a duration object. The range is set to the cast's length too (the timer
-- sets the value to the elapsed or remaining seconds); both calls accept secret values.
local function SetTimer(duration, channel)
    pcall(bar.SetMinMaxValues, bar, 0, duration:GetTotalDuration())
    bar:SetTimerDuration(duration, IMMEDIATE, channel and REMAINING or ELAPSED)
end

local function StartCast(castBarID, channel)
    -- The info may be secret: never tested, only counted (no cast returns nothing) and passed
    -- on to widgets.
    local GetInfo = channel and UnitChannelInfo or UnitCastingInfo
    if select("#", GetInfo("player")) == 0 then
        return
    end
    local _, displayName, texture = GetInfo("player")
    local GetDuration = channel and UnitChannelDuration or UnitCastingDuration
    local ok, duration = false, nil
    if GetDuration then
        ok, duration = pcall(GetDuration, "player")
    end
    if not (ok and duration) then
        return
    end

    cast = { castBarID = castBarID, channel = channel, duration = duration, state = "casting" }
    if endTimer then
        endTimer:Cancel()
        endTimer = nil
    end
    fade:Stop()
    shake:Stop()
    frame:SetAlpha(1)
    finishFill:Hide()
    bar:GetStatusBarTexture():SetAlpha(1)
    spark:Show()
    timeText:SetText("")
    nameText:SetText(displayName)
    icon:SetTexture(texture)
    SetTimer(duration, channel)
    ShowLatency(duration, channel)
    frame:Show()
end

-- Pushback on a cast, or a channel's end moving: new duration object.
local function UpdateCast(castBarID)
    if not (cast and cast.state == "casting" and cast.castBarID == castBarID) then
        return
    end
    local GetDuration = cast.channel and UnitChannelDuration or UnitCastingDuration
    local ok, duration = pcall(GetDuration, "player")
    if ok and duration then
        cast.duration = duration
        SetTimer(duration, cast.channel)
        if latency:IsShown() then
            pcall(latency.SetMinMaxValues, latency, 0, duration:GetTotalDuration())
        end
    end
end

local function EndCast(color, text, hold, fadeTime)
    spark:Hide()
    latency:Hide()
    -- The timer keeps the fill moving to the cast's planned end: keep it out of sight.
    bar:GetStatusBarTexture():SetAlpha(0)
    finishFill:SetVertexColor(color[1] or color.r, color[2] or color.g, color[3] or color.b)
    finishFill:Show()
    timeText:SetText("")
    if text then
        nameText:SetText(text)
    end
    fadeOut:SetStartDelay(hold)
    fadeOut:SetDuration(fadeTime)
    fade:Stop()
    fade:Play()
    if endTimer then
        endTimer:Cancel()
    end
    endTimer = C_Timer.NewTimer(hold + fadeTime + 0.1, function()
        endTimer = nil
        if not (cast and cast.state == "casting") then
            frame:Hide()
        end
    end)
end

-- A cast or channel ended normally (STOP / CHANNEL_STOP), unless it was interrupted first.
local function StopCast(castBarID)
    if not (cast and cast.castBarID == castBarID and cast.state == "casting") then
        return
    end
    cast.state = "done"
    cast.ended = GetTime()
    if cast.channel then
        EndCast(classColor, nil, 0, FINISH_FADE)
        finishFill:Hide()                  -- a finished channel is empty
    else
        EndCast(classColor, nil, FINISH_HOLD, FINISH_FADE)
    end
end

-- Interrupted or failed: may come before or just after STOP for the same cast.
local function InterruptCast(castBarID, text)
    if not (cast and cast.castBarID == castBarID) then
        return
    end
    local late = cast.state == "done" and GetTime() - cast.ended < LATE_INTERRUPT
    if not (cast.state == "casting" or late) then
        return
    end
    cast.state = "interrupted"
    EndCast(INTERRUPTED_COLOR, text, INTERRUPT_HOLD, INTERRUPT_FADE)
    PlayShake()
end

frame:SetScript("OnUpdate", function()
    if preview then
        local elapsed = (GetTime() - previewStart) % PREVIEW_CAST
        bar:SetValue(elapsed)
        timeText:SetFormattedText("%.1f", PREVIEW_CAST - elapsed)
        return
    end
    if cast and cast.state == "casting" then
        local ok, remaining = pcall(cast.duration.GetRemainingDuration, cast.duration)
        if ok then
            timeText:SetFormattedText("%.1f", remaining)
        end
    end
end)

-- Events --------------------------------------------------------------------------------

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("UI_SCALE_CHANGED")
events:RegisterEvent("DISPLAY_SIZE_CHANGED")
for _, event in ipairs({
    "UNIT_SPELLCAST_SENT", "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_STOP",
    "UNIT_SPELLCAST_FAILED", "UNIT_SPELLCAST_INTERRUPTED", "UNIT_SPELLCAST_DELAYED",
    "UNIT_SPELLCAST_CHANNEL_START", "UNIT_SPELLCAST_CHANNEL_UPDATE", "UNIT_SPELLCAST_CHANNEL_STOP",
}) do
    events:RegisterUnitEvent(event, "player")
end

events:SetScript("OnEvent", function(_, event, ...)
    if event == "PLAYER_ENTERING_WORLD" or event == "UI_SCALE_CHANGED"
        or event == "DISPLAY_SIZE_CHANGED" then
        Layout()
        if event == "PLAYER_ENTERING_WORLD" then
            SilenceBlizzardBar()
        end
        return
    end
    if preview then
        return
    end
    if event == "UNIT_SPELLCAST_SENT" then
        sentTime = GetTime()
        return
    end
    -- castBarID is the 5th argument after interruptedBy, otherwise the 4th.
    local castBarID
    if event == "UNIT_SPELLCAST_INTERRUPTED" or event == "UNIT_SPELLCAST_CHANNEL_STOP" then
        castBarID = select(5, ...)
    else
        castBarID = select(4, ...)
    end
    if event == "UNIT_SPELLCAST_START" then
        StartCast(castBarID, false)
    elseif event == "UNIT_SPELLCAST_CHANNEL_START" then
        StartCast(castBarID, true)
    elseif event == "UNIT_SPELLCAST_DELAYED" or event == "UNIT_SPELLCAST_CHANNEL_UPDATE" then
        UpdateCast(castBarID)
    elseif event == "UNIT_SPELLCAST_STOP" or event == "UNIT_SPELLCAST_CHANNEL_STOP" then
        StopCast(castBarID)
    elseif event == "UNIT_SPELLCAST_INTERRUPTED" then
        InterruptCast(castBarID, INTERRUPTED)
    elseif event == "UNIT_SPELLCAST_FAILED" then
        InterruptCast(castBarID, FAILED)
    end
end)

-- Slash -------------------------------------------------------------------------------

local CastBar = ns:RegisterModule("castbar", {}, {
    { "preview", "toggle a looping sample cast on the cast bar" },
    { "debug", "print the cast bar state and last latency" },
})

function CastBar:OnSlashCommand(args)
    args = args and args:lower() or ""
    if args == "preview" then
        preview = not preview
        ns:Print("castbar preview " .. (preview and "on" or "off"))
        cast = nil
        fade:Stop()
        frame:SetAlpha(1)
        finishFill:Hide()
        if preview then
            previewStart = GetTime()
            bar:SetMinMaxValues(0, PREVIEW_CAST)
            bar:GetStatusBarTexture():SetAlpha(1)
            latency:SetMinMaxValues(0, PREVIEW_CAST)
            latency:SetValue(WorldLatency() or PREVIEW_LATENCY)
            latency:Show()
            spark:Show()
            nameText:SetText("Preview Spell")
            icon:SetTexture(136243)        -- the generic engineering icon
            frame:Show()
        else
            frame:Hide()
        end
    elseif args == "debug" then
        local function Ms(s)
            return s and ("%d ms"):format(s * 1000) or "none"
        end
        ns:Print(("castbar: shown %s, alpha %.2f, fading %s, cast %s"):format(
            tostring(frame:IsShown()), frame:GetAlpha(), tostring(fade:IsPlaying()),
            cast and (cast.state .. (cast.channel and " (channel)" or "")
                .. " castBar " .. tostring(cast.castBarID)) or "none"))
        ns:Print(("  parts shown: fill %s, finish %s, latency %s, spark %s"):format(
            tostring(bar:GetStatusBarTexture():GetAlpha() > 0), tostring(finishFill:IsShown()),
            tostring(latency:IsShown()), tostring(spark:IsShown())))
        ns:Print(("  latency: used %s (world %s, sent->start %s), world now %s"):format(
            Ms(lastLatency), Ms(lastWorld), Ms(lastGap), Ms(WorldLatency())))
        local blizzard = PlayerCastingBarFrame
        ns:Print(("  Blizzard bar: %s, shown %s, alpha %s"):format(
            blizzard and "present" or "missing",
            tostring(blizzard and blizzard:IsShown()),
            blizzard and ("%.2f"):format(blizzard:GetAlpha()) or "-"))
    else
        ns:Print("usage: /tui castbar preview | debug")
    end
end

-- Silence Blizzard's bar right away too, in case it already registered its events.
SilenceBlizzardBar()