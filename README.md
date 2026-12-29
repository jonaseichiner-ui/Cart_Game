# CartGame

**A voxel shopping cart you push — and at speed you hang off the back of it.**

A Roblox place, built from source, no plugins and no uploaded assets. One rigid-body cart,
a pusher who goes wherever it goes, white smoke, a real loop-the-loop, four paint jobs,
two upgrades and a server that watches for cheats. It runs on a PC, a gamepad and a phone.

`v0.7.0` · `Roblox` · `R15 / R6 / Rthro` · `MIT` · play with **zero setup**, edit with Python 3 + Rojo

---

## Quick start

**Just play it.** Open `CartGame.rbxlx` (in the repository root) in Roblox Studio and press
**Play**. It is committed, so a fresh clone is playable immediately. The baseplate, spawn, pads, ramps and loop are real parts in the file; the cart,
its upgrades and all 17 scripts build themselves at runtime.

**Build it yourself** (after editing `src/`):

```bash
pip install numpy matplotlib pillow     # only needed for the tools
python3 tools/build_place.py            # -> ./CartGame.rbxlx
python3 tools/verify_place.py           # parses + compiles the whole place
```

`build_place.py` needs [Rojo](https://github.com/rojo-rbx/rojo) (`cargo install rojo`, or a
release binary on your `PATH`). It writes its intermediates into `.build/`, which is
git-ignored and deleted after the build.

**Live-sync instead of building:** `rojo serve default.project.json` plus the Rojo Studio
plugin — scripts only, which is all you need while iterating on gameplay.

### Requirements

| | |
|---|---|
| Playing | Roblox Studio. Nothing else. |
| Rebuilding the place | Python 3.9+, Rojo 7.x |
| Renders / physics sims | Python 3.9+, `numpy`, `matplotlib`, `pillow` |

---

## Controls

There is no walking around on foot: while you are coupled to a cart, **WASD drives the
cart**, not the character. Your body is carried by the coupling.

| Action | Keyboard | Gamepad | Touch |
|---|---|---|---|
| Push / throttle | `W` `↑` | A / R2 | PUSH |
| Brake / reverse | `S` `↓` | B / L2 | BRAKE |
| Steer | `A` `D` / `←` `→` | left stick | left joystick |
| Drift | `LeftShift` `Q` `Space` | L1 | DRIFT |
| Afterburner | `E` | Y | BOOST |
| Reset cart | `R` | — | RESET |
| Mute audio | `M` | — | — |
| Bell | `H` | — | — |
| Cycle cart theme | `G` | — | — |
| Toggle camera shake | `T` | — | — |
| Tuning HUD | `F3` | — | — |

The touch UI only builds itself on touch devices, and every touch button also answers
a mouse click so you can test it in Studio's device emulator.

---

## What's in the repository

```
.
├── CartGame.rbxlx          the place: open this and press Play (built, always current)
├── default.project.json    Rojo project for `rojo serve` (scripts only)
├── src/
│   ├── shared/             CartConfig, CartRig, CartWheels, CartUpgrades, CartVFX,
│   │                       CartMounts, InputRelay
│   ├── server/             CartServer (ownership + anti-cheat), ArenaBuilder
│   └── client/             CartDrive, CharacterCoupling, CartVFXClient, CartAudio,
│                           ScoreHud, DebugHud, TouchControls, DriveState
├── tools/                  Python: place builder, two physics sims, two verifiers,
│                           software renderer, arena generator, UI shot
├── docs/renders/           generated renders (git-ignored, created on demand)
├── .github/workflows/      ci.yml — the sim + build/verify checks
├── AGENTS.md               full handover: architecture, invariants, numbers, file map
├── START_HERE.md           where to begin, and the layout at a glance
├── CHANGELOG.md
└── LICENSE
```

Nothing is generated into a tracked path: the only build artefact is `CartGame.rbxlx`, and it
always sits in the repository root. There are no binaries and no images in the repository —
not even screenshots.

