local _, ns = ...

-- Voice clips and the spoken fallback, shared by the cooldown alerts and the cast sounds.
--
-- Clips are Media/Voice/<folder>/<name>.ogg, built from Tools/Source/Voice by
-- Tools/build_voice.py, which also lists them with their timings in VoiceClips.lua (ns.VoiceClips,
-- loaded before this file). <name> is a spell's name in lower case, spaces as underscores, other
-- marks left out (ClipName). A clip missing from that list is spoken by text-to-speech instead.
--
-- APIs:
--   PlaySoundFile(path, channel)  the clips; returns willPlay (a legacy global, not in the
--     generated documentation; BugSack and ThreatClassic2 use it on _forever_)
--   C_VoiceChat.GetTtsVoices()  the installed voices ({ voiceID, name }), forever API docs
--   C_VoiceChat.SpeakText(voiceID, text, rate, volume, overlap)  the spoken fallback

local Voice = {}
ns.Voice = Voice

local FILES = "Interface\\AddOns\\TrashUI\\Media\\Voice\\"
local CHANNEL = "SFX"
local TTS_VOICE = "Zira"                  -- part of the fallback voice's name; else the first
local TTS_RATE = 2                        -- speech rate, -10 (slow) .. 10 (fast)
local TTS_VOLUME = 100                    -- 0 .. 100

local GetTtsVoices = C_VoiceChat and C_VoiceChat.GetTtsVoices
local SpeakText = C_VoiceChat and C_VoiceChat.SpeakText
local PlayFile = PlaySoundFile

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

-- A spell's clip name ("Death Wish" -> death_wish, "Elune's Light" -> elunes_light).
function Voice.ClipName(name)
    return (name:lower():gsub("%s+", "_"):gsub("[^%w_]", ""))
end

-- The clip for a spell name in folder: its path and timings ({ length, start, finish }), or
-- nil when there is none.
function Voice.Clip(folder, name)
    local clipName = Voice.ClipName(name)
    local info = ns.VoiceClips and ns.VoiceClips[folder .. "/" .. clipName]
    if info then
        return FILES .. folder .. "\\" .. clipName .. ".ogg", info
    end
end

-- The voice whose name contains TTS_VOICE, else the first; nil without voices.
function Voice.TtsVoice()
    local voices = Call(GetTtsVoices)
    if type(voices) ~= "table" or not voices[1] then
        return nil
    end
    for _, voice in ipairs(voices) do
        if voice.name and voice.name:find(TTS_VOICE, 1, true) then
            return voice.voiceID
        end
    end
    return voices[1].voiceID
end

-- Plays a clip (path, or nil), else speaks text. Returns how it went, for debug output.
function Voice.Say(path, text)
    if path and Call(PlayFile, path, CHANNEL) then
        return text .. " (clip)"
    end
    local voiceID = Voice.TtsVoice()
    if voiceID and SpeakText then
        Call(SpeakText, voiceID, text, TTS_RATE, TTS_VOLUME, true)
        return text .. " (spoken)"
    end
    return text .. " (no voice)"
end
