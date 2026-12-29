#!/usr/bin/env python3
"""
verify_place.py — sanity-checks the built place file without Studio.

  * every Part CFrame rotation is orthonormal (catches broken ramp matrices)
  * no degenerate sizes, no NaNs
  * ramps actually touch the ground at their low edge
  * every script has source, that source COMPILES with luau-compile, and the
    embedded files match src/ exactly
  * every static part transform and size matches tools/arena_def.py

Run:  python3 tools/verify_place.py [path/to/CartGame.rbxlx]
"""
import os
import pathlib
import re
import shutil
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET

ROOT = pathlib.Path(__file__).resolve().parent.parent   # repository root
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
_arena = None
try:
    import arena_def as _arena  # loop geometry expectations come from the source of truth
    LOOP_R, LOOP_THICK, LOOP_SEGS = _arena.LOOP_R, _arena.LOOP_THICK, _arena.LOOP_SEGS
except Exception:
    LOOP_R, LOOP_THICK, LOOP_SEGS = 8.0, 0.8, 48
# luau-compile from PATH (CI installs it there); LUAU_COMPILE=... overrides. The
# local sandbox fallback is /tmp/luaubin/luau-compile.
LUAU_COMPILE = (os.environ.get("LUAU_COMPILE")
                or shutil.which("luau-compile")
                or "/tmp/luaubin/luau-compile")

path = pathlib.Path(sys.argv[1]) if len(sys.argv) > 1 else ROOT / "CartGame.rbxlx"
tree = ET.parse(path)
root = tree.getroot()

problems = []
stats = {"parts": 0, "scripts": 0, "folders": 0}


def props(item):
    return item.find("Properties")


def get_name(item):
    p = props(item)
    n = p.find("string[@name='Name']") if p is not None else None
    return n.text if n is not None else "?"


def cframe(item):
    p = props(item)
    cf = p.find("CoordinateFrame[@name='CFrame']")
    if cf is None:
        return None
    v = {k: float(cf.find(k).text) for k in
         ("X", "Y", "Z", "R00", "R01", "R02", "R10", "R11", "R12", "R20", "R21", "R22")}
    return v


def size(item):
    p = props(item)
    s = p.find("Vector3[@name='size']")
    if s is None:
        return None
    return tuple(float(s.find(k).text) for k in ("X", "Y", "Z"))


sources = []  # list of (unique key, text); dict keys collided on duplicate script names


def walk(node):
    for item in node.findall("Item"):
        cls = item.get("class")
        name = get_name(item)
        p = props(item)

        if cls in ("Part", "WedgePart", "SpawnLocation"):
            stats["parts"] += 1
            cf = cframe(item)
            sz = size(item)
            if cf is None or sz is None:
                problems.append(f"{name}: missing CFrame/size")
            else:
                R = [[cf["R00"], cf["R01"], cf["R02"]],
                     [cf["R10"], cf["R11"], cf["R12"]],
                     [cf["R20"], cf["R21"], cf["R22"]]]
                # rows must be unit length and mutually orthogonal
                for i, row in enumerate(R):
                    n = sum(v * v for v in row) ** 0.5
                    if abs(n - 1) > 1e-3:
                        problems.append(f"{name}: rotation row {i} not unit (|r|={n:.4f})")
                    for j, other in enumerate(R):
                        if j <= i:
                            continue
                        dot = sum(a * b for a, b in zip(row, other))
                        if abs(dot) > 1e-3:
                            problems.append(f"{name}: rotation rows not orthogonal ({dot:.4f})")
                if any(v <= 0 for v in sz):
                    problems.append(f"{name}: degenerate size {sz}")
                if any(v != v for v in sz):
                    problems.append(f"{name}: NaN in size")
        elif cls in ("Script", "LocalScript", "ModuleScript"):
            stats["scripts"] += 1
            src = p.find("string[@name='Source']") if p is not None else None
            text = src.text if src is not None and src.text else ""
            if len(text) < 60:
                problems.append(f"{name}: empty or suspicious source ({len(text)} chars)")
            sources.append((f"{len(sources)}-{name}.{cls}", text))
        elif cls == "Folder":
            stats["folders"] += 1
        walk(item)


walk(root)

# Keep the committed place tied to the source tree, not just to itself. Rojo
# embeds the exact file text; comparing both directions catches stale scripts
# and accidentally omitted source files even when every script still compiles.
embedded_texts = [text for _key, text in sources]
source_files = {
    path: path.read_text()
    for path in sorted((ROOT / "src").rglob("*.luau"))
}
for source_path, text in source_files.items():
    if text not in embedded_texts:
        problems.append(f"{source_path.relative_to(ROOT)}: embedded source is stale or missing")
for key, text in sources:
    if text not in source_files.values():
        problems.append(f"{key}: embedded source does not exist in src/")

