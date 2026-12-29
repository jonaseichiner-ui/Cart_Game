--!nonstrict
--[[
	CharacterCoupling
	Physical two-hand cart coupling.

	The avatar has a soft root stance for stability, but propulsion and steering
	come from force-limited hand contacts. CartDrive supplies input and ground
	state; this module turns that effort into equal-and-opposite forces at the
	handles and on the avatar. There is no scripted cart yaw or velocity impulse.

	R15, R6, Rthro, and custom avatars use hand parts when available and fall
	back to arm/root anchors. Animation clips are optional; procedural lean,
	brace, roll, and landing poses remain available without uploaded assets.
]]

local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local shared = ReplicatedStorage:WaitForChild("CartGame")
local CartConfig = require(shared:WaitForChild("CartConfig"))
local P = CartConfig.Physics
local C = CartConfig.Coupling

local HANG_ON_SPEED = P.AirSpeedForHang
local HANG_OFF_SPEED = P.AirSpeedForHang - 9

local ANIM = {
	R15 = { run = "rbxassetid://507767714", dangle = "rbxassetid://507767968" },
	R6 = { run = "rbxassetid://180426354", dangle = "rbxassetid://180436148" },
}

local function clamp(value, low, high)
	return math.max(low, math.min(high, value))
end

local function charAnimId(character: Instance, name: string): string?
	local animate = character:FindFirstChild("Animate")
	if not animate then
		return nil
	end
	for _, d in ipairs(animate:GetDescendants()) do
		if d.Name:lower() == name then
			if d:IsA("StringValue") and d.Value ~= "" then
				return d.Value
			elseif d:IsA("Animation") and d.AnimationId ~= "" then
				return d.AnimationId
			end
		end
	end
	return nil
end

local function findPart(character: Instance, names: { string }): BasePart?
	for _, name in ipairs(names) do
		local part = character:FindFirstChild(name, true)
		if part and part:IsA("BasePart") then
			return part :: BasePart
		end
	end
	return nil
end

local function destroyInstance(inst: Instance?)
	if inst and inst.Parent then
		pcall(function()
			inst:Destroy()
		end)
	end
end

local CharacterCoupling = {}
CharacterCoupling.__index = CharacterCoupling

function CharacterCoupling.new(player: Player, cart: Model, driveState): any
	local self = setmetatable({}, CharacterCoupling)
	self.player = player
	self.cart = cart
	self.driveState = driveState
	self.phase = "Push"
	self.animationState = "none"
	self.currentTrack = nil
	self.prevGrounded = true
	self.landDip = 0

	self.humanoid = nil
	self.root = nil
	self.rootAttachment = nil
	self.stancePosition = nil
	self.stanceGyro = nil
	self.runAtt = nil
	self.dangleAtt = nil
	self.runtimeGrips = {}
	self.characterAttachments = {}
	self.handAttachments = {}
	self.handConstraints = {}
	self.cartHandGrips = {}
	self.forceLeft = nil
	self.forceRight = nil
	self.reactionForce = nil
	self.tracks = {}
	self.hasHandGrips = false
	self.gripEngaged = false
	self.gripGrace = 0
	self.leftDistance = math.huge
	self.rightDistance = math.huge
	self.stuckTime = 0
	self.released = false
	self.destroyed = false
	self.bindingId = 0
	self.diedConn = nil
	self.savedWalkSpeed = nil
	self.savedAutoRotate = nil
	self.savedPlatformStand = nil
	self.conns = {}

	if driveState then
		driveState.couplePhase = "none"
		driveState.coupleDistance = 0
		driveState.animationState = "none"
		driveState.gripEngaged = false
		driveState.gripLeft = 0
		driveState.gripRight = 0
		driveState.pushAccel = 0
		driveState.pushEffort = 0
		driveState.steerEffort = 0
	end

	table.insert(self.conns, player.CharacterAdded:Connect(function(character)
		self:_bindCharacter(character)
	end))
	if player.Character then
		self:_bindCharacter(player.Character)
	end

	table.insert(self.conns, RunService.Heartbeat:Connect(function(dt)
		self:_step(dt)
	end))

	return self
end

