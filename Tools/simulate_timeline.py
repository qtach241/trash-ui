"""Simulates the timeline (TrashUI/Timeline.lua) out of the game.

The live timeline can only really be tried on a raid boss. This plays a made-up pull against a
reference kill from TrashUI/TimelineData.lua instead and draws what the chart would show: the
reference line with its ideal cooldown casts, this pull's health bars, and the casts a player
reading the chart would make, with the bars in the cooldown's active colour while it lasts.

The pull is the reference kill replayed at another pace: a scenario says how fast, moment to
moment, so a pull can start fast, stall, burst at the end, and so on. Its health at t is the
reference's health at the reference time it has reached by then.

The simulated player casts each ideal cast either by health (when this pull's bars come down
to the reference's health at the ideal cast's icon) or by time (when the clock reaches the
icon), never before the cooldown is ready again.

What's mirrored from the addon (read from its files, so they stay in step):
  Config/Timeline.lua      layout width / height, margin
  Timeline.lua             MIN_SLOT
  Config/Classes/<class>   the `timeline` cooldowns (name, duration, cooldown, colours)
and the ideal casts: the last of each cooldown ends as the reference boss dies, and as many
earlier ones as fit go on the pull and then each time the cooldown is ready again.

Output (in --out, default Tools/Output/timeline):
  <scenario>.gif           the chart sweeping through the pull
  <scenario>.png           the chart at the kill
  and a report on stdout: for each cast, the ideal time in this pull (from its true kill) and
  when casting by health and by time would have cast it; and for the last cast of each
  cooldown, how much of its buff ran past the kill or ended before it.

Usage: python Tools/simulate_timeline.py [--encounter ID] [--scenario NAME|all] [--pace X]
                                         [--cast-by health|time] [--class WARRIOR]
                                         [--frames N] [--out DIR]
Scenarios: even (the whole pull at --pace), opener (fast first 30 s, then the reference's pace),
slowstart, burst (reference pace, then 25% faster for the last 40%), stall (a 20 s stall at
half health), jitter (pace wandering around --pace). Needs Pillow.
"""
import argparse
import math
import os
import random
import re
import sys

from PIL import Image, ImageDraw, ImageFont

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ADDON = os.path.join(ROOT, "TrashUI")
DEFAULT_OUT = os.path.join(ROOT, "Tools", "Output", "timeline")

DT = 0.05                                  # s per simulation step (the addon's update interval)
SCENARIOS = ["even", "opener", "slowstart", "burst", "stall", "jitter"]

# Drawing, after Timeline.lua's colours.
BACKGROUND = (34, 40, 30)                  # roughly the game world behind the chart
PLOT = (24, 28, 21)                        # the plot's 30% black over it
GRID = (52, 58, 48)
COLUMN = (0.80, 0.15, 0.12, 0.40)          # COLUMN_COLOR
ACTIVE_ALPHA = 0.5                         # ACTIVE_ALPHA
REFERENCE = (255, 209, 51)
KILL = (110, 98, 45)
NOW = (220, 220, 220)
TEXT = (230, 230, 230)
DIM = (150, 150, 150)
ICON = 16
WINDOW_HEIGHT = 3
MARGIN_PX = (40, 46, 40, 22)               # left, top, right, bottom around the plot


# Reading the addon's files -----------------------------------------------------------------

def read(path):
    with open(path, encoding="utf-8") as f:
        return f.read()


def lua_number(text, name, default=None):
    match = re.search(r"\b" + re.escape(name) + r"\s*=\s*(-?[\d.]+)", text)
    if match:
        return float(match.group(1))
    if default is None:
        sys.exit(f"{name} not found")
    return default


