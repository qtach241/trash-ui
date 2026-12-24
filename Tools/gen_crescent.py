"""Generate the crescent bar textures and their shape data for TrashUI.

Writes:
  TrashUI/Media/CrescentLeft.tga   crescent, alpha = shape, one flat grey (tinted in game)
  TrashUI/Media/CrescentRight.tga  mirror image of the left one
  TrashUI/CrescentShape.lua        geometry the addon needs to fill the shape

The crescent is a curved blade: an arc of a circle from a sharp point at the bottom, widening
upward to full width, and cut off at the top by a straight horizontal edge (parallel to the
fill line, so a full bar finishes flush against it). It is one flat shade; the game multiplies
the bar colour into it.

It is filled by stacking horizontal bands, each a StatusBar clipped to its band. bandY lists the
band boundary heights (fractions of the texture, from the bottom); each band covers an equal
share of the value. With BAND_MODE "height" (the default) they are evenly spaced from the
shape's bottom to its top, so the fill line's height is the value, like a thermometer. "area"
gives every band the same area (it overstates low values: the fill races up the thin part) and
"arc" spaces them evenly along the arc's centerline.

Usage: python Tools/gen_crescent.py   (needs Pillow)
"""
import math
import os

from PIL import Image, ImageDraw, ImageFilter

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
GROW_POWER = 1.2              # widening from the point, sin(x * pi/2) ** GROW_POWER: higher =
                              # sharper, thinner taper
ANGLE_POINT = 235.0           # degrees, the bottom point (bottom left of the circle)
ANGLE_END = 118.0             # degrees, the top end of the inner edge. The top edge is a
                              # horizontal line through this point; the outer edge stops
                              # where it reaches that height.

# Brightness of the single flat shade. The game multiplies the bar colour into the texture,
# so 1.0 is the full bar colour and lower values darken it.
SHADE = 0.78

# Edge softness, in pixels of the saved texture (about screen pixels): the outline fades out
# over this distance instead of one pixel. A hard, flat, saturated edge shows its pixel
# staircase; a slight feather hides it. 0 = plain antialiasing only.
FEATHER = 1.0

# How values map onto the shape:
#   "height" = the fill line rises evenly from the shape's bottom to its top (20% = the lowest
#              fifth of its height); reads like a thermometer
#   "area"   = equal area per band (20% fills 20% of the crescent, which reaches halfway up)
#   "arc"    = equal arc length per band
BAND_MODE = "height"

# Where the percentage label goes: centered across the blade, this far below the top edge
# (design px, measured to the label's center).
LABEL_DEPTH = 26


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


def area_bands(mask):
    """Band boundary heights (fractions from the bottom) that split the shape in mask into
    BANDS parts of equal area, counting the mask row by row from the bottom."""
    w, h = mask.size
    data = mask.tobytes()
    rows = [sum(data[y * w:(y + 1) * w]) for y in range(h)][::-1]  # bottom row first
    total = sum(rows)
    # First and last band end exactly at the shape's bottom and top: past them are only empty
    # margin rows, which would make the fill seem to stall at the ends.
    filled = [y for y, row in enumerate(rows) if row]
    result, cum, k = [filled[0] / h], 0, 1
    for y, row in enumerate(rows):
        while k < BANDS and row and cum + row >= total * k / BANDS:
            result.append((y + (total * k / BANDS - cum) / row) / h)
            k += 1
        cum += row
    result.append((filled[-1] + 1) / h)
    return result


def label_position(mask):
    """Label center as fractions of the texture (x from the left, y from the bottom): the
    middle of the blade LABEL_DEPTH below the top edge."""
    w, h = mask.size
    data = mask.tobytes()
    top = next(y for y in range(h) if any(data[y * w:(y + 1) * w]))
    row = top + int(LABEL_DEPTH * h / HEIGHT)
    filled = [x for x in range(w) if data[row * w + x] > 127]
    return (filled[0] + filled[-1] + 1) / 2 / w, 1 - (row + 0.5) / h