function CharacterCoupling:_clearCharacter()
	if self.diedConn then
		self.diedConn:Disconnect()
		self.diedConn = nil
	end

	destroyInstance(self.stancePosition)
	destroyInstance(self.stanceGyro)
	destroyInstance(self.rootAttachment)
	for _, constraint in pairs(self.handConstraints) do
		destroyInstance(constraint.position)
		destroyInstance(constraint.orientation)
	end
	destroyInstance(self.forceLeft)
	destroyInstance(self.forceRight)
	destroyInstance(self.reactionForce)
	for _, att in ipairs(self.runtimeGrips) do
		destroyInstance(att)
	end
	for _, att in ipairs(self.characterAttachments) do
		destroyInstance(att)
	end

	for _, track in pairs(self.tracks) do
		pcall(function()
			track:Stop(0.1)
		end)
	end

	if self.humanoid and self.humanoid.Parent then
		if self.savedPlatformStand ~= nil then
			self.humanoid.PlatformStand = self.savedPlatformStand
		else
			self.humanoid.PlatformStand = false
		end
		self.humanoid.WalkSpeed = self.savedWalkSpeed or 16
		if self.savedAutoRotate ~= nil then
			self.humanoid.AutoRotate = self.savedAutoRotate
		end
	end

	self.stancePosition = nil
	self.stanceGyro = nil
	self.rootAttachment = nil
	self.runAtt = nil
	self.dangleAtt = nil
	self.forceLeft = nil
	self.forceRight = nil
	self.reactionForce = nil
	self.humanoid = nil
	self.root = nil
	self.currentTrack = nil
	self.gripEngaged = false
	self.hasHandGrips = false
	self.cartPushGrip = nil
	self.cartHangGrip = nil
	table.clear(self.runtimeGrips)
	table.clear(self.characterAttachments)
	table.clear(self.handAttachments)
	table.clear(self.handConstraints)
	table.clear(self.cartHandGrips)
	table.clear(self.tracks)
	self.savedWalkSpeed = nil
	self.savedAutoRotate = nil
	self.savedPlatformStand = nil
end

function CharacterCoupling:_loadTrack(humanoid: Humanoid, id: string): any
	if not id or id == "" then
		return nil
	end
	local animator = humanoid:FindFirstChildOfClass("Animator")
	if not animator then
		return nil
	end
	local anim = Instance.new("Animation")
	anim.AnimationId = id
	local ok, track = pcall(function()
		return animator:LoadAnimation(anim)
	end)
	if not ok or not track then
		return nil
	end
	track.Priority = Enum.AnimationPriority.Action
	track.Looped = true
	return track
end

function CharacterCoupling:_play(key: string?, speedScale: number)
	if key ~= self.currentTrack then
		local previous = self.currentTrack and self.tracks[self.currentTrack] or nil
		if previous then
			pcall(function()
				previous:Stop(0.15)
			end)
		end
		self.currentTrack = key
		local nextTrack = key and self.tracks[key] or nil
		if nextTrack then
			nextTrack:Play(0.15)
		end
	end
	local track = key and self.tracks[key] or nil
	if track then
		track:AdjustSpeed(math.max(0.01, speedScale))
	end
end

function CharacterCoupling:_loadAnimations(character: Model)
	local humanoid = self.humanoid
	if not humanoid then
		return
	end
	local rigKey = (humanoid.RigType == Enum.HumanoidRigType.R6) and "R6" or "R15"
	local ids = ANIM[rigKey] or ANIM.R15
	local cfgAnim = C.Animations or {}
	local function pick(cfgId, animName, fallback)
		if cfgId and cfgId ~= "" then
			return cfgId
		end
		return charAnimId(character, animName) or fallback
	end

	local runId = pick(cfgAnim.PushLoop, "run", ids.run)
	if runId == ids.run then
		runId = charAnimId(character, "walk") or runId
	end
	local idleId = pick(cfgAnim.Idle, "idle", "")
	local dangleId = pick(cfgAnim.HangIdle, "fall", ids.dangle)
	self.tracks.run = self:_loadTrack(humanoid, runId)
	self.tracks.idle = idleId ~= "" and self:_loadTrack(humanoid, idleId) or nil
	self.tracks.dangle = self:_loadTrack(humanoid, dangleId)
	-- Turn/brace clips are optional. Without uploads, procedural poses are used
	-- instead of loading duplicate copies of the same fallback animation.
	self.tracks.brace = (cfgAnim.Brace and cfgAnim.Brace ~= "")
		and self:_loadTrack(humanoid, cfgAnim.Brace) or nil
	self.tracks.pushL = (cfgAnim.PushTurnLeft and cfgAnim.PushTurnLeft ~= "")
		and self:_loadTrack(humanoid, cfgAnim.PushTurnLeft) or nil
	self.tracks.pushR = (cfgAnim.PushTurnRight and cfgAnim.PushTurnRight ~= "")
		and self:_loadTrack(humanoid, cfgAnim.PushTurnRight) or nil
	self.tracks.hangAccel = (cfgAnim.HangAccel and cfgAnim.HangAccel ~= "")
		and self:_loadTrack(humanoid, cfgAnim.HangAccel) or nil
	self.tracks.hangL = (cfgAnim.HangTurnLeft and cfgAnim.HangTurnLeft ~= "")
		and self:_loadTrack(humanoid, cfgAnim.HangTurnLeft) or nil
	self.tracks.hangR = (cfgAnim.HangTurnRight and cfgAnim.HangTurnRight ~= "")
		and self:_loadTrack(humanoid, cfgAnim.HangTurnRight) or nil
	if not self.tracks.run then
		warn("[CartCoupling] run animation failed to load for " .. rigKey)
	end
