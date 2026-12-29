# AGENTS.md — handover notes

This file is the architecture handover for the cart game. If it disagrees with
`src/`, the code wins; update this file in the same change.

## 0. Current shape

| | |
|---|---|
| Game | Roblox voxel shopping cart with force-based drift, scoring, cosmetic cargo, VFX, audio, and touch controls. |
| Drive model | The avatar supplies propulsion and differential steering through two force-limited hand contacts. There is no engine, afterburner, thruster, or scripted steering yaw. |
| Deliverable | `CartGame.rbxlx` in the repository root; open in Studio and press Play. |
| Version | `CartConfig.Version` (`0.8.0`). |
| Source of truth | `src/` plus `tools/arena_def.py` and `tools/rig_def.py`. Never hand-edit the generated place. |
| Place structure | 231 static parts, 17 scripts, five folders at the last verified build. |
| Validation | Python physics/static checks, a real Rojo build, and `luau-compile` for every embedded script. Studio playtest remains separate. |
| Images | Generated on demand into ignored `docs/renders/`; do not commit PNGs. |

## 1. Binding design rules

- The player pushes from behind. At speed the avatar enters the hang pose; turning
  uses differential hand effort, not a target heading.
- Animations are part of the presentation: use the avatar's own clips when available,
  with procedural lean/brace/roll/landing poses as fallbacks.
- Keep the cart expandable through its named `Mount_*` attachments.
- R15 is required; hand discovery also handles R6, Rthro, and common custom names.
- The arena has one big ramp, one small ramp, and one loop. Do not add a ramp pack.
- Keep the default cart scale at 1.5 and the Classic palette as the default. Rusty
  must not be auto-applied.
- Smoke is white. The default trail is white and solid (`TrailStripes = 0`); never
  introduce black banding or a striped default trail.
- The cart must stop and steer responsively at spawn, and the pusher must travel
  with it.
- `Chassis` is the only colliding cart part. Scaling changes size, not mass.
- The owner's client owns cart physics; the server only watches speed/teleports.
- Do not commit generated images or hand-edit `CartGame.rbxlx`.

## 2. Golden rules

**G1 — Build from source.** `tools/build_place.py` combines `tools/arena_def.py`,
the Rojo project, and `src/`; its temporary `.build/` directory is removed after
the build.

**G2 — One tuning file.** Put tunables in `src/shared/CartConfig.luau` with units.
`tools/static_checks.py` checks removed keys and unknown config references;
`tools/rig_def.py` checks renderer config parity.

**G3 — No humanoid walking drive.** The coupling sets `PlatformStand = true` and
zero walk speed while engaged. Constraints and explicit forces move the avatar;
do not replace this with `Humanoid:Move()` or a vehicle seat.

**G4 — One rigid cart.** Only `Chassis` collides and it reaches the ground. Visual
basket/cargo/caster parts are massless and non-colliding.

**G5 — Scale preserves mass.** `CartRig` divides density by `Scale³`; keep that
relationship when changing dimensions.

**G6 — Hand contacts are the drive connection.** `GripLeft`/`GripRight` and their
hang counterparts are attachments, not extra colliders. The active pair receives
capped forces; the avatar receives the paired opposite reaction. A secondary
avatar-only stance stabilizes the body, never the cart.

**G7 — Yaw is physical.** Do not write `driveState.yaw`, integrate steering into
heading, or assign an all-axes `AlignOrientation.CFrame` target. `StabilityAnchor`
aligns only the cart's local up axis to the measured ground normal.

**G8 — Query filters are explicit.** Ground, zone, skid, and camera rays/overlaps
must exclude the relevant cart or character; otherwise they can miss arena parts.

**G9 — Respect force coordinate spaces.** `VectorForce` is attachment-relative here.
Build environment acceleration in the measured world basis, then convert the complete
vector with `DriveAnchor.WorldCFrame.Rotation:Inverse()`; never mix world components
with local X/Y/Z. Impact, bell, and theme notifications use server-replicated events.

## 3. Commands

```bash
# Fast checks (Python requirements only)
python3 tools/sim_check.py         # 14 assertions
python3 tools/coupling_check.py    # two-hand contact and force budgets
python3 tools/static_checks.py     # mounts, config schema, drive invariants

# Derived assets and the real place
python3 tools/make_ui_shot.py
MPLCONFIGDIR=/tmp/mpl python3 tools/make_renders.py
python3 tools/build_place.py
python3 tools/verify_place.py
```

Prerequisites are Python 3.9+ with `numpy`, `matplotlib`, and `pillow`, Rojo 7.x,
and `luau-compile`. `build_place.py` looks for `rojo` on `PATH` or `/tmp/rojo/rojo`.
`verify_place.py` accepts `LUAU_COMPILE=...`; its fallback is `/tmp/luaubin/luau-compile`.

