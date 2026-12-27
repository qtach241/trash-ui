local _, ns = ...

-- Two crescents framing the character, both about the current target:
--   left   target health (shown while you have a target)
--   right  your threat on the target (in combat, with an attackable target)
-- Together with the melee range indicator they make up the target-centric HUD.
--
-- The shape is Blizzard's GenericArc_05 spell activation overlay, with its alpha boosted
-- (Tools/build_crescent.py builds Media/CrescentLeft.tga, CrescentRight.tga and
-- CrescentShape.lua). Each crescent is a dark background copy of the texture plus one
-- vertical StatusBar using the same texture as its fill: the bar crops the texture to the fill
-- height, so the arc fills from its bottom tip upward. The bar's min/max are stretched so the
-- value's 0 and 100% land on the arc's visible bottom and top (shape.bottom / shape.top)
-- rather than the texture's edges. Values are secret in combat; they're only ever handed to
-- the StatusBar and FontString, never compared.

local shape = ns.CrescentShape

local MEDIA = "Interface\\AddOns\\TrashUI\\Media\\"
local DISPLAY_HEIGHT = 220                -- on-screen height of each crescent
local CENTER_X = 0                        -- center line the crescents are mirrored around
local TOP_Y = 100                         -- crescents' top tips level with this (the melee indicator's center)
local INNER_GAP = 200                     -- center to each crescent's inner edge, at mid height
local BACKGROUND_COLOR = { 0.0, 0.0, 0.0, 0.8 }
local LABEL_FONT_SIZE = 12
local LABEL_OFFSET_X, LABEL_OFFSET_Y = 14, 0 -- label nudge from the ridge point, inward / up

local TAPPED_COLOR = { 0.50, 0.50, 0.50 } -- target tagged by someone else
local PREVIEW_HEALTH_COLOR = { 1.00, 0.15, 0.10 } -- preview with no target: a hostile red
local THREAT_SECRET_COLOR = { 1.00, 0.50, 0.00 } -- when the threat status is secret
local THREAT_UPDATE_INTERVAL = 0.2

-- Default UI threat colours by status (0 = below 100%, 1 = yellow, 2 = orange, 3 = red).
local STATUS_COLORS = {
    [0] = { 1.00, 1.00, 1.00 },
    [1] = { 1.00, 1.00, 0.47 },
    [2] = { 1.00, 0.60, 0.00 },
    [3] = { 1.00, 0.00, 0.00 },
}

local Interp = Enum.StatusBarInterpolation
local SMOOTH = Interp and Interp.ExponentialEaseOut
local IMMEDIATE = Interp and Interp.Immediate

local IsSecret = ns.IsSecret

local function Unsnap(texture)
    if texture.SetSnapToPixelGrid then
        texture:SetSnapToPixelGrid(false)
        texture:SetTexelSnappingBias(0)
    end
end

-- Size of one physical screen pixel in UIParent units (see PixelUtil.GetPixelToUIUnitFactor).
local function PixelSize()
    local _, physicalHeight = GetPhysicalScreenSize()
    return 768 / physicalHeight / UIParent:GetEffectiveScale()
end

local function SnapToPixel(value, pixel)
    return math.floor(value / pixel + 0.5) * pixel
end

-- Crescent widget --------------------------------------------------------------

local CrescentMixin = {}

-- Anchors the crescent on whole physical pixels. Called again when the UI scale changes.
function CrescentMixin:Layout()
    local pixel = PixelSize()
    self:ClearAllPoints()
    self:SetPoint("BOTTOMLEFT", UIParent, "CENTER",
        SnapToPixel(self.anchorX, pixel), SnapToPixel(self.anchorY, pixel))
end

-- max: the value that fills the crescent. The bar's fill height is (value - min) / (max - min)
-- of the texture; pick min/max so that is shape.bottom at 0 and shape.top at max.
function CrescentMixin:SetMax(max)
    local span = max / (shape.top - shape.bottom)
    local min = -shape.bottom * span
    self.bar:SetMinMaxValues(min, min + span)
