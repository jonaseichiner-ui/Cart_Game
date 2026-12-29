"""
rig_def.py — the cart rig, mirrored from src/shared/CartRig.luau (v0.3).

Why a mirror: Luau can't run outside Roblox, so the renderer reimplements the
same part list. verify_against_config() parses CartConfig.luau and shouts if the
two drift apart, so the renders can't silently lie.
"""
import math
import pathlib
import re

from geom import Part, rot_x, rot_y, rot_z

# ── CartConfig.Rig, mirrored ─────────────────────────────────────────────────
R = dict(
    BasketWidth=2.1, BasketLength=3.0, BasketHeight=1.45, BasketFloorY=0.34,
    WireThickness=0.085, WireSpacing=0.36, RideHeight=0.62,
    ChassisSize=(1.6, 1.24, 2.3), WheelRadius=0.36, WheelWidth=0.22, Scale=1.5,
    WheelInset=0.22, LowerRackY=-0.18, LowerRackWidth=1.3,
    HandleY=2.02, HandleWidth=2.3,
)
C = dict(
    Basket=(214, 216, 220), BasketShade=(148, 153, 160), Frame=(66, 70, 76),
    Accent=(226, 58, 62), Tire=(36, 38, 42), Hub=(176, 181, 188), Grip=(40, 42, 48),
    Plaque=(30, 32, 37),
)
DETAIL_SCALE = {"High": 1.0, "Medium": 1.45, "Low": 0.0}
TREADS = {"High": 4, "Medium": 2, "Low": 0}
CONFIG_PATH = pathlib.Path(__file__).parent.parent / "src/shared/CartConfig.luau"


def parse_themes(config_path=CONFIG_PATH):
    """Reads CartConfig.Rig.Themes straight out of the Luau, so the palettes in
    the renders can never drift from the palettes in the game."""
    path = pathlib.Path(config_path)
    if not path.exists():
        return {}
    src = path.read_text()
    start = src.find("CartConfig.Rig.Themes")
    if start < 0:
        return {}
    end = src.find("ThemeOrder", start)
    block = src[start:end if end > 0 else len(src)]
    themes = {}
    for name, body in re.findall(r"(\w+)\s*=\s*\{(.*?)\n\t\}", block, re.S):
        pal = {}
        for key, r, g, b in re.findall(r"(\w+)\s*=\s*Color3\.fromRGB\(\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)\s*\)", body):
            pal[key] = (int(r), int(g), int(b))
        if pal:
            themes[name] = pal
    # the first match swallows the "Themes = {" key itself; it is Classic
    if "Themes" in themes and "Classic" not in themes:
        themes["Classic"] = themes.pop("Themes")
    order = re.search(r"ThemeOrder\s*=\s*\{([^}]*)\}", src)
    if order:
        names = re.findall(r'"([^"]+)"', order.group(1))
        ordered = {n: themes[n] for n in names if n in themes}
        ordered.update({k: v for k, v in themes.items() if k not in ordered})
        themes = ordered
    return themes


THEMES = parse_themes()


def verify_against_config(config_path=None):
    config_path = config_path or CONFIG_PATH
    path = pathlib.Path(config_path)
    if not path.exists():
        return ["CartConfig.luau not found, skipping verify"]
    src = path.read_text()
    problems = []
    for key, want in R.items():
        if isinstance(want, tuple):
            m = re.search(rf"{key}\s*=\s*Vector3\.new\(([^)]*)\)", src)
            got = tuple(float(v) for v in m.group(1).split(",")) if m else None
        else:
            m = re.search(rf"\b{key}\s*=\s*(-?[\d.]+)\b", src)
            got = float(m.group(1)) if m else None
        if got is None:
            problems.append(f"{key}: not found in CartConfig")
        elif isinstance(want, tuple) and any(abs(a - b) > 1e-6 for a, b in zip(want, got)):
            problems.append(f"{key}: rig_def {want} != config {got}")
        elif not isinstance(want, tuple) and abs(want - got) > 1e-6:
            problems.append(f"{key}: rig_def {want} != config {got}")
    return problems


