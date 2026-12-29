--!nonstrict
--[[
	CartConfig
	Every tunable number for the cart game lives here. Nothing else in the
	project hard-codes a magic value.

	UNITS
	  Distance : studs
	  Speed    : studs / second
	  Accel    : studs / second^2
	  Angles   : radians unless the name says Deg
]]

local CartConfig = {}

CartConfig.Version = "0.8.0"

-- Show the tuning HUD on join (F3 toggles it in game). Keep false for players.
CartConfig.Debug = false

CartConfig.Features = {
	Scoring = true,
	CameraShake = true,
	CameraLookAhead = true, -- yaw the view a little into the velocity direction
	CameraRollFollow = 0.35, -- fraction of surface tilt fed to camera roll (0 = level)
	ThemeKey = Enum.KeyCode.G, -- cycle cart theme (explicit player choice)
	ShakeToggleKey = Enum.KeyCode.T, -- toggle camera shake for this session
	ResetKey = Enum.KeyCode.R,
	TouchControls = true, -- auto-shows on touch devices
}

-- ─────────────────────────────────────────────────────────────────────────────
-- RIG  (visual + collider dimensions, all studs)
-- ─────────────────────────────────────────────────────────────────────────────
CartConfig.Rig = {
	-- "High"   = full wire grid, 4 treads/wheel  (~140 parts)
	-- "Medium" = wider grid, 2 treads/wheel      (~109 parts)  <- default
	-- "Low"    = solid panels, no treads         (~40 parts)
	Detail = "Medium",

	-- Uniform scale for the WHOLE cart. Every number in CartRig is in "rig
	-- units" and gets multiplied by this, so a bigger cart is one value, not 200
	-- edited numbers. 1.5 makes the handle sit at ~4 studs, i.e. a big, brash
	-- trolley next to a 5-stud player instead of a knee-high toy.
	Scale = 1.5,

	BasketWidth = 2.1,
	BasketLength = 3.0,
	BasketHeight = 1.45,
	BasketFloorY = 0.34, -- basket floor, relative to the Chassis centre
	WireThickness = 0.085,
	WireSpacing = 0.36,

	RideHeight = 0.62, -- Chassis centre above the ground
	-- The ONLY collider on the cart, and it must reach the ground: the wheels are
	-- non-colliding, so a thin slab lets gravity sink the whole rig 0.44 studs and
	-- buries the casters. Height = 2 * RideHeight, density cut to keep mass ~26.
	ChassisSize = Vector3.new(1.6, 1.24, 2.3),
	Density = 5.65, -- -> mass is still roughly 26

	WheelRadius = 0.36,
	WheelWidth = 0.22,
	WheelInset = 0.22, -- how far in from the basket edge the casters sit
	Treads = { High = 4, Medium = 2, Low = 0 },

	LowerRackY = -0.18, -- the wire shelf between the casters (v0.3)
	LowerRackWidth = 1.3,

	HandleY = 2.02, -- handle bar height, relative to the Chassis centre
	HandleWidth = 2.3,

	-- Every cart uses this palette unless you turn ThemePerPlayer on.
	DefaultTheme = "Classic",
	ThemePerPlayer = false, -- true = UserId % #ThemeOrder picks a palette

	-- Palette used when a theme is not specified.
	Colors = {
		Basket = Color3.fromRGB(214, 216, 220),
		BasketShade = Color3.fromRGB(148, 153, 160),
		Frame = Color3.fromRGB(66, 70, 76),
		Accent = Color3.fromRGB(226, 58, 62),
		Tire = Color3.fromRGB(36, 38, 42),
		Hub = Color3.fromRGB(176, 181, 188),
		Grip = Color3.fromRGB(40, 42, 48),
		Plaque = Color3.fromRGB(30, 32, 37),
	},
}