end

-- value may be secret. smooth: ease toward it (else jump).
function CrescentMixin:SetValue(value, smooth)
    local interpolation = smooth and SMOOTH or IMMEDIATE
    if interpolation then
        self.bar:SetValue(value, interpolation)
    else
        self.bar:SetValue(value)
    end
end

function CrescentMixin:SetColor(r, g, b)
    self.bar:SetStatusBarColor(r, g, b)
end

-- side: "LEFT" (opens toward the character on the right) or "RIGHT" (mirror image).
local function CreateCrescent(name, side)
    local height = DISPLAY_HEIGHT
    local width = height * shape.width / shape.height
    local left = side == "LEFT"
    local texture = MEDIA .. (left and "CrescentLeft" or "CrescentRight")

    local frame = CreateFrame("Frame", name, UIParent)
    Mixin(frame, CrescentMixin)
    frame:SetSize(width, height)
    ns.SetLayer(frame)

    -- Inner edge INNER_GAP from the center line; the arc's visible top (the top of the fill
    -- range) at TOP_Y.
    local innerX = left and shape.innerX or (1 - shape.innerX)
    frame.anchorX = CENTER_X + (left and -INNER_GAP or INNER_GAP) - innerX * width
    frame.anchorY = TOP_Y - shape.top * height

    local background = frame:CreateTexture(nil, "BACKGROUND")
    background:SetTexture(texture)
    background:SetAllPoints()
    background:SetVertexColor(BACKGROUND_COLOR[1], BACKGROUND_COLOR[2], BACKGROUND_COLOR[3], BACKGROUND_COLOR[4])
    Unsnap(background)

    local bar = CreateFrame("StatusBar", nil, frame)
    bar:SetAllPoints()
    bar:SetOrientation("VERTICAL")
    bar:SetStatusBarTexture(texture)
    Unsnap(bar:GetStatusBarTexture())
    frame.bar = bar
    frame:SetMax(1)
    frame:SetValue(0)

    -- Percentage label near the top end of the arc, nudged toward the character. On a child
    -- frame above the bar so the fill never covers it.
    local labelFrame = CreateFrame("Frame", nil, frame)
    labelFrame:SetAllPoints()
    labelFrame:SetFrameLevel(bar:GetFrameLevel() + 5)
    local label = labelFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlightOutline")
    local path, _, flags = label:GetFont()
    label:SetFont(path, LABEL_FONT_SIZE, flags)
    local labelX = (left and shape.labelX or (1 - shape.labelX)) * width
    label:SetPoint("CENTER", frame, "BOTTOMLEFT",
        labelX + (left and LABEL_OFFSET_X or -LABEL_OFFSET_X), shape.labelY * height + LABEL_OFFSET_Y)
    frame.label = label

    frame:Layout()
    frame:Hide()
    return frame
end

-- Errors in one update can't stop the others; each distinct error is printed once.
local reportedErrors = {}
local function Try(what, fn, ...)
    local ok, err = pcall(fn, ...)
    if not ok then
        local message = IsSecret(err) and "<secret error>" or tostring(err)
        if not reportedErrors[what .. message] then
            reportedErrors[what .. message] = true
            ns:Print(("crescents: %s failed: %s"):format(what, message))
        end
    end
end

-- Target health (left) -------------------------------------------------------------

local health = CreateCrescent("TrashUIHealthCrescent", "LEFT")
health:SetMax(1) -- UnitHealthPercent: 0..1
ns.healthCrescent = health

-- UnitHealthPercent is secret, so it can't be multiplied by 100 here: a curve mapping 0..1 to
-- 0..100 is evaluated by the game and the secret result goes straight to the FontString.
local percentCurve
if C_CurveUtil and C_CurveUtil.CreateCurve then
    local ok, curve = pcall(C_CurveUtil.CreateCurve)
    if ok and curve then
        curve:AddPoint(0, 0)
        curve:AddPoint(1, 100)
        percentCurve = curve
    end
end

