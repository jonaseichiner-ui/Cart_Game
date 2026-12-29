--!nonstrict
--[[
	CartVFX  (v2)
	All the smoke / trail / dust / sparks on the cart. Runs LOCALLY on every
	client for every cart, driven by the replicated physics, so:
	  * the pusher sees zero-latency effects
	  * other players see the same thing
	  * nothing is sent over the network to make particles appear

	Emitter ownership: ParticleEmitters are parented to Attachments so they emit
	from that exact point (rear casters, rear bumper, underside).
]]

local Players = game:GetService("Players")

local CartVFX = {}

local Cfg = require(script.Parent.CartConfig)
local V = Cfg.VFX

local SMOKE_TEX = "rbxasset://textures/particles/smoke_main.dds"
local SPARK_TEX = "rbxasset://textures/particles/sparkles_main.dds"

local cache: { [Model]: any } = {}

-- Everything in here is authored at scale 1; a bigger cart needs bigger puffs.
local SCALE = 1
local function px(v: number): number
	return v * SCALE
end
local function pxRange(a: number, b: number): NumberRange
	return NumberRange.new(px(a), px(b))
end
local function pxSeq(pairs: { { number } }): NumberSequence
	local keys = {}
	for _, pair in ipairs(pairs) do
		keys[#keys + 1] = NumberSequenceKeypoint.new(pair[1], px(pair[2]))
	end
	return NumberSequence.new(keys)
end

-- Alternating bands along the ribbon: a striped trail.
local function stripedSequence(base: Color3, stripe: Color3, bands: number): ColorSequence
	if (bands or 0) < 1 then
		return ColorSequence.new(base)
	end
	local n = math.max(2, math.floor(bands) * 2)
	local keys = {}
	for i = 0, n do
		keys[#keys + 1] = ColorSequenceKeypoint.new(i / n, (i % 2 == 0) and base or stripe)
	end
	return ColorSequence.new(keys)
end

local function attachment(parent: BasePart, name: string, cf: CFrame): Attachment
	local a = Instance.new("Attachment")
	a.Name = name
	a.CFrame = cf
	a.Parent = parent
	return a
end

local function makeSmoke(name: string, parent: Attachment, rate: number): ParticleEmitter
	local e = Instance.new("ParticleEmitter")
	e.Name = name
	e.Texture = SMOKE_TEX
	e.Rate = rate
	e.Enabled = false
	e.Lifetime = NumberRange.new(0.55, 1.05)
	e.Speed = pxRange(2, 6)
	e.SpreadAngle = Vector2.new(35, 35)
	e.EmissionDirection = Enum.NormalId.Top
	e.Rotation = NumberRange.new(0, 360)
	e.RotSpeed = NumberRange.new(-90, 90)
	e.Drag = 2.6
	e.Acceleration = Vector3.new(0, 7, 0)
	e.LightEmission = 0.08
	e.LightInfluence = 0.25
	e.Size = pxSeq({ { 0, 0.5 }, { 0.35, 1.9 }, { 1, 3.4 } })
	e.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.45),
		NumberSequenceKeypoint.new(0.5, 0.7),
		NumberSequenceKeypoint.new(1, 1),
	})
	e.Color = ColorSequence.new(V.SmokeColor)
	e.Parent = parent
	return e
end

-- Flame emitters for EVERY cart on THIS client (v0.7). CartVFXClient runs on
-- every player for every cart, so building the emitters here -- and driving
-- them from the replicated BoostActive/ThrusterSide attributes -- is what
-- makes flames visible to other players. The owner's CartUpgrades.updateFlames
-- still finds these same attachments/emitters and owns heat tint + light.
local function flameAtt(chassis, name, x, y, z)
	local att = chassis:FindFirstChild(name)
	if att then
		return att
	end
	att = Instance.new("Attachment")
	att.Name = name
	att.CFrame = CFrame.new(px(x), px(y), px(z))
	att.Parent = chassis
	return att
end

local function flameEmitter(parent, name, color, direction)
	local existing = parent:FindFirstChild(name)
	if existing then
		return existing
	end
	local e = Instance.new("ParticleEmitter")
	e.Name = name
	e.Texture = SPARK_TEX
	e.Enabled = false
	e.Rate = 0
	e.Lifetime = NumberRange.new(0.18, 0.34)
	e.Speed = pxRange(26, 42)
	e.SpreadAngle = Vector2.new(9, 9)
	e.EmissionDirection = direction
	e.Drag = 1.4
	e.LightEmission = 1
	e.LightInfluence = 0
	e.Acceleration = Vector3.new(0, 3, 0)
	e.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, px(0.9)),
		NumberSequenceKeypoint.new(1, px(0.15)),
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