-- ── THEMES  (one palette per cart, cycled per player so a server looks alive)
CartConfig.Rig.Themes = {
	Classic = {
		Basket = Color3.fromRGB(214, 216, 220),
		BasketShade = Color3.fromRGB(148, 153, 160),
		Frame = Color3.fromRGB(66, 70, 76),
		Accent = Color3.fromRGB(226, 58, 62),
		Tire = Color3.fromRGB(36, 38, 42),
		Hub = Color3.fromRGB(176, 181, 188),
		Grip = Color3.fromRGB(40, 42, 48),
		Plaque = Color3.fromRGB(30, 32, 37),
	},
	Rusty = {
		Basket = Color3.fromRGB(172, 132, 96),
		BasketShade = Color3.fromRGB(118, 88, 62),
		Frame = Color3.fromRGB(74, 58, 46),
		Accent = Color3.fromRGB(198, 96, 44),
		Tire = Color3.fromRGB(32, 28, 26),
		Hub = Color3.fromRGB(152, 132, 108),
		Grip = Color3.fromRGB(50, 40, 32),
		Plaque = Color3.fromRGB(26, 20, 16),
	},
	Neon = {
		Basket = Color3.fromRGB(92, 104, 122),
		BasketShade = Color3.fromRGB(52, 60, 76),
		Frame = Color3.fromRGB(28, 32, 40),
		Accent = Color3.fromRGB(0, 224, 255),
		Tire = Color3.fromRGB(18, 20, 26),
		Hub = Color3.fromRGB(150, 162, 184),
		Grip = Color3.fromRGB(16, 18, 24),
		Plaque = Color3.fromRGB(10, 12, 18),
	},
	MallCop = {
		Basket = Color3.fromRGB(236, 238, 242),
		BasketShade = Color3.fromRGB(176, 182, 196),
		Frame = Color3.fromRGB(44, 50, 66),
		Accent = Color3.fromRGB(52, 118, 226),
		Tire = Color3.fromRGB(30, 34, 44),
		Hub = Color3.fromRGB(200, 208, 222),
		Grip = Color3.fromRGB(36, 42, 56),
		Plaque = Color3.fromRGB(24, 28, 38),
	},
}

-- Order the server assigns carts in.
CartConfig.Rig.ThemeOrder = { "Classic", "Rusty", "Neon", "MallCop" }

-- ─────────────────────────────────────────────────────────────────────────────
-- WHEELS  (cosmetic caster animation, driven locally on every client)
-- ─────────────────────────────────────────────────────────────────────────────
CartConfig.Wheels = {
	Enabled = true,
	-- true  = casters are a Motor6D chain (they spin + swivel)
	-- false = everything welded like v0.2 (safe mode: wheels sit still)
	UseJoints = true,
	SpinScale = 1.0, -- spin rate = forward speed / radius * SpinScale
	CasterTrail = 0.22, -- rig units the wheel sits BEHIND its swivel pivot (real caster trail)
	CasterSteerMax = 0.62, -- radians the casters can swivel (casters align to travel)
	CasterResponsiveness = 9, -- how fast they snap to the new direction
}

-- ─────────────────────────────────────────────────────────────────────────────
-- PHYSICS  (force-based arcade cart: drives like a heavy trolley on casters)
-- ─────────────────────────────────────────────────────────────────────────────
CartConfig.Physics = {
	MaxSpeed = 96, -- top speed, studs/s
	ReverseMaxSpeed = 26,
	PushSpeedFalloff = 3, -- short taper near MaxSpeed; preserves the old top-speed range

	Accel = 145, -- acceleration produced by the avatar's push effort
	Brake = 132, -- deceleration when holding back
	CoastDrag = 1.5, -- drag with no throttle (1/s -> higher = stops sooner)
	RollingFriction = 4, -- extra constant-ish drag, stops it creeping

	-- Lateral grip is what cancels sideways slide. Low = slippery casters.
	GripLat = 17, -- normal grip (1/s)
	GripLatDrift = 6.0, -- grip while drifting  <- the "floaty" dial
	GripLatAir = 0.15,

	Downforce = 22, -- extra -up force, keeps it planted over crests
	DownforceDrift = 46,

	SteerRate = 1.75, -- steering-effort scale at full authority
	SteerForce = 1.2, -- differential hand-acceleration per unit of steering effort
	SteerDamping = 2.0, -- opposing hand effort proportional to actual yaw rate
	SteerFullSpeed = 34, -- speed at which steering has full authority
	SteerAuthFloor = 0.45, -- authority left at a standstill (0.3 felt like glue)
	DriftSteerMul = 1.35, -- you can carve harder while sliding
	AirSteerMul = 0.5, -- yaw authority while airborne

	GroundNormalRate = 26, -- how fast the body follows the surface (loops need it high)
	StabilityResponsiveness = 11, -- ground-normal stabilization; yaw remains physical
	StabilityResponsivenessDrift = 5.5,
	StabilityResponsivenessAir = 5, -- AlignOrientation's documented minimum
	MaxTorque = 3e5,

	-- Drift state machine (radians of slip between heading and velocity)
	DriftEnterSlip = 0.30,
	DriftExitSlip = 0.12,
	DriftMinSpeed = 24,

	-- Feel / juice
	LeanRollMax = 0.17, -- body roll outward in a hard corner
	LeanRollGain = 0.0075,
	LeanPitchMax = 0.10, -- nose up under acceleration
	LeanPitchGain = 0.0011,
	LeanSmooth = 9,

	LandingWobble = 0.055, -- chassis wobble amplitude on a hard landing
	LandingWobbleDecay = 5.5,

	-- Drift initiation + input shaping
	-- Drift changes grip and steering effort; it never injects yaw or velocity directly.
	DriftThrottleCut = 0.30, -- fraction of push effort shed while drifting
	InputRampSteer = 14, -- 1/s smoothing toward the raw steer input
	InputRampPedal = 9, -- 1/s smoothing toward the raw throttle input
	InputRampBrake = 20, -- brakes bite faster than throttle spools up
	BoostPadAccel = 85, -- extra forward accel on a BoostPad zone (studs/s^2)

	AirSpeedForHang = 34, -- above this the pusher's feet leave the ground
}

