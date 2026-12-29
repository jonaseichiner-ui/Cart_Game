# Cart Game

A small Roblox shopping-cart game with a voxel/pixel-art presentation, force-based
handling, drift and air scoring, cosmetic cargo, and a player who physically pushes
and steers the cart.

| | |
|---|---|
| Playing | Roblox Studio: open `CartGame.rbxlx` and press Play. |
| Rebuilding | Python 3.9+, Rojo 7.x, and the Python requirements. |
| Verification | The Python physics checks plus `luau-compile` through `tools/verify_place.py`. |

## Controls

While coupled, the avatar pushes the cart; WASD is not a walking controller.

| Action | Keyboard | Gamepad | Touch |
|---|---|---|---|
| Push / throttle | `W` `↑` | A / R2 | PUSH |
| Brake / reverse | `S` `↓` | B / L2 | BRAKE |
| Differential steering | `A` `D` / `←` `→` | left stick | left joystick |
| Drift / reduced lateral grip | `LeftShift` `Q` `Space` | L1 | DRIFT |
| Reset cart and coupling | `R` | — | RESET |
| Mute audio | `M` | — | — |
| Handle bell | `H` | — | — |
| Cycle cart theme (server-authoritative) | `G` | — | — |
| Toggle camera shake | `T` | — | — |
| Tuning HUD | `F3` | — | — |

Touch controls are created only on touch devices, but also accept mouse clicks for
Studio's device emulator.

## Repository layout

```
CartGame.rbxlx             generated place; rebuild through tools/build_place.py
src/shared/                config, rig, accessories, wheels, VFX, mounts, input relay
src/server/                CartServer ownership/persistence and ArenaBuilder
src/client/                CartDrive, CharacterCoupling, VFX/audio/HUD/touch clients
tools/                     arena/rig definitions, physics checks, build and render tools
docs/renders/              generated, git-ignored images
```

`src/` is the source of truth. Do not hand-edit `CartGame.rbxlx`; it is regenerated
from the source tree.

## How the cart is driven

The cart is one rigid body. `Chassis` is its only colliding part; the voxel basket,
casters, cargo, and accessories are visual/massless parts of the same assembly.

`CartDrive.client.luau` applies environment forces only: lateral caster grip, rolling
drag, downforce, and BoostPad acceleration. It does not integrate steering input into
yaw and does not install an engine or upgrade force.

`CharacterCoupling.luau` supplies the player-driven forces:

- `GripLeft` and `GripRight` are real handle attachments on the chassis.
- Force-limited hand position/orientation constraints keep the avatar's hands at
  those contacts, with break and reattach distances.
- Two capped `VectorForce` instances apply the push/brake effort at the handles.
  Their average drives the cart; their difference produces differential steering
  torque. The avatar receives the equal-and-opposite reaction, also force-capped.
- Steering damping is applied through those same hand forces using measured yaw
  rate. No angular velocity or target heading is written by the steering input.
- A secondary `BodyPosition`/`BodyGyro` stance stabilizes the avatar only. It does
  not attach the root to the cart or apply a root-follow force to the chassis.
- A separate `StabilityAnchor` aligns only the cart's local up axis to the ground
  normal, leaving yaw free for the hand torques.

The normal push/brake/reverse behavior, drift grip, scoring, zones, resets, camera,
and impact feedback are preserved. Drift changes grip and steering effort; it does
not inject a yaw or velocity kick.

## Character presentation

`CharacterCoupling.luau` selects the avatar's own run/idle/fall clips when available,
with procedural lean, brace, roll, landing dip, and hang posing as fallbacks. Animation
rate follows speed and contact state; a broken grip falls back to idle/brace presentation.
Push and hang phases use separate handle attachments and hysteresis.

R15, R6, Rthro, and custom avatars are supported through hand-part discovery with a
root/arm fallback. Optional clips can be supplied in `CartConfig.Coupling.Animations`;
empty slots do not require uploaded assets.

## VFX, audio, and accessories

`CartVFX.luau` builds local smoke, sparks, rolling/braking dust, landing dust, speed
lines, and a trail from replicated motion. The owner's drive state adds precise push,
brake, ground, and hand-contact signals. Skid marks expire and are destroyed when a
cart is untracked.

`CartAudio.client.luau` mixes rolling, drift, wind, landing, impact, bell, and score
sounds. The owner gets precise drive-state feedback; other clients drive replicated
beds from cart motion and receive impact/bell one-shots through `CartMeta` events.
Theme changes are server-authoritative and revisioned, and focus loss clears latched
touch/drive input. `CartUpgrades.luau` installs only cosmetic cargo, a bumper guard,
and handle gear; it has no propulsion, steering, heat, or emitter state.

The sound IDs in `CartConfig.Audio` are stock placeholder assets. Replace them with
uploaded IDs when custom audio is available; missing sounds are dropped without
breaking play.

## Level

The main arena has two launch lanes and aligned landing slopes:

| Lane | Center X | Width | Length | Pitch |
|---|---:|---:|---:|---:|
| Big ramp | -55 | 26 | 52 | 22° |
| Small ramp | +55 | 15 | 28 | 15° |

The centers are 110 studs apart and the clear edge gap is 89.5 studs.
`tools/arena_def.py` is the source for the committed place. `src/server/ArenaBuilder.luau`
is an optional, simplified test playground with the same two launch-lane centers and
pitches; it is not a second source for the committed map. The loop, BoostPads, surface
zones, storefront, and perimeter remain in the committed place.

## Tuning

Important values live in `src/shared/CartConfig.luau`:

| Key | Purpose |
|---|---|
| `Physics.MaxSpeed`, `Physics.Accel` | push speed and effort |
| `Physics.PushSpeedFalloff` | short taper near the speed cap |
| `Physics.GripLat`, `Physics.GripLatDrift` | normal and drift lateral grip |
| `Physics.SteerRate`, `Physics.SteerForce` | hand steering effort and differential force |
| `Physics.SteerDamping` | opposing hand effort based on measured yaw rate |
| `Coupling.HandMaxForce`, `Coupling.HandMaxTorque` | hand constraint budgets |
| `Coupling.ReactionMaxForce` | avatar reaction budget |
| `Coupling.GripBreakDistance`, `Coupling.GripReattachDistance` | contact hysteresis |
| `VFX.*` | speed/contact effect rates and thresholds |

Cosmetic scale is `Rig.Scale`; `tools/rig_def.py` reads the same configuration for
renderer consistency checks.

## Tools and verification

```bash
python3 -m pip install -r requirements.txt
python3 tools/sim_check.py       # push/brake/reverse, grip, differential steering, force caps
python3 tools/coupling_check.py  # two-hand contact lag and reaction budgets at 240 Hz
python3 tools/static_checks.py   # mounts, state contract, removed-engine invariants
python3 tools/build_place.py     # arena JSON + Rojo project -> CartGame.rbxlx
python3 tools/verify_place.py    # source/geometry parity and compile every embedded script
python3 tools/make_renders.py    # voxel/arena/coupling renders
python3 tools/make_ui_shot.py    # touch-layout render
```

`build_place.py` needs `rojo` on `PATH` (or `/tmp/rojo/rojo`). `verify_place.py`
needs `luau-compile` on `PATH` (or `/tmp/luaubin/luau-compile`); `LUAU_COMPILE` can
point to a local binary. Studio playtesting is still the final check for animation
feel, network ownership, and ramp handling.
