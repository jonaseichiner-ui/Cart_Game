#!/usr/bin/env python3
"""
make_renders.py — honest renders of the rig that CartRig.luau builds.

  renders/cart_turnaround.png   four orthographic-ish views
  renders/cart_hero.png         3/4 hero shot, matching the concept
  renders/cart_hand_grips.png   left/right force-limited hand contacts
  renders/cart_themes.png       the four palettes side by side
  renders/cart_rig_map.png      collider, attachments, mount points, labelled
  renders/cart_exploded.png     basket / frame / casters pulled apart

Run from the repo root:  python3 tools/make_renders.py
"""
import pathlib
import sys

sys.path.insert(0, str(pathlib.Path(__file__).parent))

from geom import Camera, Part, fit_camera, grid_image, render  # noqa: E402
from rig_def import R as R_CFG  # noqa: E402
from rig_def import THEMES, build_cart, verify_against_config  # noqa: E402

OUT = pathlib.Path(__file__).parent.parent / "docs" / "renders"
OUT.mkdir(parents=True, exist_ok=True)

problems = verify_against_config(str(pathlib.Path(__file__).parent.parent / "src/shared/CartConfig.luau"))
if problems:
    print("ERROR — rig_def has drifted from CartConfig.luau (failing the build):")
    for p in problems:
        print("   ", p)
    sys.exit(1)
else:
    print("rig_def verified against CartConfig.luau")

parts, colliders, attachments = build_cart("Medium")
print(f"cart parts: {len(parts)} (+{len(colliders)} collider)")


def view(parts, yaw, pitch, size=(760, 760), margin=0.84):
    return fit_camera(parts, yaw, pitch, size, margin=margin)


# ── 1. turnaround ────────────────────────────────────────────────────────────
shots = []
for label, yaw in (("FRONT  (-Z)", 180), ("REAR  (+Z)", 0), ("LEFT", 90), ("RIGHT", -90)):
    cam = view(parts, yaw, 14)
    shots.append(render(parts, cam, title=label))
sheet = grid_image(shots, 2)
sheet.save(OUT / "cart_turnaround.png")

# ── 2. hero 3/4 ──────────────────────────────────────────────────────────────
cam = view(parts, 38, 20, size=(1500, 1200), margin=0.8)
img = render(parts, cam,
             title="Shopping cart - voxel rig",
             subtitle=("%d parts  |  Chassis collider %.1f x %.1f x %.1f studs  |  Scale %.2f  |  Detail = Medium"
                       % (len(parts),
                          R_CFG["ChassisSize"][0] * R_CFG["Scale"],
                          R_CFG["ChassisSize"][1] * R_CFG["Scale"],
                          R_CFG["ChassisSize"][2] * R_CFG["Scale"],
                          R_CFG["Scale"])))
img.save(OUT / "cart_hero.png")

# ── 3. rig map ───────────────────────────────────────────────────────────────
labels = []
for a in attachments:
    if a["kind"] == "mount":
        off = {"Mount_Handle": (-150, -58), "Mount_Top": (60, -60), "Mount_Left": (-140, 40),
               "Mount_Right": (60, 90), "Mount_Front": (60, -10)}
        labels.append({"pos": a["pos"], "text": a["name"].replace("Mount_", "M."),
                       "color": (120, 220, 255), "offset": off.get(a["name"], (40, -40))})
    elif a["kind"] == "coupling":
        off = {"GripPush": (-190, -110), "GripHang": (-190, -50)}
        labels.append({"pos": a["pos"], "text": a["name"], "color": (255, 214, 120),
                       "offset": off.get(a["name"], (30, 30))})
    elif a["kind"] == "vfx":
        labels.append({"pos": a["pos"], "text": a["name"], "color": (255, 140, 190), "offset": (-40, 60)})

cam = view(parts + colliders, 34, 22, size=(1500, 1200), margin=0.78)
img = render(parts + colliders, cam,
             title="Rig map - collider, attachments, mount points",
             subtitle="red box = the only colliding part (Chassis) - it reaches the ground so the casters are not buried  |  cyan = mounts  |  amber = pusher grips  |  pink = trail anchors",
             labels=labels)
img.save(OUT / "cart_rig_map.png")

