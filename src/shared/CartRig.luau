--!nonstrict
--[[
	CartRig  (v0.3)
	Builds the voxel shopping cart out of parts at runtime.

	COLLISION MODEL
	  Only `Chassis` collides. Everything else is Massless + CanCollide=false and
	  welded to the chassis, so the whole cart is ONE rigid body. That is what
	  makes the drift feel predictable: four contact patches on casters would
	  fight each other, one flat slab never does.

	CASTER RIG (v0.3)
	  Each caster is a Motor6D chain:
	      Chassis --Motor6D "CasterSteer_*"--> Yoke --Motor6D "WheelSpin_*"--> Wheel
	  Motor6D Transform is a LOCAL animation offset: it does not touch the physics
	  assembly, so the wheels can spin and swivel for free while the cart stays a
	  single rigid body. CartWheels.luau drives the transforms on every client
	  from the replicated velocity.

	MOUNT SYSTEM
	  Named Attachments live on the chassis (Mount_Handle, Mount_Front, ...).
	  See CartMounts.luau to bolt parts / tools / boosters onto them.
]]

local CartRig = {}

local Cfg = require(script.Parent.CartConfig)
local R = Cfg.Rig

local DETAIL_SCALE = {
	High = 1.0,
	Medium = 1.45,
	Low = 0, -- solid panels
}

local function smoothPart(name, size, cf, color, parent, material, reflectance)
	local p = Instance.new("Part")
	p.Name = name
	p.Size = size
	p.CFrame = cf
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

local function weldTo(part, root)
	local w = Instance.new("WeldConstraint")
	w.Part0 = root
	w.Part1 = part
	w.Parent = part
end

local function motor(name, part0, part1)
	local m = Instance.new("Motor6D")
	m.Name = name
	m.Part0 = part0
	m.Part1 = part1
	m.C0 = part0.CFrame:Inverse() * part1.CFrame
	m.C1 = CFrame.new()
	m.Parent = part1
	return m
end

