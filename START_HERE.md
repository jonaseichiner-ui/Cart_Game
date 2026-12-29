# START HERE

The files are organised into folders (`src/`, `tools/`, `.github/workflows/`, `docs/`) —
see [Repository layout](#repository-layout) below. The game itself still plays from the single
`CartGame.rbxlx` at the repository root.

It contains a complete Roblox game project: a voxel shopping cart with drift physics,
cosmetic accessories, speed/contact-driven VFX, scoring, and a character who physically
pushes and steers it with two hand contacts.

---

## If you only want to play it

Open **`CartGame.rbxlx`** in Roblox Studio → press **Play**. Nothing else is required: no
plugins, no uploaded assets, no setup. The arena, the carts and all 17 scripts build
themselves at runtime.

That single file is the whole game. Everything else in this archive is the source it was
built from, plus the notes.

---

## If you are an AI agent taking over

Read in this order:

1. **`AGENTS.md`** — everything: what the game is, the golden rules (the invariants that keep
   the cart drivable), the runtime architecture, the numbers that matter, a file-by-file map,
   and recipes for common changes.
2. **`src/shared/CartConfig.luau`** — every tunable number in the project lives in this one file.
3. **`README.md`** — the human-facing overview (features, controls, how it drives).
4. **`CHANGELOG.md`** — why the current values are what they are.

Rules of engagement: `src/` is the source of truth, `CartGame.rbxlx` is generated (never
hand-edit it), no magic numbers outside `CartConfig.luau`, and verify with the tools before
claiming anything works (see below).

---

## Repository layout

The project is organised into the standard Rojo shape below. Folder names matter: the
Python tools locate the source tree relative to themselves (`tools/` → repo root → `src/`),
Rojo maps `src/{shared,server,client}` in `default.project.json`, and GitHub only runs CI
from `.github/workflows/`.

| File | Belongs in |
|---|---|
| `CartGame.rbxlx` | root |
| `AGENTS.md` · `README.md` · `START_HERE.md` · `CHANGELOG.md` · `LICENSE` · `.gitignore` · `default.project.json` | root |
| `CartConfig.luau` · `CartRig.luau` · `CartWheels.luau` · `CartUpgrades.luau` · `CartVFX.luau` · `CartMounts.luau` · `InputRelay.luau` | `src/shared/` |
| `CartServer.server.luau` · `ArenaBuilder.luau` | `src/server/` |
| `CartDrive.client.luau` · `CharacterCoupling.luau` · `CartVFXClient.client.luau` · `CartAudio.client.luau` · `ScoreHud.client.luau` · `DebugHud.client.luau` · `TouchControls.client.luau` · `DriveState.luau` | `src/client/` |
| `rig_def.py` · `arena_def.py` · `geom.py` · `make_renders.py` · `make_ui_shot.py` · `sim_check.py` · `coupling_check.py` · `build_place.py` · `verify_place.py` · `static_checks.py` | `tools/` |
| `ci.yml` | `.github/workflows/` |
| generated renders (git-ignored, created on demand) | `docs/renders/` |

---

## Verifying / rebuilding

```bash
pip install numpy matplotlib pillow
python3 tools/sim_check.py         # 14 assertions on the avatar-driven model
python3 tools/coupling_check.py    # do the two hand contacts stay engaged?
python3 tools/static_checks.py     # mounts, config, drive and replication invariants
python3 tools/build_place.py       # rebuilds CartGame.rbxlx (needs `rojo` on PATH)
python3 tools/verify_place.py      # parses + compiles the whole place
```

Green = `RESULT: all good`, `verdict: the hands stay on the handle`,
`OK -> CartGame.rbxlx`, `all checks passed`.

There are **no images** in this repository. Renders are generated on demand by
`tools/make_ui_shot.py` + `tools/make_renders.py` into `docs/renders/`.

---

## Facts

| | |
|---|---|
| Version | 0.8.0 (`CartConfig.Version`) |
| Place contents | 231 parts, 17 scripts, 5 folders, ~438 KB |
| Engine | Roblox / Luau, `--!nonstrict`, R15 · R6 · Rthro |
| License | MIT |
