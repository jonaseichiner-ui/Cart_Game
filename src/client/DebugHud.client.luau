--!nonstrict
--[[
	DebugHud
	Live tuning readout. Press F3 to show/hide.

	Watch these while you tune CartConfig:
	  SPD     - if you can't reach MaxSpeed, Accel is too low / CoastDrag too high
	  SLIP    - the drift signal. >0.30 rad = the auto-drift kicks in
	  GRIP    - current lateral grip; lower = sloppier slides
	  PHASE   - Push / Hang, i.e. whether the pusher's feet are on the ground
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local CartConfig = require(ReplicatedStorage:WaitForChild("CartGame"):WaitForChild("CartConfig"))
local DriveState = require(script.Parent:WaitForChild("DriveState"))

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local gui = Instance.new("ScreenGui")
gui.Name = "CartDebug"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.Parent = playerGui

local label = Instance.new("TextLabel")
label.Name = "Readout"
label.BackgroundTransparency = 0.35
label.BackgroundColor3 = Color3.fromRGB(12, 14, 18)
label.BorderSizePixel = 0
label.Position = UDim2.new(0, 12, 0, 12)
label.Size = UDim2.new(0, 280, 0, 190)
label.Font = Enum.Font.Code
label.TextSize = 15
label.TextColor3 = Color3.fromRGB(120, 255, 190)
label.TextXAlignment = Enum.TextXAlignment.Left
label.TextYAlignment = Enum.TextYAlignment.Top
label.Text = ""
label.Parent = gui

-- The config chooses the default; F3 remains available to players and tuners.
local visible = CartConfig.Debug
label.Visible = visible
UserInputService.InputBegan:Connect(function(inputObj, processed)
	if processed then
		return
	end
	if inputObj.KeyCode == Enum.KeyCode.F3 then
		visible = not visible
		label.Visible = visible
	end
end)

local P = CartConfig.Physics

RunService.RenderStepped:Connect(function()
	if not visible then
		return -- hidden: don't format text every frame
	end
	local d = DriveState.state or _G.CartDriveState
	if not d then
		label.Text = "waiting for cart..."
		return
	end
	local grip = d.drifting and P.GripLatDrift or P.GripLat
	if not d.grounded then
		grip = P.GripLatAir
	end
	label.Text = string.format(
		"SPD    %5.1f / %d  YAW %5.2f\nSLIP   %5.2f rad  DRIFT %s\nGRIP   %.1f  GROUND %s\nPHASE  %s  CONTACT %s\nHANDS  L %.1f  R %.1f\nPUSH   %.2f  STEER %.2f\nANIM   %s  x%.2f\nCOUPLE %.1f studs",
		d.speed or 0,
		P.MaxSpeed,
		d.yawRate or 0,
		d.slip or 0,
		tostring(d.drifting),
		grip,
		tostring(d.grounded),
		tostring(d.couplePhase or "?"),
		d.gripEngaged and "YES" or "NO",
		d.gripLeft or 0,
		d.gripRight or 0,
		d.pushEffort or 0,
		d.steer or 0,
		tostring(d.animationState or "?"),
		d.animationSpeed or 0,
		d.coupleDistance or 0
	)
end)
