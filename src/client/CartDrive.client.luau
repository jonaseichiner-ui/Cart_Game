--!nonstrict
--[[
	CartDrive  (LocalScript, runs only for the owner of the cart)

	THE DRIVING MODEL
	  input        -> avatar pushing / braking / steering / drift effort
	  coupling     -> force-limited hand contacts and equal/opposite avatar reaction
	  environment  -> lateral grip, rolling drag, downforce, and BoostPad zones
	  orientation  -> ground-normal stabilization around the cart's actual heading

	The player is the actuator. CartDrive never integrates steering input into
	cart yaw and never applies a separate propulsion force to the chassis.

	Preserved systems: drift/air scoring, surface zones, landing wobble, camera
	shake, reset, and the existing pixel/voxel presentation.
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

local CharacterCoupling = require(script.Parent:WaitForChild("CharacterCoupling"))
local DriveState = require(script.Parent:WaitForChild("DriveState"))

local cartsFolder = workspace:WaitForChild("Carts")

local metaRemote = nil
task.spawn(function()
	metaRemote = ReplicatedStorage:WaitForChild("CartMeta", 15)
end)

-- ── Input ────────────────────────────────────────────────────────────────────
local input = { throttle = 0, brake = 0, steer = 0, drift = false }

local function readGamepad(): (number, number, boolean)
	local steer, throttle, drift = 0, 0, false
	for _, pad in ipairs(UserInputService:GetConnectedGamepads()) do
		for _, obj in ipairs(UserInputService:GetGamepadState(pad)) do
			if obj.KeyCode == Enum.KeyCode.Thumbstick1 then
				steer = steer + obj.Position.X
				throttle = throttle - obj.Position.Y
			end
		end
		-- buttons must be checked on the SAME pad the sticks came from;
		-- hard-coding Gamepad1 silently ignored pads 2-4.
		if UserInputService:IsGamepadButtonDown(pad, Enum.KeyCode.ButtonA)
			or UserInputService:IsGamepadButtonDown(pad, Enum.KeyCode.ButtonR2) then
			throttle = math.max(throttle, 1)
		end
		if UserInputService:IsGamepadButtonDown(pad, Enum.KeyCode.ButtonB)
			or UserInputService:IsGamepadButtonDown(pad, Enum.KeyCode.ButtonL2) then
			throttle = math.min(throttle, -1)
		end
		if UserInputService:IsGamepadButtonDown(pad, Enum.KeyCode.ButtonL1) then
			drift = true
		end
	end
	return steer, math.clamp(throttle, -1, 1), drift
end

local function isDown(key: Enum.KeyCode): boolean
	return UserInputService:IsKeyDown(key)
end

local function approach(cur, target, rate, dt)
	if rate <= 0 then
		return target
	end
	return cur + (target - cur) * math.clamp(dt * rate, 0, 1)
end

local function readInput(dt)
	dt = math.clamp(dt or 1 / 60, 1 / 240, 1 / 30)
	-- raw targets first (keyboard / pad / touch merged), then smoothed so a
	-- keyboard tap is a ramp instead of a step (v0.7)
	local tThrottle, tBrake, tSteer, tDrift = 0, 0, 0, false

	if not UserInputService:GetFocusedTextBox() then
		tThrottle = (isDown(Enum.KeyCode.W) or isDown(Enum.KeyCode.Up)) and 1 or 0
		tBrake = (isDown(Enum.KeyCode.S) or isDown(Enum.KeyCode.Down)) and 1 or 0
		tSteer = ((isDown(Enum.KeyCode.D) or isDown(Enum.KeyCode.Right)) and 1 or 0)
			- ((isDown(Enum.KeyCode.A) or isDown(Enum.KeyCode.Left)) and 1 or 0)
		tDrift = isDown(Enum.KeyCode.LeftShift) or isDown(Enum.KeyCode.Q) or isDown(Enum.KeyCode.Space)

		local gSteer, gThrottle, gDrift = readGamepad()
		if math.abs(gSteer) > 0.15 then
			tSteer = gSteer
		end
		if gThrottle > 0.1 then
			tThrottle = gThrottle
		elseif gThrottle < -0.1 then
			tBrake = -gThrottle
		end
		if gDrift then
			tDrift = true
		end

		-- touch controls write into InputRelay; keyboard/pad always wins by max()
		if InputRelay.active then
			if math.abs(InputRelay.steer) > 0.02 then
				tSteer = InputRelay.steer
			end
			tThrottle = math.max(tThrottle, InputRelay.throttle)
			tBrake = math.max(tBrake, InputRelay.brake)
			if InputRelay.drift then
				tDrift = true
			end
		end
	end

	input.steer = approach(input.steer, math.clamp(tSteer, -1, 1), P.InputRampSteer, dt)
	input.throttle = approach(input.throttle, tThrottle, P.InputRampPedal, dt)
	input.brake = approach(input.brake, tBrake, P.InputRampBrake, dt)
	-- pedals count as "pressed" once the ramp passes a small threshold
	if input.throttle < 0.03 then input.throttle = 0 end
	if input.brake < 0.03 then input.brake = 0 end
	input.drift = tDrift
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
	brake = 0,
	steer = 0,
	vy = 0,
	zone = "",
	surface = "",
	impactId = 0,
	impactStrength = 0,
	muted = false,
	cameraShakeEnabled = true,
	loopDone = 0,
	yaw = 0,
	yawRate = 0,
	up = Vector3.yAxis,
	roll = 0,
	pitch = 0,
	shake = 0,
	wobble = 0,

	-- physical avatar/cart interaction
	flatSpeed = 0,
	gripEngaged = false,
	gripLeft = 0,
	gripRight = 0,
	pushAccel = 0,
	pushEffort = 0,
	steerEffort = 0,
	couplePhase = "none",
	coupleDistance = 0,
	animationState = "none",
	animationSpeed = 0,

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
		for _, name in ipairs({ "EnvironmentForce", "StabilityAlign", "DriveForce", "DriveAlign" }) do
			local inst = chassis:FindFirstChild(name)
			if inst then
				inst:Destroy()
			end
		end
	end
	activeCart = nil
	chassis = nil
	homeCF = nil
	driveState.cart = nil
	driveState.speed = 0
	driveState.flatSpeed = 0
	driveState.slip = 0
	driveState.grounded = true
	driveState.airborne = false
	driveState.gripEngaged = false
	driveState.pushAccel = 0
	driveState.pushEffort = 0
	driveState.steerEffort = 0
	input.throttle = 0
	input.brake = 0
	input.steer = 0
	input.drift = false
end

local CORNER_OFFSETS = {
	Vector3.new(-0.38, 0, -0.38), Vector3.new(0.38, 0, -0.38),
	Vector3.new(-0.38, 0, 0.38), Vector3.new(0.38, 0, 0.38),
}

-- Ground probe (v0.7): centre ray plus four corner rays, averaged normal,
-- grounded when at least two corners (or the centre) agree. Also reports the
-- centre hit's material/instance for surface-aware driving.
local function probeGround(chassisPart: BasePart, up: Vector3): (Vector3, boolean, BasePart?, string)
	local exclusions = { chassisPart.Parent }
	if player.Character then
		table.insert(exclusions, player.Character)
	end
	rayParams.FilterDescendantsInstances = exclusions
	local rayLen = chassisPart.Size.Y * 0.5 + 0.85
	local cf = chassisPart.CFrame

	local centreHit = workspace:Raycast(chassisPart.Position, -up * rayLen, rayParams)
	local centreUp = centreHit and centreHit.Normal:Dot(up) > 0.15

	local sum = Vector3.zero
	local hits = 0
	for _, off in ipairs(CORNER_OFFSETS) do
		local origin = cf * Vector3.new(off.X * chassisPart.Size.X, -chassisPart.Size.Y * 0.5, off.Z * chassisPart.Size.Z)
		local hit = workspace:Raycast(origin, -up * rayLen, rayParams)
		if hit and hit.Normal:Dot(up) > 0.15 then
			sum = sum + hit.Normal
			hits = hits + 1
		end
	end

	if hits >= 2 then
		return sum.Unit, true,
			centreHit and centreHit.Instance or nil,
			centreHit and tostring(centreHit.Material) or ""
	end
	if centreUp and centreHit then
		return centreHit.Normal, true, centreHit.Instance, tostring(centreHit.Material)
	end
	return up, false, nil, ""
end

local zoneParams = OverlapParams.new()
zoneParams.MaxParts = 48
zoneParams.FilterType = Enum.RaycastFilterType.Exclude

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
	if coupling then
		coupling:reset()
	end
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

	local driveAtt = primary:FindFirstChild("DriveAnchor")
	if not driveAtt then
		driveAtt = Instance.new("Attachment")
		driveAtt.Name = "DriveAnchor"
		driveAtt.Parent = primary
	end

	local stabilityAtt = primary:FindFirstChild("StabilityAnchor")
	if not stabilityAtt then
		stabilityAtt = Instance.new("Attachment")
		stabilityAtt.Name = "StabilityAnchor"
		stabilityAtt.Parent = primary
	end
	stabilityAtt.Axis = Vector3.yAxis
	stabilityAtt.SecondaryAxis = Vector3.new(0, 0, -1)

	local vf = Instance.new("VectorForce")
	vf.Name = "EnvironmentForce"
	vf.Attachment0 = driveAtt
	vf.RelativeTo = Enum.ActuatorRelativeTo.Attachment0
	vf.ApplyAtCenterOfMass = true
	vf.Force = Vector3.zero
	vf.Parent = primary

	local align = Instance.new("AlignOrientation")
	align.Name = "StabilityAlign"
	align.Mode = Enum.OrientationAlignmentMode.OneAttachment
	align.Attachment0 = stabilityAtt
	align.PrimaryAxis = Vector3.yAxis
	align.SecondaryAxis = primary.CFrame.LookVector
	align.AlignType = Enum.AlignType.PrimaryAxisParallel
	align.MaxTorque = P.MaxTorque
	align.MaxAngularVelocity = math.huge
	align.RigidityEnabled = false
	align.Responsiveness = P.StabilityResponsiveness
	align.Parent = primary

	do
		local look = primary.CFrame.LookVector
		driveState.yaw = math.atan2(-look.X, -look.Z)
		driveState.up = Vector3.yAxis
		driveState.roll = 0
		driveState.pitch = 0
	end

	coupling = CharacterCoupling.new(player, cart, driveState)
	do
		local savedBest = player:GetAttribute("BestScore")
		if type(savedBest) == "number" and savedBest > driveState.bestScore then
			driveState.bestScore = savedBest
		end
	end

	local wasGrounded = true
	local prevVy = 0
	-- surface zones (BoostPad / OilSlick / GravelPatch / DeliveryPad)
	local zoneTimer = 0
	local zoneBoost = false
	local zoneDelivery = false
	local zoneGripMul = 1
	local zoneDragMul = 1
	zoneParams.FilterDescendantsInstances = { cart }
	-- loop detector + delivery cooldowns
	local loopPhiPrev = nil
	local loopAccum = 0
	local loopAway = 0
	local loopCooldownUntil = 0
	local deliveryCooldownUntil = 0
	-- meta reporting / impacts
	local reportTimer = 0
	local lastReportedScore = -1
	local lastReportedBest = -1
	local impactCounter = 0
	local impactCooldownUntil = 0
	local coneHitAt = {}

	table.insert(connections, primary.Touched:Connect(function(hitPart)
		local now = os.clock()
		if now < impactCooldownUntil then
			return
		end
		if hitPart.Name == "Baseplate" or hitPart.Name == "Ground" then
			return -- landings are handled by the ground-transition code
		end
		local speedNow = primary.AssemblyLinearVelocity.Magnitude
		if speedNow < 16 then
			return
		end
		-- classify: traffic cone / other player's cart / plain scenery
		local ancestor = hitPart
		local isCone = false
		local otherOwner = nil
		while ancestor and ancestor ~= workspace do
			if ancestor:GetAttribute("Cone") == true then
				isCone = true
			end
			if ancestor:IsA("Model") then
				otherOwner = ancestor:GetAttribute("OwnerUserId")
				if isCone or otherOwner then
					break
				end
			end
			ancestor = ancestor.Parent
		end
		impactCooldownUntil = now + 0.3
		local strength = math.clamp(speedNow / 130, 0.2, 1)
		impactCounter = impactCounter + 1
		driveState.impactId = impactCounter
		driveState.impactStrength = strength
		if F.CameraShake and driveState.cameraShakeEnabled ~= false then
			driveState.shake = math.max(driveState.shake, strength * 0.8)
		end
		cart:SetAttribute("ImpactId", impactCounter)
		cart:SetAttribute("ImpactStrength", strength)
		if metaRemote then
			metaRemote:FireServer({
				kind = "impact", impactId = impactCounter, strength = strength,
			})
		end
		if isCone and ancestor and now - (coneHitAt[ancestor] or -9) > 1.2 then
			coneHitAt[ancestor] = now
			local pts = math.floor(S.ConePoints * driveState.multiplier)
			driveState.score = driveState.score + pts
			popup("CONE +" .. pts)
		elseif otherOwner and otherOwner ~= player.UserId then
			local pts = math.floor(S.BumpPoints * driveState.multiplier)
			driveState.score = driveState.score + pts
			popup("BUMP +" .. pts)
		elseif strength > 0.55 then
			popup("CLANG")
		end
	end))

	local heartbeat = RunService.Heartbeat:Connect(function(rawDt)
		local dt = math.min(rawDt, 1 / 30)
		readInput(dt)

		local vel = primary.AssemblyLinearVelocity
		local mass = math.max(primary.AssemblyMass, 1)

		-- ── Ground ────────────────────────────────────────────────────────
		local normal, grounded, _groundInst, surfaceName = probeGround(primary, driveState.up)
		driveState.surface = surfaceName
		driveState.up = driveState.up:Lerp(normal, math.clamp(dt * P.GroundNormalRate, 0, 1)).Unit
		local up = driveState.up

		-- ── Local axes: follow the physical chassis, never a scripted yaw ───
		local look = primary.CFrame.LookVector
		local heading = look - up * look:Dot(up)
		if heading.Magnitude < 1e-4 then
			heading = Vector3.new(0, 0, -1) + up * up.Z
		end
		local flatFwd = heading.Unit
		local rightDir = flatFwd:Cross(up).Unit
		driveState.yaw = math.atan2(-flatFwd.X, -flatFwd.Z)
		-- World Y is not yaw on a pitched/rolled cart. Damping must oppose the
		-- measured rotation around the chassis' own up axis instead.
		driveState.yawRate = primary.AssemblyAngularVelocity:Dot(primary.CFrame.UpVector)

		local fwdSpeed = vel:Dot(flatFwd)
		local latSpeed = vel:Dot(rightDir)
		local speed = vel.Magnitude
		local flatSpeed = Vector3.new(vel.X, 0, vel.Z).Magnitude

		-- ── Surface zones (proximity volumes in the arena) ────────────────
		zoneTimer = zoneTimer - dt
		if zoneTimer <= 0 then
			zoneTimer = 0.12
			zoneBoost = false
			zoneDelivery = false
			zoneGripMul = 1
			zoneDragMul = 1
			driveState.zone = ""
			local zonePos = primary.Position - up * (primary.Size.Y * 0.5)
			local zoneCF = CFrame.new(zonePos, zonePos + flatFwd)
			local zoneSize = Vector3.new(primary.Size.X + 1.5, 3, primary.Size.Z + 1.5)
			for _, partInst in ipairs(workspace:GetPartBoundsInBox(zoneCF, zoneSize, zoneParams)) do
				local nm = partInst.Name
				if string.sub(nm, 1, 8) == "BoostPad" then
					zoneBoost = true
					driveState.zone = "BoostPad"
				elseif string.sub(nm, 1, 9) == "OilSlick" then
					zoneGripMul = math.min(zoneGripMul, 0.35)
					driveState.zone = "OilSlick"
				elseif string.sub(nm, 1, 12) == "GravelPatch" then
					zoneGripMul = math.min(zoneGripMul, 0.8)
					zoneDragMul = zoneDragMul * 1.8
					driveState.zone = "Gravel"
				elseif string.sub(nm, 1, 9) == "MudPatch" then
					zoneDragMul = zoneDragMul * 2.2
					driveState.zone = "Mud"
				elseif string.sub(nm, 1, 12) == "DeliveryPad" then
					zoneDelivery = true
					driveState.zone = "DeliveryPad"
				end
			end
		end

		-- Drift is reduced lateral grip and altered steering effort. Steering
		-- itself is created later by differential hand forces, not by changing
		-- driveState.yaw or directly rotating the rigid body.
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

		-- ── Forces: environment only, no player propulsion or engine upgrades ─
		local boostAccel = (zoneBoost and grounded) and P.BoostPadAccel or 0

		local dragAccel = -fwdSpeed * P.CoastDrag
		if input.throttle < 0.05 and input.brake < 0.05 then
			dragAccel = dragAccel * 1.7
		end
		if grounded and math.abs(fwdSpeed) > 0.5 then
			dragAccel = dragAccel - (fwdSpeed > 0 and 1 or -1) * P.RollingFriction
		end
		dragAccel = dragAccel * zoneDragMul

		local grip = P.GripLat
		if not grounded then
			grip = P.GripLatAir
		elseif driveState.drifting then
			grip = P.GripLatDrift
		end
		grip = grip * zoneGripMul
		local latAccel = -latSpeed * grip
		local downforce = driveState.drifting and P.DownforceDrift or P.Downforce

		-- VectorForce is attachment-relative. Build the acceleration in the
		-- measured world basis first, then convert the complete vector into
		-- DriveAnchor's axes. Mixing world components with local X/Y/Z makes
		-- drag/downforce/boost point the wrong way after yaw, pitch, or roll.
		local worldForce = rightDir * (latAccel * mass)
			+ (-up) * (downforce * mass)
			+ flatFwd * ((dragAccel + boostAccel) * mass)
		vf.Force = driveAtt.WorldCFrame.Rotation:Inverse() * worldForce
		if coupling then
			coupling:applyDrive(dt, input, {
				grounded = grounded,
				drifting = driveState.drifting,
				speed = speed,
				flatSpeed = flatSpeed,
				fwdSpeed = fwdSpeed,
				yawRate = driveState.yawRate,
			})
		end

		-- ── Stability orientation (ground normal only; lean/wobble are visual) ─
		driveState.wobble = driveState.wobble * math.exp(-P.LandingWobbleDecay * dt)

		local rollTarget = math.clamp(-latSpeed * P.LeanRollGain, -P.LeanRollMax, P.LeanRollMax)
		local pitchTarget = math.clamp(driveState.pushAccel * P.LeanPitchGain,
			-P.LeanPitchMax, P.LeanPitchMax) + (zoneBoost and 0.025 or 0)
		local k = math.clamp(dt * P.LeanSmooth, 0, 1)
		driveState.roll = driveState.roll + (rollTarget - driveState.roll) * k
		driveState.pitch = driveState.pitch + (pitchTarget - driveState.pitch) * k

		-- Only the local up axis is constrained. The target yaw is deliberately
		-- not written: differential hand torque owns steering and yaw rate.
		align.PrimaryAxis = up
		-- Attachment Axis is local X and SecondaryAxis is local Y. With the
		-- attachment's local Y pointing forward, the goal's secondary axis must
		-- be forward too; using rightDir here would request a 90° heading turn.
		align.SecondaryAxis = flatFwd

		if not grounded then
			align.Responsiveness = P.StabilityResponsivenessAir
		elseif driveState.drifting then
			align.Responsiveness = P.StabilityResponsivenessDrift
		else
			align.Responsiveness = P.StabilityResponsiveness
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

			-- ── loop-the-loop completion ────────────────────────────────────
			do
				local AR = CartConfig.Arena
				local pos = primary.Position
				local rad2d = math.sqrt((pos.Y - AR.LoopR) ^ 2 + (pos.Z - AR.LoopZ) ^ 2)
				local inRing = pos.X > AR.LoopX - 10 and pos.X < AR.LoopX + AR.LoopDrift + 10
				local nearRing = grounded and inRing
					and rad2d > AR.LoopR - 3.2 and rad2d < AR.LoopR + 3.2 and speed > 26
				if nearRing then
					local phi = math.atan2(-(pos.Z - AR.LoopZ), -(pos.Y - AR.LoopR))
					if loopPhiPrev then
						local delta = phi - loopPhiPrev
						if delta > math.pi then delta = delta - 2 * math.pi
						elseif delta < -math.pi then delta = delta + 2 * math.pi end
						loopAccum = loopAccum + delta
					end
					loopPhiPrev = phi
					loopAway = 0
					if loopAccum > 5.5 and os.clock() > loopCooldownUntil then
						loopCooldownUntil = os.clock() + 6
						loopAccum = 0
						driveState.loopDone = driveState.loopDone + 1
						local pts = math.floor(S.LoopPoints * driveState.multiplier)
						driveState.score = driveState.score + pts
						driveState.multiplier = math.min(driveState.multiplier + S.ComboStep * 0.5, S.ComboMax)
						popup("LOOP +" .. pts)
					end
				else
					loopAway = loopAway + dt
					if loopAway > 0.8 then
						loopAccum = 0
						loopPhiPrev = nil
					end
				end
			end

			-- ── delivery: stopped on the pad with the cargo aboard ──────────
			if zoneDelivery and grounded and speed < 10 and cart:GetAttribute("Cargo") == true
				and os.clock() > deliveryCooldownUntil then
				deliveryCooldownUntil = os.clock() + 12
				local pts = math.floor(S.DeliveryPoints * driveState.multiplier)
				driveState.score = driveState.score + pts
				popup("DELIVERED +" .. pts)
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
		driveState.flatSpeed = flatSpeed
		driveState.slip = slip
		driveState.grounded = grounded
		driveState.airborne = not grounded
		driveState.hang = speed > P.AirSpeedForHang
		driveState.throttle = input.throttle
		driveState.brake = input.brake
		driveState.steer = input.steer
		driveState.vy = vel.Y

		-- report score/best to the server (persistence) a few times a minute
		reportTimer = reportTimer + dt
		if reportTimer > 5 then
			reportTimer = 0
			if metaRemote and (driveState.score ~= lastReportedScore or driveState.bestScore ~= lastReportedBest) then
				lastReportedScore = driveState.score
				lastReportedBest = driveState.bestScore
				metaRemote:FireServer({
					kind = "score",
					score = math.floor(driveState.score),
					best = math.floor(driveState.bestScore),
				})
			end
		end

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

-- A lost window must not leave a pedal or touch steering latched. The next
-- heartbeat will re-read real input; until then all drive effort is zero.
UserInputService.WindowFocusReleased:Connect(function()
	InputRelay.reset()
	input.throttle = 0
	input.brake = 0
	input.steer = 0
	input.drift = false
	driveState.throttle = 0
	driveState.brake = 0
	driveState.steer = 0
end)

-- ── Camera: FOV with speed, look-ahead, roll-follow, pull-in ───────────────
local camRollSmooth = 0
local camYawSmooth = 0
local boostPadParts = nil
local boostPadsSearched = false
local pullParams = RaycastParams.new()
pullParams.FilterType = Enum.RaycastFilterType.Exclude
pullParams.IgnoreWater = true

RunService:BindToRenderStep("CartCamera", Enum.RenderPriority.Camera.Value + 1, function(dt)
	local cam = workspace.CurrentCamera
	if not cam then
		return
	end
	dt = math.clamp(dt or 1 / 60, 1 / 240, 0.1)

	-- FOV: speed stretch only; acceleration comes from the avatar's pushing.
	local t = math.clamp((driveState.speed - 25) / 70, 0, 1)
	local targetFov = 70 + 13 * t
	cam.FieldOfView = cam.FieldOfView + (targetFov - cam.FieldOfView) * math.clamp(dt * 4, 0, 1)

	local cartModel = driveState.cart
	if not cartModel or not cartModel.PrimaryPart then
		return
	end
	local cf = cam.CFrame

	-- wall pull-in: if scenery sits between the character and the camera,
	-- shorten the boom instead of clipping through it
	do
		local character = player.Character
		local root = character and character:FindFirstChild("HumanoidRootPart")
		if root and root:IsA("BasePart") then
			local subject = root.Position + Vector3.new(0, 2, 0)
			local boom = cf.Position - subject
			local dist = boom.Magnitude
			if dist > 4 then
				local filters = { character }
				if activeCart then
					filters[#filters + 1] = activeCart
				end
				pullParams.FilterDescendantsInstances = filters
				local hit = workspace:Raycast(subject, boom.Unit * dist, pullParams)
				if hit and hit.Distance < dist - 2.5 then
					cf = CFrame.new(subject + boom.Unit * math.max(hit.Distance - 1.2, 2))
						* (cf - cf.Position)
				end
			end
		end
	end

	-- velocity look-ahead: yaw the view a little into the direction of travel
	if F.CameraLookAhead then
		local vel = cartModel.PrimaryPart.AssemblyLinearVelocity
		local flatVel = Vector3.new(vel.X, 0, vel.Z)
		local flatLook = Vector3.new(cf.LookVector.X, 0, cf.LookVector.Z)
		local yawTarget = 0
		if flatVel.Magnitude > 6 and flatLook.Magnitude > 0.01 then
			-- signed angle from the view direction to the velocity; yaw the
			-- camera TOWARD the velocity (look-ahead), so negate the
			-- velocity->look angle atan2 gives.
			local signed = math.atan2(flatVel:Cross(flatLook.Unit).Y, flatVel.Unit:Dot(flatLook.Unit))
			yawTarget = math.clamp(-signed * 0.16, -0.2, 0.2)
		end
		camYawSmooth = camYawSmooth + (yawTarget - camYawSmooth) * math.clamp(dt * 3, 0, 1)
		if math.abs(camYawSmooth) > 0.0005 then
			cf = CFrame.new(cf.Position) * CFrame.Angles(0, camYawSmooth, 0) * (cf - cf.Position)
		end
	end

	-- surface roll-follow: feed a fraction of the ground tilt into the camera
	-- so slopes and the loop read without full inversion disorientation
	do
		local follow = F.CameraRollFollow or 0
		local target = 0
		if follow > 0 then
			local rightFlat = Vector3.new(cf.RightVector.X, 0, cf.RightVector.Z)
			if rightFlat.Magnitude > 0.01 then
				local tilt = math.atan2(driveState.up:Dot(rightFlat.Unit), driveState.up.Y)
				target = math.clamp(tilt, -1.2, 1.2) * follow
			end
		end
		camRollSmooth = camRollSmooth + (target - camRollSmooth) * math.clamp(dt * 6, 0, 1)
		if math.abs(camRollSmooth) > 0.0005 then
			cf = cf * CFrame.Angles(0, 0, -camRollSmooth)
		end
	end

	-- impact shake (toggleable with T in ScoreHud / Features.CameraShake)
	if F.CameraShake and driveState.cameraShakeEnabled ~= false and driveState.shake > 0.002 then
		local sh = driveState.shake
		local now = os.clock() * 45
		cf = cf * CFrame.new(math.sin(now) * 0.22 * sh, math.cos(now * 1.37) * 0.18 * sh, 0)
			* CFrame.Angles(0, 0, math.sin(now * 0.71) * 0.012 * sh)
		driveState.shake = driveState.shake * math.exp(-6 * dt)
	else
		driveState.shake = 0
	end
	cam.CFrame = cf

	-- boost-pad chevrons pulse (discovered once per session)
	if not boostPadsSearched then
		boostPadsSearched = true
		boostPadParts = {}
		for _, inst in ipairs(workspace:GetDescendants()) do
			if inst:IsA("BasePart") and string.sub(inst.Name, 1, 8) == "BoostPad" then
				boostPadParts[#boostPadParts + 1] = inst
			end
		end
	end
	if boostPadParts then
		local now = os.clock()
		for i, padPart in ipairs(boostPadParts) do
			if padPart.Parent then
				padPart.Transparency = 0.28 + 0.18 * math.sin(now * 6 + i * 1.3)
			end
		end
	end
end)