end

function CharacterCoupling:_bindCharacter(character: Model)
	self.bindingId += 1
	local bindingId = self.bindingId
	task.spawn(function()
		local humanoid = character:WaitForChild("Humanoid", 10)
		local root = character:WaitForChild("HumanoidRootPart", 10)
		if self.destroyed or bindingId ~= self.bindingId or character ~= self.player.Character then
			return
		end
		local chassis = self.cart and self.cart.PrimaryPart
		if not humanoid or not root or not chassis then
			warn("[CartCoupling] cannot couple: missing humanoid/root/chassis")
			return
		end
		humanoid = humanoid :: Humanoid
		root = root :: BasePart

		self:_clearCharacter()
		self.humanoid = humanoid
		self.root = root

		self.cartPushGrip = chassis:FindFirstChild("GripPush")
		self.cartHangGrip = chassis:FindFirstChild("GripHang")
		if not self.cartPushGrip then
			warn("[CartCoupling] cart has no GripPush attachment - coupling disabled")
			return
		end

		local S = self.cart:GetAttribute("Scale") or CartConfig.Rig.Scale or 1
		local function ensureCartGrip(name: string, cf: CFrame): Attachment
			local existing = chassis:FindFirstChild(name)
			if existing and existing:IsA("Attachment") then
				return existing :: Attachment
			end
			local att = Instance.new("Attachment")
			att.Name = name
			att.CFrame = cf
			att.Parent = chassis
			table.insert(self.runtimeGrips, att)
			return att
		end

		local halfW = (CartConfig.Rig.BasketWidth * 0.5 - 0.3) * S
		local handleY = CartConfig.Rig.HandleY * S
		local handleZ = (CartConfig.Rig.BasketLength * 0.5 - 0.1) * S
		local hangY = (2.55 - CartConfig.Rig.RideHeight * S) / S
		local hangZ = (CartConfig.Rig.BasketLength * 0.5 + 1.15) * S
		self.cartHandGrips.left = ensureCartGrip("GripLeft", CFrame.new(-halfW, handleY, handleZ))
		self.cartHandGrips.right = ensureCartGrip("GripRight", CFrame.new(halfW, handleY, handleZ))
		self.cartHandGrips.hangLeft = ensureCartGrip("GripHangLeft", CFrame.new(-halfW, hangY, hangZ))
		self.cartHandGrips.hangRight = ensureCartGrip("GripHangRight", CFrame.new(halfW, hangY, hangZ))

		-- Measure against the ground, explicitly excluding the cart so a raised
		-- handle cannot be mistaken for the avatar's feet.
		local standHeight = clamp(humanoid.HipHeight + root.Size.Y * 0.5, 1.5, 6.5)
		do
			local params = RaycastParams.new()
			params.FilterType = Enum.RaycastFilterType.Exclude
			params.FilterDescendantsInstances = { character, self.cart }
			local hit = workspace:Raycast(root.Position, Vector3.new(0, -10, 0), params)
			if hit then
				standHeight = clamp(root.Position.Y - hit.Position.Y, 1.5, 6.5)
			end
		end

		local groundY = chassis.Position.Y - chassis.Size.Y * 0.5
		local rootWorldY = groundY + standHeight
		local pushZ = self.cartPushGrip.Position.Z
		local hangPushZ = self.cartHangGrip and self.cartHangGrip.Position.Z or (pushZ + 0.65 * S)
		local localRootY = chassis.CFrame:PointToObjectSpace(
			Vector3.new(root.Position.X, rootWorldY, root.Position.Z)).Y

		do
			local gripWorld = chassis.CFrame * Vector3.new(0, localRootY, pushZ)
			local flat = Vector3.new(gripWorld.X, rootWorldY, gripWorld.Z)
			character:PivotTo(CFrame.new(flat, flat + chassis.CFrame.LookVector))
		end

		local function makeRuntimeGrip(name: string, localY: number, localZ: number): Attachment
			local att = Instance.new("Attachment")
			att.Name = name
			att.CFrame = CFrame.new(0, localY, localZ)
			att.Parent = chassis
			table.insert(self.runtimeGrips, att)
			return att
		end
		self.runAtt = makeRuntimeGrip("CartGripRun", localRootY, pushZ)
		self.dangleAtt = makeRuntimeGrip("CartGripDangle", localRootY - 0.55 * S, hangPushZ)

		local rootAtt = Instance.new("Attachment")
		rootAtt.Name = "CartGrip"
		rootAtt.CFrame = CFrame.new()
		rootAtt.Parent = root
		table.insert(self.characterAttachments, rootAtt)
		self.rootAttachment = rootAtt

		-- Secondary stance only. BodyPosition/BodyGyro act on the avatar and do
		-- not attach it to the cart; the hand constraints are the sole rigid
		-- player/cart connection. The stance target is updated in _step.
		local bp = Instance.new("BodyPosition")
		bp.Name = "CartStancePosition"
		bp.MaxForce = C.StanceMaxForce
		bp.P = C.StancePositionP
		bp.D = C.StancePositionD
		bp.Position = root.Position
		bp.Parent = root
		self.stancePosition = bp

		local bg = Instance.new("BodyGyro")
		bg.Name = "CartStanceOrientation"
		bg.MaxTorque = C.OrientationMaxTorque
		bg.P = C.StanceGyroP
		bg.D = C.StanceGyroD
		bg.CFrame = root.CFrame
		bg.Parent = root
		self.stanceGyro = bg

	local leftPart = findPart(character, { "LeftHand", "Left Hand", "LeftArm", "Left Arm" }) or root
	local rightPart = findPart(character, { "RightHand", "Right Hand", "RightArm", "Right Arm" }) or root
	-- If an avatar exposes only one shared hand/part, use two distinct root
	-- contacts rather than two constraints on the same attachment point.
	if leftPart == rightPart then
		leftPart = root
		rightPart = root
	end
	self.hasHandGrips = leftPart ~= root and rightPart ~= root
		local function makeHandAttachment(part: BasePart, side: string): Attachment
			local att = Instance.new("Attachment")
			att.Name = "CartHand" .. side
			-- A root-only avatar still gets two distinct contacts. Without the
			-- offset, both constraints fight over one identical root point.
			att.CFrame = part == root and CFrame.new(side == "Left" and -0.65 or 0.65, 1, 0)
				or CFrame.new()
			att.Parent = part
			table.insert(self.characterAttachments, att)
			self.handAttachments[side] = att
			return att
		end
		local leftAtt = makeHandAttachment(leftPart, "Left")
		local rightAtt = makeHandAttachment(rightPart, "Right")

		local function makeHandConstraint(side: string, handPart: BasePart, handAtt: Attachment, cartGrip: Attachment)
			local position = Instance.new("AlignPosition")
			position.Name = "CartHandPosition" .. side
			position.Mode = Enum.PositionAlignmentMode.TwoAttachments
			position.Attachment0 = handAtt
			position.Attachment1 = cartGrip
			position.ApplyAtCenterOfMass = false
			position.MaxForce = C.HandMaxForce
			position.Responsiveness = C.HandResponsiveness
			-- The active equal/opposite push pair supplies propulsion. Keep the
			-- contact constraint one-way so it cannot add a second cart force.
			position.ReactionForceEnabled = false
			position.Parent = handPart

			local orientation = Instance.new("AlignOrientation")
			orientation.Name = "CartHandOrientation" .. side
			orientation.Mode = Enum.OrientationAlignmentMode.TwoAttachments
			orientation.Attachment0 = handAtt
			orientation.Attachment1 = cartGrip
			orientation.MaxTorque = C.HandMaxTorque
			orientation.Responsiveness = C.HandOrientationResponsiveness
			orientation.RigidityEnabled = false
			orientation.ReactionTorqueEnabled = false
			orientation.Parent = handPart
			self.handConstraints[side] = { position = position, orientation = orientation }
		end
		makeHandConstraint("Left", leftPart, leftAtt, self.cartHandGrips.left)
		makeHandConstraint("Right", rightPart, rightAtt, self.cartHandGrips.right)
		-- Both real-hand and root-fallback contacts use distance hysteresis.
		local function makeForce(name: string, parent: BasePart, attachment: Attachment, atCenter: boolean): VectorForce
			local force = Instance.new("VectorForce")
			force.Name = name
			force.Attachment0 = attachment
			force.RelativeTo = Enum.ActuatorRelativeTo.Attachment0
			force.ApplyAtCenterOfMass = atCenter
			force.Force = Vector3.zero
			force.Parent = parent
			return force
		end
		self.forceLeft = makeForce("PlayerPushLeft", chassis, self.cartHandGrips.left, false)
		self.forceRight = makeForce("PlayerPushRight", chassis, self.cartHandGrips.right, false)
		self.reactionForce = makeForce("PlayerReaction", root, rootAtt, true)

		self.savedAutoRotate = humanoid.AutoRotate
		self.savedWalkSpeed = humanoid.WalkSpeed
		self.savedPlatformStand = humanoid.PlatformStand
		humanoid.AutoRotate = false
		humanoid.WalkSpeed = 0
		humanoid.PlatformStand = true
		self.released = false
		self.stuckTime = 0
		self.gripGrace = 0.75
		self.gripEngaged = true

		self:_loadAnimations(character)
		self.phase = "Push"
		self:_applyPhase("Push", true)
		self.diedConn = humanoid.Died:Connect(function()
			self:_clearCharacter()
		end)
	end)