def load_references():
    text = read(os.path.join(ADDON, "TimelineData.lua"))
    references = {}
    for match in re.finditer(r"\[(\d+)\] = \{ -- [^\n]*\n(.*?)\n    \},", text, re.S):
        body = match.group(2)
        health = [float(v) for v in re.search(r"health = \{ ([^}]*) \}", body).group(1).split(",")]
        references[int(match.group(1))] = Reference(
            name=re.search(r'name = "([^"]*)"', body).group(1),
            date=re.search(r'date = "([^"]*)"', body).group(1),
            duration=float(re.search(r"duration = ([\d.]+)", body).group(1)),
            health=health,
        )
    return references


def load_settings():
    config = read(os.path.join(ADDON, "Config", "Timeline.lua"))
    module = read(os.path.join(ADDON, "Timeline.lua"))
    return {
        "width": int(lua_number(config, "width")),
        "height": int(lua_number(config, "height")),
        "margin": lua_number(config, "margin"),
        "minSlot": lua_number(module, "MIN_SLOT"),
    }


def load_cooldowns(class_name):
    text = read(os.path.join(ADDON, "Config", "Classes", class_name.capitalize() + ".lua"))
    colours = {name: tuple(float(c) for c in rgb.split(","))
               for name, rgb in re.findall(r"local (\w+) = \{ ([\d., ]+) \}", text)}

    def colour(entry, key):
        match = re.search(r"\b" + key + r" = (\w+)", entry)
        return colours.get(match.group(1)) if match else None

    section = re.search(r"timeline = \{(.*?)\n    \}", text, re.S)
    cooldowns = []
    for entry in re.findall(r"\{([^{}]*name = [^{}]*)\}", section.group(1) if section else ""):
        cooldowns.append({
            "name": re.search(r'name = "([^"]*)"', entry).group(1),
            "duration": lua_number(entry, "duration", 0),
            "cooldown": lua_number(entry, "cooldown", 0),
            "colour": colour(entry, "color") or (1.0, 0.55, 0.10),
            "active": colour(entry, "activeColor"),
            "row": len(cooldowns),
        })
    return cooldowns


# The model, as in Timeline.lua -------------------------------------------------------------

class Reference:
    def __init__(self, name, date, duration, health):
        self.name, self.date, self.duration = name, date, duration
        self.ts, self.ps = health[0::2], health[1::2]
        self.kill = self.ts[-1]                 # KillTime: the health line's last point

    def at(self, t):                            # ReferenceAt
        ts, ps = self.ts, self.ps
        if t <= ts[0]:
            return ps[0]
        for i in range(1, len(ts)):
            if t <= ts[i]:
                if ts[i] == ts[i - 1]:
                    return ps[i]
                return ps[i - 1] + (ps[i] - ps[i - 1]) * (t - ts[i - 1]) / (ts[i] - ts[i - 1])
        return ps[-1]


