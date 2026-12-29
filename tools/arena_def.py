"""
arena_def.py — the baseplate + the level, defined once.

Consumed by:
  * tools/build_place.py   -> models/*.model.json -> rojo build -> CartGame.rbxlx
  * tools/make_renders.py  -> renders/arena_*.png

The committed level contains one big baseplate, two separated launch ramps and
landings, a loop-the-loop, gameplay zones, and voxel storefront/perimeter dressing.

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
    wall=(52, 56, 64),
    white=(228, 232, 238),
    trunk=(110, 82, 58),
    leaf=(84, 134, 76),
    leaf_dark=(58, 104, 54),
    gravel=(168, 152, 120),
    mud=(96, 74, 52),
    oil=(16, 18, 24),
    boost=(80, 190, 255),
    facade=(196, 198, 204),
    sign=(226, 58, 62),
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
# Keep a wide, readable gap between the two launch lanes. At these centers the
# clear edge gap is 89.5 studs (110 - 26/2 - 15/2), rather than the old 15.5.
BIG = dict(x=-55.0, pitch=22, width=26, length=52)
SMALL = dict(x=55.0, pitch=15, width=15, length=28)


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
                      "material": "Metal", "group": "loop"})

        stripe = Part(f"LoopTop{i + 1:02d}", (width * 0.94, 0.1, chord * 0.9),
                      np.asarray((x, y, z)) + norm * (-(thick * 0.5) - 0.05),
                      rot=rot, color=COL["loop_top"])
        items.append({"name": f"LoopTop{i + 1:02d}", "part": stripe, "collide": False,
                      "material": "SmoothPlastic", "group": "loop"})
    return items


def build():
    """Returns a list of dicts: {name, part(geom.Part), can_collide, material, group}."""
    items = []

    def add(name, part, group, collide=True, material="Slate", query=False):
        items.append({"name": name, "part": part, "collide": collide,
                      "material": material, "group": group, "query": query})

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
    add("BigRamp", body, "ramp", True, "Metal")
    add("BigRampTop", stripe, "ramp", False, "SmoothPlastic")

    body, stripe, _top = ramp((SMALL["x"], 0, RAMP_Z), 0, SMALL["pitch"], SMALL["width"], SMALL["length"])
    add("SmallRamp", body, "ramp", True, "Metal")
    add("SmallRampTop", stripe, "ramp", False, "SmoothPlastic")

    # landing slopes behind each ramp (v0.7): yaw 180 = climbs toward +Z, so
    # its high edge faces the incoming flight and it descends along -Z.
    body, stripe, _top = ramp((BIG["x"], 0, -88), 180, 20, BIG["width"], 45)
    add("BigRampLanding", body, "ramp", True, "Metal")
    add("BigRampLandingTop", stripe, "ramp", False, "SmoothPlastic")
    body, stripe, _top = ramp((SMALL["x"], 0, -48), 180, 15, SMALL["width"], 24)
    add("SmallRampLanding", body, "ramp", True, "Metal")
    add("SmallRampLandingTop", stripe, "ramp", False, "SmoothPlastic")

    # ── The loop ────────────────────────────────────────────────────────────
    items.extend(loop_track())

    # painted approach strip on the ground, so the entry line is obvious
    add("LoopRun", Part("LoopRun", (9, 0.12, 96), (LOOP_X, 0.06, LOOP_Z + 50),
                        color=COL["strip"]), "strip", False, "SmoothPlastic")

    # ── gameplay zones (CartDrive overlap-scans these by name) ──────────────
    add("BoostPad1", Part("BoostPad1", (7, 0.18, 12), (LOOP_X, 0.16, -2),
                          color=COL["boost"]), "zone", False, "Neon", query=True)
    add("BoostPad2", Part("BoostPad2", (7, 0.18, 12), (LOOP_X, 0.16, -44),
                          color=COL["boost"]), "zone", False, "Neon", query=True)
    add("OilSlick", Part("OilSlick", (20, 0.12, 13), (-42, 0.14, 34),
                         color=COL["oil"]), "zone", False, "SmoothPlastic", query=True)
    add("GravelPatch", Part("GravelPatch", (28, 0.12, 16), (72, 0.13, 24),
                            color=COL["gravel"]), "zone", False, "Concrete", query=True)
    add("MudPatch", Part("MudPatch", (26, 0.12, 18), (-72, 0.13, -38),
                         color=COL["mud"]), "zone", False, "Grass", query=True)
    add("DeliveryPad", Part("DeliveryPad", (16, 0.18, 16), (0, 0.15, 112),
                            color=COL["accent"]), "zone", False, "SmoothPlastic", query=True)

    # ── perimeter walls at +-200 (the playfield boundary) ───────────────────
    B = 200.0
    for nm, size, pos in (
        ("WallN", (2 * B + 4, 12, 3), (0, 6, -B)),
        ("WallS", (2 * B + 4, 12, 3), (0, 6, B)),
        ("WallE", (3, 12, 2 * B + 4), (B, 6, 0)),
        ("WallW", (3, 12, 2 * B + 4), (-B, 6, 0)),
    ):
        add(nm, Part(nm, size, pos, color=COL["wall"]), "walls", True, "Concrete")
        stripe_size = (size[0] + 0.2, 0.5, size[2] + 0.2)
        add(nm + "Top", Part(nm + "Top", stripe_size, (pos[0], 12.3, pos[2]),
                             color=COL["accent"]), "walls", False, "SmoothPlastic")

    # ── storefront backdrop with a block-letter CART sign ────────────────────
    add("Storefront", Part("Storefront", (130, 22, 4), (0, 11, 145),
                           color=COL["facade"]), "dressing", True, "Concrete")
    add("StorefrontRoof", Part("StorefrontRoof", (134, 2, 6), (0, 23, 145),
                               color=COL["pad"]), "dressing", True, "Concrete")
    add("SignBoard", Part("SignBoard", (64, 7, 1), (0, 18, 142),
                          color=COL["sign"]), "dressing", False, "SmoothPlastic")
    _letters = {
        "C": ("###", "#..", "#..", "#..", "###"),
        "A": (".#.", "#.#", "###", "#.#", "#.#"),
        "R": ("##.", "#.#", "##.", "#.#", "#.#"),
        "T": ("###", ".#.", ".#.", ".#.", ".#."),
    }
    _px, _py, _step = 1.15, 1.15, 1.35
    _start_x = -((4 * 3 + 3) * _step) / 2 + _step / 2
    for li, ch in enumerate("CART"):
        for row, line in enumerate(_letters[ch]):
            for col, cell in enumerate(line):
                if cell == "#":
                    lx = _start_x + (li * 4 + col) * _step
                    ly = 21.2 - row * _step
                    add(f"Sign_{ch}{row}{col}", Part(f"Sign_{ch}{row}{col}",
                        (_px, _py, 0.5), (lx, ly, 141.2), color=COL["white"]),
                        "dressing", False, "Neon")

    # bollards in front of the storefront
    for i in range(9):
        x = -54 + i * 13.5
        add(f"Bollard{i+1}", Part(f"Bollard{i+1}", (1.1, 3.2, 1.1), (x, 1.6, 133),
                                  color=COL["accent"]), "dressing", True, "SmoothPlastic")

    # parking bay lines, west and east of the plaza
    for xi in range(7):
        add(f"ParkingLineW{xi+1}", Part(f"ParkingLineW{xi+1}", (0.7, 0.12, 20),
            (-112 + xi * 12, 0.06, 92), color=COL["white"]), "dressing", False, "SmoothPlastic")
        add(f"ParkingLineE{xi+1}", Part(f"ParkingLineE{xi+1}", (0.7, 0.12, 20),
            (52 + xi * 12, 0.06, 92), color=COL["white"]), "dressing", False, "SmoothPlastic")

    # lamp posts (emissive heads; daylight scene, no point lights)
    def lamp(x, z):
        toward = -1.0 if x > 0 else 1.0
        add(f"LampPole{x}_{z}", Part(f"LampPole{x}_{z}", (0.8, 16, 0.8), (x, 8, z),
                                     color=COL["pad"]), "dressing", True, "Metal")
        add(f"LampArm{x}_{z}", Part(f"LampArm{x}_{z}", (6, 0.6, 0.6),
            (x + toward * 3, 15.7, z), color=COL["pad"]), "dressing", False, "Metal")
        add(f"LampHead{x}_{z}", Part(f"LampHead{x}_{z}", (2.2, 0.5, 1.1),
            (x + toward * 5.8, 15.3, z), color=COL["white"]), "dressing", False, "Neon")
    for lx, lz in ((-70, -40), (70, -40), (-70, 60), (70, 60), (-110, 0), (110, 0)):
        lamp(lx, lz)

    # voxel trees in the corners
    def tree(x, z, sc=1.0):
        add(f"Trunk{x}_{z}", Part(f"Trunk{x}_{z}", (1.2 * sc, 7 * sc, 1.2 * sc),
            (x, 3.5 * sc, z), color=COL["trunk"]), "dressing", True, "Wood")
        for j, (ss, yy) in enumerate(((7, 9.5), (5.5, 12.5), (3.5, 15.0))):
            add(f"Leaves{x}_{z}_{j}", Part(f"Leaves{x}_{z}_{j}",
                (ss * sc, 3.4 * sc, ss * sc), (x, yy * sc, z),
                rot=rot_y(math.radians(45 if j % 2 else 12)),
                color=COL["leaf"] if j % 2 == 0 else COL["leaf_dark"]),
                "dressing", True, "Grass")
    for tx, tz, ts in ((-150, -130, 1.2), (150, -130, 1.0), (-150, 130, 1.0),
                       (150, 130, 1.25), (-160, 20, 0.9), (160, 20, 1.1)):
        tree(tx, tz, ts)

    return items


if __name__ == "__main__":
    items = build()
    print(f"{len(items)} parts")
    for it in items:
        p = it["part"]
        print(f"  {it['name']:18s} size {np.round(p.size, 1)} pos {np.round(p.pos, 1)}")
