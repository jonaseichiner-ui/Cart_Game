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

-- responsive scale: fixed-pixel layout shrinks on small screens (v0.7)
local uiScale = Instance.new("UIScale")
uiScale.Parent = gui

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

local bestLabel = Instance.new("TextLabel")
bestLabel.Name = "Best"
bestLabel.AnchorPoint = Vector2.new(0.5, 0)
bestLabel.Position = UDim2.new(0.5, 0, 0, 72)
bestLabel.Size = UDim2.new(0, 300, 0, 20)
bestLabel.BackgroundTransparency = 1
bestLabel.Font = Enum.Font.GothamBold
bestLabel.TextSize = 15
bestLabel.TextColor3 = DIM
bestLabel.TextStrokeTransparency = 0.5
bestLabel.TextStrokeColor3 = Color3.fromRGB(0, 0, 0)
bestLabel.Text = ""
bestLabel.Visible = false
bestLabel.Parent = gui

local mutedLabel = Instance.new("TextLabel")
mutedLabel.Name = "Muted"
mutedLabel.AnchorPoint = Vector2.new(1, 1)
mutedLabel.Position = UDim2.new(1, -16, 1, -42)
mutedLabel.Size = UDim2.new(0, 180, 0, 20)
mutedLabel.BackgroundTransparency = 1
mutedLabel.Font = Enum.Font.GothamBold
mutedLabel.TextSize = 14
mutedLabel.TextColor3 = ACCENT
mutedLabel.TextXAlignment = Enum.TextXAlignment.Right
mutedLabel.Text = "MUTED (M)"
mutedLabel.Visible = false
mutedLabel.Parent = gui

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

-- combo window timer (the draining window before a drift banks) (v0.7)
local timerBg = Instance.new("Frame")
timerBg.Name = "ComboTimerBg"
timerBg.AnchorPoint = Vector2.new(0.5, 0)
timerBg.Position = UDim2.new(0.5, 0, 0, 108)
timerBg.Size = UDim2.new(0, 170, 0, 5)
timerBg.BackgroundColor3 = Color3.fromRGB(0, 0, 0)
timerBg.BackgroundTransparency = 0.55
timerBg.BorderSizePixel = 0
timerBg.Visible = false
timerBg.Parent = gui
local timerCorner = Instance.new("UICorner")
timerCorner.CornerRadius = UDim.new(1, 0)
timerCorner.Parent = timerBg
local timerFill = Instance.new("Frame")
timerFill.Name = "Fill"
timerFill.Size = UDim2.new(1, 0, 1, 0)
timerFill.BackgroundColor3 = Color3.fromRGB(255, 236, 120)
timerFill.BorderSizePixel = 0
timerFill.Parent = timerBg

-- slip indicator: cart heading vs velocity direction, top-down (v0.7)
local slipBox = Instance.new("Frame")
slipBox.Name = "SlipIndicator"
slipBox.AnchorPoint = Vector2.new(0.5, 0)
slipBox.Position = UDim2.new(0.5, 200, 0, 104)
slipBox.Size = UDim2.new(0, 78, 0, 46)
slipBox.BackgroundColor3 = Color3.fromRGB(0, 0, 0)
slipBox.BackgroundTransparency = 0.45
slipBox.BorderSizePixel = 0
slipBox.Parent = gui
local slipCorner = Instance.new("UICorner")
slipCorner.CornerRadius = UDim.new(0, 8)
slipCorner.Parent = slipBox
local function slipArrow(name, color)
	local lbl = Instance.new("TextLabel")
	lbl.Name = name
	lbl.AnchorPoint = Vector2.new(0.5, 0.5)
	lbl.Position = UDim2.new(0.5, 0, 0.5, 0)
	lbl.Size = UDim2.new(0, 40, 0, 30)
	lbl.BackgroundTransparency = 1
	lbl.Font = FONT
	lbl.TextSize = 22
	lbl.TextColor3 = color
	lbl.Text = "▲"
	lbl.Parent = slipBox
	return lbl
end
local velArrow = slipArrow("VelArrow", ACCENT)
local cartArrow = slipArrow("CartArrow", INK)

