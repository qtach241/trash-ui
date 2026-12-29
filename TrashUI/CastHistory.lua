local _, ns = ...

-- Cast history, in two parts:
--   history       7 icons, newest on the right, flush under the cast bar, centered.
--                 Always shown.
--   attempt slot  a larger button in the hollow of the right (threat) crescent. Shown in
--                 combat only.
--
-- The attempt slot is a staging slot: it shows your last attempted cast, whatever came of it.
-- It is display only (no clicks), drawn like a Blizzard action button (its icon mask and
-- frame art) because it stands for a button press. While a cast-time spell (Slam) is casting
-- it is darkened, its frame turns to the gold pushed frame, and a fill sweeps left to right
-- across it as the cast progresses. While the global cooldown runs, the game's cooldown swipe
-- darkens it, so you can see when the next press can go through. It sits in Blizzard's action
-- bar border art, like a one-slot action bar (SHOW_BORDER). Every press plays a button press
-- on it (it shrinks to PRESS_SCALE, dims and flashes the pushed frame, then springs back): an
-- instant that goes off, a cast that starts, and a press that fails (nearly always a spell
-- pressed while on cooldown, when spamming), which goes no further.
-- When no cast event (so no button press) has come for IDLE_CLEAR s and nothing is casting,
-- the slot empties, leaving just its border, until the next press.
-- Casts that cost time move on into the history:
--   success       the plain icon
--   interrupted   red-tinted icon with a bold red X: you started it and it was broken off
-- A new entry goes in on the right and the others shift one slot left (no slide animation in
-- this version).
--
-- Spell IDs can be secret in combat, so they are never compared here. Casts are followed by
-- castBarID (never secret), and the icon comes from C_Spell.GetSpellTexture, which takes a
-- secret spell ID; Texture:SetTexture takes the (possibly secret) result. Shifting the
-- history only moves those values along, never reads them.
--
-- The sweep: an animation's duration can't be secret, so the cast fill is a StatusBar (plain
-- left-to-right fill, which crops textures correctly on this client: Docs/Bugfixes/0010)
-- whose value is set every frame from UnitCastingDuration("player"):GetElapsedPercent();
-- SetValue takes secrets.
--
-- The global cooldown: _forever_ has no spell 61304 (retail's GCD spell); spell 29515 ("TEST
-- Scorch") follows the GCD instead. Its isActive flag is never secret; its timings are secret
-- in combat. While it is active, a Cooldown frame gets its duration object through
-- SetCooldownFromDurationObject, which draws a secret duration (both found by Yara: its
-- Docs/Learnings/WoW-Forever-Compatibility.md, and Tools/SummonTester drawing secret totem
-- durations in combat).
--
-- APIs (forever API documentation):
--   UNIT_SPELLCAST_START / _SUCCEEDED / _FAILED / _INTERRUPTED / _CHANNEL_START
--       (unit, castGUID, spellID, ..., castBarID)  spellID secret when restricted,
--       castBarID never secret. FAILED_QUIET (silent rejections) is ignored.
--   C_Spell.GetSpellTexture(spellID)      SecretArguments AllowedWhenTainted
--   Texture:SetTexture(asset)             SecretArguments AllowedWhenTainted
--   UnitCastingDuration / UnitChannelDuration (unit)  duration object, secret returns
--   StatusBar:SetValue(value)             SecretArguments AllowedWhenTainted
--   AnimationGroup / Scale (SetScale) / Alpha  the press animation
--   Atlases UI-HUD-ActionBar-IconFrame, -IconFrame-Down (pushed) and -IconFrame-Mask, as
--       ActionButtonTemplate uses them, and UI-HUD-ActionBar-Frame, the main action bar's border
--       (MainActionBar BorderArt) (Blizzard_ActionBar, forever branch)
--   C_Spell.GetSpellCooldown(spell).isActive  NeverSecret
--   C_Spell.GetSpellCooldownDuration(spell, ignoreGCD)  duration object for the cooldown
--   Cooldown:SetCooldownFromDurationObject(duration)  the GCD swipe

local SLOTS = 7
local SIZE = 56                           -- history icon size
-- Physical px between history icons. Each icon has a 1 px border outside it, so at 1
-- neighbouring borders overlap into one shared line (like the swing bar on the resource bars); at 2
-- they touch (a 2 px line); above that the background shows between them.
local SPACING = 1
local ATTEMPT_SIZE = 48                   -- the attempt slot's size, frame ring included
-- Which crescent the attempt slot sits outside of: "LEFT" (the DPS crescent) or "RIGHT" (the
-- threat crescent).
local STAGE_SIDE = "LEFT"
-- px from that crescent's outer edge (at its mid height) to the attempt slot's border (or its
-- frame, without the border). The edge curves away from the slot above and below, so the
-- corners have more room than the middle.
local STAGE_GAP = 40
local SHOW_BORDER = true                  -- Blizzard's action bar border around the attempt slot
-- The main action bar's border offsets around its 45 px buttons (MainActionBar.xml BorderArt):
-- left, top, right, bottom. Scaled with the button.
local BAR_BORDER = { 6, 6, 4, 5 }
-- Spells whose cooldown is exactly the global cooldown, first found wins: retail's 61304, and
-- 29515 on _forever_, which has no 61304 (Yara: Compatibility.GcdSpellId).
local GCD_SPELLS = { 61304, 29515 }
local PREVIEW_GCD = 1.5                   -- preview shows a GCD swipe this long
local CASTING_DIM = 0.55                  -- icon brightness while casting
local SWEEP_COLOR = { 1.0, 0.85, 0.45, 0.45 } -- additive fill over the icon while casting
local INTERRUPTED_TINT = { 1.0, 0.35, 0.35 }
local X_COLOR = { 1.0, 0.15, 0.10, 1 }
local X_WIDTH = 3
local DEBUG_EVENTS = 12                   -- cast events kept for /tui casts debug
local SETTLE_WINDOW = 0.3                 -- s after a cast ends in which its repeat events
                                          -- (FAILED after INTERRUPTED, ...) are ignored
-- Press: shrink to PRESS_SCALE and dim to PRESS_DIM brightness over PRESS_DOWN s, then
-- spring back over PRESS_UP s. Short and calm, so mashing a key reads as a tapping button.
local PRESS_SCALE = 0.85
local PRESS_DIM = 0.55
local PRESS_DOWN, PRESS_UP = 0.04, 0.10
-- s without a cast event after which the attempt slot empties (each press, even a failed one,
-- is an event): the press animation plus IDLE_GRACE of wiggle room, so a short pause while
-- mashing doesn't blink the icon out.
local IDLE_GRACE = 0.25
local IDLE_CLEAR = PRESS_DOWN + PRESS_UP + IDLE_GRACE
local PREVIEW_PRESS = 1                   -- preview presses the attempt slot every this many s
local PREVIEW_ICONS = { 132155, 132355, 132340, 132223, 132369 } -- Rend, MS, Slam, OP, WW

local GetSpellTexture = C_Spell and C_Spell.GetSpellTexture
local CreateDuration = C_DurationUtil and C_DurationUtil.CreateDuration

local IsSecret = ns.IsSecret

-- The documentation calls GetElapsedPercent "a percentage value" without saying whether it
-- runs 0..1 or 0..100. Measure it once on a duration of our own (never secret) at 50%.
local FULL = 1
if CreateDuration then
    local probe = CreateDuration()
    probe:SetTimeFromStart(GetTime() - 1, 2)
    local ok, half = pcall(probe.GetElapsedPercent, probe)
    if ok and not IsSecret(half) and type(half) == "number" and half > 1.5 then
        FULL = 100
    end
end

-- Frames --------------------------------------------------------------------------

local BUTTON_SCALE = ATTEMPT_SIZE / 45    -- Blizzard's art is laid out for a 45 px button
local function BorderExtent(i)
    return SHOW_BORDER and BAR_BORDER[i] * BUTTON_SCALE or 0
end
local BORDER_LEFT, BORDER_TOP = BorderExtent(1), BorderExtent(2)
local BORDER_RIGHT, BORDER_BOTTOM = BorderExtent(3), BorderExtent(4)

-- Both parts draw in front of the scrolling combat text, like the cooldown manager.
local row = CreateFrame("Frame", "TrashUICastHistory", UIParent)
row:SetSize(SLOTS * SIZE, SIZE)            -- widened by the spacing in Layout
ns.SetLayer(row)

-- The attempt slot's frame: the button plus its border.
local stage = CreateFrame("Frame", "TrashUICastStage", UIParent)
stage:SetSize(BORDER_LEFT + ATTEMPT_SIZE + BORDER_RIGHT, BORDER_TOP + ATTEMPT_SIZE + BORDER_BOTTOM)
ns.SetLayer(stage)
stage:Hide()

local slots = {}                          -- history, slots[1] is the leftmost (made below)

local function Layout()
    local px = ns.PixelSize(row)
    local function Snap(value)
        return math.floor(value / px + 0.5) * px
    end
    -- History icons SPACING physical px apart, each with a 1 physical px border.
    row:SetWidth(SLOTS * SIZE + (SLOTS - 1) * SPACING * px)
    for i, slot in ipairs(slots) do
        slot:ClearAllPoints()
        slot:SetPoint("LEFT", row, "LEFT", (i - 1) * (SIZE + SPACING * px), 0)
        ns.OutlinePixel(slot.border, slot)
    end
    -- History flush under the cast bar: the icons' 1 px top borders share the cast bar's
    -- bottom border line.
    local base = ns.castBar
    row:ClearAllPoints()
    if base then
        row:SetPoint("TOP", base, "BOTTOM", 0, -px)
    else
        row:SetPoint("CENTER", UIParent, "CENTER", 0, -320)
    end
    -- Attempt slot outside the STAGE_SIDE crescent: its border's near edge STAGE_GAP beyond
    -- the crescent's outer edge, the button (not the uneven border) centered on that edge's mid
    -- height. The edge comes from the crescent's shape data (outerX is measured on the left
    -- crescent; the right one is its mirror image).
    local gap = Snap(STAGE_GAP)
    local raise = Snap((BORDER_TOP - BORDER_BOTTOM) / 2)
    local left = STAGE_SIDE == "LEFT"
    local crescent, shape = left and ns.dpsCrescent or ns.threatCrescent, ns.CrescentShape
    stage:ClearAllPoints()
    if crescent and shape then
        local y = shape.innerY * crescent:GetHeight()
        if left then
            local x = shape.outerX * crescent:GetWidth()
            stage:SetPoint("RIGHT", crescent, "BOTTOMLEFT", x - gap, y + raise)
        else
            local x = (1 - shape.outerX) * crescent:GetWidth()
            stage:SetPoint("LEFT", crescent, "BOTTOMLEFT", x + gap, y + raise)
        end
    elseif left then
        stage:SetPoint("RIGHT", UIParent, "CENTER", -215 - gap, raise) -- about the outer edge
    else
        stage:SetPoint("LEFT", UIParent, "CENTER", 215 + gap, raise) -- about the outer edge
    end
