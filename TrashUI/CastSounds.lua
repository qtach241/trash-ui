local _, ns = ...

-- Cast sounds: when one of the listed spells is cast successfully (it went off: not failed or
-- interrupted), a voice says its name, so in a busy fight you know it went out. It plays right
-- away, over any other sound playing. Keep it to important casts: a confirmation on every
-- filler gets tiring fast.
--
-- Each class's `castSounds` section (Config\Classes\<Class>.lua) lists its spells. Entries are
-- spell names (enUS), so whichever rank you know is used:
--   "Death Wish"
-- or a table with the name and / or specific IDs:
--   { name = "Death Wish", spellIds = { 12328 } }
--
-- The voice is the clip Media\Voice\Cast\<name>.ogg, the name in lower case with spaces as
-- underscores and other marks left out (e.g. death_wish.ogg), built from
-- Tools\Source\Voice\Cast by Tools/build_voice.py. Without a clip the text-to-speech voice
-- says the name instead.
--
-- Check what each entry resolved to with `/tui castsounds debug`; hear them all with
-- `/tui castsounds test`.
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

local CastSounds = ns:RegisterModule("castsounds", {}, {
    { "test", "say every cast sound once" },
    { "debug", "print what each cast sound resolved to" },
})

local playerClass = ns.playerClass
local entries = ns.ClassConfig("castSounds") or {}

if #entries == 0 then
    function CastSounds:OnSlashCommand()
        ns:Print("castsounds: none configured for " .. tostring(playerClass))
    end
    return
end

local Voice = ns.Voice

local Call, IsSecret = ns.Call, ns.IsSecret
local EntryName, ResolveSpell = ns.SpellEntryName, ns.ResolveSpell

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