def ideal_casts(kill, cooldowns):
    """IdealCasts: [(t, cooldown, k)] in time order; k = 0 is the last cast of its cooldown."""
    casts = []
    for cooldown in cooldowns:
        count = 1
        if cooldown["cooldown"] > 0:
            count = int(max(0.0, kill - cooldown["duration"]) // cooldown["cooldown"]) + 1
        for k in range(count):
            last = max(0.0, kill - cooldown["duration"])
            casts.append((last if k == 0 else (count - 1 - k) * cooldown["cooldown"], cooldown, k))
    return sorted(casts, key=lambda c: c[0])


# Scenarios: the pull's pace (pull seconds per reference second) at pull time t ---------------

def pace_function(scenario, pace, reference, seed):
    kill = reference.kill
    if scenario == "even":
        return lambda t: pace
    if scenario == "opener":
        return lambda t: 0.7 if t < 30 else 1.0
    if scenario == "slowstart":
        return lambda t: 1.35 if t < 30 else 0.9
    if scenario == "burst":
        return lambda t: 1.0 if t < 0.6 * kill else 0.75
    if scenario == "stall":
        return lambda t: 1.0                    # the stall itself is in simulate (it needs the health)
    if scenario == "jitter":
        rng = random.Random(seed)
        knots = {}

        def jitter(t):
            i = int(t // 10)
            for j in (i, i + 1):
                knots.setdefault(j, pace * (1 + rng.uniform(-0.2, 0.2)))
            f = (t % 10) / 10
            return knots[i] * (1 - f) + knots[i + 1] * f
        return jitter
    sys.exit(f"unknown scenario {scenario}")


def simulate(reference, scenario, pace, seed):
    """[(t, health)] every DT until the boss dies, and the true kill time."""
    pace_at = pace_function(scenario, pace, reference, seed)
    samples, t, w = [], 0.0, 0.0
    stall_left = 20.0 if scenario == "stall" else 0.0
    while True:
        h = reference.at(w)
        samples.append((t, h))
        if w >= reference.kill:
            return samples, t
        rate = 1.0 / pace_at(t)
        if stall_left > 0 and h <= 50:
            rate, stall_left = 0.0, stall_left - DT
        w += rate * DT
        t += DT
        if t > reference.kill * 5:
            sys.exit("the simulated pull never kills the boss")


def player_casts(samples, reference, ideals, cast_by):
    """When a player reading the chart casts each ideal cast: [(t or None, cooldown, k)]."""
    ready = {}                                  # cooldown name -> when it's ready again
    out = []
    for t_ideal, cooldown, k in ideals:
        if cast_by == "time":
            t = next((t for t, _ in samples if t >= t_ideal), None)
        else:
            level = reference.at(t_ideal)
            t = next((t for t, h in samples if h <= level), None)
        if t is not None:
            t = max(t, ready.get(cooldown["name"], 0.0))
            if t > samples[-1][0]:
                t = None                        # the boss died first
        if t is not None:
            ready[cooldown["name"]] = t + cooldown["cooldown"]
        out.append((t, cooldown, k))
    return out


def run(reference, settings, cooldowns, scenario, pace, seed, cast_by):
    samples, true_kill = simulate(reference, scenario, pace, seed)
    length = reference.duration * (1 + settings["margin"])
    columns = max(1, min(settings["width"] // 2, math.ceil(length / settings["minSlot"])))
    ideals = ideal_casts(reference.kill, cooldowns)
    return {
        "samples": samples, "true_kill": true_kill, "length": length, "columns": columns,
        "slot": length / columns, "ideals": ideals, "scenario": scenario, "pace": pace,
        "cast_by": cast_by,
        "casts": {method: player_casts(samples, reference, ideals, method) for method in ("health", "time")},
    }


def health_at(samples, t):
    i = min(len(samples) - 1, max(0, int(round(t / DT))))
    return samples[i][1]


# Drawing -----------------------------------------------------------------------------------

def font(size):
    for name in ("arialbd.ttf", "arial.ttf", "DejaVuSans-Bold.ttf", "DejaVuSans.ttf"):
        try:
            return ImageFont.truetype(name, size)
        except OSError:
            continue
    return ImageFont.load_default()


def rgb(colour):
    return tuple(int(c * 255) for c in colour[:3])


def blend(colour, alpha, under=PLOT):
    return tuple(int(c * alpha + u * (1 - alpha)) for c, u in zip(colour, under))


def abbreviation(name):
    words = name.split()
    return "".join(w[0] for w in words).upper() if len(words) > 1 else name[:4]


def icon(draw, x, y, cooldown):
    """A stand-in for the spell's icon: its colour with its initials."""
    draw.rectangle([x, y, x + ICON - 1, y + ICON - 1], fill=rgb(cooldown["colour"]), outline=(0, 0, 0))
    draw.text((x + ICON / 2, y + ICON / 2), abbreviation(cooldown["name"]), fill=(0, 0, 0), font=font(8), anchor="mm")


def column_colour(casts, t):
    """ColumnColor: the active colour of the latest cast whose buff is up, else red."""
    for cast_t, cooldown, _ in sorted((c for c in casts if c[0] is not None), key=lambda c: c[0], reverse=True):
        if cooldown["active"] and cast_t <= t < cast_t + cooldown["duration"]:
            return blend(rgb(cooldown["active"]), ACTIVE_ALPHA)
    return blend(rgb(COLUMN), COLUMN[3])


def draw_chart(result, reference, settings, t):
    width, height = settings["width"], settings["height"]
    left, top, right, bottom = MARGIN_PX
    image = Image.new("RGB", (left + width + right, top + height + bottom), BACKGROUND)
    draw = ImageDraw.Draw(image)
    ox, oy = left, top
    length = result["length"]
    casts = [c for c in result["casts"][result["cast_by"]] if c[0] is not None and c[0] <= t]

    def X(time):
        return ox + min(max(time / length, 0), 1) * width

    def Y(percent):
        return oy + height - height * percent / 100

    small, normal = font(11), font(12)
    draw.rectangle([ox, oy, ox + width, oy + height], fill=PLOT, outline=(10, 10, 10))
    for fraction in (25, 50, 75):
        draw.line([ox, Y(fraction), ox + width, Y(fraction)], fill=GRID)

    # This pull's columns: each keeps the last health of its slot (the current one the health
    # now), coloured by what was active when it was filled.
    samples, slot = result["samples"], result["slot"]
    for i in range(min(int(t // slot), result["columns"] - 1) + 1):
        at = min(t, (i + 1) * slot - DT)
        x0, x1 = ox + i * width / result["columns"], ox + (i + 1) * width / result["columns"]
        draw.rectangle([x0, Y(health_at(samples, at)), x1 - 0.01, oy + height], fill=column_colour(casts, at))

    # Reference line, its kill, and the ideal casts at the top.
    draw.line([(X(rt), Y(rp)) for rt, rp in zip(reference.ts, reference.ps)], fill=REFERENCE, width=2)
    draw.line([X(reference.kill), oy, X(reference.kill), oy + height], fill=KILL)
    draw.text((X(reference.kill), oy + height + 3), fmt_time(reference.kill), fill=REFERENCE, font=small, anchor="ma")
    draw.text((ox, oy + height + 3), "0:00", fill=TEXT, font=small)
    draw.text((ox + width, oy + height + 3), fmt_time(length), fill=TEXT, font=small, anchor="ra")
    for t_ideal, cooldown, _ in result["ideals"]:
        x = X(t_ideal)
        colour = rgb(cooldown["colour"])
        draw.line([x, oy, x, oy + height], fill=blend(colour, 0.6))
        y = oy + 2 + cooldown["row"] * (ICON + WINDOW_HEIGHT + 3)
        icon(draw, x, y, cooldown)
        draw.rectangle([x, y + ICON + 1, max(x + 1, X(t_ideal + cooldown["duration"])), y + ICON + WINDOW_HEIGHT],
                       fill=blend(colour, 0.8))

    # This pull's casts at the bottom.
    for cast_t, cooldown, _ in casts:
        icon(draw, X(cast_t), oy + height - 2 - ICON - cooldown["row"] * (ICON + 2), cooldown)

    # Now line and its labels.
    x = X(t)
    draw.line([x, oy, x, oy + height], fill=NOW, width=2)
    h = health_at(samples, t)
    ref = reference.at(t) if t <= reference.kill else None
    if ref is not None:
        draw.text((x - 4, Y(ref)), f"{ref:.0f}%", fill=REFERENCE, font=small, anchor="rm")
    draw.text((x + 4, Y(h)), f"{h - ref:+.0f}%" if ref is not None else f"{h:.0f}%", fill=TEXT, font=small, anchor="lm")

    # Header: the in-game title and clock, then the simulation's own note in grey.
    draw.text((ox, oy - 34), f"{reference.name} - last kill {reference.date}", fill=REFERENCE, font=normal)
    draw.text((ox + width, oy - 34), f"{fmt_time(t)} / {fmt_time(reference.duration)}", fill=TEXT, font=normal, anchor="ra")
    paced = result["scenario"] in ("even", "jitter")
    note = f"simulated: {result['scenario']}" + (f" x{result['pace']:.2f}" if paced else "")
    draw.text((ox, oy - 17), f"{note}, true kill {fmt_time(result['true_kill'])}, casting by {result['cast_by']}",
              fill=DIM, font=small)
    return image


def fmt_time(t):
    t = max(0, int(math.floor(t + 0.5)))
    return f"{t // 60}:{t % 60:02d}"


# Report ------------------------------------------------------------------------------------

def report(result):
    true_kill = result["true_kill"]
    lines = [f"{result['scenario']}: true kill {true_kill:.1f} s"]
    by = result["casts"]
    in_pull = {(c["name"], k): t for t, c, k in ideal_casts(true_kill, list({c["name"]: c for _, c, _ in result["ideals"]}.values()))}
    for i, (t_ref, cooldown, k) in enumerate(result["ideals"]):
        ideal = in_pull.get((cooldown["name"], k))
        if ideal is None:
            lines.append(f"  {cooldown['name']} (ideal at {fmt_time(t_ref)} in the reference): doesn't fit this pull")
            continue

        def describe(t):
            return "  never" if t is None else f"{t:6.1f} s ({t - ideal:+6.1f})"
        lines.append(f"  {cooldown['name']} (ideal at {fmt_time(t_ref)} in the reference): this pull's ideal"
                     f" {ideal:6.1f} s | by health {describe(by['health'][i][0])} | by time {describe(by['time'][i][0])}")
    for i, (_, cooldown, k) in enumerate(result["ideals"]):
        if k != 0:
            continue
        for method in ("health", "time"):
            start = by[method][i][0]
            if start is None:
                lines.append(f"  last {cooldown['name']} by {method}: never cast")
                continue
            end = start + cooldown["duration"]
            lines.append(f"  last {cooldown['name']} by {method}: {max(0.0, end - true_kill):.1f} s past the kill,"
                         f" ends {max(0.0, true_kill - end):.1f} s before it")
    return "\n".join(lines)


# Main --------------------------------------------------------------------------------------

def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--encounter", type=int, help="reference encounter ID (default: the latest kill)")
    parser.add_argument("--scenario", default="even", help="|".join(SCENARIOS) + "|all")
    parser.add_argument("--pace", type=float, default=0.85, help="even / jitter: pull time per reference time")
    parser.add_argument("--cast-by", choices=("health", "time"), default="health",
                        help="how the drawn player casts: at the icon's health or at its time")
    parser.add_argument("--class", dest="class_name", default="WARRIOR")
    parser.add_argument("--frames", type=int, default=120, help="frames in the animation")
    parser.add_argument("--seed", type=int, default=1, help="jitter's random seed")
    parser.add_argument("--out", default=DEFAULT_OUT)
    args = parser.parse_args()

    references = load_references()
    if not references:
        sys.exit("no reference kills in TrashUI/TimelineData.lua (run Tools/build_timeline.py)")
    encounter = args.encounter or max(references, key=lambda i: references[i].date)
    if encounter not in references:
        sys.exit(f"no reference kill for {encounter}; have: {sorted(references)}")
    reference = references[encounter]
    settings = load_settings()
    cooldowns = load_cooldowns(args.class_name)
    os.makedirs(args.out, exist_ok=True)

    for scenario in SCENARIOS if args.scenario == "all" else [args.scenario]:
        result = run(reference, settings, cooldowns, scenario, args.pace, args.seed, args.cast_by)
        end = result["true_kill"]
        frames = [draw_chart(result, reference, settings, end * i / (args.frames - 1)) for i in range(args.frames)]
        frames += [frames[-1]] * 12            # hold the end for a moment
        gif = os.path.join(args.out, f"{scenario}.gif")
        frames[0].save(gif, save_all=True, append_images=frames[1:], duration=80, loop=0)
        png = os.path.join(args.out, f"{scenario}.png")
        frames[-1].save(png)
        print(report(result))
        print(f"  -> {os.path.relpath(gif, ROOT)}, {os.path.relpath(png, ROOT)}")


if __name__ == "__main__":
    main()