def build_cart(detail="Medium", origin=(0.0, 0.0, 0.0), theme="Classic", include_collider=False, scale=None):
    """Returns (parts, colliders, attachments) with the cart standing on y=0."""
    global C
    default_C = C
    C = dict(default_C)
    C.update(THEMES.get(theme, {}))
    parts, colliders = [], []
    attachments = []

    half_w = R["BasketWidth"] / 2
    half_l = R["BasketLength"] / 2
    floor_y = R["BasketFloorY"]
    top_y = floor_y + R["BasketHeight"]
    t = R["WireThickness"]
    ride = R["RideHeight"]
    ox, oy, oz = origin

    S = R["Scale"] if scale is None else scale

    def P(name, size, pos, color, rot=None, **kw):
        parts.append(Part(name, tuple(v * S for v in size),
                          (pos[0] * S + ox, pos[1] * S + oy + ride * S, pos[2] * S + oz),
                          rot=rot, color=color, **kw))

    colliders.append(Part("Chassis", tuple(v * S for v in R["ChassisSize"]), (ox, oy + ride * S, oz),
                          color=(255, 90, 90), alpha=70))

    # frame
    P("RailL", (0.15, 0.17, 2.55), (-0.6, 0.05, 0), C["Frame"])
    P("RailR", (0.15, 0.17, 2.55), (0.6, 0.05, 0), C["Frame"])
    P("CrossFront", (1.35, 0.15, 0.15), (0, 0.05, -1.15), C["Frame"])
    P("CrossRear", (1.35, 0.15, 0.15), (0, 0.05, 1.15), C["Frame"])
    P("BasketPostL", (0.12, 0.32, 0.12), (-half_w + 0.15, floor_y - 0.18, 0), C["Frame"])
    P("BasketPostR", (0.12, 0.32, 0.12), (half_w - 0.15, floor_y - 0.18, 0), C["Frame"])

    solid = detail == "Low"
    spacing = R["WireSpacing"] * DETAIL_SCALE[detail]

    # lower wire rack (v0.3)
    rack_y = R["LowerRackY"]
    r_half_w = R["LowerRackWidth"] / 2
    r_half_l = 1.2
    if solid:
        P("LowerRack", (R["LowerRackWidth"], 0.06, r_half_l * 2), (0, rack_y, 0), C["BasketShade"])
    else:
        z = -r_half_l + spacing * 0.5
        while z < r_half_l - spacing * 0.4:
            P("Wire", (R["LowerRackWidth"], t, t), (0, rack_y, z), C["BasketShade"])
            z += spacing
        P("Wire", (t, t, r_half_l * 2), (-r_half_w + t * 0.5, rack_y, 0), C["BasketShade"])
        P("Wire", (t, t, r_half_l * 2), (r_half_w - t * 0.5, rack_y, 0), C["BasketShade"])
    for sx in (-1, 1):
        for sz in (-1, 1):
            P("RackPost", (0.08, 0.42, 0.08),
              (sx * (r_half_w - 0.06), rack_y + 0.2, sz * (r_half_l - 0.1)), C["Frame"])

    # floor
    if solid:
        P("BasketFloor", (R["BasketWidth"], 0.08, R["BasketLength"]), (0, floor_y, 0), C["BasketShade"])
    else:
        z = -half_l + spacing * 0.5
        while z < half_l - spacing * 0.4:
            P("Wire", (R["BasketWidth"], t, t), (0, floor_y, z), C["Basket"])
            z += spacing
        P("Wire", (t, t, R["BasketLength"]), (-half_w + t * 0.5, floor_y, 0), C["BasketShade"])
        P("Wire", (t, t, R["BasketLength"]), (half_w - t * 0.5, floor_y, 0), C["BasketShade"])

    rail_heights = [floor_y + t * 0.5, (floor_y + top_y) * 0.5, top_y - t * 0.5]

    # tapered walls (mirrors CartRig v0.7): sides slope out, front slopes fwd
    SIDE_SLOPE, FRONT_SLOPE = 0.07, 0.09

    def side_x(sx, ry):
        return sx * (half_w - t * 0.5 + SIDE_SLOPE * (ry - floor_y))

    mid_y = (floor_y + top_y) * 0.5
    for sx in (-1, 1):
        if solid:
            P("BasketSide", (0.07, R["BasketHeight"], R["BasketLength"]),
              (side_x(sx, mid_y), mid_y, 0), C["Basket"])
        else:
            tilt = rot_z(-sx * math.atan(SIDE_SLOPE))
            z = -half_l + spacing * 0.5
            while z < half_l - spacing * 0.4:
                P("Wire", (t, R["BasketHeight"], t), (side_x(sx, mid_y), mid_y, z),
                  C["Basket"], rot=tilt)
                z += spacing
            for i, ry in enumerate(rail_heights):
                rim = i == 2
                col = C["Basket"] if rim else C["BasketShade"]
                P("Wire", (t * 1.6 if rim else t, t * 1.6 if rim else t, R["BasketLength"]),
                  (side_x(sx, ry), ry, 0), col)
            for bi, zc in enumerate((-0.78, 0.78)):
                dirn = 1 if bi == 0 else -1
                by = floor_y + R["BasketHeight"] * 0.62
                P("SideBrace", (t * 0.9, R["BasketHeight"] * 0.92, t * 0.9),
                  (side_x(sx, by) + sx * 0.02, by, zc), C["BasketShade"],
                  rot=rot_x(dirn * 0.62))

    for sz in (-1, 1):
        is_front = sz < 0

        def end_z(ry, sz=sz, is_front=is_front):
            return sz * (half_l - t * 0.5 + (FRONT_SLOPE * (ry - floor_y) if is_front else 0))

        if solid:
            P("BasketEnd", (R["BasketWidth"], R["BasketHeight"], 0.07),
              (0, mid_y, end_z(mid_y)), C["Basket"])
        else:
            tilt_f = rot_x(-math.atan(FRONT_SLOPE)) if is_front else None
            x = -half_w + spacing * 0.5
            while x < half_w - spacing * 0.4:
                P("Wire", (t, R["BasketHeight"], t), (x, mid_y, end_z(mid_y)),
                  C["Basket"], rot=tilt_f)
                x += spacing
            for i, ry in enumerate(rail_heights):
                rim = i == 2
                col = C["Basket"] if rim else C["BasketShade"]
                P("Wire", (R["BasketWidth"] + (SIDE_SLOPE * R["BasketHeight"] if rim else 0),
                           t * 1.6 if rim else t, t * 1.6 if rim else t),
                  (0, ry, end_z(ry)), col)

    # front loading gate + latch (mirrors CartRig)
    if not solid:
        gate_mid_y = floor_y + R["BasketHeight"] * 0.52
        gate_z = -(half_l + 0.04 + FRONT_SLOPE * (gate_mid_y - floor_y))
        gate_tilt = rot_x(-math.atan(FRONT_SLOPE))
        for gx in (-0.58, 0.58):
            P("GatePost", (0.09, R["BasketHeight"] * 0.86, 0.09),
              (gx, gate_mid_y, gate_z), C["Frame"], rot=gate_tilt)
        P("GateMid", (1.25, 0.09, 0.09),
          (0, gate_mid_y + R["BasketHeight"] * 0.2,
           gate_z - FRONT_SLOPE * R["BasketHeight"] * 0.2), C["Frame"], rot=gate_tilt)
        P("GateLatch", (0.2, 0.13, 0.12), (0.62, gate_mid_y, gate_z - 0.03),
          C["Accent"], rot=gate_tilt)

    # rear reflectors
    for sx in (-1, 1):
        P("RearReflector" + ("L" if sx < 0 else "R"), (0.34, 0.12, 0.06),
          (sx * (half_w - 0.32), floor_y - 0.02, half_l + 0.04), C["Accent"])

    # corner posts + plastic caps
    for sx in (-1, 1):
        for sz in (-1, 1):
            P("CornerPost", (t * 2.3, R["BasketHeight"] + t, t * 2.3),
              (sx * (half_w - t), (floor_y + top_y) * 0.5, sz * (half_l - t)), C["BasketShade"])
            P("CornerCap", (0.19, 0.14, 0.19),
              (sx * (half_w - t), top_y + 0.05, sz * (half_l - t)), C["Accent"])

    # lip + bumper
    P("LipRail", (R["BasketWidth"], 0.09, 0.09),
      (0, floor_y + R["BasketHeight"] * 0.42, -half_l + t), C["BasketShade"])
    P("Bumper", (R["BasketWidth"] - 0.06, 0.14, 0.11),
      (0, floor_y - 0.16, -half_l + 0.05), C["Accent"])

    # child seat
    P("SeatFlap", (1.15, 0.09, 0.72), (0, floor_y + R["BasketHeight"] * 0.52, half_l - 0.62),
      C["Accent"], rot=rot_x(-0.244))
    P("FlapRailL", (0.07, 0.07, 0.74), (-0.6, floor_y + R["BasketHeight"] * 0.52, half_l - 0.62), C["Frame"])
    P("FlapRailR", (0.07, 0.07, 0.74), (0.6, floor_y + R["BasketHeight"] * 0.52, half_l - 0.62), C["Frame"])
    P("SeatBack", (1.1, 0.42, 0.07), (0, floor_y + R["BasketHeight"] * 0.78, half_l - 0.32), C["Accent"])

    # handle
    hy = R["HandleY"]
    P("HandlePostL", (0.13, hy - top_y + 0.06, 0.13), (-half_w + 0.12, (top_y + hy) * 0.5, half_l - 0.1), C["Frame"])
    P("HandlePostR", (0.13, hy - top_y + 0.06, 0.13), (half_w - 0.12, (top_y + hy) * 0.5, half_l - 0.1), C["Frame"])
    P("HandleBrace", (R["HandleWidth"] - 0.3, 0.09, 0.09), (0, hy - 0.26, half_l - 0.1), C["Frame"])
    P("HandleBar", (R["HandleWidth"], 0.17, 0.17), (0, hy, half_l - 0.1), C["Accent"])
    P("HandleGrip", (1.1, 0.22, 0.22), (0, hy, half_l - 0.1), C["Accent"])
    P("HandleGripL", (0.3, 0.2, 0.2), (-half_w + 0.3, hy, half_l - 0.1), C["Grip"])
    P("HandleGripR", (0.3, 0.2, 0.2), (half_w - 0.3, hy, half_l - 0.1), C["Grip"])
    for i in range(-2, 3):
        P("HandleRib", (0.09, 0.27, 0.27), (i * 0.23, hy, half_l - 0.1), C["Grip"])
    P("HandlePlate", (0.62, 0.26, 0.05), (0, hy, half_l), C["Plaque"])

    # casters: yoke -> forks + wheel (hub, treads)
    wheel_y = R["WheelRadius"] - ride
    wheel_x = half_w - R["WheelInset"]
    wheel_z = half_l - 0.42
    tread_count = TREADS[detail]
    for sx in (-1, 1):
        for sz in (-1, 1):
            suffix = ("Rear" if sz > 0 else "Front") + ("Left" if sx < 0 else "Right")
            px, pz = sx * wheel_x, sz * wheel_z
            wz = pz + 0.22  # caster trail (mirrors CartWheels.CasterTrail)
            P("CasterYoke" + suffix, (0.3, 0.09, 0.3), (px, wheel_y + 0.42, pz), C["Frame"])
            for fx in (-1, 1):
                P("CasterFork" + suffix, (0.06, 0.4, 0.18),
                  (px + fx * 0.14, wheel_y + 0.16, wz), C["Frame"])
            P("Wheel" + suffix, (R["WheelWidth"], R["WheelRadius"] * 2, R["WheelRadius"] * 2),
              (px, wheel_y, wz), C["Tire"], shape="prism", axis="x", segments=22)
            P("WheelHub" + suffix,
              (R["WheelWidth"] * 1.14, R["WheelRadius"] * 0.92, R["WheelRadius"] * 0.92),
              (px, wheel_y, wz), C["Hub"], shape="prism", axis="x", segments=22)
            P("WheelMarker" + suffix, (0.07, 0.17, 0.17),
              (px + sx * R["WheelWidth"] * 0.6, wheel_y + R["WheelRadius"] * 0.52, wz),
              C["Accent"])
            for i in range(tread_count):
                ang = (2 * 3.141592653589793 / tread_count) * i
                r = rot_x(ang)
                off = r @ [0, R["WheelRadius"] * 0.94, 0]
                P("Tread" + suffix, (R["WheelWidth"] * 1.05, 0.1, 0.2),
                  (px + off[0], wheel_y + off[1], wz + off[2]), C["Grip"], rot=r)

    def gripY(world_height):
        return (world_height - ride * S) / S

    def A(name, local, kind="mount"):
        attachments.append({"name": name, "kind": kind,
                            "pos": (local[0] * S + ox, local[1] * S + oy + ride * S, local[2] * S + oz)})

    A("Thrust", (0, 0, 0), "physics")
    A("GripPush", (0, gripY(3.15), half_l + 0.5), "coupling")
    A("GripHang", (0, gripY(2.55), half_l + 1.15), "coupling")
    A("TrailL", (-half_w + 0.05, floor_y - 0.2, wheel_z), "vfx")
    A("TrailR", (half_w - 0.05, floor_y - 0.2, wheel_z), "vfx")
    A("Mount_Handle", (0, hy + 0.14, half_l - 0.1))
    A("Mount_Front", (0, floor_y + 0.2, -half_l - 0.06))
    A("Mount_Left", (-half_w - 0.06, floor_y + 0.55, 0))
    A("Mount_Right", (half_w + 0.06, floor_y + 0.55, 0))
    A("Mount_Top", (0, top_y + 0.1, 0))
    A("Mount_Belt", (0, floor_y + 0.1, 0))

    return parts, colliders, attachments