-- ─────────────────────────────────────────────────────────────────────────────
-- NON-ENGINE ACCESSORIES  (mountable dressing; no propulsion or steering forces)
-- ─────────────────────────────────────────────────────────────────────────────
CartConfig.Upgrades = {
	-- Cosmetic accessories on Mount_Belt / Mount_Front / Mount_Handle.
	-- Cargo jiggles on a visual spring and stays Massless by design.
	Cargo = { Enabled = true },
	BumperGuard = { Enabled = true },
	HandleGear = { Enabled = true },
}

-- ─────────────────────────────────────────────────────────────────────────────
-- AUTHORITY  (light server-side validation of the client-owned cart)
-- ─────────────────────────────────────────────────────────────────────────────
CartConfig.Authority = {
	Enabled = true,
	SampleRate = 4, -- checks per second
	-- horizontal speed above MaxSpeed + this tolerance = snapshot reset
	SpeedTolerance = 45,
	MaxTeleportStuds = 150, -- a single-tick jump bigger than this is a teleport
	MaxViolations = 3, -- strikes before a hard reset (still keeps the score)
}

-- ─────────────────────────────────────────────────────────────────────────────
-- SCORING  (drift chain + airtime)
-- ─────────────────────────────────────────────────────────────────────────────
CartConfig.Scoring = {
	DriftPointsPerSecond = 95,
	AirPointsPerSecond = 150,
	BankThreshold = 200, -- a drift must be worth at least this to bank
	ComboStep = 0.6, -- multiplier gained per banked drift
	ComboMax = 6,
	ComboWindow = 1.15, -- seconds of no drift before the chain is banked
	LoopPoints = 500, -- completing the loop-the-loop (before multiplier)
	ConePoints = 50, -- knocking a traffic cone
	BumpPoints = 25, -- bumping another player's cart hard enough to register
	DeliveryPoints = 250, -- stopping on the DeliveryPad with the cargo aboard
}

-- ─────────────────────────────────────────────────────────────────────────────
-- COUPLING  (force-limited two-hand push/steer model)
-- ─────────────────────────────────────────────────────────────────────────────
CartConfig.Coupling = {
	-- The hands are the primary physical connection to the cart.
	HandResponsiveness = 36,
	HandOrientationResponsiveness = 18,
	HandMaxForce = 24000,
	HandMaxTorque = 12000,
	GripBreakDistance = 4.5,
	GripReattachDistance = 2.5,
	ReactionMaxForce = 30000,
	-- Character-only stance stabilization. These bodies act on the avatar, not
	-- through a cart attachment, so the hands remain the primary cart coupling.
	StanceMaxForce = 18000,
	StancePositionP = 1200,
	StancePositionD = 140,
	StanceGyroP = 3000,
	StanceGyroD = 300,

	HangPitchBack = math.rad(58),
	HangRollSwing = 0.55,

	OrientationMaxTorque = 400000,
	RunSpeedReference = 15,
	HangAnimationSpeed = 45,
	-- Watchdog: release the coupling if the cart outruns the character by this much.
	StuckDistance = 14, -- studs behind the grip
	StuckSpeed = 18, -- studs/s the cart must be doing
	StuckTime = 1.5, -- seconds beyond the grip before releasing
	-- Procedural lean/roll while pushing (see CharacterCoupling:_step).
	PushLeanMax = 0.20,
	PushRollGain = 0.30,
	PushRollMax = 0.22,

	-- Optional clips. Empty slots use the avatar's own clips or procedural posing.
	Animations = {
		PushLoop = "",
		Idle = "",
		Brace = "",
		PushTurnLeft = "",
		PushTurnRight = "",
		HangIdle = "",
		HangAccel = "",
		HangTurnLeft = "",
		HangTurnRight = "",
	},
}