end

local function CreateX(parent, angle, size)
    local line = parent:CreateTexture(nil, "OVERLAY")
    line:SetColorTexture(X_COLOR[1], X_COLOR[2], X_COLOR[3], X_COLOR[4])
    line:SetSize(size * 0.95, X_WIDTH)
    line:SetPoint("CENTER")
    line:SetRotation(math.rad(angle))
    return line
end

-- History slot: a square icon with a 1 physical px black border (both placed in Layout).
local function CreateHistorySlot()
    local slot = CreateFrame("Frame", nil, row)
    slot:SetSize(SIZE, SIZE)

    slot.border = slot:CreateTexture(nil, "BACKGROUND")
    slot.border:SetColorTexture(0, 0, 0, 1)

    slot.icon = slot:CreateTexture(nil, "ARTWORK")
    slot.icon:SetAllPoints()
    slot.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

    local marks = CreateFrame("Frame", nil, slot)
    marks:SetAllPoints()
    marks:SetFrameLevel(slot:GetFrameLevel() + 2)
    slot.x = { CreateX(marks, 45, SIZE), CreateX(marks, -45, SIZE) }

    slot:Hide()
    return slot
end

for i = 1, SLOTS do
    slots[i] = CreateHistorySlot()
end

-- Attempt slot, laid out like ActionButtonTemplate (a 45 px button) scaled to ATTEMPT_SIZE:
-- the icon fills the button under a centered 64 px icon mask (rounded corners), and the
-- 46 x 45 frame art sits on top from the top left. (The mask shows about 41 of the button's
-- 45 px, so the visible icon is a little smaller than the button.) Layers, bottom to top: icon
-- and press shade, the GCD swipe and the cast sweep (child frames), the frame art (child
-- frame, so it covers their square corners), the interrupted X.
local attemptSlot = CreateFrame("Frame", nil, stage)
attemptSlot:SetSize(ATTEMPT_SIZE, ATTEMPT_SIZE)
attemptSlot:SetPoint("TOPLEFT", stage, "TOPLEFT", BORDER_LEFT, -BORDER_TOP)
attemptSlot:EnableMouse(false)
attemptSlot:Hide()