# ── the afterburner upgrade, mirrored from CartUpgrades.attachAfterburner ────
def build_afterburner(origin=(0.0, 0.0, 0.0), flame=False):
    """Returns a list of Parts for the roof rocket. origin = world mount point."""
    ox, oy, oz = origin
    axis_z = rot_y(1.5707963)
    out = []

    S = R["Scale"]

    def P(name, size, pos, color, rot=None, **kw):
        out.append(Part(name, tuple(v * S for v in size),
                        (pos[0] * S + ox, pos[1] * S + oy, pos[2] * S + oz),
                        rot=rot, color=color, **kw))

    P("Tank", (1.2, 0.46, 0.46), (0, 0, 0), C["Frame"], rot=axis_z, shape="prism", axis="x", segments=18)
    P("Nozzle", (0.26, 0.3, 0.3), (0, 0, 0.72), C["Grip"], rot=axis_z, shape="prism", axis="x", segments=16)
    P("Cap", (0.5, 0.5, 0.14), (0, 0, -0.62), C["Accent"])
    P("FinL", (0.06, 0.34, 0.56), (-0.28, 0, 0.06), C["Accent"])
    P("FinR", (0.06, 0.34, 0.56), (0.28, 0, 0.06), C["Accent"])
    P("StrapFront", (0.58, 0.1, 0.1), (0, -0.2, -0.3), C["Grip"])
    P("StrapRear", (0.58, 0.1, 0.1), (0, -0.2, 0.3), C["Grip"])
    for i in range(5):
        P(f"HeatGauge{i + 1}", (0.36, 0.06, 0.08), (0, 0.27, -0.26 + i * 0.13),
          C["Accent"])

    if flame:
        # a stand-in for the particle plume: translucent nested prisms
        steps = [(0.02, 0.15, (255, 252, 235), 210), (0.22, 0.21, (255, 214, 130), 175),
                 (0.46, 0.24, (255, 160, 70), 130), (0.72, 0.20, (215, 110, 45), 80),
                 (0.94, 0.13, (150, 80, 50), 45)]
        for i, (dist, rad, col, alpha) in enumerate(steps):
            P(f"Plume{i}", (0.42, rad * 2, rad * 2), (0, 0, 0.9 + dist), col,
              rot=axis_z, shape="prism", axis="x", segments=14, alpha=alpha)
    return out


