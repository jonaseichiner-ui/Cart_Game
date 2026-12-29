"""
geom.py — a tiny software renderer for Roblox-style box/cylinder geometry.

Not a toy: it does real orthographic/perspective projection, Lambert shading
with a key + fill light, painter's-algorithm depth sorting, depth fog, contact
shadows and outlines. Enough to produce honest turnaround shots of the rig the
Luau code actually builds.

Coordinates: Y up, right handed, same as Roblox. Sizes are full extents.
"""
import math

import numpy as np
from PIL import Image, ImageDraw, ImageFont


# ── math helpers ─────────────────────────────────────────────────────────────
def rot_x(a):
    c, s = math.cos(a), math.sin(a)
    return np.array([[1, 0, 0], [0, c, -s], [0, s, c]])


def rot_y(a):
    c, s = math.cos(a), math.sin(a)
    return np.array([[c, 0, s], [0, 1, 0], [-s, 0, c]])


def rot_z(a):
    c, s = math.cos(a), math.sin(a)
    return np.array([[c, -s, 0], [s, c, 0], [0, 0, 1]])


def norm(v):
    v = np.asarray(v, dtype=float)
    n = np.linalg.norm(v)
    return v / n if n > 1e-12 else v


class Part:
    """A box or an N-gon prism, with a position, a rotation and a colour."""

    def __init__(self, name, size, pos=(0, 0, 0), rot=None, color=(200, 200, 200),
                 shape="box", axis="x", segments=20, alpha=255, matte=1.0):
        self.name = name
        self.size = np.asarray(size, dtype=float)
        self.pos = np.asarray(pos, dtype=float)
        self.rot = np.eye(3) if rot is None else np.asarray(rot, dtype=float)
        self.color = color
        self.shape = shape
        self.axis = axis
        self.segments = segments
        self.alpha = alpha
        self.matte = matte

    # local -> world
    def to_world(self, p):
        return self.rot @ np.asarray(p, dtype=float) + self.pos

    def faces(self):
        """Returns [(points[4+], normal_world)], already in world space."""
        out = []
        if self.shape == "box":
            hx, hy, hz = self.size / 2
            corners = {
                (i, j, k): np.array([sx * hx, sy * hy, sz * hz])
                for i, sx in enumerate((-1, 1))
                for j, sy in enumerate((-1, 1))
                for k, sz in enumerate((-1, 1))
            }
            # (corner keys in CCW order, local normal)
            spec = [
                ([(0, 0, 0), (0, 1, 0), (0, 1, 1), (0, 0, 1)], (-1, 0, 0)),  # -X
                ([(1, 0, 0), (1, 0, 1), (1, 1, 1), (1, 1, 0)], (1, 0, 0)),    # +X
                ([(0, 0, 0), (0, 0, 1), (1, 0, 1), (1, 0, 0)], (0, -1, 0)),   # -Y
                ([(0, 1, 0), (1, 1, 0), (1, 1, 1), (0, 1, 1)], (0, 1, 0)),    # +Y
                ([(0, 0, 0), (1, 0, 0), (1, 1, 0), (0, 1, 0)], (0, 0, -1)),   # -Z
                ([(0, 0, 1), (0, 1, 1), (1, 1, 1), (1, 0, 1)], (0, 0, 1)),    # +Z
            ]
            for keys, n in spec:
                pts = [self.to_world(corners[k]) for k in keys]
                out.append((pts, norm(self.rot @ np.array(n, dtype=float))))
        else:
            # prism around `axis`
            r = self.size[1] / 2 if self.axis in ("x", "z") else self.size[0] / 2
            if self.axis == "x":
                length, r = self.size[0], self.size[1] / 2
                circ = lambda a: np.array([0, r * math.cos(a), r * math.sin(a)])
                nrm = lambda a: np.array([0, math.cos(a), math.sin(a)])
                capn = [np.array([-1.0, 0, 0]), np.array([1.0, 0, 0])]
            elif self.axis == "y":
                length, r = self.size[1], self.size[0] / 2
                circ = lambda a: np.array([r * math.cos(a), 0, r * math.sin(a)])
                nrm = lambda a: np.array([math.cos(a), 0, math.sin(a)])
                capn = [np.array([0, -1.0, 0]), np.array([0, 1.0, 0])]
            else:
                length, r = self.size[2], self.size[0] / 2
                circ = lambda a: np.array([r * math.cos(a), r * math.sin(a), 0])
                nrm = lambda a: np.array([math.cos(a), math.sin(a), 0])
                capn = [np.array([0, 0, -1.0]), np.array([0, 0, 1.0])]
            half = length / 2
            axis_v = {"x": np.array([1.0, 0, 0]), "y": np.array([0, 1.0, 0]),
                      "z": np.array([0, 0, 1.0])}[self.axis]
            n = self.segments
            angles = [2 * math.pi * i / n for i in range(n)]
            for i in range(n):
                a0, a1 = angles[i], angles[(i + 1) % n]
                p0, p1 = circ(a0) - axis_v * half, circ(a1) - axis_v * half
                q0, q1 = circ(a0) + axis_v * half, circ(a1) + axis_v * half
                pts = [self.to_world(p0), self.to_world(p1), self.to_world(q1), self.to_world(q0)]
                mid = (math.cos((a0 + a1) / 2), math.sin((a0 + a1) / 2))
                nloc = (nrm(a0) + nrm(a1)) / 2
                out.append((pts, norm(self.rot @ nloc)))
            for cap, sgn in ((capn[0], -1), (capn[1], 1)):
                pts = [self.to_world(circ(a) + axis_v * half * sgn) for a in angles]
                out.append((pts, norm(self.rot @ cap)))
        return out


