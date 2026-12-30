local _, ns = ...

-- Player, target, focus and target-of-target health blocks, replacing Blizzard's frames
-- (sizes in Config\UnitFrames.lua).
--
-- Each block is a SecureUnitButton (left-click targets the unit, right-click opens its menu)
-- holding one bar in the resource bars' style (ns.CreateBar) with the raid frames' fill atlas.
-- The player's and target's blocks flank the swing bar and resource bars, top edge level with
-- the swing bar's top; the focus and target-of-target blocks sit outside them, level with
-- their tops. Secure frames can't be laid out in combat, so a layout asked for in combat waits
-- for PLAYER_REGEN_ENABLED. The target, focus and target-of-target blocks follow their units
-- through RegisterUnitWatch, which works in combat. The target of target gets no unit events,
-- so it is polled, as Blizzard's own target-of-target frame is.
--
-- Text: "level name" left-aligned and "health · percent" right-aligned, both centred top to
-- bottom at one size, the name cut short before the health. The small blocks (focus, target of
-- target) show only the name, left-aligned and centred top to bottom.
-- - Names: on this client UnitName returns the first name and the surname; both are shown,
--   joined as NameUtil.FormatUnitNameForDisplay does (Blizzard_FrameXMLUtil, forever branch).
-- - The level is coloured as TargetFrameMixin:CheckLevel colours it
--   (Blizzard_UnitFrame\Mainline\TargetFrame.lua): GetDifficultyColor of
--   C_PlayerInfo.GetContentDifficultyCreatureForPlayer for units you can attack, gold
--   otherwise, "??" in red when the unit is too high to tell.
-- - Health values are secret in combat: UnitHealth / UnitHealthMax only go to the StatusBar,
--   to AbbreviateNumbers (Localization API: SecretArguments AllowedWhenTainted, so 23456 ->
--   "23.5K" works in combat too) and to the FontString's formatting; the percent comes from
--   UnitHealthPercent through a 0..1 -> 0..100 curve.
--
-- Colour: players in their class colour. Anything else as TargetFrameMixin:CheckFaction tells
-- them apart: grey when tapped by someone else (UnitIsTapDenied and not player-controlled),
-- else by UnitReaction: red if hostile (1-3), yellow if neutral (4), green if friendly.
--
-- Icons: the target block shows the nameplates' elite / rare icon over its top-right corner
-- (NamePlateClassificationFrameMixin, Blizzard_NamePlates). The player block shows Blizzard's
-- combat swords or resting Zzz centred on its bottom edge and the leader crown inside its
-- top-left corner (PlayerFrame.lua / .xml, Blizzard_UnitFrame\Mainline), and what the
-- class's stance bar has selected in an icon above its top-right corner, one gap clear (see
-- Stance icon below). Every block shows the unit's raid marker centred on its top edge, as
-- TargetFrameMixin:UpdateRaidTargetIcon does: GetRaidTargetIndex into SetSpriteSheetCell on
-- the 4 x 4 raid icon sheet. The index is a secret return; SetSpriteSheetCell takes a secret
-- cell, and a secret index that can't be shown (no marker) makes the call fail, hiding it.
--
-- Target cast bar: stacked above the target block, as wide as it, its bottom border just clear
-- of the elite icon on the block's top edge; the spell icon, then the bar. Driven as the
-- player's cast bar (CastBar.lua) is, since the target's cast info is secret when spell casts
-- are restricted: the duration object goes to StatusBar:SetTimerDuration, the name and icon to
-- their widgets, and events are paired by castBarID (never secret). Yellow for casts, green for
-- channels, grey when it can't be interrupted (the classic cast bar's colours): the
-- notInterruptible flag may be secret, so the game picks the colour through
-- SetVertexColorFromBoolean; UNIT_SPELLCAST_(NOT_)INTERRUPTIBLE switch it mid-cast.
-- Interrupted / failed casts flash red with Blizzard's INTERRUPTED / FAILED text.
--
-- Target power: a strip along the bottom of the target block, under a 1px divider, coloured
-- by its power type (PowerBarColor, as Blizzard's mana bars). UnitPower / UnitPowerMax may be
-- secret: they only go to the StatusBar and to the text centred on the strip, mana as a
-- percent (UnitPowerPercent through the percent curve), rage and energy as the number. A unit
-- with no power (a plain max of 0), or an NPC with rage, hides the strip, so the health fills
-- the block.
--
-- Incoming heals (player and target): UnitGetIncomingHeals is secret, so it can't be added to
-- the health. Instead a second StatusBar as wide as the block starts at the health fill's
-- right edge (anchored to GetStatusBarTexture) and takes the secret amount against the secret
-- max health, so the game works out its length; a clipping frame the size of the block cuts
-- off what would overflow past its right edge. Shields (UnitGetTotalAbsorbs, also secret) are a
-- third such bar in white, starting at the incoming heals' right edge.
--
-- Target auras use Blizzard's CustomAuraContainerTemplate (Blizzard_AuraContainer, forever
-- branch), as the aura rows do: Blizzard's code picks the auras and fills in the icons. Two
-- aura groups in one flow layout as wide as the block, all one size: debuffs, then buffs on a
-- new line. (Your debuffs can't be split from others' on this client: Docs\Bugfixes\0016.)
-- Debuffs carry the dispel-type border of Blizzard's TargetFrameDebuffButtonTemplate
-- (UI-Debuff-Overlays, coloured by dispel type).

local config = ns.UnitFrameConfig
local smallConfig = config.small
local auraConfig = config.auras
local castConfig = config.cast

local TEXTURE = "RaidFrame-Hp-Fill"     -- Blizzard's raid frame health fill (CompactUnitFrame.xml)
local TEXT_PADDING = 6
local EDGE_PADDING = 2                      -- the player's and target's text from their side edges
local MOB_COLOR = { 0.15, 0.75, 0.20 }      -- friendly NPCs
local HOSTILE_COLOR = { 0.80, 0.20, 0.15 }
local NEUTRAL_COLOR = { 0.90, 0.70, 0.00 }
local TAPPED_COLOR = { 0.50, 0.50, 0.50 }   -- Blizzard's tapped grey (CheckFaction)
local RAID_ICON_TEXTURE = "Interface\\TargetingFrame\\UI-RaidTargetingIcons"
local RAID_ICON_GRID = 4                    -- RAID_TARGET_TEXTURE_ROWS / _COLUMNS
local BACKGROUND_COLOR = { 0, 0, 0, 1 }
local HEAL_COLOR = { 0.0, 0.83, 0.77, 0.8 } -- Blizzard's raid-frame heal prediction teal
local ABSORB_COLOR = { 1.0, 1.0, 1.0, 0.6 } -- shields: white, after the incoming heals
local LEVEL_COLOR = { 1.0, 0.82, 0.0 }      -- Blizzard's level colour for units you can't attack
local UNKNOWN_LEVEL_COLOR = { 1.0, 0.1, 0.1 }
local LEVEL_SEPARATOR = " "                 -- the level stands apart by its colour
local HEALTH_SEPARATOR = " \194\183 "       -- middle dot (U+00B7) in UTF-8
local SURNAME_SEPARATOR = Constants and Constants.CharacterNameSeparatorConsts
    and Constants.CharacterNameSeparatorConsts.CHARACTERNAME_SURNAME_SEPARATOR or " "
