--!nonstrict
--[[
	ArenaBuilder
	Generates the ramp test arena. Everything is anchored geometry, so you can
	kill this module later and hand-build the real map in Studio — the rest of
	the project never looks inside the arena.

	RAMP CONVENTION
	A ramp is described by its LOW EDGE (a point at ground level) plus a travel
	direction and a pitch. The slab then extends along `travelDir` and climbs.
	`travelDir` is an absolute yaw in degrees; 0 = the cart's forward (-Z).

	So:
		ramp{ low = Vector3.new(0,0,10), yaw = 0,   pitch = 12 } -> climbs toward -Z
		ramp{ low = Vector3.new(0,0,-58), yaw = 180, pitch = 14 } -> climbs toward +Z
	(the second one is a landing slope: you fly in along -Z and ride down it)
]]

local ArenaBuilder = {}

local Cfg = require(game:GetService("ReplicatedStorage"):WaitForChild("CartGame"):WaitForChild("CartConfig"))

local COL = {
	Ground = Color3.fromRGB(58, 62, 70),
	Ramp = Color3.fromRGB(92, 98, 108),
	RampTop = Color3.fromRGB(126, 133, 145),
	Wall = Color3.fromRGB(40, 43, 49),
	Accent = Color3.fromRGB(226, 58, 62),
	Pad = Color3.fromRGB(38, 40, 44),
}

local function makePart(parent, name, size, cf, color, material, collide)
	local p = Instance.new("Part")
	p.Name = name
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Material = material or Enum.Material.SmoothPlastic
	p.Anchored = true
	p.CanCollide = collide ~= false
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Parent = parent
	return p
end

-- low: ground-level point at the bottom of the ramp
-- yaw: direction of travel in degrees (0 = -Z)
-- pitch: degrees of climb
function ArenaBuilder.ramp(parent: Instance, name: string, low: Vector3, yaw: number, pitch: number,
	width: number, length: number, thickness: number?)
	local th = thickness or 1.2
	local pitchRad = math.rad(pitch)
	local yawCF = CFrame.Angles(0, math.rad(yaw), 0)

	-- Sink the slab so its TOP surface starts at ground level. Without this the
	-- low edge leaves a lip that the chassis slams into at speed.
	local sink = th * 0.5 / math.cos(pitchRad)
	local center = low + yawCF * Vector3.new(0, math.sin(pitchRad) * length * 0.5,
		-math.cos(pitchRad) * length * 0.5) - Vector3.new(0, sink, 0)
	local cf = CFrame.new(center) * yawCF * CFrame.Angles(pitchRad, 0, 0)

	local part = makePart(parent, name, Vector3.new(width, th, length), cf, COL.Ramp, Enum.Material.Slate)
	-- painted top stripe so the slope reads clearly at speed
	makePart(parent, name .. "_Top", Vector3.new(width * 0.92, 0.12, length * 0.96),
		cf * CFrame.new(0, th * 0.5, 0), COL.RampTop, Enum.Material.SmoothPlastic, false)
	local top = low + yawCF * Vector3.new(0, math.sin(pitchRad) * length,
		-math.cos(pitchRad) * length) - Vector3.new(0, sink, 0)
	return part, top
end

-- A tilted bank you can ride around a corner on.
function ArenaBuilder.bank(parent: Instance, name: string, center: Vector3, yaw: number, roll: number,
	width: number, length: number)
	local cf = CFrame.new(center) * CFrame.Angles(0, math.rad(yaw), 0) * CFrame.Angles(0, 0, math.rad(roll))
	return makePart(parent, name, Vector3.new(width, 1.2, length), cf, COL.Ramp, Enum.Material.Slate)
end

