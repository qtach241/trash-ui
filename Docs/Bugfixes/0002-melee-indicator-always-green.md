# Melee indicator always green in combat

## Failure mode

After the fix in `0001-melee-indicator-green-out-of-range.md`, the indicator stayed green in
combat no matter how far the player stood from the target.

## Steps to reproduce

1. Log in on a warrior on the `_forever_` client (Interface 16001) with the 0001 fix deployed.
2. Target a hostile mob and enter combat.
3. Move well out of melee range (for example 20+ yards).
4. The indicator stays green.

## Root cause

The 0001 fix hardcoded **classic** spell IDs (Heroic Strike 78, Hamstring 1715, Sunder Armor
7386, ...). It turned them into names with `C_Spell.GetSpellName` and passed the names to
`C_Spell.IsSpellInRange`.

The `_forever_` client does not use the classic spell IDs. Its spells have their own IDs; for
example, Yara-addon's manifest lists Forever racials such as 1259718. So the IDs and names did
not refer to the spells in the player's spellbook, and the range result for them can't be
trusted. Heroic Strike, which came first in the list, is also an "on next swing" ability, not a
normal targeted strike.

### Ruled out

The first attempt at this fix assumed `C_Spell.IsSpellInRange` returned `1` / `0` (and `0` is
truthy in Lua). That was wrong: Yara-addon asserts the result is a boolean on this client
(`S_Spell.lua`, `plainFlag`), and normalizing the value did not change the behavior. The strict
normalization is kept anyway as a defensive measure.

## Fix

Follow Yara-addon's approach: pass `C_Spell.IsSpellInRange` the **ID of a spell the player
actually knows**, taken from this client.

- `BuildMeleeSpells` scans the player's spellbook (`C_SpellBook` skill lines where present, else
  the legacy `GetNumSpellTabs` / `GetSpellBookItemInfo` API) and builds the candidate list from the
  real spellbook spell IDs:
  1. spells whose name is in `PREFERRED_MELEE_NAMES`, in list order. Targeted strikes such as
     Bloodthirst, Mortal Strike, Hamstring and Sunder Armor come first; Heroic Strike comes last.
  2. any other harmful, non-passive spell with `maxRange <= 5`.
- The first candidate whose range check is valid (non-nil) decides.
- The list is rebuilt on `PLAYER_ENTERING_WORLD` and `SPELLS_CHANGED`.
- `/trashui melee debug` prints each candidate's name, spell ID, maxRange, the raw range result
  and its type, the normalized result, the LibRangeCheck estimate and the final decision.

## Lessons

- Don't hardcode spell IDs for `_forever_`. Resolve them from the spellbook at runtime.
- Check a reference implementation that already runs on the target client (Yara-addon) before
  guessing at API behavior.
