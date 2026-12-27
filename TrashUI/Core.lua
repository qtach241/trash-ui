local addonName, ns = ...

-- Shared namespace for all TrashUI modules.
ns.name = addonName
ns.modules = {}

function ns:Print(...)
    print("|cff00ccffTrashUI|r:", ...)
end

function ns:RegisterModule(name, module)
    self.modules[name] = module
    return module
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
    ns:Print("  /tui melee preview  - toggle indicator preview without a target")
    ns:Print("  /tui melee debug    - print range check results for current target")
    ns:Print("  /tui crescents preview - toggle both crescents with sample values")
    ns:Print("  /tui threat debug   - print raw threat values for current target")
    ns:Print("  /tui resources debug - print current / max of each resource bar")
    ns:Print("  /tui swing debug    - print the last swing timer events")
    ns:Print("  /tui alerts test    - run one cooldown alert cycle")
    ns:Print("  /tui alerts debug   - print the cooldown alerts' state")
    ns:Print("  /tui castsounds test  - say every cast sound once")
    ns:Print("  /tui castsounds debug - print what each cast sound resolved to")
    ns:Print("  /tui auras scan     - print spell IDs of current auras (out of combat)")
    ns:Print("  /tui cooldowns debug - print what each cooldown row entry resolved to")
    ns:Print("  /tui castbar preview - toggle a looping sample cast on the cast bar")
    ns:Print("  /tui castbar debug  - print the cast bar state and last latency")
    ns:Print("  /tui casts preview  - toggle sample entries in the cast history")
    ns:Print("  /tui casts debug    - print the last cast events")
end
