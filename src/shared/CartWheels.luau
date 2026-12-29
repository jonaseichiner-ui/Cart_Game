--!nonstrict
--[[
	CartWheels  (v0.7)
	Drives the caster Motor6D chains LOCALLY on every client, from the
	replicated velocity: each caster swivels to its OWN local travel direction
	(per-wheel velocity incl. yaw term, so front/rear casters honestly differ
	in a slide) and spins at its own rolling speed. Also drives two purely
	visual springs that hang off Motor6Ds and never touch physics:

	  BasketFlex  the whole visual basket lags/squashes against the chassis
	              under acceleration, braking and landings (the collider is
	              the chassis alone, so this is free)
	  CargoFlex   the grocery load jiggling in the basket

	Motor6D.Transform is a local animation offset, so none of this fights the
	server or the network owner.
]]

local CartWheels = {}

local Cfg = require(script.Parent.CartConfig)
local W = Cfg.Wheels

local cache: { [Model]: any } = {}

function CartWheels.build(cart: Model)
	local casters = {}
	local chassis = cart.PrimaryPart
	for _, d in ipairs(cart:GetDescendants()) do
		if d:IsA("Motor6D") and string.sub(d.Name, 1, 12) == "CasterSteer_" then
			local suffix = string.sub(d.Name, 13)
			local spin = cart:FindFirstChild("WheelSpin_" .. suffix, true)
			local wheel = cart:FindFirstChild("Wheel" .. suffix, true)
			local pivotLocal = Vector3.zero
			if chassis and wheel and wheel:IsA("BasePart") then
				pivotLocal = chassis.CFrame:PointToObjectSpace(wheel.Position)
			end
			casters[#casters + 1] = {
				suffix = suffix,
				steer = d,
				spin = spin,
				pivotLocal = pivotLocal,
				angle = 0,
				spinAngle = 0,
			}
		end
	end

	local basketMotor = cart:FindFirstChild("BasketFlex", true)
	local cargoMotors = {}
	for _, d in ipairs(cart:GetDescendants()) do
		if d:IsA("Motor6D") and d.Name == "CargoFlex" then
			cargoMotors[#cargoMotors + 1] = d
		end
	end

	local data = {
		casters = casters,
		basketMotor = basketMotor,
		cargoMotors = cargoMotors,
		prevLocalVel = Vector3.zero,
		flexPitch = 0,
		flexRoll = 0,
		flexY = 0,
		flexYVel = 0,
		hasPrevVel = false,
	}
	cache[cart] = data
	return data
end

function CartWheels.forget(cart: Model)
	cache[cart] = nil
end

local function clamp(x, lo, hi)
	return math.clamp(x, lo, hi)
end

-- dt in seconds. Safe to call on carts that have no animated joints.
function CartWheels.update(cart: Model, dt: number?)
	if not W.Enabled then
		return
	end
	local data = cache[cart]
	if not data then
		data = CartWheels.build(cart)
	end
	if #data.casters == 0 and not data.basketMotor then
		return
	end

	local chassis = cart.PrimaryPart
	if not chassis then
		return
	end
	dt = clamp(dt or 1 / 60, 1 / 240, 0.1)

	local vel = chassis.AssemblyLinearVelocity
	local angVel = chassis.AssemblyAngularVelocity
	local cf = chassis.CFrame
	local rotInv = cf.Rotation:Inverse()
	local radius = cart:GetAttribute("WheelRadius") or Cfg.Rig.WheelRadius
	local now = os.clock()

	local localVel = rotInv * vel
	local speed = vel.Magnitude

	-- ── per-caster swivel + spin ─────────────────────────────────────────────
	for i, caster in ipairs(data.casters) do
		-- velocity of the wheel's contact patch: body velocity + yaw term
		local worldPoint = cf * caster.pivotLocal
		local pointVel = vel + angVel:Cross(worldPoint - cf.Position)
		local lv = rotInv * pointVel

		local targetAngle = -math.atan2(lv.X, math.abs(-lv.Z) + 6)
		targetAngle = clamp(targetAngle, -W.CasterSteerMax, W.CasterSteerMax)
		local k = clamp(dt * W.CasterResponsiveness, 0, 1)
		caster.angle = caster.angle + (targetAngle - caster.angle) * k

		-- high-speed shimmy: real casters flutter on their trail pivot
		local shimmy = 0
		if speed > 45 then
			shimmy = math.sin(now * 37 + i * 1.7) * 0.035 * clamp((speed - 45) / 50, 0, 1)
		end

		-- spin from the rolling speed along THIS caster's heading
		local heading = CFrame.Angles(0, caster.angle, 0) * Vector3.new(0, 0, -1)
		local rolling = lv:Dot(heading)
		caster.spinAngle = (caster.spinAngle - (rolling / radius) * W.SpinScale * dt) % (2 * math.pi)

		caster.steer.Transform = CFrame.Angles(0, caster.angle + shimmy, 0)
		if caster.spin then
			-- CartRig rotates each cylinder's local Y onto the X axle. Spin
			-- around that local Y axis, not around a tipping local X axis.
			caster.spin.Transform = CFrame.Angles(0, caster.spinAngle, 0)
		end
	end

	-- ── basket flex spring (visual only) ─────────────────────────────────────
	if data.basketMotor then
		local accel = Vector3.zero
		if data.hasPrevVel then
			accel = (localVel - data.prevLocalVel) / dt
		end
		data.prevLocalVel = localVel
		data.hasPrevVel = true

		-- lag under longitudinal accel (forward is -Z local, so driving
		-- forward makes accel.Z negative) and lateral accel
		local fwdAccel = -accel.Z
		local latAccel = accel.X
		local pitchTarget = clamp(fwdAccel * 0.00045, -0.045, 0.045)
		local rollTarget = clamp(-latAccel * 0.0006, -0.055, 0.055)
		local ks = clamp(dt * 8, 0, 1)
		data.flexPitch = data.flexPitch + (pitchTarget - data.flexPitch) * ks
		data.flexRoll = data.flexRoll + (rollTarget - data.flexRoll) * ks

		-- vertical landing spring: a hard upward deceleration kicks it, then
		-- it oscillates damped -- the shopping-cart "boing" on touchdown
		if accel.Y > 35 then
			data.flexYVel = data.flexYVel + clamp(accel.Y * 0.006, 0, 1.6)
		end
		local springK, springC = 90, 10
		data.flexYVel = data.flexYVel + (-springK * data.flexY - springC * data.flexYVel) * dt
		data.flexY = clamp(data.flexY + data.flexYVel * dt, -0.09, 0.09)

		-- speed rattle: tiny high-frequency buzz, grows with speed
		local rattleAmt = clamp(speed / 96, 0, 1) * (W.Enabled and 1 or 0)
		local rattleP = math.sin(now * 53) * 0.006 * rattleAmt
		local rattleR = math.cos(now * 47) * 0.006 * rattleAmt

		-- CartDrive's lean/wobble is presentation only. Feed it into the visual
		-- basket motor rather than fighting the chassis' physical yaw with an
		-- all-axes orientation constraint.
		local ownerState = _G.CartDriveState
		local visualPitch = ownerState and ownerState.cart == cart and (ownerState.pitch or 0) or 0
		local visualRoll = ownerState and ownerState.cart == cart and (ownerState.roll or 0) or 0
		local visualWobble = ownerState and ownerState.cart == cart and (ownerState.wobble or 0) or 0
		local wobblePitch = visualWobble * math.sin(now * 21) * 0.6
		data.basketMotor.Transform = CFrame.new(0, -data.flexY * 0.5, 0)
			* CFrame.Angles(data.flexPitch + rattleP + visualPitch * 0.35 + wobblePitch,
				0, data.flexRoll + rattleR + visualRoll * 0.35 + wobblePitch)
		* CFrame.Angles(data.flexY * 0.35, 0, 0)

		-- cargo jiggle: looser, phase-offset bounce on the same excitation
		for ci, motor in ipairs(data.cargoMotors) do
			local ph = ci * 2.1
			local jig = clamp(speed / 60, 0, 1.4)
			motor.Transform = CFrame.new(0, -data.flexY * 0.9, 0)
				* CFrame.Angles(
					math.sin(now * 11 + ph) * 0.035 * jig + data.flexPitch * 1.6,
					0,
					math.cos(now * 9.3 + ph) * 0.04 * jig + data.flexRoll * 1.8)
		end
	end
end

return CartWheels
