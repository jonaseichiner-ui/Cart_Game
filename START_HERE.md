# START HERE

This archive is **flat on purpose** — every file sits at the top level, no folders, so it can
be uploaded from a phone in one go.

It contains a complete Roblox game project: a voxel shopping cart with drift physics, an
upgrade system, VFX, scoring, and a character who rides along behind it.

---

## If you only want to play it

Open **`CartGame.rbxlx`** in Roblox Studio → press **Play**. Nothing else is required: no
plugins, no uploaded assets, no setup. The arena, the carts and all 16 scripts build
themselves at runtime.

That single file is the whole game. Everything else in this archive is the source it was
built from, plus the notes.

---

## If you are an AI agent taking over

Read in this order:

1. **`AGENTS.md`** — everything: what the game is, the 9 golden rules (the invariants that keep
   the cart drivable, each with the version in which breaking it caused a bug), the runtime
   architecture, the numbers that matter, a file-by-file map, recipes for common changes, and
   the list of approaches that were already tried and rejected.
2. **`src/shared/CartConfig.luau`** — every tunable number in the project lives in this one file.
3. **`README.md`** — the human-facing overview (features, controls, how it drives).
4. **`CHANGELOG.md`** — why the current values are what they are.

Rules of engagement: `src/` is the source of truth, `CartGame.rbxlx` is generated (never
hand-edit it), no magic numbers outside `CartConfig.luau`, and verify with the tools before
claiming anything works (see below).

---

## Restoring the folder tree

The project expects this layout. Copy the files back into these paths — it takes a minute and
nothing breaks if you skip it, because the place is already built.

| File | Belongs in |
|---|---|
| `CartGame.rbxlx` | root |
| `AGENTS.md` · `README.md` · `CHANGELOG.md` · `LICENSE` · `.gitignore` · `default.project.json` | root |
| `CartConfig.luau` · `CartRig.luau` · `CartWheels.luau` · `CartUpgrades.luau` · `CartVFX.luau` · `CartMounts.luau` · `InputRelay.luau` | `src/shared/` |
| `CartServer.server.luau` · `ArenaBuilder.luau` | `src/server/` |
| `CartDrive.client.luau` · `CharacterCoupling.luau` · `CartVFXClient.client.luau` · `CartAudio.client.luau` · `ScoreHud.client.luau` · `DebugHud.client.luau` · `TouchControls.client.luau` | `src/client/` |
| `rig_def.py` · `arena_def.py` · `geom.py` · `make_renders.py` · `make_ui_shot.py` · `sim_check.py` · `coupling_check.py` · `build_place.py` · `verify_place.py` | `tools/` |
| `ci.yml` | `.github/workflows/` |

*(Folder names matter for the Python tools: they locate the source tree relative to
themselves. They are not needed to play.)*

---

## Verifying / rebuilding (after restoring the tree)

```bash
pip install numpy matplotlib pillow
python3 tools/sim_check.py         # 12 assertions on the drive model
python3 tools/coupling_check.py    # does the pusher stay on the cart?
python3 tools/build_place.py       # rebuilds CartGame.rbxlx (needs `rojo` on PATH)
python3 tools/verify_place.py      # parses + compiles the whole place
```

Green = `RESULT: all good`, `verdict: the body stays on the handle`,
`OK -> CartGame.rbxlx (~247 KB)`, `all checks passed`.

There are **no images** in this archive. Renders are generated on demand by
`tools/make_ui_shot.py` + `tools/make_renders.py` into `docs/renders/`.

---

## Facts

| | |
|---|---|
| Version | 0.6.3 (`CartConfig.Version`) |
| Place contents | 109 parts, 16 scripts, 5 folders, ~247 KB |
| Engine | Roblox / Luau, `--!nonstrict`, R15 · R6 · Rthro |
| License | MIT |
