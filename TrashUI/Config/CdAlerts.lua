local _, ns = ...

-- =============================================================================
-- Cooldown alerts configuration: the one place to choose the alerted cooldowns.
-- =============================================================================
--
-- Each alert follows a spell's cooldown, in or out of combat:
--   1. hidden while the cooldown has more than 3 seconds left
--   2. 3 seconds before it ends: the icon appears greyed out, pulsing, with the
--      seconds left counting down on it ("3", "2", "1")
--   3. when the spell is ready: the icon drops in with a jolt, then either stays
--      until you cast the spell (linger) or fades out after 1.5 seconds
-- The alerts share one centered row above the melee range indicator. Like the aura
-- rows it only holds the icons that are up, in the order listed here, and closes up
-- around the others. Spells you don't know (e.g. another spec's talents) are skipped.
--
-- Entries are spell names (enUS), so whichever rank you know is used:
--   "Death Wish"
-- or a table, with the name and / or specific IDs (the first of spellIds you know is
-- used), plus any of these options:
--   { name = "Slam", spellIds = { 1464, 11604 } }
--   linger    true: the icon stays up once the spell is ready, until you cast it (for
--             spells to use right away). Otherwise it fades out 1.5 s after dropping
--             in (for cooldowns you only need to know are up, e.g. Death Wish).
--   glow      the lingering icon's glow: "proc" (the action button proc glow) or
--             "autocast" (the pet autocast ants). Only with linger.
--   announce  true: a voice says "<spell> ready in 3, 2, 1", its last word ending as
--             the spell becomes ready. The line is one clip,
--             Media\Voice\Announce\<name>.ogg, the name in lower case with spaces as
--             underscores and other marks left out (e.g. death_wish.ogg), built from
--             Tools\Source\Voice\Announce by Tools/build_voice.py. Without a clip the
--             text-to-speech voice says it instead. One voice at a time: an
--             announcement that would talk over another is left out.
--   sound     played when the icon drops in: a sound kit ID (e.g.
--             SOUNDKIT.ALARM_CLOCK_WARNING_3) or a sound file path, on the sound
--             effects channel
--   cooldown  the cooldown in seconds, when it differs from the spell's own (e.g. a
--             talent shortens it). In combat the time left is secret, so the 3 second
--             warning is timed from the cooldown's start and needs its length: by
--             default the length seen on the spell's last cooldown out of combat, else
--             the game's base cooldown for the spell. With no length known, the icon
--             only drops in when the spell is ready.
-- Check what each entry resolved to with `/tui alerts debug`; run one alert cycle with
-- `/tui alerts test`.

ns.CdAlertConfig = {
    layout = {
        size = 72,      -- icon size
        spacing = 1,    -- physical px between icons (1: neighbouring borders share one line)
        -- From the melee range indicator's top to the icons' bottom: 129 units, 155
        -- physical px at 1.2 px per unit.
        gap = 129,
    },

    classes = {
        WARRIOR = {
            -- Improved Slam on _forever_: 1 s cast, doesn't reset the swing, 10 s cooldown.
            { name = "Slam", linger = true, glow = "proc", announce = true, cooldown = 10 },
        },
    },
}
