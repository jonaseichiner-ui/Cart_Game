# Changelog

All notable changes to CartGame, newest first. The authoritative version string is
`CartConfig.Version` in `src/shared/CartConfig.luau`.

## v0.8.0 — avatar-driven hand coupling

- Replaced engine/afterburner/thruster propulsion and scripted steering yaw with
  two force-limited hand contacts. The average handle force pushes/brakes and the
  difference steers; the avatar receives the paired opposite reaction.
- Added push/hang hand grips, contact hysteresis, a lost-grip watchdog, R6 hand
  discovery, avatar-only stance stabilization, and a separate primary-axis
  ground-normal stability constraint.
- Removed the old root-follow drive and upgrade force state. Cargo, bumper guard,
  and handle gear are now cosmetic accessories; delivery requires cargo aboard.
- Updated speed/contact VFX, audio mixing, touch/HUD readouts, and the generated
  arena's separated ±55 launch lanes. Added source/geometry parity checks to the
  real place verifier.
- Corrected ground/zone/camera query exclusions and the one-attachment stability
  goal axes; kept yaw physical. Added root-only avatar fallback contacts and
  aligned the runtime caster cylinders with their X-axle spin/preview geometry.
- Fixed the deep-hunt regression where environment forces mixed world and
  attachment-local coordinates; drag, grip, downforce, and boosts now follow the
  measured basis on slopes and in the loop.
- Cleared latched touch/drive input on focus loss, stopped stale audio loops on
  rebind, and added replicated remote-cart audio/VFX impact and bell events.
  Theme cycling is server-authoritative with revisioned updates and reliable
  palette recoloring.
- Validation: 14 reduced drive assertions, coupling scenarios, static checks,
  Rojo build, and compilation of all 17 embedded scripts. Studio playtesting is
  still required for feel and network behavior.

## Repository layout (included in v0.8.0)

- Restored the folder tree the tools, Rojo and CI already expected: Luau sources into
  `src/{shared,server,client}/`, Python tools into `tools/`, and CI into
  `.github/workflows/ci.yml` (GitHub only discovers it there). `CartGame.rbxlx` stays at
  the root; gameplay and script changes are listed in the v0.8.0 section above.
- Renamed `gitignore` → `.gitignore` (the leading dot had been lost, so the ignores for
  `.build/`, `docs/renders/`, `__pycache__/` etc. were never in effect), and created
  `docs/renders/` for generated renders.

## v0.7.0 — materials, zones, persistence and a dressed arena

The presentation + content pass. Physics core (one collider, measured coupling)
is unchanged; everything new hangs off the existing seams.

**Look**
- Materials by role (`CartRig`): basket/frame are now `Metal`, tyres/grips
  `Rubber`, reflectors/gauge `Neon` — was `SmoothPlastic` everywhere. Themes
  stay colour-only in the Python renders; judge materials in Studio.
- Lighting grade in `default.project.json` **and** `tools/build_place.py`
  (they must stay in sync): `Sky`, `Atmosphere`, `BloomEffect`,
  `ColorCorrectionEffect`, `SunRaysEffect`, golden-hour `ClockTime` 16.8,
  `Workspace.StreamingEnabled`.
- Cart v2 silhouette: tapered basket (sides slope out, front slopes forward),
  thick rolled top rim, diagonal side braces, framed front loading gate with
  latch, ribbed handle grip, rear `Neon` reflectors, printed `CART-01` handle
  plate (`SurfaceGui`), bright wheel marker dots so spin reads at speed.
- The visual basket hangs off a `BasketFlex` Motor6D: it lags under accel/
  braking, rattles with speed and boings on landings (Transform-only, the
  collider/physics are untouched). Cargo on `Mount_Belt` jiggles on its own
  `CargoFlex` spring.
- Casters got a real trail: the wheel sits `CasterTrail` behind its swivel
  pivot, and `CartWheels` now simulates angle+spin **per caster** from each
  wheel's own patch velocity (incl. the yaw term), with high-speed shimmy.

**Feel & systems**
- Drift initiation: tapping drift applies a yaw kick + lateral impulse and
  sheds 30% thrust; keyboard steer/pedals are ramp-smoothed (brakes bite fast).