function ArenaBuilder.build(parent: Instance): any
	local A = Cfg.Arena
	local half = A.Size * 0.5

	makePart(parent, "Ground", Vector3.new(A.Size, 4, A.Size), CFrame.new(0, -2, 0),
		COL.Ground, Enum.Material.Asphalt)

	-- Perimeter walls (stop the cart leaving the test map)
	local wallH = 26
	makePart(parent, "WallN", Vector3.new(A.Size, wallH, 4), CFrame.new(0, wallH * 0.5, -half), COL.Wall)
	makePart(parent, "WallS", Vector3.new(A.Size, wallH, 4), CFrame.new(0, wallH * 0.5, half), COL.Wall)
	makePart(parent, "WallE", Vector3.new(4, wallH, A.Size), CFrame.new(half, wallH * 0.5, 0), COL.Wall)
	makePart(parent, "WallW", Vector3.new(4, wallH, A.Size), CFrame.new(-half, wallH * 0.5, 0), COL.Wall)

	-- ── Spawn plaza ─────────────────────────────────────────────────────────
	makePart(parent, "Plaza", Vector3.new(120, 0.4, 70), CFrame.new(0, 0.2, 45), COL.Pad,
		Enum.Material.Concrete, false)
	makePart(parent, "PlazaStripe", Vector3.new(116, 0.5, 1.2), CFrame.new(0, 0.3, 12), COL.Accent,
		Enum.Material.SmoothPlastic, false)

	local spawns = {}
	for i = 1, 6 do
		local x = (i - 3.5) * 11
		local cf = CFrame.new(x, 0.7, 45) -- pad top surface
		spawns[i] = cf
		makePart(parent, "CartPad" .. i, Vector3.new(5, 0.5, 7), CFrame.new(x, 0.45, 45),
			Color3.fromRGB(48, 51, 57), Enum.Material.Concrete, false)
	end

	-- ── Two widely separated launch lanes ───────────────────────────────────
	-- Match tools/arena_def.py: centers at -55/+55 give an 89.5-stud clear
	-- edge gap. Landings use the same X coordinates so each lane stays aligned.
	ArenaBuilder.ramp(parent, "BigRamp", Vector3.new(-55, 0, 24), 0, 22, 26, 52)
	ArenaBuilder.ramp(parent, "BigRamp_Landing", Vector3.new(-55, 0, -88), 180, 20, 26, 45)
	ArenaBuilder.ramp(parent, "SmallRamp", Vector3.new(55, 0, 24), 0, 15, 15, 28)
	ArenaBuilder.ramp(parent, "SmallRamp_Landing", Vector3.new(55, 0, -48), 180, 15, 15, 24)

	-- ── Line 3: bump run (tests downforce + landing dust) ───────────────────
	for i = 1, 4 do
		ArenaBuilder.ramp(parent, "Bump" .. i, Vector3.new(100, 0, 4 + i * -16), 0, 7, 20, 12)
	end

	-- ── Line 4: banked sweeper at the far end ───────────────────────────────
	ArenaBuilder.bank(parent, "BankA", Vector3.new(0, 9, -210), 0, 34, 60, 46)
	ArenaBuilder.bank(parent, "BankB", Vector3.new(58, 7, -232), 28, 26, 44, 40)
	ArenaBuilder.bank(parent, "BankC", Vector3.new(-58, 7, -232), -28, 26, 44, 40)

	-- ── Cone-ish markers down the middle (drift slalom) ─────────────────────
	for i = 1, 6 do
		local z = -80 - i * 22
		local x = (i % 2 == 0) and 26 or -26
		makePart(parent, "Slalom" .. i, Vector3.new(1.6, 6, 1.6), CFrame.new(x, 3, z),
			COL.Accent, Enum.Material.SmoothPlastic, true)
	end

	local playerSpawn = CFrame.new(0, 4, 58)

	-- A real SpawnLocation so CartServer does not invent a second one.
	local spawnPart = Instance.new("SpawnLocation")
	spawnPart.Name = "SpawnLocation"
	spawnPart.Size = Vector3.new(16, 1, 16)
	spawnPart.CFrame = CFrame.new(playerSpawn.Position.X, 0.9, playerSpawn.Position.Z)
	spawnPart.Anchored = true
	spawnPart.Neutral = true
	spawnPart.Parent = parent

	return {
		spawns = spawns,
		playerSpawn = playerSpawn,
	}
end

return ArenaBuilder
