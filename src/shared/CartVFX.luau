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
		emitter.Rate = V.SmokeRate * driftStrength
	end

	-- ── Sparks ──────────────────────────────────────────────────────────────
	local sparkStrength = 0
	if V.SparkEnabled and slip > V.SparkSlip and speed > V.SparkSpeedMin then
		sparkStrength = math.clamp((slip - V.SparkSlip) / 0.5, 0, 1)
	end
	for _, emitter in ipairs(data.sparks) do
		emitter.Enabled = sparkStrength > 0.05
		emitter.Rate = V.SparkRate * sparkStrength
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