local iconMask = attemptSlot:CreateMaskTexture()
iconMask:SetAtlas("UI-HUD-ActionBar-IconFrame-Mask")
iconMask:SetSize(64 * BUTTON_SCALE, 64 * BUTTON_SCALE)
iconMask:SetPoint("CENTER")

attemptSlot.icon = attemptSlot:CreateTexture(nil, "ARTWORK")
attemptSlot.icon:SetAllPoints()
attemptSlot.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
attemptSlot.icon:AddMaskTexture(iconMask)

-- Press dimming: a black overlay whose alpha rises and falls (it rests at 0), so the
-- slot's own alpha is never touched.
local pressShade = attemptSlot:CreateTexture(nil, "ARTWORK", nil, 1)
pressShade:SetAllPoints(attemptSlot.icon)
pressShade:SetColorTexture(0, 0, 0, 1)
pressShade:AddMaskTexture(iconMask)
pressShade:SetAlpha(0)

-- Blizzard's main action bar border, behind the button. On the stage, not the slot, so the
-- press animation (which scales the slot) leaves it still; anchors ignore animations.
if SHOW_BORDER then
    local border = stage:CreateTexture(nil, "BACKGROUND")
    border:SetAtlas("UI-HUD-ActionBar-Frame")
    border:SetPoint("TOPLEFT", attemptSlot, "TOPLEFT", -BORDER_LEFT, BORDER_TOP)
    border:SetPoint("BOTTOMRIGHT", attemptSlot, "BOTTOMRIGHT", BORDER_RIGHT, -BORDER_BOTTOM)
