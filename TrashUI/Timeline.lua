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
-- Projected kill: when this pull's boss will die, from its health h now (t s in). With a
-- reference kill (killed at T), the reference reached h at tau(h); this pull runs at
-- t / tau(h) of its pace, and the rest of the fight is taken to go at that pace too:
--     kill = T * t / tau(h)
-- Without one, the pace so far is taken to hold: kill = t * 100 / (100 - h). Either way h is
-- secret, so on each projection a curve maps every health (0-100 %) to its projected kill and
-- the game evaluates it. The secret result drives the markers without being read: each is a
-- hidden horizontal StatusBar whose range is shifted by the marker's offset (0 for the kill,
-- the buff's duration for a cast: Death Wish at kill - 30), so its fill ends at the marker's
-- time, and the marker's line, icon and countdown are anchored to the end of the fill. The
-- class config's `timeline` cooldowns each get one marker per cast that fits the reference
-- kill: the last ends as the boss dies, each earlier one a cooldown before the next.
--
-- APIs (forever API documentation):
--   ENCOUNTER_START (encounterID, encounterName, difficultyID, groupSize)
--   ENCOUNTER_END (encounterID, encounterName, difficultyID, groupSize, success)
--   GetInstanceInfo()   its second result, instanceType, is "raid" in a raid
--   UnitHealthPercent(unit, usePredicted [, curve])  0-1 (or the curve's value), secret:
--                                            only ever passed to SetValue / SetFormattedText
--   C_CurveUtil.CreateCurve, curve:ClearPoints / AddPoint(x, y)   linear between points
--   StatusBar:GetStatusBarTexture   the fill, which the live label is anchored to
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
local CAST_LINE_ALPHA = 0.6
local CAST_ICON = 16
local PROJECTED_COLOR = { 1.00, 0.82, 0.20, 0.7 } -- the projected kill marker
local PROJECTION_INTERVAL = 0.1                  -- s between projections
local PROJECTION_WARMUP = 10                     -- s the markers fade in over (noisy early on)
local PROJECTION_CAP = 3                         -- projected kills cut off at this many charts
local MARK_ICON = 16                             -- room above the plot for icons at the top
local FONT_SIZE = 12
local NOW_FONT_SIZE = 11

local Timeline = ns:RegisterModule("timeline", {}, {
    { "test [encounterID]", "play a sped-up sample pull (the latest reference kill by default)" },
    { "list", "list the reference kills" },
    { "plan [encounterID]", "print the ideal cooldown casts at a reference kill's pace" },
    { "debug", "print the chart's state" },
    { "hide", "hide the chart" },
})

local Call = ns.Call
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

-- The projection's markers sit on hidden bars twice the plot's width that end at its right
-- edge, so a marker before the pull is off the plot to the left: this frame clips them to it.
local clip = CreateFrame("Frame", nil, frame)
clip:SetAllPoints()
clip:SetClipsChildren(true)
clip:SetFrameLevel(frame:GetFrameLevel() + 3)

-- The projected kill, as a curve from health (0-1) to its projected kill time.
local killCurve = NewCurve()

-- Pools, reused from chart to chart.
local columns, segments, markers = {}, {}, {}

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

-- A projection marker: a vertical line, an icon and a countdown at the end of a hidden bar's
-- fill. `curve` maps health to its countdown.
local function Marker(i)
    local marker = markers[i]
    if not marker then
        local bar = CreateFrame("StatusBar", nil, clip)
        bar:SetPoint("TOPRIGHT", frame, "TOPRIGHT")
        bar:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT")
        bar:SetWidth(2 * WIDTH)
        bar:SetStatusBarTexture("Interface\\Buttons\\WHITE8X8")
        bar:SetStatusBarColor(0, 0, 0, 0)
        local fill = bar:GetStatusBarTexture()
        marker = { bar = bar, fill = fill, curve = NewCurve() }
        marker.line = bar:CreateLine(nil, "OVERLAY")
        marker.line:SetThickness(1)
        marker.line:SetStartPoint("BOTTOMRIGHT", fill, 0, 0)
        marker.line:SetEndPoint("TOPRIGHT", fill, 0, 0)
        marker.icon = bar:CreateTexture(nil, "OVERLAY")
        marker.icon:SetSize(CAST_ICON, CAST_ICON)
        marker.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        marker.label = bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        SetFontSize(marker.label, NOW_FONT_SIZE, "OUTLINE")
        markers[i] = marker
    end
    return marker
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

-- The class's timeline cooldowns that you know: { entry, spellID, duration, cooldown }.
local function KnownCooldowns()
    local known = {}
    for _, entry in ipairs(ns.ClassConfig("timeline") or {}) do
        local spellID = ns.ResolveSpell(entry)
        if spellID then
            known[#known + 1] = { entry = entry, spellID = spellID,
                duration = entry.duration or 0, cooldown = entry.cooldown or 0 }
        end
    end
    return known
end

-- How many casts of a cooldown fit a kill: the last ends as the boss dies, each earlier one is
-- a cooldown before the next, while it's still in the fight.
local function CastCount(kill, cooldown)
    if not kill or cooldown.cooldown <= 0 then
        return 1
    end
    return math.floor(math.max(0, kill - cooldown.duration) / cooldown.cooldown) + 1
end

-- The ideal casts in a reference kill at its own pace, in time order: { t, percent, entry }.
local function IdealCasts(reference)
    local casts = {}
    local kill = KillTime(reference)
    for _, cooldown in ipairs(KnownCooldowns()) do
        for k = 0, CastCount(kill, cooldown) - 1 do
            local t = math.max(0, kill - cooldown.duration - k * cooldown.cooldown)
            casts[#casts + 1] = { t = t, percent = ReferenceAt(t, reference) or 100,
                entry = cooldown.entry }
        end
    end
    table.sort(casts, function(a, b) return a.t < b.t end)
    return casts
end

-- tau(p) for p = 0-100: when the reference first came down to p %, interpolated.
local function CrossingTimes(reference)
    local health = reference.health
    local count = #health / 2
    local tau, i = {}, 1
    for p = 100, 0, -1 do
        while i <= count and health[2 * i] > p do
            i = i + 1
        end
        if i > count then
            tau[p] = KillTime(reference)
        elseif i == 1 then
            tau[p] = health[1]
        else
            local t0, p0, t1, p1 = health[2 * i - 3], health[2 * i - 2], health[2 * i - 1], health[2 * i]
            tau[p] = t0 + (t1 - t0) * (p0 - p) / (p0 - p1)
        end
    end
    return tau
end

-- The projected kill time with p % (an integer) left at t s in.
local function ProjectedKill(t, p)
    local cap = chart.length * PROJECTION_CAP
    if chart.tau then
        local tau = chart.tau[p]
        return tau > 0 and math.min(cap, chart.referenceKill * t / tau) or cap
    end
    return p < 100 and math.min(cap, t * 100 / (100 - p)) or cap
end

-- The markers for this chart: the projected kill, then each cast of each known cooldown.
local function LayoutMarkers(reference)
    local used = 0
    local function Add(offset, color, spellID, row)
        used = used + 1
        local marker = Marker(used)
        marker.offset = offset
        marker.bar:SetMinMaxValues(offset - chart.length, offset + chart.length)
        marker.bar:SetValue(offset - chart.length)
        marker.bar:SetAlpha(0)
        marker.bar:Show()
        marker.line:SetColorTexture(color[1], color[2], color[3], color[4] or CAST_LINE_ALPHA)
        marker.label:SetTextColor(color[1], color[2], color[3])
        marker.label:ClearAllPoints()
        if spellID then
            -- One row per spell, so casts close together don't cover each other.
            marker.icon:SetTexture(Call(GetSpellTexture, spellID) or 134400) -- question mark
            marker.icon:ClearAllPoints()
            marker.icon:SetPoint("TOP", marker.fill, "TOPRIGHT", 0, -2 - (row - 1) * (CAST_ICON + 14))
            marker.icon:Show()
            marker.label:SetPoint("TOP", marker.icon, "BOTTOM", 0, -1)
        else
            marker.icon:Hide()
            marker.label:SetPoint("BOTTOM", marker.fill, "BOTTOMRIGHT", 0, 2)
        end
    end
    Add(0, PROJECTED_COLOR)
    local kill = reference and KillTime(reference)
    for row, cooldown in ipairs(KnownCooldowns()) do
        for k = 0, CastCount(kill, cooldown) - 1 do
            Add(cooldown.duration + k * cooldown.cooldown, cooldown.entry.color or CAST_COLOR,
                cooldown.spellID, row)
        end
    end
    chart.markerCount = used
    for i = used + 1, #markers do
        markers[i].bar:Hide()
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
    LayoutMarkers(reference)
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

-- Moves the markers to this pull's projected kill. The projections of every health are plain
-- numbers; this pull's health picks one, inside the game.
local projected = {}
local function UpdateProjection(t)
    local unit = chart.unit
    if not chart.test and not (unit and killCurve) then
        return                             -- boss1 gone: the markers stay put
    end
    for p = 0, 100 do
        projected[p] = ProjectedKill(t, p)
    end
    local kill
    if chart.test then
        local h = TestHealth(t)
        local low = math.min(99, math.floor(h))
        kill = projected[low] + (projected[low + 1] - projected[low]) * (h - low)
    elseif killCurve then
        killCurve:ClearPoints()
        for p = 0, 100 do
            killCurve:AddPoint(p / 100, projected[p])
        end
    end
    local alpha = math.min(1, t / PROJECTION_WARMUP)
    for i = 1, chart.markerCount do
        local marker = markers[i]
        local offset = marker.offset
        marker.bar:SetAlpha(alpha)
        if kill then
            marker.bar:SetValue(kill)
            marker.label:SetFormattedText("%.0fs", kill - offset - t)
        else
            Call(function()
                marker.bar:SetValue(UnitHealthPercent(unit, false, killCurve))
            end)
            local curve = marker.curve
            if curve then
                curve:ClearPoints()
                for p = 0, 100 do
                    curve:AddPoint(p / 100, projected[p] - offset - t)
                end
                Call(function()
                    marker.label:SetFormattedText("%.0fs", UnitHealthPercent(unit, false, curve))
                end)
            end
        end
    end
end

local function Update()
    local t = Elapsed()
    local now = math.min(math.floor(t / chart.slot) + 1, chart.columns)
    if not chart.test then
        chart.unit = UnitExists(BOSS_UNIT) and BOSS_UNIT or nil
    end
    -- Columns the now line passed since the last update take the current value too.
    for i = chart.filled + 1, now do
        if SetColumnHealth(Column(i), t) then
            Column(i):Show()
        else
            Carry(i)
        end
    end
    chart.filled = math.max(chart.filled, now)
    if SetColumnHealth(Column(now), t) then
        Column(now):Show()
    end
    PlaceVertical(nowLine, X(t))
    UpdateNowLabels(t, Column(now))
    if not chart.running or GetTime() - chart.projectedAt >= PROJECTION_INTERVAL then
        chart.projectedAt = GetTime()
        UpdateProjection(t)
    end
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
    chart.tau = reference and CrossingTimes(reference) or nil
    chart.referenceKill = reference and KillTime(reference) or nil
    chart.projectedAt = 0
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
    end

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

events:SetScript("OnEvent", function(_, event, encounterID, encounterName)
    if event == "ENCOUNTER_START" then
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
        ns:Print(("timeline: ideal casts at the pace of %s (%d), %s, boss dead at %s"):format(
            reference.name, id, reference.date, FormatTime(KillTime(reference))))
        local casts = IdealCasts(reference)
        for _, cast in ipairs(casts) do
            ns:Print(("  %s at %s: cast at %.0f%%"):format(ns.SpellEntryName(cast.entry),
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
