--!nonstrict
--[[
	TouchControls  (v0.3)
	On-screen controls for phones/tablets, built entirely in code.

	  left half   : steering joystick (x axis only)
	  right side  : PUSH (throttle), BRAKE, DRIFT
	  top right   : RESET

	It writes into the shared InputRelay module, which CartDrive reads — so the
	driving script has no idea whether input came from a keyboard, a pad or a
	thumb. The buttons also answer MouseButton1, so they can be tested in Studio
	by playing with the device emulator.
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local shared = ReplicatedStorage:WaitForChild("CartGame")
local CartConfig = require(shared:WaitForChild("CartConfig"))
local InputRelay = require(shared:WaitForChild("InputRelay"))

if not CartConfig.Features.TouchControls then
	return
end
if not UserInputService.TouchEnabled then
	return
end

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local COL = {
	base = Color3.fromRGB(16, 18, 24),
	ink = Color3.fromRGB(240, 244, 250),
	accent = Color3.fromRGB(226, 58, 62),
	drift = Color3.fromRGB(232, 150, 40),
	muted = Color3.fromRGB(74, 80, 92),
}
local FONT = Enum.Font.GothamBold

local gui = Instance.new("ScreenGui")
gui.Name = "CartTouch"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.DisplayOrder = 5
gui.Parent = playerGui

local function round(frame)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(1, 0)
	c.Parent = frame
	return frame
end

-- ── steering joystick ───────────────────────────────────────────────────────
local STICK_RADIUS = 78

local stickBase = round(Instance.new("Frame"))
stickBase.Name = "SteerBase"
stickBase.AnchorPoint = Vector2.new(0, 1)
stickBase.Position = UDim2.new(0, 26, 1, -26)
stickBase.Size = UDim2.fromOffset(STICK_RADIUS * 2, STICK_RADIUS * 2)
stickBase.BackgroundColor3 = COL.base
stickBase.BackgroundTransparency = 0.55
stickBase.BorderSizePixel = 0
stickBase.Parent = gui

local stickKnob = round(Instance.new("Frame"))
stickKnob.Name = "Knob"
stickKnob.AnchorPoint = Vector2.new(0.5, 0.5)
stickKnob.Position = UDim2.new(0.5, 0, 0.5, 0)
stickKnob.Size = UDim2.fromOffset(64, 64)
stickKnob.BackgroundColor3 = COL.ink
stickKnob.BackgroundTransparency = 0.3
stickKnob.BorderSizePixel = 0
stickKnob.Parent = stickBase

local stickTouch = nil

local function baseCenter(): Vector2
	return stickBase.AbsolutePosition + stickBase.AbsoluteSize * 0.5
end

local function updateStick(pos: Vector2)
	local delta = pos - baseCenter()
	local clamped = delta
	if delta.Magnitude > STICK_RADIUS then
		clamped = delta.Unit * STICK_RADIUS
	end
	stickKnob.Position = UDim2.new(0.5, clamped.X, 0.5, clamped.Y)
	InputRelay.steer = math.clamp(clamped.X / STICK_RADIUS, -1, 1)
	InputRelay.active = true
end

local function insideStick(pos: Vector2): boolean
	local ap = stickBase.AbsolutePosition
	local as = stickBase.AbsoluteSize
	return pos.X >= ap.X and pos.X <= ap.X + as.X and pos.Y >= ap.Y and pos.Y <= ap.Y + as.Y
end

UserInputService.InputBegan:Connect(function(inputObj, processed)
	if processed or (inputObj.UserInputType ~= Enum.UserInputType.Touch and inputObj.UserInputType ~= Enum.UserInputType.MouseButton1) then
		return
	end
	if not stickTouch and insideStick(Vector2.new(inputObj.Position.X, inputObj.Position.Y)) then
		stickTouch = inputObj
		updateStick(Vector2.new(inputObj.Position.X, inputObj.Position.Y))
	end
end)

UserInputService.InputChanged:Connect(function(inputObj)
	if inputObj == stickTouch then
		updateStick(Vector2.new(inputObj.Position.X, inputObj.Position.Y))
	end
end)

-- Release: forget the touch, zero the steer and recentre the knob.
-- (Without this the last deflection steered the cart forever.)
UserInputService.InputEnded:Connect(function(inputObj)
	if inputObj == stickTouch then
		stickTouch = nil
		stickKnob.Position = UDim2.new(0.5, 0, 0.5, 0)
		InputRelay.steer = 0
	end
end)

-- ── buttons ─────────────────────────────────────────────────────────────────
-- analog PUSH: how high on the button the finger lands sets throttle depth
local pushStrength = 0.65

local function makeButton(name, text, size, position, color): () -> boolean
	local btn = round(Instance.new("TextButton"))
	btn.Name = name
	btn.AnchorPoint = Vector2.new(1, 1)
	btn.Position = position
	btn.Size = UDim2.fromOffset(size, size)
	btn.BackgroundColor3 = color
	btn.BackgroundTransparency = 0.38
	btn.BorderSizePixel = 0
	btn.AutoButtonColor = false
	btn.Font = FONT
	btn.TextSize = math.floor(size * 0.23)
	btn.TextColor3 = COL.ink
	btn.Text = text
	btn.Parent = gui

	local heldBy = nil

	local function press(inputObj)
		heldBy = inputObj
		btn.BackgroundTransparency = 0.08
		InputRelay.active = true
		if name == "Push" and inputObj.Position then
			local ap = btn.AbsolutePosition
			local asize = btn.AbsoluteSize
			if asize.Y > 1 then
				local fracY = math.clamp((inputObj.Position.Y - ap.Y) / asize.Y, 0, 1)
				pushStrength = 0.45 + 0.55 * (1 - fracY)
			end
		end
	end

	local function release()
		heldBy = nil
		btn.BackgroundTransparency = 0.38
		if name == "Push" then
			pushStrength = 0.65
		end
	end

	btn.InputBegan:Connect(function(inputObj)
		if inputObj.UserInputType == Enum.UserInputType.Touch
			or inputObj.UserInputType == Enum.UserInputType.MouseButton1 then
			press(inputObj)
		end
	end)

	-- release on the exact input that pressed it, wherever the finger slides
	UserInputService.InputEnded:Connect(function(inputObj)
		if inputObj == heldBy then
			release()
		end
	end)

	return {
		isHeld = function(): boolean
			return heldBy ~= nil
		end,
		release = release,
	}
end

local pushHeld = makeButton("Push", "PUSH", 116, UDim2.new(1, -26, 1, -26), COL.accent)
local brakeHeld = makeButton("Brake", "BRAKE", 82, UDim2.new(1, -152, 1, -26), COL.muted)
local driftHeld = makeButton("Drift", "DRIFT", 82, UDim2.new(1, -26, 1, -152), COL.drift)

-- RESET is a one-shot, so it gets its own small button
do
	local btn = round(Instance.new("TextButton"))
	btn.Name = "Reset"
	btn.AnchorPoint = Vector2.new(0, 0)
	btn.Position = UDim2.new(0, 18, 0, 16)
	btn.Size = UDim2.fromOffset(66, 66)
	btn.BackgroundColor3 = COL.muted
	btn.BackgroundTransparency = 0.4
	btn.BorderSizePixel = 0
	btn.AutoButtonColor = false
	btn.Font = FONT
	btn.TextSize = 13
	btn.TextColor3 = COL.ink
	btn.Text = "RESET"
	btn.Parent = gui

	btn.InputBegan:Connect(function(inputObj)
		if inputObj.UserInputType == Enum.UserInputType.Touch
			or inputObj.UserInputType == Enum.UserInputType.MouseButton1 then
			InputRelay.resetRequest = true
			btn.BackgroundTransparency = 0.1
			task.delay(0.12, function()
				btn.BackgroundTransparency = 0.4
			end)
		end
	end)
end

-- ── fail-safe release ───────────────────────────────────────────────────────
-- Roblox does not reliably deliver InputEnded when a window loses focus or a
-- touch is cancelled. Do not leave the last held control driving after that.
local function clearTouchInput()
	stickTouch = nil
	stickKnob.Position = UDim2.new(0.5, 0, 0.5, 0)
	pushHeld.release()
	brakeHeld.release()
	driftHeld.release()
	InputRelay.steer = 0
	InputRelay.throttle = 0
	InputRelay.brake = 0
	InputRelay.drift = false
	InputRelay.active = false
end

UserInputService.WindowFocusReleased:Connect(clearTouchInput)

-- ── pump the relay every frame ──────────────────────────────────────────────
RunService.RenderStepped:Connect(function()
	InputRelay.throttle = pushHeld.isHeld() and pushStrength or 0
	InputRelay.brake = brakeHeld.isHeld() and 1 or 0
	InputRelay.drift = driftHeld.isHeld()
	if not stickTouch then
		InputRelay.steer = 0
	end
	InputRelay.active = stickTouch ~= nil
		or InputRelay.throttle > 0 or InputRelay.brake > 0 or InputRelay.drift
end)