- Ground probe: centre ray + 4 corner rays, averaged normal, reports surface.
- Surface zones via overlap scans: `BoostPad` (loop run-up), `OilSlick`
  (grip x0.35), `GravelPatch`, `MudPatch`, `DeliveryPad` (stop with cargo =
  points). Zone parts stay `CanQuery` in the built place (`build_place.py`
  honours a per-item `query` flag).
- Impacts: `Chassis.Touched` (debounced) -> shake, spark burst, CLANG popup;
  knocking a traffic cone or bumping another cart scores.
- Loop completion detector -> `LOOP +500` style banked points.
- Camera: boost FOV punch, velocity look-ahead yaw, surface roll-follow
  (35%), wall pull-in, boost-pad chevron pulse. `T` toggles shake.

**Animation & audio**
- `CartConfig.Coupling.Animations` is actually read now: custom clips win,
  then the avatar's own `run`/`idle`/`fall`, then built-ins. Push stands idle
  at the handle instead of running on the spot; braking braces back; landings
  dip procedurally; HANG picks accel/left/right variants by slip. (No clips
  are shipped -- the slots are wired for your uploads.)
- Audio: `Wind` and `Impact` layers, bell (`H`), score pitch laddered by
  multiplier instead of random, mute mirrored to the HUD. Roll/Drift/Boost/
  Wind/Impact/Bell sounds are now created by the server per cart so other
  players hear your cart; `CartAudio` adopts them. IDs are still stock
  placeholders -- the mix logic is the deliverable.
- Flames for everyone: `CartVFX` builds flame emitters for every cart on
  every client and drives them from replicated `BoostActive` /
  `ThrusterSide` / `HeatBucket` attributes. Only the firing-side thruster
  pod lights, and thrusters now add a small yaw kick. Afterburner gained a
  5-segment Neon heat gauge.

**Arena & meta**
- Landing slopes behind both ramps, perimeter walls at +-200, a storefront
  with a block-letter CART sign, bollards, parking lines, lamp posts, voxel
  trees, boost pads on the loop run-up, oil/gravel/mud zones, DeliveryPad.
- Six server-owned knockable traffic cones on the spawn line (auto-reset
  when punted far/flat) -- `CONE +50`.
- Persistence: best score + chosen theme in a DataStore (pcall-safe),
  `leaderstats` Points/Best, player `BestScore` attribute. `G` cycles your
  cart theme (Classic/Neon/MallCop); the server validates, recolours
  (replicated) and saves. Rusty is never assigned automatically.
- HUD teaches: BEST readout, combo-window timer bar, top-down slip indicator
  (cart vs velocity arrows), mute indicator, responsive UIScale.

## v0.6.4 — bugfix pass (mounts, resets, touch, coupling, honest CI)

- **Upgrades attach again.** `CartMounts.getMount` prepended `Mount_` to names that
  already had it, so the afterburner/thruster geometry never mounted (forces and
  flames worked, the parts were invisible). Mount names are now normalized in one
  place, `clear()` counts what it destroys, and `tools/static_checks.py` fails CI
  if an attach target doesn't resolve to a real mount.
- **Resets no longer sink the cart.** Server spawn/fall/authority resets and the
  client R-reset placed the chassis at unscaled `RideHeight` (0.62 instead of
  0.93 at Scale 1.5). All reset paths now scale the ride height; the client also
  resets to the player's own `SpawnSlot` (server now allocates the lowest free
  pad instead of `UserId % 6` collisions) instead of always pad #1.
- **Loop-the-loop ground detection.** `probeGround` tested surface normals
  against world-up, rejecting the loop's upper half entirely. It now tests
  against the cart's current up, so the top of the loop counts as ground.
- **Touch joystick released properly.** The steering stick was never cleared on
  finger-up, so the last deflection steered forever; it now releases, zeroes,
  and recentres (and answers mouse drags in the Studio emulator like the buttons).
- **Coupling release is sticky and restorative.** A watchdog-released player is
  no longer re-grabbed on the next phase flip, animations stop, and `AutoRotate`
  plus the player's original `WalkSpeed` are restored (previously only a
  hardcoded 16). Binding is cancellation-safe if the cart is swapped mid-load,
  and the `Died` connection is tracked/disconnected. Stuck limits, torque and
  lean constants moved into `CartConfig.Coupling`.
- **Anti-cheat stops flagging honest resets.** Authorised teleports (spawn pads,
  resets) are recognised and recorded; strikes decay after 10 quiet seconds
  instead of per-sample; per-cart tables are cleaned up on leave (as is upgrade
  state, whose `forget()` previously had no callers).
