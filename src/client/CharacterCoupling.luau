--!nonstrict
--[[
	CharacterCoupling  (v0.6 — the "he actually comes with the cart" version)

	WHAT WENT WRONG BEFORE
	  * v0.4: the script called humanoid:Move() every frame so the run animation
	    would play. A walking humanoid is an engine - it pushed the cart forever,
	    so you could never stop.
	  * v0.5: the fix removed the walking but left the humanoid standing under its
	    own control, so the coupling spring could not actually drag it. The cart
	    drove off and the player stayed behind.

	HOW IT WORKS NOW
	  * The body is PlatformStand (+ constraints). A PlatformStand humanoid is
	    driven purely by physics - AlignPosition/AlignOrientation move it, and no
	    humanoid state machine fights back. This is rigid-agnostic: R15, R6 and
	    Rthro all work, because nothing here touches a rig's joints or names.
	  * The player's WASD is NOT hijacked: a PlatformStand humanoid ignores
	    movement input by itself, so there is no PlayerModule fiddling and no way
	    to leave someone frozen with disabled controls.
	  * The grip points are built at runtime from the character's own standing
	    height, so a tall Rthro avatar and a short R6 avatar both land correctly.
	  * Animations are played by hand (run cycle while pushing, dangling freefall
	    pose once the feet leave the ground) with the rig-appropriate asset ids.
	  * Watchdog: if the cart is fast and the character is somehow not keeping up,
	    the coupling releases itself and warns instead of dragging the player.
]]

local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local shared = ReplicatedStorage:WaitForChild("CartGame")
local CartConfig = require(shared:WaitForChild("CartConfig"))
local P = CartConfig.Physics
local C = CartConfig.Coupling

local HANG_ON_SPEED = P.AirSpeedForHang
local HANG_OFF_SPEED = P.AirSpeedForHang - 9 -- hysteresis so it doesn't flicker

-- Roblox's own animations, so no uploads are needed.
local ANIM = {
	R15 = { run = "rbxassetid://507767714", dangle = "rbxassetid://507767968" },
	R6 = { run = "rbxassetid://180426354", dangle = "rbxassetid://180436148" },
}

-- Best source of truth: the animation ids the character's own Animate script is
-- using. Whatever rig the player has (R15, R6, Rthro, custom), those always fit.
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

local STUCK_DISTANCE = C.StuckDistance -- studs behind the grip before we give up
local STUCK_SPEED = C.StuckSpeed

local CharacterCoupling = {}
CharacterCoupling.__index = CharacterCoupling

-- ── Setup ────────────────────────────────────────────────────────────────────
function CharacterCoupling.new(player: Player, cart: Model, driveState): any
	local self = setmetatable({}, CharacterCoupling)
	self.player = player
	self.cart = cart
	self.driveState = driveState
	self.phase = "Push"
	self.prevGrounded = true
	self.landDip = 0

	self.humanoid = nil
	self.root = nil
	self.rootAttachment = nil
	self.alignPosition = nil
	self.alignOrientation = nil
	self.runAtt = nil
	self.dangleAtt = nil
	self.runtimeGrips = {}
	self.tracks = {}
	self.stuckTime = 0
	self.released = false
	self.destroyed = false
	self.diedConn = nil
	self.savedWalkSpeed = nil
	self.savedAutoRotate = nil
	self.conns = {}

	if driveState then
		driveState.couplePhase = "none"
		driveState.coupleDistance = 0
	end

	table.insert(self.conns, player.CharacterAdded:Connect(function(character)
		self:_bindCharacter(character)
	end))
	if player.Character then
		self:_bindCharacter(player.Character)
	end

	table.insert(self.conns, RunService.RenderStepped:Connect(function(dt)
		self:_step(dt)
	end))

	return self
end

