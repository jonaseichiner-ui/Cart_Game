# AGENTS.md — handover notes

Everything an AI agent (or a new human) needs to work on this repository without
re-deriving it. Written in English on purpose. If anything here disagrees with the code,
**the code wins** — and then fix this file in the same commit.

---

## 0. TL;DR

| | |
|---|---|
| What | A Roblox place: a voxel shopping cart with drift physics, upgrades, VFX, scoring and a pusher who rides along. |
| Engine | Roblox (Luau). R15, R6 and Rthro avatars all work. |
| Deliverable | `CartGame.rbxlx` in the **repository root**. Open in Studio → Play. No plugins, no uploaded assets. |
| Version | `CartConfig.Version` in `src/shared/CartConfig.luau` (currently `0.7.0`). |
| Place contents | 231 parts, 17 scripts, 5 folders, ~433 KB. |
| Source of truth | `src/`. `CartGame.rbxlx` is **generated** — never hand-edit it. |
| Numbers | `src/shared/CartConfig.luau` only. No magic numbers elsewhere. |
| Verify | `python3 tools/sim_check.py && python3 tools/coupling_check.py && python3 tools/build_place.py && python3 tools/verify_place.py` |
| Images | **Not committed.** Renders are generated on demand into `docs/renders/` (git-ignored). |

---

## 1. What the game is

Player gets a shopping cart. WASD drives the **cart**, not the character: the character is
welded-together-with-springs to the handle and goes wherever the cart goes. Under
34 studs/s he runs behind it; above that his feet leave the ground and he dangles off the
back, whipping outward through corners. The arena is one 1024×1024 baseplate with two ramps
and a 16-stud loop-the-loop. Upgrades: roof afterburner (heat + overheat lockout) and side
drift thrusters. There is drift scoring, airtime scoring, camera shake, an audio bed, four
paint palettes, touch controls and a light server-side anti-cheat.

The user's requirements that shaped it (still binding):

- Push-style: character pushes from behind, feet leave the ground at speed, flung out on turns.
- Animations are **required**, not decorative.
- Must stay expandable: everything new bolts onto the cart's named mount points.
- Must be R15 compatible.
- Compact arena: **1 big + 1 small ramp** (side by side) plus the loop. No ramp pack.
- Cart must be visibly big (Scale 1.5), not a third of the player.
- Smoke is white. **Trail is white/solid — never black, never striped.**
- Cart palette is **Classic**. The Rusty palette must never be auto-applied.
- Must stop and steer responsively at spawn. The pusher must actually travel with the cart.

---

## 2. Golden rules

**G1 — `src/` is the source of truth.** `CartGame.rbxlx` is a build artefact.
`tools/build_place.py` regenerates it from `src/` + `tools/arena_def.py` through a throwaway
`.build/` directory (deleted afterwards, git-ignored). Never edit the place by hand; the next
build overwrites it.

**G2 — One config file.** Every tunable lives in `CartConfig.luau`. If you need a new number,
add it there with a unit comment. `tools/rig_def.py` parses that file and the render tools
**fail loudly** when a render drifts from the code.

**G3 — The humanoid must never walk.** A humanoid calling `Move()`/walking into the coupling
pushes the cart forever; the player can never stop. This was the v0.4 bug. The body is
`PlatformStand = true` for the whole ride and is moved by constraints only. Do not "simplify"
this back to humanoid walking, and do not disable the player's `PlayerModule` controls either
(that risked freezing the player with no controls — v0.4.1).

**G4 — The angles are computed, not eyeballed.** Every rotation in `CartRig`/`arena_def` comes
from a formula; `verify_place.py` asserts the CFrame rotations are orthonormal and that the
ramps sit flush on the ground.

**G5 — Scaling never changes mass.** `Scale` multiplies sizes, and `Density` is divided by
`Scale³` so mass stays ~26. Scaling the cart must not change how it drives.

**G6 — Grips are pinned to the avatar, not to the cart.** `GripPush` sits at the world height
of an R15 chest (3.15) and `GripHang` at 2.55; do **not** multiply these by `Scale`. On the
client the character's own grip attachments are built at runtime from that character's
measured standing height, which is what makes R6/Rthro work.

**G7 — One collider.** `Chassis` is the only colliding part on the cart, and it must reach the
ground (`ChassisSize.Y = 2 * RideHeight`). Otherwise gravity sinks the rig and buries the
casters. Wheels are visual only (`Wheels.UseJoints = false` welds the casters).

