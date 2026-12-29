--!nonstrict
--[[
	CartWheels  (v0.3)
	Drives the caster Motor6D chains: the wheels spin with speed, and each caster
	yoke swivels to point where the cart is actually travelling — so during a
	drift the casters visibly counter-steer into the slide. That one detail does
	more for the "it's a real trolley" read than any texture.

	Runs LOCALLY on every client, for every cart, off the replicated velocity.
	Motor6D.Transform is a local animation offset, so this never touches physics
	and never fights the server.
]]

local CartWheels = {}

local Cfg = require(script.Parent.CartConfig)
local W = Cfg.Wheels

local cache: { [Model]: any } = {}

function CartWheels.build(cart: Model)
	local casters = {}
	for _, d in ipairs(cart:GetDescendants()) do
		if d:IsA("Motor6D") and string.sub(d.Name, 1, 12) == "CasterSteer_" then
			local suffix = string.sub(d.Name, 13)
			local spin = cart:FindFirstChild("WheelSpin_" .. suffix, true)
			casters[#casters + 1] = { steer = d, spin = spin }
		end
	end
	local data = { casters = casters, spinAngle = 0, casterAngle = 0 }
	cache[cart] = data
	return data
end

function CartWheels.forget(cart: Model)
	cache[cart] = nil
end

-- dt in seconds. Safe to call on carts that have no casters.
function CartWheels.update(cart: Model, dt: number?)
	if not W.Enabled then
		return
	end
	local data = cache[cart]
	if not data then
		data = CartWheels.build(cart)
	end
	if #data.casters == 0 then
		return
	end

	local chassis = cart.PrimaryPart
	if not chassis then
		return
	end
	dt = math.clamp(dt or 1 / 60, 1 / 240, 0.1)

	local vel = chassis.AssemblyLinearVelocity
	local cf = chassis.CFrame
	local look = cf.LookVector
	local right = cf.RightVector

	local fwdSpeed = vel:Dot(look)
	local latSpeed = vel:Dot(right)

	-- Casters trail the direction of travel: at zero slip they point straight
	-- ahead, and in a slide they swivel toward the slide.
	local targetAngle = -math.atan2(latSpeed, math.abs(fwdSpeed) + 6)
	targetAngle = math.clamp(targetAngle, -W.CasterSteerMax, W.CasterSteerMax)
	local k = math.clamp(dt * W.CasterResponsiveness, 0, 1)
	data.casterAngle = data.casterAngle + (targetAngle - data.casterAngle) * k

	-- spin: rolling forward means the top of the wheel moves forward (-Z)
	local radius = cart:GetAttribute("WheelRadius") or Cfg.Rig.WheelRadius
	local spinDelta = -(fwdSpeed / radius) * W.SpinScale * dt
	data.spinAngle = (data.spinAngle + spinDelta) % (2 * math.pi)

	local steerCF = CFrame.Angles(0, data.casterAngle, 0)
	local spinCF = CFrame.Angles(data.spinAngle, 0, 0)
	for _, caster in ipairs(data.casters) do
		caster.steer.Transform = steerCF
		if caster.spin then
			caster.spin.Transform = spinCF
		end
	end
end

return CartWheels
