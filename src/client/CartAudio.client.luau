--!nonstrict
--[[
	CartAudio  (v0.4)
	Sound design for the cart you are driving, built from CartConfig.Audio:

	  roll   looped bed, pitch + volume track speed
	  drift  looped screech, comes up with slip
	  boost  looped roar, pitch climbs with afterburner heat
	  land   one-shot thud, pitch scales with impact
	  score  one-shot blip on every banked trick

	IMPORTANT — the IDs in CartConfig.Audio are stock rbxasset placeholders. Each
	sound is load-checked at startup and dropped if it never loads, so a wrong ID
	costs you silence and one warning line, never a broken game. Swap in your own
	uploads and the whole thing works unchanged.

	v0.7: the loop beds (Roll/Drift/Boost/Wind/Impact/Bell) are created by the
	server on each cart so they spatialise for OTHER players too; this script
	finds and drives them, falling back to local sounds on carts built without
	them. Land/Score stay owner-local (they are feedback for your own tricks).
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local CartConfig = require(ReplicatedStorage:WaitForChild("CartGame"):WaitForChild("CartConfig"))
local DriveState = require(script.Parent:WaitForChild("DriveState"))
local A = CartConfig.Audio

if not A.Enabled then
	return
end

local player = Players.LocalPlayer
local cartsFolder = workspace:WaitForChild("Carts")

local sounds = {}
local ready = false
local boundCart = nil
local muted = false

local function masterVol(): number
	return A.MasterVolume * (muted and 0 or 1)
end

-- M mutes everything; a game that cannot be muted is a rude game
UserInputService.InputBegan:Connect(function(input: InputObject, processed: boolean)
	if processed then
		return
	end
	if input.KeyCode == Enum.KeyCode.M then
		muted = not muted
		local st = DriveState.state
		if st then
			st.muted = muted
		end
		print("[CartAudio] " .. (muted and "muted" or "unmuted"))
	elseif input.KeyCode == Enum.KeyCode.H then
		-- bell on the handle gear (Mount_Handle)
		if sounds.bell then
			sounds.bell.Volume = A.Bell.Volume * masterVol()
			sounds.bell.PlaybackSpeed = A.Bell.PitchMin
			sounds.bell:Play()
		end
	end
end)

local function makeSound(name: string, parent: Instance, cfg: any, looped: boolean)
	if not cfg or not cfg.Id or cfg.Id == "" then
		return nil
	end
	local s = Instance.new("Sound")
	s.Name = name
	s.SoundId = cfg.Id
	s.Volume = 0
	s.Looped = looped
	s.RollOffMode = Enum.RollOffMode.InverseTapered
	s.RollOffMinDistance = 14
	s.RollOffMaxDistance = 170
	s.Parent = parent

	-- load watchdog: an ID that never loads is removed instead of leaving a
	-- silent Sound in the hierarchy
	local loaded = false
	s.Loaded:Connect(function()
		loaded = true
	end)
	task.spawn(function()
		local waited = 0
		while not loaded and s.Parent and waited < 4 do
			task.wait(0.2)
			waited = waited + 0.2
		end
		if not loaded then
			warn("[CartAudio] could not load " .. tostring(cfg.Id) .. " - sound disabled")
			s:Destroy()
		end
	end)

	return s
end

local function bindTo(cart: Model)
	local chassis = cart.PrimaryPart
	if not chassis then
		return
	end
	-- destroy only sounds THIS client created; server-created (replicated)
	-- sounds are adopted so other players hear the same cart.
	for name, s in pairs(sounds) do
		if s and s.Parent and not s:GetAttribute("ReplicatedAudio") then
			pcall(function()
				s:Destroy()
			end)
		end
	end
	table.clear(sounds)

	local function adoptOrMake(key, instName, cfg, looped)
		local existing = chassis:FindFirstChild(instName)
		if existing and existing:IsA("Sound") then
			sounds[key] = existing
		else
			sounds[key] = makeSound(instName, chassis, cfg, looped)
		end
	end
	adoptOrMake("roll", "Roll", A.Roll, true)
	adoptOrMake("drift", "Drift", A.Drift, true)
	adoptOrMake("boost", "Boost", A.Boost, true)
	adoptOrMake("wind", "Wind", A.Wind, true)
	adoptOrMake("impact", "Impact", A.Impact, false)
	adoptOrMake("bell", "Bell", A.Bell, false)
	sounds.land = makeSound("Land", chassis, A.Land, false)
	sounds.score = makeSound("Score", chassis, A.Score, false)

	ready = true
	boundCart = cart
end

local function lerp(a: number, b: number, t: number): number
	return a + (b - a) * t
end

local function setLoop(sound, on: boolean, volume: number, pitch: number)
	if not sound then
		return
	end
	if volume > 0.01 then
		sound.Volume = volume * masterVol()
		sound.PlaybackSpeed = pitch
		if not sound.Playing then
			sound:Play()
		end
	elseif sound.Playing then
		sound:Stop()
	end
end

local function playOnce(sound, volume: number, pitch: number)
	if not sound then
		return
	end
	sound.Volume = volume * masterVol()
	sound.PlaybackSpeed = pitch
	sound:Play()
end

-- ── bind / rebind ───────────────────────────────────────────────────────────
task.spawn(function()
	while true do
		local own
		for _, cart in ipairs(cartsFolder:GetChildren()) do
			if cart:IsA("Model") and cart:GetAttribute("OwnerUserId") == player.UserId and cart.PrimaryPart then
				own = cart
				break
			end
		end
		-- Rebind only when the cart itself changes. (Keying off a sound's Parent
		-- looped forever when a sound failed to load and was destroyed.)
		if own and boundCart ~= own then
			bindTo(own)
		end
		task.wait(1)
	end
end)

-- ── per-frame mix ───────────────────────────────────────────────────────────
local prevVy = 0
local prevGrounded = true
local lastPopupId = 0
local lastImpactId = 0

RunService.RenderStepped:Connect(function(dt)
	local d = DriveState.state or _G.CartDriveState
	if not ready or not d or not d.cart then
		return
	end
	local chassis = d.cart.PrimaryPart
	if not chassis then
		return
	end
	local vel = chassis.AssemblyLinearVelocity

	-- rolling bed
	local speed = d.speed or 0
	local rollT = math.clamp((speed - A.Roll.MinSpeed) / (A.Roll.MaxSpeed - A.Roll.MinSpeed), 0, 1)
	local rollVol = A.Roll.Volume * (rollT ^ 0.7)
	local grounded = d.grounded ~= false
	if not grounded then
		rollVol = rollVol * 0.25
	end
	setLoop(sounds.roll, true, rollVol, lerp(A.Roll.PitchMin, A.Roll.PitchMax, rollT))

	-- drift screech
	local slip = math.abs(d.slip or 0)
	local slipT = math.clamp((slip - 0.14) / 0.5, 0, 1) * math.clamp(speed / 40, 0, 1)
	setLoop(sounds.drift, true, A.Drift.Volume * slipT, lerp(A.Drift.PitchMin, A.Drift.PitchMax, slipT))

	-- afterburner roar
	if d.boosting then
		local heatT = math.clamp((d.heat or 0) / 100, 0, 1)
		setLoop(sounds.boost, true, A.Boost.Volume, lerp(A.Boost.PitchMin, A.Boost.PitchMax, heatT))
	else
		setLoop(sounds.boost, false, 0, 1)
	end

	-- landing thud
	if grounded and not prevGrounded then
		local impact = math.abs(prevVy)
		if impact > 26 then
			local t = math.clamp(impact / 110, 0.1, 1)
			playOnce(sounds.land, A.Land.Volume * t, lerp(A.Land.PitchMin, A.Land.PitchMax, 1 - t))
		end
	end
	prevGrounded = grounded
	prevVy = vel.Y

	-- wind layer at high speed
	if A.Wind then
		local windT = math.clamp((speed - A.Wind.MinSpeed) / (A.Wind.MaxSpeed - A.Wind.MinSpeed), 0, 1)
		setLoop(sounds.wind, true, A.Wind.Volume * windT ^ 1.2,
			lerp(A.Wind.PitchMin, A.Wind.PitchMax, windT))
	end

	-- collision clatter (CartDrive sets impactId/impactStrength on Touched)
	local impactId = d.impactId or 0
	if impactId ~= lastImpactId then
		lastImpactId = impactId
		if sounds.impact and impactId > 0 then
			local strength = math.clamp(d.impactStrength or 0.5, 0.1, 1)
			playOnce(sounds.impact, A.Impact.Volume * strength,
				lerp(A.Impact.PitchMax, A.Impact.PitchMin, strength))
		end
	end

	-- score blip: pitch climbs a ladder with multiplier/chain (was random)
	if d.popup and d.popup.id ~= lastPopupId then
		lastPopupId = d.popup.id
		if d.popup.text ~= "" and d.popup.text ~= "RESET" then
			local ladder = 1 + ((d.multiplier or 1) - 1) * 0.11 + (d.driftCombo or 0) * 0.04
			if string.sub(d.popup.text, 1, 4) == "LOOP" then
				ladder = ladder * 1.25
			end
			playOnce(sounds.score, A.Score.Volume,
				math.clamp(ladder * A.Score.PitchMin, A.Score.PitchMin, A.Score.PitchMax + 0.4))
		end
	end
end)
