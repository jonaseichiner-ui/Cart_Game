--!nonstrict
--[[
	CartVFX
	Local, replicated-physics-driven cart presentation. Smoke, sparks, dust,
	speed lines, and the trail are driven by speed, slip, acceleration, braking,
	ground contact, and the owner's hand-contact state. There are no engine
	emitters, lights, or propulsion attributes in this module.

	Every client builds the same lightweight emitters for each cart. The owner
	also has a DriveState mailbox, which supplies the more precise push/brake and
	hand-contact signals; other clients still get speed/slip-driven effects.
]]

local Players = game:GetService("Players")

local CartVFX = {}
local Cfg = require(script.Parent.CartConfig)
local V = Cfg.VFX

local SMOKE_TEX = "rbxasset://textures/particles/smoke_main.dds"
local SPARK_TEX = "rbxasset://textures/particles/sparkles_main.dds"
local cache: { [Model]: any } = {}

local function clamp(value, low, high)
	return math.max(low, math.min(high, value))
end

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
	local existing = parent:FindFirstChild(name)
	if existing and existing:IsA("Attachment") then
		return existing :: Attachment
	end
	local a = Instance.new("Attachment")
	a.Name = name
	a.CFrame = cf
	a.Parent = parent
	return a
end

local function makeSmoke(name: string, parent: Attachment, rate: number, scale: number): ParticleEmitter
	local e = Instance.new("ParticleEmitter")
	e.Name = name
	e.Texture = SMOKE_TEX
	e.Rate = rate
	e.Enabled = false
	e.Lifetime = NumberRange.new(0.55, 1.05)
	e.Speed = NumberRange.new(2 * scale, 6 * scale)
	e.SpreadAngle = Vector2.new(35, 35)
	e.EmissionDirection = Enum.NormalId.Top
	e.Rotation = NumberRange.new(0, 360)
	e.RotSpeed = NumberRange.new(-90, 90)
	e.Drag = 2.6
	e.Acceleration = Vector3.new(0, 7 * scale, 0)
	e.LightEmission = 0.08
	e.LightInfluence = 0.25
	e.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.5 * scale),
		NumberSequenceKeypoint.new(0.35, 1.9 * scale),
		NumberSequenceKeypoint.new(1, 3.4 * scale),
	})
	e.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.45),
		NumberSequenceKeypoint.new(0.5, 0.7),
		NumberSequenceKeypoint.new(1, 1),
	})
	e.Color = ColorSequence.new(V.SmokeColor)
	e.Parent = parent
	return e
end

local function makeSpark(name: string, parent: Attachment, scale: number): ParticleEmitter
	local e = Instance.new("ParticleEmitter")
	e.Name = name
	e.Texture = SPARK_TEX
	e.Rate = 0
	e.Enabled = false
	e.Lifetime = NumberRange.new(0.18, 0.42)
	e.Speed = NumberRange.new(8 * scale, 22 * scale)
	e.SpreadAngle = Vector2.new(60, 60)
	e.EmissionDirection = Enum.NormalId.Top
	e.Drag = 1.2
	e.Acceleration = Vector3.new(0, -40 * scale, 0)
	e.LightEmission = 1
	e.LightInfluence = 0
	e.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.28 * scale),
		NumberSequenceKeypoint.new(1, 0.02 * scale),
	})
	e.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.1),
		NumberSequenceKeypoint.new(1, 1),
	})
	e.Color = ColorSequence.new(V.SparkColor)
	e.Parent = parent
	return e
end

local function destroyQuietly(inst: Instance?)
	if inst and inst.Parent then
		pcall(function()
			inst:Destroy()
		end)
	end
end

