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
-- Each configured aura is its own aura group (maxFrameCount 1) so it can carry its own glow /
-- flash / sound decorations. All groups in a row share one container, whose built-in flow
-- layout places the visible icons left to right in config order and resizes the container to
-- fit. The container is anchored by its TOP to the resource bar, so the row grows outward
-- from the center.
--
-- Source: Gethe/wow-ui-source, forever branch, Interface/AddOns/Blizzard_AuraContainer.

local config = ns.AuraConfig
local _, playerClass = UnitClass("player")
local rows = config and config.classes and config.classes[playerClass]

local AuraGroups = ns:RegisterModule("auras", {})

local GLOW_TEXTURE = "Interface\\Buttons\\UI-ActionButton-Border"
local PANDEMIC_COLOR = { 1.0, 0.5, 0.0 }
local PROC_GLOW_ATLASES = {
    proc = "UI-HUD-ActionBar-Proc-Loop-Flipbook",
}
local AUTOCAST_PAD = 5 -- px the autocast ants are pushed outward (see AddAutoCastGlow)
local AUTOCAST_CORNER_SCALE = 0.7 -- autocast corner pieces relative to Blizzard's size
local DURATION_FONT_SIZE = 16
local COUNT_FONT_SIZE = 14
local containers = {} -- { container = frame, unit = string }

-- Button decoration ----------------------------------------------------------------

local function SetFontSize(fontString, size)
    local path, _, flags = fontString:GetFont()
    fontString:SetFont(path, size, flags)
end

-- Glow-style border texture centered on the button, sized relative to it.
local function CreateBorderGlow(button, size, color)
    local tex = button:CreateTexture(nil, "OVERLAY")
    tex:SetTexture(GLOW_TEXTURE)
    tex:SetBlendMode("ADD")
    tex:SetVertexColor(color[1], color[2], color[3])
    tex:SetSize(size * 1.8, size * 1.8)
    tex:SetPoint("CENTER", button, "CENTER")
    return tex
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
-- while the aura is.
local function AddAutoCastGlow(button, size, frameLevel)
    local scale = size / 45

    local holder = CreateFrame("Frame", nil, button)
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
    button:AddAuraShownAnimation(group)
end

-- Blizzard's action button proc glow (glow = "proc"). Mirrors the looping part
-- of ActionButtonSpellAlertTemplate (Blizzard_ActionBar/Shared/ActionButtonSpellAlerts.xml,
-- forever branch): a 6x5, 30-frame flipbook at 1.4x the button size. The one-shot start
-- burst is left out because the container replays shown animations on every full rebuild.
-- The texture rests at alpha 0 (a still flipbook shows the whole sprite sheet); the group's
-- first step raises it to 1, and stopping the group (aura gone) drops it back to 0.
local function AddProcGlow(button, size, atlas, frameLevel)
    local holder = CreateFrame("Frame", nil, button)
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
    button:AddAuraShownAnimation(group)
end

