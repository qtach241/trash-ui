local _, ns = ...

-- Slam icon (warrior only): the Slam icon, right above the melee range indicator, shown in
-- combat. While Slam is on its own cooldown the icon is desaturated, with a cooldown sweep
-- and the seconds left, so you can see Slam coming and get ready for it. When Slam comes off
-- cooldown the icon turns to full colour, drops in with a jolt and gets an action button proc
-- glow, meaning stand still and Slam (a 1 s cast you'd interrupt by moving).
--
-- Cooldown state, as Blizzard's cooldown manager decides it
-- (CooldownViewerCooldownItemMixin:CheckCacheCooldownValuesFromSpellCooldown, forever
-- branch): Slam is on its actual cooldown when its cooldown is active and that is not just the
-- global cooldown. C_Spell.GetSpellCooldown's isActive and isOnGCD are never secret, so Lua
-- reads them directly; isOnGCD is only trustworthy on SPELL_UPDATE_COOLDOWN, so the state is
-- worked out there. The end of the cooldown is seen three ways, whichever comes first: the
-- sweep's OnCooldownDone, isActive turning false (polled), or the next SPELL_UPDATE_COOLDOWN.
-- The sweep and its countdown numbers are drawn by the game from a duration object that
-- leaves out the GCD, so they work while the timings are secret.
--
-- Entrance ("impact"): the icon drops in from twice its size, then jolts around a fixed,
-- random-looking criss-cross path in x and y and settles. It plays when Slam comes off
-- cooldown in combat, and on entering combat with Slam ready.
--
-- Countdown: in combat, a voice counts down the last seconds of Slam's cooldown ("3", "2",
-- "1"), so you can line up the cast. Each number is a recorded clip, COUNTDOWN_FILES/<n>.ogg,
-- played on the sound effects channel; a number without a clip that plays is spoken by
-- text-to-speech instead. The time left is secret in combat, so it is timed here instead:
-- Slam's cooldown is a fixed SLAM_COOLDOWN s, and the moment it starts is seen (isActive and
-- not isOnGCD, both NeverSecret, on SPELL_UPDATE_COOLDOWN), so timers of our own play each
-- number SLAM_COOLDOWN - n s later. The cooldown ending early (a reset) cancels them.
--
-- APIs (forever API documentation):
--   C_Spell.GetSpellCooldown(spell)  isActive / isOnGCD NeverSecret
--   C_Spell.GetSpellCooldownDuration(spell, ignoreGCD)  duration object for the cooldown
--   Cooldown:SetCooldownFromDurationObject(duration)  sweep and countdown from a secret duration
--   Cooldown:SetCountdownFont(font)  as the cooldown manager's Essential icons
--   C_Spell.GetSpellTexture(spell)  the icon
--   AnimationGroup / Scale (SetScaleFrom / SetScaleTo) / Translation (SetOffset)  the entrance
--   C_VoiceChat.GetTtsVoices()  the installed voices ({ voiceID, name })
--   PlaySoundFile(path, channel)  the countdown clips; returns willPlay (a legacy global, not
--     in the generated documentation; BugSack and ThreatClassic2 use it on _forever_)
--   C_VoiceChat.SpeakText(voiceID, text, rate, volume, overlap)  the spoken fallback
-- Improved Slam on _forever_: 1 s cast, doesn't reset the swing, 10 s cooldown.

local _, playerClass = UnitClass("player")
if playerClass ~= "WARRIOR" then
    return
end

