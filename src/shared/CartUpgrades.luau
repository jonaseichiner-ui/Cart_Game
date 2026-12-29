--!nonstrict
--[[
	CartUpgrades  (v0.4)
	Mountable parts that change how the cart drives. Two of them so far:

	  AFTERBURNER    Mount_Top     +accel while firing, stores heat, locks out
	                              when you hold it too long
	  DRIFT THRUSTER Mount_Left    side pods that push the tail out while you are
	                Mount_Right   already sliding — rewards committed drifts

	v0.7 adds cargo (Mount_Belt), a bumper guard (Mount_Front) and handle
	gear (Mount_Handle -- bell + lamp), theme-aware palettes, a heat gauge on
	the afterburner tank, side-aware thruster flames with a real yaw kick,
	and replicated BoostActive/ThrusterSide attributes so other players see
	the flames (CartVFX builds the emitters for every cart).

	Every upgrade follows the same three pieces:
	  1. attach*()  builds geometry and welds it through CartMounts (part of the
	                same rigid body, so mass and mounts are real)
	  2. step()     turns state into a force, in CHASSIS-LOCAL space
	  3. updates()  local cosmetics (flames, lights)

	Adding a third upgrade means one function + one branch in step(). Nothing in
	CartDrive or the rig needs to know about it.
]]

local CartUpgrades = {}

local Cfg = require(script.Parent.CartConfig)
local CartMounts = require(script.Parent.CartMounts)

local A = Cfg.Upgrades.Afterburner
local D = Cfg.Upgrades.DriftThruster
local C = Cfg.Rig.Colors

-- Theme-aware palette (was hard-coded Classic, so upgrades never followed
-- a themed cart).
local function paletteFor(cart)
	local themes = Cfg.Rig.Themes or {}
	return themes[cart:GetAttribute("Theme") or ""] or C
end

local function setCartAttr(cart, name, value)
	if cart:GetAttribute(name) ~= value then
		cart:SetAttribute(name, value)
	end
end

-- Upgrades are modelled in the same "rig units" as the cart, so they scale with
-- CartConfig.Rig.Scale or a big cart ends up with a toy rocket on the roof.
local S = Cfg.Rig.Scale or 1
local function scaledSize(v: Vector3): Vector3
	return v * S
end
local function scaledCF(cf: CFrame): CFrame
	return CFrame.new(cf.Position * S) * (cf - cf.Position)
end

local state: { [Model]: any } = {}

local function blankState()
	return { heat = 0, locked = 0, firing = false, active = false, thrusters = false, thrusterSide = 0, gauges = nil }
end

-- ── part helpers ────────────────────────────────────────────────────────────
local function part(name, size, cf, color, parent, material, reflectance)
	local p = Instance.new("Part")
	p.Name = name
	p.Size = scaledSize(size)
	p.CFrame = scaledCF(cf)
	p.Color = color
	p.Material = material or Enum.Material.SmoothPlastic
	p.Reflectance = reflectance or 0
	p.Anchored = false
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.Massless = true
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Parent = parent
	return p
end

local function cylinder(name, size, cf, color, parent, material, reflectance)
	local p = part(name, size, cf, color, parent, material, reflectance)
	p.Shape = Enum.PartType.Cylinder
	return p
end

local function motorJoint(name, part0, part1)
	local m = Instance.new("Motor6D")
	m.Name = name
	m.Part0 = part0
	m.Part1 = part1
	m.C0 = part0.CFrame:Inverse() * part1.CFrame
	m.C1 = CFrame.new()
	m.Parent = part1
	return m
end