# ── 4. exploded view ─────────────────────────────────────────────────────────
exploded = []
groups = {"basket": [], "frame": [], "casters": [], "handle": []}
for p in parts:
    if p.name.startswith(("Wheel", "Caster", "Tread")):
        groups["casters"].append(p)
    elif p.name.startswith(("Handle",)):
        groups["handle"].append(p)
    elif p.name.startswith(("Rail", "Cross", "BasketPost", "LowerRack", "RackPost")):
        groups["frame"].append(p)
    else:
        groups["basket"].append(p)

for name, dy in (("basket", 5.2), ("frame", 2.3), ("casters", 0.0), ("handle", 7.4)):
    for p in groups[name]:
        exploded.append(Part(p.name, p.size, p.pos + [0, dy, 0], rot=p.rot, color=p.color,
                             shape=p.shape, axis=p.axis, segments=p.segments))

cam = view(exploded, 33, 12, size=(1500, 1300), margin=0.9)
img = render(exploded, cam, title="Exploded assembly", subtitle="bottom to top: casters / frame / basket / handle")
img.save(OUT / "cart_exploded.png")

# ── 5. arena: plan + 3/4 ────────────────────────────────────────────────────
import arena_def  # noqa: E402

items = arena_def.build()
all_parts = [i["part"] for i in items if i["name"] != "Baseplate"]
play = [i["part"] for i in items if i["name"] != "Baseplate"]
GROUND = (1024, 1024, 0.0, (92, 96, 104))

cam = fit_camera(play, yaw=0, pitch=79, size=(1400, 1400), margin=0.9)
LABELS = {"SpawnLocation": "SPAWN", "BigRamp": "Big ramp (22 deg)",
          "SmallRamp": "Small ramp (15 deg)"}
labels = []
for it in items:
    nm = it["name"]
    if nm in LABELS:
        labels.append({"pos": it["part"].pos, "text": LABELS[nm],
                       "color": (255, 214, 120), "offset": (26, -26)})
    elif nm == "CartPad3":
        labels.append({"pos": (0, 0.4, 56), "text": "cart pads", "color": (150, 220, 255),
                       "offset": (30, 12)})

loop_parts = [i["part"] for i in items if i["name"].startswith("Loop") and "Top" not in i["name"]]
if loop_parts:
    cx = sum(p.pos[0] for p in loop_parts) / len(loop_parts)
    cz = sum(p.pos[2] for p in loop_parts) / len(loop_parts)
    labels.append({"pos": (cx, arena_def.LOOP_R * 2, cz), "text": "LOOP  %d studs tall" % (arena_def.LOOP_R * 2),
                   "color": (255, 140, 190), "offset": (54, -30)})
    labels.append({"pos": (arena_def.LOOP_X, 0.3, arena_def.LOOP_Z + 52),
                   "text": "entry line", "color": (150, 220, 255), "offset": (-30, 26)})

img = render(all_parts, cam, title="Arena plan - 1024 baseplate, two ramps, one loop",
             subtitle="big + small ramp side by side | a single loop-the-loop you need real speed to clear",
             labels=labels, shadow=False, ground=GROUND)
img.save(OUT / "arena_plan.png")

cam = fit_camera(play, yaw=32, pitch=24, size=(1500, 1000), margin=0.92)
img = render(all_parts, cam, title="Arena - 3/4 view",
             subtitle="what you see when the place opens in Studio", shadow=False, ground=GROUND)
img.save(OUT / "arena_3q.png")

print("wrote:", ", ".join(sorted(p.name for p in OUT.glob("*.png"))))

# ── 5b. physical hand contacts ──────────────────────────────────────────────
grip_map = {a["name"]: a["pos"] for a in attachments if a["kind"] == "coupling"}
contact_parts = list(parts)
contact_labels = []
for name in ("GripLeft", "GripRight", "GripHangLeft", "GripHangRight"):
    pos = grip_map[name]
    contact_parts.append(Part("Contact_" + name, (0.42, 0.42, 0.42), pos,
                              color=(255, 214, 120), alpha=190))
    contact_labels.append({"pos": pos, "text": name, "color": (255, 214, 120),
                           "offset": (24, -34)})
