--!nonstrict
--[[
	CartUpgrades  (v0.4)
	Mountable parts that change how the cart drives. Two of them so far:

	  AFTERBURNER    Mount_Top     +accel while firing, stores heat, locks out
	                              when you hold it too long
	  DRIFT THRUSTER Mount_Left    side pods that push the tail out while you are
	                Mount_Right   already sliding — rewards committed drifts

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
	return { heat = 0, locked = 0, firing = false, active = false, thrusters = false }
end

-- ── part helpers ────────────────────────────────────────────────────────────
local function part(name, size, cf, color, parent)
	local p = Instance.new("Part")
	p.Name = name
	p.Size = scaledSize(size)
	p.CFrame = scaledCF(cf)
	p.Color = color
	p.Material = Enum.Material.SmoothPlastic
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

local function cylinder(name, size, cf, color, parent)
	local p = part(name, size, cf, color, parent)
	p.Shape = Enum.PartType.Cylinder
	return p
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

	local model = Instance.new("Model")
	model.Name = "Afterburner"

	local axisZ = CFrame.Angles(0, math.rad(90), 0)
	local tank = cylinder("Tank", Vector3.new(1.2, 0.46, 0.46), axisZ, C.Frame, model)
	model.PrimaryPart = tank

	cylinder("Nozzle", Vector3.new(0.26, 0.3, 0.3), CFrame.new(0, 0, 0.72) * axisZ, C.Grip, model)
	part("Cap", Vector3.new(0.5, 0.5, 0.14), CFrame.new(0, 0, -0.62), C.Accent, model)
	part("FinL", Vector3.new(0.06, 0.34, 0.56), CFrame.new(-0.28, 0, 0.06), C.Accent, model)
	part("FinR", Vector3.new(0.06, 0.34, 0.56), CFrame.new(0.28, 0, 0.06), C.Accent, model)
	part("StrapFront", Vector3.new(0.58, 0.1, 0.1), CFrame.new(0, -0.2, -0.3), C.Grip, model)
	part("StrapRear", Vector3.new(0.58, 0.1, 0.1), CFrame.new(0, -0.2, 0.3), C.Grip, model)

	local mark = Instance.new("Attachment")
	mark.Name = "NozzleAttach"
	mark.CFrame = CFrame.new(0, 0, 0.88)
	mark.Parent = tank

	CartMounts.attach(cart, "Mount_Top", model, CFrame.new(0, 0.28, 0))
	cart:SetAttribute("Afterburner", true)
	state[cart] = state[cart] or blankState()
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

	local function pod()
		local model = Instance.new("Model")
		model.Name = "DriftThruster"
		local body = cylinder("PodBody", Vector3.new(0.46, 0.28, 0.28), CFrame.new(0.08, 0, 0), C.Frame, model)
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
		st.firing = firing and accel.Magnitude > 0
		st.active = st.firing
	else
		st.firing = false
		st.active = false
		st.heat = math.max(0, st.heat - A.CoolRate * dt)
	end

	-- ── drift thrusters ────────────────────────────────────────────────────
	st.thrusters = false
	if D.Enabled and CartUpgrades.hasThrusters(cart) then
		local slip = input.slip or 0
		local speed = input.speed or 0
		if input.drifting and math.abs(slip) > D.MinSlip and speed > D.MinSpeed then
			-- push in the direction the cart is ALREADY sliding, so the slide deepens
			local dir = (slip >= 0) and 1 or -1
			accel = accel + Vector3.new(dir * D.LateralAccel, 0, 0)
			st.thrusters = true
		end
	end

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

	-- thrusters
	for _, suffix in ipairs({ "L", "R" }) do
		local att = chassis:FindFirstChild("ThrusterFlameAttach" .. suffix)
		if att then
			local e = att:FindFirstChild("ThrusterFlame" .. suffix)
			if e then
				e.Enabled = st.thrusters == true
				e.Rate = st.thrusters and 130 or 0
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
