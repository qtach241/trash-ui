local _, ns = ...

-- =============================================================================
-- Cast sounds configuration: the spells that confirm out loud when cast.
-- =============================================================================
--
-- When one of these spells is cast successfully (it went off: not failed or
-- interrupted), a voice says its name, so in a busy fight you know it went out.
-- It plays right away, over any other sound playing. Keep it to important casts:
-- a confirmation on every filler gets tiring fast.
--
-- Entries are spell names (enUS), so whichever rank you know is used:
--   "Death Wish"
-- or a table with the name and / or specific IDs:
--   { name = "Death Wish", spellIds = { 12328 } }
--
-- The voice is the clip Media\Voice\Cast\<name>.ogg, the name in lower case with
-- spaces as underscores and other marks left out (e.g. death_wish.ogg), built from
-- Tools\Source\Voice\Cast by Tools/build_voice.py. Without a clip the text-to-speech
-- voice says the name instead.
--
-- Check what each entry resolved to with `/tui castsounds debug`; hear them all with
-- `/tui castsounds test`.

ns.CastSoundConfig = {
    classes = {
        WARRIOR = {
            "Death Wish",
            "Recklessness",
        },
    },
}