-- Builds one cart. `spawnCF` is the ground-level CFrame the wheels rest on.
-- `themeName` picks a palette from CartConfig.Rig.Themes (nil = default).
function CartRig.build(spawnCF: CFrame, themeName: string?): Model
	local model = Instance.new("Model")
	model.Name = "ShoppingCart"

	local themes = R.Themes or {}
	local C = themes[themeName or ""] or R.Colors

	-- ── Uniform scale ────────────────────────────────────────────────────────
	-- Every coordinate below is in "rig units". S multiplies sizes AND offsets;
	-- rotations are untouched. One config value resizes the whole cart.
	local S = R.Scale or 1

	local function scaledSize(v: Vector3): Vector3
		return v * S
	end

	-- keeps the rotation, scales the translation
	local function scaledCF(cf: CFrame): CFrame
		return CFrame.new(cf.Position * S) * (cf - cf.Position)
	end

	-- ── Collider ─────────────────────────────────────────────────────────────
	local chassis = Instance.new("Part")
	chassis.Name = "Chassis"
	chassis.Size = scaledSize(R.ChassisSize)
	chassis.CFrame = spawnCF * CFrame.new(0, R.RideHeight * S, 0)
	chassis.Transparency = 1
	chassis.CanCollide = true
	chassis.CanQuery = true
	chassis.CanTouch = true -- impact/cone/bump events read this in CartDrive
	chassis.Massless = false
	chassis.Anchored = false
	chassis.TopSurface = Enum.SurfaceType.Smooth
	chassis.BottomSurface = Enum.SurfaceType.Smooth
	-- density / S^3 so the mass (and therefore the whole feel) stays the same
	chassis.CustomPhysicalProperties = PhysicalProperties.new(R.Density / (S * S * S), 0.12, 0.05, 1, 1)
	chassis.Parent = model
	model.PrimaryPart = chassis

	local base = chassis.CFrame

	-- Casters and the flexing visual basket both hang off Motor6Ds (local
	-- Transform animation only; physics assembly is untouched either way).
	local useJoints = Cfg.Wheels.Enabled and Cfg.Wheels.UseJoints ~= false
	local basketRoot = Instance.new("Part")
	basketRoot.Name = "BasketRoot"
	basketRoot.Size = scaledSize(Vector3.new(0.2, 0.2, 0.2))
	basketRoot.CFrame = base
	basketRoot.Transparency = 1
	basketRoot.CanCollide = false
	basketRoot.CanQuery = false
	basketRoot.CanTouch = false
	basketRoot.Massless = true
	basketRoot.Parent = model
	if useJoints then
		motor("BasketFlex", chassis, basketRoot)
	else
		weldTo(basketRoot, chassis)
	end

	local halfW = R.BasketWidth / 2
	local halfL = R.BasketLength / 2
	local floorY = R.BasketFloorY
	local topY = floorY + R.BasketHeight
	local t = R.WireThickness
	local spacing = R.WireSpacing * (DETAIL_SCALE[R.Detail] or 1.45)
	local solid = (R.Detail == "Low")

	-- Material by role: wire/frame reads as metal, tyres and grips as rubber,
	-- accents/seat as painted plastic. (v0.7 -- was SmoothPlastic everywhere.)
	local function materialFor(name, color)
		if name == "Wire" or name == "LowerRack" or string.find(name, "Rail")
			or string.find(name, "Cross") or string.find(name, "Post")
			or name == "LipRail" or name == "BasketFloor" then
			return Enum.Material.Metal, 0.35
		elseif name == "Tread" or string.find(name, "Grip") then
			return Enum.Material.Rubber, 0
		elseif string.find(name, "Reflector") then
			return Enum.Material.Neon, 0
		end
		return Enum.Material.SmoothPlastic, 0
	end

	local function add(name, size, cf, color, material, reflectance)
		local mat, ref = material, reflectance
		if not mat then
			mat, ref = materialFor(name, color)
		end
		local p = smoothPart(name, scaledSize(size), base * scaledCF(cf), color, model, mat, ref)
		weldTo(p, basketRoot)
		return p
	end

	local function wire(pos, size, color, cfOverride)
		return add("Wire", size, cfOverride or CFrame.new(pos), color or C.Basket)
	end

	-- ── Chassis frame (the dark under-trolley) ───────────────────────────────
	add("RailL", Vector3.new(0.15, 0.17, 2.55), CFrame.new(-0.6, 0.05, 0), C.Frame)
	add("RailR", Vector3.new(0.15, 0.17, 2.55), CFrame.new(0.6, 0.05, 0), C.Frame)
	add("CrossFront", Vector3.new(1.35, 0.15, 0.15), CFrame.new(0, 0.05, -1.15), C.Frame)
	add("CrossRear", Vector3.new(1.35, 0.15, 0.15), CFrame.new(0, 0.05, 1.15), C.Frame)
	add("BasketPostL", Vector3.new(0.12, 0.32, 0.12), CFrame.new(-halfW + 0.15, floorY - 0.18, 0), C.Frame)
	add("BasketPostR", Vector3.new(0.12, 0.32, 0.12), CFrame.new(halfW - 0.15, floorY - 0.18, 0), C.Frame)

	-- ── Lower wire rack between the casters (v0.3 — the signature cart look) ─
	do
		local rackY = R.LowerRackY
		local rHalfW = R.LowerRackWidth / 2
		local rHalfL = 1.2
		if solid then
			add("LowerRack", Vector3.new(R.LowerRackWidth, 0.06, rHalfL * 2), CFrame.new(0, rackY, 0), C.BasketShade)
		else
			local z = -rHalfL + spacing * 0.5
			while z < rHalfL - spacing * 0.4 do
				wire(Vector3.new(0, rackY, z), Vector3.new(R.LowerRackWidth, t, t), C.BasketShade)
				z = z + spacing
			end
			wire(Vector3.new(-rHalfW + t * 0.5, rackY, 0), Vector3.new(t, t, rHalfL * 2), C.BasketShade)
			wire(Vector3.new(rHalfW - t * 0.5, rackY, 0), Vector3.new(t, t, rHalfL * 2), C.BasketShade)
		end
		for _, sx in ipairs({ -1, 1 }) do
			for _, sz in ipairs({ -1, 1 }) do
				add("RackPost", Vector3.new(0.08, 0.42, 0.08),
					CFrame.new(sx * (rHalfW - 0.06), rackY + 0.2, sz * (rHalfL - 0.1)), C.Frame)
			end
		end
	end

	-- ── Basket floor ─────────────────────────────────────────────────────────
	if solid then
		add("BasketFloor", Vector3.new(R.BasketWidth, 0.08, R.BasketLength),
			CFrame.new(0, floorY, 0), C.BasketShade)
	else
		local z = -halfL + spacing * 0.5
		while z < halfL - spacing * 0.4 do
			wire(Vector3.new(0, floorY, z), Vector3.new(R.BasketWidth, t, t))
			z = z + spacing
		end
		wire(Vector3.new(-halfW + t * 0.5, floorY, 0), Vector3.new(t, t, R.BasketLength), C.BasketShade)
		wire(Vector3.new(halfW - t * 0.5, floorY, 0), Vector3.new(t, t, R.BasketLength), C.BasketShade)
	end

	-- ── Basket sides (left / right) ──────────────────────────────────────────
	-- Taper (v0.7): walls slope outward as they rise, front wall slopes
	-- forward -- the silhouette that makes it read as a trolley, not a box.
	local SIDE_SLOPE = 0.07 -- outward sideways run per stud of height
	local FRONT_SLOPE = 0.09 -- forward run per stud of height (front wall only)
	local railHeights = { floorY + t * 0.5, (floorY + topY) * 0.5, topY - t * 0.5 }
	local function sideX(sideSign, ry)
		return sideSign * (halfW - t * 0.5 + SIDE_SLOPE * (ry - floorY))
	end
	for _, sideSign in ipairs({ -1, 1 }) do
		if solid then
			add("BasketSide", Vector3.new(0.07, R.BasketHeight, R.BasketLength),
				CFrame.new(sideX(sideSign, (floorY + topY) * 0.5), (floorY + topY) * 0.5, 0), C.Basket)
		else
			local tilt = CFrame.Angles(0, 0, -sideSign * math.atan(SIDE_SLOPE))
			local midY = (floorY + topY) * 0.5
			local z = -halfL + spacing * 0.5
			while z < halfL - spacing * 0.4 do
				wire(Vector3.new(sideX(sideSign, midY), midY, z), Vector3.new(t, R.BasketHeight, t),
					nil, CFrame.new(Vector3.new(sideX(sideSign, midY), midY, z)) * tilt)
				z = z + spacing
			end
			for i, ry in ipairs(railHeights) do
				local rim = (i == 3)
				wire(Vector3.new(sideX(sideSign, ry), ry, 0),
					Vector3.new(rim and t * 1.6 or t, rim and t * 1.6 or t, R.BasketLength),
					rim and C.Basket or C.BasketShade)
			end
			-- diagonal braces in the upper side wall
			for bi, zc in ipairs({ -0.78, 0.78 }) do
				local dir = (bi == 1) and 1 or -1
				add("SideBrace", Vector3.new(t * 0.9, R.BasketHeight * 0.92, t * 0.9),
					CFrame.new(sideX(sideSign, floorY + R.BasketHeight * 0.62) + sideSign * 0.02,
						floorY + R.BasketHeight * 0.62, zc) * CFrame.Angles(dir * 0.62, 0, 0),
					C.BasketShade)
			end
		end
	end

	-- ── Basket front / back ──────────────────────────────────────────────────
	for _, sideSign in ipairs({ -1, 1 }) do
		local isFront = sideSign < 0
		local function endZ(ry)
			local baseZ = halfL - t * 0.5 + (isFront and FRONT_SLOPE * (ry - floorY) or 0)
			return sideSign * baseZ
		end
		if solid then
			add("BasketEnd", Vector3.new(R.BasketWidth, R.BasketHeight, 0.07),
				CFrame.new(0, (floorY + topY) * 0.5, endZ((floorY + topY) * 0.5)), C.Basket)
		else
			local midY2 = (floorY + topY) * 0.5
			local tiltF = isFront and CFrame.Angles(-math.atan(FRONT_SLOPE), 0, 0) or CFrame.new()
			local x = -halfW + spacing * 0.5
			while x < halfW - spacing * 0.4 do
				local pos = Vector3.new(x, midY2, endZ(midY2))
				wire(pos, Vector3.new(t, R.BasketHeight, t), nil, CFrame.new(pos) * tiltF)
				x = x + spacing
			end
			for i, ry in ipairs(railHeights) do
				local rim = (i == 3)
				wire(Vector3.new(0, ry, endZ(ry)),
					Vector3.new(R.BasketWidth + (rim and SIDE_SLOPE * R.BasketHeight or 0),
						rim and t * 1.6 or t, rim and t * 1.6 or t),
					rim and C.Basket or C.BasketShade)
			end
		end
	end

	-- Front loading gate: framed panel + latch on the front wall (v0.7)
	if not solid then
		local gateMidY = floorY + R.BasketHeight * 0.52
		local gateZ = -(halfL + 0.04 + FRONT_SLOPE * (gateMidY - floorY))
		local gateTilt = CFrame.Angles(-math.atan(FRONT_SLOPE), 0, 0)
		for _, gx in ipairs({ -0.58, 0.58 }) do
			add("GatePost", Vector3.new(0.09, R.BasketHeight * 0.86, 0.09),
				CFrame.new(gx, gateMidY, gateZ) * gateTilt, C.Frame)
		end
		add("GateMid", Vector3.new(1.25, 0.09, 0.09),
			CFrame.new(0, gateMidY + R.BasketHeight * 0.2, gateZ - FRONT_SLOPE * R.BasketHeight * 0.2) * gateTilt, C.Frame)
		add("GateLatch", Vector3.new(0.2, 0.13, 0.12),
			CFrame.new(0.62, gateMidY, gateZ - 0.03) * gateTilt, C.Accent)
	end

	-- Rear reflectors (Neon material -- see materialFor) (v0.7)
	for _, sx in ipairs({ -1, 1 }) do
		add("RearReflector" .. (sx < 0 and "L" or "R"), Vector3.new(0.34, 0.12, 0.06),
			CFrame.new(sx * (halfW - 0.32), floorY - 0.02, halfL + 0.04), C.Accent)
	end

	-- ── Corner posts + plastic corner caps (v0.3) ────────────────────────────
	for _, sx in ipairs({ -1, 1 }) do
		for _, sz in ipairs({ -1, 1 }) do
			add("CornerPost", Vector3.new(t * 2.3, R.BasketHeight + t, t * 2.3),
				CFrame.new(sx * (halfW - t), (floorY + topY) * 0.5, sz * (halfL - t)), C.BasketShade)
			add("CornerCap", Vector3.new(0.19, 0.14, 0.19),
				CFrame.new(sx * (halfW - t), topY + 0.05, sz * (halfL - t)), C.Accent)
		end
	end

	-- ── Front lip rail + bumper ──────────────────────────────────────────────
	add("LipRail", Vector3.new(R.BasketWidth, 0.09, 0.09),
		CFrame.new(0, floorY + R.BasketHeight * 0.42, -halfL + t), C.BasketShade)
	add("Bumper", Vector3.new(R.BasketWidth - 0.06, 0.14, 0.11),
		CFrame.new(0, floorY - 0.16, -halfL + 0.05), C.Accent)

	-- ── Child seat: flap, back rest, frame (v0.3 adds the back rest) ─────────
	add("SeatFlap", Vector3.new(1.15, 0.09, 0.72),
		CFrame.new(0, floorY + R.BasketHeight * 0.52, halfL - 0.62) * CFrame.Angles(math.rad(-14), 0, 0),
		C.Accent)
	add("FlapRailL", Vector3.new(0.07, 0.07, 0.74),
		CFrame.new(-0.6, floorY + R.BasketHeight * 0.52, halfL - 0.62), C.Frame)
	add("FlapRailR", Vector3.new(0.07, 0.07, 0.74),
		CFrame.new(0.6, floorY + R.BasketHeight * 0.52, halfL - 0.62), C.Frame)
	add("SeatBack", Vector3.new(1.1, 0.42, 0.07),
		CFrame.new(0, floorY + R.BasketHeight * 0.78, halfL - 0.32), C.Accent)

	-- ── Handle ───────────────────────────────────────────────────────────────
	local hy = R.HandleY
	add("HandlePostL", Vector3.new(0.13, hy - topY + 0.06, 0.13),
		CFrame.new(-halfW + 0.12, (topY + hy) * 0.5, halfL - 0.1), C.Frame)
	add("HandlePostR", Vector3.new(0.13, hy - topY + 0.06, 0.13),
		CFrame.new(halfW - 0.12, (topY + hy) * 0.5, halfL - 0.1), C.Frame)
	add("HandleBrace", Vector3.new(R.HandleWidth - 0.3, 0.09, 0.09),
		CFrame.new(0, hy - 0.26, halfL - 0.1), C.Frame)
	local handleBar = add("HandleBar", Vector3.new(R.HandleWidth, 0.17, 0.17),
		CFrame.new(0, hy, halfL - 0.1), C.Accent)
	add("HandleGrip", Vector3.new(1.1, 0.22, 0.22), CFrame.new(0, hy, halfL - 0.1), C.Accent)
	add("HandleGripL", Vector3.new(0.3, 0.2, 0.2),
		CFrame.new(-halfW + 0.3, hy, halfL - 0.1), C.Grip)
	add("HandleGripR", Vector3.new(0.3, 0.2, 0.2),
		CFrame.new(halfW - 0.3, hy, halfL - 0.1), C.Grip)
	-- ribbed centre grip (v0.7): small rings standing proud of the bar so the
	-- handle reads as a grip, not a plain beam
	for i = -2, 2 do
		add("HandleRib", Vector3.new(0.09, 0.27, 0.27),
			CFrame.new(i * 0.23, hy, halfL - 0.1), C.Grip)
	end
	-- little sign / coupon plate on the handle, with printed text (v0.7)
	local plate = add("HandlePlate", Vector3.new(0.62, 0.26, 0.05),
		CFrame.new(0, hy, halfL + 0.0), C.Plaque)
	local plateGui = Instance.new("SurfaceGui")
	plateGui.Name = "PlateText"
	plateGui.Face = Enum.NormalId.Back
	plateGui.PixelsPerStud = 60
	plateGui.Parent = plate
	local plateLabel = Instance.new("TextLabel")
	plateLabel.Name = "Text"
	plateLabel.Size = UDim2.new(1, 0, 1, 0)
	plateLabel.BackgroundTransparency = 1
	plateLabel.Font = Enum.Font.GothamBold
	plateLabel.TextSize = 22
	plateLabel.TextColor3 = Color3.fromRGB(235, 238, 244)
	plateLabel.Text = "CART-01"
	plateLabel.Parent = plateGui

	-- ── Casters: yoke -> (forks) + wheel (v0.3, animated) ────────────────────
	local wheelY = R.WheelRadius - R.RideHeight
	local wheelX = halfW - R.WheelInset
	local wheelZ = halfL - 0.42
	local treadCount = R.Treads[R.Detail] or 0
	local casters = {}
	-- Caster trail (v0.7): the wheel sits this far BEHIND its swivel pivot
	-- (toward +Z, the rear), so swivelling orbits the wheel like a real caster
	-- instead of spinning it in place.
	local CASTER_TRAIL = Cfg.Wheels.CasterTrail or 0.22

	for _, sx in ipairs({ -1, 1 }) do
		for _, sz in ipairs({ -1, 1 }) do
			-- forward is -Z, so sz = +1 is the REAR of the cart (where the pusher is)
			local suffix = (sz > 0 and "Rear" or "Front") .. (sx < 0 and "Left" or "Right")
			local px, pz = sx * wheelX, sz * wheelZ

			local wz = pz + CASTER_TRAIL -- wheel centre Z (trailed behind the pivot)
			-- Yoke: the swivel plate. NOT welded — driven by a Motor6D.
			local yokeCF = base * scaledCF(CFrame.new(px, wheelY + 0.42, pz))
			local yoke = smoothPart("CasterYoke" .. suffix, scaledSize(Vector3.new(0.3, 0.09, 0.3)),
				yokeCF, C.Frame, model, Enum.Material.Metal, 0.3)
			local steerMotor = nil
			if useJoints then
				steerMotor = motor("CasterSteer_" .. suffix, chassis, yoke)
			else
				weldTo(yoke, chassis)
			end

			-- fork plates ride with the yoke, flanking the trailed wheel
			for _, fx in ipairs({ -1, 1 }) do
				local fork = smoothPart("CasterFork" .. suffix, scaledSize(Vector3.new(0.06, 0.4, 0.18)),
					base * scaledCF(CFrame.new(px + fx * 0.14, wheelY + 0.16, wz)), C.Frame, model,
					Enum.Material.Metal, 0.3)
				weldTo(fork, yoke)
			end

			-- Wheel: driven by its own Motor6D so it can spin.
			local wheelCF = base * scaledCF(CFrame.new(px, wheelY, wz))
			-- Roblox cylinders run along local Y. Rotate local Y onto the cart's
			-- X axle and swap the size axes so the tire has the rendered width and
			-- diameter (the Python rig uses the equivalent X-axis prism).
			local wheelAxleCF = wheelCF * CFrame.Angles(0, 0, math.pi / 2)
			local wheel = Instance.new("Part")
			wheel.Name = "Wheel" .. suffix
			wheel.Shape = Enum.PartType.Cylinder
			wheel.Size = scaledSize(Vector3.new(R.WheelRadius * 2, R.WheelWidth, R.WheelRadius * 2))
			wheel.CFrame = wheelAxleCF
			wheel.Color = C.Tire
			wheel.Material = Enum.Material.Rubber
			wheel.Anchored = false
			wheel.CanCollide = false
			wheel.CanQuery = false
			wheel.CanTouch = false
			wheel.Massless = true
			wheel.Parent = model
			local spinMotor = nil
			if useJoints then
				spinMotor = motor("WheelSpin_" .. suffix, yoke, wheel)
			else
				weldTo(wheel, chassis)
			end

			-- hub disc, proud of the tire so it reads at distance
			local hub = smoothPart("WheelHub" .. suffix,
				scaledSize(Vector3.new(R.WheelRadius * 0.92, R.WheelWidth * 1.14, R.WheelRadius * 0.92)),
				wheelAxleCF, C.Hub, model, Enum.Material.Metal, 0.4)
			hub.Shape = Enum.PartType.Cylinder
			weldTo(hub, wheel)

			-- one bright marker dot on the outer face: without it a smooth
			-- cylinder's spin is invisible (v0.7)
			local marker = smoothPart("WheelMarker" .. suffix,
				scaledSize(Vector3.new(0.07, 0.17, 0.17)),
				base * scaledCF(CFrame.new(px + sx * R.WheelWidth * 0.6, wheelY + R.WheelRadius * 0.52, wz)),
				C.Accent, model)
			weldTo(marker, wheel)

			-- tread blocks around the tire (v0.3)
			for i = 1, treadCount do
				local ang = (2 * math.pi / treadCount) * (i - 1)
				local tread = smoothPart("Tread" .. suffix,
					scaledSize(Vector3.new(R.WheelWidth * 1.05, 0.1, 0.2)),
					wheelCF * CFrame.Angles(ang, 0, 0) * CFrame.new(0, R.WheelRadius * 0.94 * S, 0),
					C.Grip, model, Enum.Material.Rubber, 0)
				weldTo(tread, wheel)
			end

			if steerMotor and spinMotor then
				casters[#casters + 1] = {
					suffix = suffix,
					steer = steerMotor,
					spin = spinMotor,
					wheel = wheel,
				}
			end
		end
	end

	-- ── Attachments: physics, coupling, VFX, mounts ──────────────────────────
	local function attachment(name, cf, parent)
		local a = Instance.new("Attachment")
		a.Name = name
		a.CFrame = scaledCF(cf)
		a.Parent = parent or chassis
		return a
	end

	-- The pusher's chest is ~3.15 studs off the ground whatever the cart's size,
	-- so the grip points are pinned to a WORLD height and converted back into
	-- rig units. Scale them naively and the spring would hoist him off the floor.
	local R15_CHEST = 3.15
	local R15_CHEST_HANG = 2.55
	local function gripY(worldHeight: number): number
		return (worldHeight - R.RideHeight * S) / S
	end

	attachment("DriveAnchor", CFrame.new(0, 0, 0))
	-- Separate up-axis anchor for slope stabilization. Keeping this off
	-- DriveAnchor lets AlignOrientation leave yaw free for differential hands.
	local stabilityAnchor = attachment("StabilityAnchor", CFrame.new(0, 0, 0))
	stabilityAnchor.Axis = Vector3.yAxis
	stabilityAnchor.SecondaryAxis = Vector3.new(0, 0, -1)
	-- Where the pusher's CHEST is held, per phase (see CharacterCoupling).
	attachment("GripPush", CFrame.new(0, gripY(R15_CHEST), halfL + 0.5))
	attachment("GripHang", CFrame.new(0, gripY(R15_CHEST_HANG), halfL + 1.15))
	-- Two real hand contacts on the handle. These are attachments, not extra
	-- colliders: the chassis remains the cart's only physics collider.
	attachment("GripLeft", CFrame.new(-halfW + 0.3, hy, halfL - 0.1))
	attachment("GripRight", CFrame.new(halfW - 0.3, hy, halfL - 0.1))
	attachment("GripHangLeft", CFrame.new(-halfW + 0.3, gripY(R15_CHEST_HANG), halfL + 1.15))
	attachment("GripHangRight", CFrame.new(halfW - 0.3, gripY(R15_CHEST_HANG), halfL + 1.15))
	-- Trail ribbon anchors (rear lower corners).
	attachment("TrailL", CFrame.new(-halfW + 0.05, floorY - 0.2, wheelZ))
	attachment("TrailR", CFrame.new(halfW - 0.05, floorY - 0.2, wheelZ))

	-- Future mount points. Add your own with CartMounts.addMount().
	attachment("Mount_Handle", CFrame.new(0, R.HandleY + 0.14, halfL - 0.1))
	attachment("Mount_Front", CFrame.new(0, floorY + 0.2, -halfL - 0.06))
	attachment("Mount_Left", CFrame.new(-halfW - 0.14, floorY + 0.55, 0))
	attachment("Mount_Right", CFrame.new(halfW + 0.14, floorY + 0.55, 0))
	attachment("Mount_Top", CFrame.new(0, topY + 0.1, 0))
	attachment("Mount_Belt", CFrame.new(0, floorY + 0.1, 0))

	model:SetAttribute("Theme", themeName or "Classic")
	model:SetAttribute("Detail", R.Detail)
	model:SetAttribute("PartCount", #model:GetChildren())
	model:SetAttribute("HandleBarName", handleBar.Name)
	model:SetAttribute("WheelRadius", R.WheelRadius * S)
	model:SetAttribute("Scale", S)
	model:SetAttribute("HasAnimatedCasters", #casters == 4)

	return model
end

return CartRig
