local _, ns = ...

-- Slam ready icon (warrior only): the Slam icon, with an action button proc glow, appears
-- right above the melee range indicator while Slam is off cooldown, meaning stand still and
-- Slam (a 1 s cast you'd interrupt by moving). While Slam is cooling down the icon is
-- invisible and you can move freely. Shown in combat only.
--
-- The cooldown may be secret in combat, and a secret can't decide in Lua whether to show the
-- icon. So the icon frame stays shown and its alpha does the work: with readable values we
-- pick 1 or 0 ourselves; with secret ones Frame:SetAlphaFromBoolean lets the game apply the
-- secret "has the cooldown expired" flag directly. The glow is a child of the icon frame, so
-- it is seen exactly when the icon is; its loop simply runs whenever the frame is shown.
--
-- Entrance ("impact"): the icon drops in from twice its size, then jolts around a fixed,
-- random-looking criss-cross path in x and y and settles. With a secret cooldown Lua is never
-- told when the icon becomes visible, so the entrance plays when that is expected: on
-- entering combat (Slam is normally ready) and SLAM_COOLDOWN after each Slam cast. Casts are
-- recognised by spell ID or name when readable. In combat the spell ID can be secret; then
-- any spell with a cast time counts, since Slam is the only one a warrior casts in combat.
-- Start and success are paired by castBarID, which is never secret, so instant abilities
-- never count. An entrance at a wrong moment is harmless: the icon is transparent then.
--
-- APIs (forever API documentation):
--   C_Spell.GetSpellCooldownDuration(spell, ignoreGCD)  duration object for the cooldown
--   duration:HasSecretValues()  never secret; IsZero / HasExpired / GetTotalDuration
--   Frame:SetAlphaFromBoolean(value, alphaIfTrue, alphaIfFalse)  accepts a secret boolean
--   C_Spell.GetSpellTexture(spell)  the icon
--   UNIT_SPELLCAST_START / _SUCCEEDED (unit, castGUID, spellID, castBarID)  spellID secret
--       when restricted, castBarID never secret
--   AnimationGroup / Scale (SetScaleFrom / SetScaleTo) / Translation (SetOffset)  the entrance
-- Improved Slam on _forever_: 1 s cast, doesn't reset the swing, 10 s cooldown.

local _, playerClass = UnitClass("player")
if playerClass ~= "WARRIOR" then
    return
end

local SLAM = "Slam"                       -- by name (enUS), so whichever rank is known is used
local SLAM_IDS = { 1464, 11604, 11605, 1240193 } -- every rank (Yara's forever bindings)
local SLAM_ICON = 132340                  -- fallback icon file ID
local SIZE = 60
local GAP = 4                             -- px between the melee range indicator and the icon
local BORDER_COLOR = { 0, 0, 0, 1 }
local GLOW_ATLAS = "UI-HUD-ActionBar-Proc-Loop-Flipbook"
local GLOW_SCALE = 1.4                    -- glow size relative to the icon, as on action buttons
local MIN_COOLDOWN = 2                    -- shorter readable cooldowns are the GCD: ignored
local UPDATE_INTERVAL = 0.05
local SLAM_COOLDOWN = 10                  -- seconds from a Slam cast until Slam is ready
local SHAKE_LATE = 0.1                    -- shake this long after the expected ready time, so
                                          -- the icon is already visible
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

local GetCooldownDuration = C_Spell and C_Spell.GetSpellCooldownDuration
local GetSpellName = C_Spell and C_Spell.GetSpellName

local isSlamID = {}
for _, id in ipairs(SLAM_IDS) do
    isSlamID[id] = true
end

local function IsSecret(v)
    return issecretvalue ~= nil and issecretvalue(v)
end

-- Frame ---------------------------------------------------------------------------

local frame = CreateFrame("Frame", "TrashUISlamIcon", UIParent)
frame:SetSize(SIZE, SIZE)
frame:SetFrameStrata("MEDIUM")
frame:Hide()

local icon = frame:CreateTexture(nil, "ARTWORK")
icon:SetAllPoints()
icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)  -- trim the icon's built-in border

local LayoutBorder = ns.AddPixelBorder(frame, frame,
    BORDER_COLOR[1], BORDER_COLOR[2], BORDER_COLOR[3], BORDER_COLOR[4])

-- Proc glow: the looping part of ActionButtonSpellAlertTemplate (Blizzard_ActionBar,
-- forever branch), a 6x5, 30-frame flipbook, as in AuraGroups.lua. The texture rests at
-- alpha 0 (a still flipbook shows the whole sprite sheet); the loop's first step raises it.
local glowHolder = CreateFrame("Frame", nil, frame)
glowHolder:SetSize(SIZE * GLOW_SCALE, SIZE * GLOW_SCALE)
glowHolder:SetPoint("CENTER")
glowHolder:SetFrameLevel(frame:GetFrameLevel() + 5)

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

frame:SetScript("OnShow", function()
    glowLoop:Play()
end)
frame:SetScript("OnHide", function()
    glowLoop:Stop()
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

-- Ready state ---------------------------------------------------------------------

local inCombat = false
local known = false
local preview = false
local state = "not checked"               -- for /tui slam debug
local shakeTimer, previewTicker
local castingBarID                        -- castBarID of the cast-time spell being cast
local lastSlam = "none seen"              -- how the last Slam was recognised (debug)

local function CancelShakeTimer()
    if shakeTimer then
        shakeTimer:Cancel()
        shakeTimer = nil
    end
end

-- true / false when the spell ID is readable, nil when it is secret.
local function IsSlam(spellID)
    if IsSecret(spellID) or not spellID then
        return nil
    end
    if isSlamID[spellID] then
        return true
    end
    local ok, name = pcall(GetSpellName, spellID)
    return ok and not IsSecret(name) and name == SLAM
end

local function OnSlamCast(how)
    lastSlam = ("%s at %.1f"):format(how, GetTime())
    CancelShakeTimer()
    shakeTimer = C_Timer.NewTimer(SLAM_COOLDOWN + SHAKE_LATE, PlayShake)
end

-- Only spells with a cast time fire UNIT_SPELLCAST_START; instants go straight to SUCCEEDED.
local function OnCastStart(castBarID)
    castingBarID = castBarID
end

local function OnCastSucceeded(spellID, castBarID)
    local slam = IsSlam(spellID)
    if slam then
        OnSlamCast("by spell ID")
    elseif slam == nil and castBarID and castBarID == castingBarID then
        OnSlamCast("as a cast-time spell (secret spell ID)")
    end
    castingBarID = nil
end

-- Sets the icon's alpha: 1 while Slam is ready, 0 while it cools down.
local function UpdateReady()
    if preview then
        frame:SetAlpha(1)
        state = "preview"
        return
    end
    local ok, duration = false, nil
    if GetCooldownDuration then
        ok, duration = pcall(GetCooldownDuration, SLAM, true)
    end
    if not ok or not duration then
        frame:SetAlpha(1)
        state = ok and "ready (no cooldown returned)" or "ready (cooldown API unavailable)"
        return
    end
    if duration:HasSecretValues() then
        frame:SetAlphaFromBoolean(duration:HasExpired(), 1, 0)
        state = "secret: alpha set by the game"
        return
    end
    local ready = duration:IsZero() or duration:HasExpired() or duration:GetTotalDuration() < MIN_COOLDOWN
    frame:SetAlpha(ready and 1 or 0)
    state = ready and "ready" or ("cooling down, %.1f s left"):format(duration:GetRemainingDuration())
end

local sinceUpdate = 0
frame:SetScript("OnUpdate", function(_, elapsed)
    sinceUpdate = sinceUpdate + elapsed
    if sinceUpdate >= UPDATE_INTERVAL then
        sinceUpdate = 0
        UpdateReady()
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
    UpdateReady()
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("UI_SCALE_CHANGED")
events:RegisterEvent("DISPLAY_SIZE_CHANGED")
events:RegisterEvent("PLAYER_REGEN_DISABLED")
events:RegisterEvent("PLAYER_REGEN_ENABLED")
events:RegisterEvent("SPELLS_CHANGED")
events:RegisterUnitEvent("UNIT_SPELLCAST_START", "player")
events:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")

events:SetScript("OnEvent", function(_, event, ...)
    if event == "UNIT_SPELLCAST_START" then
        local _, _, _, castBarID = ...
        OnCastStart(castBarID)
        return
    elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
        local _, _, spellID, castBarID = ...
        OnCastSucceeded(spellID, castBarID)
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
    elseif event == "PLAYER_REGEN_ENABLED" then
        inCombat = false
        CancelShakeTimer()
    end
    if event == "PLAYER_ENTERING_WORLD" or event == "SPELLS_CHANGED" then
        known = IsSlamKnown()
        UpdateIcon()
    end
    Refresh()
    if event == "PLAYER_REGEN_DISABLED" then
        PlayShake() -- Slam is normally ready when combat starts
    end
end)

-- Slash -------------------------------------------------------------------------------

local SlamIcon = ns:RegisterModule("slam", {})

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
            PlayShake()
            previewTicker = C_Timer.NewTicker(PREVIEW_REPLAY, PlayShake)
        end
    elseif args == "debug" then
        UpdateReady()
        ns:Print(("slam: known %s, in combat %s, shown %s, %s"):format(
            tostring(known), tostring(inCombat), tostring(frame:IsShown()), state))
        ns:Print(("  last Slam cast recognised: %s (now %.1f)"):format(lastSlam, GetTime()))
    else
        ns:Print("usage: /tui slam preview | debug")
    end
end
