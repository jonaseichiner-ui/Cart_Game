#!/usr/bin/env python3
"""
static_checks.py — cheap cross-file invariants the sims/renders cannot see.

Catches the class of bug where two Luau files disagree about a name:
  * every CartMounts.attach/getMount/clear target must resolve to a mount
    that CartRig builds (or one created via CartMounts.addMount);
  * no "Mount_Mount_" double-prefix literals anywhere in src/;
  * dead CartConfig keys (removed tunables) must not creep back, and config
    references must resolve;
  * the runtime and Python rig expose the same coupling attachments;
  * CartDrive must publish its state through the DriveState module and keep
    steering primary-axis/physical rather than scripted yaw.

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
for dead in (
    "MinHeatToFire", "FlameLength", "PushHumanoidDrive", "PushWalkSpeed",
    "YawResponsiveness", "YawResponsivenessDrift", "YawResponsivenessAir",
    "PushResponsiveness", "PushOrientationResponsiveness", "PushMaxForce",
    "HangResponsiveness", "HangOrientationResponsiveness", "HangMaxForce",
    "DriftKick", "Afterburner", "Thrusters",
):
    if re.search(rf"\b{dead}\s*=", config):
        problems.append(f"CartConfig.luau: dead key {dead} is back — wire it up or delete it")

for required in (
    "SteerForce", "SteerDamping", "SteerFullSpeed", "PushSpeedFalloff",
    "StabilityResponsiveness", "HandMaxForce", "ReactionMaxForce",
    "GripBreakDistance", "GripReattachDistance",
):
    if not re.search(rf"\b{required}\s*=", config):
        problems.append(f"CartConfig.luau: required key {required} is missing")

# Check references through the common config aliases. This catches a renamed
# or deleted field even when the Luau compiler (which is non-strict here) is
# happy with it. Nested colour palettes are intentionally not alias-checked.
sections = {}
for section in ("Physics", "Coupling", "VFX", "Wheels", "Scoring", "Audio", "Arena", "Features", "Authority", "Upgrades", "Rig"):
    marker = f"CartConfig.{section} = {{"
    if marker not in config:
        continue
    start = config.index(marker) + len(marker)
    end = config.index("\n}\n", start)
    sections[section] = set(re.findall(r"(?m)^\s*([A-Za-z_]\w*)\s*=", config[start:end]))
# Some tables are augmented by later assignments (Rig.Themes/ThemeOrder).
for section, key in re.findall(r"\bCartConfig\.(\w+)\.(\w+)\s*=", config):
    if section in sections:
        sections[section].add(key)

for f in luau_files():
    text = f.read_text()
    code = re.sub(r"--\[\[.*?\]\]", "", text, flags=re.S)
    code = re.sub(r"--[^\n]*", "", code)
    aliases = {}
    for alias, section in re.findall(
        r"\blocal\s+(\w+)\s*=\s*(?:CartConfig|Cfg)\.((?:\w+\.)*\w+)", code
    ):
        if section in sections:
            aliases[alias] = section
    missing = set()
    for alias, section in aliases.items():
        for key in re.findall(rf"\b{re.escape(alias)}\.([A-Za-z_]\w*)", code):
            if key not in sections[section]:
                missing.add(f"{alias}.{key} (expected in {section})")
    for section, key in re.findall(r"\bCartConfig\.(Physics|Coupling|VFX|Wheels|Scoring|Audio|Arena|Features|Authority|Upgrades|Rig)\.([A-Za-z_]\w*)", code):
        if key not in sections.get(section, set()):
            missing.add(f"CartConfig.{section}.{key}")
    for ref in sorted(missing):
        problems.append(f"{f.relative_to(ROOT)}: unknown config reference {ref}")

# The runtime rig and its software-render counterpart must expose the same
# coupling/stability attachments.
rig_attachments = set(re.findall(r'attachment\("([^"]+)"', rig_src))
py_rig = (ROOT / "tools" / "rig_def.py").read_text()
py_attachments = set(re.findall(r'(?m)^\s*A\("([^"]+)"', py_rig))
for name in (
    "DriveAnchor", "StabilityAnchor", "GripPush", "GripHang",
    "GripLeft", "GripRight", "GripHangLeft", "GripHangRight",
):
    if name not in rig_attachments:
        problems.append(f"CartRig.luau: missing attachment {name}")
    if name not in py_attachments:
        problems.append(f"tools/rig_def.py: missing attachment {name}")

# ── DriveState contract ──────────────────────────────────────────────────────
drive = (SRC / "client" / "CartDrive.client.luau").read_text()
if "DriveState.state = driveState" not in drive:
    problems.append("CartDrive.client.luau: does not publish state via the DriveState module")
if not (SRC / "client" / "DriveState.luau").exists():
    problems.append("src/client/DriveState.luau is missing but CartDrive/HUDs require it")

# Steering is produced by differential hand forces, not by writing yaw or an
# all-axes orientation target. Keep that invariant explicit in the cheap check.
if "align.AlignType = Enum.AlignType.PrimaryAxisParallel" not in drive:
    problems.append("CartDrive.client.luau: stability alignment is not primary-axis-only")
if "align.PrimaryAxis = up" not in drive:
    problems.append("CartDrive.client.luau: stability target is not updated from the ground normal")
if "align.SecondaryAxis = flatFwd" not in drive:
    problems.append("CartDrive.client.luau: stability secondary axis must preserve forward heading")
if "rayParams.FilterDescendantsInstances = exclusions" not in drive:
    problems.append("CartDrive.client.luau: ground rays must exclude the avatar as well as the cart")
if "align.CFrame =" in drive:
    problems.append("CartDrive.client.luau: an all-axes CFrame target is back")
if re.search(r"driveState\.yaw\s*(?:\+=|-=|=\s*driveState\.yaw)", drive):
    problems.append("CartDrive.client.luau: scripted yaw integration is back")
if "zoneParams.FilterType = Enum.RaycastFilterType.Exclude" not in drive:
    problems.append("CartDrive.client.luau: arena zone queries must exclude the cart")
if "pullParams.FilterType = Enum.RaycastFilterType.Exclude" not in drive:
    problems.append("CartDrive.client.luau: camera pull-in queries must exclude the character/cart")
# VectorForce is attachment-relative. Keep the world-basis -> attachment-basis
# conversion together; otherwise slopes and loops reverse environment forces.
if "driveAtt.WorldCFrame.Rotation:Inverse() * worldForce" not in drive:
    problems.append("CartDrive.client.luau: environment force is not converted to DriveAnchor space")
if "rightDir * (latAccel * mass)" not in drive or "flatFwd * ((dragAccel + boostAccel) * mass)" not in drive:
    problems.append("CartDrive.client.luau: environment force must use the measured right/forward basis")
if "UserInputService.WindowFocusReleased:Connect(function()" not in drive:
    problems.append("CartDrive.client.luau: focus loss must clear latched drive input")
coupling_src = (SRC / "client" / "CharacterCoupling.luau").read_text()
if "position.ReactionForceEnabled = false" not in coupling_src:
    problems.append("CharacterCoupling.luau: hand position constraints must not add a second cart force")
if "force.Attachment0 = grip" not in coupling_src:
    problems.append("CharacterCoupling.luau: phase changes must move forces to the active grips")

# Presentation/lifecycle regressions that compilation alone cannot catch.
touch = (SRC / "client" / "TouchControls.client.luau").read_text()
if "UserInputService.WindowFocusReleased:Connect(clearTouchInput)" not in touch:
    problems.append("TouchControls.client.luau: focus loss must release held touch controls")
audio = (SRC / "client" / "CartAudio.client.luau").read_text()
if "if on and volume > 0.01 and masterVol() > 0 then" not in audio:
    problems.append("CartAudio.client.luau: setLoop must honor its enabled argument and mute")
if "cart:GetAttribute(\"OwnerUserId\") ~= player.UserId" not in audio:
    problems.append("CartAudio.client.luau: remote mixer must skip the local owner's cart")
if "payload.kind ~= \"impact\"" not in audio or "payload.kind ~= \"bell\"" not in audio:
    problems.append("CartAudio.client.luau: remote one-shots must use CartMeta events")
server = (SRC / "server" / "CartServer.server.luau").read_text()
if "local currentName = cart:GetAttribute(\"Theme\") or \"Classic\"" not in server:
    problems.append("CartServer.server.luau: theme changes must start from the current palette")
if "payload.kind == \"impact\"" not in server or "metaRemote:FireAllClients" not in server:
    problems.append("CartServer.server.luau: impact events must be server-replicated")
if "payload.kind == \"themeCycle\"" not in server or "revision = revision" not in server:
    problems.append("CartServer.server.luau: theme cycles must be ordered and revisioned")
vfx_client = (SRC / "client" / "CartVFXClient.client.luau").read_text()
if "CartVFX.impact(cart" not in vfx_client:
    problems.append("CartVFXClient.client.luau: remote impacts must reach CartVFX.impact")

for f in luau_files():
    text = f.read_text()
    for old_call in ("CartUpgrades.step", "CartUpgrades.ensureFlames", "CartUpgrades.updateFlames", "CartUpgrades.hasAfterburner"):
        if old_call in text:
            problems.append(f"{f.relative_to(ROOT)}: removed engine call {old_call} is still present")

if problems:
    print(f"{len(problems)} PROBLEM(S):")
    for p in problems:
        print("  -", p)
    sys.exit(1)
print(f"static checks passed ({len(rig_mounts)} rig mounts, all attach targets resolve)")