end

-- Global cooldown swipe, inset to the visible icon (41 of 45 px). No end flash or numbers:
-- it runs after nearly every cast.
local gcdSwipe = CreateFrame("Cooldown", nil, attemptSlot, "CooldownFrameTemplate")
local inset = ATTEMPT_SIZE * 2 / 45
gcdSwipe:SetPoint("TOPLEFT", inset, -inset)
gcdSwipe:SetPoint("BOTTOMRIGHT", -inset, inset)
gcdSwipe:SetDrawBling(false)
gcdSwipe:SetDrawEdge(false)
gcdSwipe:SetHideCountdownNumbers(true)

local sweep = CreateFrame("StatusBar", nil, attemptSlot)
sweep:SetAllPoints()
sweep:SetStatusBarTexture("Interface\\Buttons\\WHITE8X8")
sweep:GetStatusBarTexture():SetBlendMode("ADD")
sweep:SetStatusBarColor(SWEEP_COLOR[1], SWEEP_COLOR[2], SWEEP_COLOR[3], SWEEP_COLOR[4])
sweep:SetMinMaxValues(0, FULL)
sweep:SetValue(0)
sweep:Hide()
attemptSlot.sweep = sweep

local art = CreateFrame("Frame", nil, attemptSlot)
art:SetAllPoints()
art:SetFrameLevel(math.max(sweep:GetFrameLevel(), gcdSwipe:GetFrameLevel()) + 1)
local function FrameArt(atlas)
    local texture = art:CreateTexture(nil, "OVERLAY")
    texture:SetAtlas(atlas)
    texture:SetSize(46 * BUTTON_SCALE, 45 * BUTTON_SCALE)
    texture:SetPoint("TOPLEFT")
    return texture
end
FrameArt("UI-HUD-ActionBar-IconFrame")
local castingFrame = FrameArt("UI-HUD-ActionBar-IconFrame-Down") -- shown while casting
castingFrame:Hide()
local pressFrame = FrameArt("UI-HUD-ActionBar-IconFrame-Down")   -- flashed by a failed press
pressFrame:SetAlpha(0)
attemptSlot.castingFrame = castingFrame

local attemptMarks = CreateFrame("Frame", nil, attemptSlot)
attemptMarks:SetAllPoints()
attemptMarks:SetFrameLevel(art:GetFrameLevel() + 1)
attemptSlot.x = {
    CreateX(attemptMarks, 45, ATTEMPT_SIZE),
    CreateX(attemptMarks, -45, ATTEMPT_SIZE),
}