end

function CharacterCoupling:_applyPhase(phase: string, force: boolean)
	if self.released then
		return
	end
	if phase == self.phase and not force then
		return
	end
	self.phase = phase
	local d = self.driveState
	local hanging = phase == "Hang"
	local leftGrip = hanging and self.cartHandGrips.hangLeft or self.cartHandGrips.left
	local rightGrip = hanging and self.cartHandGrips.hangRight or self.cartHandGrips.right
	for side, grip in pairs({ Left = leftGrip, Right = rightGrip }) do
		local constraint = self.handConstraints[side]
		if constraint and grip then
			constraint.position.Attachment1 = grip
			constraint.orientation.Attachment1 = grip
		end
		local force = side == "Left" and self.forceLeft or self.forceRight
		if force and grip then
			force.Attachment0 = grip
		end
	end

	if self.stancePosition then
		self.stancePosition.MaxForce = C.StanceMaxForce
	end
	if self.rootAttachment then
		self.rootAttachment.CFrame = hanging
			and CFrame.new(0, 0, -0.35) * CFrame.Angles(-C.HangPitchBack, 0, 0)
		or CFrame.new(0, 0, -0.35)
	end
	if d then
		d.couplePhase = phase
	end
end

-- Called by CartDrive's physics heartbeat. The returned forces are applied at
-- the two handle attachments; the avatar receives the opposite reaction.
function CharacterCoupling:applyDrive(dt: number, input: any, context: any)
	local chassis = self.cart and self.cart.PrimaryPart
	if self.destroyed or self.released or not chassis or not self.root
		or not self.forceLeft or not self.forceRight or not self.reactionForce then
		return
	end
	dt = clamp(dt or 1 / 60, 1 / 240, 0.1)
	context = context or {}
	input = input or {}
	local surfaceGrounded = context.grounded ~= false
	local grounded = surfaceGrounded and self.gripEngaged
	local speed = context.flatSpeed or context.speed or 0
	local fwdSpeed = context.fwdSpeed or 0
	local throttle = clamp(input.throttle or 0, 0, 1)
	local brake = clamp(input.brake or 0, 0, 1)
	local push = 0

	if grounded then
		if throttle > 0 and fwdSpeed < P.MaxSpeed then
			local falloff = clamp((P.MaxSpeed - fwdSpeed) / math.max(P.PushSpeedFalloff, 0.01), 0, 1)
			push += P.Accel * throttle * falloff
		end
		if brake > 0 then
			if fwdSpeed > 1 then
				push -= P.Brake * brake
			elseif fwdSpeed > -P.ReverseMaxSpeed then
				push -= P.Accel * 0.55 * brake
			end
		end
		if context.drifting then
			push *= 1 - P.DriftThrottleCut
		end
	end

	local speedAuth = clamp(speed / P.SteerFullSpeed, P.SteerAuthFloor, 1)
	local airMul = grounded and 1 or P.AirSteerMul
	local driftMul = context.drifting and P.DriftSteerMul or 1
	local dirSign = fwdSpeed < -2 and -1 or 1
	local steeringInput = (input.steer or 0) * P.SteerRate * speedAuth * driftMul * dirSign * airMul
	-- Damping is also applied through the hands. It opposes the measured yaw
	-- rate; it never writes AssemblyAngularVelocity or a target heading.
	local yawRate = context.yawRate
	if type(yawRate) ~= "number" then
		yawRate = chassis.AssemblyAngularVelocity:Dot(chassis.CFrame.UpVector)
	end
	local steerEffort = steeringInput + yawRate * P.SteerDamping
	steerEffort = clamp(steerEffort, -P.SteerRate * 2, P.SteerRate * 2)
	local differential = steerEffort * P.SteerForce
	local leftAccel = push + differential
	local rightAccel = push - differential

	if not surfaceGrounded then
		-- No propulsion in the air; a small differential effort still lets the
		-- avatar shift their weight and steer through the existing grips.
		leftAccel = differential
		rightAccel = -differential
	end
	if not self.gripEngaged then
		leftAccel = 0
		rightAccel = 0
	end

	local mass = math.max(chassis.AssemblyMass, 1)
	local forward = chassis.CFrame.LookVector
	local leftForce = forward * (leftAccel * mass)
	local rightForce = forward * (rightAccel * mass)
	local function limitHandForce(force: Vector3): Vector3
		if force.Magnitude > C.HandMaxForce then
			return force.Unit * C.HandMaxForce
		end
		return force
	end
	leftForce = limitHandForce(leftForce)
	rightForce = limitHandForce(rightForce)
	local reaction = -(leftForce + rightForce)
	-- Cap the pair as a pair. Clamping only the avatar reaction would break the
	-- equal/opposite invariant when both handles are near their individual caps.
	if reaction.Magnitude > C.ReactionMaxForce then
		local scale = C.ReactionMaxForce / reaction.Magnitude
		leftForce = leftForce * scale
		rightForce = rightForce * scale
		reaction = reaction * scale
	end
	local chassisRotationInv = chassis.CFrame.Rotation:Inverse()
	local leftRotationInv = self.forceLeft.Attachment0
		and self.forceLeft.Attachment0.WorldCFrame.Rotation:Inverse() or chassisRotationInv
	local rightRotationInv = self.forceRight.Attachment0
		and self.forceRight.Attachment0.WorldCFrame.Rotation:Inverse() or chassisRotationInv
	self.forceLeft.Force = leftRotationInv * leftForce
	self.forceRight.Force = rightRotationInv * rightForce

	if self.rootAttachment then
		self.reactionForce.Force = self.rootAttachment.WorldCFrame.Rotation:Inverse() * reaction
	else
		self.reactionForce.Force = Vector3.zero
	end

	local d = self.driveState
	if d then
		d.pushAccel = grounded and push or 0
		d.pushEffort = grounded and math.clamp(math.abs(push) / P.Accel, 0, 1) or 0
		d.steerEffort = steerEffort
		d.gripEngaged = self.gripEngaged
	end