---

## Renders (generated, not committed)

This repository contains **no images**. Everything visual is produced from the same part
lists the Luau code builds, so pictures cannot drift from the game:

```bash
pip install numpy matplotlib pillow
python3 tools/make_ui_shot.py                          # touch layout -> docs/renders/
MPLCONFIGDIR=/tmp/mpl python3 tools/make_renders.py   # 12 shots + contact sheet -> docs/renders/
```

`docs/renders/` is git-ignored. What you get:

| File | What it shows |
|---|---|
| `cart_hero.png` | 3/4 hero shot of the rig |
| `cart_boosted.png` | both upgrades fitted and firing, mount points labelled |
| `cart_scale.png` | the cart next to a 5.2-stud player, Scale 1.0 vs 1.5 |
| `cart_coupling.png` | the pusher at **PUSH** and at **HANG**, grip heights, ground clearance |
| `cart_vfx.png` | white smoke + the white trail |
| `cart_themes.png` | the four palettes, one tile each |
| `cart_rig_map.png` | collider box, both push grips, trail anchors, all 6 mount points |
| `cart_turnaround.png` | front / rear / left / right |
| `cart_exploded.png` | casters → frame → basket → handle |
| `arena_plan.png` | top-down plan: pads, both ramps, the loop and its entry line |
| `arena_3q.png` | the arena in 3/4 — what the place looks like when it opens |
| `touch_layout.png` | the phone UI, drawn at the exact positions the code uses |
| `overview.png` | all of the above as one contact sheet |

`tools/rig_def.py` reimplements the exact part list `CartRig.luau` builds, `tools/geom.py` is a
small software renderer (real projection, Lambert shading, depth sort, contact shadows), and
`verify_against_config()` parses `CartConfig.luau` and **fails the build if render and code
drift apart**. The arena renders come from the same `tools/arena_def.py` that generates the
place file.

---

## How it drives

No Humanoid vehicle, no VehicleSeat, no wheel friction. The cart is one rigid body
(`Chassis` — an invisible box reaching the ground, the only colliding part, 2.4 × 1.86 × 3.45 studs at Scale 1.5) and every frame the owner's
client applies three forces in cart-local space:

1. **−Z thrust** — `Accel` at full throttle, opposed by `CoastDrag` + `RollingFriction`.
2. **+X lateral grip** — cancels sideways velocity at `GripLat`/s. This number *is* the
   drift model: `17` grips, `6.0` while drifting.
3. **−Y downforce** — keeps it planted over crests, stronger while drifting.

Mountable upgrades add a fourth term: `CartUpgrades.step()` returns a local-space accel
vector (afterburner → −Z, thrusters → ±X) that is added to the same `VectorForce`, so an
upgrade is genuinely a force, not a scripted velocity nudge.

Heading comes from an `AlignOrientation` aimed at a **ground raycast normal** (so it sits
flush on slopes) plus body roll, accel pitch and a landing wobble. Its `Responsiveness` is
the other half of the drift feel: low = the body lags your steering, and that lag *is* the slide.

Drift is emergent, not scripted: the script measures **slip** (angle between heading and
velocity) and drops lateral grip past `DriftEnterSlip`.

---

## The pusher

`CharacterCoupling.luau` holds the character's chest at the handle. The body is
`PlatformStand` for the whole ride (so it is pure constraint-driven and rig-agnostic):

- **PUSH** (`speed < 34`) — grip at chest height, run cycle at your speed, lean into the
  throttle, roll into the corner.
- **HANG** (`speed > 34`) — grip drops lower and further back, the body tilts back 58°, the
  dangle animation takes over and the deliberately slow orientation spring (`7.5`) makes him
  swing outward through corners.

The animations are the character's **own** `run` and `fall` clips, read out of its `Animate`
script at bind time — so the right asset is picked for R15, R6 and Rthro without shipping
anything. The two extra motion cues (lean on the throttle, roll into the corner) are
procedural: they come from the constraint's own orientation, not from an asset.

