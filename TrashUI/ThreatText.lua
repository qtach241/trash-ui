local _, ns = ...

-- Threat percentage text, shown centered above the melee indicator.
-- Parented to the indicator frame, so it shares its visibility (hidden out of combat).
--
-- Source: UnitDetailedThreatSituation("player", "target") -> rawPercentage (4th return):
-- threat relative to the mob's primary target; can exceed 100 (up to 255) and stops updating
-- once the player becomes the primary target.
--
-- The live API docs flag this function SecretWhenUnitThreatValuesRestricted. If the value comes
-- back secret it can't be compared or computed with, so it is handed straight to
-- FontString:SetFormattedText (which accepts secrets on clients that have them) without
-- colouring or the tanking override.

local Threat = ns:RegisterModule("threat", {})

local UPDATE_INTERVAL = 0.1

-- Default UI threat colours by status (0 = below 100%, 1 = yellow, 2 = orange, 3 = red).
local STATUS_COLORS = {
    [0] = { 1.00, 1.00, 1.00 },
    [1] = { 1.00, 1.00, 0.47 },
    [2] = { 1.00, 0.60, 0.00 },
    [3] = { 1.00, 0.00, 0.00 },
}

local indicator = ns.meleeIndicator

local text = indicator:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
text:SetPoint("BOTTOM", indicator, "TOP", 0, 4)
text:SetJustifyH("CENTER")

local function IsSecret(v)
    return issecretvalue ~= nil and issecretvalue(v)
end

-- Returns isTanking, status, rawPercentage, or nil if the player isn't on the target's threat table.
local function GetThreat()
    if not UnitExists("target") or not UnitCanAttack("player", "target") then
        return nil
    end
    local isTanking, status, _, rawPercentage = UnitDetailedThreatSituation("player", "target")
    return isTanking, status, rawPercentage
end

local function UpdateText()
    local isTanking, status, raw = GetThreat()

    if raw == nil then
        text:SetText("")
        return
    end

    if IsSecret(raw) or IsSecret(status) or IsSecret(isTanking) then
        text:SetTextColor(1, 1, 1)
        local ok = pcall(text.SetFormattedText, text, "%.0f%%", raw)
        if not ok then
            text:SetText("?%")
        end
        return
    end

    -- rawPercentage stops updating once we hold aggro, so show 100% while tanking.
    local percent = isTanking and 100 or raw
    local c = STATUS_COLORS[status] or STATUS_COLORS[0]
    text:SetTextColor(c[1], c[2], c[3])
    text:SetFormattedText("%.0f%%", percent)
end

local elapsedSinceUpdate = 0
indicator:HookScript("OnUpdate", function(_, elapsed)
    elapsedSinceUpdate = elapsedSinceUpdate + elapsed
    if elapsedSinceUpdate < UPDATE_INTERVAL then
        return
    end
    elapsedSinceUpdate = 0
    UpdateText()
end)

indicator:HookScript("OnShow", UpdateText)

-- Slash -----------------------------------------------------------------------

local function PrintDebug()
    if not UnitExists("target") then
        ns:Print("no target")
        return
    end
    local isTanking, status, scaled, raw, rawThreat = UnitDetailedThreatSituation("player", "target")
    local function describe(v)
        if IsSecret(v) then
            return "<secret>"
        end
        return tostring(v)
    end
    ns:Print(("threat: isTanking %s, status %s, scaled %s, raw %s, rawThreat %s"):format(
        describe(isTanking), describe(status), describe(scaled), describe(raw), describe(rawThreat)))
end

function Threat:OnSlashCommand(args)
    if args and args:lower() == "debug" then
        PrintDebug()
    else
        ns:Print("usage: /trashui threat debug")
    end
end
