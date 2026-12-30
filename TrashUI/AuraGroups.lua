local _, ns = ...

-- Dynamic aura icon rows (WeakAuras "dynamic group" equivalent).
--
-- Aura data is locked down in combat on this client (the C_UnitAuras APIs return nothing or
-- secret values), so this module never reads aura data itself. It uses Blizzard's own
-- AuraContainer (CustomAuraContainerTemplate, from Blizzard_AuraContainer), the same system
-- Yara-addon uses: we declare which unit / filter / spell IDs to watch and decorate the
-- buttons; Blizzard's secure code decides which auras are shown and fills in icon, duration
-- text, stack count and pandemic state.
--
-- Each configured aura is its own aura group (maxFrameCount = the aura's maxCount, default 1:
-- the container shows at most that many copies of the aura) so it can carry its own
-- glow / flash decorations. All groups in a row share one container, whose built-in flow
-- layout places the visible icons left to right in config order and resizes the container to
-- fit. The rows stack upward from the swing bar (the resource bars without it), the first row
-- nearest it. Each row sits in a holder frame one icon tall, offset in physical pixels so
-- neighbouring rows' borders (and the bottom row's and the swing bar's) share one line; the
-- container hangs by its TOP from its holder, so a row grows outward from the center and an
-- empty row keeps its place.
--
-- One more row, the same for every class (ns.AuraConfig.externals): heals over time and other
-- buffs others put on the player. It hangs under the player block, its first icon at the
-- block's bottom-left corner, growing right and wrapping at the block's width. The container
-- is anchored to the block, never the other way round.
--
-- Source: Gethe/wow-ui-source, forever branch, Interface/AddOns/Blizzard_AuraContainer.

local config = ns.AuraConfig
local rows = ns.ClassConfig("auras")

local AuraGroups = ns:RegisterModule("auras", {}, {
    { "scan", "print spell IDs of current auras (out of combat)" },
})

local PROC_GLOW_ATLASES = {
    proc = "UI-HUD-ActionBar-Proc-Loop-Flipbook",
}
local AUTOCAST_PAD = 5 -- px the autocast ants are pushed outward (see AddAutoCastGlow)
local AUTOCAST_CORNER_SCALE = 0.7 -- autocast corner pieces relative to Blizzard's size
local DURATION_FONT_SIZE = 16
local COUNT_FONT_SIZE = 14
local containers = {} -- { container = frame, unit = string }
local externals       -- the external buffs row's container, anchored in LayoutRows
local holders = {}    -- { frame, anchor, gap }: one per row, bottom row first
local borders = {}    -- { texture, button }: every icon's 1 px border, redone on scale changes

-- Button decoration ----------------------------------------------------------------

-- Duration text without units: "10" rather than "10 s"; a minute or more shows "2m".
-- The duration is secret in combat, so formatting happens in Blizzard's code: a numeric
-- rule formatter (C_StringUtil.CreateNumericRuleFormatter) handed to SetDurationText.
-- Rounds up, like Blizzard's own countdowns. Falls back to Blizzard's default text if the
-- formatter cannot be created.
local function CreateDurationTextOptions()
    local ok, formatter = pcall(function()
        local up = Enum.NumericRuleFormatRounding.Up
        local f = C_StringUtil.CreateNumericRuleFormatter()
        f:SetBreakpoints({
            { threshold = 0, step = 1, rounding = up, format = "%d" },
            { threshold = 60, format = "%dm", components = { { div = 60, step = 1, rounding = up } } },
        })
        return f
    end)
    if ok and formatter then
        return { textFormatter = formatter }
    end
    ns:Print("auras: plain duration text unavailable, using default: " .. tostring(formatter))
    return nil
end

local DURATION_TEXT_OPTIONS = CreateDurationTextOptions()