A green run includes `RESULT: all good`, `verdict: the hands stay on the handle`,
`static checks passed`, `OK -> CartGame.rbxlx`, `compiled 17 scripts`, and
`all checks passed`. The verifier also compares every embedded source file with
`src/` and every static part transform/size with `tools/arena_def.py`.

CI runs the fast checks and a pinned Rojo/Luau build. It fails if a fresh build
differs from the committed place. Studio testing is still needed for animation
feel, network ownership, and ramp/loop handling.

## 4. Runtime architecture

```
Server                                      Client (owner)
──────                                      ──────────────
CartServer.server.luau                      CartDrive.client.luau
 ├ optional simplified ArenaBuilder          ├ keyboard/gamepad/touch input
 ├ spawns CartRig carts in workspace.Carts   ├ environment forces + ground probing
 ├ installs cosmetic CartUpgrades            ├ primary-axis stability constraint
 ├ gives network ownership                   ├ CharacterCoupling
 ├ places avatar behind its cart             │  two hand constraints + capped forces
 └ 4 Hz authority sampling                   └ publishes DriveState.state

CartVFXClient -> CartVFX / CartWheels
CartAudio -> replicated beds + local feedback + CartMeta one-shot events
ScoreHud / DebugHud / TouchControls -> InputRelay
```

The built place contains:

```
ReplicatedStorage.CartGame.*                 (7 shared modules)
ServerScriptService.CartGame.{CartServer, ArenaBuilder}
StarterPlayer.StarterPlayerScripts.CartGame.* (8 client modules)
Workspace.{Baseplate, SpawnLocation, Ramps, CartSpawns, Carts}
```

Important interfaces are `CartRig.build(cframe, theme)`, `cart.PrimaryPart =
Chassis`, the `GripPush`/`GripHang`/`GripLeft`/`GripRight`/hang/`Mount_*`/`Trail*`
attachments, the ownership/spawn/scale attributes, and the `DriveState.state`
table (also mirrored to `_G.CartDriveState` for debugging).

## 5. Coupling and drive model

`CharacterCoupling.luau` discovers left/right hand parts (including R6's
`"Left Arm"` names), creates hand attachments and force-limited
`AlignPosition`/`AlignOrientation` constraints, and creates two `VectorForce`
instances on the active cart grips. Phase changes move both constraints and
forces between push and hang grips.

- **Push:** average hand force drives forward/brake/reverse; their difference
  produces yaw torque. Damping uses angular velocity around the chassis' local
  up axis, so it remains meaningful on slopes.
- **Hang:** above the configured speed threshold, or while airborne, the hands
  use the lower/rear hang grips and the avatar swings procedurally.
- **Contact hysteresis:** break at 4.5 studs and reattach at 2.5 by default.
  A sustained root-distance watchdog releases the coupling instead of freezing
  the player; reset explicitly re-engages it.
- **Reaction:** each handle is capped at `HandMaxForce`; if the combined reaction
  exceeds `ReactionMaxForce`, both handle forces are scaled together so the
  avatar reaction remains equal and opposite.
- **Animation:** own run/idle/fall clips are preferred, with optional configured
  clips and procedural fallback poses. Lost grip falls back to idle/brace rather
  than a full-speed run cycle.

`tools/sim_check.py` is a reduced 2D model of these forces. It checks straight
push, steering signs, drift slip, coasting, brake/reverse, airborne differential
 effort, force caps, and the paired reaction invariant. It is not a Studio
playtest.

## 6. VFX, audio, and accessories

`CartVFX.luau` creates smoke, sparks, rolling/braking/landing dust, speed lines,
and a trail from replicated motion. The owner's `DriveState` supplies precise
push, brake, ground, and contact signals. Skid marks expire and are destroyed
when a cart is untracked.

`CartAudio.client.luau` mixes rolling, drift, wind, landing, impact, bell, and
score sounds. Server-created beds are adopted when available; local fallback
sounds are cleaned up on rebind. Other clients drive those beds from replicated
motion and receive impact/bell one-shots through `CartMeta`; the owner skips that
remote mix to avoid duplicates. Focus loss clears latched input. Theme cycling is
server-authoritative with revisioned `themeApplied` events. Audio IDs in
`CartConfig.Audio` are stock placeholders and should be replaced with uploaded
assets for a final public release.

`CartUpgrades.luau` installs only cosmetic cargo, a bumper guard, and handle
gear. It has no propulsion or steering state. Cargo is server-installed and the
`Cargo` attribute gates delivery scoring.

## 7. Arena

`tools/arena_def.py` is the source for the committed place. Its main launch lanes
are:

