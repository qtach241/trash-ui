"""Generate the crescent bar textures and their shape data for TrashUI.

Writes:
  TrashUI/Media/CrescentLeft.tga   crescent, alpha = shape, one flat grey (tinted in game)
  TrashUI/Media/CrescentRight.tga  mirror image of the left one
  TrashUI/CrescentShape.lua        geometry the addon needs to fill the shape

The crescent is a curved blade: an arc of a circle from a sharp point at the bottom, widening
upward to full width, and cut off at the top by a straight vertical edge. It is one flat shade;
the game multiplies the bar colour into it.

It is filled by stacking horizontal bands, each a StatusBar clipped to its band. bandY lists the
height (as a fraction of the texture, from the bottom) of the arc's centerline at evenly spaced
points along the arc, so each band covers an equal share of the value.

Usage: python Tools/gen_crescent.py   (needs Pillow)
"""
import math
import os

from PIL import Image, ImageDraw

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "TrashUI")

WIDTH, HEIGHT = 256, 512      # design size: all px values below are in this space
OUT_WIDTH, OUT_HEIGHT = 128, 256  # saved texture size (power of two). Close to the on-screen
                              # size (/tui crescents preview prints it), so the game barely
                              # rescales it: downscaling is done here with a quality filter
SUPERSAMPLE = 4
STEPS = 600
BANDS = 32                    # number of fill bands (bandY has BANDS + 1 entries)

# Shape. t runs 0 (bottom point) to 1 (the top end of the inner edge).
RADIUS = 256                  # centerline radius, design px
THICKNESS = 70                # full width, design px
PEAK = 0.90                   # the blade reaches full width here and keeps it to the top
GROW_POWER = 2.5              # widening from the point, sin(x * pi/2) ** GROW_POWER: higher =
                              # sharper, thinner taper
ANGLE_POINT = 235.0           # degrees, the bottom point (bottom left of the circle)
ANGLE_END = 128.0             # degrees, the top end of the inner edge. The top edge is a
                              # vertical line through this point; the outer edge runs on
                              # until it meets that line.

# Brightness of the single flat shade. The game multiplies the bar colour into the texture,
# so 1.0 is the full bar colour and lower values darken it.
SHADE = 0.78


def angle_at(t):
    return ANGLE_POINT + (ANGLE_END - ANGLE_POINT) * t


def arc(cx, cy, t):
    a = math.radians(angle_at(t))
    return a, cx + RADIUS * math.cos(a), cy - RADIUS * math.sin(a)


def radii(t):
    """Inner and outer edge radius at arc fraction t: centered on the arc, widening from the
    point and levelling off at full width at PEAK."""
    x = min(t / PEAK, 1.0)
    width = THICKNESS * math.sin(x * math.pi / 2) ** GROW_POWER
    return RADIUS - width / 2, RADIUS + width / 2


def outline(cx, cy):
    def point(angle_deg, r):
        a = math.radians(angle_deg)
        return (cx + r * math.cos(a), cy - r * math.sin(a))

    r_in, r_out = radii(1.0)
    inner_corner = point(ANGLE_END, r_in)
    # The outer edge (full width) runs on until it reaches the vertical through the inner
    # corner; that is where the top edge starts.
    a_outer = math.degrees(math.acos((inner_corner[0] - cx) / r_out))

    outer = [point(angle_at(i / STEPS), radii(i / STEPS)[1]) for i in range(STEPS + 1)]
    for k in range(1, 61):
        outer.append(point(ANGLE_END + (a_outer - ANGLE_END) * k / 60, r_out))
    inner = [point(angle_at(i / STEPS), radii(i / STEPS)[0]) for i in range(STEPS, -1, -1)]
    return outer + inner  # inner starts at inner_corner: the closing segment is the top edge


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
    alpha = big.resize((OUT_WIDTH, OUT_HEIGHT), Image.LANCZOS)

    gray = Image.new("L", (OUT_WIDTH, OUT_HEIGHT), int(round(255 * SHADE)))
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
        f"    width = {OUT_WIDTH}, height = {OUT_HEIGHT},",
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