local function DecorateButton(button, aura, size)
    button:SetSize(size, size)

    local border = button:CreateTexture(nil, "BACKGROUND")
    border:SetPoint("TOPLEFT", -1, 1)
    border:SetPoint("BOTTOMRIGHT", 1, -1)
    border:SetColorTexture(0, 0, 0, 1)

    local icon = button:CreateTexture(nil, "ARTWORK")
    icon:SetAllPoints()
    icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    button:SetIcon(icon)

    -- Cooldown sweep: Blizzard drives it from the aura's duration object.
    local cooldown = CreateFrame("Cooldown", nil, button, "CooldownFrameTemplate")
    cooldown:SetAllPoints(icon)
    cooldown:SetDrawEdge(false)
    cooldown:SetHideCountdownNumbers(true) -- we draw our own centered text
    button:SetDurationCooldown(cooldown)

    -- Text lives on a child frame above the sweep (and above any glow at +1) so it is not
    -- darkened or covered.
    local overlay = CreateFrame("Frame", nil, button)
    overlay:SetAllPoints()
    overlay:SetFrameLevel(cooldown:GetFrameLevel() + 2)

    local duration = overlay:CreateFontString(nil, "OVERLAY", "GameFontHighlightOutline")
    duration:SetPoint("CENTER", button, "CENTER")
    SetFontSize(duration, DURATION_FONT_SIZE)
    button:SetDurationText(duration)

    local count = overlay:CreateFontString(nil, "OVERLAY", "GameFontHighlightOutline")
    count:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", -2, 2)
    SetFontSize(count, COUNT_FONT_SIZE)
    button:SetApplicationCount(count)

    local pandemic = CreateBorderGlow(button, size, PANDEMIC_COLOR)
    button:AddPandemicRegion(pandemic)

    if aura.glow then
        local style = aura.glow == true and "proc" or aura.glow
        local atlas = PROC_GLOW_ATLASES[style]
        if atlas then
            AddProcGlow(button, size, atlas, cooldown:GetFrameLevel() + 1)
        elseif style == "autocast" then
            AddAutoCastGlow(button, size, cooldown:GetFrameLevel() + 1)
        else
            ns:Print(("auras: '%s' has unknown glow '%s' (use \"proc\" or \"autocast\")")
                :format(tostring(aura.name), tostring(aura.glow)))
        end
    end

    if aura.flash or aura.sound then
        local flash = button:CreateTexture(nil, "OVERLAY")
        flash:SetAllPoints()
        flash:SetColorTexture(1, 1, 1, 1)
        flash:SetBlendMode("ADD")
        flash:SetAlpha(0)
        local group = flash:CreateAnimationGroup()
        local peak = aura.flash and 0.8 or 0
        local fadeIn = group:CreateAnimation("Alpha")
        fadeIn:SetFromAlpha(0)
        fadeIn:SetToAlpha(peak)
        fadeIn:SetDuration(0.12)
        fadeIn:SetOrder(1)
        local fadeOut = group:CreateAnimation("Alpha")
        fadeOut:SetFromAlpha(peak)
        fadeOut:SetToAlpha(0)
        fadeOut:SetDuration(0.35)
        fadeOut:SetOrder(2)
        if aura.sound then
            -- Experimental: the client may deny tainted scripts on aura-managed objects while
            -- auras are secret, in which case no sound plays.
            group:SetScript("OnPlay", function()
                PlaySound(aura.sound)
            end)
        end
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

local function CreateRow(rowIndex, row, anchor)
    local layout = config.layout
    local size = layout.iconSize

    local container = CreateFrame("AuraContainer", nil, UIParent, "CustomAuraContainerTemplate")
    local y = -(layout.offsetY + (rowIndex - 1) * (size + layout.rowSpacing))
    container:SetPoint("TOP", anchor, "BOTTOM", 0, y)
    container:SetUnit(row.unit)

    local groupCount = 0
    for i, aura in ipairs(row.auras or {}) do
        local include, n = BuildIncludeSet(aura)
        if n == 0 then
            ns:Print(("auras: '%s' has no spellIds, skipped"):format(tostring(aura.name or i)))
        else
            local initError
            container:AddAuraGroup(("aura%d"):format(i), row.filter, {
                maxFrameCount = 1,
                candidateFilters = { includeSpellIDs = include },
                layout = { elementSpacing = layout.spacing, groupSpacing = layout.spacing },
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
    container:UpdateAllAuras()
    return container
end

local function Build()
    if not rows then
        return
    end
    if not C_AuraContainerUtil then
        ns:Print("auras: Blizzard AuraContainer not available on this client")
        return
    end

    local anchor = ns.rageBar or UIParent
    for rowIndex, row in ipairs(rows) do
        local ok, result = pcall(CreateRow, rowIndex, row, anchor)
        if not ok then
            ns:Print(("auras: row %d (%s %s) failed: %s"):format(rowIndex, tostring(row.unit),
                tostring(row.filter), tostring(result)))
        elseif result then
            containers[#containers + 1] = { container = result, unit = row.unit }
        end
    end
end

-- Events ---------------------------------------------------------------------------

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("PLAYER_TARGET_CHANGED")
events:RegisterEvent("PLAYER_FOCUS_CHANGED")
events:RegisterUnitEvent("UNIT_PET", "player")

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
    end
end)

-- Slash: /tui auras scan -------------------------------------------------------

-- Prints current auras with their spell IDs so they can be copied into Config/Auras.lua.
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
    scanUnit("target", "HARMFUL|PLAYER")
end

function AuraGroups:OnSlashCommand(args)
    args = args and args:lower() or ""
    if args == "scan" then
        Scan()
    else
        ns:Print("usage: /tui auras scan  - print spell IDs of your buffs and your debuffs on target")
    end
end
