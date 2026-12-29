"""
arena_def.py — the baseplate + the level, defined once.

Consumed by:
  * tools/build_place.py   -> models/*.model.json -> rojo build -> CartGame.rbxlx
  * tools/make_renders.py  -> renders/arena_*.png

The level is deliberately tiny: one big baseplate, two ramps side by side, and
one loop-the-loop. Nothing else.

RAMP CONVENTION
  A ramp is its LOW EDGE (ground level) + a travel yaw + a pitch. The slab runs
  up along the travel direction.
      yaw 0    -> climbs toward -Z (the cart's forward)
      yaw 180  -> climbs toward +Z (a landing slope for a -Z flight)
"""
import math

import numpy as np

from geom import Part, rot_x, rot_y

BASE_SIZE = (1024, 20, 1024)

COL = dict(
    ground=(104, 108, 116),
    ground_dark=(84, 88, 96),
    ramp=(96, 102, 112),
    ramp_top=(140, 146, 158),
    ramp_side=(70, 75, 84),
    accent=(226, 58, 62),
    pad=(52, 56, 63),
    post=(226, 58, 62),
    loop=(88, 96, 110),
    loop_top=(226, 58, 62),
    strip=(58, 62, 70),
)

# ── the loop ────────────────────────────────────────────────────────────────
LOOP_X = 26.0         # entry line, +X of the big ramp
LOOP_Z = -78.0
LOOP_R = 8.0          # inner radius -> 16 studs tall, needs a real run-up
LOOP_WIDTH = 15.0     # the cart is ~3.4 wide now, so the track grew with it
LOOP_THICK = 0.8
LOOP_SEGS = 48
LOOP_DRIFT = 12.0     # the exit slides sideways so you don't drive back into it
LOOP_PHI0 = 3.0       # degrees left open at the bottom (entry / exit)
LOOP_PHI1 = 357.0     # smaller = the entry lip gets closer to 0 studs

# ── the two ramps ───────────────────────────────────────────────────────────
RAMP_Z = 24.0         # both low edges start on this line
BIG = dict(x=-19.0, pitch=22, width=26, length=52)
SMALL = dict(x=17.0, pitch=15, width=15, length=28)


def ramp(low, yaw_deg, pitch_deg, width, length, thickness=1.2):
    """Returns (body_part, stripe_part, top_point) in world space.

    The slab is SUNK by thickness/(2 cos pitch) so its top surface starts at
    ground level. Without that the low edge leaves a lip the chassis slab slams
    into at speed - a real bug that only shows up when you drive it.
    """
    yaw = math.radians(yaw_deg)
    pitch = math.radians(pitch_deg)
    rot = rot_y(yaw) @ rot_x(pitch)
    low = np.asarray(low, dtype=float)
    sink = thickness / (2 * math.cos(pitch))
    offsety = rot_y(yaw) @ np.array([0, math.sin(pitch) * length * 0.5, -math.cos(pitch) * length * 0.5])
    center = low + offsety - np.array([0, sink, 0])
    top = low + rot_y(yaw) @ np.array([0, math.sin(pitch) * length, -math.cos(pitch) * length]) - np.array([0, sink, 0])
    body = Part("Ramp", (width, thickness, length), center, rot=rot, color=COL["ramp"])
    stripe = Part("RampTop", (width * 0.92, 0.14, length * 0.96),
                  center + rot @ np.array([0, thickness * 0.5, 0]), rot=rot, color=COL["ramp_top"])
    return body, stripe, top