function CartVFX.build(cart: Model)
	local chassis = cart.PrimaryPart
	if not chassis then
		return nil
	end
	if cache[cart] then
		return cache[cart]
	end

	local scale = cart:GetAttribute("Scale") or Cfg.Rig.Scale or 1
	local data = {
		scale = scale,
		smoke = {},
		sparks = {},
		skids = {},
		owned = {},
		prevSpeed = 0,
		prevVy = 0,
		lastSkidL = nil,
		lastSkidR = nil,
		lastImpactId = 0,
		skidIndex = 1,
	}

	local function track(inst: Instance): Instance
		data.owned[#data.owned + 1] = inst
		return inst
	end
	local function makeAttachment(name: string, cf: CFrame): Attachment
		return track(attachment(chassis, name, cf)) :: Attachment
	end

	local rearX = (Cfg.Rig.BasketWidth * 0.5 - Cfg.Rig.WheelInset) * scale
	local rearZ = (Cfg.Rig.BasketLength * 0.5 - 0.42) * scale
	local wheelY = (Cfg.Rig.WheelRadius - Cfg.Rig.RideHeight) * scale
	for _, sx in ipairs({ -1, 1 }) do
		local suffix = (sx < 0) and "L" or "R"
		local smokeAtt = makeAttachment("SmokeAttach" .. suffix,
			CFrame.new(sx * rearX, wheelY - 0.1 * scale, rearZ))
		data.smoke[#data.smoke + 1] = track(makeSmoke("DriftSmoke", smokeAtt, V.SmokeRate, scale))
		local sparkAtt = makeAttachment("SparkAttach" .. suffix,
			CFrame.new(sx * rearX, wheelY - 0.3 * scale, rearZ))
		data.sparks[#data.sparks + 1] = track(makeSpark("DriftSparks", sparkAtt, scale))
	end

	local puffAtt = makeAttachment("PuffAttach", CFrame.new(0, 0.1 * scale, 1.35 * scale))
	data.puff = track(makeSmoke("AccelPuff", puffAtt, V.PuffRate, scale))
	data.puff.Lifetime = NumberRange.new(0.35, 0.6)
	data.puff.Speed = NumberRange.new(6 * scale, 12 * scale)
	data.puff.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.4 * scale),
		NumberSequenceKeypoint.new(1, 2.0 * scale),
	})

	-- Low rolling dust and braking dust are contact feedback, not exhaust.
	local rollAtt = makeAttachment("RollDustAttach",
		CFrame.new(0, wheelY - 0.25 * scale, rearZ + 0.35 * scale))
	data.rollDust = track(makeSmoke("RollDust", rollAtt, 0, scale))
	data.rollDust.Lifetime = NumberRange.new(0.3, 0.65)
	data.rollDust.Speed = NumberRange.new(2 * scale, 7 * scale)
	data.rollDust.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.25 * scale),
		NumberSequenceKeypoint.new(1, 1.5 * scale),
	})
	local brakeAtt = makeAttachment("BrakeDustAttach",
		CFrame.new(0, wheelY - 0.2 * scale, -rearZ * 0.65))
	data.brakeDust = track(makeSmoke("BrakeDust", brakeAtt, 0, scale))
	data.brakeDust.Lifetime = NumberRange.new(0.25, 0.55)
	data.brakeDust.Speed = NumberRange.new(3 * scale, 9 * scale)
	data.brakeDust.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.3 * scale),
		NumberSequenceKeypoint.new(1, 1.8 * scale),
	})

	local landAtt = makeAttachment("LandAttach", CFrame.new(0, -0.4 * scale, 0))
	data.land = track(makeSmoke("LandDust", landAtt, V.LandDustRate, scale))
	data.land.Lifetime = NumberRange.new(0.4, 0.8)
	data.land.Speed = NumberRange.new(8 * scale, 16 * scale)
	data.land.SpreadAngle = Vector2.new(180, 180)
	data.land.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.6 * scale),
		NumberSequenceKeypoint.new(1, 3.0 * scale),
	})

	-- Speed lines are a clean, sparse wind streak layer at high speed.
	local windAtt = makeAttachment("WindAttach",
		CFrame.new(0, (Cfg.Rig.BasketFloorY + Cfg.Rig.BasketHeight - 0.7) * scale,
			-(Cfg.Rig.BasketLength * 0.5) * scale))
	local wind = Instance.new("ParticleEmitter")
	wind.Name = "SpeedWind"
	wind.Texture = SMOKE_TEX
	wind.Rate = 0
	wind.Enabled = false
	wind.Lifetime = NumberRange.new(0.2, 0.4)
	wind.Speed = NumberRange.new(16 * scale, 30 * scale)
	wind.SpreadAngle = Vector2.new(25, 25)
	wind.EmissionDirection = Enum.NormalId.Back
	wind.Drag = 0.5
	wind.LightEmission = 0
	wind.LightInfluence = 0
	wind.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.3 * scale),
		NumberSequenceKeypoint.new(1, 0.9 * scale),
	})
	wind.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.55),
		NumberSequenceKeypoint.new(1, 1),
	})
	wind.Color = ColorSequence.new(Color3.fromRGB(255, 255, 255))
	wind.Parent = windAtt
	data.wind = track(wind)

	local trailL = chassis:FindFirstChild("TrailL")
	local trailR = chassis:FindFirstChild("TrailR")
	if trailL and trailR then
		local trail = Instance.new("Trail")
		trail.Name = "SpeedTrail"
		trail.Attachment0 = trailL
		trail.Attachment1 = trailR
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
		data.trail = track(trail)
	end

	cache[cart] = data
	return data
end