**G8 — Traffic is client-owned, server-watched.** The owner's client applies all forces and has
network ownership of its cart. The server samples speed/teleports at 4 Hz
(`CartConfig.Authority`) and writes `CheatFlags`; it never drives the cart.

**G9 — No images in the repo.** `tools/make_renders.py` and `tools/make_ui_shot.py` generate
everything into `docs/renders/`, which is git-ignored. Do not commit PNGs; the definition of
"what it looks like" is code.

---

## 3. How to work here

```bash
# 1. compile every script (Luau, no Studio needed)
for f in $(find src -name '*.luau'); do luau-compile --binary "$f" >/dev/null || echo "FAIL $f"; done

# 2. physics + coupling sims (pure Python, no Roblox)
python3 tools/sim_check.py         # 15 assertions on the drive model
python3 tools/coupling_check.py    # does the pusher stay on the cart?

# 3. regenerate everything derived from src/
python3 tools/make_ui_shot.py                          # -> docs/renders/touch_layout.png
MPLCONFIGDIR=/tmp/mpl python3 tools/make_renders.py   # -> docs/renders/*.png (ignored)
python3 tools/build_place.py                           # -> ./CartGame.rbxlx
python3 tools/verify_place.py                          # parses + compiles the whole place
```

Prerequisites: Python 3.9+ with `numpy`, `matplotlib`, `pillow`; `rojo` on `PATH` (or
`/tmp/rojo/rojo`); `luau-compile` on `PATH` (or `LUAU_COMPILE=...`, or `/tmp/luaubin/luau-compile`).

**Green looks like:** `RESULT: all good` (sim), `verdict: the body stays on the handle`
(coupling), `OK -> CartGame.rbxlx (~247 KB)`, and `checked CartGame.rbxlx: 109 parts, 17
scripts, 5 folders … all checks passed` (verify, which also prints
`compiled 17 scripts with luau-compile`).

CI (`.github/workflows/ci.yml`) runs the same thing in two jobs: `sim` (Python only: sims,
coupling, static checks) and `build` (downloads pinned Rojo 7.4.4 + Luau 0.640, builds,
fails if the committed `CartGame.rbxlx` differs from a fresh build, verifies, uploads the place).
Both sim scripts exit non-zero on failure. `verify_place.py` also fails (rather than skipping)
when `luau-compile` is missing, unless `VERIFY_SKIP_COMPILE=1` is set explicitly.

---

## 4. Runtime architecture

```
Server                                          Client (per player)
──────                                          ────────────────────
CartServer.server.luau                          CartDrive.client.luau   ← the physics
 ├ optionally builds the arena                   ├ reads input (kb/gamepad/touch)
 ├ spawns one cart per player into               ├ applies 3 local forces + AlignOrientation
 │   workspace.Carts (CartRig.build)             ├ drift state machine, afterburner, thrusters
 ├ installs upgrades (CartUpgrades.installAll)   ├ owns _G.CartDriveState (debug mirror)
 ├ gives network ownership to that player        └ drives CharacterCoupling
 ├ places the character behind its own cart     CharacterCoupling.luau  ← the pusher
 └ 4 Hz anti-cheat sampling                        ├ PlatformStand + AlignPosition/Orientation
ArenaBuilder.luau (arena parts on the server)      ├ runtime grips, run/dangle animations
                                                   └ watchdog release

              CartVFXClient → CartVFX    (smoke, trail, dust)
              CartAudio                  (rolling, screech, boom, whoosh)
              ScoreHud / DebugHud        (drift+air score, F3 overlay)
              TouchControls → InputRelay (phone UI, feeds CartDrive)
```

Object tree in the built place:

```
ReplicatedStorage.CartGame.*        (7 shared modules)
ServerScriptService.CartGame.{CartServer, ArenaBuilder}
StarterPlayer.StarterPlayerScripts.CartGame.{CartDrive, CharacterCoupling, CartVFXClient,
    CartAudio, ScoreHud, DebugHud, TouchControls, DriveState}
Workspace.{Baseplate, SpawnLocation, Ramps, CartSpawns, Carts}
```

Lifecycle: player joins → `CartServer` builds the cart at the next pad → `PivotTo` on the
client puts the character behind it → `CartDrive` waits for `workspace.Carts.<cartNameFor(player)>`
and starts → coupling binds on `CharacterAdded` → on death/leave the cart is cleaned up and
controls are restored.