local function ClassColor(unit)
    local _, classFile = UnitClass(unit)
    if not classFile then
        return nil
    end
    local color = C_ClassColor and C_ClassColor.GetClassColor and C_ClassColor.GetClassColor(classFile)
    color = color or (RAID_CLASS_COLORS and RAID_CLASS_COLORS[classFile])
    if color then
        return color.r, color.g, color.b
    end
end

-- Players in their class colour, mobs tagged by someone else grey, everything else in the
-- target frame's selection colour (red hostile, yellow neutral, green friendly).
local function UpdateHealthColor()
    if UnitIsPlayer("target") then
        local r, g, b = ClassColor("target")
        if r then
            health:SetColor(r, g, b)
            return
        end
    end
    if UnitIsTapDenied("target") then
        health:SetColor(TAPPED_COLOR[1], TAPPED_COLOR[2], TAPPED_COLOR[3])
        return
    end
    local r, g, b = UnitSelectionColor("target")
    health:SetColor(r, g, b)
end

-- Instant, not eased: the label can't follow an easing bar (its animated value is secret), so
-- an eased bar would briefly disagree with the label on fast changes.
local function UpdateHealth()
    Try("target health", function()
        health:SetValue(UnitHealthPercent("target", false), false)
    end)
    Try("target health label", function()
        if percentCurve then
            health.label:SetFormattedText("%.0f%%", UnitHealthPercent("target", false, percentCurve))
        end
    end)
end

-- Threat (right) -----------------------------------------------------------------

local threat = CreateCrescent("TrashUIThreatCrescent", "RIGHT")
threat:SetMax(100)
ns.threatCrescent = threat

-- UnitDetailedThreatSituation("player", "target") -> rawPercentage (4th return): threat
-- relative to the mob's primary target; can exceed 100 (the bar is simply full) and stops
-- updating once the player becomes the primary target, so 100 is shown while tanking. The
-- values may be secret; then the raw value goes straight to the bar, without the tanking
-- override or status colouring. smooth: ease (polling updates); false on a target change.
local function UpdateThreat(smooth)
    local isTanking, status, _, raw = UnitDetailedThreatSituation("player", "target")
    if not IsSecret(raw) and raw == nil then
        threat:SetValue(0, false)
        threat.label:SetText("")
        return
    end

    if IsSecret(raw) or IsSecret(status) or IsSecret(isTanking) then
        threat:SetColor(THREAT_SECRET_COLOR[1], THREAT_SECRET_COLOR[2], THREAT_SECRET_COLOR[3])
        threat:SetValue(raw, smooth)
        -- A secret can be formatted by the FontString but not compared: no tanking override.
        if not pcall(threat.label.SetFormattedText, threat.label, "%.0f%%", raw) then
            threat.label:SetText("?%")
        end
        return
    end

    local c = STATUS_COLORS[status] or STATUS_COLORS[0]
    threat:SetColor(c[1], c[2], c[3])
    local percent = isTanking and 100 or raw
    threat:SetValue(percent, smooth)
    threat.label:SetFormattedText("%.0f%%", percent)
end

-- Live threat only exists for an attackable target. Without one (e.g. in preview), polling
-- would reset the crescent to empty and wipe the preview sample.
local function HasAttackableTarget()
    return UnitExists("target") and UnitCanAttack("player", "target")
end

local sinceThreatUpdate = 0
threat:SetScript("OnUpdate", function(_, elapsed)
    sinceThreatUpdate = sinceThreatUpdate + elapsed
    if sinceThreatUpdate >= THREAT_UPDATE_INTERVAL then
        sinceThreatUpdate = 0
        if HasAttackableTarget() then
            Try("threat", UpdateThreat, true)
        end
    end
end)

-- Visibility and events ------------------------------------------------------------

local inCombat = false
local preview = false