-- ── Cleanup ──────────────────────────────────────────────────────────────────
function CharacterCoupling:_clearCharacter()
	if self.diedConn then
		self.diedConn:Disconnect()
		self.diedConn = nil
	end
	for _, inst in ipairs({ self.alignPosition, self.alignOrientation, self.rootAttachment }) do
		if inst then
			inst:Destroy()
		end
	end
	for _, att in ipairs(self.runtimeGrips) do
		if att and att.Parent then
			att:Destroy()
		end
	end
	table.clear(self.runtimeGrips)

	for _, track in pairs(self.tracks) do
		pcall(function()
			track:Stop(0.1)
		end)
	end
	table.clear(self.tracks)

	if self.humanoid and self.humanoid.Parent then
		self.humanoid.PlatformStand = false
		self.humanoid.WalkSpeed = self.savedWalkSpeed or 16
		if self.savedAutoRotate ~= nil then
			self.humanoid.AutoRotate = self.savedAutoRotate
		end
	end
	self.savedWalkSpeed = nil
	self.savedAutoRotate = nil

	self.alignPosition = nil
	self.alignOrientation = nil
	self.rootAttachment = nil
	self.humanoid = nil
	self.root = nil
end

-- ── Animations ───────────────────────────────────────────────────────────────
function CharacterCoupling:_loadTrack(humanoid: Humanoid, id: string): any
	local animator = humanoid:FindFirstChildOfClass("Animator")
	if not animator or id == "" then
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

function CharacterCoupling:_play(key: string, speedScale: number)
	local track = self.tracks[key]
	if not track then
		return
	end
	for otherKey, other in pairs(self.tracks) do
		if otherKey ~= key and other.IsPlaying then
			other:Stop(0.15)
		end
	end
	if not track.IsPlaying then
		track:Play(0.15)
	end
	track:AdjustSpeed(speedScale)
end

-- ── Bind ─────────────────────────────────────────────────────────────────────
function CharacterCoupling:_bindCharacter(character: Model)
	task.spawn(function()
		local humanoid = character:WaitForChild("Humanoid", 10)
		local root = character:WaitForChild("HumanoidRootPart", 10)
		if self.destroyed then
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

		-- the cart's own grips, used only for their Z (how far behind to stand)
		self.cartPushGrip = chassis:FindFirstChild("GripPush")
		self.cartHangGrip = chassis:FindFirstChild("GripHang")
		if not self.cartPushGrip then
			warn("[CartCoupling] cart has no GripPush attachment - coupling disabled")
			return
		end

		local S = self.cart:GetAttribute("Scale") or CartConfig.Rig.Scale or 1
		local rideHeight = chassis.Size.Y * 0.5          -- the collider reaches the ground
		local groundY = chassis.Position.Y - rideHeight
		local pushZ = self.cartPushGrip.Position.Z
		local hangZ = self.cartHangGrip and self.cartHangGrip.Position.Z or (pushZ + 0.65 * S)

		-- how tall is THIS character when it stands? measured, not assumed, so
		-- R15, R6, Rthro and scaled avatars all end up at the right height.
		local standHeight = 3.0
		do
			local params = RaycastParams.new()
			params.FilterType = Enum.RaycastFilterType.Exclude
			params.FilterDescendantsInstances = { character }
			local hit = workspace:Raycast(root.Position, Vector3.new(0, -8, 0), params)
			if hit then
				standHeight = math.clamp(root.Position.Y - hit.Position.Y, 1.5, 6.5)
			else
				standHeight = math.clamp(humanoid.HipHeight + root.Size.Y * 0.5, 1.5, 6.5)
			end
		end

		local rootWorldY = groundY + standHeight
		local localRootY = chassis.CFrame:PointToObjectSpace(
			Vector3.new(root.Position.X, rootWorldY, root.Position.Z)).Y

		-- ── stand behind the handle ──────────────────────────────────────────
		do
			local gripWorld = chassis.CFrame * Vector3.new(0, localRootY, pushZ)
			local flat = Vector3.new(gripWorld.X, rootWorldY, gripWorld.Z)
			local face = flat + chassis.CFrame.LookVector
			character:PivotTo(CFrame.new(flat, face))
		end

		-- ── runtime grip attachments (same world height as the chest) ────────
		local function makeGrip(name: string, localY: number, localZ: number): Attachment
			local att = Instance.new("Attachment")
			att.Name = name
			att.Position = Vector3.new(0, localY, localZ)
			att.Parent = chassis
			table.insert(self.runtimeGrips, att)
			return att
		end

		self.runAtt = makeGrip("CartGripRun", localRootY, pushZ)
		self.dangleAtt = makeGrip("CartGripDangle", localRootY - 0.55 * S, hangZ)

		-- ── the character's side of the constraint ───────────────────────────
		local attach = Instance.new("Attachment")
		attach.Name = "CartGrip"
		attach.CFrame = CFrame.new(0, 0, 0)
		attach.Parent = root
		self.rootAttachment = attach

		local ap = Instance.new("AlignPosition")
		ap.Name = "CartCouplePosition"
		ap.Mode = Enum.PositionAlignmentMode.TwoAttachments
		ap.Attachment0 = attach
		ap.Attachment1 = self.runAtt
		ap.ApplyAtCenterOfMass = false
		ap.MaxForce = C.PushMaxForce
		ap.Responsiveness = C.PushResponsiveness
		ap.Parent = root
		self.alignPosition = ap

		local ao = Instance.new("AlignOrientation")
		ao.Name = "CartCoupleOrientation"
		ao.Mode = Enum.OrientationAlignmentMode.TwoAttachments
		ao.Attachment0 = attach
		ao.Attachment1 = self.runAtt
		ao.MaxTorque = C.OrientationMaxTorque
		ao.Responsiveness = C.PushOrientationResponsiveness
		ao.RigidityEnabled = false
		ao.ReactionTorqueEnabled = false
		ao.Parent = root
		self.alignOrientation = ao

		-- ── hand the body over to physics ────────────────────────────────────
		self.savedAutoRotate = humanoid.AutoRotate
		self.savedWalkSpeed = humanoid.WalkSpeed
		humanoid.AutoRotate = false
		humanoid.WalkSpeed = 0
		humanoid.PlatformStand = true -- WASD is ignored from here on
		self.released = false
		self.stuckTime = 0

		-- ── animations ───────────────────────────────────────────────────────
		-- Custom clips from CartConfig.Coupling.Animations win when set (the
		-- slots existed since v0.6 but were never read); otherwise the
		-- character's own Animate-script clips, then built-in fallbacks.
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
		local hangLId = pick(cfgAnim.HangTurnLeft, "fall", dangleId)
		local hangRId = pick(cfgAnim.HangTurnRight, "fall", dangleId)
		self.tracks.run = self:_loadTrack(humanoid, runId)
		self.tracks.idle = idleId ~= "" and self:_loadTrack(humanoid, idleId) or nil
		self.tracks.dangle = self:_loadTrack(humanoid, dangleId)
		self.tracks.hangAccel = (cfgAnim.HangAccel and cfgAnim.HangAccel ~= "")
			and self:_loadTrack(humanoid, cfgAnim.HangAccel) or nil
		self.tracks.hangL = self:_loadTrack(humanoid, hangLId)
		self.tracks.hangR = self:_loadTrack(humanoid, hangRId)
		if not self.tracks.run then
			warn("[CartCoupling] run animation failed to load for " .. rigKey)
		end

		self.phase = "Push"
		self:_applyPhase("Push", true)

		self.diedConn = humanoid.Died:Connect(function()
			self:_clearCharacter()
		end)
	end)
