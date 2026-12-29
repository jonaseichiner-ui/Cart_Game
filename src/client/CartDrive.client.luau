--!nonstrict
--[[
	CartDrive  (v2 — LocalScript, runs only for the owner of the cart)

	THE DRIVING MODEL
	  input        -> throttle / brake / steer / drift
	  forces       -> VectorForce in the cart's LOCAL space:
	                    -Z  forward thrust + drag
	                     X  lateral grip (this is what makes it slide / drift)
	                     Y  downforce (keeps it planted over ramps)
	  orientation  -> AlignOrientation whose target is built from a ground
	                  raycast normal (so it sits flush on slopes) plus body-roll
	                  and pitch lean. Its Responsiveness IS the drift feel:
	                  low = the body lags the steering input = slide.

	No Humanoid, no VehicleSeat, no wheel friction. One rigid body + 3 forces is
	the most predictable way to get a shopping cart to drift.

	NEW IN v2
	  * drift / airtime scoring with a combo multiplier and floating popups
	  * air steering, landing wobble, speed + impact camera shake
	  * R to reset the cart, with a soft reset (keeps your score)
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local player = Players.LocalPlayer
local shared = ReplicatedStorage:WaitForChild("CartGame")
local CartConfig = require(shared:WaitForChild("CartConfig"))
local P = CartConfig.Physics
local S = CartConfig.Scoring
local F = CartConfig.Features

local InputRelay = require(shared:WaitForChild("InputRelay"))
local CartUpgrades = require(shared:WaitForChild("CartUpgrades"))

local CharacterCoupling = require(script.Parent:WaitForChild("CharacterCoupling"))
local DriveState = require(script.Parent:WaitForChild("DriveState"))

local cartsFolder = workspace:WaitForChild("Carts")

-- ── Input ────────────────────────────────────────────────────────────────────
local input = { throttle = 0, brake = 0, steer = 0, drift = false, boost = false }

local function readGamepad(): (number, number, boolean)
	local steer, throttle, drift = 0, 0, false
	for _, pad in ipairs(UserInputService:GetConnectedGamepads()) do
		for _, obj in ipairs(UserInputService:GetGamepadState(pad)) do
			if obj.KeyCode == Enum.KeyCode.Thumbstick1 then
				steer = steer + obj.Position.X
				throttle = throttle - obj.Position.Y
			end
		end
	end
	if UserInputService:IsGamepadButtonDown(Enum.UserInputType.Gamepad1, Enum.KeyCode.ButtonA)
		or UserInputService:IsGamepadButtonDown(Enum.UserInputType.Gamepad1, Enum.KeyCode.ButtonR2) then
		throttle = math.max(throttle, 1)
	end
	if UserInputService:IsGamepadButtonDown(Enum.UserInputType.Gamepad1, Enum.KeyCode.ButtonB)
		or UserInputService:IsGamepadButtonDown(Enum.UserInputType.Gamepad1, Enum.KeyCode.ButtonL2) then
		throttle = math.min(throttle, -1)
	end
	drift = UserInputService:IsGamepadButtonDown(Enum.UserInputType.Gamepad1, Enum.KeyCode.ButtonL1)
	return steer, math.clamp(throttle, -1, 1), drift
end

local function isDown(key: Enum.KeyCode): boolean
	return UserInputService:IsKeyDown(key)
end

local function readInput()
	-- Typing in chat / a TextBox must not drive the cart: IsKeyDown polling
	-- ignores the usual game-processed flag, so check focus explicitly.
	if UserInputService:GetFocusedTextBox() then
		input.throttle = 0
		input.brake = 0
		input.steer = 0
		input.drift = false
		input.boost = false
		return
	end
	input.throttle = (isDown(Enum.KeyCode.W) or isDown(Enum.KeyCode.Up)) and 1 or 0
	input.brake = (isDown(Enum.KeyCode.S) or isDown(Enum.KeyCode.Down)) and 1 or 0
	input.steer = ((isDown(Enum.KeyCode.D) or isDown(Enum.KeyCode.Right)) and 1 or 0)
		- ((isDown(Enum.KeyCode.A) or isDown(Enum.KeyCode.Left)) and 1 or 0)
	input.drift = isDown(Enum.KeyCode.LeftShift) or isDown(Enum.KeyCode.Q) or isDown(Enum.KeyCode.Space)

	local gSteer, gThrottle, gDrift = readGamepad()
	if math.abs(gSteer) > 0.15 then
		input.steer = gSteer
	end
	if gThrottle > 0.1 then
		input.throttle = gThrottle
	elseif gThrottle < -0.1 then
		input.brake = -gThrottle
	end
	if gDrift then
		input.drift = true
	end

	input.boost = isDown(F.BoostKey)
		or UserInputService:IsGamepadButtonDown(Enum.UserInputType.Gamepad1, Enum.KeyCode.ButtonY)

	-- touch controls write into InputRelay; keyboard/pad always wins by max()
	if InputRelay.active then
		if math.abs(InputRelay.steer) > 0.02 then
			input.steer = InputRelay.steer
		end
		input.throttle = math.max(input.throttle, InputRelay.throttle)
		input.brake = math.max(input.brake, InputRelay.brake)
		if InputRelay.drift then
			input.drift = true
		end
		if InputRelay.boost then
			input.boost = true
		end
	end
end

-- ── Shared state (read by CharacterCoupling, the HUDs, the camera) ───────────
local driveState = {
	speed = 0,
	slip = 0,
	drifting = false,
	airborne = false,
	hang = false,
	grounded = true,
	throttle = 0,
	steer = 0,
	yaw = 0,
	up = Vector3.yAxis,
	roll = 0,
	pitch = 0,
	shake = 0,
	wobble = 0,

	-- afterburner
	heat = 0,
	boosting = false,
	overheated = false,
	hasBoost = false,
	boostHeld = false,
	thrusters = false,

	-- scoring
	score = 0,
	bestScore = 0,
	multiplier = 1,
	driftScore = 0,
	driftCombo = 0,
	comboTimer = 0,
	airScore = 0,
	airTime = 0,
	popup = { text = "", id = 0 },
	popupId = 0,

	cart = nil,
}
DriveState.state = driveState
_G.CartDriveState = driveState -- debug mirror (command bar)

local function popup(text: string)
	driveState.popupId = driveState.popupId + 1
	driveState.popup = { text = text, id = driveState.popupId }
end

-- ── Bind to a cart ───────────────────────────────────────────────────────────
local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude
rayParams.IgnoreWater = true

local activeCart: Model? = nil
local chassis: BasePart? = nil
local homeCF: CFrame? = nil
local connections = {}
local coupling = nil

local function disconnectAll()
	for _, c in ipairs(connections) do
		c:Disconnect()
	end
	table.clear(connections)
end

local function unbind()
	disconnectAll()
	if coupling then
		coupling:destroy()
		coupling = nil
	end
	if chassis then
		for _, name in ipairs({ "DriveForce", "DriveAlign" }) do
			local inst = chassis:FindFirstChild(name)
			if inst then
				inst:Destroy()
			end
		end
	end
	if activeCart then
		CartUpgrades.forget(activeCart)
	end
	activeCart = nil
	chassis = nil
	driveState.cart = nil
end

local function probeGround(chassisPart: BasePart, up: Vector3): (Vector3, boolean)
	rayParams.FilterDescendantsInstances = { chassisPart.Parent }
	local hit = workspace:Raycast(chassisPart.Position, -up * (chassisPart.Size.Y * 0.5 + 0.85), rayParams)
	-- Accept surfaces the cart is already aligned with (loop undersides
	-- included): test against current up, not world Y.
	if hit and hit.Normal:Dot(up) > 0.15 then
		return hit.Normal, true
	end
	return up, false
end

local function resetCart()
	local cart = activeCart
	local chassisPart = chassis
	if not cart or not chassisPart then
		return
	end
	local target = homeCF
	local pads = workspace:FindFirstChild("CartSpawns")
	if pads then
		-- Own slot only, ordered like the server's padCFrames (by X).
		local padList = {}
		for _, pad in ipairs(pads:GetChildren()) do
			if pad:IsA("BasePart") then
				padList[#padList + 1] = pad
			end
		end
		table.sort(padList, function(a, b)
			return a.Position.X < b.Position.X
		end)
		local slot = cart:GetAttribute("SpawnSlot") or 1
		local pad = padList[slot] or padList[1]
		if pad then
			target = CFrame.new(pad.Position.X, pad.Position.Y + pad.Size.Y * 0.5, pad.Position.Z)
		end
	end
	if not target then
		return
	end
	chassisPart.AssemblyLinearVelocity = Vector3.zero
	chassisPart.AssemblyAngularVelocity = Vector3.zero
	chassisPart.CFrame = target * CFrame.new(0, CartConfig.Rig.RideHeight * (CartConfig.Rig.Scale or 1), 0)
	driveState.yaw = math.atan2(-target.LookVector.X, -target.LookVector.Z)
	driveState.roll = 0
	driveState.pitch = 0
	driveState.drifting = false
	driveState.driftScore = 0
	driveState.driftCombo = 0
	driveState.comboTimer = 0
	driveState.airScore = 0
	driveState.airTime = 0
	popup("RESET")
end

local function bind(cart: Model)
	unbind()

	local primary = cart.PrimaryPart
	if not primary then
		return
	end
	activeCart = cart
	chassis = primary
	driveState.cart = cart
	homeCF = primary.CFrame * CFrame.new(0, -CartConfig.Rig.RideHeight * (CartConfig.Rig.Scale or 1), 0)

	local thrustAtt = primary:FindFirstChild("Thrust")
	if not thrustAtt then
		thrustAtt = Instance.new("Attachment")
		thrustAtt.Name = "Thrust"
		thrustAtt.Parent = primary
	end

	local vf = Instance.new("VectorForce")
	vf.Name = "DriveForce"
	vf.Attachment0 = thrustAtt
	vf.RelativeTo = Enum.ActuatorRelativeTo.Attachment0
	vf.ApplyAtCenterOfMass = true
	vf.Force = Vector3.zero
	vf.Parent = primary

	local align = Instance.new("AlignOrientation")
	align.Name = "DriveAlign"
	align.Mode = Enum.OrientationAlignmentMode.OneAttachment
	align.Attachment0 = thrustAtt
	align.MaxTorque = P.MaxTorque
	align.MaxAngularVelocity = math.huge
	align.RigidityEnabled = false
	align.Responsiveness = P.YawResponsiveness
	align.Parent = primary

	do
		local look = primary.CFrame.LookVector
		driveState.yaw = math.atan2(-look.X, -look.Z)
		driveState.up = Vector3.yAxis
		driveState.roll = 0
		driveState.pitch = 0
	end

	coupling = CharacterCoupling.new(player, cart, driveState)
	CartUpgrades.ensureFlames(cart)
	driveState.hasBoost = CartUpgrades.hasAfterburner(cart)

	local wasGrounded = true
	local prevVy = 0

	local heartbeat = RunService.Heartbeat:Connect(function(rawDt)
		local dt = math.min(rawDt, 1 / 30)
		readInput()

		local vel = primary.AssemblyLinearVelocity
		local mass = math.max(primary.AssemblyMass, 1)

		-- ── Ground ────────────────────────────────────────────────────────
		local normal, grounded = probeGround(primary, driveState.up)
		driveState.up = driveState.up:Lerp(normal, math.clamp(dt * P.GroundNormalRate, 0, 1)).Unit
		local up = driveState.up

		-- ── Local axes ────────────────────────────────────────────────────
		local heading = CFrame.Angles(0, driveState.yaw, 0) * Vector3.new(0, 0, -1)
		local flatFwd = heading - up * heading:Dot(up)
		if flatFwd.Magnitude < 1e-4 then
			flatFwd = Vector3.new(0, 0, -1)
		end
		flatFwd = flatFwd.Unit
		local rightDir = flatFwd:Cross(up).Unit

		local fwdSpeed = vel:Dot(flatFwd)
		local latSpeed = vel:Dot(rightDir)
		local speed = vel.Magnitude

		-- ── Steering ──────────────────────────────────────────────────────
		local speedAuth = math.clamp(speed / P.SteerFullSpeed, P.SteerAuthFloor, 1)
		local dirSign = (fwdSpeed < -2) and -1 or 1
		local steerRate = P.SteerRate * speedAuth * (driveState.drifting and P.DriftSteerMul or 1)
		if grounded then
			driveState.yaw = driveState.yaw - input.steer * steerRate * dt * dirSign
		else
			-- a little yaw authority in the air: you can line up your landing
			driveState.yaw = driveState.yaw - input.steer * P.SteerRate * P.AirSteerMul * dt
		end
		driveState.yaw = (driveState.yaw + math.pi) % (2 * math.pi) - math.pi

		-- ── Drift state ───────────────────────────────────────────────────
		local slip = 0
		if speed > 4 then
			slip = math.asin(math.clamp(latSpeed / speed, -1, 1))
		end
		local absSlip = math.abs(slip)
		if grounded then
			if not driveState.drifting and absSlip > P.DriftEnterSlip and speed > P.DriftMinSpeed then
				driveState.drifting = true
			elseif driveState.drifting and (absSlip < P.DriftExitSlip or speed < P.DriftMinSpeed * 0.55) then
				driveState.drifting = false
			end
			if input.drift and speed > P.DriftMinSpeed then
				driveState.drifting = true
			end
		else
			driveState.drifting = false
		end

		-- ── Forces ────────────────────────────────────────────────────────
		-- mountable upgrades -> a local-space accel vector + a speed-cap bonus
		local extraAccel, boostCap = CartUpgrades.step(cart, dt, {
			boost = input.boost,
			drifting = driveState.drifting,
			slip = slip,
			speed = speed,
			fwdSpeed = fwdSpeed,
			throttle = input.throttle,
			grounded = grounded,
		})
		CartUpgrades.updateFlames(cart, dt)

		local thrustAccel = 0
		if grounded then
			if input.throttle > 0 and fwdSpeed < P.MaxSpeed + boostCap then
				thrustAccel = P.Accel * input.throttle
			end
			if input.brake > 0 then
				if fwdSpeed > 1 then
					thrustAccel = thrustAccel - P.Brake * input.brake
				elseif fwdSpeed > -P.ReverseMaxSpeed then
					thrustAccel = thrustAccel - P.Accel * 0.55 * input.brake
				end
			end
		end

		local dragAccel = -fwdSpeed * P.CoastDrag
		if input.throttle < 0.05 and input.brake < 0.05 then
			dragAccel = dragAccel * 1.7
		end
		if grounded and math.abs(fwdSpeed) > 0.5 then
			dragAccel = dragAccel - (fwdSpeed > 0 and 1 or -1) * P.RollingFriction
		end

		local grip = P.GripLat
		if not grounded then
			grip = P.GripLatAir
		elseif driveState.drifting then
			grip = P.GripLatDrift
		end
		local latAccel = -latSpeed * grip

		local downforce = driveState.drifting and P.DownforceDrift or P.Downforce

		vf.Force = Vector3.new(
			latAccel * mass,
			-downforce * mass,
			-(thrustAccel + dragAccel) * mass
		) + extraAccel * mass

		-- ── Orientation target (flush with the slope + lean + wobble) ─────
		driveState.wobble = driveState.wobble * math.exp(-P.LandingWobbleDecay * dt)
		local wobbleAngle = driveState.wobble * math.sin(os.clock() * 21)

		local rollTarget = math.clamp(-latSpeed * P.LeanRollGain, -P.LeanRollMax, P.LeanRollMax)
		local pitchTarget = math.clamp(thrustAccel * P.LeanPitchGain, -P.LeanPitchMax, P.LeanPitchMax)
		local k = math.clamp(dt * P.LeanSmooth, 0, 1)
		driveState.roll = driveState.roll + (rollTarget - driveState.roll) * k
		driveState.pitch = driveState.pitch + (pitchTarget - driveState.pitch) * k

		align.CFrame = CFrame.fromMatrix(primary.Position, rightDir, up)
			* CFrame.Angles(driveState.pitch + wobbleAngle * 0.6, 0, driveState.roll + wobbleAngle)

		if not grounded then
			align.Responsiveness = P.YawResponsivenessAir
		elseif driveState.drifting then
			align.Responsiveness = P.YawResponsivenessDrift
		else
			align.Responsiveness = P.YawResponsiveness
		end

		-- ── Landing ───────────────────────────────────────────────────────
		if grounded and not wasGrounded then
			local impact = math.abs(prevVy)
			if impact > 30 then
				driveState.wobble = math.clamp(impact / 320, 0.02, 0.3)
				if F.CameraShake then
					driveState.shake = math.clamp(impact / 130, 0, 1)
				end
			end
		end
		wasGrounded = grounded
		prevVy = vel.Y

		-- ── Scoring ───────────────────────────────────────────────────────
		if F.Scoring then
			local scoring = false
			if driveState.drifting and speed > P.DriftMinSpeed and absSlip > P.DriftEnterSlip * 0.5 then
				local gain = S.DriftPointsPerSecond
					* math.clamp(speed / P.MaxSpeed, 0, 1.2)
					* math.clamp(absSlip / 0.55, 0.15, 1.25)
					* driveState.multiplier
					* dt
				driveState.driftScore = driveState.driftScore + gain
				driveState.comboTimer = S.ComboWindow
				scoring = true
			end

			if not grounded and speed > 30 then
				driveState.airTime = driveState.airTime + dt
				driveState.airScore = driveState.airScore
					+ S.AirPointsPerSecond * math.clamp(driveState.airTime / 1.2, 0.25, 1.6) * dt
				scoring = true
			elseif grounded and driveState.airScore > 0 then
				-- landed
				local banked = math.floor(driveState.airScore)
				if banked > 120 then
					driveState.score = driveState.score + banked
					popup(string.format("AIR +%d", banked))
					driveState.multiplier = math.min(driveState.multiplier + S.ComboStep * 0.5, S.ComboMax)
				end
				driveState.airScore = 0
				driveState.airTime = 0
			end

			if not scoring and driveState.driftScore > 0 then
				driveState.comboTimer = driveState.comboTimer - dt
				if driveState.comboTimer <= 0 then
					local banked = math.floor(driveState.driftScore)
					if banked >= S.BankThreshold then
						driveState.score = driveState.score + banked
						driveState.driftCombo = driveState.driftCombo + 1
						driveState.multiplier = math.min(driveState.multiplier + S.ComboStep, S.ComboMax)
						popup(string.format("DRIFT +%d", banked))
					end
					driveState.driftScore = 0
				end
			end

			-- decay the multiplier if you stop doing anything stupid
			if not scoring and driveState.comboTimer <= 0 then
				driveState.driftCombo = 0
				driveState.multiplier = math.max(1, driveState.multiplier - dt * 0.6)
			end

			if driveState.score > driveState.bestScore then
				driveState.bestScore = driveState.score
			end
		end

		-- ── Publish state ─────────────────────────────────────────────────
		driveState.speed = speed
		driveState.slip = slip
		driveState.grounded = grounded
		driveState.airborne = not grounded
		driveState.hang = speed > P.AirSpeedForHang
		driveState.throttle = input.throttle
		driveState.steer = input.steer

		local boostStatus = CartUpgrades.status(cart)
		driveState.heat = boostStatus.heat
		driveState.boosting = boostStatus.active
		driveState.overheated = boostStatus.locked > 0
		driveState.hasBoost = CartUpgrades.hasAfterburner(cart)
		driveState.boostHeld = input.boost
		driveState.thrusters = boostStatus.thrusters == true

		if InputRelay.resetRequest then
			InputRelay.resetRequest = false
			resetCart()
		end
	end)

	table.insert(connections, heartbeat)
end

-- ── Find / follow our cart ───────────────────────────────────────────────────
local function tryBind()
	if activeCart and activeCart.Parent and activeCart.PrimaryPart then
		return
	end
	for _, cart in ipairs(cartsFolder:GetChildren()) do
		if cart:IsA("Model") and cart:GetAttribute("OwnerUserId") == player.UserId and cart.PrimaryPart then
			bind(cart)
			return
		end
	end
end

task.spawn(function()
	while true do
		tryBind()
		local cart = activeCart
		if cart and (not cart.Parent or not cart.PrimaryPart) then
			unbind()
		end
		task.wait(0.5)
	end
end)

cartsFolder.ChildAdded:Connect(function()
	task.delay(0.2, tryBind)
end)

-- ── Reset key ────────────────────────────────────────────────────────────────
UserInputService.InputBegan:Connect(function(inputObj, processed)
	if processed then
		return
	end
	if inputObj.KeyCode == F.ResetKey then
		resetCart()
	end
end)

-- ── Camera: FOV with speed + impact shake ────────────────────────────────────
RunService:BindToRenderStep("CartCamera", Enum.RenderPriority.Camera.Value + 1, function(dt)
	local cam = workspace.CurrentCamera
	if not cam then
		return
	end

	local t = math.clamp((driveState.speed - 25) / 70, 0, 1)
	local targetFov = 70 + 13 * t + (driveState.boosting and 7 or 0)
	cam.FieldOfView = cam.FieldOfView + (targetFov - cam.FieldOfView) * math.clamp(dt * 4, 0, 1)

	if driveState.shake > 0.002 then
		local s = driveState.shake
		local now = os.clock() * 45
		cam.CFrame = cam.CFrame
			* CFrame.new(math.sin(now) * 0.22 * s, math.cos(now * 1.37) * 0.18 * s, 0)
			* CFrame.Angles(0, 0, math.sin(now * 0.71) * 0.012 * s)
		driveState.shake = driveState.shake * math.exp(-6 * dt)
	else
		driveState.shake = 0
	end
end)