-- Failed press. Within a group finished animations hold their end state and effects combine,
-- so the second scale undoes the first.
local press = attemptSlot:CreateAnimationGroup()
local function PressStep(order, duration, smoothing)
    local scale = press:CreateAnimation("Scale")
    scale:SetOrder(order)
    scale:SetDuration(duration)
    scale:SetOrigin("CENTER", 0, 0)
    if smoothing then
        scale:SetSmoothing(smoothing)
    end
    return scale
end
local function PressFade(target, order, duration, from, to, smoothing)
    local fade = press:CreateAnimation("Alpha")
    fade:SetTarget(target)
    fade:SetOrder(order)
    fade:SetDuration(duration)
    fade:SetFromAlpha(from)
    fade:SetToAlpha(to)
    if smoothing then
        fade:SetSmoothing(smoothing)
    end
end
PressStep(1, PRESS_DOWN):SetScale(PRESS_SCALE, PRESS_SCALE)
PressStep(2, PRESS_UP, "OUT"):SetScale(1 / PRESS_SCALE, 1 / PRESS_SCALE)
PressFade(pressShade, 1, PRESS_DOWN, 0, 1 - PRESS_DIM)
PressFade(pressShade, 2, PRESS_UP, 1 - PRESS_DIM, 0, "OUT")
PressFade(pressFrame, 1, PRESS_DOWN, 0, 1)
PressFade(pressFrame, 2, PRESS_UP, 1, 0, "OUT")

-- State and drawing -----------------------------------------------------------------

local entries = {}                        -- history, newest first: { texture, state }
local attempt                             -- { texture, state, castBarID, channel, settled }
local preview = false
local inCombat = false
local lastActivity = 0                    -- GetTime() of the last cast event
local saved, previewTicker, previewGcdTicker

-- state: "casting", "ok", "failed" (attempt slot only: shown plainly, it plays a press) or
-- "interrupted".
local function Draw(slot, e)
    if not e then
        slot:Hide()
        return
    end
    slot.icon:SetTexture(e.texture)
    local state = e.state
    if state == "casting" then
        slot.icon:SetVertexColor(CASTING_DIM, CASTING_DIM, CASTING_DIM)
    elseif state == "interrupted" then
        slot.icon:SetVertexColor(INTERRUPTED_TINT[1], INTERRUPTED_TINT[2], INTERRUPTED_TINT[3])
    else
        slot.icon:SetVertexColor(1, 1, 1)
    end
    if slot.sweep then
        slot.sweep:SetShown(state == "casting")
        slot.castingFrame:SetShown(state == "casting")
    end
    for _, line in ipairs(slot.x) do
        line:SetShown(state == "interrupted")
    end
    slot:Show()
end

local function Render()
    for i = 1, SLOTS do
        Draw(slots[SLOTS + 1 - i], entries[i]) -- newest entry in the rightmost slot
    end
    Draw(attemptSlot, attempt)
end

-- The attempt slot shows in combat (and in preview); the history always.
local function UpdateStageShown()
    stage:SetShown(inCombat or preview)
end

local function Push(texture, state)
    table.insert(entries, 1, { texture = texture, state = state })
    entries[SLOTS + 1] = nil
end

local function PlayPress()
    press:Stop()
    press:Play()
end

-- The icon may be secret: returned as is, never tested (a secret has no truth value).
local function Texture(spellID)
    if not GetSpellTexture then
        return nil
    end
    local ok, texture = pcall(GetSpellTexture, spellID)
    if ok then
        return texture
    end
    return nil
end

-- True if castBarID is the attempt slot's cast (castBarID is never secret).
local function IsAttempt(castBarID)
    return attempt ~= nil and castBarID ~= nil and attempt.castBarID == castBarID
end

local function IsCasting(castBarID)
    return IsAttempt(castBarID) and attempt.state == "casting"
end

-- An event for the attempt's cast right after it ended (e.g. FAILED after INTERRUPTED, or a
-- second SUCCEEDED): nothing more to show. Limited to SETTLE_WINDOW, because the API docs
-- don't say whether castBarID is unique per cast or reused, and a reused ID must not swallow
-- the next real cast.
local function IsSettled(castBarID)
    return IsAttempt(castBarID) and attempt.state ~= "casting" and attempt.settled ~= nil
        and GetTime() - attempt.settled < SETTLE_WINDOW
end