**Interfaces not to break:** `CartRig.build(cframe, theme)` (Model), the `GripPush`/`GripHang`/
`Mount_*`/`TrailL`/`TrailR` attachment names, `cart.PrimaryPart` = `Chassis`, the
`OwnerUserId`/`OwnerName`/`SpawnSlot`/`CheatFlags`/`Scale` attributes, and the shape of the
`DriveState.state` table (mirrored to `_G.CartDriveState` for debugging)
(the HUDs read `speed/slip/drifting/grounded/hang/throttle/steer/couplePhase/coupleDistance`).

---

## 5. The coupling (the part that broke three times)

`src/client/CharacterCoupling.luau`. The character's `HumanoidRootPart` gets an `Attachment`
plus `AlignPosition` + `AlignOrientation` (TwoAttachments mode) pointing at a runtime
attachment on the chassis. `humanoid.PlatformStand = true` so nothing else can move the body.

- **PUSH** (`speed < 34`): target = grip at chest height, `Responsiveness = 48`, run cycle at
  `clamp(speed/15, 0.5, 2.4)`, body leans into the throttle, rolls with the slip.
- **HANG** (`speed ≥ 34`, hysteresis 9 studs/s on the way down): target = grip 0.55·Scale lower
  and further back, body pitched 58° back, orientation spring `7.5` so he swings wide.
- Animations are the character's **own** `run`/`fall` ids, read out of its `Animate` script at
  bind time (`charAnimId`), falling back to hard-coded R15/R6 ids. `AnimationPriority.Action`.
- **Watchdog:** if the cart does >18 studs/s and the body is >14 studs behind for 1.5 s, the
  coupling releases itself (forces zeroed, `PlatformStand = false`, `WalkSpeed = 16`) and warns.
  A player can never be dragged or frozen.
- Measured behaviour (`tools/coupling_check.py`): the chest never trails more than **1.7 studs**,
  using **5 %** of its 260 k force budget. If you change `PushResponsiveness` /
  `HangResponsiveness`, re-run that tool and update `README.md` + `CHANGELOG.md`.

Do not retry: humanoid walking, `Motor6D.Transform`-driven fake run cycles, disabling the
player's controls, or welding the character rigidly (it kills the swing).

---

## 6. VFX rules

`src/shared/CartVFX.luau` + `src/client/CartVFXClient.luau`.

- Smoke: **white** (`SmokeColor = 0xFFFFFF`; the "hot caster" tint is 0xFFFCF5).
- Trail: **white, one solid colour**, `TrailStripes = 0`. No black, no banding — this was an
  explicit user correction against v0.5.0 and it must not come back.
- Puffs are pixel-ish squares (`px`/`pxRange`/`pxSeq` helpers), radii ≤ ~0.25.
- All colours and rates are in `CartConfig.VFX`; the emitters are created by `CartVFX.attach(model)`.

---

## 7. Arena

`tools/arena_def.py` generates it, `ArenaBuilder.luau` builds it in-game (same layout).
Baseplate 1024×20×1024; `SpawnLocation` 16×16 at `(0, 0.5, 78)`; six flat cart pads
`(9, 0.12, 11)` spaced 17 studs apart; `BigRamp` 26×1.2×52 at x −19, 22°; `SmallRamp`
15×1.2×28 at x 17, 15°; one loop at `(26, ·, −78)`, radius 8, width 15, thickness 0.8,
48 slabs, φ from 3° to 357°, ~16 studs tall, entry drift 12 studs sideways.

The loop's **inner surface is flush with the ground at the entry** (no lip) and needs
~88 studs/s to clear — that is why the entry angle stays small (3°) and the approach is long.
`verify_place.py` checks the lowest slab centre (−1.2…0.6), the top (~16.8) and the slab count.

---

## 8. Numbers that matter