end

-- ── Phases ───────────────────────────────────────────────────────────────────
function CharacterCoupling:_applyPhase(phase: string, force: boolean)
	if self.released then
		return -- watchdog released: stay released until rebind
	end
	if phase == self.phase and not force then
		return
	end
	self.phase = phase
	local ap, ao, attach = self.alignPosition, self.alignOrientation, self.rootAttachment
	local d = self.driveState

	if phase == "Hang" then
		if ap then
			ap.Attachment1 = self.dangleAtt
			ap.Responsiveness = C.HangResponsiveness
			ap.MaxForce = C.HangMaxForce
		end
		if ao then
			ao.Attachment1 = self.dangleAtt
			ao.Responsiveness = C.HangOrientationResponsiveness
		end
		if attach then
			attach.CFrame = CFrame.new(0, 0, -0.35) * CFrame.Angles(-C.HangPitchBack, 0, 0)
		end
		self:_play("dangle", 1.2)
	else
		if ap then
			ap.Attachment1 = self.runAtt
			ap.Responsiveness = C.PushResponsiveness
			ap.MaxForce = C.PushMaxForce
		end
		if ao then
			ao.Attachment1 = self.runAtt
			ao.Responsiveness = C.PushOrientationResponsiveness
		end
		if attach then
			attach.CFrame = CFrame.new(0, 0, -0.35)
		end
		self:_play("run", 0.8)
	end

	if d then
		d.couplePhase = phase
	end
end

