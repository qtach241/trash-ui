"""Builds the timeline's reference kills from the game's combat logs.

The timeline (TrashUI/Timeline.lua) plots a boss's health over the fight against the most recent
kill of that boss. The addon can't record a kill itself (boss health is a secret value in
combat), so the reference comes from the combat log the game writes to disk instead.

Input:
  _forever_/Logs/WoWCombatLog-*.txt   with advanced combat logging on (System > Network >
                                      Advanced Combat Logging, or advancedCombatLogging 1);
                                      start logging with /combatlog. Every damage, heal and cast
                                      line then carries the health of its unit, which is what
                                      the boss's health is read from.
Output:
  TrashUI/TimelineData.lua   per raid encounter ID (group size over 5), the most recent kill
                             (ENCOUNTER_END with success 1) across all the logs:
      health   the boss's health over the fight, as flat { t, percent, t, percent, ... } pairs
               (s from ENCOUNTER_START, 0-100), one point every SAMPLE s, ending at 0 when the
               boss dies (which can be before the encounter ends, e.g. with adds left)
      duration the encounter's length (ENCOUNTER_END's fight time)
  The boss is the creature with the most maximum health seen in the encounter. When to use
  cooldowns is worked out from this in game (Timeline.lua), not from your casts in the kill.

Usage: python Tools/build_timeline.py [log files or folders...]   (defaults to the game's Logs)
"""
import argparse
import csv
import datetime
import glob
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUTPUT = os.path.join(ROOT, "TrashUI", "TimelineData.lua")
DEFAULT_LOGS = r"C:\Program Files (x86)\World of Warcraft\_forever_\Logs"
SAMPLE = 0.5                              # s between health points
RAID_SIZE = 5                             # encounters for more than this many are raids


def parse_time(stamp):
    # "12/26/2026 20:51:48.613-6": the trailing UTC offset is the same for the whole log.
    stamp = stamp.rsplit("-", 1)[0] if stamp.count("-") else stamp
    return datetime.datetime.strptime(stamp, "%m/%d/%Y %H:%M:%S.%f")


def is_guid(value):
    return value == "0000000000000000" or "-" in value


def advanced_index(fields):
    """Where a line's advanced parameters start (info GUID, owner, current HP, max HP...)."""
    event = fields[0]
    if event.startswith("SWING_"):
        return 9
    if event.startswith("ENVIRONMENTAL_"):
        return 10
    if event.startswith(("SPELL_", "RANGE_")):
        return 12
    return None


def unit_health(fields):
    """(guid, current, max) of the line's advanced-parameter unit, or None."""
    i = advanced_index(fields)
    if i is None or len(fields) < i + 4 or not is_guid(fields[i]):
        return None
    try:
        current, maximum = int(fields[i + 2]), int(fields[i + 3])
    except ValueError:
        return None
    if maximum <= 0:
        return None
    return fields[i], current, maximum


class Encounter:
    def __init__(self, start, encounter_id, name, difficulty, group_size):
        self.start = start
        self.id, self.name = encounter_id, name
        self.difficulty, self.group_size = difficulty, group_size
        self.units = {}                   # creature GUID -> { name, max, samples [(t, pct)] }
        self.deaths = {}                  # GUID -> t of its UNIT_DIED

    def unit(self, guid, name):
        return self.units.setdefault(guid, {"name": name, "max": 0, "samples": []})


def finish(encounter, duration):
    """The kill as written to the output, or None without a boss."""
    creatures = {g: u for g, u in encounter.units.items()
                 if g.startswith(("Creature-", "Vehicle-")) and u["samples"]}
    if not creatures:
        return None
    guid = max(creatures, key=lambda g: creatures[g]["max"])
    boss = creatures[guid]
    raw = sorted(boss["samples"])
    # The boss can die before the encounter ends (adds left to kill): its line ends there.
    end = min(encounter.deaths.get(guid, duration), duration)
    # One point per SAMPLE s (the last reading in it), starting from the first reading at 0 and
    # ending on the boss's death at 0%.
    points = [(0.0, raw[0][1])]
    bucket, last = 1, raw[0][1]
    for t, pct in raw:
        while t >= bucket * SAMPLE:
            points.append((bucket * SAMPLE, last))
            bucket += 1
        last = pct
    points = [p for p in points if p[0] < end]
    points.append((end, 0.0))
    return {
        "id": encounter.id, "name": encounter.name, "boss": boss["name"],
        "difficulty": encounter.difficulty, "groupSize": encounter.group_size,
        "start": encounter.start,
        "date": encounter.start.strftime("%Y-%m-%d %H:%M"), "duration": duration,
        "health": points,
    }