cam = view(contact_parts, yaw=34, pitch=18, size=(1500, 1180), margin=0.80)
img = render(contact_parts, cam,
             title="Two-hand grip map - pushing and differential steering",
             subtitle="amber contacts are attachments only; the chassis remains the sole cart collider",
             labels=contact_labels)
img.save(OUT / "cart_hand_grips.png")

# ── 5c. the four colour themes ──────────────────────────────────────────────
theme_tiles = []
for name in (list(THEMES) or ["Classic"]):
    tp, _tc, _ta = build_cart("Medium", theme=name)
    cam = view(tp, yaw=26, pitch=14, size=(760, 640), margin=0.86)
    accent = THEMES.get(name, {}).get("Accent", (226, 58, 62))
    theme_tiles.append(render(tp, cam, title=name.upper(),
                              subtitle="accent #%02X%02X%02X" % accent))
img = grid_image(theme_tiles, 2, pad=12, bg=(14, 16, 21))
img.save(OUT / "cart_themes.png")

# ── 5e. the smoke + trail colours ───────────────────────────────────────────
vfx = list(parts)
rear_z = R_CFG["BasketLength"] * R_CFG["Scale"] * 0.5
# striped trail ribbon lying on the ground behind the cart
for i in range(7):
    z = rear_z + 0.5 + i * 1.75
    fade = 88 + 10 * i
    w = 3.0 * (1 - i * 0.06)
    vfx.append(Part("TrailBand%02d" % i, (w, 0.05, 1.75), (0, 0.04, z),
                    color=(255, 255, 255), alpha=fade))
# white drift smoke billowing off the rear casters
wheel_x = (R_CFG["BasketWidth"] / 2 - R_CFG["WheelInset"]) * R_CFG["Scale"]
for sx in (-1, 1):
    for i in range(5):
        d = 0.25 + i * 0.42
        size = 0.4 + i * 0.26
        alpha = int(200 - i * 26)
        vfx.append(Part("Puff%d_%d" % (sx, i), (size, size, size),
                        (sx * (wheel_x * 0.95 + i * 0.12), 0.35 + size * 0.4, rear_z + d),
                        color=(255, 255, 255), alpha=alpha))
cam = fit_camera(parts + [p for p in vfx if p not in parts], yaw=22, pitch=17, size=(1500, 980), margin=0.9)
img = render(vfx, cam,
             title="Smoke white, trail white - no black banding",
             subtitle="CartVFX: SmokeColor 0xFFFFFF  |  TrailColor 0xFFFFFF, TrailStripes 0 (one solid colour, fades out)")
img.save(OUT / "cart_vfx.png")

# ── 5d. how big is it, really ───────────────────────────────────────────────
def player_proxy(x, z, height=5.2):
    """A blocky stand-in for an R15 character, so the cart has a scale reference."""
    parts_out = []
    skin = (232, 196, 158)
    shirt = (86, 132, 196)
    pants = (58, 62, 74)

    def B(name, size, pos, color):
        parts_out.append(Part(name, size, pos, color=color))

    leg_h = height * 0.38
    torso_h = height * 0.30
    head = height * 0.17
    hip = leg_h
    B("LegL", (0.52, leg_h, 0.56), (x - 0.34, leg_h / 2, z), pants)
    B("LegR", (0.52, leg_h, 0.56), (x + 0.34, leg_h / 2, z), pants)
    B("Torso", (1.55, torso_h, 0.86), (x, hip + torso_h / 2, z), shirt)
    B("ArmL", (0.44, torso_h * 0.95, 0.5), (x - 1.0, hip + torso_h * 0.5, z), shirt)
    B("ArmR", (0.44, torso_h * 0.95, 0.5), (x + 1.0, hip + torso_h * 0.5, z), shirt)
    B("Head", (0.92, head, 0.92), (x, hip + torso_h + head / 2, z), skin)
    return parts_out


scale_parts = []
GROUPS = [(-9.0, 1.0), (6.0, None)]  # (z offset, scale override)
scale_marks = []
for gz, sc in GROUPS:
    cp, _cc, ca = build_cart("Medium", origin=(-5.0, 0, gz), scale=sc)
    grip = [a["pos"] for a in ca if a["name"] == "GripPush"][0]
    scale_parts += cp
    scale_parts += player_proxy(grip[0], grip[2] + 0.15)
    scale_marks.append({"grip": grip, "scale": sc or 1.5})

