--!nonstrict
--[[
	ScoreHud
	The game-facing HUD: total score, combo multiplier, a live drift meter and
	floating "+points" popups. All of it is built in code — no GUI assets, no
	explorer digging. Reads CartDrive's state through the shared DriveState module.

	Purely cosmetic: if this script is missing the game still plays.
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local CartConfig = require(ReplicatedStorage:WaitForChild("CartGame"):WaitForChild("CartConfig"))
local DriveState = require(script.Parent:WaitForChild("DriveState"))
local S = CartConfig.Scoring

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local FONT = Enum.Font.GothamBlack
local INK = Color3.fromRGB(255, 255, 255)
local ACCENT = Color3.fromRGB(255, 92, 96)
local DIM = Color3.fromRGB(180, 186, 196)

local gui = Instance.new("ScreenGui")
gui.Name = "CartHud"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
gui.Parent = playerGui

-- ── Score ────────────────────────────────────────────────────────────────────
local scoreLabel = Instance.new("TextLabel")
scoreLabel.Name = "Score"
scoreLabel.AnchorPoint = Vector2.new(0.5, 0)
scoreLabel.Position = UDim2.new(0.5, 0, 0, 10)
scoreLabel.Size = UDim2.new(0, 420, 0, 64)
scoreLabel.BackgroundTransparency = 1
scoreLabel.Font = FONT
scoreLabel.TextSize = 54
scoreLabel.TextColor3 = INK
scoreLabel.TextStrokeTransparency = 0.45
scoreLabel.TextStrokeColor3 = Color3.fromRGB(0, 0, 0)
scoreLabel.Text = "0"
scoreLabel.Parent = gui

local scoreShadow = scoreLabel:Clone()
scoreShadow.Name = "ScoreShadow"
scoreShadow.TextColor3 = Color3.fromRGB(0, 0, 0)
scoreShadow.TextTransparency = 0.55
scoreShadow.TextStrokeTransparency = 1
scoreShadow.ZIndex = scoreLabel.ZIndex - 1
scoreShadow.Position = UDim2.new(0.5, 2, 0, 14)
scoreShadow.Parent = gui

-- ── Multiplier pill ──────────────────────────────────────────────────────────
local multiPill = Instance.new("TextLabel")
multiPill.Name = "Multiplier"
multiPill.AnchorPoint = Vector2.new(0.5, 0)
multiPill.Position = UDim2.new(0.5, 0, 0, 74)
multiPill.Size = UDim2.new(0, 96, 0, 30)
multiPill.BackgroundColor3 = ACCENT
multiPill.BackgroundTransparency = 0.15
multiPill.BorderSizePixel = 0
multiPill.Font = FONT
multiPill.TextSize = 20
multiPill.TextColor3 = INK
multiPill.Text = "x1.0"
multiPill.Visible = false
multiPill.Parent = gui
local pillCorner = Instance.new("UICorner")
pillCorner.CornerRadius = UDim.new(0, 15)
pillCorner.Parent = multiPill

-- ── Live drift meter ─────────────────────────────────────────────────────────
local meterBg = Instance.new("Frame")
meterBg.Name = "DriftMeterBg"
meterBg.AnchorPoint = Vector2.new(0.5, 0)
meterBg.Position = UDim2.new(0.5, 0, 0, 110)
meterBg.Size = UDim2.new(0, 240, 0, 8)
meterBg.BackgroundColor3 = Color3.fromRGB(0, 0, 0)
meterBg.BackgroundTransparency = 0.55
meterBg.BorderSizePixel = 0
meterBg.Parent = gui
local meterCorner = Instance.new("UICorner")
meterCorner.CornerRadius = UDim.new(1, 0)
meterCorner.Parent = meterBg

local meterFill = Instance.new("Frame")
meterFill.Name = "Fill"
meterFill.Size = UDim2.new(0, 0, 1, 0)
meterFill.BackgroundColor3 = ACCENT
meterFill.BorderSizePixel = 0
meterFill.Parent = meterBg

-- ── Boost heat bar ──────────────────────────────────────────────────────────
local heatBg = Instance.new("Frame")
heatBg.Name = "HeatMeterBg"
heatBg.AnchorPoint = Vector2.new(0.5, 0)
heatBg.Position = UDim2.new(0.5, 0, 0, 126)
heatBg.Size = UDim2.new(0, 240, 0, 6)
heatBg.BackgroundColor3 = Color3.fromRGB(0, 0, 0)
heatBg.BackgroundTransparency = 0.55
heatBg.BorderSizePixel = 0
heatBg.Visible = false
heatBg.Parent = gui
local heatCorner = Instance.new("UICorner")
heatCorner.CornerRadius = UDim.new(1, 0)
heatCorner.Parent = heatBg

local heatFill = Instance.new("Frame")
heatFill.Name = "Fill"
heatFill.Size = UDim2.new(0, 0, 1, 0)
heatFill.BackgroundColor3 = Color3.fromRGB(80, 190, 255)
heatFill.BorderSizePixel = 0
heatFill.Parent = heatBg

local boostLabel = Instance.new("TextLabel")
boostLabel.Name = "BoostLabel"
boostLabel.AnchorPoint = Vector2.new(0.5, 0)
boostLabel.Position = UDim2.new(0.5, 0, 0, 134)
boostLabel.Size = UDim2.new(0, 240, 0, 16)
boostLabel.BackgroundTransparency = 1
boostLabel.Font = Enum.Font.GothamBold
boostLabel.TextSize = 12
boostLabel.TextColor3 = Color3.fromRGB(80, 190, 255)
boostLabel.Text = ""
boostLabel.Visible = false
boostLabel.Parent = gui

-- ── Popups ───────────────────────────────────────────────────────────────────
local popupLayer = Instance.new("Frame")
popupLayer.Name = "Popups"
popupLayer.AnchorPoint = Vector2.new(0.5, 1)
popupLayer.Position = UDim2.new(0.5, 0, 0.52, 0)
popupLayer.Size = UDim2.new(0, 400, 0, 10)
popupLayer.BackgroundTransparency = 1
popupLayer.Parent = gui

local function spawnPopup(text: string)
	local label = Instance.new("TextLabel")
	label.AnchorPoint = Vector2.new(0.5, 1)
	label.Position = UDim2.new(0.5, math.random(-40, 40), 0, 0)
	label.Size = UDim2.new(0, 360, 0, 46)
	label.BackgroundTransparency = 1
	label.Font = FONT
	label.TextSize = 34
	label.TextColor3 = INK
	label.TextStrokeTransparency = 0.4
	label.TextStrokeColor3 = Color3.fromRGB(0, 0, 0)
	label.Text = text
	label.Parent = popupLayer

	local tween = TweenService:Create(label, TweenInfo.new(1.0, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Position = label.Position + UDim2.new(0, 0, 0, -110),
		TextTransparency = 1,
		TextStrokeTransparency = 1,
	})
	tween:Play()
	task.delay(1.05, function()
		label:Destroy()
	end)
end

-- ── Controls hint ────────────────────────────────────────────────────────────
local hint = Instance.new("TextLabel")
hint.Name = "Hint"
hint.AnchorPoint = Vector2.new(0, 1)
hint.Position = UDim2.new(0, 16, 1, -14)
hint.Size = UDim2.new(0, 620, 0, 22)
hint.BackgroundTransparency = 1
hint.Font = Enum.Font.GothamMedium
hint.TextSize = 15
hint.TextColor3 = DIM
hint.TextXAlignment = Enum.TextXAlignment.Left
hint.Text = "W push  ·  A D steer  ·  SHIFT drift  ·  E boost  ·  R reset  ·  F3 debug"
hint.Parent = gui

-- ── Update loop ──────────────────────────────────────────────────────────────
local shownScore = 0
local lastPopupId = 0
local lastText = ""

RunService.RenderStepped:Connect(function(dt)
	local d = DriveState.state or _G.CartDriveState
	if not d then
		return
	end

	shownScore = shownScore + (d.score - shownScore) * math.clamp(dt * 9, 0, 1)
	local text = string.format("%d", math.floor(shownScore + 0.5))
	if text ~= lastText then
		lastText = text
		scoreLabel.Text = text
		scoreShadow.Text = text
	end

	-- multiplier
	if d.multiplier > 1.02 then
		multiPill.Visible = true
		multiPill.Text = string.format("x%.1f", d.multiplier)
		multiPill.BackgroundColor3 = ACCENT:Lerp(Color3.fromRGB(255, 200, 80), math.clamp((d.multiplier - 1) / 4, 0, 1))
		if d.driftCombo > 1 then
			multiPill.Text = string.format("x%.1f  ·  %d chain", d.multiplier, d.driftCombo)
		end
	else
		multiPill.Visible = false
	end

	-- drift meter
	local fill = math.clamp((d.driftScore or 0) / S.BankThreshold, 0, 1)
	meterFill.Size = UDim2.new(fill, 0, 1, 0)
	meterFill.BackgroundColor3 = ACCENT:Lerp(Color3.fromRGB(255, 236, 120), fill)
	meterBg.Visible = true

	-- boost heat
	if d.hasBoost then
		heatBg.Visible = true
		boostLabel.Visible = true
		local heat = math.clamp((d.heat or 0) / 100, 0, 1)
		heatFill.Size = UDim2.new(heat, 0, 1, 0)
		if d.overheated then
			heatFill.BackgroundColor3 = Color3.fromRGB(255, 70, 70)
			boostLabel.Text = "OVERHEAT"
			boostLabel.TextColor3 = Color3.fromRGB(255, 90, 90)
		elseif d.boosting then
			heatFill.BackgroundColor3 = Color3.fromRGB(255, 220, 120)
			boostLabel.Text = "AFTERBURNER"
			boostLabel.TextColor3 = Color3.fromRGB(255, 220, 120)
		else
			heatFill.BackgroundColor3 = Color3.fromRGB(80, 190, 255):Lerp(Color3.fromRGB(255, 130, 60), heat)
			boostLabel.Text = "BOOST READY"
			boostLabel.TextColor3 = Color3.fromRGB(120, 150, 180)
		end
	else
		heatBg.Visible = false
		boostLabel.Visible = false
	end

	-- popups
	if d.popup and d.popup.id ~= lastPopupId then
		lastPopupId = d.popup.id
		if d.popup.text ~= "" then
			spawnPopup(d.popup.text)
		end
	end

	if d.multiplier >= S.ComboMax - 0.01 then
		meterFill.BackgroundColor3 = Color3.fromRGB(255, 236, 120)
	end
end)
