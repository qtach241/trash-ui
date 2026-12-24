"""Generate the crescent bar textures and their shape data for TrashUI.

Writes:
  TrashUI/Media/CrescentLeft.tga   white crescent, alpha = shape (tinted in game)
  TrashUI/Media/CrescentRight.tga  mirror image of the left one
  TrashUI/CrescentShape.lua        geometry the addon needs to fill the shape

The crescent is a curved blade: an arc of a circle from a sharp point at the bottom, thickening
upward to full width. Its top end is a shallow point: two slightly convex faces meeting at an
apex part of the way across the width, protruding a little past the body (a hint of a scimitar
tip). Shading: a soft gradient across the body, and a thin bright bevel along the outer edge,
like the second bevel of a sword's edge.
It is filled by stacking horizontal bands, each a StatusBar clipped to its band. bandY lists the
height (as a fraction of the texture, from the bottom) of the arc's centerline at evenly spaced
points along the arc, so each band covers an equal share of the value.

Usage: python Tools/gen_crescent.py   (needs Pillow)
"""
import math
import os

from PIL import Image, ImageDraw

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "TrashUI")

WIDTH, HEIGHT = 256, 512      # texture size (power of two)
SUPERSAMPLE = 4
# "Blade" style: a short arc with a sharp taper. t runs 0 (bottom point) to 1 (top apex).
RADIUS = 256                  # centerline radius, texture px
THICKNESS = 104               # thickness at the widest point, texture px
PEAK = 0.88                   # body ends here (full width); the rest of the arc is the end point
GROW_POWER = 2.5              # widening from the point: higher = sharper, thinner taper
OUTER_RUN = 0.55              # outer edge runs this share of the end span past the body
APEX_ACROSS = 2.0 / 3.0       # apex position across the width, from the inner edge
FACE_BOW = 0.3                # degrees the two end faces bulge forward (0 = straight faces)
APEX_PROTRUSION = 4.5         # degrees the apex sticks out past the line between the corners
ANGLE_POINT = 235.0           # degrees, the bottom point (bottom left of the circle)
ANGLE_END = 116.5             # degrees, the end of the arc (sets where the end corners fall)
# Shading. The game multiplies the bar colour into the texture, so these are brightness
# factors applied to whatever colour the bar is (1.0 = the full colour).
BODY_INNER = 0.45             # soft gradient across the body: inner (character-facing) edge...
BODY_OUTER = 0.80             # ...to where the bevel starts
BEVEL_INNER = 0.92            # outer edge bevel: brightness at its inner line...
BEVEL_OUTER = 1.00            # ...and at the very edge
BEVEL_FRACTION = 1.0 - APEX_ACROSS  # bevel = the outer share of the width beyond the apex
                              # line, so its ridge runs along the blade into the apex
RIDGE_PX = 1.2                # thin darker line where the bevel meets the body
RIDGE_SHADE = 0.38
SHADE_SUPERSAMPLE = 3         # shading is computed at this resolution and averaged down
STEPS = 600
BANDS = 32                    # number of fill bands (bandY has BANDS + 1 entries)


def arc(cx, cy, t):
    a = math.radians(ANGLE_POINT + (ANGLE_END - ANGLE_POINT) * t)
    return a, cx + RADIUS * math.cos(a), cy - RADIUS * math.sin(a)


def angle_at(t):
    return ANGLE_POINT + (ANGLE_END - ANGLE_POINT) * t


def radii(t):
    """Inner and outer edge radius of the body at arc fraction t: centered on the arc, widening
    as sin(x * pi/2) ** GROW_POWER (a sharp taper from the point, levelling off at full width at
    PEAK). Past PEAK the body keeps its full width (the end faces cut it off)."""
    x = min(t / PEAK, 1.0)
    width = THICKNESS * math.sin(x * math.pi / 2) ** GROW_POWER
    return RADIUS - width / 2, RADIUS + width / 2


def outline(cx, cy):
    def point(angle_deg, r):
        a = math.radians(angle_deg)
        return (cx + r * math.cos(a), cy - r * math.sin(a))

    def face(a0, r0, a1, r1, steps=60):
        """Slightly convex face between two points, bulging forward (towards ANGLE_END)."""
        forward = 1.0 if ANGLE_END > ANGLE_POINT else -1.0
        return [point(a0 + (a1 - a0) * k / steps + forward * FACE_BOW * math.sin(math.pi * k / steps),
                      r0 + (r1 - r0) * k / steps) for k in range(steps + 1)]

    r_in, r_out = radii(PEAK)
    a_peak = angle_at(PEAK)
    a_outer = angle_at(PEAK + (1.0 - PEAK) * OUTER_RUN)
    r_apex = r_in + (r_out - r_in) * APEX_ACROSS
    forward = 1.0 if ANGLE_END > ANGLE_POINT else -1.0
    a_apex = a_peak + (a_outer - a_peak) * APEX_ACROSS + forward * APEX_PROTRUSION

    outer = []
    for i in range(STEPS + 1):
        t = PEAK * i / STEPS
        outer.append(point(angle_at(t), radii(t)[1]))
    for k in range(1, 31):  # outer edge runs on past the body
        outer.append(point(a_peak + (a_outer - a_peak) * k / 30, r_out))
    tip = face(a_outer, r_out, a_apex, r_apex)[1:] + face(a_apex, r_apex, a_peak, r_in)[1:]
    inner = []
    for i in range(STEPS, -1, -1):
        t = PEAK * i / STEPS
        inner.append(point(angle_at(t), radii(t)[0]))
    return outer + tip + inner