# ── camera ───────────────────────────────────────────────────────────────────
class Camera:
    def __init__(self, target=(0, 1.2, 0), yaw=35.0, pitch=18.0, scale=260.0,
                 size=(1400, 1100), perspective=None, dist=60.0):
        self.target = np.asarray(target, dtype=float)
        self.yaw = math.radians(yaw)
        self.pitch = math.radians(pitch)
        self.scale = scale
        self.size = size
        self.perspective = perspective  # focal length in px, or None for ortho
        self.dist = dist
        # camera position on a sphere around the target
        cp = math.cos(self.pitch)
        self.eye = self.target + np.array([
            math.sin(self.yaw) * cp, math.sin(self.pitch), math.cos(self.yaw) * cp
        ]) * dist
        f = norm(self.target - self.eye)
        r = norm(np.cross(f, np.array([0.0, 1.0, 0.0])))
        u = np.cross(r, f)
        self.f, self.r, self.u = f, r, u

    def project(self, pts):
        pts = np.atleast_2d(np.asarray(pts, dtype=float))
        rel = pts - self.eye
        x = rel @ self.r
        y = rel @ self.u
        z = rel @ self.f  # depth, positive = in front
        W, H = self.size
        if self.perspective:
            zz = np.maximum(z, 0.05)
            sx = W / 2 + (x / zz) * self.perspective
            sy = H / 2 - (y / zz) * self.perspective
        else:
            sx = W / 2 + x * self.scale
            sy = H / 2 - y * self.scale
        return np.stack([sx, sy], axis=-1), z


# ── renderer ─────────────────────────────────────────────────────────────────
LIGHT_KEY = norm((-0.45, 0.82, 0.36))
LIGHT_FILL = norm((0.66, 0.26, -0.62))
BG_TOP = np.array([28, 31, 38], dtype=float)
BG_BOT = np.array([64, 70, 82], dtype=float)
FOG_COLOR = np.array([120, 132, 150], dtype=float)


def shade(color, normal, depth_t, fog=0.22):
    c = np.asarray(color, dtype=float)
    lam = 0.42 + 0.58 * max(0.0, float(np.dot(normal, LIGHT_KEY))) \
        + 0.20 * max(0.0, float(np.dot(normal, LIGHT_FILL)))
    c = c * lam
    c = c + (FOG_COLOR - c) * (depth_t * fog)
    return tuple(int(min(255, max(0, v))) for v in c)