The follow spring is **measured**, not guessed — `tools/coupling_check.py` drives the real
force model with an `AlignPosition` follower at 240 Hz and prints the trail per phase. With
the shipped `PushResponsiveness = 48` / `HangResponsiveness = 11` the chest never gets more
than **1.7 studs** off the handle, against a watchdog that only fires at 14. `docs/renders/cart_coupling.png` draws both phases.

---

## The level

**One walled 400×400 playfield on a 1024×1024 baseplate, two ramps with landing
slopes and one loop** (the kicker, four bumps, three banked sweepers and the
slalom posts from the old test arena are still gone):

| | |
|---|---|
| **Big ramp** | 26 wide, 52 long, 22° — the send |
| **Small ramp** | 15 wide, 28 long, 15° — right next to it, same takeoff line |
| **The loop** | a real 16-stud loop-the-loop: 48 slabs, inner radius 8, 15 wide, with the exit drifting 12 studs sideways so you don't drive back into your own entry |
| **Landings** | downslope landing ramps behind both takeoff ramps |
| **Playfield** | perimeter walls at ±200, a storefront with a CART sign, parking lines, lamps, trees, six knockable traffic cones |
| **Zones** | two BoostPads on the loop run-up, an OilSlick (grip ×0.35), Gravel/Mud patches, and a DeliveryPad by the storefront |

The loop is built so its **inner surface is exactly at ground level** at the entry — no
lip to slam into. You need genuine speed for it (~80+ studs/s: a long run from the pads,
or use the afterburner). `docs/renders/arena_plan.png` shows the layout from above.

---

## Mounting things yourself

```lua
local CartMounts = require(game.ReplicatedStorage.CartGame.CartMounts)
CartMounts.attach(cart, "Mount_Top", rocketPart)
CartMounts.addMount(cart, "Mount_Exhaust", CFrame.new(0, 0.3, 1.6))
```

Available: `Mount_Handle`, `Mount_Front`, `Mount_Left`, `Mount_Right`, `Mount_Top`, `Mount_Belt`.
Mounted parts join the same rigid body, so they genuinely change how it drives —
`Chassis.AssemblyMass` is already in the force math. `CartUpgrades.attachAfterburner` and
`attachDriftThrusters` are two complete worked examples (one roof, one mirrored pair).

---

## Tuning

Eight numbers in `CartConfig.Physics` change everything:

| Key | Default | Turn it up and… |
|---|---|---|
| `Accel` | 145 | reaches top speed faster |
| `MaxSpeed` | 96 | faster everywhere, ramps send you further |
| `GripLat` | 17 | less sliding, more on-rails |
| `GripLatDrift` | 6.0 | *the floaty dial* — higher snaps back, lower = ice rink |
| `SteerRate` | 1.75 | sharper turn-in |
| `YawResponsiveness` | 11 | higher snaps the body to input, lower = heavy slide |
| `SteerAuthFloor` | 0.45 | how much steering you keep at a standstill |
| `GroundNormalRate` | 26 | how fast the body follows the surface (needed for the loop) |

Cosmetic size lives in `CartConfig.Rig.Scale` (cart, upgrades, VFX) — change it and the
renders follow, because `rig_def.py` reads the same value.

Upgrades live in `CartConfig.Upgrades` — `Afterburner` (`Accel`, `MaxSpeedBonus`,
`HeatRate`, `CoolRate`, `OverheatCooldown`) and `DriftThruster` (`LateralAccel`, `MinSlip`,
`MinSpeed`). Anti-cheat lives in `CartConfig.Authority` (`SampleRate`, `SpeedTolerance`,
`MaxTeleportStuds`, `MaxViolations`). Press **F3** in game for a live
`SPD / SLIP / GRIP / PHASE` readout.

---

## Tools and verification

