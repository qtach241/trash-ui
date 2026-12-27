local _, ns = ...

-- Cooldown rows: a replacement for Blizzard's cooldown manager (its Essential and Utility
-- viewers), configured per class in Config/Cooldowns.lua. Two rows, core and extended, hang
-- flush below the resource bars (ns.layoutAnchor): each icon's 1 px border shares one line
-- with its neighbours, with the bottom resource bar and with the other row.
--
-- Each icon follows the cooldown manager (CooldownViewerCooldownItemMixin in
-- Blizzard_CooldownViewer/CooldownViewer.lua, forever branch):
--   sweep        C_Spell.GetSpellCooldownDuration(spell) into Cooldown:SetCooldownFromDuration-
--                Object, GCD included, swipe colour ITEM_COOLDOWN_COLOR; countdown numbers only
--                for cooldowns longer than the GCD (SetMinimumCountdownDuration)
--   desaturated  while on its actual cooldown: isActive and not isOnGCD (both NeverSecret)
--   ready flash  CooldownFlash, the action bar GCD flipbook, when that actual cooldown ends
--   colour       IsSpellUsable / range as RefreshIconColor: out of range ITEM_NOT_IN_RANGE_COLOR,
--                usable white, lacking power ITEM_NOT_ENOUGH_MANA_COLOR, else ITEM_NOT_USABLE_COLOR
--   range        C_Spell.EnableSpellRangeCheck + SPELL_RANGE_CHECK_UPDATE, as OnCooldownIDSet
--   proc glow    SPELL_ACTIVATION_OVERLAY_GLOW_SHOW / _HIDE and IsSpellOverlayed, drawn as the
--                action button proc loop (as the aura rows and the cooldown alerts)
--   charges      C_Spell.GetSpellCharges: the count, when maxCharges (NeverSecret) is over 1
--   items        equipped (trinkets) or carried in the bags (potions, and swapped-out trinkets,
--                so you can see when to swap them back in); shown only while you have one
--                (PLAYER_EQUIPMENT_CHANGED, BAG_UPDATE_DELAYED). Cooldown from
--                GetInventoryItemCooldown("player", slot) when equipped, else
--                C_Item.GetItemCooldown(itemID), as CheckCacheCooldownValuesFromEquippedItem;
--                cooldowns no longer than the GCD aren't counted as the actual cooldown.
--                Carried non-equipment (potions) shows its count.
--
-- ns.cooldownRowsDepth: how far below the resource bars' bottom edge the rows' lowest border line
-- ends (0 with no rows shown). The cast bar hangs below it (ns.LayoutCastBar, called after
-- every layout here).
--
-- Not copied: the cooldown manager can show a spell's own buff timer while the buff is up;
-- the buff rows already show those buffs.
--
-- Values that may be secret in combat (cooldown timings, the charge count) only ever go to
-- widgets. isActive, isOnGCD, maxCharges are never secret; IsSpellUsable, IsSpellInRange and
-- IsSpellOverlayed are not marked secret in the forever API documentation.

local config = ns.CooldownConfig
local _, playerClass = UnitClass("player")
local classConfig = config and config.classes and config.classes[playerClass]
if not classConfig then
    return
end