def screen_font(px):
    try:
        return ImageFont.load_default(size=px)
    except Exception:
        return ImageFont.load_default()


def render(parts, cam, title=None, subtitle=None, shadow=True, outline=True,
           contact_y=0.0, labels=None, ground=None, grid_step=32.0):
    W, H = cam.size
    img = Image.new("RGB", (W, H))
    # gradient background
    grad = np.linspace(0, 1, H)[:, None]
    bg = BG_TOP[None, :] * (1 - grad) + BG_BOT[None, :] * grad
    img = Image.fromarray(np.tile(bg[:, None, :], (1, W, 1)).astype(np.uint8))
    draw = ImageDraw.Draw(img)

    # ── contact shadow ──────────────────────────────────────────────────────
    if shadow:
        layer = Image.new("RGBA", (W, H), (0, 0, 0, 0))
        ld = ImageDraw.Draw(layer)
        xs, zs = [], []
        for p in parts:
            for sx in (-1, 1):
                for sz in (-1, 1):
                    pt = p.to_world((sx * p.size[0] / 2, -p.pos[1], sz * p.size[2] / 2))
                    xs.append(pt[0])
                    zs.append(pt[2])
        if xs:
            cx, cz = (min(xs) + max(xs)) / 2, (min(zs) + max(zs)) / 2
            rx = max(3.0, (max(xs) - min(xs)) / 2 * 0.95)
            rz = max(3.0, (max(zs) - min(zs)) / 2 * 0.95)
            for i in range(16):
                t = i / 15
                pts = []
                for k in range(48):
                    a = 2 * math.pi * k / 48
                    world = np.array([cx + math.cos(a) * rx * (0.5 + t), contact_y + p.pos[1] * 0.0,
                                      cz + math.sin(a) * rz * (0.5 + t)])
                    pts.append(world)
                sp, _ = cam.project(pts)
                alpha = int(78 * (1 - t) ** 2)
                ld.polygon([tuple(p) for p in sp], fill=(0, 0, 0, alpha))
        img = Image.alpha_composite(img.convert("RGBA"), layer).convert("RGB")
        draw = ImageDraw.Draw(img)

    # ── ground plane (drawn first: one huge quad would break depth sorting) ─
    if ground:
        span_x, span_z, gy, gcol = ground
        quad = [(-span_x / 2, gy, -span_z / 2), (span_x / 2, gy, -span_z / 2),
                (span_x / 2, gy, span_z / 2), (-span_x / 2, gy, span_z / 2)]
        sp, _ = cam.project(quad)
        draw.polygon([tuple(p) for p in sp], fill=gcol)
        if grid_step:
            n = int(min(span_x, span_z) / grid_step)
            gl = tuple(int(v * 0.88) for v in gcol)
            for i in range(-n // 2, n // 2 + 1):
                for line in ([(i * grid_step, gy, -span_z / 2), (i * grid_step, gy, span_z / 2)],
                             [(-span_x / 2, gy, i * grid_step), (span_x / 2, gy, i * grid_step)]):
                    lp, _ = cam.project(line)
                    draw.line([tuple(lp[0]), tuple(lp[1])], fill=gl, width=1)

    # ── collect faces ───────────────────────────────────────────────────────
    quads = []
    for part in parts:
        for pts, n in part.faces():
            pts = np.asarray(pts)
            centroid = pts.mean(axis=0)
            # backface cull: normal must face the camera
            if np.dot(n, norm(cam.eye - centroid)) <= 0:
                continue
            sp, z = cam.project(pts)
            quads.append({
                "pts": [tuple(p) for p in sp],
                "depth": float(np.mean(z)),
                "normal": n,
                "color": part.color,
                "alpha": part.alpha,
            })

    if not quads:
        return img
    zs = [q["depth"] for q in quads]
    zmin, zmax = min(zs), max(zs)
    span = max(1e-6, zmax - zmin)
    quads.sort(key=lambda q: -q["depth"])  # far to near

    for q in quads:
        t = 1.0 - (q["depth"] - zmin) / span
        col = shade(q["color"], q["normal"], t)
        if q["alpha"] >= 255:
            draw.polygon(q["pts"], fill=col)
            if outline:
                edge = tuple(int(v * 0.72) for v in col)
                draw.line(q["pts"] + [q["pts"][0]], fill=edge, width=1)
        else:
            layer = Image.new("RGBA", (W, H), (0, 0, 0, 0))
            ld = ImageDraw.Draw(layer)
            ld.polygon(q["pts"], fill=tuple(col) + (q["alpha"],))
            img = Image.alpha_composite(img.convert("RGBA"), layer).convert("RGB")
            draw = ImageDraw.Draw(img)

    # ── annotations ─────────────────────────────────────────────────────────
    if labels:
        font = screen_font(22)
        small = screen_font(16)
        for lab in labels:
            world = np.asarray(lab["pos"], dtype=float)
            sp, _ = cam.project([world])
            x, y = float(sp[0][0]), float(sp[0][1])
            col = lab.get("color", (255, 214, 120))
            draw.ellipse([x - 5, y - 5, x + 5, y + 5], outline=col, width=2)
            off = lab.get("offset", (26, -30))
            tx, ty = x + off[0], y + off[1]
            text = lab["text"]
            tw = draw.textlength(text, font=font)
            draw.line([x, y, tx - 6, ty + 8], fill=col, width=1)
            box = [tx - 6, ty - 2, tx + tw + 6, ty + 24]
            layer = Image.new("RGBA", (W, H), (0, 0, 0, 0))
            ld = ImageDraw.Draw(layer)
            ld.rectangle(box, fill=(10, 12, 16, 190), outline=col, width=1)
            img = Image.alpha_composite(img.convert("RGBA"), layer).convert("RGB")
            draw = ImageDraw.Draw(img)
            draw.text((tx, ty + 1), text, fill=col, font=font)

    # ── titles ──────────────────────────────────────────────────────────────
    if title:
        draw.text((28, 22), title, fill=(255, 255, 255), font=screen_font(34))
    if subtitle:
        draw.text((30, 64), subtitle, fill=(150, 162, 180), font=screen_font(19))
    return img


def grid_image(images, cols, pad=10, bg=(18, 20, 26)):
    w, h = images[0].size
    rows = (len(images) + cols - 1) // cols
    out = Image.new("RGB", (cols * w + (cols + 1) * pad, rows * h + (rows + 1) * pad), bg)
    for i, im in enumerate(images):
        r, c = divmod(i, cols)
        out.paste(im, (pad + c * (w + pad), pad + r * (h + pad)))
    return out


def part_corners(parts):
    """World-space AABB corners for a part list (prisms use their bounding box)."""
    pts = []
    for p in parts:
        hx, hy, hz = p.size / 2
        for sx in (-1, 1):
            for sy in (-1, 1):
                for sz in (-1, 1):
                    pts.append(p.to_world((sx * hx, sy * hy, sz * hz)))
    return np.array(pts)


def fit_camera(parts, yaw, pitch, size, margin=0.84, dist=90.0):
    """Frames a part list: solves target + ortho scale so everything fits."""
    pts = part_corners(parts)
    center = (pts.min(axis=0) + pts.max(axis=0)) / 2
    cam = Camera(target=center, yaw=yaw, pitch=pitch, scale=1.0, size=size, dist=dist)
    sp, _ = cam.project(pts)
    x0, y0 = sp.min(axis=0)
    x1, y1 = sp.max(axis=0)
    W, H = size
    span_x = max(x1 - x0, 1e-3)
    span_y = max(y1 - y0, 1e-3)
    scale = min(W * margin / span_x, H * margin / span_y)

    # re-centre: how far the bounding box is from the image centre, back to world
    dx = (x0 + x1) / 2 - W / 2
    dy = (y0 + y1) / 2 - H / 2
    center = center + cam.r * (dx / scale) + cam.u * (dy / scale)
    return Camera(target=center, yaw=yaw, pitch=pitch, scale=scale, size=size, dist=dist)