scale_labels = []
for mark in scale_marks:
    small = mark["scale"] < 1.2
    scale_labels.append({"pos": mark["grip"],
                         "text": ("WAS  Scale 1.0" if small else "NOW  Scale 1.5"),
                         "color": (255, 140, 190) if small else (140, 255, 190),
                         "offset": (-40, -150) if small else (40, -150)})

cam = fit_camera(scale_parts, yaw=90, pitch=6, size=(1700, 640), margin=0.88)
img = render(scale_parts, cam,
             title="Scale check - the cart next to a 5.2-stud player (same camera, same person)",
             subtitle="Scale 1.0: handle at 2.6 studs, knee height   |   Scale 1.5: handle at 4.2, a cart you lean on",
             labels=scale_labels)
img.save(OUT / "cart_scale.png")


# ── 5f. the pusher rides along: PUSH versus HANG ─────────────────────────────
import math as _m  # noqa: E402
import numpy as np  # noqa: E402

from geom import rot_x as _rot_x  # noqa: E402


def posed_pusher(grip, pitch=0.0, hip_y=0.0, height=5.2, tag="Pose", hand_positions=None):
    """R15-proportioned blocky pusher, pivoted about the hips, pitched back by `pitch`.

    When hand_positions is supplied, the arms connect the shoulders to the two
    actual cart attachments instead of pretending there is one central grip.
    """
    skin, shirt, pants, shoe = (232, 196, 158), (86, 132, 196), (58, 62, 74), (34, 36, 42)
    leg_h, torso_h, head_h = height * 0.38, height * 0.30, height * 0.17
    rx = _rot_x(pitch)
    origin = np.array([grip[0], hip_y, grip[2] + 0.12])
    out = []

    def B(name, size, local, color):
        out.append(Part(tag + name, size, rot=rx, pos=rx @ np.array(local, dtype=float) + origin,
                        color=color))

    B("LegL", (0.52, leg_h, 0.56), (-0.34, -leg_h / 2, 0), pants)
    B("LegR", (0.52, leg_h, 0.56), (0.34, -leg_h / 2, 0), pants)
    B("ShoeL", (0.56, 0.30, 0.86), (-0.34, -leg_h - 0.14, -0.14), shoe)
    B("ShoeR", (0.56, 0.30, 0.86), (0.34, -leg_h - 0.14, -0.14), shoe)
    B("Torso", (1.55, torso_h, 0.86), (0, torso_h / 2, 0), shirt)
    if hand_positions is None:
        B("ArmL", (0.44, torso_h * 0.95, 0.5), (-1.0, torso_h * 0.5, -0.1), skin)
        B("ArmR", (0.44, torso_h * 0.95, 0.5), (1.0, torso_h * 0.5, -0.1), skin)
    else:
        def arm_between(name, shoulder_local, hand_world):
            shoulder_world = rx @ np.array(shoulder_local, dtype=float) + origin
            hand_world = np.asarray(hand_world, dtype=float)
            delta = hand_world - shoulder_world
            length = float(np.linalg.norm(delta))
            if length < 1e-5:
                return
            y_axis = delta / length
            reference = np.array([0.0, 0.0, 1.0]) if abs(y_axis[2]) < 0.9 else np.array([1.0, 0.0, 0.0])
            x_axis = np.cross(reference, y_axis)
            x_axis /= np.linalg.norm(x_axis)
            z_axis = np.cross(x_axis, y_axis)
            z_axis /= np.linalg.norm(z_axis)
            rotation = np.column_stack([x_axis, y_axis, z_axis])
            out.append(Part(tag + name, (0.44, length, 0.5),
                            rot=rotation, pos=(shoulder_world + hand_world) * 0.5, color=skin))
        arm_between("ArmL", (-1.0, torso_h * 0.9, -0.1), hand_positions[0])
        arm_between("ArmR", (1.0, torso_h * 0.9, -0.1), hand_positions[1])
    B("Head", (0.92, head_h, 0.92), (0, torso_h + head_h / 2, 0), skin)
    return out, leg_h, torso_h