local TOT_UPDATE_INTERVAL = 0.2
local CLASSIFICATION_SIZE = 24              -- the target's elite / rare icon
local COMBAT_SIZE = 20                      -- the player's combat swords
local REST_SIZE = 30                        -- the player's Zzz (Blizzard's size)
local LEADER_SIZE = 16                      -- the player's leader crown
local MANA_COLOR = { 0.0, 0.0, 1.0 }        -- PowerBarColor.MANA, for unknown power types
-- As the nameplates show them (NamePlateClassificationFrameMixin:GetClassificationAtlasElement).
local CLASSIFICATION_ATLAS = {
    elite = "nameplates-icon-elite-gold",
    worldboss = "nameplates-icon-elite-gold",
    rareelite = "nameplates-icon-elite-silver",
    rare = "UI-HUD-UnitFrame-Target-PortraitOn-Boss-Rare-Star",
}
-- The classic cast bar's yellow / green / grey / red (CASTBAR_CLASSIC_* in CastingBarFrame.lua,
-- Blizzard_UIPanels_Game\Shared), as ColorMixins for SetVertexColorFromBoolean.
local CAST_COLOR = CreateColor(1.0, 0.7, 0.0)
local CHANNEL_COLOR = CreateColor(0.0, 1.0, 0.0)
local LOCKED_CAST_COLOR = CreateColor(0.7, 0.7, 0.7)
local INTERRUPTED_CAST_COLOR = CreateColor(1.0, 0.0, 0.0)
local INTERRUPT_HOLD = 0.5                  -- s the red interrupted bar stays
local LATE_INTERRUPT = 0.2                  -- s after a stop in which an interrupt still counts

local IsSecret = ns.IsSecret

local UnitFrames = ns:RegisterModule("unitframes", {}, {
    { "debug", "print the blocks' size and the target's details, raid marker and cast" },
})

-- 0..1 -> 0..100, evaluated by the game so the secret percent never passes through our code.
local percentCurve = C_CurveUtil.CreateCurve()
percentCurve:AddPoint(0, 0)
percentCurve:AddPoint(1, 100)

-- Health below 10,000 as is, above it in thousands (and millions) with one decimal: 23456 ->
-- "23.5K". The breakpoints follow the NumberAbbreviationBreakpoint doc (significandDivisor x
-- fractionDivisor = the named order).
local abbreviateOptions
do
    local breakpoints = {
        { breakpoint = 1000000, abbreviation = "M", significandDivisor = 100000, fractionDivisor = 10,
          abbreviationIsGlobal = false },
        { breakpoint = 10000, abbreviation = "K", significandDivisor = 100, fractionDivisor = 10,
          abbreviationIsGlobal = false },
    }
    abbreviateOptions = { breakpointData = breakpoints }
    local ok, abbreviateConfig = pcall(CreateAbbreviateConfig, breakpoints)
    if ok and abbreviateConfig then
        abbreviateOptions = { config = abbreviateConfig }
    end
end

local function Plain(value)
    if IsSecret(value) then
        return nil
    end
    return value
end

-- Colours the bar in the unit's class colour; false if it can't. The class is secret whenever
-- unit identity is restricted (UnitClass: SecretWhenUnitIdentityRestricted), as for the target
-- of target, so it is never compared: C_ClassColor.GetClassColor takes a secret class
-- (SecretArguments AllowedWhenTainted), and its colour goes straight to the bar. Any error on
-- the way (no class, a colour the bar refuses) leaves the bar to the caller.
local function SetClassColor(bar, unit)
    local _, classFile = UnitClass(unit)
    if not IsSecret(classFile) and not classFile then
        return false
    end
    return (pcall(function()
        local color = C_ClassColor.GetClassColor(classFile)
        bar:SetStatusBarColor(color.r, color.g, color.b)
    end))
end

local function Hex(color)
    return ("%02x%02x%02x"):format(math.floor(color[1] * 255 + 0.5), math.floor(color[2] * 255 + 0.5),
        math.floor(color[3] * 255 + 0.5))
end

-- The unit's level wrapped in its colour code, as TargetFrameMixin:CheckLevel colours it; nil
-- if the level can't be read.
local function LevelText(unit)
    local level = Plain(UnitEffectiveLevel(unit))
    if type(level) ~= "number" then
        return nil
    end
    if level <= 0 then
        return ("|cff%s??|r"):format(Hex(UNKNOWN_LEVEL_COLOR))
    end
    local color = LEVEL_COLOR
    if Plain(UnitCanAttack("player", unit)) then
        local difficulty = Plain(C_PlayerInfo.GetContentDifficultyCreatureForPlayer(unit))
        local difficultyColor = difficulty and GetDifficultyColor(difficulty)
        if difficultyColor then
            color = { difficultyColor.r, difficultyColor.g, difficultyColor.b }
        end
    end
    return ("|cff%s%d|r"):format(Hex(color), level)
end

-- Blocks ------------------------------------------------------------------------------

local blocks = {}

-- The raid frames' fill atlas on a StatusBar; the bar colour tints it.
local function SetFillAtlas(bar)
    bar:SetStatusBarTexture(TEXTURE)
    local fill = bar:GetStatusBarTexture()
    if fill:GetAtlas() ~= TEXTURE then
        fill:SetAtlas(TEXTURE)
    end
end

-- The shared font (ns.FONT) at `size`, on one line.
local function SetBlockFont(text, size)
    ns.SetFont(text, size)
    text:SetWordWrap(false)
end

