import os, sys
from pathlib import Path
# The glass-icon builder (the `create-glass-icon` skill); point GLASS_ICON_LIB at its scripts/ folder.
sys.path.insert(0, os.environ.get("GLASS_ICON_LIB", str(Path.home() / ".claude/skills/create-glass-icon/scripts")))
from glass_icon import build_svg, PALETTE, rounded_rect, circle, bubble

OUT = str(Path(__file__).parent)
W = 'stroke="#FFFFFF" stroke-linecap="round" stroke-linejoin="round" fill="none"'

def ear_body(dx=0, dy=0):
    """A side-view ear: round helix on top, lobe at the bottom, flat side towards the head (left)."""
    p = [(150, 214), (150, 118, 222, 52, 308, 52), (392, 52, 450, 120, 450, 204),
         (450, 268, 418, 302, 386, 332), (356, 360, 348, 384, 340, 412),
         (330, 448, 300, 466, 262, 466), (222, 466, 196, 440, 194, 404),
         (190, 330, 150, 300, 150, 214)]
    x, y = p[0]
    d = f"M{x+dx} {y+dy}"
    for c in p[1:]:
        d += "C" + " ".join(f"{c[i]+dx} {c[i+1]+dy}" for i in range(0, 6, 2))
    return d + "Z"

def ear_lines(dx=0, dy=0, sw=24):
    """White helix curl + tragus inside the ear body."""
    d = (f"M{232+dx} {226+dy}C{232+dx} {160+dy} {268+dx} {120+dy} {312+dx} {120+dy}"
         f"C{356+dx} {120+dy} {390+dx} {156+dy} {390+dx} {202+dy}C{390+dx} {246+dy} {358+dx} {266+dy} {344+dx} {294+dy}"
         f"M{280+dx} {244+dy}C{280+dx} {212+dy} {298+dx} {194+dy} {318+dx} {194+dy}")
    return f'<path d="{d}" {W} stroke-width="{sw}"/>'

def ear_glyph(cx, cy, s=1.0, sw=24):
    """A white stroked ear for the glass badge, centred on (cx, cy)."""
    def P(x, y): return f"{cx + x*s} {cy + y*s}"
    d = (f"M{P(-46,-6)}C{P(-46,-56)} {P(-12,-84)} {P(22,-84)}C{P(60,-84)} {P(88,-56)} {P(88,-18)}"
         f"C{P(88,16)} {P(62,32)} {P(52,54)}C{P(44,74)} {P(28,88)} {P(6,88)}"
         f"M{P(-8,-8)}C{P(-8,-34)} {P(8,-48)} {P(26,-48)}C{P(44,-48)} {P(56,-34)} {P(54,-14)}")
    return f'<g filter="url(#glyphShadow)"><path d="{d}" {W} stroke-width="{sw}"/></g>'

# A: context + action — a solid ear, a glass transcript bubble over its lower-right corner.
def variant_a():
    colors, shadow = PALETTE["violet"]
    dx, dy = -70, -16
    bx0, by0, bx1, by1 = 236, 262, 468, 452
    lines = (f'<g filter="url(#glyphShadow)"><path d="M{bx0+48} {by0+62}H{bx1-48}M{bx0+48} {by0+112}H{bx1-82}" '
             f'{W} stroke-width="24"/></g>')
    return {"back": {"d": ear_body(dx, dy), "colors": colors}, "under": ear_lines(dx, dy),
            "front": {"d": bubble(bx0, by0, bx1, by1, 56, tail="br")}, "glass": "clear",
            "shadow": shadow, "content": lines}

# B: context + action — a solid sound wave, a glass badge with a white ear over its corner.
def variant_b():
    colors, shadow = PALETTE["teal"]
    bars = [(64, 200, 112), (128, 132, 248), (192, 76, 360), (256, 140, 232), (320, 186, 140)]
    d = "".join(rounded_rect(x, y, 48, h, 24) for x, y, h in bars)
    cx, cy, r = 340, 336, 128
    return {"back": {"d": d, "colors": colors}, "front": {"d": circle(cx, cy, r)}, "glass": "clear",
            "shadow": shadow, "content": ear_glyph(cx - 14, cy, 0.95)}

open(f"{OUT}/earshot-a-ear-transcript-glass.svg", "w").write(build_svg(variant_a()))
open(f"{OUT}/earshot-b-wave-ear-glass.svg", "w").write(build_svg(variant_b()))
print("ok")