def coupling_panel(pitch, mode, title, subtitle, feet_note):
    cp, _cc, ca = build_cart("Medium")
    amap = {a["name"]: a["pos"] for a in ca}
    contact_names = ("GripLeft", "GripRight") if mode == "Push" else ("GripHangLeft", "GripHangRight")
    contacts = [amap[name] for name in contact_names]
    grip = tuple((contacts[0][axis] + contacts[1][axis]) * 0.5 for axis in range(3))
    hp = amap["Mount_Handle"]
    leg_h, torso_h = 5.2 * 0.38, 5.2 * 0.30
    hip_y = (grip[1] - torso_h * 0.5) if mode == "Hang" else (leg_h + 0.30)

    body, leg_h, torso_h = posed_pusher(grip, pitch=pitch, hip_y=hip_y, tag=mode,
                                        hand_positions=contacts)
    parts_all = cp + body

    # Both real hand attachments, not a single chest/root proxy.
    for index, contact in enumerate(contacts):
        dot = Part("GripDot" + str(index), (0.42, 0.42, 0.42), contact,
                   color=(255, 214, 92), alpha=170)
        parts_all.append(dot)
    # floor line
    parts_all.append(Part("Floor", (13, 0.12, 13), (grip[0], -0.06, grip[2] - 3.2),
                          color=(46, 52, 64)))

    feet_local = np.array([0, -leg_h - 0.28, -0.14])
    feet_world = _rot_x(pitch) @ feet_local + np.array([grip[0], hip_y, grip[2] + 0.12])
    labels = [
        {"pos": (grip[0], grip[1], grip[2]),
         "text": ("Push hands  y %.2f" % grip[1]) if mode == "Push" else ("Hang hands  y %.2f" % grip[1]),
         "color": (255, 214, 92), "offset": (-30, -78)},
        {"pos": (hp[0], hp[1], hp[2]), "text": "handle  y %.2f" % hp[1],
         "color": (168, 200, 255), "offset": (70, -40)},
        {"pos": tuple(feet_world), "text": feet_note,
         "color": (150, 235, 170), "offset": (26, 58)},
    ]
    for index, (name, contact) in enumerate(zip(contact_names, contacts)):
        labels.append({"pos": contact, "text": name, "color": (255, 214, 92),
                       "offset": (-80 if index == 0 else 30, 24)})
    cam = fit_camera(parts_all, yaw=76, pitch=12, size=(1000, 780), margin=0.92)
    return render(parts_all, cam, title=title, subtitle=subtitle, labels=labels)


A = coupling_panel(
    0.24, "Push",
    "PUSH  -  grounded: speed-scaled run cycle, leaning into the push",
    "two force-limited hand contacts; avatar-only stance stabilizer  |  feet on the ground",
    "feet on the ground - run cycle")
B = coupling_panel(
    -_m.radians(58), "Hang",
    "HANG  -  airborne or over 34 studs/s: feet leave the ground",
    "hang grips + body swing; animation rate follows contact and speed",
    "heels ~0.5 studs clear of the ground")
grid_image([A, B], 2, pad=14, bg=(14, 16, 21)).save(OUT / "cart_coupling.png")
print("wrote cart_coupling.png")

# ── 6. one-glance contact sheet ──────────────────────────────────────────────
from PIL import Image  # noqa: E402

sheet_src = ["cart_hero.png", "cart_hand_grips.png", "cart_vfx.png", "cart_themes.png",
             "cart_coupling.png",
             "cart_rig_map.png", "cart_turnaround.png", "cart_exploded.png", "cart_scale.png",
             "arena_plan.png", "arena_3q.png", "touch_layout.png"]
W = 640
thumbs = []
missing = []
for src in sheet_src:
    if not (OUT / src).exists():
        missing.append(src)   # e.g. touch_layout.png -> tools/make_ui_shot.py
        continue
    im = Image.open(OUT / src)
    h = int(im.height * W / im.width)
    thumbs.append(im.resize((W, h), Image.LANCZOS))
if missing:
    print("contact sheet skipped these (not generated yet):", ", ".join(missing))
sheet = grid_image(thumbs, 4, pad=12, bg=(14, 16, 21))
sheet.save(OUT / "overview.png")
print("wrote overview.png", sheet.size)

print("all renders:", ", ".join(sorted(x.name for x in OUT.glob("*.png"))))
