local _, ns = ...

-- Timeline: during a raid boss encounter, a chart of the boss's health over the fight, against
-- the most recent kill of that boss (Config\Timeline.lua describes it). The boss is boss1, the
-- unit the game gives an engaged raid boss (its boss frame).
--
-- Boss health is a secret value: the addon can't read it, compare it or keep it. So this pull's
-- curve is drawn without reading it: the plot is a row of thin vertical StatusBars (columns),
-- one per time slot. The now line's column is handed UnitHealthPercent(unit) on every update
-- (StatusBar:SetValue accepts secret values) and keeps its last value once the now line moves
-- on, so the columns behind it are the health history. The reference kill and the times are
-- plain numbers, drawn with Line regions.
--
-- The now line carries two labels: the reference kill's health at this time (a plain number)
-- and this pull's health against it, "-6%". The difference can't be worked out here (it's
-- arithmetic on a secret), so the game does it: UnitHealthPercent takes a curve, and a curve
-- from (0, -ref) to (1, 100 - ref), rebuilt on every update, turns the health into the
-- difference. The secret result goes straight to SetFormattedText. The label is anchored to
-- the top of the now column's bar, so it rides on this pull's health without reading it.
--
-- Ideal casts (the class config's `timeline` cooldowns), from the reference kill alone, so
-- they stay put: the last cast of each ends as the reference boss dies; as many earlier casts
-- as fit go as early as they can (on the pull, then each time it's ready again), which leaves
-- the last one the most slack. Each is drawn at the top of the plot as an icon on a line, over
-- a bar as long as its buff.
--
-- Casts this pull: when you cast one of those cooldowns (UNIT_SPELLCAST_SUCCEEDED, as
-- CastSounds.lua hears it), its icon goes at the bottom of the plot at that time, and while
-- its buff lasts this pull's columns take the cooldown's `activeColor` instead of red.
--
-- APIs (forever API documentation):
--   ENCOUNTER_START (encounterID, encounterName, difficultyID, groupSize)
--   ENCOUNTER_END (encounterID, encounterName, difficultyID, groupSize, success)
--   GetInstanceInfo()   its second result, instanceType, is "raid" in a raid
--   UnitHealthPercent(unit, usePredicted [, curve])  0-1 (or the curve's value), secret:
--                                            only ever passed to SetValue / SetFormattedText
--   C_CurveUtil.CreateCurve, curve:ClearPoints / AddPoint(x, y)   linear between points
--   StatusBar:GetStatusBarTexture   the fill, which the live label is anchored to
--   UNIT_SPELLCAST_SUCCEEDED (unit, castGUID, spellID)   your casts
--   C_Spell.GetSpellName(spellID)   a cast's name, to match by name
--   UnitExists(unit)
--   Line:SetStartPoint / SetEndPoint / SetThickness  the reference line and the markers

local config = ns.TimelineConfig or {}
local layout = config.layout or {}
local data = ns.TimelineData or {}

local WIDTH = layout.width or 320
local HEIGHT = layout.height or 140
local MARGIN = config.margin or 0.15
local NO_REFERENCE = config.noReference or 300
local HOLD = config.hold or 15
local BOSS_UNIT = "boss1"

local MAX_COLUMNS = math.floor(WIDTH / 2)  -- columns at most: 2 units wide each
local MIN_SLOT = 0.25                      -- s per column at least
local MAX_SEGMENTS = 480                   -- reference line segments at most
local UPDATE_INTERVAL = 0.05               -- s between updates of the now line and column
local TEST_LENGTH = 25                     -- s a test pull takes, however long the kill was
local TEST_PACE = 0.93                     -- the test pull's time to kill, vs the reference

local BACKGROUND_COLOR = { 0, 0, 0, 0.30 }
local BORDER_COLOR = { 0, 0, 0, 0.5 }
local GRID_COLOR = { 1, 1, 1, 0.08 }
local COLUMN_COLOR = { 0.80, 0.15, 0.12, 0.40 }
local REFERENCE_COLOR = { 1.00, 0.82, 0.20, 0.85 }
local REFERENCE_THICKNESS = 2
local NOW_COLOR = { 1, 1, 1, 0.75 }
local NOW_THICKNESS = 2
local KILL_COLOR = { 1.00, 0.82, 0.20, 0.25 }   -- the reference kill's end, a faint vertical line
local CAST_COLOR = { 1.00, 0.55, 0.10 }         -- a cooldown's default colour
local CAST_LINE_ALPHA = 0.6                      -- an ideal cast's line
local CAST_WINDOW_ALPHA = 0.8                    -- the bar as long as its buff
local CAST_WINDOW_HEIGHT = 3
local CAST_ICON = 16
local ACTIVE_ALPHA = 0.5                         -- columns while a cooldown's buff lasts
local TEST_CAST_DELAY = 2                        -- s (fight time) a test pull casts after ideal
local MARK_ICON = 16                             -- room above the plot for icons at the top
local FONT_SIZE = 12
local NOW_FONT_SIZE = 11

local Timeline = ns:RegisterModule("timeline", {}, {
    { "test [encounterID]", "play a sped-up sample pull (the latest reference kill by default)" },
    { "list", "list the reference kills" },
    { "plan [encounterID]", "print the ideal cooldown casts in a reference kill" },
    { "debug", "print the chart's state" },
    { "hide", "hide the chart" },
})

local Call, IsSecret = ns.Call, ns.IsSecret
local GetSpellTexture = C_Spell and C_Spell.GetSpellTexture

local function FormatTime(t)
    t = math.max(0, math.floor(t + 0.5))
    return ("%d:%02d"):format(math.floor(t / 60), t % 60)
end

local function SetFontSize(fontString, size, flags)
    local path, _, current = fontString:GetFont()
    fontString:SetFont(path, size, flags or current)
end

local function NewCurve()
    if not (C_CurveUtil and C_CurveUtil.CreateCurve) then
        return nil
    end
    local ok, curve = pcall(C_CurveUtil.CreateCurve)
    return ok and curve or nil
end

-- 0-1 to 0-100: this pull's raw percent, when there's no reference to compare with.
local percentCurve = NewCurve()
if percentCurve then
    percentCurve:AddPoint(0, 0)
    percentCurve:AddPoint(1, 100)
end
-- 0-1 to the difference from the reference, rebuilt on every update.
local differenceCurve = NewCurve()

-- Frames ------------------------------------------------------------------------------

local frame = CreateFrame("Frame", "TrashUITimeline", UIParent)
frame:SetSize(WIDTH, HEIGHT)
frame:SetPoint("CENTER", UIParent, "CENTER", layout.x or -560, layout.y or 260)
ns.SetLayer(frame)
frame:Hide()

local background = frame:CreateTexture(nil, "BACKGROUND")
background:SetAllPoints()
background:SetColorTexture(BACKGROUND_COLOR[1], BACKGROUND_COLOR[2], BACKGROUND_COLOR[3], BACKGROUND_COLOR[4])

-- Lines and labels draw above the columns.
local overlay = CreateFrame("Frame", nil, frame)
overlay:SetAllPoints()
overlay:SetFrameLevel(frame:GetFrameLevel() + 5)

local LayoutBorder = ns.AddPixelBorder(frame, overlay,
    BORDER_COLOR[1], BORDER_COLOR[2], BORDER_COLOR[3], BORDER_COLOR[4])

local function NewLine(color, thickness, layer)
    local line = overlay:CreateLine(nil, layer or "ARTWORK")
    line:SetColorTexture(color[1], color[2], color[3], color[4])
    line:SetThickness(thickness)
    return line
end

local function PlaceVertical(line, x)
    line:SetStartPoint("BOTTOMLEFT", frame, x, 0)
    line:SetEndPoint("BOTTOMLEFT", frame, x, HEIGHT)
end

-- Grid: 25 / 50 / 75 %.
for _, fraction in ipairs({ 0.25, 0.5, 0.75 }) do
    local line = NewLine(GRID_COLOR, 1, "BACKGROUND")
    line:SetStartPoint("BOTTOMLEFT", frame, 0, HEIGHT * fraction)
    line:SetEndPoint("BOTTOMLEFT", frame, WIDTH, HEIGHT * fraction)
end

local title = overlay:CreateFontString(nil, "OVERLAY", "GameFontNormal")
title:SetPoint("BOTTOMLEFT", frame, "TOPLEFT", 0, 4 + MARK_ICON)
SetFontSize(title, FONT_SIZE)

local clock = overlay:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
clock:SetPoint("BOTTOMRIGHT", frame, "TOPRIGHT", 0, 4 + MARK_ICON)
SetFontSize(clock, FONT_SIZE)

local startLabel = overlay:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
startLabel:SetPoint("TOPLEFT", frame, "BOTTOMLEFT", 0, -3)
startLabel:SetText("0:00")

local endLabel = overlay:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
endLabel:SetPoint("TOPRIGHT", frame, "BOTTOMRIGHT", 0, -3)

local killLabel = overlay:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
killLabel:SetTextColor(REFERENCE_COLOR[1], REFERENCE_COLOR[2], REFERENCE_COLOR[3])

local killLine = NewLine(KILL_COLOR, 1)
local nowLine = NewLine(NOW_COLOR, NOW_THICKNESS, "OVERLAY")

-- The now line's labels: the reference's health on its left, this pull's on its right.
local referenceNow = overlay:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
SetFontSize(referenceNow, NOW_FONT_SIZE, "OUTLINE")
referenceNow:SetTextColor(REFERENCE_COLOR[1], REFERENCE_COLOR[2], REFERENCE_COLOR[3])
local liveNow = overlay:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
SetFontSize(liveNow, NOW_FONT_SIZE, "OUTLINE")

-- Pools, reused from chart to chart.
local columns, segments, ideals, castIcons = {}, {}, {}, {}

local function Column(i)
    local column = columns[i]
    if not column then
        column = CreateFrame("StatusBar", nil, frame)
        column:SetStatusBarTexture("Interface\\Buttons\\WHITE8X8")
        column:SetStatusBarColor(COLUMN_COLOR[1], COLUMN_COLOR[2], COLUMN_COLOR[3], COLUMN_COLOR[4])
        column:SetOrientation("VERTICAL")
        column:SetMinMaxValues(0, 1)
        columns[i] = column
    end
    return column
end

local function Segment(i)
    segments[i] = segments[i] or NewLine(REFERENCE_COLOR, REFERENCE_THICKNESS)
    return segments[i]
end

local function NewIcon()
    local icon = overlay:CreateTexture(nil, "OVERLAY")
    icon:SetSize(CAST_ICON, CAST_ICON)
    icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    return icon
end

-- An ideal cast: a line at its time, its icon at the top and a bar as long as its buff.
local function Ideal(i)
    local ideal = ideals[i]
    if not ideal then
        ideal = { line = NewLine(CAST_COLOR, 1), icon = NewIcon() }
        ideal.window = overlay:CreateTexture(nil, "ARTWORK")
        ideals[i] = ideal
    end
    return ideal
end

-- A cast this pull: its icon at the bottom.
local function Cast(i)
    castIcons[i] = castIcons[i] or NewIcon()
    return castIcons[i]
end

-- State -------------------------------------------------------------------------------

local chart = {
    running = false,     -- the now line is moving
    test = false,        -- a test pull: simulated time and health
}

local function X(t)
    return math.min(math.max(t / chart.length, 0), 1) * WIDTH
end

-- A reference kill's health (0-100) at t, from its flat { t, percent, ... } pairs: the
-- chart's, unless another is given.
local function ReferenceAt(t, reference)
    reference = reference or chart.reference
    local health = reference and reference.health
    if not health or #health < 2 then
        return nil
    end
    if t <= health[1] then
        return health[2]
    end
    for i = 3, #health, 2 do
        if t <= health[i] then
            local t0, p0, t1, p1 = health[i - 2], health[i - 1], health[i], health[i + 1]
            return t1 == t0 and p1 or p0 + (p1 - p0) * (t - t0) / (t1 - t0)
        end
    end
    return health[#health]
end

-- When the reference boss died: its health line's last point (the encounter can run on).
local function KillTime(reference)
    local health = reference.health
    return #health >= 2 and health[#health - 1] or reference.duration
end

-- The class's timeline cooldowns that you know: { entry, spellID, name, duration, cooldown,
-- row }.
local function KnownCooldowns()
    local known = {}
    for _, entry in ipairs(ns.ClassConfig("timeline") or {}) do
        local spellID = ns.ResolveSpell(entry)
        if spellID then
            known[#known + 1] = { entry = entry, spellID = spellID, name = ns.SpellEntryName(entry),
                duration = entry.duration or 0, cooldown = entry.cooldown or 0, row = #known + 1 }
        end
    end
    return known
end

-- How many casts of a cooldown fit a kill: the last ends as the boss dies, and the earlier
-- ones, a cooldown apart, must all be ready again by then.
local function CastCount(kill, cooldown)
    if not kill or cooldown.cooldown <= 0 then
        return 1
    end
    return math.floor(math.max(0, kill - cooldown.duration) / cooldown.cooldown) + 1
end

-- The ideal casts in a reference kill, in time order: { t, percent, cooldown }.
local function IdealCasts(reference)
    local casts = {}
    local kill = KillTime(reference)
    for _, cooldown in ipairs(KnownCooldowns()) do
        local count = CastCount(kill, cooldown)
        for k = 0, count - 1 do
            -- k = 0 is the last cast, ending as the boss dies. The earlier ones go as early as
            -- they can, on the pull and then each time it's ready again: the more time between
            -- them and the last, the more a faster pull can take before the last one doesn't
            -- fit any more.
            local t = k == 0 and math.max(0, kill - cooldown.duration) or (count - 1 - k) * cooldown.cooldown
            casts[#casts + 1] = { t = t, percent = ReferenceAt(t, reference) or 100,
                cooldown = cooldown }
        end
    end
    table.sort(casts, function(a, b) return a.t < b.t end)
    return casts
end

local function SpellTexture(spellID)
    return Call(GetSpellTexture, spellID) or 134400 -- question mark
end

-- The ideal casts, from the reference kill: one row per cooldown, so casts close together
-- don't cover each other.
local function DrawIdeals(reference)
    local used = 0
    for _, cast in ipairs(reference and IdealCasts(reference) or {}) do
        used = used + 1
        local ideal = Ideal(used)
        local cooldown = cast.cooldown
        local color = cooldown.entry.color or CAST_COLOR
        local x = X(cast.t)
        local top = HEIGHT - 2 - (cooldown.row - 1) * (CAST_ICON + CAST_WINDOW_HEIGHT + 3)
        ideal.line:SetColorTexture(color[1], color[2], color[3], CAST_LINE_ALPHA)
        PlaceVertical(ideal.line, x)
        ideal.icon:SetTexture(SpellTexture(cooldown.spellID))
        ideal.icon:ClearAllPoints()
        ideal.icon:SetPoint("TOPLEFT", frame, "BOTTOMLEFT", x, top)
        ideal.window:SetColorTexture(color[1], color[2], color[3], CAST_WINDOW_ALPHA)
        ideal.window:ClearAllPoints()
        ideal.window:SetPoint("TOPLEFT", frame, "BOTTOMLEFT", x, top - CAST_ICON - 1)
        ideal.window:SetSize(math.max(1, X(cast.t + cooldown.duration) - x), CAST_WINDOW_HEIGHT)
        ideal.line:Show()
        ideal.icon:Show()
        ideal.window:Show()
    end
    for i = used + 1, #ideals do
        ideals[i].line:Hide()
        ideals[i].icon:Hide()
        ideals[i].window:Hide()
    end
end

local function DrawReference(reference)
    local used = 0
    if reference then
        local health = reference.health
        local points = #health / 2
        local step = math.max(1, math.ceil((points - 1) / MAX_SEGMENTS))
        local px, py = X(health[1]), HEIGHT * health[2] / 100
        for p = 1 + step, points + step - 1, step do
            local i = math.min(p, points) * 2 - 1
            local x, y = X(health[i]), HEIGHT * health[i + 1] / 100
            used = used + 1
            local segment = Segment(used)
            segment:SetStartPoint("BOTTOMLEFT", frame, px, py)
            segment:SetEndPoint("BOTTOMLEFT", frame, x, y)
            segment:Show()
            px, py = x, y
            if i == #health - 1 then
                break
            end
        end
        local kill = KillTime(reference)
        PlaceVertical(killLine, X(kill))
        killLine:Show()
        killLabel:ClearAllPoints()
        killLabel:SetPoint("TOP", frame, "BOTTOMLEFT", X(kill), -3)
        killLabel:SetText(FormatTime(kill))
        killLabel:Show()
    else
        killLine:Hide()
        killLabel:Hide()
    end
    for i = used + 1, #segments do
        segments[i]:Hide()
    end
    DrawIdeals(reference)
end

local function LayoutColumns()
    local width = WIDTH / chart.columns
    for i = 1, chart.columns do
        local column = Column(i)
        column:ClearAllPoints()
        column:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", (i - 1) * width, 0)
        column:SetSize(width, HEIGHT)
        column:SetValue(0)
        column:Hide()
    end
    for i = chart.columns + 1, #columns do
        columns[i]:Hide()
    end
end

-- Elapsed fight time: real, or the test pull's sped-up time.
local function Elapsed()
    local elapsed = (chart.stoppedAt or GetTime()) - chart.startTime
    return chart.test and elapsed * chart.testSpeed or elapsed
end

-- The test pull's health (0-100): it kills the boss TEST_PACE of the reference's time.
local function TestHealth(t)
    return ReferenceAt(t / TEST_PACE) or math.max(0, 100 - t)
end

local function SetColumnHealth(column, t)
    if chart.test then
        column:SetValue(TestHealth(t) / 100)
        return true
    end
    local unit = chart.unit
    if unit then
        -- Straight from the API to the bar: the value is secret, so it's never tested here.
        Call(function()
            column:SetValue(UnitHealthPercent(unit, false))
        end)
        return true
    end
    return false
end

-- This pull's label: its difference from the reference (ref, 0-100), or with no reference
-- here its raw percent. Live, the secret health goes through a curve straight to the label.
local function SetLiveText(t, ref)
    if chart.test then
        local value = TestHealth(t)
        if ref then
            liveNow:SetFormattedText("%+.0f%%", value - ref)
        else
            liveNow:SetFormattedText("%.0f%%", value)
        end
        return true
    end
    local unit = chart.unit
    if not unit then
        return false
    end
    if ref and differenceCurve and pcall(function()
        differenceCurve:ClearPoints()
        differenceCurve:AddPoint(0, -ref)
        differenceCurve:AddPoint(1, 100 - ref)
        liveNow:SetFormattedText("%+.0f%%", UnitHealthPercent(unit, false, differenceCurve))
    end) then
        return true
    end
    return percentCurve ~= nil and pcall(function()
        liveNow:SetFormattedText("%.0f%%", UnitHealthPercent(unit, false, percentCurve))
    end)
end

local function UpdateNowLabels(t, column)
    local kill = chart.reference and KillTime(chart.reference)
    local ref = kill and t <= kill and ReferenceAt(t) or nil
    if ref then
        referenceNow:ClearAllPoints()
        referenceNow:SetPoint("RIGHT", frame, "BOTTOMLEFT", X(t) - 4, HEIGHT * ref / 100)
        referenceNow:SetFormattedText("%.0f%%", ref)
        referenceNow:Show()
    else
        referenceNow:Hide()
    end
    -- On top of the now column's bar: wherever this pull's health is.
    liveNow:ClearAllPoints()
    liveNow:SetPoint("LEFT", column:GetStatusBarTexture(), "TOPRIGHT", 4, 0)
    liveNow:SetShown(SetLiveText(t, ref))
end

-- While boss1 is gone (a boss that leaves the fight for a while), a column keeps the one
-- before it, the last health seen: GetValue hands back the secret value, straight to SetValue.
local function Carry(i)
    local previous = columns[i - 1]
    if previous and previous:IsShown() then
        Call(function()
            Column(i):SetValue(previous:GetValue())
        end)
        Column(i):Show()
    end
end

-- A cast of one of the timeline cooldowns this pull, at fight time t.
local function AddCast(cooldown, t)
    chart.casts[#chart.casts + 1] = { t = t, cooldown = cooldown }
    local icon = Cast(#chart.casts)
    icon:SetTexture(SpellTexture(cooldown.spellID))
    icon:ClearAllPoints()
    icon:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", X(t), 2 + (cooldown.row - 1) * (CAST_ICON + 2))
    icon:Show()
end

local function ClearCasts()
    chart.casts = {}
    for _, icon in ipairs(castIcons) do
        icon:Hide()
    end
end

-- The colour of a column filled at t: the active colour of the latest cast whose buff is up,
-- else red.
local function ColumnColor(t)
    for i = #chart.casts, 1, -1 do
        local cast = chart.casts[i]
        local active = cast.cooldown.entry.activeColor
        if active and cast.t <= t and t < cast.t + cast.cooldown.duration then
            return active[1], active[2], active[3], ACTIVE_ALPHA
        end
    end
    return COLUMN_COLOR[1], COLUMN_COLOR[2], COLUMN_COLOR[3], COLUMN_COLOR[4]
end

local function FillColumn(i, t)
    local column = Column(i)
    column:SetStatusBarColor(ColumnColor(t))
    if SetColumnHealth(column, t) then
        column:Show()
        return true
    end
    return false
end

-- The test pull casts each ideal cast a little after its time, at the test pull's pace.
local function TestCasts(t)
    while chart.testCasts[1] and chart.testCasts[1].t <= t do
        local cast = table.remove(chart.testCasts, 1)
        AddCast(cast.cooldown, cast.t)
    end
end

local function Update()
    local t = Elapsed()
    local now = math.min(math.floor(t / chart.slot) + 1, chart.columns)
    if not chart.test then
        chart.unit = UnitExists(BOSS_UNIT) and BOSS_UNIT or nil
    end
    if chart.test then
        TestCasts(t)
    end
    -- Columns the now line passed since the last update take the current value too.
    for i = chart.filled + 1, now do
        if not FillColumn(i, t) then
            Carry(i)
        end
    end
    chart.filled = math.max(chart.filled, now)
    FillColumn(now, t)
    PlaceVertical(nowLine, X(t))
    UpdateNowLabels(t, Column(now))
    clock:SetText(chart.reference and ("%s / %s"):format(FormatTime(t),
        FormatTime(chart.reference.duration)) or FormatTime(t))
    if chart.running and chart.test and t >= chart.testEnd then
        Timeline.Stop()
    end
end

local sinceUpdate = 0
frame:SetScript("OnUpdate", function(_, elapsed)
    if not chart.running then
        return
    end
    sinceUpdate = sinceUpdate + elapsed
    if sinceUpdate >= UPDATE_INTERVAL then
        sinceUpdate = 0
        Update()
    end
end)

local hideTimer

local function CancelHide()
    if hideTimer then
        hideTimer:Cancel()
        hideTimer = nil
    end
end

function Timeline.Start(encounterID, name, test)
    CancelHide()
    local reference = data[encounterID]
    chart.encounterID, chart.name = encounterID, name or (reference and reference.name) or "?"
    chart.reference = reference
    chart.cooldowns = KnownCooldowns()
    chart.length = reference and reference.duration * (1 + MARGIN) or NO_REFERENCE
    chart.columns = math.max(1, math.min(MAX_COLUMNS, math.ceil(chart.length / MIN_SLOT)))
    chart.slot = chart.length / chart.columns
    chart.filled = 0
    chart.test = test == true
    chart.startTime, chart.stoppedAt = GetTime(), nil
    chart.unit = nil
    if chart.test then
        local killTime = (reference and reference.duration or 100) * TEST_PACE
        chart.testSpeed = killTime / TEST_LENGTH
        chart.testEnd = killTime
        chart.testCasts = {}
        for _, cast in ipairs(reference and IdealCasts(reference) or {}) do
            chart.testCasts[#chart.testCasts + 1] = { t = cast.t * TEST_PACE + TEST_CAST_DELAY,
                cooldown = cast.cooldown }
        end
    end
    ClearCasts()

    title:SetText(reference and ("%s - last kill %s"):format(chart.name, reference.date)
        or ("%s - no reference kill"):format(chart.name))
    endLabel:SetText(FormatTime(chart.length))
    LayoutColumns()
    DrawReference(reference)
    LayoutBorder()
    chart.running = true
    frame:Show()
    Update()
end

function Timeline.Stop()
    if not chart.running then
        return
    end
    chart.running = false
    chart.stoppedAt = GetTime()
    Update()                               -- the last column, at the stop time
    CancelHide()
    hideTimer = C_Timer.NewTimer(HOLD, function()
        hideTimer = nil
        frame:Hide()
    end)
end

-- Events ------------------------------------------------------------------------------

local events = CreateFrame("Frame")
events:RegisterEvent("ENCOUNTER_START")
events:RegisterEvent("ENCOUNTER_END")
events:RegisterEvent("UI_SCALE_CHANGED")
events:RegisterEvent("DISPLAY_SIZE_CHANGED")
events:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")

-- The timeline cooldown a cast is, by spell ID or (another rank) by name, or nil.
local function MatchCooldown(spellID)
    if IsSecret(spellID) or type(spellID) ~= "number" then
        return nil
    end
    local name = Call(C_Spell and C_Spell.GetSpellName, spellID)
    if IsSecret(name) then
        name = nil
    end
    for _, cooldown in ipairs(chart.cooldowns or {}) do
        if spellID == cooldown.spellID or (name and name == cooldown.name) then
            return cooldown
        end
    end
end

events:SetScript("OnEvent", function(_, event, encounterID, encounterName, spellID)
    if event == "UNIT_SPELLCAST_SUCCEEDED" then
        -- (unit, castGUID, spellID): the shared parameter names don't fit this event.
        local cooldown = chart.running and MatchCooldown(spellID)
        if cooldown then
            AddCast(cooldown, Elapsed())
        end
    elseif event == "ENCOUNTER_START" then
        local _, instanceType = GetInstanceInfo()
        if instanceType == "raid" then
            Timeline.Start(encounterID, encounterName)
        end
    elseif event == "ENCOUNTER_END" then
        if chart.running and not chart.test then
            Timeline.Stop()
        end
    else
        LayoutBorder()
    end
end)

-- Slash -------------------------------------------------------------------------------

local function LatestReference()
    local best
    for id, kill in pairs(data) do
        if not best or kill.date > data[best].date then
            best = id
        end
    end
    return best
end

function Timeline:OnSlashCommand(args)
    local cmd, rest = strsplit(" ", strtrim(args or ""), 2)
    cmd = cmd and cmd:lower() or ""
    if cmd == "test" then
        local id = tonumber(rest) or LatestReference()
        if not id then
            ns:Print("timeline: no reference kills (run Tools/build_timeline.py)")
            return
        end
        ns:Print(("timeline: test pull of %s (%d)"):format(data[id] and data[id].name or "?", id))
        Timeline.Start(id, nil, true)
    elseif cmd == "list" then
        local ids = {}
        for id in pairs(data) do
            ids[#ids + 1] = id
        end
        table.sort(ids, function(a, b) return data[a].date < data[b].date end)
        for _, id in ipairs(ids) do
            local kill = data[id]
            ns:Print(("  %d %s: %s, %s"):format(id, kill.name, kill.date, FormatTime(kill.duration)))
        end
        ns:Print(("timeline: %d reference kills"):format(#ids))
    elseif cmd == "plan" then
        local id = tonumber(rest) or chart.encounterID or LatestReference()
        local reference = id and data[id]
        if not reference then
            ns:Print(("timeline: no reference kill for %s"):format(tostring(id)))
            return
        end
        ns:Print(("timeline: ideal casts in %s (%d), %s, boss dead at %s"):format(
            reference.name, id, reference.date, FormatTime(KillTime(reference))))
        local casts = IdealCasts(reference)
        for _, cast in ipairs(casts) do
            ns:Print(("  %s at %s (boss at %.0f%%)"):format(cast.cooldown.name,
                FormatTime(cast.t), cast.percent))
        end
        if #casts == 0 then
            ns:Print("  none: no known timeline cooldowns for this class")
        end
    elseif cmd == "debug" then
        ns:Print(("timeline: %s, %s"):format(chart.running and "running" or "stopped",
            frame:IsShown() and "shown" or "hidden"))
        if chart.encounterID then
            ns:Print(("  encounter %s (%s), reference %s, %s long, %d columns of %.2f s, %d filled")
                :format(tostring(chart.encounterID), tostring(chart.name),
                    chart.reference and chart.reference.date or "none", FormatTime(chart.length),
                    chart.columns, chart.slot, chart.filled))
            ns:Print(("  elapsed %s%s"):format(FormatTime(Elapsed()), chart.test and " (test)" or ""))
            for _, cast in ipairs(chart.casts) do
                ns:Print(("  cast %s at %s"):format(cast.cooldown.name, FormatTime(cast.t)))
            end
        end
        local _, instanceType = GetInstanceInfo()
        ns:Print(("  instance %s, %s %s"):format(tostring(instanceType), BOSS_UNIT,
            UnitExists(BOSS_UNIT) and "exists" or "doesn't exist"))
    elseif cmd == "hide" then
        chart.running = false
        CancelHide()
        frame:Hide()
    else
        ns:Print("usage: /tui timeline test [encounterID] | list | plan [encounterID] | debug | hide")
    end
end