end

function CharacterCoupling:_release()
	if self.released then
		return
	end
	self.released = true
	self.gripEngaged = false
	for _, force in ipairs({ self.forceLeft, self.forceRight, self.reactionForce }) do
		if force then
			force.Force = Vector3.zero
		end
	end
	if self.stancePosition then
		self.stancePosition.MaxForce = 0
	end
	if self.stanceGyro then
		self.stanceGyro.MaxTorque = 0
	end
	for _, constraint in pairs(self.handConstraints) do
		constraint.position.MaxForce = 0
		constraint.orientation.MaxTorque = 0
	end
	if self.humanoid and self.humanoid.Parent then
		self.humanoid.PlatformStand = self.savedPlatformStand ~= nil and self.savedPlatformStand or false
		self.humanoid.WalkSpeed = self.savedWalkSpeed or 16
		if self.savedAutoRotate ~= nil then
			self.humanoid.AutoRotate = self.savedAutoRotate
		end
	end
	for _, track in pairs(self.tracks) do
		pcall(function()
			track:Stop(0.1)
		end)
	end
	self.currentTrack = nil
	if self.driveState then
		self.driveState.couplePhase = "released"
		self.driveState.animationState = "released"
		self.driveState.gripEngaged = false
	end
end

function CharacterCoupling:_step(dt: number)
	if self.released or self.destroyed then
		return
	end
	local humanoid, root = self.humanoid, self.root
	if not humanoid or not root or not self.rootAttachment then
		return
	end
	if humanoid.Health <= 0 then
		return
	end
	dt = clamp(dt or 1 / 60, 1 / 240, 0.1)
	local d = self.driveState or {}
	local speed = d.flatSpeed or d.speed or 0
	local groundedNow = d.grounded ~= false

	if groundedNow and not self.prevGrounded and math.abs(d.vy or 0) > 24 then
		self.landDip = clamp(math.abs(d.vy) / 110, 0.15, 1)
	end
	self.prevGrounded = groundedNow
	self.landDip *= math.exp(-6 * dt)
	local dipOffset = CFrame.new(0, -0.2 * self.landDip, -0.35)
	local dipPitch = CFrame.Angles(0.28 * self.landDip, 0, 0)

	-- Measure both hand contacts. A short grace period lets the constraints
	-- pull a newly spawned avatar into position before drive effort is allowed.
	if self.gripGrace > 0 then
		self.gripGrace = math.max(0, self.gripGrace - dt)
	end
	local function handDistance(att: Attachment?, grip: Attachment?): number
		if not att or not grip or not att.Parent or not grip.Parent then
			return math.huge
		end
		local handPart = att.Parent :: BasePart
		local cartPart = grip.Parent :: BasePart
		local handWorld = handPart.CFrame * att.Position
		local gripWorld = cartPart.CFrame * grip.Position
		return (handWorld - gripWorld).Magnitude
	end
	local activeLeftGrip = self.phase == "Hang" and self.cartHandGrips.hangLeft or self.cartHandGrips.left
	local activeRightGrip = self.phase == "Hang" and self.cartHandGrips.hangRight or self.cartHandGrips.right
	self.leftDistance = handDistance(self.handAttachments.Left, activeLeftGrip)
	self.rightDistance = handDistance(self.handAttachments.Right, activeRightGrip)
	if self.hasHandGrips then
		if self.gripGrace <= 0 then
			if self.gripEngaged and (self.leftDistance > C.GripBreakDistance or self.rightDistance > C.GripBreakDistance) then
				self.gripEngaged = false
			elseif not self.gripEngaged and self.leftDistance < C.GripReattachDistance and self.rightDistance < C.GripReattachDistance then
				self.gripEngaged = true
			end
		end
	else
		-- Root-only fallback contacts use the same distance hysteresis as hands.
		if self.gripGrace <= 0 then
			if self.gripEngaged and (self.leftDistance > C.GripBreakDistance or self.rightDistance > C.GripBreakDistance) then
				self.gripEngaged = false
			elseif not self.gripEngaged and self.leftDistance < C.GripReattachDistance and self.rightDistance < C.GripReattachDistance then
				self.gripEngaged = true
			end
		end
	end
	if d then
		d.gripLeft = self.leftDistance == math.huge and 0 or self.leftDistance
		d.gripRight = self.rightDistance == math.huge and 0 or self.rightDistance
		d.gripEngaged = self.gripEngaged
	end

	if self.gripEngaged and (not groundedNow or speed > HANG_ON_SPEED) then
		if self.phase ~= "Hang" then
			self:_applyPhase("Hang", false)
		end
	elseif self.phase == "Hang" and groundedNow and speed < HANG_OFF_SPEED then
		self:_applyPhase("Push", false)
	end

	local animationKey: string? = "run"
	local animationSpeed = clamp(speed / C.RunSpeedReference, 0.35, 2.4)
	local lean = 0
	local roll = 0
	if self.phase == "Hang" then
		animationKey = "dangle"
		animationSpeed = clamp(speed / C.HangAnimationSpeed, 0.8, 1.8)
		if (d.steer or 0) > 0.18 and self.tracks.hangR then
			animationKey = "hangR"
		elseif (d.steer or 0) < -0.18 and self.tracks.hangL then
			animationKey = "hangL"
		elseif (d.throttle or 0) > 0.4 and self.tracks.hangAccel then
			animationKey = "hangAccel"
		end
		local swing = clamp(-(d.slip or 0) * C.HangRollSwing, -0.7, 0.7)
		self.rootAttachment.CFrame = dipOffset
			* CFrame.Angles(-(C.HangPitchBack - 0.12) + 0.28 * self.landDip, 0, swing)
	elseif (d.brake or 0) > 0.15 and speed > 2.5 then
		animationKey = self.tracks.brace and "brace" or (self.tracks.idle and "idle" or "run")
		animationSpeed = self.tracks.brace and 1 or clamp(speed / C.RunSpeedReference, 0.25, 1.2)
		lean = -0.14 * (d.brake or 0)
		roll = clamp(-(d.slip or 0) * C.PushRollGain, -C.PushRollMax, C.PushRollMax)
	elseif math.abs(d.steer or 0) > 0.15 and speed > 2.5 then
		if (d.steer or 0) > 0 and self.tracks.pushR then
			animationKey = "pushR"
		elseif (d.steer or 0) < 0 and self.tracks.pushL then
			animationKey = "pushL"
		else
			animationKey = "run"
		end
		animationSpeed = clamp(speed / C.RunSpeedReference, 0.4, 2.0)
		roll = clamp(-(d.steer or 0) * 0.12 - (d.slip or 0) * C.PushRollGain, -C.PushRollMax, C.PushRollMax)
		lean = (d.throttle or 0) * C.PushLeanMax
	elseif speed < 2.5 and (d.throttle or 0) < 0.05 then
		animationKey = self.tracks.idle and "idle" or nil
		animationSpeed = 1
	else
		animationKey = "run"
		animationSpeed = clamp(speed / C.RunSpeedReference, 0.35, 2.4)
		lean = (d.throttle or 0) * C.PushLeanMax
		roll = clamp(-(d.slip or 0) * C.PushRollGain, -C.PushRollMax, C.PushRollMax)
	end
	if self.phase ~= "Hang" then
		self.rootAttachment.CFrame = dipOffset * dipPitch * CFrame.Angles(-lean, 0, roll)
	end

	local chassis = self.cart and self.cart.PrimaryPart
	local target = self.phase == "Hang" and self.dangleAtt or self.runAtt
	local targetPart = target and target.Parent and (target.Parent :: BasePart) or nil

	-- Update the avatar-only stance target. There is deliberately no attachment
	-- from this target to the cart and no force applied to the chassis here.
	if self.stancePosition and self.stanceGyro and chassis and targetPart and target then
		local stanceTarget = targetPart.CFrame
			* (target.Position + Vector3.new(0, 0, 0.35))
		local stanceCF = CFrame.new(stanceTarget, stanceTarget + chassis.CFrame.LookVector)
		if self.phase == "Hang" then
			stanceCF *= CFrame.Angles(-C.HangPitchBack * 0.35, 0, 0)
		else
			stanceCF *= CFrame.Angles(-lean * 0.35, 0, roll * 0.35)
		end
		self.stancePosition.Position = stanceTarget
		self.stanceGyro.CFrame = stanceCF
	end
	-- A broken contact must not keep a full-speed run cycle playing. Fall back
	-- to idle/brace presentation until both hands reattach.
	if not self.gripEngaged then
		animationKey = self.tracks.idle and "idle" or nil
		animationSpeed = 0.5
	end
	self.animationState = animationKey or "idle"
	if d then
		d.animationState = self.animationState
		d.animationSpeed = animationSpeed
	end
	self:_play(animationKey, animationSpeed)

	-- Watchdog: release only after a sustained loss of contact, never freeze the
	-- player in place. Reset can explicitly re-engage the coupling. Measure the
	-- active hand pair, including the root-only fallback attachments.
	local activeLeft = self.phase == "Hang" and self.cartHandGrips.hangLeft or self.cartHandGrips.left
	local activeRight = self.phase == "Hang" and self.cartHandGrips.hangRight or self.cartHandGrips.right
	if activeLeft and activeRight and self.handAttachments.Left and self.handAttachments.Right then
		local leftWorld = activeLeft.Parent.CFrame * activeLeft.Position
		local rightWorld = activeRight.Parent.CFrame * activeRight.Position
		local contactMidpoint = (leftWorld + rightWorld) * 0.5
		local distance = (root.Position - contactMidpoint).Magnitude
		if d then
			d.coupleDistance = distance
		end
		if speed > C.StuckSpeed and distance > C.StuckDistance then
			self.stuckTime += dt
			if self.stuckTime > C.StuckTime then
				warn(string.format("[CartCoupling] grip lost at %.0f studs/s; releasing", speed))
				self:_release()
			end
		else
			self.stuckTime = 0
		end
	end
