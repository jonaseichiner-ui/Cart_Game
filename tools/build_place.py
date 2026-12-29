#!/usr/bin/env python3
"""
build_place.py — writes the arena models + a Rojo project into a throwaway build
directory, calls `rojo build`, and drops the finished place in the repository root:

    CartGame.rbxlx        <- the deliverable, always here
    src/ tools/ docs/     <- everything else

No generated files are left behind: the scratch directory is removed again.

Run from the repo root:  python3 tools/build_place.py
"""
import json
import pathlib
import shutil
import subprocess
import sys

sys.path.insert(0, str(pathlib.Path(__file__).parent))

import arena_def  # noqa: E402

ROOT = pathlib.Path(__file__).resolve().parent.parent   # repository root
SCRATCH = ROOT / ".build"                                # throwaway, deleted at the end
MODELS = SCRATCH / "models"
ROJO = shutil.which("rojo") or "/tmp/rojo/rojo"


def cframe_array(part):
    R = part.rot
    p = part.pos
    return [round(float(p[0]), 4), round(float(p[1]), 4), round(float(p[2]), 4),
            round(float(R[0, 0]), 5), round(float(R[0, 1]), 5), round(float(R[0, 2]), 5),
            round(float(R[1, 0]), 5), round(float(R[1, 1]), 5), round(float(R[1, 2]), 5),
            round(float(R[2, 0]), 5), round(float(R[2, 1]), 5), round(float(R[2, 2]), 5)]


def part_json(item):
    part = item["part"]
    props = {
        "Size": [round(float(v), 4) for v in part.size],
        "CFrame": cframe_array(part),
        "Anchored": True,
        "CanCollide": bool(item["collide"]),
        "Material": item["material"],
        # Rojo's implicit Color3 is 0-1 floats; >1 clamps to white
        "Color": [round(float(c) / 255.0, 4) for c in part.color],
        "TopSurface": "Smooth",
        "BottomSurface": "Smooth",
    }
    if not item["collide"]:
        # gameplay zones (boost pads, oil, delivery...) stay queryable so
        # CartDrive's overlap scans can find them; pure decoration does not.
        props["CanQuery"] = bool(item.get("query", False))
        props["CanTouch"] = False
    return {"Name": item["name"], "ClassName": "Part", "Properties": props}


def spawn_json(item):
    d = part_json(item)
    d["ClassName"] = "SpawnLocation"
    d["Properties"]["Neutral"] = True
    d["Properties"]["Duration"] = 0
    d["Properties"]["AllowTeamChangeOnTouch"] = False
    return d


def strip_name(d):
    d = dict(d)
    d.pop("Name", None)
    return d


def write(path, data):
    path.write_text(json.dumps(data, indent=1))
    print("  wrote", path.relative_to(ROOT))