-- ── upgrade 1: afterburner ──────────────────────────────────────────────────
-- Built around the model pivot (the tank), nozzle pointing +Z (behind the cart).
function CartUpgrades.attachAfterburner(cart: Model): Model?
	if not A.Enabled then
		return nil
	end
	if cart:GetAttribute("Afterburner") then
		return cart:FindFirstChild("Afterburner")
	end

	local C = paletteFor(cart)
	local model = Instance.new("Model")
	model.Name = "Afterburner"

	local axisZ = CFrame.Angles(0, math.rad(90), 0)
	local tank = cylinder("Tank", Vector3.new(1.2, 0.46, 0.46), axisZ, C.Frame, model,
		Enum.Material.Metal, 0.35)
	model.PrimaryPart = tank

	cylinder("Nozzle", Vector3.new(0.26, 0.3, 0.3), CFrame.new(0, 0, 0.72) * axisZ, C.Grip, model)
	part("Cap", Vector3.new(0.5, 0.5, 0.14), CFrame.new(0, 0, -0.62), C.Accent, model)
	part("FinL", Vector3.new(0.06, 0.34, 0.56), CFrame.new(-0.28, 0, 0.06), C.Accent, model)
	part("FinR", Vector3.new(0.06, 0.34, 0.56), CFrame.new(0.28, 0, 0.06), C.Accent, model)
	part("StrapFront", Vector3.new(0.58, 0.1, 0.1), CFrame.new(0, -0.2, -0.3), C.Grip, model)
	part("StrapRear", Vector3.new(0.58, 0.1, 0.1), CFrame.new(0, -0.2, 0.3), C.Grip, model)

	-- heat gauge: five Neon segments on top of the tank, lit by heat level.
	-- Transparency is driven by the owner in updateFlames; the segments are
	-- replicated geometry so the gauge exists for everyone.
	local gauges = {}
	for i = 1, 5 do
		gauges[i] = part("HeatGauge" .. i, Vector3.new(0.36, 0.06, 0.08),
			CFrame.new(0, 0.27, -0.26 + (i - 1) * 0.13), C.Accent, model,
			Enum.Material.Neon, 0)
		gauges[i].Transparency = 0.8
	end

	local mark = Instance.new("Attachment")
	mark.Name = "NozzleAttach"
	mark.CFrame = CFrame.new(0, 0, 0.88)
	mark.Parent = tank

	CartMounts.attach(cart, "Mount_Top", model, CFrame.new(0, 0.28, 0))
	cart:SetAttribute("Afterburner", true)
	local st = state[cart] or blankState()
	st.gauges = gauges
	state[cart] = st
	return model
end

-- ── upgrade 2: drift thrusters ──────────────────────────────────────────────
-- One pod shape, mirrored onto both sides. Nozzle points -X in local space, so
-- the right-hand pod is attached with a 180 degree yaw offset.
function CartUpgrades.attachDriftThrusters(cart: Model)
	if not D.Enabled then
		return
	end
	if cart:GetAttribute("DriftThrusters") then
		return
	end

	local C = paletteFor(cart)
	local function pod()
		local model = Instance.new("Model")
		model.Name = "DriftThruster"
		local body = cylinder("PodBody", Vector3.new(0.46, 0.28, 0.28), CFrame.new(0.08, 0, 0), C.Frame, model,
			Enum.Material.Metal, 0.3)
		model.PrimaryPart = body
		cylinder("PodNozzle", Vector3.new(0.16, 0.2, 0.2), CFrame.new(-0.2, 0, 0), C.Grip, model)
		part("PodFin", Vector3.new(0.3, 0.24, 0.06), CFrame.new(0.08, 0.02, 0), C.Accent, model)
		part("PodStrap", Vector3.new(0.14, 0.1, 0.28), CFrame.new(0.06, 0, 0), C.Grip, model)
		return model
	end

	CartMounts.attach(cart, "Mount_Left", pod(), CFrame.new(0.02, 0, 0))
	CartMounts.attach(cart, "Mount_Right", pod(), CFrame.Angles(0, math.pi, 0) * CFrame.new(0.02, 0, 0))
	cart:SetAttribute("DriftThrusters", true)
	state[cart] = state[cart] or blankState()
end

