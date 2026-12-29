--!nonstrict
--[[
	CartUpgrades
	Non-engine, mountable cart accessories. This module deliberately has no
	propulsion or steering state: the avatar is the only source of player-driven
	cart force.

	Cargo, a bumper guard, and handle gear use the existing voxel mount system.
	They remain visual accessories and do not change the handling model.
]]

local CartUpgrades = {}

local Cfg = require(script.Parent.CartConfig)
local CartMounts = require(script.Parent.CartMounts)

local C = Cfg.Rig.Colors
local S = Cfg.Rig.Scale or 1

local function paletteFor(cart)
	local themes = Cfg.Rig.Themes or {}
	return themes[cart:GetAttribute("Theme") or ""] or C
end

local function scaledSize(v: Vector3): Vector3
	return v * S
end

local function scaledCF(cf: CFrame): CFrame
	return CFrame.new(cf.Position * S) * (cf - cf.Position)
end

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

-- Cargo load in the basket (Mount_Belt). The flexible root is visual only.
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
	local palette = paletteFor(cart)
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
		local p = Instance.new("Part")
		p.Name = name
		p.Size = scaledSize(size)
		p.CFrame = rootCF * (CFrame.new(localCF.Position * S) * (localCF - localCF.Position))
		p.Color = color
		p.Material = material or Enum.Material.SmoothPlastic
		p.Anchored = false
		p.CanCollide = false
		p.CanQuery = false
		p.CanTouch = false
		p.Massless = true
		p.TopSurface = Enum.SurfaceType.Smooth
		p.BottomSurface = Enum.SurfaceType.Smooth
		p.Parent = model
		local w = Instance.new("WeldConstraint")
		w.Part0 = root
		w.Part1 = p
		w.Parent = p
		return p
	end

	cargoPart("Crate", Vector3.new(1.15, 0.72, 0.95), CFrame.new(0, 0.4, 0),
		Color3.fromRGB(186, 150, 102), Enum.Material.Wood)
	cargoPart("BagL", Vector3.new(0.48, 0.62, 0.36),
		CFrame.new(-0.36, 1.0, -0.12) * CFrame.Angles(0, 0, 0.14),
		Color3.fromRGB(238, 236, 228))
	cargoPart("CerealBox", Vector3.new(0.52, 0.8, 0.24),
		CFrame.new(0.34, 1.08, 0.16) * CFrame.Angles(-0.16, 0, 0), palette.Accent)
	cargoPart("MilkCarton", Vector3.new(0.32, 0.62, 0.32),
		CFrame.new(0.02, 1.02, -0.3) * CFrame.Angles(0, 0.3, -0.1),
		Color3.fromRGB(240, 244, 250))
	cargoPart("Bottle", Vector3.new(0.3, 0.68, 0.3),
		CFrame.new(-0.08, 1.05, 0.3) * CFrame.Angles(0, 0, 0.1),
		Color3.fromRGB(72, 150, 96))

	model.Parent = cart
	cart:SetAttribute("Cargo", true)
end

-- Front bumper guard (Mount_Front).
function CartUpgrades.attachBumperGuard(cart: Model)
	if not (Cfg.Upgrades.BumperGuard and Cfg.Upgrades.BumperGuard.Enabled) then
		return
	end
	if cart:GetAttribute("BumperGuard") then
		return
	end
	local palette = paletteFor(cart)
	local model = Instance.new("Model")
	model.Name = "BumperGuard"
	local guardBar = part("GuardBar", Vector3.new(2.3, 0.15, 0.15), CFrame.new(0, 0, 0), palette.Frame, model,
		Enum.Material.Metal, 0.35)
	model.PrimaryPart = guardBar
	for _, sx in ipairs({ -1, 1 }) do
		part("GuardUpright", Vector3.new(0.12, 0.5, 0.12),
			CFrame.new(sx * 0.85, -0.22, 0.08), palette.Frame, model, Enum.Material.Metal, 0.3)
		part("GuardCap", Vector3.new(0.2, 0.2, 0.2),
			CFrame.new(sx * 1.15, 0, 0), palette.Grip, model)
	end
	part("GuardStrip", Vector3.new(1.7, 0.09, 0.06), CFrame.new(0, 0, -0.11), palette.Accent, model,
		Enum.Material.Neon, 0)
	CartMounts.attach(cart, "Mount_Front", model, CFrame.new(0, -0.05, -0.3))
	cart:SetAttribute("BumperGuard", true)
end

-- Handle bell and small lamp (Mount_Handle). Neither produces cart force.
function CartUpgrades.attachHandleGear(cart: Model)
	if not (Cfg.Upgrades.HandleGear and Cfg.Upgrades.HandleGear.Enabled) then
		return
	end
	if cart:GetAttribute("HandleGear") then
		return
	end
	local palette = paletteFor(cart)
	local model = Instance.new("Model")
	model.Name = "HandleGear"
	local bellBase = part("BellBase", Vector3.new(0.16, 0.08, 0.16), CFrame.new(0.8, -0.05, 0), palette.Grip, model)
	model.PrimaryPart = bellBase
	cylinder("Bell", Vector3.new(0.15, 0.26, 0.26),
		CFrame.new(0.8, 0.08, 0) * CFrame.Angles(0, 0, math.pi / 2), palette.Hub, model,
		Enum.Material.Metal, 0.5)
	local lamp = part("Lamp", Vector3.new(0.34, 0.2, 0.18), CFrame.new(-0.85, 0.02, -0.05),
		palette.Grip, model)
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

-- Installs only non-engine dressing. Safe to call more than once.
function CartUpgrades.installAll(cart: Model)
	CartUpgrades.attachCargo(cart)
	CartUpgrades.attachBumperGuard(cart)
	CartUpgrades.attachHandleGear(cart)
end

return CartUpgrades