-- Called on target change, combat change and login: shows or hides each crescent and jumps
-- it to the current values (no easing from the previous target's value).
local function Refresh()
    local hasTarget = UnitExists("target")
    local showHealth = hasTarget or preview
    health:SetShown(showHealth)
    if hasTarget then
        Try("target health colour", UpdateHealthColor)
        UpdateHealth()
    elseif preview then
        health:SetColor(PREVIEW_HEALTH_COLOR[1], PREVIEW_HEALTH_COLOR[2], PREVIEW_HEALTH_COLOR[3])
        health:SetValue(0.6, false)
        health.label:SetText("60%")
    end

    local attackable = HasAttackableTarget()
    local showThreat = (inCombat and attackable) or preview
    threat:SetShown(showThreat)
    if attackable then
        Try("threat", UpdateThreat, false)
    elseif preview then
        threat:SetColor(STATUS_COLORS[2][1], STATUS_COLORS[2][2], STATUS_COLORS[2][3])
        threat:SetValue(40, false)
        threat.label:SetText("40%")
    end
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("UI_SCALE_CHANGED")
events:RegisterEvent("DISPLAY_SIZE_CHANGED")
events:RegisterEvent("PLAYER_REGEN_DISABLED")
events:RegisterEvent("PLAYER_REGEN_ENABLED")
events:RegisterEvent("PLAYER_TARGET_CHANGED")
events:RegisterUnitEvent("UNIT_HEALTH", "target")
events:RegisterUnitEvent("UNIT_MAXHEALTH", "target")
events:RegisterUnitEvent("UNIT_FACTION", "target")
events:RegisterUnitEvent("UNIT_FLAGS", "target")
events:RegisterEvent("UNIT_THREAT_LIST_UPDATE")
events:RegisterEvent("UNIT_THREAT_SITUATION_UPDATE")

events:SetScript("OnEvent", function(_, event)
    if event == "UI_SCALE_CHANGED" or event == "DISPLAY_SIZE_CHANGED" then
        health:Layout()
        threat:Layout()
    elseif event == "PLAYER_ENTERING_WORLD" then
        inCombat = UnitAffectingCombat("player") and true or false
        health:Layout()
        threat:Layout()
        Refresh()
    elseif event == "PLAYER_REGEN_DISABLED" then
        inCombat = true
        Refresh()
    elseif event == "PLAYER_REGEN_ENABLED" then
        inCombat = false
        Refresh()
    elseif event == "PLAYER_TARGET_CHANGED" then
        Refresh()
    elseif event == "UNIT_HEALTH" or event == "UNIT_MAXHEALTH" then
        UpdateHealth()
    elseif event == "UNIT_FACTION" or event == "UNIT_FLAGS" then
        -- Tagging and hostility changes (e.g. a mob tapped by someone else turns grey).
        Refresh()
    elseif threat:IsShown() and HasAttackableTarget() then
        Try("threat", UpdateThreat, true)
    end
end)

-- Slash ------------------------------------------------------------------------------

local Crescents = ns:RegisterModule("crescents", {}, {
    { "preview", "toggle both crescents with sample values" },
})

function Crescents:OnSlashCommand(args)
    if args and args:lower() == "preview" then
        preview = not preview
        ns:Print("crescents preview " .. (preview and "on" or "off"))
        Refresh()
    else
        ns:Print("usage: /tui crescents preview")
    end
end

local Threat = ns:RegisterModule("threat", {}, {
    { "debug", "print raw threat values for current target" },
})

local function PrintThreatDebug()
    if not UnitExists("target") then
        ns:Print("no target")
        return
    end
    local isTanking, status, scaled, raw, rawThreat = UnitDetailedThreatSituation("player", "target")
    local function describe(v)
        return IsSecret(v) and "<secret>" or tostring(v)
    end
    ns:Print(("threat: isTanking %s, status %s, scaled %s, raw %s, rawThreat %s"):format(
        describe(isTanking), describe(status), describe(scaled), describe(raw), describe(rawThreat)))
end

function Threat:OnSlashCommand(args)
    if args and args:lower() == "debug" then
        PrintThreatDebug()
    else
        ns:Print("usage: /tui threat debug")
    end
end