function CartVFX.forget(cart: Model)
	local data = cache[cart]
	cache[cart] = nil
	if not data then
		return
	end
	for _, seg in pairs(data.skids) do
		if seg and seg.part then
			destroyQuietly(seg.part)
		end
	end
	for _, inst in ipairs(data.owned) do
		destroyQuietly(inst)
	end
end

-- Server-replicated impact event entry point for non-owner clients.
function CartVFX.impact(cart: Model, strength: number, impactId: number?)
	local data = cache[cart] or CartVFX.build(cart)
	if not data then
		return
	end
	if impactId then
		data.lastImpactId = impactId
	end
	strength = clamp(strength, 0.1, 1)
	for _, emitter in ipairs(data.sparks) do
		emitter:Emit(math.floor(10 + 18 * strength))
	end
	data.land:Emit(math.floor(6 + 14 * strength))
end

-- Called every frame for every cart by CartVFXClient. dt in seconds.
function CartVFX.update(cart: Model, dt: number?)
	local data = cache[cart] or CartVFX.build(cart)
	if not data then
		return
	end
	local chassis = cart.PrimaryPart
	if not chassis then
		return
	end
	dt = clamp(dt or 1 / 60, 1 / 240, 0.1)
	local scale = data.scale
	local vel = chassis.AssemblyLinearVelocity
	local cf = chassis.CFrame
	local flatVel = Vector3.new(vel.X, 0, vel.Z)
	local speed = flatVel.Magnitude
	local localVel = cf.Rotation:Inverse() * vel
	local fwdSpeed = -localVel.Z
	local latSpeed = localVel.X
	local slip = speed > 3 and math.atan2(latSpeed, math.max(math.abs(fwdSpeed), 0.001)) or 0
	local absSlip = math.abs(slip)
	local slipFactor = clamp((absSlip - V.SmokeSlipEnter)
		/ math.max(V.SmokeSlipFull - V.SmokeSlipEnter, 0.01), 0, 1)
	local speedFactor = clamp(speed / V.SmokeSpeedMin, 0, 1)
	local driftStrength = slipFactor * speedFactor

	local state = _G.CartDriveState
	local isOwner = state ~= nil and state.cart == cart
	local grounded = math.abs(vel.Y) < 45
	local contact = true
	if isOwner then
		grounded = state.grounded ~= false
		contact = state.gripEngaged ~= false
	end
	local cam = workspace.CurrentCamera
	local distMul = 1
	if cam and (chassis.Position - cam.CFrame.Position).Magnitude > 280 then
		distMul = 0.45
	end

	local smokeOn = V.SmokeEnabled and grounded and driftStrength > 0.03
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

	local sparkStrength = 0
	if V.SparkEnabled and grounded and absSlip > V.SparkSlip and speed > V.SparkSpeedMin then
		sparkStrength = clamp((absSlip - V.SparkSlip) / 0.5, 0, 1)
	end
	for _, emitter in ipairs(data.sparks) do
		emitter.Enabled = sparkStrength > 0.05
		emitter.Rate = V.SparkRate * sparkStrength * distMul
	end

	local accel = (speed - data.prevSpeed) / dt
	data.prevSpeed = speed
	local pushEffort = clamp(accel / 60, 0, 1)
	if isOwner then
		pushEffort = state.pushEffort or 0
	end
	local puffStrength = clamp((accel - 8) / 45, 0, 1) * clamp(pushEffort * 1.5, 0, 1)
	data.puff.Enabled = grounded and contact and puffStrength > 0.05
	data.puff.Rate = V.PuffRate * puffStrength * distMul

	-- Rolling dust is strongest at low speed; braking dust is explicitly tied
	-- to the avatar's brake effort (or measured deceleration for other carts).
	local rollStrength = grounded and clamp((speed - 1) / 8, 0, 1)
		* (1 - clamp(speed / math.max(V.RollDustSpeedMax, 1), 0, 1))
	data.rollDust.Enabled = contact and rollStrength > 0.04
	data.rollDust.Rate = V.RollDustRate * rollStrength * distMul
	local brakeEffort = clamp(-accel / 100, 0, 1)
	if isOwner then
		brakeEffort = state.brake or 0
	end
	local brakeStrength = grounded and clamp(brakeEffort, 0, 1) * clamp(speed / 18, 0, 1)
	data.brakeDust.Enabled = contact and brakeStrength > 0.04
	data.brakeDust.Rate = V.BrakeDustRate * brakeStrength * distMul

	local vy = vel.Y
	if data.prevVy < -26 and vy > -6 and speedFactor > 0.2 then
		local impact = clamp(math.abs(data.prevVy) / 90, 0.15, 1)
		data.land:Emit(math.floor(6 + 22 * impact))
	end
	data.prevVy = vy

	local windT = clamp((speed - V.SpeedLineSpeedMin)
		/ math.max(V.SpeedLineSpeedFull - V.SpeedLineSpeedMin, 0.01), 0, 1)
	if data.wind then
		data.wind.Enabled = windT > 0.02
		data.wind.Rate = V.SpeedLineRate * windT * distMul
	end

	if isOwner then
		-- The owner has immediate local impact state. Other clients receive the
		-- same event through CartMeta, avoiding a client-attribute replication
		-- dependency and preventing duplicate bursts.
		local impactId = cart:GetAttribute("ImpactId") or 0
		if impactId ~= data.lastImpactId then
			data.lastImpactId = impactId
			local strength = clamp(cart:GetAttribute("ImpactStrength") or 0.5, 0.1, 1)
			for _, emitter in ipairs(data.sparks) do
				emitter:Emit(math.floor(10 + 18 * strength))
			end
			data.land:Emit(math.floor(6 + 14 * strength))
		end
	end

	-- Owner-local skid marks, with real expiry and cleanup on cart removal.
	do
		local skidStrength = clamp((absSlip - V.SkidSlipEnter) / 0.3, 0, 1)
			* clamp(speed / 40, 0, 1)
		if isOwner and V.SkidEnabled and grounded and contact and skidStrength > 0.15 and speed > 14 then
			local rearX2 = (Cfg.Rig.BasketWidth * 0.5 - Cfg.Rig.WheelInset) * scale
			local rearZ2 = (Cfg.Rig.BasketLength * 0.5 - 0.42 + (Cfg.Wheels.CasterTrail or 0.22)) * scale
			local wheelY2 = (Cfg.Rig.WheelRadius - Cfg.Rig.RideHeight) * scale
			local params = RaycastParams.new()
			params.FilterType = Enum.RaycastFilterType.Exclude
			params.FilterDescendantsInstances = { cart }
			params.IgnoreWater = true
			for si, sx in ipairs({ -1, 1 }) do
				local origin = cf * Vector3.new(sx * rearX2, wheelY2, rearZ2)
				local hit = workspace:Raycast(origin, -cf.UpVector * 4, params)
				if hit and hit.Normal:Dot(cf.UpVector) > 0.3 then
					local lastKey = si == 1 and "lastSkidL" or "lastSkidR"
					local lastPos = data[lastKey]
					local flatDist = lastPos and (Vector3.new(hit.Position.X, 0, hit.Position.Z)
						- Vector3.new(lastPos.X, 0, lastPos.Z)).Magnitude or 999
					if flatDist > 1.4 * scale or not lastPos then
						local index = data.skidIndex
						local seg = data.skids[index]
						if not seg then
							local partInst = Instance.new("Part")
							partInst.Name = "SkidMark"
							partInst.Anchored = true
							partInst.CanCollide = false
							partInst.CanQuery = false
							partInst.CanTouch = false
							partInst.Material = Enum.Material.SmoothPlastic
							partInst.Color = Color3.fromRGB(38, 40, 44)
							partInst.Transparency = 0
							partInst.Parent = workspace
							seg = { part = partInst, age = 99 }
							data.skids[index] = seg
						end
						data.skidIndex = index % 90 + 1
						local dirv = flatVel.Magnitude > 0.1 and flatVel.Unit or cf.LookVector
						local segLen = clamp(flatDist * 1.3, 0.7 * scale, 3.2 * scale)
						seg.part.Size = Vector3.new(0.52 * scale, 0.05, segLen)
						local placePos = hit.Position + hit.Normal * 0.04
						seg.part.CFrame = CFrame.lookAt(placePos, placePos + dirv, hit.Normal)
						seg.age = 0
						data[lastKey] = hit.Position
					end
				end
			end
		end
		for i, seg in pairs(data.skids) do
			if seg then
				seg.age += dt
				if seg.age >= V.SkidLifetime then
					destroyQuietly(seg.part)
					data.skids[i] = nil
				else
					local t = clamp(seg.age / V.SkidLifetime, 0, 1)
					seg.part.Transparency = 0.35 + 0.65 * t
				end
			end
		end
	end

	if data.trail then
		local trailOn = V.TrailEnabled and speed > V.TrailSpeedMin
		data.trail.Enabled = trailOn
		if trailOn then
			local t = clamp((speed - V.TrailSpeedMin) / 40, 0, 1)
			data.trail.Lifetime = V.TrailLifetime * (0.6 + t * 0.8)
			data.trail.Color = (slipFactor > 0.35) and data.trailDrift or data.trailCalm
		end
	end
end

return CartVFX