# The Python arena definition is the source for the committed place. Compare
# every part's transform and size, including the spawn and loop, rather than
# checking only the two most visible ramps.
if _arena is not None:
    items_by_name = {}
    for item in root.iter("Item"):
        name = get_name(item)
        if name != "?":
            items_by_name.setdefault(name, []).append(item)
    for expected in _arena.build():
        name = expected["name"]
        matches = items_by_name.get(name, [])
        if len(matches) != 1:
            problems.append(f"{name}: expected one place part, found {len(matches)}")
            continue
        item = matches[0]
        cf, actual_size = cframe(item), size(item)
        part = expected["part"]
        if cf is None or actual_size is None:
            problems.append(f"{name}: missing transform/size for source comparison")
            continue
        actual_pos = (cf["X"], cf["Y"], cf["Z"])
        if any(abs(float(a) - float(b)) > 0.002 for a, b in zip(actual_pos, part.pos)):
            problems.append(f"{name}: position differs from arena_def.py")
        if any(abs(float(a) - float(b)) > 0.002 for a, b in zip(actual_size, part.size)):
            problems.append(f"{name}: size differs from arena_def.py")
        actual_rotation = (
            (cf["R00"], cf["R01"], cf["R02"]),
            (cf["R10"], cf["R11"], cf["R12"]),
            (cf["R20"], cf["R21"], cf["R22"]),
        )
        for row in range(3):
            for col in range(3):
                if abs(actual_rotation[row][col] - float(part.rot[row][col])) > 0.002:
                    problems.append(f"{name}: rotation differs from arena_def.py")
                    break

# ── ramp grounding: the low edge of every ramp should sit at y ~ 0 ──────────
names = {}
for item in root.iter("Item"):
    if item.get("class") == "Part":
        names[get_name(item)] = item

for ramp_name in ("BigRamp", "SmallRamp"):
    item = names.get(ramp_name)
    if item is None:
        problems.append(f"{ramp_name}: missing")
        continue
    cf, sz = cframe(item), size(item)
    R = [[cf["R00"], cf["R01"], cf["R02"]],
         [cf["R10"], cf["R11"], cf["R12"]],
         [cf["R20"], cf["R21"], cf["R22"]]]
    # low edge = centre + R * (0, 0, +length/2)
    lz = sz[2] / 2
    low = [cf["X"] + R[0][2] * lz, cf["Y"] + R[1][2] * lz, cf["Z"] + R[2][2] * lz]
    # the slab is sunk on purpose so its TOP surface is flush with the ground
    if not (-1.4 <= low[1] <= 0.3):
        problems.append(f"{ramp_name}: low edge at y={low[1]:.2f}, should be ~0 (sunk)")

# ── the loop: a continuous ring whose inside surface starts at y ~ 0 ────────
loop_items = [n for n in names if n.startswith("Loop") and "Top" not in n and "Run" not in n]
if len(loop_items) < LOOP_SEGS - 2:
    problems.append(f"loop: only {len(loop_items)} track slabs, expected ~{LOOP_SEGS}")
else:
    lowest_centre = None
    highest_top = None
    for n in loop_items:
        cf, sz = cframe(names[n]), size(names[n])
        lowest_centre = cf["Y"] if lowest_centre is None else min(lowest_centre, cf["Y"])
        highest_top = cf["Y"] + sz[1] / 2 if highest_top is None else max(highest_top, cf["Y"] + sz[1] / 2)
    # Slab centres sit at radius + thickness/2, so the INNER surface is what lies
    # on the ground: the lowest centre is a half-thickness BELOW y=0 (buried in
    # the baseplate) and the ring is 2R + thickness tall.
    expected_low = -LOOP_THICK / 2
    if not (expected_low - 1.0 <= lowest_centre <= expected_low + 1.0):
        problems.append(f"loop: lowest slab centre at y={lowest_centre:.2f}, entry not flush with the ground")
    expected_top = 2 * LOOP_R + LOOP_THICK
    if not (expected_top - 2.5 <= highest_top <= expected_top + 2.5):
        problems.append(f"loop: top at y={highest_top:.2f}, expected ~{expected_top:.1f} (2 x radius + thickness)")

# ── compile every script ────────────────────────────────────────────────────
if pathlib.Path(LUAU_COMPILE).exists():
    with tempfile.TemporaryDirectory() as td:
        for key, text in sources:
            f = pathlib.Path(td) / (re.sub(r"[^A-Za-z0-9_.]", "_", key) + ".luau")
            f.write_text(text)
            # --binary writes bytecode to stdout, so keep it as bytes
            res = subprocess.run([LUAU_COMPILE, "--binary", str(f)], capture_output=True)
            if res.returncode != 0:
                err = res.stderr.decode("utf-8", "replace").strip()[:200]
                problems.append(f"{key}: does not compile -> {err}")
    print(f"  compiled {len(sources)} scripts with luau-compile")
elif os.environ.get("VERIFY_SKIP_COMPILE") == "1":
    print("(luau-compile check skipped via VERIFY_SKIP_COMPILE=1)")
else:
    problems.append("luau-compile not found: script compile check would be skipped "
                    "(install Luau or set VERIFY_SKIP_COMPILE=1 to opt out explicitly)")

print(f"checked {path.name}: {stats['parts']} parts, {stats['scripts']} scripts, "
      f"{stats['folders']} folders, {path.stat().st_size / 1024:.0f} KB")
if problems:
    print(f"\n{len(problems)} PROBLEM(S):")
    for p in problems:
        print("  -", p)
    sys.exit(1)
print("all checks passed")