def shape_extent(mask):
    """Bottom and top of the shape in mask, as fractions of the height from the bottom."""
    w, h = mask.size
    data = mask.tobytes()
    filled = [y for y in range(h) if any(data[(h - 1 - y) * w:(h - y) * w])]  # bottom row first
    return filled[0] / h, (filled[-1] + 1) / h


def arc_bands(cx, cy):
    """Band boundary heights evenly spaced along the arc's centerline."""
    result = []
    for i in range(BANDS + 1):
        _, _, y = arc(cx, cy, i / BANDS)
        result.append((HEIGHT - y) / HEIGHT)
    result[0], result[-1] = 0.0, 1.0  # first band from the very bottom, last to the very top
    return result


def outline(cx, cy):
    def point(angle_deg, r):
        a = math.radians(angle_deg)
        return (cx + r * math.cos(a), cy - r * math.sin(a))

    # The top edge is horizontal, at the height of the inner edge's end.
    top_y = point(ANGLE_END, radii(1.0)[0])[1]

    # Outer edge, from the point up until it reaches that height.
    outer = []
    for i in range(STEPS + 1):
        t = i / STEPS
        p = point(angle_at(t), radii(t)[1])
        if p[1] < top_y:  # above the top edge (image y grows downward)
            q = outer[-1]
            f = (top_y - q[1]) / (p[1] - q[1])
            outer.append((q[0] + (p[0] - q[0]) * f, top_y))
            break
        outer.append(p)
    inner = [point(angle_at(i / STEPS), radii(i / STEPS)[0]) for i in range(STEPS, -1, -1)]
    return outer + inner  # from the outer edge's end straight across to the inner edge's end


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
    if FEATHER > 0:
        big_px_per_out_px = SUPERSAMPLE * WIDTH / OUT_WIDTH
        big = big.filter(ImageFilter.GaussianBlur(FEATHER * big_px_per_out_px / 2))
    alpha = big.resize((OUT_WIDTH, OUT_HEIGHT), Image.LANCZOS)
    label_x, label_y = label_position(big)
    if BAND_MODE == "area":
        band_y = area_bands(big)
    elif BAND_MODE == "height":
        bottom, top = shape_extent(big)
        band_y = [bottom + (top - bottom) * i / BANDS for i in range(BANDS + 1)]
    else:
        band_y = arc_bands(cx, cy)

    gray = Image.new("L", (OUT_WIDTH, OUT_HEIGHT), int(round(255 * SHADE)))
    left = Image.merge("RGBA", (gray, gray, gray, alpha))
    media = os.path.join(ROOT, "Media")
    left.save(os.path.join(media, "CrescentLeft.tga"), compression="tga_rle")
    left.transpose(Image.FLIP_LEFT_RIGHT).save(os.path.join(media, "CrescentRight.tga"), compression="tga_rle")

    lines = [
        "local _, ns = ...",
        "",
        "-- Generated by Tools/gen_crescent.py: do not edit by hand.",
        "-- Geometry of Media/CrescentLeft.tga (CrescentRight.tga is its mirror image).",
        "--   centerX / centerY  center of the arc's circle, as fractions of the texture",
        "--                      (x from the left, y from the bottom), for the left crescent",
        "--   bandY              band boundary heights, as fractions from the bottom; each band",
        "--                      covers an equal share of the value",
        "ns.CrescentShape = {",
        f"    width = {OUT_WIDTH}, height = {OUT_HEIGHT},",
        f"    centerX = {cx / WIDTH:.5f}, centerY = {(HEIGHT - cy) / HEIGHT:.5f},",
        f"    radius = {RADIUS / HEIGHT:.5f}, -- centerline radius, as a fraction of the height",
        f"    labelX = {label_x:.5f}, labelY = {label_y:.5f}, -- percentage label center (left crescent)",
        "    bandY = {",
    ]
    for i in range(0, len(band_y), 8):
        lines.append("        " + " ".join(f"{v:.5f}," for v in band_y[i:i + 8]))
    lines += ["    },", "}", ""]
    with open(os.path.join(ROOT, "CrescentShape.lua"), "w", newline="\n") as f:
        f.write("\n".join(lines))


if __name__ == "__main__":
    main()