-- small: the focus and target-of-target sizes, showing only the name (no level, no health
-- text). classification: show the elite / rare icon. heals: show incoming heals. power:
-- show the unit's power along the bottom.
local function CreateBlock(unit, name, small, classification, heals, power)
    local sizes = small and smallConfig or config
    local button = CreateFrame("Button", name, UIParent, "SecureUnitButtonTemplate")
    ns.SetLayer(button)
    button:SetSize(sizes.width, sizes.height)
    button:SetAttribute("unit", unit)
    button:SetAttribute("*type1", "target")
    button:SetAttribute("*type2", "togglemenu")
    button:RegisterForClicks("AnyUp")

    local bar, overlay, layoutBorder = ns.CreateBar(nil, button, sizes.height, MOB_COLOR)
    bar:SetAllPoints(button)
    -- The text and border stay above the heal bar (+1) and the power strip (+2).
    overlay:SetFrameLevel(bar:GetFrameLevel() + 3)
    SetFillAtlas(bar)
    -- Opaque, over the shared bar style's see-through background.
    local background = bar:CreateTexture(nil, "BACKGROUND", nil, 1)
    background:SetAllPoints()
    background:SetColorTexture(BACKGROUND_COLOR[1], BACKGROUND_COLOR[2], BACKGROUND_COLOR[3],
        BACKGROUND_COLOR[4])

    local healBar, absorbBar
    if heals then
        local clip = CreateFrame("Frame", nil, bar)
        clip:SetAllPoints(bar)
        clip:SetClipsChildren(true)
        clip:SetFrameLevel(bar:GetFrameLevel() + 1)
        local fill = bar:GetStatusBarTexture()
        healBar = CreateFrame("StatusBar", nil, clip)
        healBar:SetPoint("TOPLEFT", fill, "TOPRIGHT", 0, 0)
        healBar:SetPoint("BOTTOMLEFT", fill, "BOTTOMRIGHT", 0, 0)
        healBar:SetWidth(sizes.width)
        SetFillAtlas(healBar)
        healBar:SetStatusBarColor(HEAL_COLOR[1], HEAL_COLOR[2], HEAL_COLOR[3], HEAL_COLOR[4])
        healBar:SetMinMaxValues(0, 1)
        healBar:SetValue(0)

        absorbBar = CreateFrame("StatusBar", nil, clip)
        local healFill = healBar:GetStatusBarTexture()
        absorbBar:SetPoint("TOPLEFT", healFill, "TOPRIGHT", 0, 0)
        absorbBar:SetPoint("BOTTOMLEFT", healFill, "BOTTOMRIGHT", 0, 0)
        absorbBar:SetWidth(sizes.width)
        SetFillAtlas(absorbBar)
        absorbBar:SetStatusBarColor(ABSORB_COLOR[1], ABSORB_COLOR[2], ABSORB_COLOR[3],
            ABSORB_COLOR[4])
        absorbBar:SetMinMaxValues(0, 1)
        absorbBar:SetValue(0)
    end

    -- Over the bottom of the health bar (and the heals), under the text and border.
    local powerBar, powerDivider
    if power then
        powerBar = CreateFrame("StatusBar", nil, bar)
        powerBar:SetPoint("BOTTOMLEFT", button, "BOTTOMLEFT", 0, 0)
        powerBar:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", 0, 0)
        powerBar:SetHeight(config.powerHeight)
        powerBar:SetFrameLevel(bar:GetFrameLevel() + 2)
        SetFillAtlas(powerBar)
        powerBar:SetStatusBarColor(MANA_COLOR[1], MANA_COLOR[2], MANA_COLOR[3])
        powerBar:SetMinMaxValues(0, 1)
        powerBar:SetValue(0)
        local powerBackground = powerBar:CreateTexture(nil, "BACKGROUND")
        powerBackground:SetAllPoints()
        powerBackground:SetColorTexture(BACKGROUND_COLOR[1], BACKGROUND_COLOR[2], BACKGROUND_COLOR[3],
            BACKGROUND_COLOR[4])
        -- One physical pixel above the strip (height set in Layout), like the line between the
        -- swing bar and the rage bar.
        powerDivider = powerBar:CreateTexture(nil, "OVERLAY")
        powerDivider:SetColorTexture(0, 0, 0, 1)
        powerDivider:SetPoint("BOTTOMLEFT", powerBar, "TOPLEFT", 0, 0)
        powerDivider:SetPoint("BOTTOMRIGHT", powerBar, "TOPRIGHT", 0, 0)
    end

    -- Centred top to bottom on the whole block, so it sits at the same height on the player's
    -- and target's blocks, and below the raid marker and the leader crown.
    local nameText = overlay:CreateFontString(nil, "OVERLAY", "GameFontHighlightOutline")
    SetBlockFont(nameText, config.nameSize)
    local edge = small and TEXT_PADDING or EDGE_PADDING
    nameText:SetPoint("LEFT", overlay, "LEFT", edge, 0)
    nameText:SetJustifyH("LEFT")
    local healthText
    if small then
        -- The name alone.
        nameText:SetPoint("RIGHT", overlay, "RIGHT", -TEXT_PADDING, 0)
    else
        -- Opposite the name, at its size and height.
        healthText = overlay:CreateFontString(nil, "OVERLAY", "GameFontHighlightOutline")
        SetBlockFont(healthText, config.nameSize)
        healthText:SetPoint("RIGHT", overlay, "RIGHT", -edge, 0)
        healthText:SetJustifyH("RIGHT")
        -- Cut short (no wrapping) where the health text starts.
        nameText:SetPoint("RIGHT", healthText, "LEFT", -TEXT_PADDING, 0)
    end

    -- The power centred on the strip: mana as a percent, rage and energy as the number.
    local powerText
    if power then
        powerText = overlay:CreateFontString(nil, "OVERLAY", "GameFontHighlightOutline")
        SetBlockFont(powerText, config.powerTextSize)
        powerText:SetPoint("CENTER", powerBar, "CENTER", 0, 0)
        powerText:SetJustifyH("CENTER")
    end

    local classificationIcon
    if classification then
        -- Centred on the top edge, reaching 4px past the block's right edge over the corner:
        -- the gap between borders is 5px, so it stays clear of the target-of-target block.
        classificationIcon = overlay:CreateTexture(nil, "OVERLAY", nil, 7)
        classificationIcon:SetSize(CLASSIFICATION_SIZE, CLASSIFICATION_SIZE)
        classificationIcon:SetPoint("RIGHT", button, "TOPRIGHT", 4, 0)
        classificationIcon:Hide()
    end

    -- Centred on the top edge, half above the block.
    local raidIconSize = small and config.smallRaidIconSize or config.raidIconSize
    local raidIcon = overlay:CreateTexture(nil, "OVERLAY", nil, 6)
    raidIcon:SetTexture(RAID_ICON_TEXTURE)
    raidIcon:SetSize(raidIconSize, raidIconSize)
    raidIcon:SetPoint("CENTER", button, "TOP", 0, 0)
    raidIcon:Hide()

    local block = {
        unit = unit,
        button = button,
        bar = bar,
        name = nameText,
        health = healthText,        -- nil on the small blocks
        small = small,
        classification = classificationIcon,
        raidIcon = raidIcon,
        healBar = healBar,
        absorbBar = absorbBar,
        powerBar = powerBar,
        powerDivider = powerDivider,
        powerText = powerText,
        layoutBorder = layoutBorder,
        width = sizes.width,
        height = sizes.height,
    }
    blocks[#blocks + 1] = block
    return block
end

local player = CreateBlock("player", "TrashUIPlayerBlock", false, false, true)
ns.playerBlock = player.button -- the external buffs row hangs under it (AuraGroups.lua)
local target = CreateBlock("target", "TrashUITargetBlock", false, true, true, true)
local focus = CreateBlock("focus", "TrashUIFocusBlock", true)
local targetTarget = CreateBlock("targettarget", "TrashUITargetTargetBlock", true)
RegisterUnitWatch(target.button)
RegisterUnitWatch(focus.button)
RegisterUnitWatch(targetTarget.button)

-- Player status icons ---------------------------------------------------------------

-- As PlayerFrame_UpdateStatus shows them: crossed swords while auto-attacking
-- (PLAYER_ENTER_COMBAT) or in combat (PLAYER_REGEN_DISABLED), else the animated Zzz while
-- resting, both centred on the block's bottom edge, half below it. The leader crown (the guide
-- icon in LFG groups, PlayerFrame_UpdatePartyLeader) sits inside the top-left corner.
local statusFrame = CreateFrame("Frame", nil, player.button)
statusFrame:SetAllPoints(player.button)
statusFrame:SetFrameLevel(player.button:GetFrameLevel() + 10)

