local _, ns = ...

-- Cooldown alerts (configured in Config/CdAlerts.lua): big icons in one centered row above
-- the melee range indicator, following spells' cooldowns in and out of combat. Each alert:
--   hidden   while its spell's cooldown has more than WARN_TIME s left
--   warning  the last WARN_TIME s: greyed out, pulsing, with the seconds left on it
--   ready    the spell is ready: the icon drops in with a jolt (and the alert's sound), then
--            stays with its glow until the spell is cast (linger), or fades out after
--            FADE_DELAY s
-- The row holds only the alerts that are up, in config order, centered, and closes up around
-- the others, like the aura rows. An alert's frame stays shown while hidden (at alpha 0,
-- parked at the row's center), so its polling and the sweep's OnCooldownDone keep working.
--
-- Cooldown state, as Blizzard's cooldown manager decides it
-- (CooldownViewerCooldownItemMixin:CheckCacheCooldownValuesFromSpellCooldown, forever
-- branch): a spell is on its actual cooldown when its cooldown is active and that is not just
-- the global cooldown. C_Spell.GetSpellCooldown's isActive and isOnGCD are never secret, so
-- Lua reads them directly; isOnGCD is only trustworthy on SPELL_UPDATE_COOLDOWN, so the state
-- is worked out there. The end of the cooldown is seen three ways, whichever comes first: the
-- sweep's OnCooldownDone, isActive turning false (polled), or the next SPELL_UPDATE_COOLDOWN.
-- The sweep (with the seconds left) runs from a duration object that leaves out the GCD, so
-- it works while the timings are secret.
--
-- The warning and the announcement need the time left, which is secret in combat. They are
-- timed instead: when the cooldown starts, timers of our own fire WARN_TIME s (and the
-- announcement's parts) before it ends. The time left is, in order: worked out from startTime
-- and duration when those are readable (out of combat); else the entry's cooldown; else the
-- length seen out of combat earlier this session; else the base cooldown (the legacy
-- GetSpellBaseCooldown, if the client has it). The cooldown ending early (a reset) cancels
-- the timers; one shortened in combat makes the warning late.
--
-- Announcement: the spell's whole line, one clip ("Slam ready in 3, 2, 1",
-- Media/Voice/Announce/<name>.ogg), timed so its last word ends as the spell becomes ready,
-- which lands each number while the icon shows it. Where the speech ends in the clip comes
-- from VoiceClips.lua (measured by Tools/build_voice.py: the game can't tell how long a clip
-- is). Without a clip the line is spoken by text-to-speech instead, starting TTS_LEAD s before
-- ready. One voice at a time: an alert whose announcement would start while another's is still
-- running stays silent for that cooldown.
--
-- APIs (forever API documentation):
--   C_Spell.GetSpellInfo(name)  spellID, to resolve names; C_SpellBook.IsSpellKnown
--   C_Spell.GetSpellCooldown(spell)  isActive / isOnGCD NeverSecret; startTime / duration
--     secret in combat
--   C_Spell.GetSpellCooldownDuration(spell, ignoreGCD)  duration object for the cooldown
--   Cooldown:SetCooldownFromDurationObject(duration)  sweep and numbers from a secret duration
--   Cooldown:SetCooldown(start, duration)  plain numbers only (/tui alerts test)
--   C_Spell.GetSpellTexture(spell)  the icon
--   AnimationGroup / Scale / Translation / Alpha / Rotation / FlipBook  the animations
--   PlaySound(soundKitID, channel)  an alert's sound kit
--   PlaySoundFile(path, channel)  sound files and voice clips; returns willPlay (a legacy
--     global, not in the generated documentation; BugSack and ThreatClassic2 use it on
--     _forever_)
--   C_VoiceChat.GetTtsVoices / SpeakText(voiceID, text, rate, volume, overlap)  the spoken
--     fallback

local CdAlerts = ns:RegisterModule("alerts", {})

local config = ns.CdAlertConfig or {}
local layout = config.layout or {}
local _, playerClass = UnitClass("player")
local entries = config.classes and config.classes[playerClass] or {}

if #entries == 0 then
    function CdAlerts:OnSlashCommand()
        ns:Print("alerts: none configured for " .. tostring(playerClass))
    end
    return
end

local SIZE = layout.size or 72
local SPACING = layout.spacing or 1       -- physical px between icons
local GAP = layout.gap or 129             -- melee range indicator's top to the icons' bottom
local FALLBACK_ICON = 134400              -- question mark, until the spell is known
local BORDER_COLOR = { 0, 0, 0, 1 }
local COUNTDOWN_FONT = "GameFontHighlightHugeOutline" -- the cooldown manager's Essential icons
local SOUND_CHANNEL = "SFX"
local UPDATE_INTERVAL = 0.05

local WARN_TIME = 3                       -- s before ready that the warning starts
local PULSE_ALPHA = 0.35                  -- the warning pulse fades the icon down to this
local PULSE_TIME = 0.5                    -- s per fade (out, then in)
local FADE_DELAY = 1.5                    -- s a non-lingering alert stays after dropping in
local FADE_TIME = 0.4                     -- s it takes to fade out
local TTS_LEAD = 3                        -- s before ready the spoken fallback line starts
local VOICE_TAIL = 0.8                    -- s after the "1" before another voice may start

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

local PROC_ATLAS = "UI-HUD-ActionBar-Proc-Loop-Flipbook"
local PROC_SCALE = 1.4                    -- proc glow size relative to the icon
local AUTOCAST_PAD = 5                    -- px the autocast ants are pushed outward
local AUTOCAST_CORNER_SCALE = 0.7         -- autocast corner pieces relative to Blizzard's

local MEDIA = "Interface\\AddOns\\TrashUI\\Media\\"
local VOICE_FILES = MEDIA .. "Voice\\"     -- <folder>/<name>.ogg, as in VoiceClips.lua
local VOICE = "Zira"                      -- fallback: part of the voice's name; else the first
local VOICE_RATE = 2                      -- speech rate, -10 (slow) .. 10 (fast)
local VOICE_VOLUME = 100                  -- 0 .. 100

local GetCooldown = C_Spell and C_Spell.GetSpellCooldown
local GetCooldownDuration = C_Spell and C_Spell.GetSpellCooldownDuration
local GetTtsVoices = C_VoiceChat and C_VoiceChat.GetTtsVoices
local SpeakText = C_VoiceChat and C_VoiceChat.SpeakText
local PlayFile = PlaySoundFile
local GetBaseCooldown = GetSpellBaseCooldown

local function Returns(ok, ...)
    if ok then
        return ...
    end
end

-- Calls func, returning all its results, or nothing if it is missing or errors.
local function Call(func, ...)
    if not func then
        return nil
    end
    return Returns(pcall(func, ...))
end

local function IsSecret(v)
    return issecretvalue ~= nil and issecretvalue(v)
end

local alerts = {}                         -- in config order

-- Row ------------------------------------------------------------------------------

-- Anchor for the row: the icons hang from its center, BOTTOM at GAP above the indicator.
local row = CreateFrame("Frame", "TrashUICdAlerts", UIParent)
row:SetSize(1, 1)
ns.SetLayer(row)

local function SnapToPixel(value, px)
    return math.floor(value / px + 0.5) * px
end

-- Places the alerts that are up side by side, centered, in config order; parks the rest
-- (invisible) at the center.
local function Arrange()
    local px = ns.PixelSize(row)
    local up = {}
    for _, alert in ipairs(alerts) do
        if alert.frame:IsShown() and alert.phase ~= "hidden" then
            up[#up + 1] = alert
        else
            alert.frame:ClearAllPoints()
            alert.frame:SetPoint("BOTTOM", row, "BOTTOM", 0, 0)
        end
    end
    local spacing = SPACING * px
    local width = #up * SIZE + math.max(#up - 1, 0) * spacing
    local x = SnapToPixel(-width / 2, px)
    for _, alert in ipairs(up) do
        alert.frame:ClearAllPoints()
        alert.frame:SetPoint("BOTTOMLEFT", row, "BOTTOM", x, 0)
        x = x + SIZE + spacing
    end
end

local function Layout()
    local px = ns.PixelSize(row)
    row:ClearAllPoints()
    local gap = SnapToPixel(GAP, px)
    if ns.meleeIndicator then
        row:SetPoint("BOTTOM", ns.meleeIndicator, "TOP", 0, gap)
    else
        row:SetPoint("BOTTOM", UIParent, "CENTER", 0, 132 + gap) -- where the indicator's top is
    end
    for _, alert in ipairs(alerts) do
        alert.layoutBorder()
    end
    Arrange()
end

-- Sounds and voice ---------------------------------------------------------------------

local function PlayAlertSound(alert)
    local sound = alert.entry.sound
    if type(sound) == "number" then
        Call(PlaySound, sound, SOUND_CHANNEL)
    elseif type(sound) == "string" then
        Call(PlayFile, sound, SOUND_CHANNEL)
    end
end

-- The voice whose name contains VOICE, else the first; nil without voices.
local function TtsVoice()
    local voices = Call(GetTtsVoices)
    if type(voices) ~= "table" or not voices[1] then
        return nil
    end
    for _, voice in ipairs(voices) do
        if voice.name and voice.name:find(VOICE, 1, true) then
            return voice.voiceID
        end
    end
    return voices[1].voiceID
end

-- Plays a clip (path, or nil), else speaks text. Returns how it went, for /tui alerts debug.
local function Say(path, text)
    if path and Call(PlayFile, path, SOUND_CHANNEL) then
        return text .. " (clip)"
    end
    local voiceID = TtsVoice()
    if voiceID and SpeakText then
        Call(SpeakText, voiceID, text, VOICE_RATE, VOICE_VOLUME, true)
        return text .. " (spoken)"
    end
    return text .. " (no voice)"
end

local voiceOwner, voiceUntil = nil, 0     -- the alert announcing, and until when
local lastVoice = "none yet"              -- for /tui alerts debug

-- Claims the voice for alert's announcement, ending endsIn s from now; false if another
-- alert's announcement is still running.
local function ClaimVoice(alert, endsIn)
    local now = GetTime()
    if voiceOwner and voiceOwner ~= alert and now < voiceUntil then
        return false
    end
    voiceOwner, voiceUntil = alert, now + endsIn + VOICE_TAIL
    return true
end

-- Glows --------------------------------------------------------------------------------

-- The looping part of ActionButtonSpellAlertTemplate (Blizzard_ActionBar, forever branch), a
-- 6x5, 30-frame flipbook, as in AuraGroups.lua. The texture rests at alpha 0 (a still flipbook
-- shows the whole sprite sheet); the loop's first step raises it.
local function CreateProcGlow(frame)
    local holder = CreateFrame("Frame", nil, frame)
    holder:SetSize(SIZE * PROC_SCALE, SIZE * PROC_SCALE)
    holder:SetPoint("CENTER")
    holder:SetFrameLevel(frame:GetFrameLevel() + 5)
    holder:Hide()

    local glow = holder:CreateTexture(nil, "ARTWORK")
    glow:SetAtlas(PROC_ATLAS)
    glow:SetAllPoints()
    glow:SetAlpha(0)

    local loop = glow:CreateAnimationGroup()
    loop:SetLooping("REPEAT")
    local show = loop:CreateAnimation("Alpha")
    show:SetFromAlpha(1)
    show:SetToAlpha(1)
    show:SetDuration(0.001)
    show:SetOrder(1)
    local flip = loop:CreateAnimation("FlipBook")
    flip:SetFlipBookRows(6)
    flip:SetFlipBookColumns(5)
    flip:SetFlipBookFrames(30)
    flip:SetFlipBookFrameWidth(0)
    flip:SetFlipBookFrameHeight(0)
    flip:SetDuration(1)
    flip:SetOrder(2)

    holder:SetScript("OnShow", function() loop:Play() end)
    holder:SetScript("OnHide", function() loop:Stop() end)
    return holder
end

-- Blizzard's pet autocast glow, as AuraGroups.lua draws it (there, tied to its aura buttons):
-- AutoCastOverlayTemplate (Blizzard_UIPanelTemplates/Mainline/AutoCastTemplates.xml, forever
-- branch), rotating "ants" masked to the icon, with its corner pieces drawn a quarter at a
-- time at AUTOCAST_CORNER_SCALE. Blizzard's offsets are for its 45 px button, scaled by
-- size/45; AUTOCAST_PAD pushes the ants out to our full-bleed icon's edge.
local CORNER_QUADRANTS = {
    -- point, u from, u to, v from, v to (fractions of the atlas region)
    { "TOPLEFT",     0,   0.5, 0,   0.5 },
    { "TOPRIGHT",    0.5, 1,   0,   0.5 },
    { "BOTTOMLEFT",  0,   0.5, 0.5, 1   },
    { "BOTTOMRIGHT", 0.5, 1,   0.5, 1   },
}

local function CreateAutoCastGlow(frame)
    local scale = SIZE / 45
    local holder = CreateFrame("Frame", nil, frame)
    holder:SetAllPoints()
    holder:SetFrameLevel(frame:GetFrameLevel() + 5)
    holder:Hide()

    local ants = holder:CreateTexture(nil, "OVERLAY", nil, 0)
    ants:SetAtlas("UI-HUD-ActionBar-PetAutoCast-Ants", false)
    local outer = 5 * scale + AUTOCAST_PAD
    local inner = 4 * scale - AUTOCAST_PAD
    ants:SetPoint("TOPLEFT", -outer, outer)
    ants:SetPoint("BOTTOMRIGHT", outer, -outer)

    local mask = holder:CreateMaskTexture()
    mask:SetAtlas("UI-HUD-ActionBar-PetAutoCast-Mask", false, nil, nil,
        "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
    mask:SetPoint("TOPLEFT", inner, -inner)
    mask:SetPoint("BOTTOMRIGHT", -inner, inner)
    ants:AddMaskTexture(mask)

    local atlas = "UI-HUD-ActionBar-PetAutoCast-Corners"
    local info = C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(atlas)
    if info and info.file then
        local left, right = info.leftTexCoord, info.rightTexCoord
        local top, bottom = info.topTexCoord, info.bottomTexCoord
        local quarter = SIZE / 2 * AUTOCAST_CORNER_SCALE
        for _, q in ipairs(CORNER_QUADRANTS) do
            local tex = holder:CreateTexture(nil, "OVERLAY", nil, 1)
            tex:SetTexture(info.file)
            tex:SetTexCoord(left + (right - left) * q[2], left + (right - left) * q[3],
                top + (bottom - top) * q[4], top + (bottom - top) * q[5])
            tex:SetSize(quarter, quarter)
            tex:SetPoint(q[1], holder, q[1])
        end
    end

    local spin = ants:CreateAnimationGroup()
    spin:SetLooping("REPEAT")
    local rotation = spin:CreateAnimation("Rotation")
    rotation:SetDegrees(-360)
    rotation:SetDuration(4)
    rotation:SetOrigin("CENTER", 0, 0)

    holder:SetScript("OnShow", function() spin:Play() end)
    holder:SetScript("OnHide", function() spin:Stop() end)
    return holder
end

-- Alert widget ---------------------------------------------------------------------

local function EntryName(entry)
    if type(entry) ~= "table" then
        return tostring(entry)
    end
    return entry.name or tostring((entry.spellIds or {})[1])
end

local function IsKnown(spellID)
    local book = C_SpellBook
    if not book then
        return true
    end
    return Call(book.IsSpellKnown, spellID) == true
        or Call(book.IsSpellKnownOrInSpellBook, spellID) == true
end

-- The known spell ID for an entry, or nil: the first known of spellIds, else its name's.
local function ResolveSpell(entry)
    if type(entry) == "table" and entry.spellIds then
        for _, id in ipairs(entry.spellIds) do
            if IsKnown(id) then
                return id
            end
        end
        if not entry.name then
            return nil
        end
    end
    local info = Call(C_Spell and C_Spell.GetSpellInfo, EntryName(entry))
    local id = info and info.spellID
    if id and IsKnown(id) then
        return id
    end
end

-- A spell's clip name: lower case, spaces as underscores, nothing but letters, digits and
-- underscores ("Death Wish" -> death_wish, "Elune's Light" -> elunes_light).
local function ClipName(name)
    return (name:lower():gsub("%s+", "_"):gsub("[^%w_]", ""))
end

local function CreateAlert(entry, index)
    local options = type(entry) == "table" and entry or {}
    local name = EntryName(entry)
    local alert = {
        source = entry, entry = options, name = name, phase = "hidden", onCooldown = false,
        timers = {},
        state = "not checked", lengthSource = "none",
        linger = options.linger == true,
    }

    -- The announcement clip and how long before ready it starts (its speech's end), or the
    -- spoken fallback's lead without one.
    local clipKey = "Announce/" .. ClipName(name)
    local clip = ns.VoiceClips and ns.VoiceClips[clipKey]
    alert.announceText = name .. " ready in 3, 2, 1"
    if clip then
        alert.announcePath = VOICE_FILES .. clipKey:gsub("/", "\\") .. ".ogg"
        alert.announceLead = clip.finish
    else
        alert.announceLead = TTS_LEAD
    end

    local frame = CreateFrame("Frame", "TrashUICdAlert" .. index, row)
    frame:SetSize(SIZE, SIZE)
    frame:SetAlpha(0)
    frame:Hide()
    alert.frame = frame

    local icon = frame:CreateTexture(nil, "ARTWORK")
    icon:SetAllPoints()
    icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)  -- trim the icon's built-in border
    icon:SetTexture(FALLBACK_ICON)
    alert.icon = icon

    alert.layoutBorder = ns.AddPixelBorder(frame, frame,
        BORDER_COLOR[1], BORDER_COLOR[2], BORDER_COLOR[3], BORDER_COLOR[4])

    -- Cooldown: the seconds left while warning (no swipe: the pulse greys the icon), and the
    -- end of the cooldown via OnCooldownDone.
    local cooldown = CreateFrame("Cooldown", nil, frame, "CooldownFrameTemplate")
    cooldown:SetAllPoints(icon)
    cooldown:SetDrawSwipe(false)
    cooldown:SetDrawEdge(false)
    cooldown:SetDrawBling(false)
    cooldown:SetHideCountdownNumbers(false)
    pcall(cooldown.SetCountdownFont, cooldown, COUNTDOWN_FONT)
    alert.cooldown = cooldown

    if alert.linger and (options.glow == "proc" or options.glow == true) then
        alert.glow = CreateProcGlow(frame)
    elseif alert.linger and options.glow == "autocast" then
        alert.glow = CreateAutoCastGlow(frame)
    elseif options.glow ~= nil and alert.linger then
        ns:Print(("alerts: '%s' has unknown glow '%s' (use \"proc\" or \"autocast\")")
            :format(name, tostring(options.glow)))
    end

    -- Warning pulse: the icon fades down and back up, over and over.
    local pulse = icon:CreateAnimationGroup()
    pulse:SetLooping("BOUNCE")
    local fadeDown = pulse:CreateAnimation("Alpha")
    fadeDown:SetFromAlpha(1)
    fadeDown:SetToAlpha(PULSE_ALPHA)
    fadeDown:SetDuration(PULSE_TIME)
    fadeDown:SetSmoothing("IN_OUT")
    alert.pulse = pulse

    -- Entrance. Within a group finished animations hold their end state and offsets add up,
    -- so each Translation moves from the previous path point to the next.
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
    alert.shake = shake

    -- Fade out, for alerts that don't linger. The phase change on finishing sets alpha 0.
    local fade = frame:CreateAnimationGroup()
    local fadeOut = fade:CreateAnimation("Alpha")
    fadeOut:SetFromAlpha(1)
    fadeOut:SetToAlpha(0)
    fadeOut:SetDuration(FADE_TIME)
    alert.fade = fade

    return alert
end

-- Phases -------------------------------------------------------------------------------

local function CancelTimers(alert)
    for i, timer in ipairs(alert.timers) do
        timer:Cancel()
        alert.timers[i] = nil
    end
end

local function After(alert, delay, fn)
    alert.timers[#alert.timers + 1] = C_Timer.NewTimer(math.max(delay, 0), fn)
end

-- hidden / warning / ready. entrance: play the drop-in (and sound) when turning ready.
local function SetPhase(alert, phase, entrance)
    alert.phase = phase
    alert.shake:Stop()
    alert.fade:Stop()
    alert.icon:SetDesaturated(phase == "warning")
    if phase == "warning" then
        alert.pulse:Play()
    else
        alert.pulse:Stop()
    end
    alert.frame:SetAlpha(phase == "hidden" and 0 or 1)
    if alert.glow then
        alert.glow:SetShown(phase == "ready")
    end
    Arrange()
    if phase == "ready" and entrance and alert.frame:IsShown() then
        alert.shake:Play()
        PlayAlertSound(alert)
    end
end

-- The spell is ready: drop in, then linger or fade out.
local function BecomeReady(alert, state, entrance)
    alert.state = state
    CancelTimers(alert)
    alert.onCooldown, alert.simulated = false, false
    alert.cooldown:Clear()
    if not alert.linger and not entrance then
        SetPhase(alert, "hidden")
        return
    end
    SetPhase(alert, "ready", entrance)
    if not alert.linger then
        After(alert, FADE_DELAY, function()
            alert.fade:Play()
        end)
    end
end

-- The announcement for a cooldown ending remaining s from now: it claims the voice until the
-- spell is ready, and stays silent this time if another alert has it. Left out when its time
-- has already passed.
local function ScheduleAnnouncement(alert, remaining)
    local startAt = remaining - alert.announceLead
    if startAt < 0 then
        return
    end
    After(alert, startAt, function()
        if ClaimVoice(alert, alert.announceLead) then
            lastVoice = Say(alert.announcePath, alert.announceText)
        end
    end)
end

-- The cooldown's length when the time left is secret, and where it came from.
local function KnownLength(alert)
    if type(alert.entry.cooldown) == "number" then
        return alert.entry.cooldown, "config"
    end
    if alert.learned then
        return alert.learned, "seen out of combat"
    end
    local ms = alert.spellID and Call(GetBaseCooldown, alert.spellID)
    if type(ms) == "number" and not IsSecret(ms) and ms > 0 then
        return ms / 1000, "base cooldown"
    end
end

-- The time left on a cooldown, or nil. started: it is starting now (from the event).
local function Remaining(alert, info, started)
    local start, duration = info.startTime, info.duration
    if not IsSecret(start) and not IsSecret(duration) and type(duration) == "number"
        and duration > 0 then
        alert.learned = duration
        alert.lengthSource = "readable"
        return start + duration - GetTime()
    end
    if started then
        local length, source = KnownLength(alert)
        alert.lengthSource = source or "unknown"
        return length
    end
    alert.lengthSource = "unknown (already running)"
end

-- The cooldown has started (or was found running): hide, then time the warning and the
-- announcement.
local function BeginCooldown(alert, remaining)
    CancelTimers(alert)
    alert.onCooldown = true
    SetPhase(alert, "hidden")
    if not remaining then
        return
    end
    After(alert, remaining - WARN_TIME, function()
        if alert.onCooldown then
            SetPhase(alert, "warning")
        end
    end)
    if alert.entry.announce then
        ScheduleAnnouncement(alert, remaining)
    end
end

-- Cooldown state ---------------------------------------------------------------------

local function ReadCooldownInfo(alert)
    if not (GetCooldown and alert.spellID) then
        return nil
    end
    local ok, info = pcall(GetCooldown, alert.spellID)
    return ok and info or nil
end

-- On SPELL_UPDATE_COOLDOWN (fromEvent) and on (re)checking: follow the spell's cooldown.
-- initial: a fresh check (login, spells changed), where a ready lingering alert just appears.
local function UpdateCooldown(alert, fromEvent, initial)
    if alert.simulated then
        return
    end
    local info = ReadCooldownInfo(alert)
    if not info or not (info.isActive and not info.isOnGCD) then   -- both NeverSecret
        local state = "ready (no cooldown info)"
        if info then
            state = info.isActive and "ready (GCD only)" or "ready"
        end
        if alert.onCooldown then
            BecomeReady(alert, state, true)
        elseif initial then
            BecomeReady(alert, state, false)
        end
        return
    end
    local ok, duration = false, nil
    if GetCooldownDuration then
        ok, duration = pcall(GetCooldownDuration, alert.spellID, true)
    end
    local swept = ok and duration
        and pcall(alert.cooldown.SetCooldownFromDurationObject, alert.cooldown, duration)
    if not alert.onCooldown then
        BeginCooldown(alert, Remaining(alert, info, fromEvent))
    end
    alert.state = swept and "on cooldown" or "on cooldown, but the sweep could not be set"
end

for index, entry in ipairs(entries) do
    local alert = CreateAlert(entry, index)
    alerts[index] = alert

    pcall(alert.cooldown.SetScript, alert.cooldown, "OnCooldownDone", function()
        if alert.onCooldown then
            BecomeReady(alert, alert.simulated and "ready (test)" or "ready (sweep done)", true)
        end
    end)

    alert.fade:SetScript("OnFinished", function()
        SetPhase(alert, "hidden")
    end)

    local sinceUpdate = 0
    alert.frame:SetScript("OnUpdate", function(_, elapsed)
        sinceUpdate = sinceUpdate + elapsed
        if sinceUpdate < UPDATE_INTERVAL then
            return
        end
        sinceUpdate = 0
        if alert.onCooldown and not alert.simulated then
            local info = ReadCooldownInfo(alert)
            if info and not info.isActive then
                BecomeReady(alert, "ready (cooldown inactive)", true)
            end
        end
    end)
end

-- Events -------------------------------------------------------------------------------

-- Resolves the spells and checks every alert afresh.
local function Refresh()
    for _, alert in ipairs(alerts) do
        alert.spellID = ResolveSpell(alert.source)
        local texture = alert.spellID and Call(C_Spell.GetSpellTexture, alert.spellID)
        alert.icon:SetTexture(texture or FALLBACK_ICON)
        alert.frame:SetShown(alert.spellID ~= nil)
        CancelTimers(alert)
        alert.onCooldown, alert.simulated = false, false
        alert.cooldown:Clear()
        SetPhase(alert, "hidden")
        if alert.spellID then
            UpdateCooldown(alert, false, true)
        end
    end
    Arrange()
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("UI_SCALE_CHANGED")
events:RegisterEvent("DISPLAY_SIZE_CHANGED")
events:RegisterEvent("SPELLS_CHANGED")
events:RegisterEvent("SPELL_UPDATE_COOLDOWN")

events:SetScript("OnEvent", function(_, event)
    if event == "SPELL_UPDATE_COOLDOWN" then
        for _, alert in ipairs(alerts) do
            if alert.spellID then
                UpdateCooldown(alert, true)
            end
        end
    elseif event == "UI_SCALE_CHANGED" or event == "DISPLAY_SIZE_CHANGED" then
        Layout()
    elseif event == "PLAYER_ENTERING_WORLD" then
        Layout()
        Refresh()
    elseif event == "SPELLS_CHANGED" then
        Refresh()
    end
end)

-- Slash -------------------------------------------------------------------------------

-- Runs one alert cycle for every known alert, as if its spell had just gone on a cooldown
-- ending a little after its announcement would start.
local function Test()
    for _, alert in ipairs(alerts) do
        if alert.spellID then
            local length = math.max(WARN_TIME,
                alert.entry.announce and alert.announceLead or 0) + 1
            BeginCooldown(alert, length)
            alert.simulated = true
            alert.lengthSource = "test"
            if not pcall(alert.cooldown.SetCooldown, alert.cooldown, GetTime(), length) then
                After(alert, length, function()
                    BecomeReady(alert, "ready (test)", true)
                end)
            end
        end
    end
    ns:Print("alerts: test cycle started")
end

local function PrintDebug()
    ns:Print(("alerts: voice %s, last said %s"):format(
        voiceOwner and GetTime() < voiceUntil and ("taken by " .. voiceOwner.name) or "free",
        lastVoice))
    for _, alert in ipairs(alerts) do
        local info = ReadCooldownInfo(alert)
        ns:Print(("  %s: spell %s, %s, phase %s, length %s (isActive %s, isOnGCD %s)"):format(
            alert.name, tostring(alert.spellID), alert.state, alert.phase, alert.lengthSource,
            tostring(info and info.isActive), tostring(info and info.isOnGCD)))
        if alert.entry.announce then
            ns:Print(("    announce clip %s, starts %.2f s before ready, fallback voice %s")
                :format(alert.announcePath or "none (spoken)", alert.announceLead,
                tostring(TtsVoice())))
        end
    end
end

function CdAlerts:OnSlashCommand(args)
    args = args and args:lower() or ""
    if args == "test" then
        Test()
    elseif args == "debug" then
        PrintDebug()
    else
        ns:Print("usage: /tui alerts test | debug")
    end
end