-- ── dressing: cargo load in the basket (Mount_Belt) ─────────────────────────
-- A crate + groceries on their own Motor6D root ("CargoFlex" -- animated by
-- CartWheels). Massless welded parts: pure visual weight, handling unchanged.
function CartUpgrades.attachCargo(cart: Model)
	if not (Cfg.Upgrades.Cargo and Cfg.Upgrades.Cargo.Enabled) then
		return
	end
	if cart:GetAttribute("Cargo") then
		return
	end
	local chassis = cart.PrimaryPart
	local mount = CartMounts.getMount(cart, "Mount_Belt")
	if not chassis or not mount then
		return
	end
	local C = paletteFor(cart)
	local model = Instance.new("Model")
	model.Name = "Cargo"

	local rootCF = mount.WorldCFrame * CFrame.new(0, 0.02, 0)
	local root = Instance.new("Part")
	root.Name = "CargoRoot"
	root.Size = scaledSize(Vector3.new(0.2, 0.2, 0.2))
	root.CFrame = rootCF
	root.Transparency = 1
	root.CanCollide = false
	root.CanQuery = false
	root.CanTouch = false
	root.Massless = true
	root.Parent = model
	motorJoint("CargoFlex", chassis, root)

	local function cargoPart(name, size, localCF, color, material)
		local partInst = Instance.new("Part")
		partInst.Name = name
		partInst.Size = scaledSize(size)
		partInst.CFrame = rootCF * (CFrame.new(localCF.Position * S) * (localCF - localCF.Position))
		partInst.Color = color
		partInst.Material = material or Enum.Material.SmoothPlastic
		partInst.Anchored = false
		partInst.CanCollide = false
		partInst.CanQuery = false
		partInst.CanTouch = false
		partInst.Massless = true
		partInst.TopSurface = Enum.SurfaceType.Smooth
		partInst.BottomSurface = Enum.SurfaceType.Smooth
		partInst.Parent = model
		local w = Instance.new("WeldConstraint")
		w.Part0 = root
		w.Part1 = partInst
		w.Parent = partInst
		return partInst
	end

	cargoPart("Crate", Vector3.new(1.15, 0.72, 0.95), CFrame.new(0, 0.4, 0),
		Color3.fromRGB(186, 150, 102), Enum.Material.Wood)
	cargoPart("BagL", Vector3.new(0.48, 0.62, 0.36),
		CFrame.new(-0.36, 1.0, -0.12) * CFrame.Angles(0, 0, 0.14),
		Color3.fromRGB(238, 236, 228))
	cargoPart("CerealBox", Vector3.new(0.52, 0.8, 0.24),
		CFrame.new(0.34, 1.08, 0.16) * CFrame.Angles(-0.16, 0, 0), C.Accent)
	cargoPart("MilkCarton", Vector3.new(0.32, 0.62, 0.32),
		CFrame.new(0.02, 1.02, -0.3) * CFrame.Angles(0, 0.3, -0.1),
		Color3.fromRGB(240, 244, 250))
	cargoPart("Bottle", Vector3.new(0.3, 0.68, 0.3),
		CFrame.new(-0.08, 1.05, 0.3) * CFrame.Angles(0, 0, 0.1),
		Color3.fromRGB(72, 150, 96))

	model.Parent = cart
	cart:SetAttribute("Cargo", true)
end

-- ── dressing: front bumper guard (Mount_Front) ───────────────────────────────
function CartUpgrades.attachBumperGuard(cart: Model)
	if not (Cfg.Upgrades.BumperGuard and Cfg.Upgrades.BumperGuard.Enabled) then
		return
	end
	if cart:GetAttribute("BumperGuard") then
		return
	end
	local C = paletteFor(cart)
	local model = Instance.new("Model")
	model.Name = "BumperGuard"
	part("GuardBar", Vector3.new(2.3, 0.15, 0.15), CFrame.new(0, 0, 0), C.Frame, model,
		Enum.Material.Metal, 0.35)
	for _, sx in ipairs({ -1, 1 }) do
		part("GuardUpright", Vector3.new(0.12, 0.5, 0.12),
			CFrame.new(sx * 0.85, -0.22, 0.08), C.Frame, model, Enum.Material.Metal, 0.3)
		part("GuardCap", Vector3.new(0.2, 0.2, 0.2),
			CFrame.new(sx * 1.15, 0, 0), C.Grip, model)
	end
	part("GuardStrip", Vector3.new(1.7, 0.09, 0.06), CFrame.new(0, 0, -0.11), C.Accent, model,
		Enum.Material.Neon, 0)
	CartMounts.attach(cart, "Mount_Front", model, CFrame.new(0, -0.05, -0.3))
	cart:SetAttribute("BumperGuard", true)