def build_thrusters(origin=(0.0, 0.0, 0.0), mirror=False, flame=False):
    """Drift-thruster pod, matching CartUpgrades.attachDriftThrusters().
    origin = the Mount_Left / Mount_Right attachment position; mirror negates X."""
    ox, oy, oz = origin
    sx = -1.0 if mirror else 1.0
    axis_x = rot_y(1.5707963)
    out = []

    S = R["Scale"]

    def P(name, size, pos, color, rot=None, **kw):
        out.append(Part(name, tuple(v * S for v in size),
                        (pos[0] * S * sx + ox, pos[1] * S + oy, pos[2] * S + oz),
                        rot=rot, color=color, **kw))

    # attach offset is CFrame.new(0.02, 0, 0) -> fold it into the local offsets
    P("PodBody", (0.46, 0.28, 0.28), (0.10, 0, 0), C["Frame"], rot=axis_x, shape="prism", axis="x", segments=14)
    P("PodNozzle", (0.16, 0.2, 0.2), (-0.18, 0, 0), C["Grip"], rot=axis_x, shape="prism", axis="x", segments=12)
    P("PodFin", (0.3, 0.24, 0.06), (0.10, 0.02, 0), C["Accent"])
    P("PodStrap", (0.14, 0.1, 0.28), (0.08, 0, 0), C["Grip"])

    if flame:
        steps = [(0.09, 0.125, (255, 252, 235), 205), (0.26, 0.17, (255, 214, 130), 165),
                 (0.45, 0.15, (255, 160, 70), 115), (0.62, 0.10, (215, 110, 45), 70),
                 (0.76, 0.06, (150, 80, 50), 40)]
        for i, (dist, rad, col, alpha) in enumerate(steps):
            P(f"ThrustPlume{i}", (0.3, rad * 2, rad * 2), (-0.26 - dist, 0, 0), col,
              rot=axis_x, shape="prism", axis="x", segments=12, alpha=alpha)
    return out