-- Pandemic effect from Blizzard's cooldown manager. Mirrors CooldownPandemicFXTemplate
-- (Blizzard_CooldownViewer/PandemicAlertAnimation.xml, forever branch): a pandemic border plus
-- three glow waves masked to it, each scaling up and fading in turn on a 5s loop. The holder
-- is a pandemic region, so Blizzard shows it only while the aura is in its pandemic window,
-- and the loop is a pandemic-active animation (started on entering the window, stopped on
-- leaving). The cooldown manager anchors it 6px outside its 50px icons; scaled to our size.
-- The waves rest at alpha 0 so they are invisible whenever the loop is not running.
local PANDEMIC_WAVES = { "UI-CooldownManager-PandemicFX-Icon01",
    "UI-CooldownManager-PandemicFX-Icon02", "UI-CooldownManager-PandemicFX-Icon03" }

local function AddPandemicEffect(button, size, frameLevel)
    local pad = 6 * size / 50

    local holder = CreateFrame("Frame", nil, button)
    holder:SetPoint("TOPLEFT", -pad, pad)
    holder:SetPoint("BOTTOMRIGHT", pad, -pad)
    holder:SetFrameLevel(frameLevel)
    holder:Hide()

    local border = holder:CreateTexture(nil, "ARTWORK")
    border:SetAtlas("UI-CooldownManager-PandemicBorder")
    border:SetAllPoints()

    local mask = holder:CreateMaskTexture()
    mask:SetAtlas("UI-CooldownManager-PandemicBorder-Mask", false, nil, nil,
        "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
    mask:SetAllPoints()

    local group = holder:CreateAnimationGroup()
    group:SetLooping("REPEAT")
    for i, atlas in ipairs(PANDEMIC_WAVES) do
        local wave = holder:CreateTexture(nil, "ARTWORK", nil, 1)
        wave:SetAtlas(atlas)
        wave:SetAllPoints()
        wave:SetAlpha(0)
        wave:AddMaskTexture(mask)

        local start = (i - 1) * 1.5
        local scale = group:CreateAnimation("Scale")
        scale:SetTarget(wave)
        scale:SetScaleFrom(0.25, 0.25)
        scale:SetScaleTo(1.5, 1.5)
        scale:SetDuration(2)
        scale:SetStartDelay(start)
        scale:SetSmoothing("IN_OUT")
        -- fade in 0.5s, hold 1s, fade out 0.5s
        for _, step in ipairs({ { 0, 1, 0.5, 0 }, { 1, 1, 1, 0.5 }, { 1, 0, 0.5, 1.5 } }) do
            local alpha = group:CreateAnimation("Alpha")
            alpha:SetTarget(wave)
            alpha:SetFromAlpha(step[1])
            alpha:SetToAlpha(step[2])
            alpha:SetDuration(step[3])
            alpha:SetStartDelay(start + step[4])
            alpha:SetSmoothing("IN_OUT")
        end
    end

    button:AddPandemicRegion(holder)
    button:AddPandemicActiveAnimation(group)
end

-- One-shot flash when the aura enters its pandemic window: the cooldown manager's "cooldown
-- ready" flash (CooldownFlash in Blizzard_CooldownViewer/CooldownViewer.xml): the action bar
-- GCD flipbook, 11x2, 22 frames over 0.75s, over the icon. The texture rests at alpha 0 and is
-- raised to 1 while the animation runs.
local function AddPandemicFlash(button, frameLevel)
    local holder = CreateFrame("Frame", nil, button)
    holder:SetAllPoints()
    holder:SetFrameLevel(frameLevel)

    local flipbook = holder:CreateTexture(nil, "ARTWORK")
    flipbook:SetAtlas("UI-HUD-ActionBar-GCD-Flipbook")
    flipbook:SetAllPoints()
    flipbook:SetAlpha(0)

    local group = flipbook:CreateAnimationGroup()
    local show = group:CreateAnimation("Alpha")
    show:SetFromAlpha(1)
    show:SetToAlpha(1)
    show:SetDuration(0.75)
    show:SetOrder(1)
    local play = group:CreateAnimation("FlipBook")
    play:SetFlipBookRows(11)
    play:SetFlipBookColumns(2)
    play:SetFlipBookFrames(22)
    play:SetFlipBookFrameWidth(0)
    play:SetFlipBookFrameHeight(0)
    play:SetDuration(0.75)
    play:SetOrder(1)
    button:AddPandemicEnterAnimation(group)
end

-- The autocast corner art is one texture stretched over the button. To make the corners
-- smaller while keeping them in the corners, draw each quarter of the atlas as its own
-- texture, sized AUTOCAST_CORNER_SCALE of half the button and anchored to its corner.
local CORNER_QUADRANTS = {
    -- point, u from, u to, v from, v to (fractions of the atlas region)
    { "TOPLEFT",     0,   0.5, 0,   0.5 },
    { "TOPRIGHT",    0.5, 1,   0,   0.5 },
    { "BOTTOMLEFT",  0,   0.5, 0.5, 1   },
    { "BOTTOMRIGHT", 0.5, 1,   0.5, 1   },
}

local function AddAutoCastCorners(holder, size)
    local atlas = "UI-HUD-ActionBar-PetAutoCast-Corners"
    local info = C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(atlas)
    if not info or not info.file then
        -- Fallback: original full-size corners.
        local corners = holder:CreateTexture(nil, "OVERLAY", nil, 1)
        corners:SetAtlas(atlas, false)
        corners:SetAllPoints()
        return
    end

    local left, right = info.leftTexCoord, info.rightTexCoord
    local top, bottom = info.topTexCoord, info.bottomTexCoord
    local quarter = size / 2 * AUTOCAST_CORNER_SCALE
    for _, q in ipairs(CORNER_QUADRANTS) do
        local tex = holder:CreateTexture(nil, "OVERLAY", nil, 1)
        tex:SetTexture(info.file)
        tex:SetTexCoord(left + (right - left) * q[2], left + (right - left) * q[3],
            top + (bottom - top) * q[4], top + (bottom - top) * q[5])
        tex:SetSize(quarter, quarter)
        tex:SetPoint(q[1], holder, q[1])
    end
end

-- Blizzard's pet autocast glow (glow = "autocast"). Mirrors AutoCastOverlayTemplate
-- (Blizzard_UIPanelTemplates/Mainline/AutoCastTemplates.xml, forever branch): rotating "ants"
-- masked to the button, with static corner pieces on top. Blizzard sizes it to the 45px
-- action button and keeps its pixel offsets, so they are scaled by size/45. The ants rest at
-- alpha 0 and are raised to 1 for as long as the animation group runs (Blizzard shows/hides
-- them from scripts instead, which aura buttons do not allow). The corners are always shown
-- while the aura is. Returns the animation group, for the caller to run while the aura shows.
-- parent defaults to the button; the full-stacks marker passes its own frame instead.
local function AddAutoCastGlow(button, size, frameLevel, parent)
    local scale = size / 45

    local holder = CreateFrame("Frame", nil, parent or button)
    holder:SetSize(size, size)
    holder:SetPoint("CENTER", button, "CENTER")
    holder:SetFrameLevel(frameLevel)

    local shine = holder:CreateTexture(nil, "OVERLAY", nil, 0)
    shine:SetAtlas("UI-HUD-ActionBar-PetAutoCast-Ants", false)
    -- Blizzard's action button icon is inset inside its border art, so at its offsets the
    -- ants run ~5px inside our full-bleed icon. AUTOCAST_PAD pushes the ants (shine + mask)
    -- outward to the icon edge; the corners stay on the icon.
    local outer = 5 * scale + AUTOCAST_PAD
    local inner = 4 * scale - AUTOCAST_PAD
    shine:SetPoint("TOPLEFT", -outer, outer)
    shine:SetPoint("BOTTOMRIGHT", outer, -outer)
    shine:SetAlpha(0)

    local mask = holder:CreateMaskTexture()
    mask:SetAtlas("UI-HUD-ActionBar-PetAutoCast-Mask", false, nil, nil,
        "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
    mask:SetPoint("TOPLEFT", inner, -inner)
    mask:SetPoint("BOTTOMRIGHT", -inner, inner)
    shine:AddMaskTexture(mask)

    AddAutoCastCorners(holder, size)

    local group = shine:CreateAnimationGroup()
    group:SetLooping("REPEAT")
    local spin = group:CreateAnimation("Rotation")
    spin:SetDegrees(-360)
    spin:SetDuration(4)
    spin:SetOrigin("CENTER", 0, 0)
    spin:SetOrder(1)
    local show = group:CreateAnimation("Alpha")
    show:SetFromAlpha(1)
    show:SetToAlpha(1)
    show:SetDuration(4)
    show:SetOrder(1)
    return group
end

-- Blizzard's action button proc glow (glow = "proc"). Mirrors the looping part
-- of ActionButtonSpellAlertTemplate (Blizzard_ActionBar/Shared/ActionButtonSpellAlerts.xml,
-- forever branch): a 6x5, 30-frame flipbook at 1.4x the button size. The one-shot start
-- burst is left out because the container replays shown animations on every full rebuild.
-- The texture rests at alpha 0 (a still flipbook shows the whole sprite sheet); the group's
-- first step raises it to 1, and stopping the group (aura gone) drops it back to 0. Returns the
-- animation group, for the caller to run while the aura shows.
-- parent defaults to the button; the full-stacks marker passes its own frame instead.
local function AddProcGlow(button, size, atlas, frameLevel, parent)
    local holder = CreateFrame("Frame", nil, parent or button)
    holder:SetSize(size * 1.4, size * 1.4)
    holder:SetPoint("CENTER", button, "CENTER")
    holder:SetFrameLevel(frameLevel)

    local loop = holder:CreateTexture(nil, "ARTWORK")
    loop:SetAtlas(atlas)
    loop:SetAllPoints()
    loop:SetAlpha(0)

    local group = loop:CreateAnimationGroup()
    group:SetLooping("REPEAT")
    local show = group:CreateAnimation("Alpha")
    show:SetFromAlpha(1)
    show:SetToAlpha(1)
    show:SetDuration(0.001)
    show:SetOrder(1)
    local flip = group:CreateAnimation("FlipBook")
    flip:SetFlipBookRows(6)
    flip:SetFlipBookColumns(5)
    flip:SetFlipBookFrames(30)
    flip:SetFlipBookFrameWidth(0)
    flip:SetFlipBookFrameHeight(0)
    flip:SetDuration(1)
    flip:SetOrder(2)
    return group
end

-- The glow for `style` ("proc", "autocast", or true for proc) on a frame of our own, for the
-- cast timers (CastTimers.lua). Returns its animation group, to play while the icon shows, or
-- nil for an unknown style.
function ns.AddAuraGlow(frame, size, style, frameLevel)
    style = style == true and "proc" or style
    if PROC_GLOW_ATLASES[style] then
        return AddProcGlow(frame, size, PROC_GLOW_ATLASES[style], frameLevel)
    elseif style == "autocast" then
        return AddAutoCastGlow(frame, size, frameLevel)
    end
end

-- Full-stacks marker (fullStacks = N): a glow that shows only at N or more stacks, in the
-- aura's glow style ("proc" unless glow = "autocast").
-- Stack counts are secret in combat, so the check has to happen in Blizzard's code: the
-- button's application bar is a StatusBar that Blizzard shows only while the stack count is
-- at least its minApplications. With min = max = N, it is shown exactly at N+ stacks. The bar
-- draws nothing itself (no bar texture); it only carries the glow as a child, so the glow is
-- visible whenever the bar is. The glow animation itself runs whenever the aura is shown.
-- No sound is possible here: the client refuses script handlers on any frame inside an aura
-- button ("blocked by secret aspects"), in or out of combat.
local function AddFullStacksMarker(button, aura, size, frameLevel)
    local marker = CreateFrame("StatusBar", nil, button)
    marker:SetAllPoints()
    marker:SetFrameLevel(frameLevel)
    marker:Hide()

    if aura.glow == "autocast" then
        button:AddAuraShownAnimation(AddAutoCastGlow(button, size, frameLevel, marker))
    else
        button:AddAuraShownAnimation(AddProcGlow(button, size, PROC_GLOW_ATLASES.proc, frameLevel,
            marker))
    end

    button:SetApplicationBar(marker, { minApplications = aura.fullStacks, maxApplications = aura.fullStacks })
end

local function DecorateButton(button, aura, size)
    button:SetSize(size, size)

    -- 1 physical pixel, so it shares exactly one line with its neighbours and the swing bar.
    local border = button:CreateTexture(nil, "BACKGROUND")
    ns.OutlinePixel(border, button)
    border:SetColorTexture(0, 0, 0, 1)
    borders[#borders + 1] = { border, button }

    local icon = button:CreateTexture(nil, "ARTWORK")
    icon:SetAllPoints()
    icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    button:SetIcon(icon)

    -- Cooldown sweep: Blizzard drives it from the aura's duration object.
    local cooldown = CreateFrame("Cooldown", nil, button, "CooldownFrameTemplate")
    cooldown:SetAllPoints(icon)
    cooldown:SetDrawEdge(false)
    cooldown:SetReverse(true) -- buff style: starts lit, darkens as the aura runs out
    cooldown:SetHideCountdownNumbers(true) -- we draw our own centered text
    button:SetDurationCooldown(cooldown)

    -- Text lives on a child frame above the sweep (and above any glow at +1) so it is not
    -- darkened or covered.
    local overlay = CreateFrame("Frame", nil, button)
    overlay:SetAllPoints()
    overlay:SetFrameLevel(cooldown:GetFrameLevel() + 2)

    local duration = overlay:CreateFontString(nil, "OVERLAY", "GameFontHighlightOutline")
    duration:SetPoint("CENTER", button, "CENTER")
    ns.SetFont(duration, DURATION_FONT_SIZE)
    button:SetDurationText(duration, DURATION_TEXT_OPTIONS)

    local count = overlay:CreateFontString(nil, "OVERLAY", "GameFontHighlightOutline")
    count:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", -2, 2)
    ns.SetFont(count, COUNT_FONT_SIZE)
    button:SetApplicationCount(count)

    -- Pandemic window: cooldown manager border + waves, and a flash on entering it.
    AddPandemicEffect(button, size, cooldown:GetFrameLevel() + 1)
    AddPandemicFlash(button, cooldown:GetFrameLevel() + 1)

    if aura.fullStacks then
        AddFullStacksMarker(button, aura, size, cooldown:GetFrameLevel() + 1)
    end

    if aura.glow and not aura.fullStacks then -- with fullStacks, the marker carries the glow
        local style = aura.glow == true and "proc" or aura.glow
        local atlas = PROC_GLOW_ATLASES[style]
        local level = cooldown:GetFrameLevel() + 1
        if atlas then
            button:AddAuraShownAnimation(AddProcGlow(button, size, atlas, level))
        elseif style == "autocast" then
            button:AddAuraShownAnimation(AddAutoCastGlow(button, size, level))
        else
            ns:Print(("auras: '%s' has unknown glow '%s' (use \"proc\" or \"autocast\")")
                :format(tostring(aura.name), tostring(aura.glow)))
        end
    end

    if aura.flash then
        local flash = button:CreateTexture(nil, "OVERLAY")
        flash:SetAllPoints()
        flash:SetColorTexture(1, 1, 1, 1)
        flash:SetBlendMode("ADD")
        flash:SetAlpha(0)
        local group = flash:CreateAnimationGroup()
        local fadeIn = group:CreateAnimation("Alpha")
        fadeIn:SetFromAlpha(0)
        fadeIn:SetToAlpha(0.8)
        fadeIn:SetDuration(0.12)
        fadeIn:SetOrder(1)
        local fadeOut = group:CreateAnimation("Alpha")
        fadeOut:SetFromAlpha(0.8)
        fadeOut:SetToAlpha(0)
        fadeOut:SetDuration(0.35)
        fadeOut:SetOrder(2)
        button:AddAuraShownAnimation(group)
    end
end

-- Construction ---------------------------------------------------------------------

local function BuildIncludeSet(aura)
    local include, n = {}, 0
    for _, id in ipairs(aura.spellIds or {}) do
        include[id] = true
        n = n + 1
    end
    return include, n
end

-- Each holder sits gap physical pixels above its anchor (the swing bar or the row below), and
-- the external buffs row offsetY under the player block; the icon borders are redone for the
-- current pixel size.
local function LayoutRows()
    for _, entry in ipairs(borders) do
        pcall(ns.OutlinePixel, entry[1], entry[2])
    end
    for _, holder in ipairs(holders) do
        local px = ns.PixelSize(holder.frame)
        holder.frame:ClearAllPoints()
        if holder.anchor then
            holder.frame:SetPoint("BOTTOM", holder.anchor, "TOP", 0, holder.gap * px)
        else
            holder.frame:SetPoint("BOTTOM", UIParent, "CENTER", 0, -120)
        end
    end
    if externals then
        local px = ns.PixelSize(externals)
        -- Borders are drawn outside the block and the icons: offsetY between them, plus theirs.
        local offset = math.floor(config.externals.offsetY / px + 0.5) * px + 2 * px
        externals:ClearAllPoints()
        externals:SetPoint("TOPLEFT", ns.playerBlock, "BOTTOMLEFT", 0, -offset)
    end
end

-- size defaults to the layout's icon size.
local function CreateRow(row, size)
    local layout = config.layout
    size = size or layout.iconSize

    local container = CreateFrame("AuraContainer", nil, UIParent, "CustomAuraContainerTemplate")
    -- In front of the scrolling combat text, like the cooldown manager.
    ns.SetLayer(container)
    -- layout.spacing is in physical pixels. The container keeps the spacing it was built with,
    -- so after a UI scale change it is exact again only after a /reload.
    local spacing = layout.spacing * ns.PixelSize(container)
    container:SetUnit(row.unit)

    local groupCount = 0
    for i, aura in ipairs(row.auras or {}) do
        local include, n = BuildIncludeSet(aura)
        if n == 0 then
            ns:Print(("auras: '%s' has no spellIds, skipped"):format(tostring(aura.name or i)))
        else
            local initError
            container:AddAuraGroup(("aura%d"):format(i), aura.filter or row.filter, {
                maxFrameCount = aura.maxCount or 1,
                candidateFilters = { includeSpellIDs = include },
                -- The flow layout adds elementSpacing after every icon, the last in a group
                -- included, and groupSpacing on top before the next group
                -- (AnchorUtil.ApplyFlowLayout, Blizzard_SharedXMLBase/AnchorUtil.lua, forever
                -- branch). Every aura is its own group, so groupSpacing stays 0 or the gap
                -- between auras doubles.
                layout = { elementSpacing = spacing, groupSpacing = 0 },
                initializeFrame = function(button)
                    local ok, err = pcall(DecorateButton, button, aura, size)
                    if not ok then
                        initError = err
                    end
                end,
            })
            if initError then
                error(("aura '%s': %s"):format(tostring(aura.name or i), tostring(initError)))
            end
            groupCount = groupCount + 1
        end
    end

    if groupCount == 0 then
        container:SetEnabled(false)
        container:Hide()
        return nil
    end
    container:SetEnabled(true)
    return container
end

-- A stacked row hangs by its TOP from a holder one icon tall, which LayoutRows places.
local function CreateStackedRow(row)
    local container = CreateRow(row)
    if not container then
        return nil
    end
    local size = config.layout.iconSize
    local holder = CreateFrame("Frame", nil, UIParent)
    holder:SetSize(size, size)
    container:SetPoint("TOP", holder, "TOP")
    container:UpdateAllAuras()
    return container, holder
end

-- The external buffs row: as wide as the player block, so it wraps there.
local function CreateExternalsRow(row)
    local container = CreateRow(row, row.iconSize)
    if not container then
        return nil
    end
    container:SetFlowLayoutMaximumLineSize(ns.playerBlock:GetWidth())
    container:UpdateAllAuras()
    return container
end

local function Build()
    if not C_AuraContainerUtil then
        ns:Print("auras: Blizzard AuraContainer not available on this client")
        return
    end

    local externalsRow = config.externals
    if externalsRow and ns.playerBlock then
        local ok, result = pcall(CreateExternalsRow, externalsRow)
        if not ok then
            ns:Print(("auras: external buffs row failed: %s"):format(tostring(result)))
        elseif result then
            externals = result
            containers[#containers + 1] = { container = result, unit = externalsRow.unit }
        end
    end

    local anchor = ns.swingBar or ns.layoutAnchor
    local gap = config.layout.offsetY
    for rowIndex, row in ipairs(rows or {}) do
        local ok, result, holder = pcall(CreateStackedRow, row)
        if not ok then
            ns:Print(("auras: row %d (%s %s) failed: %s"):format(rowIndex, tostring(row.unit),
                tostring(row.filter), tostring(result)))
        elseif result then
            containers[#containers + 1] = { container = result, unit = row.unit }
            holders[#holders + 1] = { frame = holder, anchor = anchor, gap = gap }
            anchor, gap = holder, config.layout.rowSpacing
        end
    end
    LayoutRows()
end

-- Events ---------------------------------------------------------------------------

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("PLAYER_TARGET_CHANGED")
events:RegisterEvent("PLAYER_FOCUS_CHANGED")
events:RegisterUnitEvent("UNIT_PET", "player")
events:RegisterEvent("UI_SCALE_CHANGED")
events:RegisterEvent("DISPLAY_SIZE_CHANGED")

local function Refresh(unit)
    for _, entry in ipairs(containers) do
        if unit == nil or entry.unit == unit then
            entry.container:UpdateAllAuras()
        end
    end
end

events:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_LOGIN" then
        Build()
    elseif event == "PLAYER_ENTERING_WORLD" then
        Refresh()
    elseif event == "PLAYER_TARGET_CHANGED" then
        Refresh("target")
    elseif event == "PLAYER_FOCUS_CHANGED" then
        Refresh("focus")
    elseif event == "UNIT_PET" then
        Refresh("pet")
    elseif event == "UI_SCALE_CHANGED" or event == "DISPLAY_SIZE_CHANGED" then
        LayoutRows()
    end
end)

-- Slash: /tui auras scan -------------------------------------------------------

-- Prints current auras with their spell IDs so they can be copied into a class's auras section
-- (Config/Classes).
-- Only works out of combat: aura data is restricted in combat.
local function Scan()
    if InCombatLockdown() then
        ns:Print("auras scan: not available in combat")
        return
    end
    local function scanUnit(unit, filter)
        if not UnitExists(unit) then
            return
        end
        ns:Print(("%s %s:"):format(unit, filter))
        local found = false
        for i = 1, 40 do
            local ok, aura = pcall(C_UnitAuras.GetAuraDataByIndex, unit, i, filter)
            if not ok or not aura then
                break
            end
            if issecretvalue and (issecretvalue(aura.name) or issecretvalue(aura.spellId)) then
                ns:Print("  <secret aura data>")
                break
            end
            found = true
            ns:Print(("  %s  spellId %s  (duration %s)"):format(tostring(aura.name), tostring(aura.spellId),
                tostring(aura.duration)))
        end
        if not found then
            ns:Print("  (none)")
        end
    end
    scanUnit("player", "HELPFUL")
    scanUnit("player", "HARMFUL")
    scanUnit("target", "HARMFUL|PLAYER")
end

function AuraGroups:OnSlashCommand(args)
    args = args and args:lower() or ""
    if args == "scan" then
        Scan()
    else
        ns:Print("usage: /tui auras scan  - print spell IDs of your buffs, your debuffs, and your"
            .. " debuffs on target")
    end
end