end

-- ── dressing: handle bell + lamp (Mount_Handle) ──────────────────────────────
function CartUpgrades.attachHandleGear(cart: Model)
	if not (Cfg.Upgrades.HandleGear and Cfg.Upgrades.HandleGear.Enabled) then
		return
	end
	if cart:GetAttribute("HandleGear") then
		return
	end
	local C = paletteFor(cart)
	local model = Instance.new("Model")
	model.Name = "HandleGear"
	part("BellBase", Vector3.new(0.16, 0.08, 0.16), CFrame.new(0.8, -0.05, 0), C.Grip, model)
	cylinder("Bell", Vector3.new(0.15, 0.26, 0.26),
		CFrame.new(0.8, 0.08, 0) * CFrame.Angles(0, 0, math.pi / 2), C.Hub, model,
		Enum.Material.Metal, 0.5)
	local lamp = part("Lamp", Vector3.new(0.34, 0.2, 0.18), CFrame.new(-0.85, 0.02, -0.05),
		C.Grip, model)
	part("LampFace", Vector3.new(0.26, 0.13, 0.05), CFrame.new(-0.85, 0.02, -0.16),
		Color3.fromRGB(255, 240, 190), model, Enum.Material.Neon, 0)
	local spot = Instance.new("SpotLight")
	spot.Name = "LampBeam"
	spot.Angle = 55
	spot.Brightness = 1.1
	spot.Range = 22
	spot.Color = Color3.fromRGB(255, 238, 190)
	spot.Face = Enum.NormalId.Front
	spot.Parent = lamp
	CartMounts.attach(cart, "Mount_Handle", model, CFrame.new(0, 0.2, 0))
	cart:SetAttribute("HandleGear", true)
end

function CartUpgrades.hasAfterburner(cart: Model): boolean
	return cart:GetAttribute("Afterburner") == true
end

function CartUpgrades.hasThrusters(cart: Model): boolean
	return cart:GetAttribute("DriftThrusters") == true
end

-- Installs everything this build ships with.
function CartUpgrades.installAll(cart: Model)
	CartUpgrades.attachAfterburner(cart)
	CartUpgrades.attachDriftThrusters(cart)
	CartUpgrades.attachCargo(cart)
	CartUpgrades.attachBumperGuard(cart)
	CartUpgrades.attachHandleGear(cart)
end

-- ── heat / force ────────────────────────────────────────────────────────────
function CartUpgrades.status(cart: Model)
	return state[cart] or blankState()
end

