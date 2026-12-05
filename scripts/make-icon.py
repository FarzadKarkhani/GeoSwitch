#!/usr/bin/env python3
"""Draws the GeoSwitch app icon (a toggle switch whose knob is a globe) to Resources/AppIcon.png (1024 x 1024).

    python3 scripts/make-icon.py            # needs Pillow; the build uses the committed PNG, not this script
"""
import math
from pathlib import Path
from PIL import Image, ImageDraw, ImageFilter

S = 4                      # supersampling
N = 1024 * S
OUT = Path(__file__).resolve().parent.parent / "Resources" / "AppIcon.png"


def px(v):
    return int(round(v * S))


def squircle_mask(size, n=5.0):
    """Apple-style continuous-corner square (superellipse), size in final pixels."""
    m = Image.new("L", (N, N), 0)
    d = ImageDraw.Draw(m)
    c, r = N / 2, px(size) / 2
    pts = []
    for i in range(720):
        t = i / 720 * 2 * math.pi
        cs, sn = math.cos(t), math.sin(t)
        x = c + r * math.copysign(abs(cs) ** (2 / n), cs)
        y = c + r * math.copysign(abs(sn) ** (2 / n), sn)
        pts.append((x, y))
    d.polygon(pts, fill=255)
    return m


def gradient(c1, c2):
    g = Image.new("RGB", (N, N))
    d = ImageDraw.Draw(g)
    for i in range(N * 2):
        t = i / (N * 2 - 1)
        col = tuple(int(c1[k] + (c2[k] - c1[k]) * t) for k in range(3))
        d.line([(i, 0), (0, i)], fill=col, width=2)
    return g


img = Image.new("RGBA", (N, N), (0, 0, 0, 0))

# Background: blue to indigo squircle with a soft shadow underneath.
mask = squircle_mask(824)
shadow = Image.new("RGBA", (N, N), (0, 0, 0, 0))
shadow.paste((10, 14, 50, 120), (0, px(14)), mask)
img = Image.alpha_composite(img, shadow.filter(ImageFilter.GaussianBlur(px(18))))
bg = gradient((46, 134, 255), (88, 62, 224)).convert("RGBA")
bg.putalpha(mask)
img = Image.alpha_composite(img, bg)

# Switch track.
cx, cy = 512, 512
tw, th = 600, 300
track = Image.new("RGBA", (N, N), (0, 0, 0, 0))
ImageDraw.Draw(track).rounded_rectangle([px(cx - tw / 2), px(cy - th / 2), px(cx + tw / 2), px(cy + th / 2)],
                                        radius=px(th / 2), fill=(255, 255, 255, 70))
img = Image.alpha_composite(img, track)

# Knob: a globe, on the right ("on").
kd = 252
kx, ky = cx + tw / 2 - th / 2, cy
kshadow = Image.new("RGBA", (N, N), (0, 0, 0, 0))
ImageDraw.Draw(kshadow).ellipse([px(kx - kd / 2), px(ky - kd / 2 + 12), px(kx + kd / 2), px(ky + kd / 2 + 12)], fill=(20, 20, 90, 110))
img = Image.alpha_composite(img, kshadow.filter(ImageFilter.GaussianBlur(px(10))))

knob = Image.new("RGBA", (N, N), (0, 0, 0, 0))
kd_ = ImageDraw.Draw(knob)
kd_.ellipse([px(kx - kd / 2), px(ky - kd / 2), px(kx + kd / 2), px(ky + kd / 2)], fill=(255, 255, 255, 255))

ink = (52, 92, 232, 255)
lw = px(9)
r = kd / 2 - 20                      # globe radius, inside the knob
box = [px(kx - r), px(ky - r), px(kx + r), px(ky + r)]
kd_.ellipse(box, outline=ink, width=lw)                                   # outline
kd_.ellipse([px(kx - r * 0.46), px(ky - r), px(kx + r * 0.46), px(ky + r)], outline=ink, width=lw)   # meridian
kd_.line([(px(kx), px(ky - r)), (px(kx), px(ky + r))], fill=ink, width=lw)                           # central meridian
kd_.line([(px(kx - r), px(ky)), (px(kx + r), px(ky))], fill=ink, width=lw)                           # equator
for off in (-0.52, 0.52):                                                  # two parallels
    half = math.sqrt(1 - off * off) * r
    y = ky + off * r
    kd_.line([(px(kx - half), px(y)), (px(kx + half), px(y))], fill=ink, width=lw)
img = Image.alpha_composite(img, knob)

# Left end of the track: a small dot, like the "off" end of a switch.
dot = Image.new("RGBA", (N, N), (0, 0, 0, 0))
dx = cx - tw / 2 + th / 2
ImageDraw.Draw(dot).ellipse([px(dx - 26), px(cy - 26), px(dx + 26), px(cy + 26)], fill=(255, 255, 255, 150))
img = Image.alpha_composite(img, dot)

OUT.parent.mkdir(parents=True, exist_ok=True)
img.resize((1024, 1024), Image.LANCZOS).save(OUT)
print("wrote", OUT)