- **Audio no longer rebinds every second** when a sound fails to load: rebinding
  is keyed on the cart identity, not on a sound's `Parent`.
- **VFX anchors moved off the spinning wheels** onto the chassis at the rear
  caster positions; `CartVFX.build` is idempotent; smoke/flame colour sequences
  are rebuilt only when their value bucket changes; distant carts (>400 studs)
  skip per-frame VFX/wheels updates. Typing in chat no longer drives the cart.
- **Drive state** now travels through a shared `DriveState` module (the `_G`
  mirror remains for debugging). Holding drift in a straight line no longer scores.
- **Honest checks:** `sim_check.py`/`coupling_check.py` exit non-zero on failure
  (CI could previously not go red), parse all tunables from `CartConfig.luau`
  instead of hand-copied dicts, model brake/reverse/steering-reversal, and the
  coupling "brake" scenario now actually brakes from speed with the real brake
  model. `make_renders.py` fails on config drift, `verify_place.py` fails when
  `luau-compile` is unavailable (opt out with `VERIFY_SKIP_COMPILE=1`) and takes
  its loop expectations from `arena_def.py`. CI now fails if the committed
  `CartGame.rbxlx` is stale relative to `src/`, installs from `requirements.txt`,
  and runs `static_checks.py`. `build_place.py` is import-safe with a clear
  missing-Rojo error. `rojo serve` project settings now match the built place.
- `CartConfig.Debug` now defaults to `false` (no debug HUD for players); dead
  tunables (`MinHeatToFire`, `FlameLength`, `PushHumanoidDrive`, `PushWalkSpeed`)
  removed.

## v0.6.3 — no binaries, full handover

- **No images in the repository.** The 13 renders and the two concept images are gone; the
  render tools still produce them into `docs/renders/` (git-ignored) on demand. The definition
  of what the game looks like is code, not PNGs.
- **`AGENTS.md`**: a complete handover for AI agents / new contributors — architecture, the
  invariants that keep the cart drivable, the numbers that matter, a file-by-file map, recipes
  and the list of approaches that were already rejected.
- Single distribution archive is built with `git archive` (see the release step in `AGENTS.md`),
  so it always matches the committed tree exactly.
- README no longer embeds a screenshot; the renders section explains how to generate them.

## v0.6.2 — repository layout

- The place is built straight into the **repository root** (`CartGame.rbxlx`).
- The `models/` and `place.project.json` intermediates are gone: `build_place.py` writes
  them into a `.build/` scratch directory and deletes it, so no build artefact except the
  place is ever committed.
- Layout flattened to the standard Rojo shape (`src/`, `tools/`, `docs/`), concept images
  downsized into `docs/concept/`, unused files removed.

## v0.6.1 — measured, not guessed