function CartVFX.build(cart: Model)
	local chassis = cart.PrimaryPart
	if not chassis then
		return
	end

	if cache[cart] then
		return cache[cart] -- already built; don't duplicate emitters
	end
	-- Clear any attachments left by an earlier (pre-cache) build.
	for _, d in ipairs(cart:GetDescendants()) do
		if string.sub(d.Name, 1, 11) == "SmokeAttach" or string.sub(d.Name, 1, 11) == "SparkAttach" or d.Name == "PuffAttach" or d.Name == "LandAttach" or d.Name == "SpeedTrail" then
			d:Destroy()
		end
	end

	SCALE = cart:GetAttribute("Scale") or Cfg.Rig.Scale or 1

	local data = {
		smoke = {},
		sparks = {},
		prevSpeed = 0,
		prevVy = 0,
		ready = false,
		flameBoost = nil,
		flameL = nil,
		flameR = nil,
		boostLight = nil,
		flameHeatBucket = -1,
		wind = nil,
		skids = {},
		skidIndex = 1,
		lastSkidL = nil,
		lastSkidR = nil,
		lastImpactId = 0,
	}

	-- Drift smoke + sparks on both rear casters.
	-- Anchored to the CHASSIS at the rear-wheel positions, not to the wheels:
	-- a wheel attachment spins with the wheel and smears the emission.
	local rearX = Cfg.Rig.BasketWidth * 0.5 - Cfg.Rig.WheelInset
	local rearZ = Cfg.Rig.BasketLength * 0.5 - 0.42
	local wheelY = Cfg.Rig.WheelRadius - Cfg.Rig.RideHeight
	for _, sx in ipairs({ -1, 1 }) do
		local suffix = (sx < 0) and "L" or "R"
		local att = attachment(chassis, "SmokeAttach" .. suffix,
			CFrame.new(sx * px(rearX), px(wheelY - 0.1), px(rearZ)))
		data.smoke[#data.smoke + 1] = makeSmoke("DriftSmoke", att, V.SmokeRate)

		local sparkAtt = attachment(chassis, "SparkAttach" .. suffix,
			CFrame.new(sx * px(rearX), px(wheelY - 0.3), px(rearZ)))
		local spark = Instance.new("ParticleEmitter")
		spark.Name = "DriftSparks"
		spark.Texture = SPARK_TEX
		spark.Rate = 0
		spark.Enabled = false
		spark.Lifetime = NumberRange.new(0.18, 0.42)
		spark.Speed = pxRange(8, 22)
		spark.SpreadAngle = Vector2.new(60, 60)
		spark.EmissionDirection = Enum.NormalId.Top
		spark.Drag = 1.2
		spark.Acceleration = Vector3.new(0, -40, 0)
		spark.LightEmission = 1
		spark.LightInfluence = 0
		spark.Size = pxSeq({ { 0, 0.28 }, { 1, 0.02 } })
		spark.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.1),
			NumberSequenceKeypoint.new(1, 1),
		})
		spark.Color = ColorSequence.new(V.SparkColor)
		spark.Parent = sparkAtt
		data.sparks[#data.sparks + 1] = spark
	end

	-- Throttle puff out the back.
	local puffAtt = attachment(chassis, "PuffAttach", CFrame.new(0, px(0.1), px(1.35)))
	data.puff = makeSmoke("AccelPuff", puffAtt, V.PuffRate)
	data.puff.Lifetime = NumberRange.new(0.35, 0.6)
	data.puff.Speed = pxRange(6, 12)
	data.puff.Size = pxSeq({ { 0, 0.4 }, { 1, 2.0 } })

	-- Landing dust under the cart.
	local landAtt = attachment(chassis, "LandAttach", CFrame.new(0, px(-0.4), 0))
	data.land = makeSmoke("LandDust", landAtt, V.LandDustRate)
	data.land.Lifetime = NumberRange.new(0.4, 0.8)
	data.land.Speed = pxRange(8, 16)
	data.land.SpreadAngle = Vector2.new(180, 180)
	data.land.Size = pxSeq({ { 0, 0.6 }, { 1, 3.0 } })

	-- Trail ribbon between the rear corners.
	local trail = Instance.new("Trail")
	trail.Name = "SpeedTrail"
	trail.Attachment0 = chassis:FindFirstChild("TrailL")
	trail.Attachment1 = chassis:FindFirstChild("TrailR")
	trail.Lifetime = V.TrailLifetime
	trail.MinLength = 0.1
	trail.FaceCamera = true
	trail.WidthScale = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(1, 0),
	})
	trail.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.5),
		NumberSequenceKeypoint.new(0.7, 0.85),
		NumberSequenceKeypoint.new(1, 1),
	})
	data.trailCalm = stripedSequence(V.TrailColor, V.TrailStripeColor, V.TrailStripes or 0)
	data.trailDrift = stripedSequence(V.TrailColor:Lerp(V.SmokeColorDrift, 0.5),
		V.TrailStripeColor, V.TrailStripes or 0)
	trail.Color = data.trailCalm
	trail.Enabled = false
	trail.Parent = chassis
	data.trail = trail

	-- flames + wind streaks (all carts, this client) (v0.7)
	local roofY = Cfg.Rig.BasketFloorY + Cfg.Rig.BasketHeight + 0.5
	if cart:GetAttribute("Afterburner") then
		local batt = flameAtt(chassis, "BoostFlameAttach", 0, roofY, 1.0)
		data.flameBoost = flameEmitter(batt, "BoostFlame", V.FlameColor, Enum.NormalId.Back)
		local light = batt:FindFirstChild("BoostLight")
		if not light then
			light = Instance.new("PointLight")
			light.Name = "BoostLight"
			light.Color = V.FlameColor
			light.Range = 14
			light.Brightness = 0
			light.Parent = batt
		end
		data.boostLight = light
	end
	if cart:GetAttribute("DriftThrusters") then
		local sideY = Cfg.Rig.BasketFloorY + 0.55
		local halfW2 = Cfg.Rig.BasketWidth / 2
		data.flameL = flameEmitter(
			flameAtt(chassis, "ThrusterFlameAttachL", -halfW2 - 0.42, sideY, 0),
			"ThrusterFlameL", V.FlameColorHot, Enum.NormalId.Left)
		data.flameR = flameEmitter(
			flameAtt(chassis, "ThrusterFlameAttachR", halfW2 + 0.42, sideY, 0),
			"ThrusterFlameR", V.FlameColorHot, Enum.NormalId.Right)
	end
	do
		local windAtt = flameAtt(chassis, "WindAttach", 0, roofY - 0.7,
			-(Cfg.Rig.BasketLength * 0.5))
		local wind = Instance.new("ParticleEmitter")
		wind.Name = "SpeedWind"
		wind.Texture = SMOKE_TEX
		wind.Rate = 0
		wind.Enabled = false
		wind.Lifetime = NumberRange.new(0.2, 0.4)
		wind.Speed = pxRange(16, 30)
		wind.SpreadAngle = Vector2.new(25, 25)
		wind.EmissionDirection = Enum.NormalId.Back
		wind.Drag = 0.5
		wind.LightEmission = 0
		wind.LightInfluence = 0
		wind.Size = pxSeq({ { 0, 0.3 }, { 1, 0.9 } })
		wind.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.55),
			NumberSequenceKeypoint.new(1, 1),
		})
		wind.Color = ColorSequence.new(Color3.fromRGB(255, 255, 255))
		wind.Parent = windAtt
		data.wind = wind
	end

	data.ready = true
	cache[cart] = data
	return data
