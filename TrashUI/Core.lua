local addonName, ns = ...

-- Shared namespace for all TrashUI modules.
ns.name = addonName
ns.modules = {}
local helpLines = {}                      -- /tui help, in registration (TOC) order

function ns:Print(...)
    print("|cff00ccffTrashUI|r:", ...)
end

-- Registers a module for /tui <name> [args] (its OnSlashCommand). help lists its commands for
-- the /tui help: { { "debug", "print the module's state" }, ... }. A module that isn't loaded
-- for the player's class registers nothing, so its commands stay out of the help.
function ns:RegisterModule(name, module, help)
    self.modules[name] = module
    for _, line in ipairs(help or {}) do
        helpLines[#helpLines + 1] = ("  /tui %s %s - %s"):format(name, line[1], line[2])
    end
    return module
end

-- Helpers -----------------------------------------------------------------------------

local function Returns(ok, ...)
    if ok then
        return ...
    end
end

-- Calls func, returning all its results, or nothing if it is missing or errors.
function ns.Call(func, ...)
    if not func then
        return nil
    end
    return Returns(pcall(func, ...))
end

-- True for a secret value (one addons may pass to widgets but not compare or do arithmetic on).
function ns.IsSecret(v)
    return issecretvalue ~= nil and issecretvalue(v)
end

-- Class configuration -------------------------------------------------------------------

-- Each Config\Classes\<Class>.lua file adds its class's block, keyed by class token
-- (ns.Classes.WARRIOR = { ... }); the modules read the player's.
local _, playerClass = UnitClass("player")
ns.playerClass = playerClass
ns.Classes = {}

-- The player's class block, or one of its sections (e.g. "auras"); nil when not configured.
function ns.ClassConfig(section)
    local class = ns.Classes[playerClass]
    if section == nil then
        return class
    end
    return class and class[section]
end

-- Spells --------------------------------------------------------------------------------

-- A spell entry in the class config is a spell name (enUS, so any rank), or a table with a
-- name and / or spellIds (the first known of them is used).

-- The entry's name, for messages and clip names.
function ns.SpellEntryName(entry)
    if type(entry) ~= "table" then
        return tostring(entry)
    end
    return entry.name or tostring((entry.spellIds or {})[1])
end

function ns.IsSpellKnown(spellID)
    local book = C_SpellBook
    if not book then
        return true
    end
    return ns.Call(book.IsSpellKnown, spellID) == true
        or ns.Call(book.IsSpellKnownOrInSpellBook, spellID) == true
end

-- The known spell ID for an entry, or nil: the first known of spellIds, else its name's.
function ns.ResolveSpell(entry)
    if type(entry) == "table" and entry.spellIds then
        for _, id in ipairs(entry.spellIds) do
            if ns.IsSpellKnown(id) then
                return id
            end
        end
        if not entry.name then
            return nil
        end
    end
    local info = ns.Call(C_Spell and C_Spell.GetSpellInfo, ns.SpellEntryName(entry))
    local id = info and info.spellID
    if id and ns.IsSpellKnown(id) then
        return id
    end
end

-- The layer every top-level TrashUI frame draws in, to match Blizzard's cooldown manager:
-- its viewers inherit MEDIUM strata from UIParent and give their icons frame level 512
-- (Blizzard_CooldownViewer/CooldownViewer.xml, forever branch), which keeps them in front of
-- the scrolling combat text (CombatText, also a MEDIUM child of UIParent, at a default frame
-- level; Blizzard_CombatText/Shared/CombatText.xml). Set it right after creating a frame,
-- before its children: child frames sit above their parent's level and follow it.
ns.FRAME_STRATA = "MEDIUM"
ns.FRAME_LEVEL = 500

function ns.SetLayer(frame)
    frame:SetFrameStrata(ns.FRAME_STRATA)
    frame:SetFrameLevel(ns.FRAME_LEVEL)
end

-- The font for all TrashUI text: Barlow Semi Condensed SemiBold (SIL OFL 1.1, Media\Fonts). Its
-- round digits are drawn as rounded rectangles, so at small sizes 0, 5 and 8 keep the height of
-- 2, 4 and 7.
ns.FONT = "Interface\\AddOns\\TrashUI\\Media\\Fonts\\BarlowSemiCondensed-SemiBold.ttf"

-- Puts a font string in ns.FONT at `size` with `flags`, each kept from its template when nil
-- (so an outlined template stays outlined). Keeps the template's own font if the file can't be
-- loaded: a font file added since the game started isn't found until a restart.
function ns.SetFont(fontString, size, flags)
    local path, currentSize, currentFlags = fontString:GetFont()
    size = size or currentSize
    flags = flags or currentFlags
    if not fontString:SetFont(ns.FONT, size, flags) then
        fontString:SetFont(path or "Fonts\\FRIZQT__.TTF", size, flags)
    end
end

-- Size of one physical screen pixel in a frame's coordinate units
-- (see PixelUtil.GetPixelToUIUnitFactor).
function ns.PixelSize(frame)
    local _, physicalHeight = GetPhysicalScreenSize()
    return 768 / physicalHeight / frame:GetEffectiveScale()
end

-- Lays `texture` out one physical pixel larger than `frame` on every side: a solid texture
-- behind the frame's contents then shows as a 1 px border just outside it. Call it again when
-- the UI scale or display size changes.
function ns.OutlinePixel(texture, frame)
    local px = ns.PixelSize(frame)
    texture:ClearAllPoints()
    texture:SetPoint("TOPLEFT", frame, "TOPLEFT", -px, px)
    texture:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", px, -px)
end

-- Adds a 1 physical pixel border just outside `frame` (the frame's own area is unchanged),
-- drawn with textures on `holder`, a child frame that draws above the frame's contents.
-- Returns a function that lays the border out: call it on login and whenever the UI scale
-- or display size changes.
function ns.AddPixelBorder(frame, holder, r, g, b, a)
    local edges = {}
    for i = 1, 4 do
        local edge = holder:CreateTexture(nil, "BORDER")
        edge:SetColorTexture(r, g, b, a)
        edges[i] = edge
    end
    local top, bottom, left, right = edges[1], edges[2], edges[3], edges[4]
    return function()
        local px = ns.PixelSize(frame)
        for _, edge in ipairs(edges) do
            edge:ClearAllPoints()
        end
        top:SetPoint("BOTTOMLEFT", frame, "TOPLEFT", -px, 0)
        top:SetPoint("BOTTOMRIGHT", frame, "TOPRIGHT", px, 0)
        top:SetHeight(px)
        bottom:SetPoint("TOPLEFT", frame, "BOTTOMLEFT", -px, 0)
        bottom:SetPoint("TOPRIGHT", frame, "BOTTOMRIGHT", px, 0)
        bottom:SetHeight(px)
        left:SetPoint("TOPRIGHT", frame, "TOPLEFT", 0, 0)
        left:SetPoint("BOTTOMRIGHT", frame, "BOTTOMLEFT", 0, 0)
        left:SetWidth(px)
        right:SetPoint("TOPLEFT", frame, "TOPRIGHT", 0, 0)
        right:SetPoint("BOTTOMLEFT", frame, "BOTTOMRIGHT", 0, 0)
        right:SetWidth(px)
    end
end

-- The bar style the resource and swing bars share: a flat StatusBar on a semi-transparent black
-- background, with a 1 physical pixel black border just outside it. Returns the bar, an overlay
-- child that draws above the fill (for ticks and text), and the border's layout function (call
-- it on login and whenever the UI scale or display size changes). The caller positions it.
local BAR_TEXTURE = "Interface\\Buttons\\WHITE8X8"
local BAR_BACKGROUND = { 0.0, 0.0, 0.0, 0.5 }
local BAR_BORDER = { 0.0, 0.0, 0.0, 1.0 }

function ns.CreateBar(name, parent, height, color)
    local bar = CreateFrame("StatusBar", name, parent or UIParent)
    bar:SetHeight(height)
    ns.SetLayer(bar)
    bar:SetStatusBarTexture(BAR_TEXTURE)
    bar:SetStatusBarColor(color[1], color[2], color[3])
    bar:SetOrientation("HORIZONTAL")
    bar:SetMinMaxValues(0, 1)
    bar:SetValue(0)

    local background = bar:CreateTexture(nil, "BACKGROUND")
    background:SetAllPoints()
    background:SetColorTexture(BAR_BACKGROUND[1], BAR_BACKGROUND[2], BAR_BACKGROUND[3], BAR_BACKGROUND[4])

    local overlay = CreateFrame("Frame", nil, bar)
    overlay:SetAllPoints()
    overlay:SetFrameLevel(bar:GetFrameLevel() + 1)

    local layoutBorder = ns.AddPixelBorder(bar, overlay,
        BAR_BORDER[1], BAR_BORDER[2], BAR_BORDER[3], BAR_BORDER[4])
    return bar, overlay, layoutBorder
end

-- Slash commands: /tui <module> [args]
SLASH_TRASHUI1 = "/tui"
SlashCmdList.TRASHUI = function(msg)
    local cmd, rest = strsplit(" ", strtrim(msg or ""), 2)
    cmd = cmd and cmd:lower() or ""

    local module = ns.modules[cmd]
    if module and module.OnSlashCommand then
        module:OnSlashCommand(rest)
        return
    end

    ns:Print("commands:")
    for _, line in ipairs(helpLines) do
        ns:Print(line)
    end
end
