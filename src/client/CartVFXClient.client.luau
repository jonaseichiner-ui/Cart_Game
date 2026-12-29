--!nonstrict
--[[
	CartVFXClient
	Builds and drives the smoke / trail / dust for EVERY cart on the client, from
	the replicated physics. Cheap: one emitter pair per cart plus a trail, and the
	update is a handful of dot products per frame.

	If you ever run 30+ carts, gate this behind a distance check to the camera.
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local shared = ReplicatedStorage:WaitForChild("CartGame")
local CartVFX = require(shared:WaitForChild("CartVFX"))
local CartWheels = require(shared:WaitForChild("CartWheels"))

local cartsFolder = workspace:WaitForChild("Carts")
local localPlayer = Players.LocalPlayer

local tracked = {}

local function track(cart: Instance)
	if not cart:IsA("Model") or tracked[cart] then
		return
	end
	if not cart.PrimaryPart then
		cart:WaitForChild("Chassis", 10)
	end
	CartVFX.build(cart)
	CartWheels.build(cart)
	tracked[cart] = true
end

local function untrack(cart: Instance)
	if tracked[cart] then
		CartVFX.forget(cart)
		CartWheels.forget(cart)
		tracked[cart] = nil
	end
end

for _, cart in ipairs(cartsFolder:GetChildren()) do
	task.spawn(track, cart)
end

cartsFolder.ChildAdded:Connect(function(cart)
	task.spawn(track, cart)
end)
cartsFolder.ChildRemoved:Connect(untrack)

-- Impact events are server-replicated so every non-owner client gets the same
-- burst without relying on a client-written attribute arriving first.
task.spawn(function()
	local metaRemote = ReplicatedStorage:WaitForChild("CartMeta", 15)
	if not metaRemote then
		return
	end
	metaRemote.OnClientEvent:Connect(function(payload)
		if type(payload) ~= "table" or payload.kind ~= "impact"
			or type(payload.ownerUserId) ~= "number"
			or payload.ownerUserId == localPlayer.UserId then
			return
		end
		for _, cart in ipairs(cartsFolder:GetChildren()) do
			if cart:IsA("Model") and cart:GetAttribute("OwnerUserId") == payload.ownerUserId then
				CartVFX.impact(cart, tonumber(payload.strength) or 0.5, tonumber(payload.impactId))
				break
			end
		end
	end)
end)

local VFX_MAX_DISTANCE = 400 -- studs from the camera; beyond this, skip the per-frame work
local WHEELS_MAX_DISTANCE = 220 -- distant carts keep their last wheel pose (invisible)

RunService.RenderStepped:Connect(function(dt)
	local cam = workspace.CurrentCamera
	local camPos = cam and cam.CFrame.Position
	for cart in pairs(tracked) do
		if cart.Parent then
			local chassis = cart.PrimaryPart
			local dist = (camPos and chassis) and (chassis.Position - camPos).Magnitude or 0
			if not camPos or not chassis or dist <= VFX_MAX_DISTANCE then
				CartVFX.update(cart, dt)
				if not camPos or dist <= WHEELS_MAX_DISTANCE then
					CartWheels.update(cart, dt)
				end
			end
		else
			untrack(cart)
		end
	end
end)