-- While casting, the sweep follows the cast every frame.
local function UpdateSweep()
    if not (attempt and attempt.state == "casting") or preview then
        return
    end
    local getDuration = attempt.channel and UnitChannelDuration or UnitCastingDuration
    if not getDuration then
        return
    end
    local ok, duration = pcall(getDuration, "player")
    if ok and duration then
        attemptSlot.sweep:SetValue(duration:GetElapsedPercent())
    end
end

-- Empty the attempt slot once the buttons have been left alone for IDLE_CLEAR s.
local function ClearIfIdle()
    if attempt and attempt.state ~= "casting" and not preview
        and GetTime() - lastActivity > IDLE_CLEAR then
        attempt = nil
        Render()
    end
end

row:SetScript("OnUpdate", function()
    pcall(UpdateSweep)
    ClearIfIdle()
end)

-- Global cooldown -----------------------------------------------------------------

local gcdSpell                            -- first of GCD_SPELLS this client knows, or nil
local gcdState = "not checked"            -- for /tui casts debug

local function FindGcdSpell()
    if not (C_Spell and C_Spell.GetSpellCooldown) then
        return nil
    end
    for _, id in ipairs(GCD_SPELLS) do
        local ok, info = pcall(C_Spell.GetSpellCooldown, id)
        if ok and info then
            return id
        end
    end
end

-- On SPELL_UPDATE_COOLDOWN: while the GCD runs, (re)apply its duration object, which also
-- picks up a GCD starting right as the last one ends; clear the swipe when it is over.
local function UpdateGcd()
    if preview or not gcdSpell then
        return
    end
    local ok, info = pcall(C_Spell.GetSpellCooldown, gcdSpell)
    if not (ok and info) then
        gcdState = "no cooldown info for " .. gcdSpell
        return
    end
    if not info.isActive then             -- NeverSecret
        gcdSwipe:Clear()
        gcdState = "idle"
        return
    end
    local okDuration, duration = pcall(C_Spell.GetSpellCooldownDuration, gcdSpell, false)
    if okDuration and duration
        and pcall(gcdSwipe.SetCooldownFromDurationObject, gcdSwipe, duration) then
        gcdState = "swiping"
    else
        gcdState = "active, but the swipe could not be set"
    end
end

-- Events --------------------------------------------------------------------------

local handlers = {}

local function StartCast(spellID, castBarID, channel)
    attempt = {
        texture = Texture(spellID), state = "casting", castBarID = castBarID, channel = channel,
    }
    attemptSlot.sweep:SetValue(0)
    Render()
    PlayPress()                           -- the press that started the cast
end

function handlers.UNIT_SPELLCAST_START(spellID, castBarID)
    StartCast(spellID, castBarID, false)
end

function handlers.UNIT_SPELLCAST_CHANNEL_START(spellID, castBarID)
    StartCast(spellID, castBarID, true)
end

function handlers.UNIT_SPELLCAST_SUCCEEDED(spellID, castBarID)
    if IsSettled(castBarID) then
        return
    end
    if IsCasting(castBarID) then
        attempt.state = "ok"              -- a cast-time spell finishing (or a channel starting)
        attempt.settled = GetTime()
    else
        attempt = { texture = Texture(spellID), state = "ok" } -- an instant
        PlayPress()                       -- (a cast-time spell already played it at START)
    end
    Push(attempt.texture, "ok")
    Render()
end

local function BrokenOff()
    attempt.state = "interrupted"
    attempt.settled = GetTime()
    Push(attempt.texture, "interrupted")
    Render()
end

function handlers.UNIT_SPELLCAST_INTERRUPTED(_, castBarID)
    if IsCasting(castBarID) then
        BrokenOff()
    end
end

function handlers.UNIT_SPELLCAST_FAILED(spellID, castBarID)
    if IsCasting(castBarID) then
        BrokenOff()                       -- broke off mid-cast
        return
    end
    if IsSettled(castBarID) then
        return
    end
    -- A press that never went off. While a cast is in progress the attempt slot keeps showing
    -- it (and just plays the press); otherwise it shows the spell that failed. Never added to
    -- the history.
    if not (attempt and attempt.state == "casting") then
        attempt = { texture = Texture(spellID), state = "failed" }
        Render()
    end
    PlayPress()
end

local debugLog = {}

