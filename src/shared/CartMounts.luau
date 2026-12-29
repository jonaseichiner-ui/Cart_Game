--!nonstrict
--[[
	CartMounts
	The "we can bolt stuff on later" layer.

	Rig ships with these mount points on the chassis:
		Mount_Handle, Mount_Front, Mount_Left, Mount_Right, Mount_Top, Mount_Belt

	Attach a part or a whole model to one of them and it becomes part of the cart
	rigid body, without touching CartRig or the physics.

		CartMounts.attach(cart, "Mount_Top", myRocketPart)
		CartMounts.attach(cart, "Mount_Front", model, CFrame.new(0, 0.5, 0))
		CartMounts.addMount(cart, "Mount_Exhaust", CFrame.new(0, 0.3, 1.6))
]]

local CartMounts = {}

local function getChassis(cart: Model): BasePart?
	return cart.PrimaryPart or cart:FindFirstChild("Chassis")
end

local function normalizedMountName(mountName: string): string
	if string.sub(mountName, 1, 6) == "Mount_" then
		return mountName
	end
	return "Mount_" .. mountName
end

function CartMounts.getMount(cart: Model, mountName: string): Attachment?
	local chassis = getChassis(cart)
	if not chassis then
		return nil
	end
	local att = chassis:FindFirstChild(normalizedMountName(mountName))
	return (att and att:IsA("Attachment")) and att or nil
end

function CartMounts.addMount(cart: Model, mountName: string, localCF: CFrame): Attachment?
	local chassis = getChassis(cart)
	if not chassis then
		return nil
	end
	local name = normalizedMountName(mountName)
	local existing = chassis:FindFirstChild(name)
	if existing then
		return existing :: Attachment
	end
	local att = Instance.new("Attachment")
	att.Name = name
	att.CFrame = localCF
	att.Parent = chassis
	return att
end

local function weldPart(part: BasePart, chassis: BasePart)
	part.Anchored = false
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.Massless = true
	local w = Instance.new("WeldConstraint")
	w.Part0 = chassis
	w.Part1 = part
	w.Parent = part
end

-- Attaches `thing` (BasePart or Model) to a named mount point.
-- offset is applied in the mount's local space, AFTER the mount orientation.
function CartMounts.attach(cart: Model, mountName: string, thing: Instance, offset: CFrame?): boolean
	local chassis = getChassis(cart)
	local mount = CartMounts.getMount(cart, mountName)
	if not chassis or not mount then
		warn("[CartMounts] no mount point called", mountName, "on", cart:GetFullName())
		return false
	end

	local target = mount.WorldCFrame * (offset or CFrame.new())

	if thing:IsA("BasePart") then
		thing.CFrame = target * thing.CFrame.Rotation
		weldPart(thing, chassis)
		thing.Name = "Mounted_" .. normalizedMountName(mountName)
		thing.Parent = cart
	elseif thing:IsA("Model") then
		thing.Name = "Mounted_" .. normalizedMountName(mountName)
		local pivot = thing:GetPivot()
		thing:PivotTo(target * pivot.Rotation)
		for _, d in ipairs(thing:GetDescendants()) do
			if d:IsA("BasePart") then
				weldPart(d, chassis)
			end
		end
		thing.Parent = cart
	else
		warn("[CartMounts] can only attach a BasePart or Model")
		return false
	end

	local count = (cart:GetAttribute("MountCount") or 0) :: number
	cart:SetAttribute("MountCount", count + 1)
	return true
end

-- Removes everything attached to a mount point (keeps the attachment itself).
function CartMounts.clear(cart: Model, mountName: string)
	local mount = CartMounts.getMount(cart, mountName)
	if not mount then
		return
	end
	local destroyed = 0
	for _, child in ipairs(cart:GetChildren()) do
		if (child:IsA("BasePart") or child:IsA("Model")) and child.Name == "Mounted_" .. normalizedMountName(mountName) then
			child:Destroy()
			destroyed = destroyed + 1
		end
	end
	local count = (cart:GetAttribute("MountCount") or 0) :: number
	cart:SetAttribute("MountCount", math.max(count - destroyed, 0))
end

return CartMounts