local combatIcon = statusFrame:CreateTexture(nil, "OVERLAY")
combatIcon:SetAtlas("UI-HUD-UnitFrame-Player-CombatIcon")
combatIcon:SetSize(COMBAT_SIZE, COMBAT_SIZE)
combatIcon:SetPoint("CENTER", player.button, "BOTTOM", 0, 0)
combatIcon:Hide()

-- PlayerRestLoop: a 42-frame flipbook (7 rows x 6 columns) looping every 1.5 s.
local restIcon = statusFrame:CreateTexture(nil, "OVERLAY")
restIcon:SetAtlas("UI-HUD-UnitFrame-Player-Rest-Flipbook")
restIcon:SetSize(REST_SIZE, REST_SIZE)
restIcon:SetPoint("CENTER", player.button, "BOTTOM", 0, 0)
restIcon:Hide()
local restAnimation = restIcon:CreateAnimationGroup()
restAnimation:SetLooping("REPEAT")
local restFlipBook = restAnimation:CreateAnimation("FlipBook")
restFlipBook:SetDuration(1.5)
restFlipBook:SetFlipBookRows(7)
restFlipBook:SetFlipBookColumns(6)
restFlipBook:SetFlipBookFrames(42)
restFlipBook:SetFlipBookFrameWidth(0)
restFlipBook:SetFlipBookFrameHeight(0)
restFlipBook:SetSmoothing("NONE")

local leaderIcon = statusFrame:CreateTexture(nil, "OVERLAY")
leaderIcon:SetSize(LEADER_SIZE, LEADER_SIZE)
leaderIcon:SetPoint("TOPLEFT", player.button, "TOPLEFT", 0, 0)
leaderIcon:Hide()

local autoAttacking, onHateList = false, false

local function UpdateStatus()
    local inCombat = autoAttacking or onHateList
    combatIcon:SetShown(inCombat)
    local resting = not inCombat and IsResting()
    restIcon:SetShown(resting)
    if resting then
        if not restAnimation:IsPlaying() then
            restAnimation:Play()
        end
    else
        restAnimation:Stop()
    end
end

local function UpdateLeader()
    if UnitIsGroupLeader("player") then
        leaderIcon:SetAtlas(HasLFGRestrictions() and "UI-HUD-UnitFrame-Player-Group-GuideIcon"
            or "UI-HUD-UnitFrame-Player-Group-LeaderIcon")
        leaderIcon:Show()
    else
        leaderIcon:Hide()
    end
end

local statusEvents = CreateFrame("Frame")
for _, event in ipairs({ "PLAYER_ENTERING_WORLD", "PLAYER_ENTER_COMBAT", "PLAYER_LEAVE_COMBAT",
    "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED", "PLAYER_UPDATE_RESTING",
    "PARTY_LEADER_CHANGED", "GROUP_ROSTER_UPDATE" }) do
    statusEvents:RegisterEvent(event)
end
statusEvents:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_ENTER_COMBAT" then
        autoAttacking = true
    elseif event == "PLAYER_LEAVE_COMBAT" then
        autoAttacking = false
    elseif event == "PLAYER_REGEN_DISABLED" then
        onHateList = true
    elseif event == "PLAYER_REGEN_ENABLED" then
        onHateList = false
    elseif event == "PLAYER_ENTERING_WORLD" then
        onHateList = UnitAffectingCombat("player") and true or false
    end
    UpdateStatus()
    UpdateLeader()
end)

-- Stance icon -------------------------------------------------------------------------

-- What the class's native stance bar has selected (a warrior's stance; later a druid's form,
-- a paladin's aura, a shaman's totems), shown on the player block: the icon's bottom-right
-- corner on the block's top-right corner, one gap (config.gap) between their borders. The
-- class config's `stanceIcon` section names the source; without one there is no icon.
--
-- A source has the events that change it and Read, which returns the icon's texture, or nil to
-- hide it.

local STANCE_SOURCES = {}