local function Log(event, spellID, castBarID)
    debugLog[#debugLog + 1] = { GetTime(), event, spellID, castBarID }
    if #debugLog > DEBUG_EVENTS then
        table.remove(debugLog, 1)
    end
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("UI_SCALE_CHANGED")
events:RegisterEvent("DISPLAY_SIZE_CHANGED")
events:RegisterEvent("PLAYER_REGEN_DISABLED")
events:RegisterEvent("PLAYER_REGEN_ENABLED")
events:RegisterEvent("SPELL_UPDATE_COOLDOWN")
for event in pairs(handlers) do
    events:RegisterUnitEvent(event, "player")
end

events:SetScript("OnEvent", function(_, event, ...)
    if event == "PLAYER_ENTERING_WORLD" then
        gcdSpell = FindGcdSpell()
        inCombat = UnitAffectingCombat("player") and true or false
        Layout()
        Render()
        UpdateStageShown()
        return
    elseif event == "UI_SCALE_CHANGED" or event == "DISPLAY_SIZE_CHANGED" then
        Layout()
        return
    elseif event == "PLAYER_REGEN_DISABLED" then
        inCombat = true
        UpdateStageShown()
        return
    elseif event == "PLAYER_REGEN_ENABLED" then
        inCombat = false
        UpdateStageShown()
        return
    elseif event == "SPELL_UPDATE_COOLDOWN" then
        UpdateGcd()
        return
    end
    local _, _, spellID = ...
    local castBarID = select(event == "UNIT_SPELLCAST_INTERRUPTED" and 5 or 4, ...)
    Log(event, spellID, castBarID)
    lastActivity = GetTime()
    if preview then
        return
    end
    local ok, err = pcall(handlers[event], spellID, castBarID)
    if not ok then
        local message = IsSecret(err) and "<secret>" or tostring(err)
        ns:Print("casts: " .. event .. " failed: " .. message)
    end
end)

-- Slash -------------------------------------------------------------------------------

local CastHistory = ns:RegisterModule("casts", {}, {
    { "preview", "toggle sample entries in the cast history" },
    { "debug", "print the last cast events" },
})

local function PreviewGcd()
    if CreateDuration then
        local duration = CreateDuration()
        duration:SetTimeFromStart(GetTime(), PREVIEW_GCD)
        pcall(gcdSwipe.SetCooldownFromDurationObject, gcdSwipe, duration)
    end
end

local function TogglePreview()
    preview = not preview
    if previewTicker then
        previewTicker:Cancel()
    end
    if previewGcdTicker then
        previewGcdTicker:Cancel()
    end
    previewTicker, previewGcdTicker = nil, nil
    if preview then
        saved = { entries = entries, attempt = attempt }
        entries = {}
        for i = 1, SLOTS do
            local state = i == 1 and "interrupted" or "ok"
            entries[i] = { texture = PREVIEW_ICONS[(i - 1) % #PREVIEW_ICONS + 1], state = state }
        end
        attempt = { texture = PREVIEW_ICONS[3], state = "casting" }
        attemptSlot.sweep:SetValue(FULL * 0.6)
        previewTicker = C_Timer.NewTicker(PREVIEW_PRESS, PlayPress)
        PreviewGcd()
        previewGcdTicker = C_Timer.NewTicker(PREVIEW_GCD + 0.5, PreviewGcd)
    else
        entries, attempt = saved.entries, saved.attempt
        press:Stop()
        gcdSwipe:Clear()
    end
    Render()
    UpdateStageShown()
    ns:Print("casts preview " .. (preview
        and "on (a failed press every second, a GCD swipe every 2 s)" or "off"))
end

function CastHistory:OnSlashCommand(args)
    args = args and args:lower() or ""
    if args == "preview" then
        TogglePreview()
    elseif args == "debug" then
        local function describe(v)
            if IsSecret(v) then
                return "<secret>"
            end
            return tostring(v)
        end
        ns:Print(("casts: %d history entries, percent scale 0..%d; last cast events:"):format(
            #entries, FULL))
        ns:Print(("  global cooldown spell %s: %s"):format(tostring(gcdSpell), gcdState))
        if #debugLog == 0 then
            ns:Print("  none yet")
        end
        local now = GetTime()
        for _, e in ipairs(debugLog) do
            ns:Print(("  %.1fs ago %s spell %s castBar %s"):format(now - e[1],
                e[2]:gsub("UNIT_SPELLCAST_", ""), describe(e[3]), describe(e[4])))
        end
    else
        ns:Print("usage: /tui casts preview | debug")
    end
end