local SLAM = "Slam"                       -- by name (enUS), so whichever rank is known is used
local SLAM_IDS = { 1464, 11604, 11605, 1240193 } -- every rank (Yara's forever bindings)
local SLAM_ICON = 132340                  -- fallback icon file ID
local SIZE = 72
-- From the melee range indicator's top to the icon's bottom: 129 units, 155 physical px at
-- 1.2 px per unit (was 4 units, before the icon moved 150 px up).
local GAP = 129
local COOLDOWN_ALPHA = 0.4                -- the icon's opacity while Slam is on cooldown
local BORDER_COLOR = { 0, 0, 0, 1 }
local GLOW_ATLAS = "UI-HUD-ActionBar-Proc-Loop-Flipbook"
local GLOW_SCALE = 1.4                    -- glow size relative to the icon, as on action buttons
local COUNTDOWN_FONT = "GameFontHighlightHugeOutline" -- the cooldown manager's Essential icons
local UPDATE_INTERVAL = 0.05
-- Entrance: drop from DROP_SCALE to full size over DROP_TIME (speeding up), then jolt
-- through JOLT_PATH (x, y offsets in px from the icon's place, y up) and back to the center,
-- JOLT_STEP s per move. The path was picked from generated candidates: each jolt crosses near
-- the center at an uneven angle and the turn direction keeps changing, so it criss-crosses
-- the whole 24 x 24 px square instead of circling, shrinking as it settles.
local DROP_SCALE = 2
local DROP_TIME = 0.15
local JOLT_PATH = {
    { -9, 1 }, { 7, -7 }, { -8, 10 }, { 10, 0 }, { -8, -10 },
    { 9, 7 }, { -7, -4 }, { 1, 6 }, { 4, -4 }, { 0, 2 },
}
local JOLT_STEP = 0.04
local PREVIEW_REPLAY = 5                  -- preview replays the shake every this many s
local SLAM_COOLDOWN = 10                  -- s, Improved Slam's cooldown on _forever_
local COUNTDOWN_ENABLED = true
local COUNTDOWN_FROM = 3                  -- counts COUNTDOWN_FROM .. 1, one a second, to ready
local COUNTDOWN_FILES = "Interface\\AddOns\\TrashUI\\Media\\Countdown\\" -- <n>.ogg in here
local COUNTDOWN_CHANNEL = "SFX"
local COUNTDOWN_VOICE = "Zira"            -- fallback: part of the voice's name; else the first
local COUNTDOWN_RATE = 2                  -- speech rate, -10 (slow) .. 10 (fast)
local COUNTDOWN_VOLUME = 100              -- 0 .. 100

local GetCooldown = C_Spell and C_Spell.GetSpellCooldown
local GetCooldownDuration = C_Spell and C_Spell.GetSpellCooldownDuration
local GetTtsVoices = C_VoiceChat and C_VoiceChat.GetTtsVoices
local SpeakText = C_VoiceChat and C_VoiceChat.SpeakText
local PlayFile = PlaySoundFile

-- Frame ---------------------------------------------------------------------------

local frame = CreateFrame("Frame", "TrashUISlamIcon", UIParent)
frame:SetSize(SIZE, SIZE)
ns.SetLayer(frame)
frame:Hide()

local icon = frame:CreateTexture(nil, "ARTWORK")
icon:SetAllPoints()
icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)  -- trim the icon's built-in border

local LayoutBorder = ns.AddPixelBorder(frame, frame,
    BORDER_COLOR[1], BORDER_COLOR[2], BORDER_COLOR[3], BORDER_COLOR[4])

-- Cooldown sweep and countdown numbers.
local cooldown = CreateFrame("Cooldown", nil, frame, "CooldownFrameTemplate")
cooldown:SetAllPoints(icon)
cooldown:SetDrawEdge(false)
cooldown:SetDrawBling(false)              -- the entrance marks the end instead
cooldown:SetHideCountdownNumbers(false)
pcall(cooldown.SetCountdownFont, cooldown, COUNTDOWN_FONT)

-- Proc glow: the looping part of ActionButtonSpellAlertTemplate (Blizzard_ActionBar,
-- forever branch), a 6x5, 30-frame flipbook, as in AuraGroups.lua. The texture rests at
-- alpha 0 (a still flipbook shows the whole sprite sheet); the loop's first step raises it.
-- Shown only while Slam is ready.
local glowHolder = CreateFrame("Frame", nil, frame)
glowHolder:SetSize(SIZE * GLOW_SCALE, SIZE * GLOW_SCALE)
glowHolder:SetPoint("CENTER")
glowHolder:SetFrameLevel(frame:GetFrameLevel() + 5)
glowHolder:Hide()

local glow = glowHolder:CreateTexture(nil, "ARTWORK")
glow:SetAtlas(GLOW_ATLAS)
glow:SetAllPoints()
glow:SetAlpha(0)

local glowLoop = glow:CreateAnimationGroup()
glowLoop:SetLooping("REPEAT")
local glowShow = glowLoop:CreateAnimation("Alpha")
glowShow:SetFromAlpha(1)
glowShow:SetToAlpha(1)
glowShow:SetDuration(0.001)
glowShow:SetOrder(1)
local glowFlip = glowLoop:CreateAnimation("FlipBook")
glowFlip:SetFlipBookRows(6)
glowFlip:SetFlipBookColumns(5)
glowFlip:SetFlipBookFrames(30)
glowFlip:SetFlipBookFrameWidth(0)
glowFlip:SetFlipBookFrameHeight(0)
glowFlip:SetDuration(1)
glowFlip:SetOrder(2)

glowHolder:SetScript("OnShow", function()
    glowLoop:Play()
end)
glowHolder:SetScript("OnHide", function()
    glowLoop:Stop()
end)

-- Within a group finished animations hold their end state and offsets add up, so each
-- Translation moves from the previous path point to the next.
local shake = frame:CreateAnimationGroup()
local drop = shake:CreateAnimation("Scale")
drop:SetOrder(1)
drop:SetDuration(DROP_TIME)
drop:SetScaleFrom(DROP_SCALE, DROP_SCALE)
drop:SetScaleTo(1, 1)
drop:SetOrigin("CENTER", 0, 0)
drop:SetSmoothing("IN")
local lastX, lastY = 0, 0
for i = 1, #JOLT_PATH + 1 do
    local point = JOLT_PATH[i] or { 0, 0 }   -- the extra last move returns to the center
    local step = shake:CreateAnimation("Translation")
    step:SetOrder(i + 1)
    step:SetDuration(JOLT_STEP)
    step:SetOffset(point[1] - lastX, point[2] - lastY)
    lastX, lastY = point[1], point[2]
end

frame:SetScript("OnHide", function()
    shake:Stop()
end)

local function PlayShake()
    if frame:IsShown() then
        shake:Stop()
        shake:Play()
    end
end

local function Layout()
    local px = ns.PixelSize(frame)
    frame:ClearAllPoints()
    local gap = math.floor(GAP / px + 0.5) * px
    if ns.meleeIndicator then
        frame:SetPoint("BOTTOM", ns.meleeIndicator, "TOP", 0, gap)
    else
        frame:SetPoint("BOTTOM", UIParent, "CENTER", 0, 132 + gap) -- where the indicator's top is
    end
    LayoutBorder()
end

local function UpdateIcon()
    local ok, texture = pcall(C_Spell.GetSpellTexture, SLAM)
    icon:SetTexture(ok and texture or SLAM_ICON)
end

-- Cooldown state ------------------------------------------------------------------

local inCombat = false
local known = false
local preview = false
local onCooldown = false                  -- Slam on its own cooldown, not just the GCD
local wasReady                            -- last applied state; nil = no entrance on the next
local state = "not checked"               -- for /tui slam debug
local previewTicker
local countdownTimers = {}                -- one per number, from the cooldown's start
local lastCountdown = "none yet"          -- for /tui slam debug: how the last number was played

-- The voice whose name contains COUNTDOWN_VOICE, else the first; nil without voices.
local function CountdownVoice()
    if not GetTtsVoices then
        return nil
    end
    local ok, voices = pcall(GetTtsVoices)
    if not ok or type(voices) ~= "table" or not voices[1] then
        return nil
    end
    for _, voice in ipairs(voices) do
        if voice.name and voice.name:find(COUNTDOWN_VOICE, 1, true) then
            return voice.voiceID
        end
    end
    return voices[1].voiceID
end

local function Speak(text)
    local voiceID = CountdownVoice()
    if voiceID and SpeakText then
        pcall(SpeakText, voiceID, text, COUNTDOWN_RATE, COUNTDOWN_VOLUME, true)
    end
end

-- Plays number n's clip, else speaks it.
local function Count(n)
    if PlayFile then
        local ok, willPlay = pcall(PlayFile, COUNTDOWN_FILES .. n .. ".ogg", COUNTDOWN_CHANNEL)
        if ok and willPlay then
            lastCountdown = n .. " from its clip"
            return
        end
    end
    lastCountdown = n .. " spoken (no clip played)"
    Speak(tostring(n))
end

local function CancelCountdown()
    for i, timer in ipairs(countdownTimers) do
        timer:Cancel()
        countdownTimers[i] = nil
    end
end

-- The cooldown has just started: time the countdown from now.
local function StartCountdown()
    CancelCountdown()
    if not COUNTDOWN_ENABLED then
        return
    end
    for n = math.min(COUNTDOWN_FROM, SLAM_COOLDOWN - 1), 1, -1 do
        countdownTimers[#countdownTimers + 1] = C_Timer.NewTimer(SLAM_COOLDOWN - n, function()
            if inCombat and onCooldown then
                Count(n)
            end
        end)
    end
end

local function ReadCooldownInfo()
    if not GetCooldown then
        return nil
    end
    local ok, info = pcall(GetCooldown, SLAM)
    return ok and info or nil
end

-- Shows the ready or cooling-down look; plays the entrance when Slam has just become ready.
local function ApplyState()
    local ready = not onCooldown
    icon:SetDesaturated(not ready)
    frame:SetAlpha(ready and 1 or COOLDOWN_ALPHA)
    glowHolder:SetShown(ready)
    if ready and wasReady == false then
        PlayShake()
    end
    wasReady = ready
end

local function SetReady()
    CancelCountdown()
    onCooldown = false
    cooldown:Clear()
    ApplyState()
end

-- On SPELL_UPDATE_COOLDOWN and whenever the icon is (re)shown: work out the state from the
-- cooldown info and (re)apply the sweep. fromEvent: called for SPELL_UPDATE_COOLDOWN, so a
-- cooldown found starting is starting now (on showing the icon it may have started earlier,
-- and isn't timed).
local function UpdateCooldown(fromEvent)
    local info = ReadCooldownInfo()
    if not info then
        state = "ready (no cooldown info)"
        SetReady()
        return
    end
    if not (info.isActive and not info.isOnGCD) then   -- both NeverSecret
        state = info.isActive and "ready (GCD only)" or "ready"
        SetReady()
        return
    end
    if fromEvent and not onCooldown then
        StartCountdown()
    end
    onCooldown = true
    local ok, duration = false, nil
    if GetCooldownDuration then
        ok, duration = pcall(GetCooldownDuration, SLAM, true)
    end
    if ok and duration and pcall(cooldown.SetCooldownFromDurationObject, cooldown, duration) then
        state = "on cooldown"
    else
        state = "on cooldown, but the sweep could not be set"
    end
    ApplyState()
end

pcall(cooldown.SetScript, cooldown, "OnCooldownDone", function()
    if onCooldown then
        state = "ready (sweep done)"
        SetReady()
    end
end)

local sinceUpdate = 0
frame:SetScript("OnUpdate", function(_, elapsed)
    sinceUpdate = sinceUpdate + elapsed
    if sinceUpdate < UPDATE_INTERVAL then
        return
    end
    sinceUpdate = 0
    if onCooldown then
        local info = ReadCooldownInfo()
        if info and not info.isActive then
            state = "ready (cooldown inactive)"
            SetReady()
        end
    end
end)

-- Visibility and events -------------------------------------------------------------

local function IsSlamKnown()
    local IsKnown = C_SpellBook and C_SpellBook.IsSpellKnown
    if not IsKnown then
        return true
    end
    for _, id in ipairs(SLAM_IDS) do
        local ok, isKnown = pcall(IsKnown, id)
        if ok and isKnown then
            return true
        end
    end
    return false
end

local function Refresh()
    frame:SetShown(preview or (known and inCombat))
    UpdateCooldown()
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("UI_SCALE_CHANGED")
events:RegisterEvent("DISPLAY_SIZE_CHANGED")
events:RegisterEvent("PLAYER_REGEN_DISABLED")
events:RegisterEvent("PLAYER_REGEN_ENABLED")
events:RegisterEvent("SPELLS_CHANGED")
events:RegisterEvent("SPELL_UPDATE_COOLDOWN")

events:SetScript("OnEvent", function(_, event)
    if event == "SPELL_UPDATE_COOLDOWN" then
        if frame:IsShown() then
            UpdateCooldown(true)
        end
        return
    end
    if event == "UI_SCALE_CHANGED" or event == "DISPLAY_SIZE_CHANGED" then
        Layout()
        return
    end
    if event == "PLAYER_ENTERING_WORLD" then
        inCombat = UnitAffectingCombat("player") and true or false
        Layout()
    elseif event == "PLAYER_REGEN_DISABLED" then
        inCombat = true
        wasReady = nil                    -- the entrance below covers entering combat
    elseif event == "PLAYER_REGEN_ENABLED" then
        inCombat = false
    end
    if event == "PLAYER_ENTERING_WORLD" or event == "SPELLS_CHANGED" then
        known = IsSlamKnown()
        UpdateIcon()
    end
    Refresh()
    if event == "PLAYER_REGEN_DISABLED" and not onCooldown then
        PlayShake()
    end
end)

-- Slash -------------------------------------------------------------------------------

local SlamIcon = ns:RegisterModule("slam", {})

-- Preview shows the icon out of combat with its real state, and replays the entrance every
-- PREVIEW_REPLAY s while Slam is ready.
function SlamIcon:OnSlashCommand(args)
    args = args and args:lower() or ""
    if args == "preview" then
        preview = not preview
        ns:Print("slam preview " .. (preview and "on" or "off"))
        if previewTicker then
            previewTicker:Cancel()
            previewTicker = nil
        end
        Refresh()
        if preview then
            if not onCooldown then
                PlayShake()
            end
            previewTicker = C_Timer.NewTicker(PREVIEW_REPLAY, function()
                if not onCooldown then
                    PlayShake()
                end
            end)
        end
    elseif args == "debug" then
        local info = ReadCooldownInfo()
        ns:Print(("slam: known %s, in combat %s, shown %s, %s"):format(
            tostring(known), tostring(inCombat), tostring(frame:IsShown()), state))
        ns:Print(("  cooldown info: isActive %s, isOnGCD %s"):format(
            tostring(info and info.isActive), tostring(info and info.isOnGCD)))
        ns:Print(("  countdown timers set this cooldown %d, last %s, fallback voice %s"):format(
            #countdownTimers, lastCountdown, tostring(CountdownVoice())))
    else
        ns:Print("usage: /tui slam preview | debug")
    end
end