def shade(cx, cy, x, y):
    """Brightness of the texture at (x, y): soft gradient across the body, a thin dark ridge,
    then the bright bevel along the outer edge."""
    dx, dy = x - cx, cy - y
    angle = math.degrees(math.atan2(dy, dx)) % 360
    t = min(1.0, max(0.0, (angle - ANGLE_POINT) / (ANGLE_END - ANGLE_POINT)))
    r_in, r_out = radii(t)
    width = max(r_out - r_in, 1e-6)
    rho = math.hypot(dx, dy)
    from_outer = r_out - rho
    bevel = BEVEL_FRACTION * width
    if from_outer <= bevel:
        f = 1.0 - max(0.0, from_outer) / max(bevel, 1e-6)
        return BEVEL_INNER + (BEVEL_OUTER - BEVEL_INNER) * f
    ridge = min(RIDGE_PX, 0.1 * width)
    if from_outer <= bevel + ridge:
        return RIDGE_SHADE
    body = max(width - bevel - ridge, 1e-6)
    u = min(1.0, max(0.0, (rho - r_in) / body))
    return BODY_INNER + (BODY_OUTER - BODY_INNER) * u


def main():
    # Place the circle so the shape is centered in the texture.
    pts = outline(0.0, 0.0)
    xs, ys = [p[0] for p in pts], [p[1] for p in pts]
    cx = (WIDTH - (max(xs) - min(xs))) / 2 - min(xs)
    cy = (HEIGHT - (max(ys) - min(ys))) / 2 - min(ys)
    pts = outline(cx, cy)
    assert min(p[0] for p in pts) >= 0 and max(p[0] for p in pts) <= WIDTH, "shape too wide"
    assert min(p[1] for p in pts) >= 0 and max(p[1] for p in pts) <= HEIGHT, "shape too tall"

    big = Image.new("L", (WIDTH * SUPERSAMPLE, HEIGHT * SUPERSAMPLE), 0)
    ImageDraw.Draw(big).polygon([(x * SUPERSAMPLE, y * SUPERSAMPLE) for x, y in pts], fill=255)
    alpha = big.resize((WIDTH, HEIGHT), Image.LANCZOS)

    ss = SHADE_SUPERSAMPLE
    gray_big = Image.new("L", (WIDTH * ss, HEIGHT * ss), 0)
    pixels = gray_big.load()
    for py in range(HEIGHT * ss):
        for px in range(WIDTH * ss):
            pixels[px, py] = int(round(255 * shade(cx, cy, (px + 0.5) / ss, (py + 0.5) / ss)))
    gray = gray_big.resize((WIDTH, HEIGHT), Image.BOX)
    left = Image.merge("RGBA", (gray, gray, gray, alpha))
    media = os.path.join(ROOT, "Media")
    left.save(os.path.join(media, "CrescentLeft.tga"), compression="tga_rle")
    left.transpose(Image.FLIP_LEFT_RIGHT).save(os.path.join(media, "CrescentRight.tga"), compression="tga_rle")

    band_y = []
    for i in range(BANDS + 1):
        _, _, y = arc(cx, cy, i / BANDS)
        band_y.append((HEIGHT - y) / HEIGHT)
    band_y[0], band_y[-1] = 0.0, 1.0  # first band from the very bottom, last to the very top

    lines = [
        "local _, ns = ...",
        "",
        "-- Generated by Tools/gen_crescent.py: do not edit by hand.",
        "-- Geometry of Media/CrescentLeft.tga (CrescentRight.tga is its mirror image).",
        "--   centerX / centerY  center of the arc's circle, as fractions of the texture",
        "--                      (x from the left, y from the bottom), for the left crescent",
        "--   bandY              height of the arc's centerline at evenly spaced points along",
        "--                      the arc, as fractions from the bottom (first 0, last 1)",
        "ns.CrescentShape = {",
        f"    width = {WIDTH}, height = {HEIGHT},",
        f"    centerX = {cx / WIDTH:.5f}, centerY = {(HEIGHT - cy) / HEIGHT:.5f},",
        f"    radius = {RADIUS / HEIGHT:.5f}, -- centerline radius, as a fraction of the height",
        "    bandY = {",
    ]
    for i in range(0, len(band_y), 8):
        lines.append("        " + " ".join(f"{v:.5f}," for v in band_y[i:i + 8]))
    lines += ["    },", "}", ""]
    with open(os.path.join(ROOT, "CrescentShape.lua"), "w", newline="\n") as f:
        f.write("\n".join(lines))


if __name__ == "__main__":
    main()