```bash
python3 tools/sim_check.py      # reimplements the force model; 15 assertions: top speed,
                                # turn direction, drift slip, coast-down, thruster slide
                                # depth, afterburner peak + lockout, authority headroom
python3 tools/coupling_check.py # does the pusher stay on the cart? drives the real force
                                # model with an AlignPosition follower at 240 Hz; prints
                                # the trail per phase and the force/budget ratio
python3 tools/build_place.py    # arena JSON + Rojo project into .build/ (deleted
                                # afterwards), then rojo build -> ../CartGame.rbxlx
python3 tools/static_checks.py  # cross-file invariants (mount names resolve, no dead config)
python3 tools/verify_place.py   # parses the .rbxlx: orthonormal CFrames, no empty
                                # scripts, ramps flush with the ground, and it
                                # COMPILES every script with luau-compile
python3 tools/make_renders.py   # all the 3D renders + the contact sheet
python3 tools/make_ui_shot.py   # the touch layout shot
```

Live-sync workflow instead of building: `rojo serve` with `default.project.json` (scripts
only) and the Rojo Studio plugin.

---

## Deliberately not done yet

- **Real audio assets.** The sounds (roll/drift/boost/wind/impact/bell/land/score) are still
  stock `rbxasset://` placeholders in the right pitch family, but the mix is complete:
  server-created beds spatialise for other players, wind/impact layers, combo-pitched
  score blips. Drop in uploaded IDs and you're done.
- **Custom animation IDs** for push/hang/turn. The `CartConfig.Coupling.Animations` slots are
  wired now (custom clip wins, then the avatar's own `run`/`idle`/`fall`, then built-ins),
  and push stands idle at rest, braces under braking and dips on landing — but no custom
  clips are shipped, so grip-true arm posing still needs your uploads.
- **The loop is still unplayed in Studio** (no Studio in the build environment), but it is
  now instrumented: boost pads on the run-up, a completion detector that pays points, and
  landing slopes. The maths says it works (~16 studs tall, downforce pins you to the track,
  normal-tracking fast enough for a ~1 s lap). If it spits you off, lower `LOOP_R` in
  `tools/arena_def.py` and rebuild — a smaller loop needs less entry speed.
- **Upgrade pickups.** All upgrades (afterburner, thrusters, cargo, bumper guard, handle
  bell/lamp) are fitted at spawn. Themes *are* chosen per player now (`G`, persisted),
  but floor pickups are still not implemented.
- **Flame visibility:** solved in v0.7 — `CartVFX` builds the emitters on every client for
  every cart and drives them from replicated attributes.
- **Perf.** ~155 parts/cart at Medium (basket v2 + upgrades). Set
  `CartConfig.Rig.Detail = "Low"` (~40 parts) before 20 carts are on screen. Distant
  carts already skip wheel/VFX work past 220/400 studs; streaming is enabled.
- **The authority check is a sanity net, not anti-cheat.** Physics ownership still lives on
  the client; a determined cheater can teleport slowly. Server-owned carts would fix it and
  would cost input latency — a trade worth making only once the game is fun enough to exploit.

---

## Contributing

**Working on this with an AI agent? Point it at [AGENTS.md](AGENTS.md)** — it contains the
architecture, the invariants that keep the cart drivable, the exact numbers and a file map.

Issues and pull requests are welcome. Two rules keep this repository honest:

1. **`src/` is the source of truth.** If you change a number in `CartConfig.luau`, re-run
   `python3 tools/make_renders.py` — `rig_def.py` parses the config and fails loudly when a
   render and the code disagree.
2. **Run the chain before you commit** (see *Tools and verification*). It takes ~10 seconds
   and it catches the class of bug that only shows up mid-race.

Code style: Luau with `--!nonstrict`, tabs, one module per file, no global state except the
documented `_G.CartDriveState` debug mirror. Python is stdlib + numpy, PEP 8-ish.

## License

MIT — see [LICENSE](LICENSE). Do what you like with it, including publishing the place.

## Changelog

Full history in [CHANGELOG.md](CHANGELOG.md).