--[[
	Turns upgrade state into force. Call once per frame from the owner.

	input = { boost = bool, drifting = bool, slip = number, fwdSpeed = number,
	          speed = number, throttle = number?, grounded = boolean? }

	Returns: localAccel (Vector3, studs/s^2 in CHASSIS space), speedBonus
]]
function CartUpgrades.step(cart: Model, dt: number, input: any): (Vector3, number)
	if not A.Enabled and not D.Enabled then
		return Vector3.zero, 0
	end

	local accel = Vector3.zero
	local speedBonus = 0

	local st = state[cart]
	if not st then
		st = blankState()
		state[cart] = st
	end

	-- ── afterburner ────────────────────────────────────────────────────────
	if A.Enabled and CartUpgrades.hasAfterburner(cart) then
		local wantFire = input.boost == true and input.grounded ~= false and (input.throttle or 0) > 0.05
		if st.locked > 0 then
			st.locked = math.max(0, st.locked - dt)
			wantFire = false
		end

		local firing = false
		if wantFire then
			firing = true
			st.heat = st.heat + A.HeatRate * dt
			if st.heat >= 100 then
				st.heat = 100
				st.locked = A.OverheatCooldown
				firing = false
			end
		else
			st.heat = math.max(0, st.heat - A.CoolRate * dt)
		end

		if firing and (input.fwdSpeed or 0) < Cfg.Physics.MaxSpeed + A.MaxSpeedBonus then
			accel = accel + Vector3.new(0, 0, -A.Accel)
			speedBonus = A.MaxSpeedBonus
		end
		st.firing = firing and accel.Z < 0
		st.active = st.firing
		-- replicated for other players' flame emitters (CartVFX reads these)
		setCartAttr(cart, "BoostActive", st.firing)
		setCartAttr(cart, "HeatBucket", math.floor(st.heat / 5))
	else
		st.firing = false
		st.active = false
		st.heat = math.max(0, st.heat - A.CoolRate * dt)
	end

	-- ── drift thrusters ────────────────────────────────────────────────────
	st.thrusters = false
	st.thrusterSide = 0
	if D.Enabled and CartUpgrades.hasThrusters(cart) then
		local slip = input.slip or 0
		local speed = input.speed or 0
		if input.drifting and math.abs(slip) > D.MinSlip and speed > D.MinSpeed then
			-- push in the direction the cart is ALREADY sliding, so the slide deepens
			local dir = (slip >= 0) and 1 or -1
			accel = accel + Vector3.new(dir * D.LateralAccel, 0, 0)
			st.thrusters = true
			st.thrusterSide = dir
			-- a sideways force through the centre only slides the whole cart;
			-- a small yaw kick is what actually rotates the tail out. The
			-- AlignOrientation still wins overall, this just feeds the slide.
			local chassis = cart.PrimaryPart
			if chassis then
				chassis.AssemblyAngularVelocity = chassis.AssemblyAngularVelocity
					+ chassis.CFrame.UpVector * (-dir * 0.16 * dt)
			end
		end
	end
	setCartAttr(cart, "ThrusterSide", st.thrusterSide)

	return accel, speedBonus
end

-- ── flames (owner client only) ──────────────────────────────────────────────
local function emitter(parent: Attachment, name: string, color: Color3, direction: Enum.NormalId)
	local e = Instance.new("ParticleEmitter")
	e.Name = name
	e.Texture = "rbxasset://textures/particles/sparkles_main.dds"
	e.Enabled = false
	e.Rate = 0
	e.Lifetime = NumberRange.new(0.18, 0.34)
	e.Speed = NumberRange.new(26, 42)
	e.SpreadAngle = Vector2.new(9, 9)
	e.EmissionDirection = direction
	e.Drag = 1.4
	e.LightEmission = 1
	e.LightInfluence = 0
	e.Acceleration = Vector3.new(0, 3, 0)
	e.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.9),
		NumberSequenceKeypoint.new(1, 0.15),
	})
	e.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.05),
		NumberSequenceKeypoint.new(0.6, 0.35),
		NumberSequenceKeypoint.new(1, 1),
	})
	e.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 246, 210)),
		ColorSequenceKeypoint.new(0.45, color),
		ColorSequenceKeypoint.new(1, Color3.fromRGB(120, 60, 30)),
	})
	e.Parent = parent
	return e
end

local function flameAttach(chassis: BasePart, name: string, localCF: CFrame): Attachment
	local att = chassis:FindFirstChild(name)
	if att then
		return att :: Attachment
	end
	att = Instance.new("Attachment")
	att.Name = name
	att.CFrame = scaledCF(localCF) -- rig units -> world
	att.Parent = chassis
	return att
end