-- ─────────────────────────────────────────────────────────────────────────────
-- VFX  (drift smoke, trail ribbon, acceleration puffs, landing dust, sparks)
-- ─────────────────────────────────────────────────────────────────────────────
CartConfig.VFX = {
	SmokeEnabled = true,
	SmokeRate = 95,
	SmokeSlipEnter = 0.20,
	SmokeSlipFull = 0.55,
	SmokeSpeedMin = 14,

	PuffRate = 34,
	LandDustRate = 70,
	RollDustRate = 28,
	RollDustSpeedMax = 20,
	BrakeDustRate = 46,
	SpeedLineRate = 120,
	SpeedLineSpeedMin = 55,
	SpeedLineSpeedFull = 110,

	SparkEnabled = true,
	SparkSlip = 0.45,
	SparkSpeedMin = 45,
	SparkRate = 26,

	TrailEnabled = true,
	TrailSpeedMin = 42,
	TrailLifetime = 0.5,

	SmokeColor = Color3.fromRGB(255, 255, 255), -- the smoke is white
	SmokeColorDrift = Color3.fromRGB(255, 252, 245), -- barely warm, stays white
	SparkColor = Color3.fromRGB(255, 206, 120),
	-- Light trail, no black banding (TrailStripes = 0 -> one solid colour).
	TrailColor = Color3.fromRGB(255, 255, 255),
	TrailStripeColor = Color3.fromRGB(228, 236, 255),
	TrailStripes = 0,
	-- Persistent rubber skid marks (owner-local pooled segments; the white
	-- air trail above stays white -- these are tyre marks on the ground).
	SkidEnabled = true,
	SkidSlipEnter = 0.28,
	SkidLifetime = 6, -- seconds a mark takes to fade out

}

-- ─────────────────────────────────────────────────────────────────────────────
-- AUDIO
-- These IDs are stock Roblox rbxasset paths used as placeholders. Any ID that
-- fails to load is dropped silently, so the game never breaks — swap them for
-- your own uploads and everything else just works.
-- ─────────────────────────────────────────────────────────────────────────────
CartConfig.Audio = {
	Enabled = true,
	MasterVolume = 0.6,

	Roll = {
		Id = "rbxasset://sounds/action_footsteps_plastic.mp3",
		Volume = 0.34, PitchMin = 0.34, PitchMax = 0.95,
		MinSpeed = 5, MaxSpeed = 96, Loop = true,
	},
	Drift = {
		Id = "rbxasset://sounds/impact_water.mp3",
		Volume = 0.30, PitchMin = 0.55, PitchMax = 1.2,
		Loop = true,
	},
	Land = {
		Id = "rbxasset://sounds/snap.mp3",
		Volume = 0.55, PitchMin = 0.7, PitchMax = 1.1,
	},
	Score = {
		Id = "rbxasset://sounds/electronicpingshort.wav",
		Volume = 0.35, PitchMin = 1.0, PitchMax = 1.5,
	},
	-- v0.7 layers (still stock placeholders -- swap the IDs, keep the mix logic)
	Wind = {
		Id = "rbxasset://sounds/action_footsteps_plastic.mp3",
		Volume = 0.30, PitchMin = 0.9, PitchMax = 1.9,
		MinSpeed = 55, MaxSpeed = 122, Loop = true,
	},
	Impact = {
		Id = "rbxasset://sounds/snap.mp3",
		Volume = 0.55, PitchMin = 0.6, PitchMax = 1.3,
	},
	Bell = {
		Id = "rbxasset://sounds/electronicpingshort.wav",
		Volume = 0.4, PitchMin = 1.8, PitchMax = 1.8,
	},
}

-- ─────────────────────────────────────────────────────────────────────────────
-- ARENA
-- ─────────────────────────────────────────────────────────────────────────────
CartConfig.Arena = {
	-- false = use the ramps already in the place file (default)
	-- true  = generate the full Size x Size test playground around the origin
	BuildArena = false,
	Size = 1024,
	-- Loop-the-loop geometry, mirrored from tools/arena_def.py (keep in sync).
	LoopX = 26, -- entry line (centre of the ring drifts +X across the lap)
	LoopZ = -78,
	LoopR = 8, -- inner radius
	LoopDrift = 12, -- sideways shift from entry to exit
	LoopWidth = 15,
}

return CartConfig
