#!/usr/bin/env python3
"""
static_checks.py — cheap cross-file invariants the sims/renders cannot see.

Catches the class of bug where two Luau files disagree about a name:
  * every CartMounts.attach/getMount/clear target must resolve to a mount
    that CartRig builds (or one created via CartMounts.addMount);
  * no "Mount_Mount_" double-prefix literals anywhere in src/;
  * dead CartConfig keys (removed tunables) must not creep back;
  * CartDrive must publish its state through the DriveState module.

Exits non-zero on any problem. Run: python3 tools/static_checks.py
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
SRC = ROOT / "src"
problems = []


def luau_files():
    return sorted(SRC.rglob("*.luau"))


def normalized(name):
    return name if name.startswith("Mount_") else "Mount_" + name


# ── mounts defined by CartRig ────────────────────────────────────────────────
rig_src = (SRC / "shared" / "CartRig.luau").read_text()
rig_mounts = {"Mount_" + m for m in re.findall(r'attachment\("Mount_([A-Za-z_]+)"', rig_src)}

# ── mounts created at runtime via addMount (any file) ────────────────────────
created = set(rig_mounts)
for f in luau_files():
    for m in re.findall(r'CartMounts\.addMount\([^,]+,\s*"([^"]+)"', f.read_text()):
        created.add(normalized(m))

# ── every attach/getMount/clear target must exist ────────────────────────────
for f in luau_files():
    text = f.read_text()
    if "Mount_Mount_" in text:
        problems.append(f"{f.relative_to(ROOT)}: contains a double-prefixed mount name")
    for fn in ("attach", "getMount", "clear"):
        for m in re.findall(rf'CartMounts\.{fn}\([^,]+,\s*"([^"]+)"', text):
            if normalized(m) not in created:
                problems.append(
                    f"{f.relative_to(ROOT)}: CartMounts.{fn} target {m!r} "
                    f"(normalized {normalized(m)!r}) is not a mount CartRig builds or addMount creates")

# ── dead config keys stay dead ───────────────────────────────────────────────
config = (SRC / "shared" / "CartConfig.luau").read_text()
for dead in ("MinHeatToFire", "FlameLength", "PushHumanoidDrive", "PushWalkSpeed"):
    if re.search(rf"\b{dead}\s*=", config):
        problems.append(f"CartConfig.luau: dead key {dead} is back — wire it up or delete it")

# ── DriveState contract ──────────────────────────────────────────────────────
drive = (SRC / "client" / "CartDrive.client.luau").read_text()
if "DriveState.state = driveState" not in drive:
    problems.append("CartDrive.client.luau: does not publish state via the DriveState module")
if not (SRC / "client" / "DriveState.luau").exists():
    problems.append("src/client/DriveState.luau is missing but CartDrive/HUDs require it")

if problems:
    print(f"{len(problems)} PROBLEM(S):")
    for p in problems:
        print("  -", p)
    sys.exit(1)
print(f"static checks passed ({len(rig_mounts)} rig mounts, all attach targets resolve)")