local layout = config.layout or {}
local ROWS = {
    -- key, icon size, countdown font (the cooldown manager's Essential / Utility fonts)
    { key = "core",     size = layout.coreSize or 40,     font = "GameFontHighlightHugeOutline" },
    { key = "extended", size = layout.extendedSize or 34, font = "GameFontHighlightOutline" },
}
local FALLBACK_TOP = -212                  -- the resource bars' bottom edge, without the layout anchor
local BORDER_COLOR = { 0, 0, 0, 1 }
local SWIPE_COLOR = { 0, 0, 0, 0.7 }       -- ITEM_COOLDOWN_COLOR
local USABLE_COLOR = { 1, 1, 1 }           -- ITEM_USABLE_COLOR
local NO_POWER_COLOR = { 0.5, 0.5, 1 }     -- ITEM_NOT_ENOUGH_MANA_COLOR
local NOT_USABLE_COLOR = { 0.4, 0.4, 0.4 } -- ITEM_NOT_USABLE_COLOR
local OUT_OF_RANGE_COLOR = { 0.64, 0.15, 0.15 } -- ITEM_NOT_IN_RANGE_COLOR
local MIN_COUNTDOWN_MS = 2000              -- no numbers on GCD sweeps
local GLOW_ATLAS = "UI-HUD-ActionBar-Proc-Loop-Flipbook"
local GLOW_SCALE = 1.4
local FLASH_ATLAS = "UI-HUD-ActionBar-GCD-Flipbook"
local FLASH_TIME = 0.75
local COUNT_FONT_SIZE = 12
local GCD_MAX = 1.5                        -- s; item cooldowns this short are the GCD
local FIRST_SLOT, LAST_SLOT = 1, 19        -- equipment slots searched for item entries

local GetCooldown = C_Spell and C_Spell.GetSpellCooldown
local GetCooldownDuration = C_Spell and C_Spell.GetSpellCooldownDuration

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

-- Buttons ---------------------------------------------------------------------------------

local rows = {}                            -- { def, frame, buttons }
local buttonsBySpell = {}                  -- resolved spell ID -> list of buttons

local function AddLoopFlipbook(holder, atlas, rowsCount, columns, frames, duration, looping)
    local texture = holder:CreateTexture(nil, "ARTWORK")
    texture:SetAtlas(atlas)
    texture:SetAllPoints()
    texture:SetAlpha(0)                    -- a still flipbook shows the whole sprite sheet
    local group = texture:CreateAnimationGroup()
    if looping then
        group:SetLooping("REPEAT")
    end
    local show = group:CreateAnimation("Alpha")
    show:SetFromAlpha(1)
    show:SetToAlpha(1)
    show:SetDuration(looping and 0.001 or duration)
    show:SetOrder(1)
    local flip = group:CreateAnimation("FlipBook")
    flip:SetFlipBookRows(rowsCount)
    flip:SetFlipBookColumns(columns)
    flip:SetFlipBookFrames(frames)
    flip:SetFlipBookFrameWidth(0)
    flip:SetFlipBookFrameHeight(0)
    flip:SetDuration(duration)
    flip:SetOrder(looping and 2 or 1)
    return group
end

local function CreateButton(row, entry)
    local button = CreateFrame("Frame", nil, row.frame)
    button.entry = entry

    -- 1 physical pixel border just outside the icon (laid out in Layout).
    button.border = button:CreateTexture(nil, "BACKGROUND")
    button.border:SetColorTexture(BORDER_COLOR[1], BORDER_COLOR[2], BORDER_COLOR[3], BORDER_COLOR[4])

    button.icon = button:CreateTexture(nil, "ARTWORK")
    button.icon:SetAllPoints()
    button.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

    local cooldown = CreateFrame("Cooldown", nil, button, "CooldownFrameTemplate")
    cooldown:SetAllPoints(button.icon)
    cooldown:SetDrawEdge(false)
    cooldown:SetDrawBling(false)           -- the ready flash marks the end instead
    cooldown:SetSwipeColor(SWIPE_COLOR[1], SWIPE_COLOR[2], SWIPE_COLOR[3], SWIPE_COLOR[4])
    cooldown:SetHideCountdownNumbers(false)
    pcall(cooldown.SetCountdownFont, cooldown, row.def.font)
    pcall(cooldown.SetMinimumCountdownDuration, cooldown, MIN_COUNTDOWN_MS)
    button.cooldown = cooldown

    -- Above the sweep: the ready flash, the charge count, the proc glow.
    local flashHolder = CreateFrame("Frame", nil, button)
    flashHolder:SetAllPoints()
    flashHolder:SetFrameLevel(cooldown:GetFrameLevel() + 1)
    button.flash = AddLoopFlipbook(flashHolder, FLASH_ATLAS, 11, 2, 22, FLASH_TIME, false)

    local textHolder = CreateFrame("Frame", nil, button)
    textHolder:SetAllPoints()
    textHolder:SetFrameLevel(cooldown:GetFrameLevel() + 2)
    button.count = textHolder:CreateFontString(nil, "OVERLAY", "GameFontHighlightOutline")
    button.count:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", -2, 2)
    do
        local path, _, flags = button.count:GetFont()
        button.count:SetFont(path or "Fonts\\FRIZQT__.TTF", COUNT_FONT_SIZE, flags)
    end

    button.glow = CreateFrame("Frame", nil, button)
    button.glow:SetPoint("CENTER")
    button.glow:SetFrameLevel(cooldown:GetFrameLevel() + 3)
    button.glow:Hide()
    local glowLoop = AddLoopFlipbook(button.glow, GLOW_ATLAS, 6, 5, 30, 1, true)
    button.glow:SetScript("OnShow", function() glowLoop:Play() end)
    button.glow:SetScript("OnHide", function() glowLoop:Stop() end)

    return button
end

-- Spell resolution ------------------------------------------------------------------------

local function IsKnown(spellID)
    local book = C_SpellBook
    if not book then
        return true
    end
    return Call(book.IsSpellKnown, spellID) == true
        or Call(book.IsSpellKnownOrInSpellBook, spellID) == true
end

local function ItemName(itemID)
    local name = Call(C_Item and C_Item.GetItemNameByID, itemID)
    if not name then
        name = Call(C_Item and C_Item.GetItemInfo, itemID)
    end
    return name
end

local function MatchesItem(entry, itemID)
    for _, id in ipairs(entry.itemIds or {}) do
        if id == itemID then
            return true
        end
    end
    return entry.item ~= nil and ItemName(itemID) == entry.item
end

local function ItemCount(itemID)
    local count = Call(C_Item and C_Item.GetItemCount, itemID)
    return type(count) == "number" and count or 0
end

-- An item entry ({ item = name } and / or itemIds): the equipment slot and item ID if it is
-- equipped, else nil and the item ID if you carry one, else nil.
local function ResolveItem(entry)
    for slot = FIRST_SLOT, LAST_SLOT do
        local itemID = Call(GetInventoryItemID, "player", slot)
        if itemID and MatchesItem(entry, itemID) then
            return slot, itemID
        end
    end
    local candidates = {}
    for _, id in ipairs(entry.itemIds or {}) do
        candidates[#candidates + 1] = id
    end
    if entry.item then
        local id = Call(C_Item and C_Item.GetItemInfoInstant, entry.item)
        if id then
            candidates[#candidates + 1] = id
        end
    end
    for _, id in ipairs(candidates) do
        if ItemCount(id) > 0 then
            return nil, id
        end
    end
end

-- The known spell ID for a spell entry, or nil.
local function ResolveSpell(entry)
    if type(entry) == "table" and entry.spellIds then
        for _, id in ipairs(entry.spellIds) do
            if IsKnown(id) then
                return id
            end
        end
        return nil
    end
    local name = type(entry) == "table" and entry.name or entry
    local info = Call(C_Spell and C_Spell.GetSpellInfo, name)
    local id = info and info.spellID
    if id and IsKnown(id) then
        return id
    end
end

local function IsItemEntry(entry)
    return type(entry) == "table" and (entry.item ~= nil or entry.itemIds ~= nil)
end

-- Sets button.spellID, or button.itemID (and itemSlot when equipped, and equippable); button.
-- shown is true when the entry is shown.
local function ResolveButton(button)
    local entry = button.entry
    button.spellID, button.itemSlot, button.itemID, button.equippable = nil, nil, nil, nil
    if IsItemEntry(entry) then
        button.itemSlot, button.itemID = ResolveItem(entry)
        if button.itemID then
            button.equippable = Call(C_Item and C_Item.IsEquippableItem, button.itemID) == true
        end
    else
        button.spellID = ResolveSpell(entry)
    end
    button.shown = button.spellID ~= nil or button.itemID ~= nil
end

local function EntryName(entry)
    if type(entry) ~= "table" then
        return entry
    end
    return entry.name or entry.item or tostring((entry.spellIds or entry.itemIds or {})[1])
end

-- State -----------------------------------------------------------------------------------

local function SetColor(texture, color)
    texture:SetVertexColor(color[1], color[2], color[3])
end

local function UpdateColor(button)
    local id = button.spellID
    if not id then                         -- an item
        SetColor(button.icon, USABLE_COLOR)
        return
    end
    local usable, noPower = Call(C_Spell.IsSpellUsable, id)
    if button.outOfRange then
        SetColor(button.icon, OUT_OF_RANGE_COLOR)
    elseif usable then
        SetColor(button.icon, USABLE_COLOR)
    elseif noPower then
        SetColor(button.icon, NO_POWER_COLOR)
    else
        SetColor(button.icon, NOT_USABLE_COLOR)
    end
end

-- An item's cooldown (equipped or in the bags): returns whether it is on its actual cooldown.
-- An item's start, duration, enable and isOnGCD (the last only when equipped).
local function ReadItemCooldown(button)
    if button.itemSlot then
        return Call(GetInventoryItemCooldown, "player", button.itemSlot)
    end
    return Call(C_Item and C_Item.GetItemCooldown, button.itemID)
end

local function SetItemCooldown(button)
    local start, duration, enable, isOnGCD = ReadItemCooldown(button)
    if start == nil then
        button.cooldown:Clear()
        return false
    end
    if issecretvalue and (issecretvalue(start) or issecretvalue(duration)) then
        local ok, err = pcall(button.cooldown.SetCooldown, button.cooldown, start, duration)
        button.itemCooldownError = not ok and tostring(err) or nil
        if not ok then
            button.cooldown:Clear()
        end
        return false                       -- can't tell; drawn in colour
    end
    local enabled = enable == 1 or enable == true
    if enabled and start > 0 and duration > 0 then
        local ok, err = pcall(button.cooldown.SetCooldown, button.cooldown, start, duration)
        button.itemCooldownError = not ok and tostring(err) or nil
        return not isOnGCD and duration > GCD_MAX
    end
    button.cooldown:Clear()
    return false
end

local function UpdateCooldown(button)
    local wasOnCooldown = button.onCooldown
    if button.itemID then
        button.onCooldown = SetItemCooldown(button)
        button.icon:SetDesaturated(button.onCooldown)
        if wasOnCooldown and not button.onCooldown then
            button.flash:Stop()
            button.flash:Play()
        end
        return
    end
    local id = button.spellID
    local info = Call(GetCooldown, id)
    if info and info.isActive then        -- NeverSecret
        local duration = Call(GetCooldownDuration, id, false)
        if not (duration and pcall(button.cooldown.SetCooldownFromDurationObject,
            button.cooldown, duration)) then
            button.cooldown:Clear()
        end
        button.onCooldown = not info.isOnGCD -- NeverSecret
    else
        button.cooldown:Clear()
        button.onCooldown = false
    end
    button.icon:SetDesaturated(button.onCooldown)
    if wasOnCooldown and not button.onCooldown then
        button.flash:Stop()
        button.flash:Play()
    end
end

local function UpdateCharges(button)
    if button.itemID and not button.itemSlot and not button.equippable then
        -- a bag item (a potion): how many you carry
        button.count:SetText(ItemCount(button.itemID))
        button.count:Show()
        return
    end
    if not button.spellID then
        button.count:Hide()
        return
    end
    local info = Call(C_Spell.GetSpellCharges, button.spellID)
    if info and info.maxCharges and info.maxCharges > 1 then -- maxCharges NeverSecret
        button.count:SetText(info.currentCharges)          -- may be secret: widget only
        button.count:Show()
    else
        button.count:Hide()
    end
end

local function UpdateGlow(button, shown)
    if not button.spellID then
        button.glow:Hide()
        return
    end
    if shown == nil then
        shown = Call(C_SpellActivationOverlay and C_SpellActivationOverlay.IsSpellOverlayed,
            button.spellID) == true
    end
    button.glow:SetShown(shown)
end

local function SetRangeCheck(button, enable)
    local id = button.spellID
    if enable and not id then
        return
    end
    if enable then
        if Call(C_Spell.SpellHasRange, id) then
            Call(C_Spell.EnableSpellRangeCheck, id, true)
            button.rangeChecked = true
            button.outOfRange = Call(C_Spell.IsSpellInRange, id) == false
        end
    elseif button.rangeChecked then
        Call(C_Spell.EnableSpellRangeCheck, id, false)
        button.rangeChecked = nil
        button.outOfRange = nil
    end
end

local function RefreshButton(button)
    local texture
    if button.itemSlot then
        texture = Call(GetInventoryItemTexture, "player", button.itemSlot)
    elseif button.itemID then
        texture = Call(C_Item and C_Item.GetItemIconByID, button.itemID)
    else
        texture = Call(C_Spell.GetSpellTexture, button.spellID)
    end
    button.icon:SetTexture(texture or 134400)
    UpdateCooldown(button)
    UpdateCharges(button)
    UpdateColor(button)
    UpdateGlow(button)
end

local function ForEachShown(func, ...)
    for _, row in ipairs(rows) do
        for _, button in ipairs(row.buttons) do
            if button.shown then
                func(button, ...)
            end
        end
    end
end

-- Layout ----------------------------------------------------------------------------------

local function Layout()
    local base = ns.layoutAnchor
    local px = ns.PixelSize(base or UIParent)
    local function Snap(value)
        return math.floor(value / px + 0.5) * px
    end
    local baseWidth = base and base:GetWidth() or 0
    local y = -px                          -- the first row's top border shares the bar's line
    for _, row in ipairs(rows) do
        local size = Snap(row.def.size)
        local shown = {}
        for _, button in ipairs(row.buttons) do
            if button.shown then
                shown[#shown + 1] = button
            end
        end
        local width = #shown * size + math.max(#shown - 1, 0) * px
        row.frame:SetSize(math.max(width, px), size)
        for i, button in ipairs(shown) do
            button:SetSize(size, size)
            button:ClearAllPoints()
            button:SetPoint("TOPLEFT", row.frame, "TOPLEFT", (i - 1) * (size + px), 0)
            ns.OutlinePixel(button.border, button)
            button.glow:SetSize(size * GLOW_SCALE, size * GLOW_SCALE)
        end
        row.frame:ClearAllPoints()
        if base then
            row.frame:SetPoint("TOPLEFT", base, "BOTTOMLEFT", Snap((baseWidth - width) / 2), y)
        else
            row.frame:SetPoint("TOPLEFT", UIParent, "CENTER", Snap(-width / 2), FALLBACK_TOP + y)
        end
        row.frame:SetShown(#shown > 0)
        if #shown > 0 then
            y = y - size - px              -- the next row's top border shares this row's bottom
        end
    end
    -- y is now where the next row's top border would start: the last row's bottom border ends
    -- just above it, so -y is the rows' depth below the resource bars (or px with no rows).
    ns.cooldownRowsDepth = y < -px and -y or 0
    if ns.LayoutCastBar then
        ns.LayoutCastBar()
    end
end

-- Builds the buttons once and (re)resolves the spells: on login and when spells change.
local function ResolveAll()
    ForEachShown(SetRangeCheck, false)
    wipe(buttonsBySpell)
    for _, row in ipairs(rows) do
        for _, button in ipairs(row.buttons) do
            ResolveButton(button)
            button:SetShown(button.shown)
            button.onCooldown = false
            if button.spellID then
                local list = buttonsBySpell[button.spellID] or {}
                list[#list + 1] = button
                buttonsBySpell[button.spellID] = list
            end
        end
    end
    ForEachShown(SetRangeCheck, true)
    Layout()
    ForEachShown(RefreshButton)
end

for _, def in ipairs(ROWS) do
    local frame = CreateFrame("Frame", "TrashUICooldowns_" .. def.key, UIParent)
    ns.SetLayer(frame)
    local row = { def = def, frame = frame, buttons = {} }
    for _, entry in ipairs(classConfig[def.key] or {}) do
        local button = CreateButton(row, entry)
        button.cooldown:SetScript("OnCooldownDone", function()
            if button.shown then
                UpdateCooldown(button)
            end
        end)
        row.buttons[#row.buttons + 1] = button
    end
    rows[#rows + 1] = row
end

-- Events ----------------------------------------------------------------------------------

local events = CreateFrame("Frame")
for _, event in ipairs({
    "PLAYER_ENTERING_WORLD", "SPELLS_CHANGED", "UI_SCALE_CHANGED", "DISPLAY_SIZE_CHANGED",
    "SPELL_UPDATE_COOLDOWN", "SPELL_UPDATE_USABLE", "SPELL_UPDATE_USES", "SPELL_UPDATE_CHARGES",
    "SPELL_RANGE_CHECK_UPDATE", "SPELL_ACTIVATION_OVERLAY_GLOW_SHOW",
    "SPELL_ACTIVATION_OVERLAY_GLOW_HIDE", "PLAYER_TARGET_CHANGED",
    "PLAYER_EQUIPMENT_CHANGED", "BAG_UPDATE_COOLDOWN", "BAG_UPDATE_DELAYED",
}) do
    pcall(events.RegisterEvent, events, event)
end

events:SetScript("OnEvent", function(_, event, ...)
    if event == "PLAYER_ENTERING_WORLD" or event == "SPELLS_CHANGED"
        or event == "PLAYER_EQUIPMENT_CHANGED" then
        ResolveAll()
    elseif event == "BAG_UPDATE_DELAYED" then
        -- Bag items come and go: re-resolve only when one appears or runs out.
        local changed = false
        for _, row in ipairs(rows) do
            for _, button in ipairs(row.buttons) do
                if IsItemEntry(button.entry) then
                    local slot, itemID = ResolveItem(button.entry)
                    if slot ~= button.itemSlot or itemID ~= button.itemID then
                        changed = true
                    elseif button.shown then
                        UpdateCharges(button)
                    end
                end
            end
        end
        if changed then
            ResolveAll()
        end
    elseif event == "UI_SCALE_CHANGED" or event == "DISPLAY_SIZE_CHANGED" then
        Layout()
    elseif event == "SPELL_UPDATE_COOLDOWN" or event == "BAG_UPDATE_COOLDOWN" then
        ForEachShown(UpdateCooldown)
    elseif event == "SPELL_UPDATE_USABLE" then
        ForEachShown(UpdateColor)
    elseif event == "SPELL_UPDATE_USES" or event == "SPELL_UPDATE_CHARGES" then
        ForEachShown(UpdateCharges)
    elseif event == "SPELL_RANGE_CHECK_UPDATE" then
        local spell, inRange, checksRange = ...
        for _, button in ipairs(buttonsBySpell[spell] or {}) do
            button.outOfRange = checksRange == true and inRange == false
            UpdateColor(button)
        end
    elseif event == "PLAYER_TARGET_CHANGED" then
        ForEachShown(function(button)
            if button.rangeChecked then
                button.outOfRange = Call(C_Spell.IsSpellInRange, button.spellID) == false
                UpdateColor(button)
            end
        end)
    elseif event == "SPELL_ACTIVATION_OVERLAY_GLOW_SHOW"
        or event == "SPELL_ACTIVATION_OVERLAY_GLOW_HIDE" then
        local spellID = ...
        if issecretvalue and issecretvalue(spellID) then
            ForEachShown(UpdateGlow)       -- can't match a secret ID: ask each spell
            return
        end
        for _, button in ipairs(buttonsBySpell[spellID] or {}) do
            UpdateGlow(button, event == "SPELL_ACTIVATION_OVERLAY_GLOW_SHOW")
        end
        -- The event may name another rank of the spell: re-check every icon's overlay too.
        if not buttonsBySpell[spellID] then
            ForEachShown(UpdateGlow)
        end
    end
end)

-- Slash -----------------------------------------------------------------------------------

local CooldownRows = ns:RegisterModule("cooldowns", {})

function CooldownRows:OnSlashCommand(args)
    args = args and args:lower() or ""
    if args == "debug" then
        for _, row in ipairs(rows) do
            ns:Print(("%s row (icon size %d):"):format(row.def.key, row.def.size))
            for _, button in ipairs(row.buttons) do
                local id = button.spellID
                if button.itemID then
                    ns:Print(("  %s: item %d %s, on cooldown %s"):format(
                        EntryName(button.entry), button.itemID,
                        button.itemSlot and ("in slot " .. button.itemSlot)
                            or ("in bags x" .. ItemCount(button.itemID)),
                        tostring(button.onCooldown)))
                    local start, duration, enable, isOnGCD = ReadItemCooldown(button)
                    if issecretvalue and (issecretvalue(start) or issecretvalue(duration)) then
                        ns:Print("    item cooldown API: secret values")
                    else
                        ns:Print(("    item cooldown API: start %s, duration %s, enable %s, gcd %s, now %.1f"):format(
                            tostring(start), tostring(duration), tostring(enable),
                            tostring(isOnGCD), GetTime()))
                    end
                    if button.itemCooldownError then
                        ns:Print("    SetCooldown error: " .. button.itemCooldownError)
                    end
                elseif id then
                    local usable, noPower = Call(C_Spell.IsSpellUsable, id)
                    ns:Print(("  %s: spell %d, on cooldown %s, usable %s%s, range %s, glow %s"):format(
                        EntryName(button.entry), id, tostring(button.onCooldown), tostring(usable),
                        noPower and " (no rage)" or "",
                        button.rangeChecked and (button.outOfRange and "out" or "in") or "-",
                        tostring(button.glow:IsShown())))
                else
                    ns:Print(("  %s: %s (hidden)"):format(EntryName(button.entry),
                        IsItemEntry(button.entry) and "not equipped or carried" or "not known"))
                end
            end
        end
    else
        ns:Print("usage: /tui cooldowns debug")
    end
end