-- The stance bar of shapeshift forms (Blizzard's StanceBar): GetShapeshiftForm is the active
-- row's index, 0 for none. Both it and GetShapeshiftFormInfo are plain in combat (Yara-addon
-- probe round 11). The active row's own icon is a generic one, so the picture comes from the
-- row's spell ID. An index past the bar's rows (a rogue's Shadow Dance) must not be looked up.
-- Tested for warrior stances only.
STANCE_SOURCES.shapeshift = {
    events = { "UPDATE_SHAPESHIFT_FORM", "UPDATE_SHAPESHIFT_FORMS" },
    Read = function()
        local index = Plain(GetShapeshiftForm())
        local count = Plain(GetNumShapeshiftForms())
        if not index or not count or index < 1 or index > count then
            return nil
        end
        local _, _, _, spellID = GetShapeshiftFormInfo(index)
        local ok, file = pcall(C_Spell.GetSpellTexture, spellID)
        if not ok then
            return nil
        end
        return file -- never tested for truth: it may be secret
    end,
}

local stanceConfig = ns.ClassConfig("stanceIcon")
local stanceSource = stanceConfig and STANCE_SOURCES[stanceConfig.source]
if stanceConfig and not stanceSource then
    ns:Print(("unitframes: unknown stanceIcon source '%s'"):format(tostring(stanceConfig.source)))
end

local stanceFrame = CreateFrame("Frame", nil, player.button)
stanceFrame:SetFrameLevel(player.button:GetFrameLevel() + 10)
stanceFrame:Hide()
local stanceBorder = stanceFrame:CreateTexture(nil, "BACKGROUND")
stanceBorder:SetColorTexture(0, 0, 0, 1)
local stanceTexture = stanceFrame:CreateTexture(nil, "ARTWORK")
stanceTexture:SetAllPoints()
stanceTexture:SetTexCoord(0.07, 0.93, 0.07, 0.93)

local function UpdateStance()
    local file = stanceSource.Read()
    stanceTexture:SetTexture(file)
    stanceFrame:SetShown(IsSecret(file) or file ~= nil) -- a secret texture still shows
end

if stanceSource then
    local stanceEvents = CreateFrame("Frame")
    stanceEvents:RegisterEvent("PLAYER_ENTERING_WORLD")
    for _, event in ipairs(stanceSource.events) do
        stanceEvents:RegisterEvent(event)
    end
    stanceEvents:SetScript("OnEvent", UpdateStance)
end

-- Updates -----------------------------------------------------------------------------

-- Errors in one update can't stop the others; each distinct error is printed once.
local reportedErrors = {}
local function Try(what, fn, ...)
    local ok, err = pcall(fn, ...)
    if not ok then
        local message = IsSecret(err) and "<secret error>" or tostring(err)
        if not reportedErrors[what .. message] then
            reportedErrors[what .. message] = true
            ns:Print(("unitframes: %s failed: %s"):format(what, message))
        end
    end
end

local function UpdateColor(block)
    local unit = block.unit
    if Plain(UnitIsPlayer(unit)) and SetClassColor(block.bar, unit) then
        return
    end
    local color = MOB_COLOR
    if Plain(UnitIsTapDenied(unit)) and not Plain(UnitPlayerControlled(unit)) then
        color = TAPPED_COLOR
    else
        local reaction = Plain(UnitReaction(unit, "player"))
        if type(reaction) == "number" then
            if reaction <= 3 then
                color = HOSTILE_COLOR
            elseif reaction == 4 then
                color = NEUTRAL_COLOR
            end
        end
    end
    block.bar:SetStatusBarColor(color[1], color[2], color[3])
end

-- The index is secret: shown through SetSpriteSheetCell, which takes a secret cell. Without a
-- marker the index is nil, and the call fails on it: then the icon hides.
local function UpdateRaidIcon(block)
    local icon = block.raidIcon
    local index = GetRaidTargetIndex(block.unit)
    if not IsSecret(index) and not index then
        icon:Hide()
        return
    end
    local ok = pcall(icon.SetSpriteSheetCell, icon, index, RAID_ICON_GRID, RAID_ICON_GRID)
    icon:SetShown(ok)
end

-- "level first name surname" (the surname is UnitName's second return on this client; nil
-- for NPCs), without the level on the small blocks. The names may be secret: then they only go
-- to the FontString's formatting.
local function UpdateName(block)
    local name, surname = UnitName(block.unit)
    local level = not block.small and LevelText(block.unit)
    local prefix = level and (level .. LEVEL_SEPARATOR) or ""
    if IsSecret(surname) or (surname and surname ~= "") then
        block.name:SetFormattedText("%s%s%s%s", prefix, name, SURNAME_SEPARATOR, surname)
    else
        block.name:SetFormattedText("%s%s", prefix, name)
    end
end

local function UpdateClassification(block)
    local icon = block.classification
    if not icon then
        return
    end
    local atlas = CLASSIFICATION_ATLAS[Plain(UnitClassification(block.unit)) or ""]
    if atlas then
        icon:SetAtlas(atlas)
        icon:Show()
    else
        icon:Hide()
    end
end

-- Incoming heals and shields. An amount may be secret (then it only goes to the StatusBar) or
-- nil with none.
local function UpdateHeals(block)
    local healBar = block.healBar
    if not healBar then
        return
    end
    local unit = block.unit
    local maxHealth = UnitHealthMax(unit)
    healBar:SetMinMaxValues(0, maxHealth)
    local amount = UnitGetIncomingHeals(unit)
    if not IsSecret(amount) and not amount then
        amount = 0
    end
    healBar:SetValue(amount)

    block.absorbBar:SetMinMaxValues(0, maxHealth)
    local absorbs = UnitGetTotalAbsorbs and UnitGetTotalAbsorbs(unit)
    if not IsSecret(absorbs) and not absorbs then
        absorbs = 0
    end
    block.absorbBar:SetValue(absorbs)
end

local function UpdatePowerColor(block)
    local _, token = UnitPowerType(block.unit)
    local color = PowerBarColor[Plain(token) or ""]
    if color then
        block.powerBar:SetStatusBarColor(color.r, color.g, color.b)
    else
        block.powerBar:SetStatusBarColor(MANA_COLOR[1], MANA_COLOR[2], MANA_COLOR[3])
    end
end

-- Secret values only go to the StatusBar. The strip (and its divider) hides, letting the health
-- fill the block, for:
-- - no power: a plain max of 0. A secret max can't be checked, so the strip shows then.
-- - NPCs with rage: it tells nothing useful about them. Players keep it, and so does a unit
--   that can't be told to be an NPC (UnitIsPlayer secret).
-- The power type is never secret.
local function UpdatePower(block)
    local powerBar = block.powerBar
    if not powerBar then
        return
    end
    local unit = block.unit
    local _, token = UnitPowerType(unit)
    token = Plain(token)
    local max = UnitPowerMax(unit)
    if (not IsSecret(max) and max <= 0)
        or (token == "RAGE" and Plain(UnitIsPlayer(unit)) == false) then
        powerBar:Hide()
        block.powerText:SetText("")
        return
    end
    powerBar:Show()
    powerBar:SetMinMaxValues(0, max)
    powerBar:SetValue(UnitPower(unit))
    -- Mana as a percent; rage and energy (out of 100) as the number.
    if token == "MANA" then
        block.powerText:SetFormattedText("%.0f%%", UnitPowerPercent(unit, nil, false, percentCurve))
    else
        block.powerText:SetFormattedText("%s", AbbreviateNumbers(UnitPower(unit), abbreviateOptions))
    end
end

local function UpdateHealth(block)
    local unit = block.unit
    if not UnitExists(unit) then
        return
    end
    block.bar:SetMinMaxValues(0, UnitHealthMax(unit))
    block.bar:SetValue(UnitHealth(unit))
    Try(unit .. " heals", UpdateHeals, block)
    if not block.health then
        return
    end
    if Plain(UnitIsDeadOrGhost(unit)) then
        block.health:SetText(DEAD)
        return
    end
    block.health:SetFormattedText("%s%s%.0f%%", AbbreviateNumbers(UnitHealth(unit), abbreviateOptions),
        HEALTH_SEPARATOR, UnitHealthPercent(unit, false, percentCurve))
end

local function RefreshBlock(block)
    if not UnitExists(block.unit) then
        return
    end
    Try(block.unit .. " colour", UpdateColor, block)
    Try(block.unit .. " name", UpdateName, block)
    Try(block.unit .. " classification", UpdateClassification, block)
    Try(block.unit .. " raid icon", UpdateRaidIcon, block)
    Try(block.unit .. " health", UpdateHealth, block)
    if block.powerBar then
        Try(block.unit .. " power colour", UpdatePowerColor, block)
        Try(block.unit .. " power", UpdatePower, block)
    end
end

-- Target cast bar ---------------------------------------------------------------------

local ELAPSED = Enum.StatusBarTimerDirection and Enum.StatusBarTimerDirection.ElapsedTime or 0
local REMAINING = Enum.StatusBarTimerDirection and Enum.StatusBarTimerDirection.RemainingTime or 1
local IMMEDIATE = Enum.StatusBarInterpolation and Enum.StatusBarInterpolation.Immediate or 0

-- Icon and bar in one frame with one border around both (laid out in Layout).
local castFrame = CreateFrame("Frame", "TrashUITargetCastBar", UIParent)
ns.SetLayer(castFrame)
castFrame:SetSize(config.width, castConfig.height)
castFrame:Hide()

local castBackground = castFrame:CreateTexture(nil, "BACKGROUND")
castBackground:SetAllPoints()
castBackground:SetColorTexture(BACKGROUND_COLOR[1], BACKGROUND_COLOR[2], BACKGROUND_COLOR[3],
    BACKGROUND_COLOR[4])

local castIcon = castFrame:CreateTexture(nil, "ARTWORK")
castIcon:SetPoint("TOPLEFT")
castIcon:SetSize(castConfig.height, castConfig.height)
castIcon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

local castBar = CreateFrame("StatusBar", nil, castFrame)
castBar:SetPoint("TOPLEFT", castIcon, "TOPRIGHT", 0, 0)
castBar:SetPoint("BOTTOMRIGHT")
SetFillAtlas(castBar)
castBar:SetMinMaxValues(0, 1)
castBar:SetValue(0)

local castOverlay = CreateFrame("Frame", nil, castFrame)
castOverlay:SetAllPoints()
castOverlay:SetFrameLevel(castBar:GetFrameLevel() + 1)
local layoutCastBorder = ns.AddPixelBorder(castFrame, castOverlay, 0, 0, 0, 1)

-- Interrupted / failed: a full red fill over the bar (a timer bar can't be told to stop).
local castFinish = castOverlay:CreateTexture(nil, "BACKGROUND")
castFinish:SetAllPoints(castBar)
castFinish:SetAtlas(TEXTURE)
castFinish:SetVertexColor(INTERRUPTED_CAST_COLOR:GetRGB())
castFinish:Hide()

local castDivider = castOverlay:CreateTexture(nil, "BORDER")
castDivider:SetColorTexture(0, 0, 0, 1)
castDivider:SetPoint("TOPLEFT", castIcon, "TOPRIGHT")
castDivider:SetPoint("BOTTOMLEFT", castIcon, "BOTTOMRIGHT")

local castTime = castOverlay:CreateFontString(nil, "OVERLAY", "GameFontHighlightOutline")
SetBlockFont(castTime, castConfig.textSize)
castTime:SetPoint("RIGHT", castBar, "RIGHT", -TEXT_PADDING, 0)
castTime:SetJustifyH("RIGHT")

local castName = castOverlay:CreateFontString(nil, "OVERLAY", "GameFontHighlightOutline")
SetBlockFont(castName, castConfig.textSize)
castName:SetPoint("LEFT", castBar, "LEFT", TEXT_PADDING, 0)
castName:SetPoint("RIGHT", castTime, "LEFT", -TEXT_PADDING, 0)
castName:SetJustifyH("LEFT")

local targetCast                -- { castBarID, channel, duration, state, ended }
local castHideTimer

local function CancelCastHide()
    if castHideTimer then
        castHideTimer:Cancel()
        castHideTimer = nil
    end
end

local function HideTargetCast()
    CancelCastHide()
    targetCast = nil
    castFrame:Hide()
end

-- notInterruptible may be secret: then the game picks the colour.
local function ColorTargetCast(notInterruptible, channel)
    local fill = castBar:GetStatusBarTexture()
    local normal = channel and CHANNEL_COLOR or CAST_COLOR
    if IsSecret(notInterruptible) then
        if not pcall(fill.SetVertexColorFromBoolean, fill, notInterruptible, LOCKED_CAST_COLOR, normal) then
            fill:SetVertexColor(normal:GetRGB())
        end
    else
        fill:SetVertexColor((notInterruptible and LOCKED_CAST_COLOR or normal):GetRGB())
    end
end

local function SetCastTimer(duration, channel)
    pcall(castBar.SetMinMaxValues, castBar, 0, duration:GetTotalDuration())
    castBar:SetTimerDuration(duration, IMMEDIATE, channel and REMAINING or ELAPSED)
end

-- Shows the target's current cast (or channel); false if it has none. The info may be secret:
-- never tested, only counted and passed on to widgets.
local function StartTargetCast(channel)
    local GetInfo = channel and UnitChannelInfo or UnitCastingInfo
    if select("#", GetInfo("target")) == 0 then
        return false
    end
    local _, displayName, texture = GetInfo("target")
    local notInterruptible = select(channel and 7 or 8, GetInfo("target"))
    local castBarID = select(channel and 12 or 10, GetInfo("target"))
    local GetDuration = channel and UnitChannelDuration or UnitCastingDuration
    local ok, duration = false, nil
    if GetDuration then
        ok, duration = pcall(GetDuration, "target")
    end
    if not (ok and duration) then
        return false
    end
    CancelCastHide()
    targetCast = { castBarID = castBarID, channel = channel, duration = duration, state = "casting" }
    castFinish:Hide()
    castBar:GetStatusBarTexture():SetAlpha(1)
    castName:SetText(displayName)
    castTime:SetText("")
    castIcon:SetTexture(texture)
    ColorTargetCast(notInterruptible, channel)
    SetCastTimer(duration, channel)
    castFrame:Show()
    return true
end

-- On a new target: show what it is already casting.
local function RefreshTargetCast()
    HideTargetCast()
    if UnitExists("target") and not StartTargetCast(false) then
        StartTargetCast(true)
    end
end

-- Pushback, or a channel's end moving: a new duration object.
local function UpdateTargetCast(castBarID)
    if not (targetCast and targetCast.state == "casting" and targetCast.castBarID == castBarID) then
        return
    end
    local GetDuration = targetCast.channel and UnitChannelDuration or UnitCastingDuration
    local ok, duration = pcall(GetDuration, "target")
    if ok and duration then
        targetCast.duration = duration
        SetCastTimer(duration, targetCast.channel)
    end
end

local function StopTargetCast(castBarID)
    if not (targetCast and targetCast.state == "casting" and targetCast.castBarID == castBarID) then
        return
    end
    targetCast.state = "done"
    targetCast.ended = GetTime()
    castFrame:Hide()
end

-- May come just before or just after the STOP for the same cast.
local function InterruptTargetCast(castBarID, text)
    if not (targetCast and targetCast.castBarID == castBarID) then
        return
    end
    local late = targetCast.state == "done" and GetTime() - targetCast.ended < LATE_INTERRUPT
    if not (targetCast.state == "casting" or late) then
        return
    end
    targetCast.state = "interrupted"
    castBar:GetStatusBarTexture():SetAlpha(0)
    castFinish:Show()
    castName:SetText(text)
    castTime:SetText("")
    castFrame:Show()
    CancelCastHide()
    castHideTimer = C_Timer.NewTimer(INTERRUPT_HOLD, function()
        castHideTimer = nil
        if targetCast and targetCast.state == "interrupted" then
            HideTargetCast()
        end
    end)
end

castFrame:SetScript("OnUpdate", function()
    if targetCast and targetCast.state == "casting" then
        local ok, remaining = pcall(targetCast.duration.GetRemainingDuration, targetCast.duration)
        if ok then
            castTime:SetFormattedText("%.1f", remaining)
        end
    end
end)

local castEvents = CreateFrame("Frame")
for _, event in ipairs({
    "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_STOP", "UNIT_SPELLCAST_FAILED",
    "UNIT_SPELLCAST_INTERRUPTED", "UNIT_SPELLCAST_DELAYED", "UNIT_SPELLCAST_CHANNEL_START",
    "UNIT_SPELLCAST_CHANNEL_UPDATE", "UNIT_SPELLCAST_CHANNEL_STOP",
    "UNIT_SPELLCAST_INTERRUPTIBLE", "UNIT_SPELLCAST_NOT_INTERRUPTIBLE",
}) do
    castEvents:RegisterUnitEvent(event, "target")
end

local function OnCastEvent(event, ...)
    if event == "UNIT_SPELLCAST_INTERRUPTIBLE" or event == "UNIT_SPELLCAST_NOT_INTERRUPTIBLE" then
        if targetCast and targetCast.state == "casting" then
            ColorTargetCast(event == "UNIT_SPELLCAST_NOT_INTERRUPTIBLE", targetCast.channel)
        end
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
        StartTargetCast(false)
    elseif event == "UNIT_SPELLCAST_CHANNEL_START" then
        StartTargetCast(true)
    elseif event == "UNIT_SPELLCAST_DELAYED" or event == "UNIT_SPELLCAST_CHANNEL_UPDATE" then
        UpdateTargetCast(castBarID)
    elseif event == "UNIT_SPELLCAST_STOP" or event == "UNIT_SPELLCAST_CHANNEL_STOP" then
        StopTargetCast(castBarID)
    elseif event == "UNIT_SPELLCAST_INTERRUPTED" then
        InterruptTargetCast(castBarID, INTERRUPTED)
    elseif event == "UNIT_SPELLCAST_FAILED" then
        InterruptTargetCast(castBarID, FAILED)
    end
end

castEvents:SetScript("OnEvent", function(_, event, ...)
    Try("target cast", OnCastEvent, event, ...)
end)

-- Layout ------------------------------------------------------------------------------

local layoutPending = false

-- The top edge is level with the swing bar's top (the resource bars' without it).
local function Layout()
    if InCombatLockdown() then
        layoutPending = true
        return
    end
    layoutPending = false
    local topFrame = ns.swingBar or ns.layoutAnchor
    local px = ns.PixelSize(UIParent)
    local function Snap(value)
        return math.floor(value / px + 0.5) * px
    end
    -- Borders are drawn outside each frame, so the gap is measured between the two borders.
    local offset = Snap(config.gap) + 2 * px

    player.button:ClearAllPoints()
    player.button:SetPoint("TOPRIGHT", topFrame, "TOPLEFT", -offset, 0)
    target.button:ClearAllPoints()
    target.button:SetPoint("TOPLEFT", topFrame, "TOPRIGHT", offset, 0)
    focus.button:ClearAllPoints()
    focus.button:SetPoint("TOPRIGHT", player.button, "TOPLEFT", -offset, 0)
    targetTarget.button:ClearAllPoints()
    targetTarget.button:SetPoint("TOPLEFT", target.button, "TOPRIGHT", offset, 0)
    for _, block in ipairs(blocks) do
        block.button:SetSize(Snap(block.width), Snap(block.height))
        if block.healBar then
            block.healBar:SetWidth(Snap(block.width))
            block.absorbBar:SetWidth(Snap(block.width))
        end
        if block.powerBar then
            block.powerBar:SetHeight(Snap(config.powerHeight))
            block.powerDivider:SetHeight(px)
        end
        block.layoutBorder()
    end

    -- One gap between its border and the block's, as between the blocks (offset).
    local stanceSize = Snap(config.stanceSize)
    stanceFrame:SetSize(stanceSize, stanceSize)
    stanceFrame:ClearAllPoints()
    stanceFrame:SetPoint("BOTTOMRIGHT", player.button, "TOPRIGHT", 0, offset)
    ns.OutlinePixel(stanceBorder, stanceFrame)

    -- Stacked above the target block, its bottom border just clear of the top of the elite
    -- icon, which is centred on the block's top edge.
    local castHeight = Snap(castConfig.height)
    castFrame:ClearAllPoints()
    castFrame:SetPoint("BOTTOMLEFT", target.button, "TOPLEFT", 0,
        Snap(CLASSIFICATION_SIZE / 2) + 2 * px)
    castFrame:SetSize(Snap(config.width), castHeight)
    castIcon:SetSize(castHeight, castHeight)
    -- The bar starts one physical pixel right of the icon; that pixel is the divider.
    castBar:SetPoint("TOPLEFT", castIcon, "TOPRIGHT", px, 0)
    castDivider:SetWidth(px)
    layoutCastBorder()
end

-- Target auras ------------------------------------------------------------------------

local auraContainer
local auraBorders = {}

local function DecorateAura(button, size, debuff)
    button:SetSize(size, size)

    local border = button:CreateTexture(nil, "BACKGROUND")
    border:SetColorTexture(0, 0, 0, 1)
    ns.OutlinePixel(border, button)
    auraBorders[#auraBorders + 1] = { border, button }

    local icon = button:CreateTexture(nil, "ARTWORK")
    icon:SetAllPoints()
    icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    button:SetIcon(icon)

    local cooldown = CreateFrame("Cooldown", nil, button, "CooldownFrameTemplate")
    cooldown:SetAllPoints(icon)
    cooldown:SetDrawEdge(false)
    cooldown:SetReverse(true)
    cooldown:SetHideCountdownNumbers(true)
    button:SetDurationCooldown(cooldown)

    local overlay = CreateFrame("Frame", nil, button)
    overlay:SetAllPoints()
    overlay:SetFrameLevel(cooldown:GetFrameLevel() + 2)

    local count = overlay:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall")
    ns.SetFont(count)
    count:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", 1, 0)
    button:SetApplicationCount(count)

    if debuff then
        local dispel = overlay:CreateTexture(nil, "OVERLAY")
        dispel:SetTexture("Interface\\Buttons\\UI-Debuff-Overlays")
        dispel:SetTexCoord(0.296875, 0.5703125, 0, 0.515625)
        dispel:SetPoint("TOPLEFT", button, "TOPLEFT", -1, 1)
        dispel:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", 1, -1)
        button:AddDispelTypeTexture(dispel, {
            style = Enum.CustomAuraButtonDispelTypeTextureStyle.PreserveAsset,
            showWithoutDispelType = true,
        })
    end
end

local function AddGroup(key, filter, maxCount, layout)
    local debuff = filter == "HARMFUL"
    local initError
    auraContainer:AddAuraGroup(key, filter, {
        maxFrameCount = maxCount,
        layout = layout,
        initializeFrame = function(button)
            local ok, err = pcall(DecorateAura, button, auraConfig.size, debuff)
            if not ok then
                initError = err
            end
        end,
    })
    if initError then
        error(("%s: %s"):format(key, tostring(initError)))
    end
end

local function BuildAuras()
    local px = ns.PixelSize(UIParent)
    local spacing = auraConfig.spacing

    auraContainer = CreateFrame("AuraContainer", nil, UIParent, "CustomAuraContainerTemplate")
    ns.SetLayer(auraContainer)
    auraContainer:SetUnit("target")
    auraContainer:SetFlowLayoutMaximumLineSize(config.width)

    AddGroup("debuffs", "HARMFUL", auraConfig.maxDebuffs,
        { elementSpacing = spacing, lineSpacing = spacing })
    -- On a new line, one spacing under the debuffs (groupSpacing would add a gap before it).
    AddGroup("buffs", "HELPFUL", auraConfig.maxBuffs,
        { elementSpacing = spacing, lineSpacing = spacing, groupSpacing = 0,
          forceNewLine = true, groupLineSpacing = spacing })

    local offset = math.floor(auraConfig.offsetY / px + 0.5) * px + px
    auraContainer:SetPoint("TOPLEFT", target.button, "BOTTOMLEFT", 0, -offset)
    auraContainer:SetEnabled(true)
    auraContainer:UpdateAllAuras()
end

-- Blizzard's frames -------------------------------------------------------------------

-- As oUF and ElvUI do: no events, and parented to a hidden frame so nothing can show it.
local hiddenParent = CreateFrame("Frame")
hiddenParent:Hide()

local function HideBlizzard(frame)
    if not frame then
        return
    end
    frame:UnregisterAllEvents()
    frame:Hide()
    frame:SetParent(hiddenParent)
end

-- Events ------------------------------------------------------------------------------

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("PLAYER_TARGET_CHANGED")
events:RegisterEvent("PLAYER_REGEN_ENABLED")
events:RegisterEvent("PLAYER_FOCUS_CHANGED")
events:RegisterEvent("RAID_TARGET_UPDATE")
events:RegisterUnitEvent("UNIT_TARGET", "target")
events:RegisterEvent("UI_SCALE_CHANGED")
events:RegisterEvent("DISPLAY_SIZE_CHANGED")
-- RegisterUnitEvent takes at most two units, so the focus has its own frame.
events:RegisterUnitEvent("UNIT_HEALTH", "player", "target")
events:RegisterUnitEvent("UNIT_MAXHEALTH", "player", "target")
events:RegisterUnitEvent("UNIT_HEAL_PREDICTION", "player", "target")
events:RegisterUnitEvent("UNIT_ABSORB_AMOUNT_CHANGED", "player", "target")
events:RegisterUnitEvent("UNIT_NAME_UPDATE", "player", "target")
events:RegisterUnitEvent("UNIT_FACTION", "player", "target")
events:RegisterUnitEvent("UNIT_LEVEL", "player", "target")
events:RegisterUnitEvent("UNIT_CLASSIFICATION_CHANGED", "target")
events:RegisterUnitEvent("UNIT_POWER_FREQUENT", "target")
events:RegisterUnitEvent("UNIT_MAXPOWER", "target")
events:RegisterUnitEvent("UNIT_DISPLAYPOWER", "target")
local focusEvents = CreateFrame("Frame")
for _, event in ipairs({ "UNIT_HEALTH", "UNIT_MAXHEALTH", "UNIT_NAME_UPDATE", "UNIT_FACTION",
    "UNIT_LEVEL" }) do
    focusEvents:RegisterUnitEvent(event, "focus")
end

local byUnit = { player = player, target = target, focus = focus }

local function OnEvent(_, event, unit)
    if event == "PLAYER_LOGIN" then
        HideBlizzard(PlayerFrame)
        HideBlizzard(TargetFrame)
        HideBlizzard(FocusFrame)
        Try("target auras", BuildAuras)
        Layout()
    elseif event == "PLAYER_ENTERING_WORLD" then
        Layout()
        for _, block in ipairs(blocks) do
            RefreshBlock(block)
        end
    elseif event == "PLAYER_TARGET_CHANGED" then
        RefreshBlock(target)
        RefreshBlock(targetTarget)
        Try("target cast", RefreshTargetCast)
        if auraContainer then
            auraContainer:UpdateAllAuras()
        end
    elseif event == "PLAYER_FOCUS_CHANGED" then
        RefreshBlock(focus)
    elseif event == "RAID_TARGET_UPDATE" then
        for _, block in ipairs(blocks) do
            if UnitExists(block.unit) then
                Try(block.unit .. " raid icon", UpdateRaidIcon, block)
            end
        end
    elseif event == "UNIT_TARGET" then
        RefreshBlock(targetTarget)
    elseif event == "PLAYER_REGEN_ENABLED" then
        if layoutPending then
            Layout()
        end
    elseif event == "UI_SCALE_CHANGED" or event == "DISPLAY_SIZE_CHANGED" then
        for _, entry in ipairs(auraBorders) do
            pcall(ns.OutlinePixel, entry[1], entry[2])
        end
        Layout()
    elseif event == "UNIT_POWER_FREQUENT" or event == "UNIT_MAXPOWER" then -- target only
        Try("target power", UpdatePower, target)
    elseif event == "UNIT_DISPLAYPOWER" then -- target only
        Try("target power colour", UpdatePowerColor, target)
        Try("target power", UpdatePower, target)
    elseif event == "UNIT_HEAL_PREDICTION" or event == "UNIT_ABSORB_AMOUNT_CHANGED" then
        local block = byUnit[unit]
        if block then
            Try(unit .. " heals", UpdateHeals, block)
        end
    elseif event == "UNIT_HEALTH" or event == "UNIT_MAXHEALTH" then
        local block = byUnit[unit]
        if block then
            Try(unit .. " health", UpdateHealth, block)
        end
    elseif event == "UNIT_NAME_UPDATE" or event == "UNIT_FACTION" or event == "UNIT_LEVEL"
        or event == "UNIT_CLASSIFICATION_CHANGED" then
        local block = byUnit[unit]
        if block then
            RefreshBlock(block)
        end
    end
end
events:SetScript("OnEvent", OnEvent)
focusEvents:SetScript("OnEvent", OnEvent)

-- The target of target has no unit events: poll it while it exists.
local poll = CreateFrame("Frame")
local sincePoll = 0
poll:SetScript("OnUpdate", function(_, elapsed)
    sincePoll = sincePoll + elapsed
    if sincePoll >= TOT_UPDATE_INTERVAL then
        sincePoll = 0
        if UnitExists("targettarget") then
            RefreshBlock(targetTarget)
        end
    end
end)

-- Slash -------------------------------------------------------------------------------

function UnitFrames:OnSlashCommand(args)
    if args and args:lower() == "debug" then
        local function Describe(v)
            return IsSecret(v) and "<secret>" or tostring(v)
        end
        ns:Print(("unitframes: %s x %s, layout pending %s"):format(
            Describe(player.button:GetWidth()), Describe(player.button:GetHeight()),
            tostring(layoutPending)))
        if UnitExists("target") then
            local _, classFile = UnitClass("target")
            ns:Print(("unitframes: target is player %s, class %s, classification %s, level %s"):format(
                Describe(UnitIsPlayer("target")), Describe(classFile),
                Describe(UnitClassification("target")), Describe(UnitEffectiveLevel("target"))))
            ns:Print(("unitframes: target reaction %s, tap denied %s, raid marker %s"):format(
                Describe(UnitReaction("target", "player")), Describe(UnitIsTapDenied("target")),
                Describe(GetRaidTargetIndex("target"))))
        end
        if UnitExists("targettarget") then
            local _, classFile = UnitClass("targettarget")
            ns:Print(("unitframes: target of target is player %s, class %s, reaction %s, is you %s")
                :format(Describe(UnitIsPlayer("targettarget")), Describe(classFile),
                    Describe(UnitReaction("targettarget", "player")),
                    Describe(UnitIsUnit("targettarget", "player"))))
        end
        ns:Print(("unitframes: target cast %s"):format(targetCast
            and (targetCast.state .. (targetCast.channel and " (channel)" or "")
                .. " castBar " .. tostring(targetCast.castBarID)) or "none"))
        ns:Print(("unitframes: target auras %s"):format(auraContainer and "on" or "off"))
    else
        ns:Print("usage: /tui unitframes debug")
    end
end