-- ── Live drift meter ─────────────────────────────────────────────────────────
local meterBg = Instance.new("Frame")
meterBg.Name = "DriftMeterBg"
meterBg.AnchorPoint = Vector2.new(0.5, 0)
meterBg.Position = UDim2.new(0.5, 0, 0, 118)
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
heatBg.Position = UDim2.new(0.5, 0, 0, 134)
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
boostLabel.Position = UDim2.new(0.5, 0, 0, 142)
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
hint.Text = "W push  ·  A D steer  ·  SHIFT drift  ·  E boost  ·  R reset  ·  G theme  ·  T shake  ·  M mute"
hint.Parent = gui

-- ── session toggles: T camera shake, G cart theme (v0.7) ───────────────────
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local metaRemoteHud = nil
task.spawn(function()
	metaRemoteHud = ReplicatedStorage:WaitForChild("CartMeta", 15)
end)

local THEME_CYCLE = { "Neon", "MallCop", "Classic" }
local function applyThemeLocal(cart, themeName)
	local palettes = CartConfig.Rig.Themes or {}
	local current = cart:GetAttribute("Theme") or "Classic"
	local source = palettes[current] or palettes.Classic
	local target = palettes[themeName]
	if not source or not target then
		return
	end
	for _, d in ipairs(cart:GetDescendants()) do
		if d:IsA("BasePart") then
			for key, sourceColor in pairs(source) do
				if d.Color == sourceColor and target[key] then
					d.Color = target[key]
					break
				end
			end
		end
	end
	cart:SetAttribute("Theme", themeName)
end

UserInputService.InputBegan:Connect(function(inputObj, processed)
	if processed then
		return
	end
	local d = DriveState.state or _G.CartDriveState
	if inputObj.KeyCode == Enum.KeyCode.T then
		if d then
			d.cameraShakeEnabled = not (d.cameraShakeEnabled ~= false)
			spawnPopup(d.cameraShakeEnabled and "SHAKE ON" or "SHAKE OFF")
		end
	elseif inputObj.KeyCode == CartConfig.Features.ThemeKey then
		if d and d.cart then
			local current = d.cart:GetAttribute("Theme") or "Classic"
			local idx = 0
			for i, name in ipairs(THEME_CYCLE) do
				if name == current then
					idx = i
				end
			end
			local nextTheme = THEME_CYCLE[(idx % #THEME_CYCLE) + 1]
			applyThemeLocal(d.cart, nextTheme)
			spawnPopup("THEME " .. string.upper(nextTheme))
			if metaRemoteHud then
				metaRemoteHud:FireServer({ kind = "theme", theme = nextTheme })
			end
		end
	end
end)

-- ── Update loop ──────────────────────────────────────────────────────────────
local shownScore = 0
local lastPopupId = 0
local lastText = ""
local lastBestText = ""

RunService.RenderStepped:Connect(function(dt)
	local d = DriveState.state or _G.CartDriveState
	if not d then
		return
	end

	-- responsive scale for this screen
	do
		local absSize = gui.AbsoluteSize
		if absSize.X > 40 and absSize.Y > 40 then
			uiScale.Scale = math.clamp(math.min(absSize.X / 900, absSize.Y / 520), 0.55, 1.05)
		end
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

	-- best score + mute state
	local bestText = (d.bestScore or 0) > 0 and ("BEST " .. tostring(math.floor(d.bestScore))) or ""
	if bestText ~= lastBestText then
		lastBestText = bestText
		bestLabel.Text = bestText
		bestLabel.Visible = bestText ~= ""
	end
	mutedLabel.Visible = d.muted == true

	-- combo timer + slip indicator
	if (d.driftScore or 0) > 0 then
		timerBg.Visible = true
		timerFill.Size = UDim2.new(math.clamp((d.comboTimer or 0) / S.ComboWindow, 0, 1), 0, 1, 0)
	else
		timerBg.Visible = false
	end
	velArrow.Rotation = math.clamp(-math.deg(d.slip or 0) * 0.7, -55, 55)
	slipBox.Visible = math.abs(d.slip or 0) > 0.03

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