| Lane | X center | Width | Length | Pitch |
|---|---:|---:|---:|---:|
| BigRamp | -55 | 26 | 52 | 22° |
| SmallRamp | +55 | 15 | 28 | 15° |

The centers are 110 studs apart, leaving an 89.5-stud clear edge gap. Landing
slopes use the same X centers. The place also contains the loop, BoostPads,
surface zones, delivery pad, storefront, and perimeter dressing.

`src/server/ArenaBuilder.luau` is an optional simplified test playground with
matching launch-lane centers/pitches. It is not a second source for the committed
map; do not assume the two builders produce identical scenery.

`verify_place.py` checks orthonormal CFrames, nondegenerate sizes, ramp grounding,
loop continuity, source parity, and all part transforms/sizes against
`arena_def.py`.

## 8. Useful numbers

| Thing | Value |
|---|---|
| `Rig.Scale` | 1.5; density divided by Scale³ |
| Chassis | 1.6 × 1.24 × 2.3 rig units (2.4 × 1.86 × 3.45 studs) |
| Push falloff | 3 studs/s near `MaxSpeed` |
| `MaxSpeed` / `Accel` / `Brake` | 96 / 145 / 132 |
| Lateral grip normal / drift / air | 17 / 6.0 / 0.15 |
| `SteerForce` / `SteerDamping` | 1.2 / 2.0 |
| `SteerFullSpeed` | 34 |
| Hand / reaction force caps | 24,000 / 30,000 |
| Grip break / reattach | 4.5 / 2.5 studs |
| Hang threshold | 34 studs/s |
| Authority | 4 Hz, 45 speed tolerance, 150-stud teleport check, 3 strikes |

Current reduced-model results: full push 93.0 studs/s; right input yaw -187.7°;
drift-right yaw -253.4° with slip -11.1°; brake/reverse reaches -26.0 studs/s.
The coupling scenarios have no releases and maximum contact lag about 0.62 studs.

## 9. File map

### `src/shared/`

- `CartConfig.luau`: all tunables and feature flags.
- `CartRig.luau`: cart parts, single collider, casters, and attachments.
- `CartWheels.luau`: local caster spin/swivel and visual basket/cargo flex.
- `CartUpgrades.luau`: cosmetic cargo/bumper/handle accessories only.
- `CartVFX.luau`: speed/contact-driven emitters, trail, and skid cleanup.
- `CartMounts.luau`: named mount API and welding helpers.
- `InputRelay.luau`: per-client touch input mailbox.

### `src/server/`

- `CartServer.server.luau`: cart lifecycle, ownership, spawning, audio beds,
  persistence, traffic props, fall reset, and light authority checks.
- `ArenaBuilder.luau`: optional simplified generated playground.

### `src/client/`

- `CartDrive.client.luau`: input, environment forces, ground/air state, stability,
  scoring, reset, camera, and `DriveState` publication.
- `CharacterCoupling.luau`: hand discovery, contact constraints, capped drive and
  reaction forces, stance, animation, and watchdog.
- `CartVFXClient.client.luau`: per-cart VFX/wheel tracking and cleanup.
- `CartAudio.client.luau`: spatial bed adoption, owner mix, and remote CartMeta one-shots.
- `ScoreHud.client.luau`: score, combo, slip, popups, and session toggles.
- `DebugHud.client.luau`: F3-toggleable tuning readout.
- `TouchControls.client.luau`: touch steering and push/brake/drift/reset UI.
- `DriveState.luau`: shared live-state mailbox.

### `tools/`

- `sim_check.py`: 14 reduced drive/force assertions.
- `coupling_check.py`: 240 Hz two-hand contact/reaction scenarios.
- `static_checks.py`: mount, config-schema, attachment, and drive-invariant checks.
- `rig_def.py` / `arena_def.py`: renderer and committed-place geometry definitions.
- `build_place.py` / `verify_place.py`: real Rojo build and place verification.
- `make_renders.py` / `make_ui_shot.py`: ignored visual previews.

## 10. Recipes and known limits

- Tune handling in `CartConfig.Physics`, rerun both sims, then rebuild/verify.
- Change cart geometry in `CartRig.luau` and mirror it in `tools/rig_def.py`.
- Change committed arena geometry in `tools/arena_def.py`; do not treat the
  optional `ArenaBuilder` as the same map.
- Add cosmetic accessories through `CartUpgrades` and `CartMounts`, never through
  a hidden propulsion force.
- Replace placeholder audio IDs before release.
- Anti-cheat is intentionally light; persistence stores best score and theme only.
- No Studio playtest has been performed by the agent. Reduced Python checks do
  not validate animation feel, network ownership, or ramp/loop behavior.
