--!nonstrict
--[[
	CartServer  (v2)
	- optionally generates the big test arena (CartConfig.Arena.BuildArena)
	- gives every player their own cart, spawned on a pad in workspace.CartSpawns
	- hands network ownership of the cart to that player, so the client-side
	  physics forces replicate smoothly instead of fighting the server
	- resets carts that fall out of the world

	NOTE ON AUTHORITY
	This is a prototype: the owner's client is authoritative over its own cart.
	Before shipping, validate the cart's speed/position on the server (easy first
	step: sample AssemblyLinearVelocity at 4 Hz and snapshot-reset obvious cheats).
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local DataStoreService = game:GetService("DataStoreService")

local shared = ReplicatedStorage:WaitForChild("CartGame")
local CartConfig = require(shared:WaitForChild("CartConfig"))
local CartRig = require(shared:WaitForChild("CartRig"))
local CartUpgrades = require(shared:WaitForChild("CartUpgrades"))
local ArenaBuilder = require(script.Parent:WaitForChild("ArenaBuilder"))

local RESET_Y = -80
local AU = CartConfig.Authority

-- ── Meta: best score + chosen theme, persisted per player (v0.7) ────────────
local cartsFolderRef = nil
local metaRemote = Instance.new("RemoteEvent")
metaRemote.Name = "CartMeta"
metaRemote.Parent = ReplicatedStorage

local metaStore = nil
pcall(function()
	metaStore = DataStoreService:GetDataStore("CartGameMeta_v1")
end)

local bestByPlayer: { [Player]: number } = {}
local pointsByPlayer: { [Player]: number } = {}
local themeByPlayer: { [Player]: string } = {}
local themeRevisionByPlayer: { [Player]: number } = {}
local lastSaveAt: { [Player]: number } = {}
local ALLOWED_THEMES = { Classic = true, Rusty = true, Neon = true, MallCop = true }

local function cartOf(player: Player)
	return cartsFolderRef and cartsFolderRef:FindFirstChild("Cart_" .. tostring(player.UserId))
end

local function applyThemeToCart(cart, themeName)
	local palettes = CartConfig.Rig.Themes or {}
	local currentName = cart:GetAttribute("Theme") or "Classic"
	local current = palettes[currentName] or palettes.Classic
	local target = palettes[themeName]
	if not current or not target then
		return false
	end
	for _, d in ipairs(cart:GetDescendants()) do
		if d:IsA("BasePart") then
			local paletteKey = nil
			-- Prefer the advertised current palette, but fall back to every
			-- palette: a fast second theme press can arrive before the old
			-- attribute replication catches up with the parts already recolored.
			for key, color in pairs(current) do
				if d.Color == color then
					paletteKey = key
					break
				end
			end
			if not paletteKey then
				for _name, palette in pairs(palettes) do
					for key, color in pairs(palette) do
						if d.Color == color then
							paletteKey = key
							break
						end
					end
					if paletteKey then
						break
					end
				end
			end
			if paletteKey and target[paletteKey] then
				d.Color = target[paletteKey]
			end
		end
	end
	cart:SetAttribute("Theme", themeName)
	return true
end

local function ensureLeaderstats(player: Player)
	local existing = player:FindFirstChild("leaderstats")
	if existing then
		return existing
	end
	local folder = Instance.new("Folder")
	folder.Name = "leaderstats"
	local points = Instance.new("IntValue")
	points.Name = "Points"
	points.Value = pointsByPlayer[player] or 0
	points.Parent = folder
	local best = Instance.new("IntValue")
	best.Name = "Best"
	best.Value = bestByPlayer[player] or 0
	best.Parent = folder
	folder.Parent = player
	return folder
end

local function saveMeta(player: Player, force: boolean)
	if not metaStore then
		return
	end
	local now = os.clock()
	if not force and now - (lastSaveAt[player] or -99) < 10 then
		return
	end
	lastSaveAt[player] = now
	local key = "u_" .. tostring(player.UserId)
	local data = { best = bestByPlayer[player] or 0, theme = themeByPlayer[player] }
	if force then
		pcall(function()
			metaStore:SetAsync(key, data)
		end)
	else
		task.spawn(function()
			pcall(function()
				metaStore:SetAsync(key, data)
			end)
		end)
	end
end

local function loadMeta(player: Player)
	ensureLeaderstats(player)
	if not metaStore then
		return
	end
	task.spawn(function()
		local ok, data = pcall(function()
			return metaStore:GetAsync("u_" .. tostring(player.UserId))
		end)
		if not ok or type(data) ~= "table" or not player.Parent then
			return
		end
		if type(data.best) == "number" and data.best > 0 then
			bestByPlayer[player] = math.floor(data.best)
			player:SetAttribute("BestScore", bestByPlayer[player])
			local ls = ensureLeaderstats(player)
			local bestVal = ls:FindFirstChild("Best")
			if bestVal then
				bestVal.Value = bestByPlayer[player]
			end
		end
		if type(data.theme) == "string" and ALLOWED_THEMES[data.theme] then
			themeByPlayer[player] = data.theme
			local cart = cartOf(player)
			if cart then
				applyThemeToCart(cart, data.theme)
			end
		end
	end)
end

metaRemote.OnServerEvent:Connect(function(player, payload)
	if type(payload) ~= "table" then
		return
	end
	if payload.kind == "score" then
		local score = math.clamp(math.floor(tonumber(payload.score) or 0), 0, 10000000)
		local best = math.clamp(math.floor(tonumber(payload.best) or 0), 0, 10000000)
		local curBest = bestByPlayer[player] or 0
		if best > curBest and best <= curBest + 100000 then
			bestByPlayer[player] = best
			player:SetAttribute("BestScore", best)
			local ls = ensureLeaderstats(player)
			local bestVal = ls:FindFirstChild("Best")
			if bestVal then
				bestVal.Value = best
			end
		end
		local curPoints = pointsByPlayer[player] or 0
		if score > curPoints and score <= curPoints + 100000 then
			pointsByPlayer[player] = score
			local ls = ensureLeaderstats(player)
			local ptsVal = ls:FindFirstChild("Points")
			if ptsVal then
				ptsVal.Value = score
			end
		end
		saveMeta(player, false)
	elseif payload.kind == "impact" then
		-- Impact is cosmetic, but it still needs a server-replicated event:
		-- client-written attributes are only a local prediction channel.
		local cart = cartOf(player)
		local impactId = tonumber(payload.impactId)
		local strength = tonumber(payload.strength)
		if cart and type(impactId) == "number" and impactId > 0 and impactId < 1000000000
			and type(strength) == "number" and strength == strength then
			impactId = math.floor(impactId)
			strength = math.clamp(strength, 0.1, 1)
			cart:SetAttribute("ImpactId", impactId)
			cart:SetAttribute("ImpactStrength", strength)
			metaRemote:FireAllClients({
				kind = "impact", ownerUserId = player.UserId,
				impactId = impactId, strength = strength,
			})
		end
	elseif payload.kind == "bell" then
		if cartOf(player) then
			metaRemote:FireAllClients({ kind = "bell", ownerUserId = player.UserId })
		end
	elseif payload.kind == "themeCycle" then
		-- Cycle from the server's current choice, not a possibly stale client
		-- attribute. Each request gets a revision so late acknowledgements cannot
		-- overwrite a newer theme on any client.
		local cart = cartOf(player)
		local current = themeByPlayer[player]
			or (cart and cart:GetAttribute("Theme"))
			or CartConfig.Rig.DefaultTheme or "Classic"
		local order = CartConfig.Rig.ThemeOrder or { "Classic", "Rusty", "Neon", "MallCop" }
		if #order > 0 then
			local index = 0
			for i, name in ipairs(order) do
				if name == current then
					index = i
					break
				end
			end
			local nextTheme = order[(index % #order) + 1]
			themeByPlayer[player] = nextTheme
			local revision = (themeRevisionByPlayer[player] or 0) + 1
			themeRevisionByPlayer[player] = revision
			if cart and applyThemeToCart(cart, nextTheme) then
				metaRemote:FireAllClients({
					kind = "themeApplied", ownerUserId = player.UserId,
					theme = nextTheme, revision = revision,
				})
			end
			saveMeta(player, true)
		end
	end
end)

-- replicated cart audio beds (other players hear your cart; the owner's
-- CartAudio adopts these instances instead of creating local ones)
local function createCartAudio(cart: Model)
	local chassis = cart.PrimaryPart
	if not chassis then
		return
	end
	local A = CartConfig.Audio
	local beds = {
		{ "Roll", A.Roll, true }, { "Drift", A.Drift, true },
		{ "Wind", A.Wind, true },
		{ "Impact", A.Impact, false }, { "Bell", A.Bell, false },
	}
	for _, entry in ipairs(beds) do
		local name, cfg, looped = entry[1], entry[2], entry[3]
		if cfg and cfg.Id and cfg.Id ~= "" and not chassis:FindFirstChild(name) then
			local snd = Instance.new("Sound")
			snd.Name = name
			snd.SoundId = cfg.Id
			snd.Volume = 0
			snd.Looped = looped and true or false
			snd.RollOffMode = Enum.RollOffMode.InverseTapered
			snd.RollOffMinDistance = 14
			snd.RollOffMaxDistance = 170
			snd:SetAttribute("ReplicatedAudio", true)
			snd.Parent = chassis
		end
	end
end

-- Per-cart server state (module scope so resetCart / PlayerRemoving can clean up).
local lastPos: { [Model]: Vector3 } = {}
local violations: { [Model]: number } = {}
local lastTripAt: { [Model]: number } = {}
local allocatedSlots: { [Player]: number } = {}
local arenaPadCFs = nil -- { CFrame } from ArenaBuilder when BuildArena is on

local function ensure(parent: Instance, name: string, className: string): Instance
	local existing = parent:FindFirstChild(name)
	if existing then
		return existing
	end
	local inst = Instance.new(className)
	inst.Name = name
	inst.Parent = parent
	return inst
end

-- ── World ────────────────────────────────────────────────────────────────────
if CartConfig.Arena.BuildArena then
	local arenaModel = ensure(workspace, "CartArena", "Model")
	if #arenaModel:GetChildren() == 0 then
		local arenaInfo = ArenaBuilder.build(arenaModel)
		if arenaInfo and arenaInfo.spawns then
			arenaPadCFs = arenaInfo.spawns
		end
	end
end

-- Spawn pads: use the CartSpawns folder if the place has one, otherwise make it.
local padsFolder = workspace:FindFirstChild("CartSpawns")
if not padsFolder then
	padsFolder = Instance.new("Folder")
	padsFolder.Name = "CartSpawns"
	padsFolder.Parent = workspace
	-- The generated arena already drew its own pads; only invent pads when
	-- there is no arena to take them from (avoids duplicates/z-fighting).
	for i = 1, 6 do
		if arenaPadCFs then
			break
		end
		local x = (i - 3.5) * 11
		local pad = Instance.new("Part")
		pad.Name = "CartPad" .. i
		pad.Size = Vector3.new(5, 0.5, 7)
		pad.CFrame = CFrame.new(x, 0.25, 26)
		pad.Anchored = true
		pad.CanCollide = false
		pad.CanQuery = false
		pad.Color = Color3.fromRGB(58, 61, 67)
		pad.Material = Enum.Material.Concrete
		pad.Transparency = 0.15
		pad.Parent = padsFolder
	end
end

local cartsFolder = ensure(workspace, "Carts", "Folder")
cartsFolderRef = cartsFolder

-- ── Traffic cones: knockable slalom props (v0.7) ─────────────────────────────
-- Server-owned dynamic models on the spawn-to-ramps line. CartDrive detects
-- cone hits via Chassis.Touched and scores them; cones that get punted too
-- far or knocked flat are quietly reset upright here.
do
	local conesFolder = ensure(workspace, "TrafficCones", "Folder")
	local coneHomes: { [Model]: CFrame } = {}
	local function makeCone(home: CFrame): Model
		local model = Instance.new("Model")
		model.Name = "TrafficCone"
		model:SetAttribute("Cone", true)
		local orange = Color3.fromRGB(232, 110, 40)
		local white = Color3.fromRGB(240, 242, 245)
		local function conePart(name, size, yOff, color)
			local partInst = Instance.new("Part")
			partInst.Name = name
			partInst.Size = size
			partInst.CFrame = home * CFrame.new(0, yOff, 0)
			partInst.Color = color
			partInst.Material = Enum.Material.SmoothPlastic
			partInst.Anchored = false
			partInst.CanCollide = true
			partInst.Parent = model
			return partInst
		end
		local base = conePart("ConeBase", Vector3.new(1.6, 0.3, 1.6), 0.15, orange)
		model.PrimaryPart = base
		for _, entry in ipairs({
			{ "ConeMid", Vector3.new(1.05, 1.0, 1.05), 0.8, orange },
			{ "ConeBand", Vector3.new(1.18, 0.28, 1.18), 0.82, white },
			{ "ConeTop", Vector3.new(0.55, 0.7, 0.55), 1.55, orange },
		}) do
			local partInst = conePart(entry[1], entry[2], entry[3], entry[4])
			local w = Instance.new("WeldConstraint")
			w.Part0 = base
			w.Part1 = partInst
			w.Parent = partInst
		end
		model.Parent = conesFolder
		coneHomes[model] = home
		return model
	end
	for _, xz in ipairs({
		{ -36, 36 }, { -24, 32 }, { -12, 36 }, { 0, 32 }, { 12, 36 }, { 24, 32 },
	}) do
		makeCone(CFrame.new(xz[1], 0, xz[2]))
	end
	task.spawn(function()
		while true do
			task.wait(4)
			for model, home in pairs(coneHomes) do
				local primary = model.PrimaryPart
				if primary and model.Parent then
					local tipped = primary.CFrame.UpVector.Y < 0.4
					local tooFar = (primary.Position - home.Position).Magnitude > 30
					if tipped or tooFar then
						primary.AssemblyLinearVelocity = Vector3.zero
						primary.AssemblyAngularVelocity = Vector3.zero
						model:PivotTo(home)
					end
				end
			end
		end
	end)
end

-- Player spawn: place one if the place doesn't already have one.
local hasSpawn = false
for _, d in ipairs(workspace:GetDescendants()) do
	if d:IsA("SpawnLocation") then
		hasSpawn = true
		break
	end
end
if not hasSpawn then
	local spawn = Instance.new("SpawnLocation")
	spawn.Name = "CartSpawn"
	spawn.Size = Vector3.new(8, 1, 8)
	spawn.CFrame = CFrame.new(0, 1, 40)
	spawn.Anchored = true
	spawn.Neutral = true
	spawn.Transparency = 0.4
	spawn.Parent = workspace
end

local function padCFrames(): { CFrame }
	if arenaPadCFs then
		local list = {}
		for i, cf in ipairs(arenaPadCFs) do
			list[i] = cf
		end
		table.sort(list, function(a, b)
			return a.Position.X < b.Position.X
		end)
		return list
	end
	local list = {}
	for _, pad in ipairs(padsFolder:GetChildren()) do
		if pad:IsA("BasePart") then
			list[#list + 1] = CFrame.new(pad.Position.X, pad.Position.Y + pad.Size.Y * 0.5, pad.Position.Z)
		end
	end
	if #list == 0 then
		list[1] = CFrame.new(0, 0.5, 26)
	end
	table.sort(list, function(a, b)
		return a.Position.X < b.Position.X
	end)
	return list
end

-- ── Cart lifecycle ───────────────────────────────────────────────────────────
local function cartNameFor(player: Player): string
	return "Cart_" .. tostring(player.UserId)
end

local function slotCFrame(player: Player): CFrame
	local pads = padCFrames()
	local slot = allocatedSlots[player]
	if not slot or slot > #pads then
		slot = (player.UserId % #pads) + 1
	end
	return pads[slot]
end

-- Lowest free pad slot for this player (wraps by UserId only when full).
local function allocateSlot(player: Player): number
	local pads = padCFrames()
	local used = {}
	for other, slot in pairs(allocatedSlots) do
		if other ~= player then
			used[slot] = true
		end
	end
	for i = 1, #pads do
		if not used[i] then
			return i
		end
	end
	return (player.UserId % #pads) + 1
end

local function giveNetworkOwnership(cart: Model, player: Player)
	local chassis = cart.PrimaryPart
	if not chassis then
		return
	end
	task.spawn(function()
		for _ = 1, 50 do
			if not cart.Parent or not player.Parent then
				return
			end
			local ok = pcall(function()
				chassis:SetNetworkOwner(player)
			end)
			if ok then
				return
			end
			task.wait(0.1)
		end
		warn("[CartServer] could not hand network ownership to", player.Name)
	end)
end

local function resetCart(cart: Model, cf: CFrame)
	local chassis = cart.PrimaryPart
	if not chassis then
		return
	end
	chassis.AssemblyLinearVelocity = Vector3.zero
	chassis.AssemblyAngularVelocity = Vector3.zero
	chassis.CFrame = cf * CFrame.new(0, CartConfig.Rig.RideHeight * (CartConfig.Rig.Scale or 1), 0)
	lastPos[cart] = chassis.Position -- authorised teleport: don't flag it
end

-- Deterministic palette per player, so a full server never looks like clones.
-- Classic for everyone. Turn CartConfig.Rig.ThemePerPlayer on if you ever want
-- a server where each player gets a different palette.
local function themeFor(player: Player): string
	if themeByPlayer[player] then
		return themeByPlayer[player]
	end
	local rigCfg = CartConfig.Rig
	if not rigCfg.ThemePerPlayer then
		return rigCfg.DefaultTheme or "Classic"
	end
	local order = rigCfg.ThemeOrder or { "Classic" }
	local slot = (player.UserId % #order) + 1
	return order[slot]
end

local function spawnCartFor(player: Player): Model
	local old = cartsFolder:FindFirstChild(cartNameFor(player))
	if old then
		old:Destroy()
	end

	local slot = allocateSlot(player)
	allocatedSlots[player] = slot
	local model = CartRig.build(slotCFrame(player), themeFor(player))
	model.Name = cartNameFor(player)
	model:SetAttribute("SpawnSlot", slot)
	model:SetAttribute("OwnerUserId", player.UserId)
	model:SetAttribute("OwnerName", player.Name)
	model.Parent = cartsFolder

	-- Non-engine cosmetic accessories only. The avatar supplies all player-driven
	-- propulsion and steering forces on the owning client.
	CartUpgrades.installAll(model)
	createCartAudio(model)

	giveNetworkOwnership(model, player)
	return model
end

-- Put the character behind ITS OWN cart instead of on a spawn pad across the
-- map: otherwise the coupling spring yanks them 30 studs sideways on spawn and
-- it feels like the controls are broken.
local function placeCharacterAtCart(player: Player, character: Model, cart: Model)
	local chassis = cart.PrimaryPart
	if not chassis then
		return
	end
	local root = character:FindFirstChild("HumanoidRootPart")
	if not root or not root:IsA("BasePart") then
		return
	end
	-- stand at the push grip, at this avatar's own standing height
	local grip = chassis:FindFirstChild("GripPush")
	local gripWorld = grip and (chassis.CFrame * grip.CFrame).Position or (chassis.CFrame * CFrame.new(0, 0, 3)).Position
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local standHeight = 3.0
	if humanoid then
		standHeight = math.clamp(humanoid.HipHeight + root.Size.Y * 0.5, 1.5, 6.5)
	end
	local groundY = chassis.Position.Y - chassis.Size.Y * 0.5
	local feet = Vector3.new(gripWorld.X, groundY + standHeight, gripWorld.Z)
	character:PivotTo(CFrame.new(feet, feet + chassis.CFrame.LookVector))
end

local function onPlayerAdded(player: Player)
	ensureLeaderstats(player)
	spawnCartFor(player)
	loadMeta(player)
	player.CharacterAdded:Connect(function(character)
		task.wait(0.6) -- let the client load before it glues itself to the cart
		local cart = cartsFolder:FindFirstChild(cartNameFor(player))
		if cart then
			resetCart(cart :: Model, slotCFrame(player))
			placeCharacterAtCart(player, character, cart :: Model)
		else
			local newCart = spawnCartFor(player)
			placeCharacterAtCart(player, character, newCart)
		end
	end)
end

Players.PlayerAdded:Connect(onPlayerAdded)
for _, player in ipairs(Players:GetPlayers()) do
	task.spawn(onPlayerAdded, player)
end

Players.PlayerRemoving:Connect(function(player)
	saveMeta(player, true)
	bestByPlayer[player] = nil
	pointsByPlayer[player] = nil
	themeByPlayer[player] = nil
	themeRevisionByPlayer[player] = nil
	lastSaveAt[player] = nil
	allocatedSlots[player] = nil
	local cart = cartsFolder:FindFirstChild(cartNameFor(player))
	if cart then
		lastPos[cart] = nil
		violations[cart] = nil
		lastTripAt[cart] = nil
		cart:Destroy()
	end
end)

-- ── Fall-out-of-world guard ──────────────────────────────────────────────────
task.spawn(function()
	while true do
		task.wait(1)
		for _, cart in ipairs(cartsFolder:GetChildren()) do
			if cart:IsA("Model") then
				local chassis = cart.PrimaryPart
				if chassis and chassis.Position.Y < RESET_Y then
					local userId = cart:GetAttribute("OwnerUserId")
					local player = userId and Players:GetPlayerByUserId(userId)
					local cf = player and slotCFrame(player) or CFrame.new(0, 0.5, 26)
					resetCart(cart, cf)
				end
			end
		end
	end
end)

-- ── Authority: light validation of a client-owned cart ─────────────────────
-- The owner's client owns the physics, so this is a sanity net, not a full
-- anti-cheat: it catches absurd speed and teleports, and snapshots the cart
-- back if a player gets three strikes.
if AU.Enabled then
	local maxSpeed = CartConfig.Physics.MaxSpeed + AU.SpeedTolerance

	task.spawn(function()
		local interval = 1 / math.max(AU.SampleRate, 1)
		while true do
			task.wait(interval)
			local pads = padCFrames()
			for _, cart in ipairs(cartsFolder:GetChildren()) do
				if cart:IsA("Model") then
					local chassis = cart.PrimaryPart
					if chassis then
						local vel = chassis.AssemblyLinearVelocity
						-- horizontal only: a long fall is legitimate
						local flatSpeed = Vector3.new(vel.X, 0, vel.Z).Magnitude
						local pos = chassis.Position
						local prev = lastPos[cart]
						local tripped = nil

						if flatSpeed > maxSpeed then
							tripped = string.format("speed %.0f > %.0f", flatSpeed, maxSpeed)
						elseif prev and (pos - prev).Magnitude > AU.MaxTeleportStuds and flatSpeed < 10 then
							tripped = string.format("teleport %.0f studs", (pos - prev).Magnitude)
						end

						lastPos[cart] = pos

						-- Authorised resets land on a spawn pad: never count those as teleports.
						local nearPad = false
						for _, padCf in ipairs(pads) do
							local padPos = padCf.Position + Vector3.new(0, CartConfig.Rig.RideHeight * (CartConfig.Rig.Scale or 1), 0)
							if (pos - padPos).Magnitude < 25 then
								nearPad = true
								break
							end
						end

						if tripped and not nearPad then
							violations[cart] = (violations[cart] or 0) + 1
						lastTripAt[cart] = os.clock()
							cart:SetAttribute("CheatFlags", violations[cart])
							warn(string.format("[CartServer] %s: %s (%d/%d)",
								cart.Name, tripped, violations[cart], AU.MaxViolations))
							if violations[cart] >= AU.MaxViolations then
								violations[cart] = 0
								local userId = cart:GetAttribute("OwnerUserId")
								local owner = userId and Players:GetPlayerByUserId(userId)
								local cf = owner and slotCFrame(owner) or CFrame.new(0, 0.5, 26)
								resetCart(cart, cf)
							end
						elseif (violations[cart] or 0) > 0 and os.clock() - (lastTripAt[cart] or 0) > 10 then
							-- strikes fade after 10 quiet seconds (one at a time), not per sample
							violations[cart] -= 1
							lastTripAt[cart] = os.clock()
							cart:SetAttribute("CheatFlags", violations[cart])
						end
					end
				end
			end
		end
	end)
end

game:BindToClose(function()
	for _, plr in ipairs(Players:GetPlayers()) do
		saveMeta(plr, true)
	end
end)

print(string.format("[CartServer] v%s ready - %d pad(s), arena %s, authority %s",
	CartConfig.Version, #padCFrames(),
	CartConfig.Arena.BuildArena and "generated" or "from place file",
	AU.Enabled and "on" or "off"))
