#!/usr/bin/env python3
"""Render the Earmark app icon at 1024x1024.

A cream page with a turned-down top-right corner (an "earmark") holding
an orange audio waveform across its center. Deep warm charcoal
background to match the Obsidian theme.
"""
from PIL import Image, ImageDraw, ImageFilter
from pathlib import Path
import math

SIZE = 1024
OUT = Path(__file__).resolve().parent.parent / "AudiobookShelf/Assets.xcassets/AppIcon.appiconset/icon-1024.png"

# Palette
BG_NEAR = (36, 26, 20)       # warm near-center
BG_FAR = (10, 7, 6)          # near-black corners
PAGE = (246, 237, 222)       # warm cream
PAGE_EDGE = (212, 196, 170)  # subtle page edge shadow
FOLD_UNDER = (244, 166, 76)  # warm highlight under the fold
ACCENT = (232, 145, 58)      # signature orange #E8913A
ACCENT_DEEP = (176, 94, 26)  # deeper orange for the flap shading


def radial_background() -> Image.Image:
    img = Image.new("RGB", (SIZE, SIZE), BG_FAR)
    cx, cy = SIZE * 0.42, SIZE * 0.35
    max_r = SIZE * 0.85
    px = img.load()
    for y in range(SIZE):
        for x in range(SIZE):
            dx, dy = x - cx, y - cy
            d = min(1.0, math.sqrt(dx * dx + dy * dy) / max_r)
            # Smooth falloff
            t = d * d * (3 - 2 * d)
            r = int(BG_NEAR[0] * (1 - t) + BG_FAR[0] * t)
            g = int(BG_NEAR[1] * (1 - t) + BG_FAR[1] * t)
            b = int(BG_NEAR[2] * (1 - t) + BG_FAR[2] * t)
            px[x, y] = (r, g, b)
    return img


def draw_page(base: Image.Image):
    # Page geometry
    w, h = 560, 720
    x0 = (SIZE - w) // 2
    y0 = (SIZE - h) // 2 + 20
    x1, y1 = x0 + w, y0 + h
    radius = 56
    fold = 170  # size of the dog-ear

    # Drop shadow under the page
    shadow = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    sd = ImageDraw.Draw(shadow)
    sd.rounded_rectangle(
        [x0 - 6, y0 + 24, x1 + 6, y1 + 40],
        radius=radius + 8,
        fill=(0, 0, 0, 130),
    )
    base.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(26)))

    # The page: a rounded rect in cream, with the top-right corner cut
    # so the page surface ends along the fold crease.
    page_layer = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    pd = ImageDraw.Draw(page_layer)
    pd.rounded_rectangle([x0, y0, x1, y1], radius=radius, fill=PAGE + (255,))

    # Cut the top-right corner by painting that triangular slice with a
    # "cutter" that's transparent. We mask it by rebuilding the page
    # with a polygon that excludes the top-right corner instead.
    page_mask = Image.new("L", (SIZE, SIZE), 0)
    mdraw = ImageDraw.Draw(page_mask)
    mdraw.rounded_rectangle([x0, y0, x1, y1], radius=radius, fill=255)
    # Zero-out the top-right triangle on the mask.
    mdraw.polygon(
        [(x1 - fold, y0 - 2), (x1 + 4, y0 - 2), (x1 + 4, y0 + fold)],
        fill=0,
    )
    cut_page = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    cut_page.paste(page_layer, (0, 0), page_mask)
    base.alpha_composite(cut_page)

    # The space where the corner was folded away shows the "under"
    # surface — a warm orange triangle filling the cut region, bounded
    # by the page's rounded corner.
    under_layer = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    ud = ImageDraw.Draw(under_layer)
    ud.polygon(
        [(x1 - fold, y0), (x1, y0), (x1, y0 + fold)],
        fill=FOLD_UNDER + (255,),
    )
    # Clip to the page's rounded corner mask so the corner stays rounded.
    round_only = Image.new("L", (SIZE, SIZE), 0)
    ImageDraw.Draw(round_only).rounded_rectangle(
        [x0, y0, x1, y1], radius=radius, fill=255
    )
    under_clipped = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    under_clipped.paste(under_layer, (0, 0), round_only)
    base.alpha_composite(under_clipped)

    # The flap — the back of the folded-down corner, drawn as a
    # triangle with two shading passes so it reads as a distinct layer.
    flap_tri = [(x1 - fold, y0), (x1, y0 + fold), (x1 - fold, y0 + fold)]

    # Drop shadow beneath the flap
    flap_shadow = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    fsd = ImageDraw.Draw(flap_shadow)
    fsd.polygon(
        [(p[0] - 6, p[1] + 14) for p in flap_tri],
        fill=(0, 0, 0, 130),
    )
    base.alpha_composite(flap_shadow.filter(ImageFilter.GaussianBlur(10)))

    # The flap itself in accent orange
    flap = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    fd = ImageDraw.Draw(flap)
    fd.polygon(flap_tri, fill=ACCENT + (255,))
    # Shading on the crease side to hint at folded-page depth
    crease_tri = [
        flap_tri[0],
        flap_tri[2],
        (flap_tri[0][0] + fold * 0.25, flap_tri[2][1]),
    ]
    fd.polygon(crease_tri, fill=ACCENT_DEEP + (180,))
    base.alpha_composite(flap)

    return (x0, y0, x1, y1)


def draw_waveform(base: Image.Image, page_box):
    x0, y0, x1, y1 = page_box
    cx = (x0 + x1) / 2
    cy = (y0 + y1) / 2 + 20

    bar_count = 9
    bar_width = 30
    bar_gap = 22
    total_w = bar_count * bar_width + (bar_count - 1) * bar_gap
    start_x = cx - total_w / 2

    envelope = [0.40, 0.70, 0.52, 0.88, 1.00, 0.80, 0.62, 0.46, 0.32]
    max_height = 300

    wave = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    wd = ImageDraw.Draw(wave)
    for i, amp in enumerate(envelope):
        h = max_height * amp
        x = start_x + i * (bar_width + bar_gap)
        y_top = cy - h / 2
        y_bot = cy + h / 2
        wd.rounded_rectangle(
            [x, y_top, x + bar_width, y_bot],
            radius=bar_width / 2,
            fill=ACCENT + (255,),
        )
    base.alpha_composite(wave)


def main():
    bg = radial_background().convert("RGBA")
    page_box = draw_page(bg)
    draw_waveform(bg, page_box)

    OUT.parent.mkdir(parents=True, exist_ok=True)
    bg.convert("RGB").save(OUT, "PNG")
    print(f"wrote {OUT}")


if __name__ == "__main__":
    main()
