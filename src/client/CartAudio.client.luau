--!nonstrict
--[[
	CartAudio
	Sound design for the cart you are driving, built from CartConfig.Audio:

	  roll   looped bed, pitch + volume track speed
	  drift  looped screech, comes up with slip
	  land   one-shot thud, pitch scales with impact
	  score  one-shot blip on every banked trick

	IMPORTANT — the IDs in CartConfig.Audio are stock rbxasset placeholders. Each
	sound is load-checked at startup and dropped if it never loads, so a wrong ID
	costs you silence and one warning line, never a broken game. Swap in your own
	uploads and the whole thing works unchanged.

	The loop beds (Roll/Drift/Wind/Impact/Bell) are created by the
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
local metaRemote = nil

local sounds = {}
local ready = false
local boundCart = nil
local muted = false
local prevVy = 0
local prevGrounded = true
local lastPopupId = 0
local lastImpactId = 0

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
		if sounds.bell and sounds.bell.Parent then
			sounds.bell.Volume = A.Bell.Volume * masterVol()
			sounds.bell.PlaybackSpeed = A.Bell.PitchMin
			sounds.bell:Play()
		end
		local remote = metaRemote or ReplicatedStorage:FindFirstChild("CartMeta")
		if remote then
			remote:FireServer({ kind = "bell" })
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
		if not loaded and s.Parent then
			warn("[CartAudio] could not load " .. tostring(cfg.Id) .. " - sound disabled")
			s:Destroy()
		end
	end)

	return s
end

local function stopSound(sound)
	if not sound then
		return
	end
	pcall(function()
		if sound.Parent and sound.Playing then
			sound:Stop()
		end
	end)
end

local function unbind()
	for _name, sound in pairs(sounds) do
		stopSound(sound)
		-- Destroy only sounds THIS client created; replicated beds belong to
		-- the cart and are cleaned up with the cart itself.
		local replicated = false
		pcall(function()
			replicated = sound.Parent ~= nil and sound:GetAttribute("ReplicatedAudio") == true
		end)
		if sound and sound.Parent and not replicated then
			pcall(function()
				sound:Destroy()
			end)
		end
	end
	table.clear(sounds)
	ready = false
	boundCart = nil
	prevVy = 0
	prevGrounded = true
	lastPopupId = 0
	lastImpactId = 0
end

local function bindTo(cart: Model)
	local chassis = cart.PrimaryPart
	if not chassis then
		return
	end
	unbind()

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
	adoptOrMake("wind", "Wind", A.Wind, true)
	adoptOrMake("impact", "Impact", A.Impact, false)
	adoptOrMake("bell", "Bell", A.Bell, false)
	sounds.land = makeSound("Land", chassis, A.Land, false)
	sounds.score = makeSound("Score", chassis, A.Score, false)

	ready = true
	boundCart = cart
end

local function setLoop(sound, on: boolean, volume: number, pitch: number)
	if not sound or not sound.Parent then
		return
	end
	if on and volume > 0.01 and masterVol() > 0 then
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
	if not sound or not sound.Parent or masterVol() <= 0 then
		return
	end
	sound.Volume = volume * masterVol()
	sound.PlaybackSpeed = pitch
	sound:Play()
end

local function lerp(a: number, b: number, t: number): number
	return a + (b - a) * t
end

-- Other players' carts do not have a DriveState on this client. Drive their
-- replicated beds from replicated motion; impact/bell one-shots arrive through
-- CartMeta events. The local owner keeps the precise mix below; skipping that
-- cart here prevents two copies of the same loops.
local remoteCarts = {}

local function clearRemoteCart(cart: Model)
	local state = remoteCarts[cart]
	if not state then
		return
	end
	remoteCarts[cart] = nil
	for _, key in ipairs({ "roll", "drift", "wind", "impact", "bell" }) do
		stopSound(state[key])
	end
end

cartsFolder.ChildRemoved:Connect(clearRemoteCart)

local function getRemoteState(cart: Model)
	local state = remoteCarts[cart]
	if state then
		return state
	end
	local chassis = cart.PrimaryPart
	if not chassis then
		return nil
	end
	state = {
		chassis = chassis,
		roll = chassis:FindFirstChild("Roll"),
		drift = chassis:FindFirstChild("Drift"),
		wind = chassis:FindFirstChild("Wind"),
		impact = chassis:FindFirstChild("Impact"),
		bell = chassis:FindFirstChild("Bell"),
	}
	remoteCarts[cart] = state
	return state
end

task.spawn(function()
	metaRemote = ReplicatedStorage:WaitForChild("CartMeta", 15)
	if not metaRemote then
		return
	end
	metaRemote.OnClientEvent:Connect(function(payload)
		if type(payload) ~= "table"
			or (payload.kind ~= "impact" and payload.kind ~= "bell")
			or type(payload.ownerUserId) ~= "number"
			or payload.ownerUserId == player.UserId then
			return -- the owner already played its immediate local feedback
		end
		for _, cart in ipairs(cartsFolder:GetChildren()) do
			if cart:IsA("Model") and cart:GetAttribute("OwnerUserId") == payload.ownerUserId then
				local state = getRemoteState(cart)
				if state and payload.kind == "impact" then
					local strength = math.clamp(tonumber(payload.strength) or 0.5, 0.1, 1)
					playOnce(state.impact, A.Impact.Volume * strength,
						lerp(A.Impact.PitchMax, A.Impact.PitchMin, strength))
				elseif state and payload.kind == "bell" then
					playOnce(state.bell, A.Bell.Volume, A.Bell.PitchMin)
				end
				break
			end
		end
	end)
end)

RunService.RenderStepped:Connect(function()
	-- Clean up carts that vanished without a ChildRemoved notification.
	for cart in pairs(remoteCarts) do
		if not cart.Parent or cart:GetAttribute("OwnerUserId") == player.UserId then
			clearRemoteCart(cart)
		end
	end

	for _, cart in ipairs(cartsFolder:GetChildren()) do
		if cart:IsA("Model") and cart:GetAttribute("OwnerUserId") ~= player.UserId then
			local state = getRemoteState(cart)
			local chassis = state and state.chassis
			if state and chassis and chassis.Parent then
				local vel = chassis.AssemblyLinearVelocity
				local speed = vel.Magnitude
				local rollT = math.clamp((speed - A.Roll.MinSpeed)
					/ math.max(A.Roll.MaxSpeed - A.Roll.MinSpeed, 0.01), 0, 1)
				local airFactor = math.abs(vel.Y) < 45 and 1 or 0.25
				setLoop(state.roll, true, A.Roll.Volume * rollT ^ 0.7 * airFactor,
					lerp(A.Roll.PitchMin, A.Roll.PitchMax, rollT))

				local localVel = chassis.CFrame.Rotation:Inverse() * vel
				local fwdSpeed = -localVel.Z
				local latSpeed = localVel.X
				local slip = 0
				if speed > 4 then
					slip = math.atan2(latSpeed, math.max(math.abs(fwdSpeed), 0.001))
				end
				local slipT = math.clamp((math.abs(slip) - 0.14) / 0.5, 0, 1)
					* math.clamp(speed / 40, 0, 1)
				setLoop(state.drift, true, A.Drift.Volume * slipT,
					lerp(A.Drift.PitchMin, A.Drift.PitchMax, slipT))

				if A.Wind then
					local windT = math.clamp((speed - A.Wind.MinSpeed)
						/ math.max(A.Wind.MaxSpeed - A.Wind.MinSpeed, 0.01), 0, 1)
					setLoop(state.wind, true, A.Wind.Volume * windT ^ 1.2,
						lerp(A.Wind.PitchMin, A.Wind.PitchMax, windT))
				end

			elseif state then
				clearRemoteCart(cart)
			end
		end
	end
end)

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
		elseif not own and boundCart then
			unbind()
		end
		task.wait(1)
	end
end)

-- ── per-frame mix ───────────────────────────────────────────────────────────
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