The follow spring was picked by simulating it. `tools/coupling_check.py` drives the cart
with the exact force model from `sim_check.py` and integrates the character as an
`AlignPosition` follow (a critically damped spring of natural frequency *R*, solved at the
engine's 240 Hz). The result, character mass 14 studs:

| Responsiveness | worst trail | at speed | peak force needed | of the 260 k budget |
|---|---|---|---|---|
| 20 | 1.48 | 70 | 3.2 k | 1 % |
| 34 | 1.21 | 71 | 6.3 k | 2 % |
| **48 (push)** | **0.79** | 87 | 12.0 k | 5 % |
| 80 | 0.60 | 88 | 37.3 k | 14 % |

Per scenario, with the shipped 48 / 11 (push / hang):

| Scenario | top speed | push trail | hang trail |
|---|---|---|---|
| full throttle → afterburner | 94.0 | **0.28 studs** | 0.96 |
| hard right corner at speed | 89.6 | 0.28 | 1.61 |
| drift + thrusters | 89.7 | 0.28 | 1.70 |
| brake from top speed | 0 | 0 | 0 |

So the chest never leaves the handle by more than **1.7 studs**, while the watchdog only
fires at 14 — an 8× margin. The constraint uses 5 % of its force budget, i.e. it never
saturates and can never "give up". `docs/renders/cart_coupling.png` draws both phases.
`PushResponsiveness = 48`, `HangResponsiveness = 11` (looser on purpose: he *should* trail a
little when he's being towed).

## v0.6.0 — he comes with the cart now

**The pusher follows the cart.** The old coupling left the humanoid in charge of its own
body, so the spring could not actually drag it: the cart drove off and you stayed behind.
The body is now **`PlatformStand` + constraints**:
- `AlignPosition`/`AlignOrientation` hold the chest at the handle; a PlatformStand humanoid
  is driven purely by physics, so nothing fights back and it *cannot* be left behind.
- **No PlayerModule meddling.** A PlatformStand humanoid ignores movement input by itself,
  so WASD goes to the cart and nothing else — and there is no way to leave a player frozen
  with disabled controls (that was the v0.4.1 risk).
- The grip attachments are built **at runtime from the character's own measured standing
  height** (raycast under their feet), so a short R6 avatar, a standard R15 and a tall
  Rthro all end up holding the cart at the right spot.
- Watchdog: if the cart is doing 18+ studs/s and the character is somehow 14 studs behind
  for 1.5 s, the coupling releases itself, hands the body back and warns — it can never
  drag you around the map.

**Animations, finally** — the humanoid no longer walks, so the animations are played by hand:
| Phase | What you see |
|---|---|
| PUSH (< 34 studs/s) | the **run cycle**, speed-matched so the legs don't skate, plus a forward **lean into the push** while you throttle and a **roll into corners** |
| HANG (≥ 34) | the **dangle / freefall cycle**, body pitching 58° back, legs off the ground, swinging wider the harder you slide |

The animation ids are read out of **the character's own `Animate` script** (`run`, `fall`) when
possible, so they are correct for R15, R6, Rthro and custom rigs; the built-in ids are only a
fallback. Press **F3**: the HUD now shows `COUPLE <phase> <studs>`.

**Cart is Classic again.** `CartConfig.Rig.ThemePerPlayer = false` and
`DefaultTheme = "Classic"` — no more random Rusty carts. The four palettes still exist if you
ever want them per player.

**No black trail.** `TrailColor = 0xFFFFFF` with `TrailStripes = 0` (one solid colour that
fades out), and the smoke stays pure white.

## v0.5.0 — bigger cart, white smoke, black striped trail

**The cart is 1.5× bigger.** `CartConfig.Rig.Scale = 1.5` multiplies every coordinate
in `CartRig` (sizes *and* offsets; rotations are untouched), so the cart went from
2.1 × 3.0 studs with a knee-high 2.6-stud handle to **3.15 × 4.5 studs with the handle
at 4.2** — next to a 5.2-stud R15 player it is now a cart you lean on instead of a toy.
`docs/renders/cart_scale.png` shows the before/after with a player for reference.
- Upgrades, VFX and the collider scale with it (the camera, HUD, forces and mass do not:
  density is divided by `Scale³` so the cart still weighs ~26 and drives identically).
- **The pusher's grip does not scale.** `GripPush` is pinned to a *world* height of
  3.15 studs (his chest), because scaling it would have the coupling spring hoist him
  off the floor permanently. You hold the back of the basket just below the handle.

**Smoke is white.** `SmokeColor = 0xFFFFFF` (the "heated caster" tint is a barely-there
0xFFFCF5, so it stays white). *(The trail went black-and-striped for one version and is
white again in v0.6 — `TrailColor = 0xFFFFFF`, `TrailStripes = 0`.)*

**Everything around it grew too.** The level was built for a smaller cart:

| | was | now |
|---|---|---|
| Big ramp | 18 wide, 40 long, 22° | **26 wide, 52 long, 22°** |
| Small ramp | 10 wide, 20 long, 15° | **15 wide, 28 long, 15°** |
| Loop track | 10 wide, 0.6 thick | **15 wide, 0.8 thick** (radius still 8, so the entry speed does not go up) |
| Cart pads / spawn | 6×8 / 12×12 | **9×11 / 16×16**, spaced 17 apart |

## v0.4.1 — the "I can't stop" bug

Three real bugs, all found by driving it:

**1. The cart drove itself, forever.** `CharacterCoupling` called
`humanoid:Move(...)` every frame in the PUSH phase so the run animation would play.
A humanoid that always walks is a free engine: it walked into the coupling spring and
pushed the cart forever, so releasing the keys did nothing. On top of that, Roblox's
default controls were still enabled, so WASD moved the *character* as well as the
cart and the two fought each other through the spring — which is why steering felt
like glue.
- The player's controls are now **disabled** while coupled (and handed back on
  death / unbind), `WalkSpeed` is pinned to 0, and the run cycle is played **manually**
  at a rate matched to the cart's real speed. No humanoid force enters the physics at all.

**2. The casters were buried.** `Chassis` is the only colliding part and it was a thin
slab floating at ride height, so gravity dropped the whole rig 0.44 studs and the wheels
sank into the baseplate. The collider is now `1.6 × 1.24 × 2.3` — it reaches the ground —
with the density cut to `5.65` so the mass stays ~26 and the handling is unchanged.

**3. You spawned across the map from your cart.** The spring then dragged you 30 studs
sideways, which reads as "the controls are broken". You now spawn right behind your own
cart (client-side `PivotTo`, so it sticks).

Smaller: steering authority at a standstill went from `0.3` to `0.45` (a parked cart
should still pivot), and the ground-normal tracking rate is now a config value (`26`)
because a loop needs the body to follow the surface quickly.

## v0.4 — what changed

Three real bugs, all found by driving it:

**1. The cart drove itself, forever.** `CharacterCoupling` called
`humanoid:Move(...)` every frame in the PUSH phase so the run animation would play.
A humanoid that always walks is a free engine: it walked into the coupling spring and
pushed the cart forever, so releasing the keys did nothing. On top of that, Roblox's
default controls were still enabled, so WASD moved the *character* as well as the
cart and the two fought each other through the spring — which is why steering felt
like glue.
- The player's controls are now **disabled** while coupled (and handed back on
  death / unbind), `WalkSpeed` is pinned to 0, and the run cycle is played **manually**
  at a rate matched to the cart's real speed. No humanoid force enters the physics at all.