-- ── Per frame ────────────────────────────────────────────────────────────────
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

	local d = self.driveState or {}
	local speed = d.speed or 0

	-- landing absorb: on touchdown from a real fall, dip the root attachment
	-- for a few frames (procedural crouch under the real clips)
	local groundedNow = d.grounded ~= false
	if groundedNow and not self.prevGrounded then
		local fallV = math.abs(d.vy or 0)
		if fallV > 24 then
			self.landDip = math.clamp(fallV / 110, 0.15, 1)
		end
	end
	self.prevGrounded = groundedNow
	self.landDip = self.landDip * math.exp(-6 * dt)
	local dipOffset = CFrame.new(0, -0.2 * self.landDip, -0.35)
	local dipPitch = CFrame.Angles(0.28 * self.landDip, 0, 0)

	-- phase switch with hysteresis
	if self.phase == "Push" and speed > HANG_ON_SPEED then
		self:_applyPhase("Hang", false)
	elseif self.phase == "Hang" and speed < HANG_OFF_SPEED then
		self:_applyPhase("Push", false)
	end

	if self.phase == "Hang" then
		-- bank into the slide so he whips through corners
		local swing = math.clamp(-(d.slip or 0) * C.HangRollSwing, -0.7, 0.7)
		self.rootAttachment.CFrame = dipOffset
			* CFrame.Angles(-(C.HangPitchBack - 0.12) + 0.28 * self.landDip, 0, swing)
		-- clip choice: straight-line accel clip, else lean into the turn side
		local hangKey = "dangle"
		if (d.slip or 0) > 0.12 and self.tracks.hangR then
			hangKey = "hangR"
		elseif (d.slip or 0) < -0.12 and self.tracks.hangL then
			hangKey = "hangL"
		elseif (d.throttle or 0) > 0.4 and self.tracks.hangAccel then
			hangKey = "hangAccel"
		end
		self:_play(hangKey, math.clamp(speed / 45, 0.8, 1.8))
	else
		if speed < 2.5 and (d.throttle or 0) < 0.05 and self.tracks.idle then
			-- standing at the handle instead of running on the spot
			self:_play("idle", 1)
		else
			-- run cycle speed follows the real speed, so the legs do not skate
			self:_play("run", math.clamp(speed / 15, 0.5, 2.4))
		end

		-- lean INTO the push when throttling, brace back under braking, roll
		-- with the corner: the extra "animations" done with the constraint's
		-- own orientation instead of an asset.
		local lean = math.clamp((d.throttle or 0) * C.PushLeanMax, 0, C.PushLeanMax)
			- math.clamp((d.brake or 0) * 0.14, 0, 0.14)
		local roll = math.clamp(-(d.slip or 0) * C.PushRollGain, -C.PushRollMax, C.PushRollMax)
		self.rootAttachment.CFrame = dipOffset * dipPitch * CFrame.Angles(-lean, 0, roll)
	end

	-- ── watchdog: never leave the player behind, never freeze them ───────────
	local target = (self.phase == "Hang") and self.dangleAtt or self.runAtt
	if target and target.Parent then
		local gripWorld = (target.Parent :: BasePart).CFrame * target.Position
		local distance = (root.Position - gripWorld).Magnitude
		if d then
			d.coupleDistance = distance
		end
		if speed > STUCK_SPEED and distance > STUCK_DISTANCE then
			self.stuckTime = self.stuckTime + dt
			if self.stuckTime > C.StuckTime and not self.released then
				self.released = true
				warn(string.format(
					"[CartCoupling] character is %.0f studs behind at %.0f studs/s - releasing the coupling",
					distance, speed))
				if self.alignPosition then
					self.alignPosition.MaxForce = 0
				end
				if self.alignOrientation then
					self.alignOrientation.MaxTorque = 0
				end
				humanoid.PlatformStand = false
				humanoid.WalkSpeed = self.savedWalkSpeed or 16
				if self.savedAutoRotate ~= nil then
					humanoid.AutoRotate = self.savedAutoRotate
				end
				for _, track in pairs(self.tracks) do
					pcall(function()
						track:Stop(0.1)
					end)
				end
				if d then
					d.couplePhase = "released"
				end
			end
		else
			self.stuckTime = 0
		end
	end
end

function CharacterCoupling:destroy()
	self.destroyed = true
	for _, c in ipairs(self.conns) do
		c:Disconnect()
	end
	table.clear(self.conns)
	self:_clearCharacter()
end

return CharacterCoupling
