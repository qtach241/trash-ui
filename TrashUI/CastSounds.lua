local _, ns = ...

-- Cast sounds (configured in Config/CastSounds.lua): when one of the listed spells is cast
-- successfully, a voice says its name (Media/Voice/Cast/<name>.ogg, else text-to-speech), so
-- in a busy fight you know it went out. It plays right away, overlapping whatever else is
-- playing.
--
-- UNIT_SPELLCAST_SUCCEEDED fires only for a cast that went off, not one that failed or was
-- interrupted. Its spell ID is a plain number for the player's own casts (the cast history
-- compares it too); a secret one is ignored, since it can't be compared. A cast matches an
-- entry by the spell ID the entry resolved to, or by name, which also covers another rank or
-- an ID the client changed. "On next swing" attacks (Heroic Strike, Cleave) may only report
-- success when the swing lands.
--
-- APIs (forever API documentation):
--   UNIT_SPELLCAST_SUCCEEDED (unit, castGUID, spellID)
--   C_Spell.GetSpellInfo(name)  spellID, to resolve names; C_SpellBook.IsSpellKnown
--   C_Spell.GetSpellName(spellID)  a cast's name, to match by name
--   ns.Voice (Voice.lua)  the clips and their spoken fallback

local CastSounds = ns:RegisterModule("castsounds", {})

local config = ns.CastSoundConfig or {}
local _, playerClass = UnitClass("player")
local entries = config.classes and config.classes[playerClass] or {}

if #entries == 0 then
    function CastSounds:OnSlashCommand()
        ns:Print("castsounds: none configured for " .. tostring(playerClass))
    end
    return
end

local Voice = ns.Voice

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

local function IsSecret(v)
    return issecretvalue ~= nil and issecretvalue(v)
end

local function EntryName(entry)
    if type(entry) ~= "table" then
        return tostring(entry)
    end
    return entry.name or tostring((entry.spellIds or {})[1])
end

local function IsKnown(spellID)
    local book = C_SpellBook
    if not book then
        return true
    end
    return Call(book.IsSpellKnown, spellID) == true
        or Call(book.IsSpellKnownOrInSpellBook, spellID) == true
end

-- The known spell ID for an entry, or nil: the first known of spellIds, else its name's.
local function ResolveSpell(entry)
    if type(entry) == "table" and entry.spellIds then
        for _, id in ipairs(entry.spellIds) do
            if IsKnown(id) then
                return id
            end
        end
        if not entry.name then
            return nil
        end
    end
    local info = Call(C_Spell and C_Spell.GetSpellInfo, EntryName(entry))
    local id = info and info.spellID
    if id and IsKnown(id) then
        return id
    end
end

local sounds = {}                         -- in config order
local byID, byName = {}, {}               -- resolved spell ID / lower-case name -> sound
for i, entry in ipairs(entries) do
    local name = EntryName(entry)
    local path = Voice.Clip("Cast", name)
    sounds[i] = { entry = entry, name = name, path = path }
    byName[name:lower()] = sounds[i]
end

local lastSaid = "none yet"               -- for /tui castsounds debug

local function Resolve()
    wipe(byID)
    for _, sound in ipairs(sounds) do
        sound.spellID = ResolveSpell(sound.entry)
        if sound.spellID then
            byID[sound.spellID] = sound
        end
    end
end

-- The sound for a successful cast's spell ID, or nil.
local function Match(spellID)
    if IsSecret(spellID) or type(spellID) ~= "number" then
        return nil
    end
    if byID[spellID] then
        return byID[spellID]
    end
    local name = Call(C_Spell and C_Spell.GetSpellName, spellID)
    if type(name) == "string" and not IsSecret(name) then
        return byName[name:lower()]
    end
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("SPELLS_CHANGED")
events:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")

events:SetScript("OnEvent", function(_, event, ...)
    if event == "UNIT_SPELLCAST_SUCCEEDED" then
        local _, _, spellID = ...
        local sound = Match(spellID)
        if sound then
            lastSaid = Voice.Say(sound.path, sound.name)
        end
    else
        Resolve()
    end
end)

-- Slash -------------------------------------------------------------------------------

function CastSounds:OnSlashCommand(args)
    args = args and args:lower() or ""
    if args == "test" then
        -- One after another, so each can be heard.
        for i, sound in ipairs(sounds) do
            C_Timer.After((i - 1) * 1.2, function()
                lastSaid = Voice.Say(sound.path, sound.name)
            end)
        end
    elseif args == "debug" then
        ns:Print(("castsounds: last said %s, fallback voice %s"):format(lastSaid,
            tostring(Voice.TtsVoice())))
        for _, sound in ipairs(sounds) do
            ns:Print(("  %s: spell %s, clip %s"):format(sound.name, tostring(sound.spellID),
                sound.path or "none (spoken)"))
        end
    else
        ns:Print("usage: /tui castsounds test | debug")
    end
end