**2. The casters were buried.** `Chassis` is the only colliding part and it was a thin
slab floating at ride height, so gravity dropped the whole rig 0.44 studs and the wheels
sank into the baseplate. The collider is now `1.6 × 1.24 × 2.3` — it reaches the ground —
with the density cut to `5.65` so the mass stays ~26 and the handling is unchanged.

**3. You spawned across the map from your cart.** The spring then dragged you 30 studs
sideways, which reads as "the controls are broken". You now spawn right behind your own
cart (client-side `PivotTo`, so it sticks).

Smaller: steering authority at a standstill went from `0.3` to `0.45` (a parked cart
should still pivot), and the ground-normal tracking rate is now a config value (`26`)
because a loop needs the body to follow the surface quickly.

## Earlier

Versions whose full detail lives in the sections above are not repeated here.

**v0.5.0** — cart scaled 1.5× (`Rig.Scale`) with upgrades/VFX/collider following, grips
pinned to the pusher's chest height; white smoke; black trail with 6 white stripe pairs;
ramps, loop track, pads and spawn grown to match. Shot `cart_scale.png` (before/after vs a
5.2-stud player) and `cart_vfx.png` (smoke + trail).

**v0.4.1** — fixed the cart driving itself forward forever (the humanoid was walking into
the coupling spring, and Roblox's own controls fought the cart); player controls are
disabled while coupled and the run animation is played manually. Collider now reaches the
ground (casters were buried 0.44 studs). You spawn behind your own cart instead of across
the map. Steering floor 0.3 → 0.45. Arena replaced: 1024 baseplate, big + small ramp side
by side, one 16-stud loop-the-loop with a flush entry. Sim check still 12/12.

**v0.4** — positional audio for roll/drift/boost/land/score with a load watchdog and `M` mute;
drift-thruster upgrade on `Mount_Left`/`Mount_Right` (deepens an existing slide, +10° slip in
the sim); four cart themes picked server-side per player, read back into the renders;
server-side speed/teleport validation with `CheatFlags` and a 3-strike reset; sim check grew
from 5 to 11 assertions; themes shot.

**v0.3** — casters spin + swivel (Motor6D chain with a welded fallback), lower rack, corner
caps, seat back, handle brace + plate, tread blocks, bigger wheels; touch controls + input
relay; afterburner upgrade with heat/overheat and HUD bar; `R` reset; touch layout shot.

**v0.2** — rebuilt rig, retuned physics off a Python sim, air steering, landing wobble,
camera shake, drift/airtime scoring with combo multiplier, sparks, `CartGame.rbxlx`,
render/build/verify toolchain, ramp entry-lip fix.

**v0.1** — cart rig, force-based drift model, smoke/trail VFX, character coupling,
generated arena.