def main():
    if not pathlib.Path(ROJO).exists() and shutil.which(ROJO) is None:
        print(f"error: rojo not found (looked for {ROJO!r}). Install Rojo 7.x and put it on PATH:",
              file=sys.stderr)
        print("  cargo install rojo   # or download a release binary from github.com/rojo-rbx/rojo", file=sys.stderr)
        return 2
    if SCRATCH.exists():
        shutil.rmtree(SCRATCH)
    MODELS.mkdir(parents=True)
    items = arena_def.build()

    baseplate = [i for i in items if i["name"] == "Baseplate"][0]
    spawn = [i for i in items if i["name"] == "SpawnLocation"][0]
    pads = [i for i in items if i["group"] == "spawn" and i["name"].startswith("CartPad")]
    ramps = [i for i in items if i["group"] not in ("ground", "spawn")]

    print("writing models...")
    write(MODELS / "Baseplate.model.json", strip_name(part_json(baseplate)))
    write(MODELS / "SpawnLocation.model.json", strip_name(spawn_json(spawn)))
    write(MODELS / "CartSpawns.model.json", {
        "ClassName": "Folder",
        "Children": [part_json(p) for p in pads],
    })
    write(MODELS / "Ramps.model.json", {
        "ClassName": "Folder",
        "Children": [part_json(p) for p in ramps],
    })

    lighting_tree = {
        "$className": "Lighting",
        "$properties": {
            "Ambient": [0.36, 0.38, 0.44],
            "OutdoorAmbient": [0.46, 0.48, 0.55],
            "Brightness": 2.2,
            "ClockTime": 16.8,
            "GlobalShadows": True,
            "EnvironmentDiffuseScale": 0.5,
            "EnvironmentSpecularScale": 0.55,
            "FogEnd": 650,
        },
        "Sky": {
            "$className": "Sky",
            "$properties": {
                "CelestialBodiesShown": True,
                "MoonAngularSize": 8,
                "StarCount": 3000,
            },
        },
        "Atmosphere": {
            "$className": "Atmosphere",
            "$properties": {
                "Density": 0.3,
                "Offset": 0.25,
                "Color": [0.75, 0.82, 0.95],
                "Glare": 0.15,
                "Haze": 1.2,
            },
        },
        "BloomEffect": {
            "$className": "BloomEffect",
            "$properties": {
                "Intensity": 0.35,
                "Size": 18,
                "Threshold": 0.9,
            },
        },
        "ColorCorrectionEffect": {
            "$className": "ColorCorrectionEffect",
            "$properties": {
                "Brightness": 0.02,
                "Contrast": 0.06,
                "Saturation": 0.1,
                "TintColor": [1, 0.98, 0.94],
            },
        },
        "SunRaysEffect": {
            "$className": "SunRaysEffect",
            "$properties": {
                "Intensity": 0.07,
                "Spread": 0.75,
            },
        },
    }

    project = {
        "name": "CartGame",
        "tree": {
            "$className": "DataModel",
            "Workspace": {
                "$className": "Workspace",
                "$properties": {
                    "FilteringEnabled": True,
                    "Gravity": 196.2,
                    "StreamingEnabled": True,
                    "StreamingMinRadius": 128,
                    "StreamingTargetRadius": 256,
                },
                "Baseplate": {"$path": "models/Baseplate.model.json"},
                "SpawnLocation": {"$path": "models/SpawnLocation.model.json"},
                "Ramps": {"$path": "models/Ramps.model.json"},
                "CartSpawns": {"$path": "models/CartSpawns.model.json"},
            },
            "ReplicatedStorage": {
                "$className": "ReplicatedStorage",
                "CartGame": {"$path": "src/shared"},
            },
            "ServerScriptService": {
                "$className": "ServerScriptService",
                "CartGame": {"$path": "src/server"},
            },
            "StarterPlayer": {
                "$className": "StarterPlayer",
                "$properties": {"CharacterWalkSpeed": 20, "CharacterJumpPower": 42},
                "StarterPlayerScripts": {
                    "$className": "StarterPlayerScripts",
                    "CartGame": {"$path": "src/client"},
                },
            },
            "Lighting": lighting_tree,
        },
    }
    # paths in a Rojo project are relative to the project file -> it lives in .build/
    project["tree"]["ReplicatedStorage"]["CartGame"]["$path"] = "../src/shared"
    project["tree"]["ServerScriptService"]["CartGame"]["$path"] = "../src/server"
    project["tree"]["StarterPlayer"]["StarterPlayerScripts"]["CartGame"]["$path"] = "../src/client"
    write(SCRATCH / "place.project.json", project)

    print("running rojo build...")
    out = ROOT / "CartGame.rbxlx"
    res = subprocess.run([ROJO, "build", str(SCRATCH / "place.project.json"), "-o", str(out)],
                         cwd=str(SCRATCH), capture_output=True, text=True)
    if res.stdout.strip():
        print(res.stdout.strip())
    if res.returncode != 0:
        print(res.stderr.strip())
        shutil.rmtree(SCRATCH, ignore_errors=True)
        sys.exit(1)
    shutil.rmtree(SCRATCH, ignore_errors=True)
    print(f"OK -> {out.relative_to(ROOT)}  ({out.stat().st_size / 1024:.1f} KB)")

if __name__ == "__main__":
    sys.exit(main())