end

function CharacterCoupling:reset()
	if self.destroyed or not self.root or not self.runAtt or not self.cart then
		return
	end
	local chassis = self.cart.PrimaryPart
	if not chassis then
		return
	end
	self.released = false
	self.gripEngaged = true
	self.gripGrace = 0.75
	self.stuckTime = 0
	if self.stancePosition then
		self.stancePosition.MaxForce = C.StanceMaxForce
	end
	if self.stanceGyro then
		self.stanceGyro.MaxTorque = C.OrientationMaxTorque
	end
	for _, constraint in pairs(self.handConstraints) do
		constraint.position.MaxForce = C.HandMaxForce
		constraint.orientation.MaxTorque = C.HandMaxTorque
	end
	if self.humanoid and self.humanoid.Parent then
		self.humanoid.PlatformStand = true
		self.humanoid.WalkSpeed = 0
		self.humanoid.AutoRotate = false
	end
	local targetPart = self.runAtt.Parent :: BasePart
	local target = targetPart.CFrame * self.runAtt.Position
	self.root.AssemblyLinearVelocity = Vector3.zero
	self.root.AssemblyAngularVelocity = Vector3.zero
	if self.player.Character then
		self.player.Character:PivotTo(CFrame.new(target, target + chassis.CFrame.LookVector))
	end
	self:_applyPhase("Push", true)
end

function CharacterCoupling:destroy()
	self.destroyed = true
	self.bindingId += 1
	for _, c in ipairs(self.conns) do
		c:Disconnect()
	end
	table.clear(self.conns)
	self:_clearCharacter()
end

return CharacterCoupling