def loop_track(cx=LOOP_X, cz=LOOP_Z, radius=LOOP_R, width=LOOP_WIDTH, thick=LOOP_THICK,
               segs=LOOP_SEGS, drift=LOOP_DRIFT, phi0=LOOP_PHI0, phi1=LOOP_PHI1):
    """A driveable loop-the-loop.

    The cart enters at the bottom travelling -Z, rides the INSIDE of the ring,
    goes over the top and comes back down to the ground, exiting `drift` studs
    to +X so it does not drive straight back into its own entry.

    The inner surface is the track, so the slab centres sit at radius + thick/2
    and the lowest point of that surface is exactly y = 0. That is what makes
    the entry flush with the baseplate instead of a 20 cm wall you slam into.
    """
    items = []
    r = radius + thick * 0.5
    yc = radius          # inner surface touches the ground at phi = 0
    phi_a = math.radians(phi0)
    phi_b = math.radians(phi1)
    seg_angle = (phi_b - phi_a) / segs
    chord = 2 * r * math.sin(seg_angle * 0.5)

    for i in range(segs):
        f0 = phi_a + seg_angle * i
        fm = 0.5 * (f0 + f0 + seg_angle)
        x = cx + drift * (i + 0.5) / segs
        y = yc - r * math.cos(fm)
        z = cz - r * math.sin(fm)

        # direction of travel and the inward normal (which is "up" for the cart)
        tang = np.array([0.0, math.sin(fm), -math.cos(fm)])
        tang = tang / np.linalg.norm(tang)
        norm = np.array([0.0, math.cos(fm), math.sin(fm)])
        xax = np.cross(tang, norm)          # right-handed: local -Z is the travel dir
        rot = np.column_stack([xax, norm, -tang])

        body = Part(f"Loop{i + 1:02d}", (width, thick, chord), (x, y, z),
                    rot=rot, color=COL["loop"])
        items.append({"name": f"Loop{i + 1:02d}", "part": body, "collide": True,
                      "material": "Slate", "group": "loop"})

        stripe = Part(f"LoopTop{i + 1:02d}", (width * 0.94, 0.1, chord * 0.9),
                      np.asarray((x, y, z)) + norm * (-(thick * 0.5) - 0.05),
                      rot=rot, color=COL["loop_top"])
        items.append({"name": f"LoopTop{i + 1:02d}", "part": stripe, "collide": False,
                      "material": "SmoothPlastic", "group": "loop"})
    return items


def build():
    """Returns a list of dicts: {name, part(geom.Part), can_collide, material, group}."""
    items = []

    def add(name, part, group, collide=True, material="Slate"):
        items.append({"name": name, "part": part, "collide": collide,
                      "material": material, "group": group})

    # ── Baseplate (Roblox's own, 1024 x 20 x 1024 at y = -10) ───────────────
    add("Baseplate", Part("Baseplate", BASE_SIZE, (0, -10, 0), color=COL["ground"]),
        "ground", True, "Plastic")

    # ── Spawns ──────────────────────────────────────────────────────────────
    add("SpawnLocation", Part("SpawnLocation", (16, 1, 16), (0, 0.5, 78), color=COL["accent"]),
        "spawn", True, "Plastic")

    for i in range(6):
        x = (i - 2.5) * 17
        # flat painted plates, not kerbs: a raised pad makes the cart drop on spawn
        add(f"CartPad{i + 1}", Part(f"CartPad{i + 1}", (9, 0.12, 11), (x, 0.06, 56),
                                    color=COL["pad"]), "spawn", False, "SmoothPlastic")

    # ── Two ramps, side by side, both facing -Z (big left, small right) ─────
    body, stripe, _top = ramp((BIG["x"], 0, RAMP_Z), 0, BIG["pitch"], BIG["width"], BIG["length"])
    add("BigRamp", body, "ramp")
    add("BigRampTop", stripe, "ramp", False, "SmoothPlastic")

    body, stripe, _top = ramp((SMALL["x"], 0, RAMP_Z), 0, SMALL["pitch"], SMALL["width"], SMALL["length"])
    add("SmallRamp", body, "ramp")
    add("SmallRampTop", stripe, "ramp", False, "SmoothPlastic")

    # ── The loop ────────────────────────────────────────────────────────────
    items.extend(loop_track())

    # painted approach strip on the ground, so the entry line is obvious
    add("LoopRun", Part("LoopRun", (9, 0.12, 96), (LOOP_X, 0.06, LOOP_Z + 50),
                        color=COL["strip"]), "strip", False, "SmoothPlastic")

    return items


if __name__ == "__main__":
    items = build()
    print(f"{len(items)} parts")
    for it in items:
        p = it["part"]
        print(f"  {it['name']:18s} size {np.round(p.size, 1)} pos {np.round(p.pos, 1)}")