end

function CartVFX.forget(cart: Model)
	cache[cart] = nil
end

-- Called every frame for every cart by CartVFXClient. dt in seconds.
function CartVFX.update(cart: Model, dt: number?)
	local data = cache[cart]
	if not data then
		data = CartVFX.build(cart)
		if not data then
			return
		end
	end

	local chassis = cart.PrimaryPart
	if not chassis then
		return
	end
	dt = math.clamp(dt or 1 / 60, 1 / 240, 0.1)

	local vel = chassis.AssemblyLinearVelocity
	local cf = chassis.CFrame

	local flatVel = Vector3.new(vel.X, 0, vel.Z)
	local look = cf.LookVector
	local flatLook = Vector3.new(look.X, 0, look.Z)
	local speed = flatVel.Magnitude

	local slip = 0
	if speed > 3 and flatLook.Magnitude > 0.01 then
		slip = math.acos(math.clamp(flatVel.Unit:Dot(flatLook.Unit), -1, 1))
	end

	-- ── Drift smoke ─────────────────────────────────────────────────────────
	local slipFactor = math.clamp(
		(slip - V.SmokeSlipEnter) / math.max(V.SmokeSlipFull - V.SmokeSlipEnter, 0.01), 0, 1)
	local speedFactor = math.clamp(speed / V.SmokeSpeedMin, 0, 1)
	local driftStrength = slipFactor * speedFactor

	-- distant carts emit less (they are updating on every client already)
	local cam = workspace.CurrentCamera
	local distMul = 1
	if cam then
		local dNow = (chassis.Position - cam.CFrame.Position).Magnitude
		if dNow > 280 then
			distMul = 0.45
		end
	end

	local smokeOn = V.SmokeEnabled and driftStrength > 0.03
	local smokeBucket = math.floor(slipFactor * 20 + 0.5)
	if data.smokeBucket ~= smokeBucket then
		data.smokeBucket = smokeBucket
		local smokeColor = ColorSequence.new(V.SmokeColor:Lerp(V.SmokeColorDrift, slipFactor * 0.8))
		for _, emitter in ipairs(data.smoke) do
			emitter.Color = smokeColor
		end
	end
	for _, emitter in ipairs(data.smoke) do
		emitter.Enabled = smokeOn
		emitter.Rate = V.SmokeRate * driftStrength * distMul
	end

	-- ── Sparks ──────────────────────────────────────────────────────────────
	local sparkStrength = 0
	if V.SparkEnabled and slip > V.SparkSlip and speed > V.SparkSpeedMin then
		sparkStrength = math.clamp((slip - V.SparkSlip) / 0.5, 0, 1)
	end
	for _, emitter in ipairs(data.sparks) do
		emitter.Enabled = sparkStrength > 0.05
		emitter.Rate = V.SparkRate * sparkStrength * distMul
	end

	-- ── Acceleration puff ───────────────────────────────────────────────────
	local accel = (speed - data.prevSpeed) / dt
	data.prevSpeed = speed
	local puffStrength = math.clamp((accel - 12) / 55, 0, 1)
	data.puff.Enabled = puffStrength > 0.05
	data.puff.Rate = V.PuffRate * puffStrength

	-- ── Landing dust ────────────────────────────────────────────────────────
	local vy = vel.Y
	if data.prevVy < -26 and vy > -6 and speedFactor > 0.2 then
		local impact = math.clamp(math.abs(data.prevVy) / 90, 0.15, 1)
		data.land:Emit(math.floor(6 + 22 * impact))
	end
	data.prevVy = vy

	-- ── Flames from replicated attributes (all carts, this client) ─────────
	local boostOn = cart:GetAttribute("BoostActive") == true
	if data.flameBoost then
		data.flameBoost.Enabled = boostOn
		data.flameBoost.Rate = boostOn and 220 * distMul or 0
		local bucket = cart:GetAttribute("HeatBucket") or 0
		if bucket ~= data.flameHeatBucket and data.flameBoost.Parent then
			data.flameHeatBucket = bucket
			local t = math.clamp(bucket / 20, 0, 1)
			data.flameBoost.Color = ColorSequence.new({
				ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 250, 235)),
				ColorSequenceKeypoint.new(0.45, V.FlameColor:Lerp(V.FlameColorHot, t)),
				ColorSequenceKeypoint.new(1, Color3.fromRGB(120, 60, 30)),
			})
		end
	end
	if data.boostLight then
		local flicker = 0.85 + 0.15 * math.sin(os.clock() * 43)
		local targetB = boostOn and (7 * flicker) or 0
		data.boostLight.Brightness = data.boostLight.Brightness
			+ (targetB - data.boostLight.Brightness) * math.clamp(dt * 10, 0, 1)
	end
	local tSide = cart:GetAttribute("ThrusterSide") or 0
	if data.flameL then
		local on = tSide > 0
		data.flameL.Enabled = on
		data.flameL.Rate = on and 130 * distMul or 0
	end
	if data.flameR then
		local on = tSide < 0
		data.flameR.Enabled = on
		data.flameR.Rate = on and 130 * distMul or 0
	end

	-- ── wind streaks at very high speed ────────────────────────────────────
	if data.wind then
		local windT = math.clamp((speed - 65) / 45, 0, 1)
		data.wind.Enabled = windT > 0.05
		data.wind.Rate = 90 * windT * distMul
	end

	-- ── impact spark burst (owner sets ImpactId/ImpactStrength attributes) ─
	local impactId = cart:GetAttribute("ImpactId") or 0
	if impactId ~= data.lastImpactId then
		data.lastImpactId = impactId
		local strength = math.clamp(cart:GetAttribute("ImpactStrength") or 0.5, 0.1, 1)
		for _, emitter in ipairs(data.sparks) do
			emitter:Emit(math.floor(10 + 18 * strength))
		end
		if data.land then
			data.land:Emit(math.floor(6 + 14 * strength))
		end
	end

	-- ── skid marks (owner's own cart only -- client-local pooled parts) ────
	do
		local isOwner = cart:GetAttribute("OwnerUserId") == Players.LocalPlayer.UserId
		local skidStrength = math.clamp((slip - V.SkidSlipEnter) / 0.3, 0, 1)
			* math.clamp(speed / 40, 0, 1)
		if isOwner and V.SkidEnabled and skidStrength > 0.15 and speed > 14 then
			local rearX2 = Cfg.Rig.BasketWidth * 0.5 - Cfg.Rig.WheelInset
			local rearZ2 = Cfg.Rig.BasketLength * 0.5 - 0.42 + (Cfg.Wheels.CasterTrail or 0.22)
			local wheelY2 = Cfg.Rig.WheelRadius - Cfg.Rig.RideHeight
			local params = RaycastParams.new()
			params.FilterType = Enum.RaycastFilterType.Exclude
			params.FilterDescendantsInstances = { cart }
			params.IgnoreWater = true
			for si, sx in ipairs({ -1, 1 }) do
				local origin = cf * Vector3.new(sx * px(rearX2), px(wheelY2), px(rearZ2))
				local hit = workspace:Raycast(origin, -cf.UpVector * 4, params)
				if hit and hit.Normal:Dot(cf.UpVector) > 0.3 then
					local lastKey = si == 1 and "lastSkidL" or "lastSkidR"
					local lastPos = data[lastKey]
					local flatDist = lastPos and (Vector3.new(hit.Position.X, 0, hit.Position.Z)
						- Vector3.new(lastPos.X, 0, lastPos.Z)).Magnitude or 999
					if flatDist > px(1.4) or not lastPos then
						local seg = data.skids[data.skidIndex]
						if not seg then
							local partInst = Instance.new("Part")
							partInst.Name = "SkidMark"
							partInst.Anchored = true
							partInst.CanCollide = false
							partInst.CanQuery = false
							partInst.CanTouch = false
							partInst.Material = Enum.Material.SmoothPlastic
							partInst.Color = Color3.fromRGB(38, 40, 44)
							partInst.Parent = workspace
							seg = { part = partInst, age = 99 }
							data.skids[data.skidIndex] = seg
						end
						data.skidIndex = data.skidIndex + 1
						if data.skidIndex > 90 then
							data.skidIndex = 1
						end
						local flatVel = Vector3.new(vel.X, 0, vel.Z)
						local dirv = flatVel.Magnitude > 0.1 and flatVel.Unit or cf.LookVector
						local segLen = math.clamp(flatDist * 1.3, px(0.7), px(3.2))
						seg.part.Size = Vector3.new(px(0.52), 0.05, segLen)
						local placePos = hit.Position + hit.Normal * 0.04
						seg.part.CFrame = CFrame.lookAt(placePos, placePos + dirv, hit.Normal)
						seg.age = 0
						data[lastKey] = hit.Position
					end
				end
			end
		end
		for _, seg in ipairs(data.skids) do
			if seg.age < V.SkidLifetime then
				seg.age = seg.age + dt
				local t = math.clamp(seg.age / V.SkidLifetime, 0, 1)
				seg.part.Transparency = 0.35 + 0.65 * t
			end
		end
	end

	-- ── Trail ribbon ────────────────────────────────────────────────────────
	local trailOn = V.TrailEnabled and speed > V.TrailSpeedMin
	data.trail.Enabled = trailOn
	if trailOn then
		local t = math.clamp((speed - V.TrailSpeedMin) / 40, 0, 1)
		data.trail.Lifetime = V.TrailLifetime * (0.6 + t * 0.8)
		data.trail.Color = (slipFactor > 0.35) and data.trailDrift or data.trailCalm
	end
end

return CartVFX
