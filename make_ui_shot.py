#!/usr/bin/env python3
"""
make_ui_shot.py — draws the touch layout exactly where TouchControls.client.luau
puts it, so you can see the phone UI without a phone.

Writes renders/touch_layout.png
"""
import pathlib

from PIL import Image, ImageDraw, ImageFont

OUT = pathlib.Path(__file__).parent.parent / "docs" / "renders"
OUT.mkdir(parents=True, exist_ok=True)

W, H = 900, 420          # landscape phone-ish canvas
SCALE = 1.0

COL = {
    "bg": (12, 14, 19),
    "screen": (28, 32, 41),
    "base": (16, 18, 24),
    "ink": (240, 244, 250),
    "accent": (226, 58, 62),
    "drift": (232, 150, 40),
    "boost": (64, 172, 240),
    "muted": (74, 80, 92),
    "dim": (120, 132, 150),
}


def font(px):
    try:
        return ImageFont.load_default(size=px)
    except Exception:
        return ImageFont.load_default()


img = Image.new("RGB", (W + 60, H + 110), COL["bg"])
d = ImageDraw.Draw(img)

# phone body
d.rounded_rectangle([30, 62, 30 + W, 62 + H], radius=34, fill=COL["screen"], outline=(60, 66, 78), width=2)
d.rounded_rectangle([46, 76, 30 + W - 16, 62 + H - 14], radius=24, outline=(44, 48, 58), width=1)

# a hint of the game behind the UI
for i in range(14):
    y = 90 + i * 22
    d.line([(60, y), (W + 12, y)], fill=(34, 38, 47), width=1)
d.text((70, 84), "arena (behind the UI)", fill=(70, 78, 92), font=font(15))


def circle(cx, cy, r, fill, label, sub=None, text_col=None):
    d.ellipse([cx - r, cy - r, cx + r, cy + r], fill=fill, outline=(255, 255, 255, 30), width=1)
    f = font(int(r * 0.42) if len(label) > 4 else int(r * 0.5))
    tw = d.textlength(label, font=f)
    d.text((cx - tw / 2, cy - r * 0.22), label, fill=text_col or COL["ink"], font=f)
    if sub:
        fs = font(13)
        tw2 = d.textlength(sub, font=fs)
        d.text((cx - tw2 / 2, cy + r * 0.45), sub, fill=COL["dim"], font=fs)


L, B = 30, 62 + H  # screen left / bottom in canvas space

# steer joystick: AnchorPoint(0,1) Position(0,26) Size 156x156
stick_r = 78
sx = L + 26 + stick_r
sy = B - 26 - stick_r
d.ellipse([sx - stick_r, sy - stick_r, sx + stick_r, sy + stick_r], fill=COL["base"], outline=(70, 78, 92), width=2)
circle(sx, sy, 32, (230, 236, 244), "", None)
d.text((sx - 16, sy - 9), "<  >", fill=(30, 34, 42), font=font(18))
d.text((sx - 24, sy + stick_r + 12), "STEER", fill=COL["dim"], font=font(15))

# right-hand cluster, anchored bottom-right
rx = L + W - 26
by = B - 26


def btn(x_right, y_bottom, size, fill, label, sub=None):
    cx = x_right - size / 2
    cy = y_bottom - size / 2
    circle(cx, cy, size / 2, fill, label, sub)


btn(rx, by, 116, COL["accent"], "PUSH", "throttle")
btn(rx - 126, by, 82, COL["muted"], "BRAKE")
btn(rx, by - 126, 82, COL["drift"], "DRIFT")
btn(rx, by - 218, 68, COL["boost"], "BOOST")

# reset: AnchorPoint(0,0) Position(0,18, 0,16) 66x66
reset_cx = L + 18 + 33
reset_cy = 62 + 16 + 33
circle(reset_cx, reset_cy, 33, COL["muted"], "RESET")

# HUD mock (score / drift meter / heat)
d.text((L + W / 2 - 40, 74), "1,240", fill=COL["ink"], font=font(40))
d.text((L + W / 2 - 16, 122), "x2.6", fill=COL["accent"], font=font(18))
d.rounded_rectangle([L + W / 2 - 120, 150, L + W / 2 + 120, 158], radius=4, fill=(0, 0, 0))
d.rounded_rectangle([L + W / 2 - 120, 150, L + W / 2 - 40, 158], radius=4, fill=COL["accent"])
d.rounded_rectangle([L + W / 2 - 120, 166, L + W / 2 + 120, 172], radius=3, fill=(0, 0, 0))
d.rounded_rectangle([L + W / 2 - 120, 166, L + W / 2 - 60, 172], radius=3, fill=COL["boost"])

d.text((34, 18), "Touch layout - exactly where TouchControls.client.luau puts it",
       fill=COL["ink"], font=font(24))
d.text((36, 44), "left thumb steers, right thumb pushes; BOOST fires the roof afterburner",
       fill=COL["dim"], font=font(16))

img.save(OUT / "touch_layout.png")
print("wrote renders/touch_layout.png", img.size)