function CartUpgrades.ensureFlames(cart: Model)
	local chassis = cart.PrimaryPart
	if not chassis then
		return
	end

	local roofY = Cfg.Rig.BasketFloorY + Cfg.Rig.BasketHeight + 0.5
	-- (all of the offsets below go through flameAttach, which scales them)
	if CartUpgrades.hasAfterburner(cart) and not chassis:FindFirstChild("BoostFlameAttach") then
		local att = flameAttach(chassis, "BoostFlameAttach", CFrame.new(0, roofY, 1.0))
		emitter(att, "BoostFlame", Cfg.VFX.FlameColor, Enum.NormalId.Back)
		local light = Instance.new("PointLight")
		light.Name = "BoostLight"
		light.Color = Cfg.VFX.FlameColor
		light.Range = 14
		light.Brightness = 0
		light.Parent = att
	end

	if CartUpgrades.hasThrusters(cart) then
		local sideY = Cfg.Rig.BasketFloorY + 0.55
		local halfW = Cfg.Rig.BasketWidth / 2
		if not chassis:FindFirstChild("ThrusterFlameAttachL") then
			emitter(flameAttach(chassis, "ThrusterFlameAttachL", CFrame.new(-halfW - 0.42, sideY, 0)),
				"ThrusterFlameL", Cfg.VFX.FlameColorHot, Enum.NormalId.Left)
		end
		if not chassis:FindFirstChild("ThrusterFlameAttachR") then
			emitter(flameAttach(chassis, "ThrusterFlameAttachR", CFrame.new(halfW + 0.42, sideY, 0)),
				"ThrusterFlameR", Cfg.VFX.FlameColorHot, Enum.NormalId.Right)
		end
	end
end

function CartUpgrades.updateFlames(cart: Model, dt: number)
	local chassis = cart.PrimaryPart
	if not chassis then
		return
	end
	local st = CartUpgrades.status(cart)

	-- afterburner
	local boostAtt = chassis:FindFirstChild("BoostFlameAttach")
	if boostAtt then
		local e = boostAtt:FindFirstChild("BoostFlame")
		local light = boostAtt:FindFirstChild("BoostLight")
		local firing = st.firing and st.locked <= 0 or false
		if st.gauges then
			for gi, gauge in ipairs(st.gauges) do
				if gauge and gauge.Parent then
					gauge.Transparency = (gi / 5 <= math.clamp(st.heat / 100, 0, 1)) and 0 or 0.8
				end
			end
		end
		if e then
			e.Enabled = firing
			e.Rate = firing and 220 or 0
			-- heat moves slowly: rebuild the sequences only when its bucket changes
			local bucket = math.floor(st.heat / 5)
			if e:GetAttribute("HeatBucket") ~= bucket then
				e:SetAttribute("HeatBucket", bucket)
				local t = math.clamp(st.heat / 100, 0, 1)
				e.Color = ColorSequence.new({
					ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 250, 235)),
					ColorSequenceKeypoint.new(0.45, Cfg.VFX.FlameColor:Lerp(Cfg.VFX.FlameColorHot, t)),
					ColorSequenceKeypoint.new(1, Color3.fromRGB(120, 60, 30)),
				})
				e.Speed = NumberRange.new(26 + 16 * t, 42 + 20 * t)
			end
		end
		if light then
			local target = firing and (6 + 8 * math.clamp(st.heat / 100, 0, 1)) or 0
			light.Brightness = light.Brightness + (target - light.Brightness) * math.clamp(dt * 10, 0, 1)
		end
	end

	-- thrusters: only the pod that is actually pushing fires. dir > 0 means
	-- accel toward +X, so the LEFT pod (at -X) does the pushing.
	for _, suffix in ipairs({ "L", "R" }) do
		local att = chassis:FindFirstChild("ThrusterFlameAttach" .. suffix)
		if att then
			local e = att:FindFirstChild("ThrusterFlame" .. suffix)
			if e then
				local side = st.thrusterSide or 0
				local firingSide = (suffix == "L" and side > 0) or (suffix == "R" and side < 0)
				local on = st.thrusters == true and firingSide
				e.Enabled = on
				e.Rate = on and 130 or 0
			end
		end
	end
end

function CartUpgrades.forget(cart: Model)
	state[cart] = nil
end

-- ── backwards-compatible aliases (v0.3 names) ───────────────────────────────
CartUpgrades.ensureFlame = CartUpgrades.ensureFlames
CartUpgrades.updateFlame = CartUpgrades.updateFlames

return CartUpgrades