| Thing | Value |
|---|---|
| `Rig.Scale` | 1.5 (whole cart; density ÷ Scale³ keeps mass ~26) |
| Chassis collider | 1.6 × 1.24 × 2.3 rig units → **2.4 × 1.86 × 3.45** studs, at y ≈ 0.93 |
| Cart height | 0.03 … 3.96 studs |
| `GripPush` / `GripHang` | `(0, 3.15, 3.0)` / `(0, 2.55, 3.97)` (world, **not** scaled) |
| `Mount_Handle` | `(0, 4.17, 2.1)` |
| `Mount_Front` / `Mount_Left` / `Mount_Right` | `(0, 1.74, −2.34)` / `(−1.67, 2.27, 0)` / `(1.67, 2.27, 0)` |
| `Mount_Top` / `Mount_Belt` | `(0, 3.76, 0)` / `(0, 1.59, 0)` |
| `TrailL` / `TrailR` | `(∓1.5, 1.14, 1.62)` |
| Top speed / accel / brake | 96 / 145 / 132 studs/s² |
| Grip lateral (normal / drift / air) | 17 / 6.0 / 0.15 |
| Steering | `SteerRate 1.75` rad/s, full authority at 34 studs/s, floor 0.45 |
| Drift enter/exit slip | 0.30 / 0.12 rad, min speed 24 |
| Afterburner | +95 accel, +26 cap, heat 34/s, cool 24/s, lockout 1.8 s |
| Thrusters | 62 lateral, min slip 0.12, min speed 26 |
| HANG threshold | 34 studs/s |
| Authority | 4 Hz, 45 speed tolerance, 150 stud teleport, 3 strikes |