def read_log(path, kills):
    encounter = None
    with open(path, encoding="utf-8", errors="replace") as f:
        for line in f:
            stamp, sep, rest = line.partition("  ")
            if not sep:
                continue
            try:
                fields = next(csv.reader([rest.rstrip("\n")]))
            except (csv.Error, StopIteration):
                continue
            if not fields:
                continue
            event = fields[0]
            if event == "ENCOUNTER_START":
                # Raids only: the timeline isn't shown in dungeons (group size 5).
                size = int(fields[4])
                encounter = Encounter(parse_time(stamp), int(fields[1]), fields[2],
                                      int(fields[3]), size) if size > RAID_SIZE else None
                continue
            if encounter is None:
                continue
            if event == "ENCOUNTER_END":
                if int(fields[5]) == 1 and int(fields[1]) == encounter.id:
                    kill = finish(encounter, int(fields[6]) / 1000)
                    if kill:
                        # The most recent kill by its start, whatever order the logs are read in.
                        old = kills.get(kill["id"])
                        if not old or kill["start"] > old["start"]:
                            kills[kill["id"]] = kill
                encounter = None
                continue
            t = (parse_time(stamp) - encounter.start).total_seconds()
            if event == "UNIT_DIED" and len(fields) > 5:
                encounter.deaths.setdefault(fields[5], t)
                continue
            health = unit_health(fields)
            if health:
                guid, current, maximum = health
                if guid == fields[5]:
                    name = fields[6]
                elif guid == fields[1]:
                    name = fields[2]
                else:
                    name = "?"
                unit = encounter.unit(guid, name)
                unit["max"] = max(unit["max"], maximum)
                unit["samples"].append((t, 100.0 * current / maximum))


def lua_string(s):
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'


def write(kills):
    lines = [
        "-- Generated by Tools/build_timeline.py from the combat logs: do not edit by hand.",
        "-- Per encounter ID, the most recent kill: the boss's health over the fight as flat",
        "-- { t, percent, ... } pairs (s from the pull, 0-100).",
        "local _, ns = ...",
        "",
        "ns.TimelineData = {",
    ]
    for kill in sorted(kills.values(), key=lambda k: k["id"]):
        health = ", ".join(f"{t:g},{p:.1f}" for t, p in kill["health"])
        lines.append(f"    [{kill['id']}] = {{ -- {kill['name']}")
        lines.append(f"        name = {lua_string(kill['name'])}, boss = {lua_string(kill['boss'])},")
        lines.append(f"        difficulty = {kill['difficulty']}, groupSize = {kill['groupSize']},"
                     f" date = {lua_string(kill['date'])}, duration = {kill['duration']:.3f},")
        lines.append(f"        health = {{ {health} }},")
        lines.append("    },")
    lines.append("}")
    with open(OUTPUT, "w", encoding="utf-8", newline="\r\n") as f:
        f.write("\n".join(lines) + "\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("logs", nargs="*", default=[DEFAULT_LOGS])
    args = parser.parse_args()

    files = []
    for path in args.logs:
        if os.path.isdir(path):
            # Uploaders (Warcraft Logs) move old logs to a subfolder as Archive-WoWCombatLog-*.
            files += glob.glob(os.path.join(path, "**", "*WoWCombatLog*.txt"), recursive=True)
        else:
            files.append(path)
    if not files:
        sys.exit("no combat logs found")

    kills = {}
    for path in files:
        read_log(path, kills)
        print(f"{os.path.basename(path)}: read")
    write(kills)
    for kill in sorted(kills.values(), key=lambda k: k["date"]):
        print(f"  {kill['id']:>5} {kill['name']} ({kill['boss']}): {kill['date']}, "
              f"{kill['duration']:.0f} s, {len(kill['health'])} points")
    print(f"{os.path.relpath(OUTPUT, ROOT)}: {len(kills)} encounters")


if __name__ == "__main__":
    main()