Simulated results (don't regress them): top 94.0, cornering slip 5.9°, drift slip 21.3°,
drift+thrusters 31.3°, afterburner peak 122.9, authority ceiling 167.

---

## 9. File map

### `src/shared/` (7 modules, on the server and every client)

| File | Responsibility |
|---|---|
| `CartConfig.luau` | Every tunable: `Version`, `Features`, `Rig` (incl. `Scale`, themes), `Wheels`, `Physics`, `Upgrades`, `Authority`, `Scoring`, `VFX`, `Coupling`, `Arena`, `Audio`. |
| `CartRig.luau` | Builds the cart Model from parts: basket wire grid, frame, handle, casters, the single `Chassis` collider, and all attachments (`GripPush`, `GripHang`, `Mount_*`, `TrailL/R`, `Thrust`). Applies `Scale` via `scaledSize`/`scaledCF` and `gripY`. |
| `CartWheels.luau` | Spin + caster swivel (`AlignOrientation` per caster, `CasterSteerMax 0.62`). |
| `CartUpgrades.luau` | `installAll(model)` builds the afterburner and thrusters on the mount points, and applies their forces (`applyForces`). |
| `CartVFX.luau` | Smoke/trail/dust emitters, pixel-square helpers, palette from config. |
| `CartMounts.luau` | Public API for adding your own mountable part: `addMount`, named attachment access, weld helpers. |
| `InputRelay.luau` | Per-client mailbox so `TouchControls` can feed `CartDrive` (ModuleScripts are cached per client). |

### `src/server/`

| File | Responsibility |
|---|---|
| `CartServer.server.luau` | Arena (optional), one cart per player, upgrades, network ownership, spawn placement behind the cart, fall-out reset, 4 Hz anti-cheat → `CheatFlags`. |
| `ArenaBuilder.luau` | Builds baseplate/ramps/pads/loop in-game (same geometry as `tools/arena_def.py`). |

### `src/client/`

| File | Responsibility |
|---|---|
| `CartDrive.client.luau` | The physics: 3 local forces (thrust −Z, lateral grip +X, downforce −Y), `AlignOrientation` for yaw, drift state machine, upgrades, ground/air detection, reset, publishes `DriveState.state` (plus the `_G.CartDriveState` debug mirror). |
| `CharacterCoupling.luau` | See §5. |
| `CartVFXClient.client.luau` | Ticks the VFX from drive state (slip, speed, grounded). |
| `CartAudio.client.luau` | Rolling/screech/boom/whoosh; `M` mutes. |
| `ScoreHud.client.luau` | Drift chain + airtime score with combo multiplier. |
| `DebugHud.client.luau` | F3 overlay: speed, slip, drift, grip, ground, phase, throttle/steer, coupling. |
| `TouchControls.client.luau` | Phone UI (drawn at the coordinates `make_ui_shot.py` renders). |
| `DriveState.luau` | Shared mailbox for the live drive-state table (CartDrive publishes; HUDs/audio read). |

### `tools/` (Python, all runnable without Studio)

| File | Responsibility |
|---|---|
| `rig_def.py` | Reimplements `CartRig.luau`'s part list for the renderer; parses `CartConfig.luau` and reports drift; `THEMES`, `build_cart`, `build_afterburner`, `build_thrusters`. |
| `arena_def.py` | The arena part list; `build()` is consumed by `build_place.py`. |
| `geom.py` | Small software renderer: projection, Lambert shading, painter sort, contact shadows, `grid_image`. |
| `make_renders.py` | 12 renders into `docs/renders/` (turnaround, hero, boosted, themes, VFX, scale, coupling, rig map, exploded, arena plan/3q, overview). |
| `make_ui_shot.py` | The touch layout render. |
| `sim_check.py` | 15 assertions on the drive model (top speed, turn direction, slip, coast-down, brake/reverse, steering reversal, thrusters, afterburner + lockout, authority headroom). Tunables are parsed from CartConfig.luau; the script exits non-zero on failure. |
| `coupling_check.py` | Follow-spring simulation: trail per phase, force vs budget, watchdog margin. |
| `build_place.py` | Writes arena JSON + a Rojo project into `.build/`, runs `rojo build` → `./CartGame.rbxlx`, deletes `.build/`. |
| `verify_place.py` | Parses the `.rbxlx`: orthonormal CFrames, no NaNs/degenerate sizes, ramps flush, loop geometry, every script has source and **compiles** (fails if `luau-compile` is missing, unless `VERIFY_SKIP_COMPILE=1`). |
| `static_checks.py` | Cross-file invariants: every `CartMounts` target resolves to a real mount, no double-prefixed mount names, no dead CartConfig keys, DriveState contract present. |

---

## 10. Recipes

- **Tune the feel** → edit `CartConfig.Physics`, then `sim_check.py`, then `build_place.py`.
- **Add an upgrade** → geometry in `CartUpgrades` on a `Mount_*` attachment, forces in
  `applyForces`, numbers in `CartConfig.Upgrades`, mount capacity documented in `CartMounts`.
- **Change the cart's look** → `CartRig.luau` (+ `tools/rig_def.py` to match), then
  `make_renders.py` — it will complain if the two disagree.
- **Change the arena** → `tools/arena_def.py` **and** `ArenaBuilder.luau`, then
  `build_place.py` + `verify_place.py`.
- **Add VFX** → `CartConfig.VFX` + `CartVFX.luau`; keep smoke/trail white.
- **Change the coupling** → §5, then `coupling_check.py`, and update the numbers in
  `README.md`/`CHANGELOG.md`.
- **Release** → bump `CartConfig.Version`, add a `CHANGELOG.md` entry, run the whole chain,
  commit, then build the single-file archive from the commit (no working-tree noise):
  `git archive --format=zip -o CartGame-vX.Y.Z.zip HEAD` — it contains exactly the tracked
  tree, so it can never contain stale images or `.git`.

---

## 11. Known limitations / deliberately not done

- **Audio IDs are placeholder** (the mix is complete: server-created roll/drift/boost/wind/
  impact/bell beds spatialise for everyone; `CartAudio` adopts them). Drop in uploaded ids.
- **Custom animation clips are wired but not shipped.** `CartConfig.Coupling.Animations`
  wins when set, then the avatar's own run/idle/fall, then built-ins; push idles at rest,
  braces under braking and dips on landing procedurally.
- **Anti-cheat is light.** Speed/teleport sampling only; no raycast validation.
- **Persistence is best-score + theme only** (DataStore `CartGameMeta_v1`, pcall-safe, plus
  `leaderstats` Points/Best). No shop/economy yet; upgrades are still fitted at spawn.
- **No mobile-specific tuning** beyond the touch layout.
- Nothing has been playtested inside Roblox by the agent that wrote it — the physics is
  verified by simulation, not by feels. If something feels wrong, say at which speed.

---

## 12. Conventions and contributing

Issues and pull requests are welcome. Three rules: `src/` is the source of truth (§2 G1–G2),
run the chain before you commit (§3), and keep the language English in code, comments and docs.

- Luau, `--!nonstrict`, **tabs**, one module per file, `local` everywhere, no globals except
  the documented `_G.CartDriveState` debug mirror.
- Client owns the driving; the server owns what it validates. New server behaviour goes in
  `CartServer`, not in a client script.
- Python: stdlib + `numpy`/`matplotlib`/`pillow`, `snake_case`, no frameworks, exit non-zero on
  a failed check (CI depends on it).
- Commits: imperative subject, one logical change. Update `CHANGELOG.md` for anything a player
  can feel.
- Language: code, comments and docs are **English**.
