--!strict
-- The AI OG Chad for solo practice. It acts through the same server functions
-- as a human killer (attack, pickup, cage, lockers, abilities), passed in as
-- hooks, so every rule and cooldown still applies. It perceives the world
-- fairly: it needs line of sight (walls and Fog Machine smoke block it), hears
-- sprinting nearby, hears terminal calibrations, and winds up before swinging.
-- Decisions come from shared/BotBrain; this module measures and moves.
local PathfindingService = game:GetService("PathfindingService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local BotBrain = require(Shared.BotBrain)
local RoundState = require(Shared.RoundState)

local ChadBot = {}
ChadBot.__index = ChadBot

export type Hooks = {
	round: () -> any,
	arena: () -> any,
	now: () -> number,
	attackReady: (t: number) -> boolean,
	attack: (t: number) -> (),
	pickup: (survivorId: number, t: number) -> (),
	cage: (cageId: string, t: number) -> (),
	searchLocker: (lockerId: string, t: number) -> (),
	abilityReady: (abilityId: string, t: number) -> boolean,
	ability: (abilityId: string, t: number) -> boolean,
	smokeBlocks: (a: Vector3, b: Vector3, t: number) -> boolean,
}

local ANIMATIONS = {
	Idle = "rbxassetid://507766388",
	Run = "rbxassetid://507767714",
}
local THINK_SECONDS = 0.1
local WAYPOINT_REACH = 3

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

local function flatDistance(a: Vector3, b: Vector3): number
	return flat(a - b).Magnitude
end

local function rootOf(player: Player): BasePart?
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if humanoid and humanoid.Health > 0 and root and root:IsA("BasePart") then
		return root
	end
	return nil
end

-- A tall, broad R15 rig in the OG Chad's colours. Falls back to a simple
-- block body if avatar creation is unavailable.
local function buildBody(): Model
	local ok, model = pcall(function()
		local description = Instance.new("HumanoidDescription")
		description.HeightScale = 1.12
		description.WidthScale = 1.25
		description.DepthScale = 1.1
		description.HeadScale = 1.05
		description.HeadColor = Color3.fromRGB(214, 160, 120)
		description.TorsoColor = Color3.fromRGB(189, 85, 62)
		description.LeftArmColor = Color3.fromRGB(214, 160, 120)
		description.RightArmColor = Color3.fromRGB(214, 160, 120)
		description.LeftLegColor = Color3.fromRGB(40, 40, 48)
		description.RightLegColor = Color3.fromRGB(40, 40, 48)
		return Players:CreateHumanoidModelFromDescription(description, Enum.HumanoidRigType.R15)
	end)
	if ok and model then
		local animate = model:FindFirstChild("Animate")
		if animate then
			animate:Destroy()
		end
		return model
	end
	warn("[ChadBot] Avatar creation failed, using a block body: " .. tostring(model))
	local fallback = Instance.new("Model")
	local root = Instance.new("Part")
	root.Name = "HumanoidRootPart"
	root.Size = Vector3.new(2.4, 2.4, 1.2)
	root.Transparency = 1
	root.Parent = fallback
	local torso = Instance.new("Part")
	torso.Name = "UpperTorso"
	torso.Size = Vector3.new(2.6, 3, 1.4)
	torso.Color = Color3.fromRGB(189, 85, 62)
	torso.Massless = true
	torso.CFrame = root.CFrame * CFrame.new(0, 0.6, 0)
	torso.Parent = fallback
	local head = Instance.new("Part")
	head.Name = "Head"
	head.Size = Vector3.new(1.4, 1.4, 1.4)
	head.Color = Color3.fromRGB(214, 160, 120)
	head.Massless = true
	head.CFrame = root.CFrame * CFrame.new(0, 2.8, 0)
	head.Parent = fallback
	for _, piece in { torso, head } do
		local weld = Instance.new("WeldConstraint")
		weld.Part0 = root
		weld.Part1 = piece
		weld.Parent = piece
	end
	local humanoid = Instance.new("Humanoid")
	humanoid.RigType = Enum.HumanoidRigType.R15
	humanoid.HipHeight = 2.2
	humanoid.Parent = fallback
	fallback.PrimaryPart = root
	return fallback
end

export type Bot = typeof(setmetatable({} :: {
	UserId: number,
	DisplayName: string,
	Name: string,
	IsBot: boolean,
	Character: Model,
	Humanoid: Humanoid,
	Root: BasePart,
	Hooks: Hooks,
	Path: Path,
	Waypoints: { PathWaypoint },
	WaypointIndex: number,
	PathGoal: Vector3?,
	PathAt: number,
	PathToken: number,
	Computing: boolean,
	Goal: Vector3?,
	NextThink: number,
	LastSeenPos: Vector3?,
	LastSeenAt: number,
	LastTargetId: number?,
	InRangeSince: number?,
	LockerPlan: { Id: string, Search: boolean }?,
	Searched: { [string]: number },
	NoisePos: Vector3?,
	NoiseAt: number,
	PatrolPoint: Vector3?,
	PatrolUntil: number,
	AvoidNear: Vector3?,
	StuckCheckPos: Vector3,
	StuckCheckAt: number,
	Vault: { Start: Vector3, Landing: Vector3, Peak: number, Began: number, Duration: number }?,
	Tracks: { [string]: AnimationTrack },
	Connection: RBXScriptConnection?,
	Random: Random,
	Intent: string,
}, ChadBot))

function ChadBot.new(spawn: CFrame, hooks: Hooks): Bot
	local model = buildBody()
	model.Name = "OGChadBot"
	local humanoid = model:FindFirstChildOfClass("Humanoid") :: Humanoid
	local root = model:FindFirstChild("HumanoidRootPart") :: BasePart
	humanoid.DisplayName = Config.BotName
	humanoid.NameDisplayDistance = 80
	humanoid.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOff
	humanoid.BreakJointsOnDeath = false
	humanoid.UseJumpPower = false
	humanoid.JumpHeight = Config.KillerJumpHeight
	humanoid.WalkSpeed = Config.KillerWalkSpeed * Config.BotSpeedScale
	humanoid:SetStateEnabled(Enum.HumanoidStateType.Dead, false)
	model:SetAttribute("UserId", Config.BotUserId)
	model:SetAttribute("Role", "Killer")
	model:SetAttribute("Carrying", 0)
	model:PivotTo(spawn)
	model.Parent = Workspace
	pcall(function()
		root:SetNetworkOwner(nil)
	end)

	local self = setmetatable({
		UserId = Config.BotUserId,
		DisplayName = Config.BotName,
		Name = Config.BotName,
		IsBot = true,
		Character = model,
		Humanoid = humanoid,
		Root = root,
		Hooks = hooks,
		Path = PathfindingService:CreatePath({
			AgentRadius = 2.2,
			AgentHeight = 6,
			AgentCanJump = false,
			AgentCanClimb = false,
			WaypointSpacing = 5,
		}),
		Waypoints = {},
		WaypointIndex = 1,
		PathGoal = nil,
		PathAt = 0,
		PathToken = 0,
		Computing = false,
		Goal = nil,
		NextThink = 0,
		LastSeenPos = nil,
		LastSeenAt = -math.huge,
		LastTargetId = nil,
		InRangeSince = nil,
		LockerPlan = nil,
		Searched = {},
		NoisePos = nil,
		NoiseAt = -math.huge,
		PatrolPoint = nil,
		PatrolUntil = 0,
		AvoidNear = nil,
		StuckCheckPos = root.Position,
		StuckCheckAt = os.clock(),
		Vault = nil,
		Tracks = {},
		Connection = nil,
		Random = Random.new(),
		Intent = "Patrol",
	}, ChadBot)

	local animator = humanoid:FindFirstChildOfClass("Animator")
	if not animator then
		animator = Instance.new("Animator")
		animator.Parent = humanoid
	end
	for name, id in ANIMATIONS do
		pcall(function()
			local animation = Instance.new("Animation")
			animation.AnimationId = id
			local track = (animator :: Animator):LoadAnimation(animation)
			track.Looped = true
			self.Tracks[name] = track
		end)
	end
	if self.Tracks.Idle then
		self.Tracks.Idle:Play()
	end

	self.Connection = RunService.Heartbeat:Connect(function(dt)
		local ok, message = pcall(self.step, self, dt)
		if not ok then
			warn("[ChadBot] " .. tostring(message))
		end
	end)
	return self
end

-- Player-like attribute access so the server can treat the bot as the killer.
function ChadBot.SetAttribute(self: Bot, name: string, value: any)
	self.Character:SetAttribute(name, value)
end

function ChadBot.GetAttribute(self: Bot, name: string): any
	return self.Character:GetAttribute(name)
end

-- A terminal was calibrated: go and look.
function ChadBot.hear(self: Bot, position: Vector3)
	self.NoisePos = position
	self.NoiseAt = self.Hooks.now()
end

-- After caging someone, patrol far away instead of camping the cage.
function ChadBot.leaveArea(self: Bot, position: Vector3)
	self.AvoidNear = position
	self.PatrolPoint = nil
end

function ChadBot.destroy(self: Bot)
	if self.Connection then
		self.Connection:Disconnect()
		self.Connection = nil
	end
	self.Character:Destroy()
end

-- Perception ----------------------------------------------------------------------

local function attributeNumber(instance: Instance, name: string): number
	local value = instance:GetAttribute(name)
	return if type(value) == "number" then value else 0
end

function ChadBot.lineClear(self: Bot, from: Vector3, to: Vector3, target: Model?): boolean
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	local exclude: { Instance } = { self.Character }
	if target then
		table.insert(exclude, target)
	end
	local effects = Workspace:FindFirstChild("LocalEffects")
	if effects then
		table.insert(exclude, effects)
	end
	params.FilterDescendantsInstances = exclude
	local hit = Workspace:Raycast(from, to - from, params)
	return hit == nil or not hit.Instance.CanCollide and hit.Instance.Transparency > 0.5
end

-- Nearest free survivor the bot can see (or hear sprinting nearby).
function ChadBot.perceive(self: Bot, round: any, t: number): (BotBrain.Seen?, Vector3?)
	local root = self.Root
	local eye = root.Position + Vector3.new(0, 1.5, 0)
	local look = flat(root.CFrame.LookVector)
	local best: BotBrain.Seen? = nil
	local bestPos: Vector3? = nil
	for id, survivor in round.Survivors do
		if RoundState.isFree(survivor) and not survivor.Hidden then
			local player = Players:GetPlayerByUserId(id)
			local targetRoot = player and rootOf(player)
			if player and targetRoot then
				local position = targetRoot.Position
				local distance = (position - root.Position).Magnitude
				local offset = flat(position - root.Position)
				local inView = distance <= 16 or (offset.Magnitude > 0.01 and look.Magnitude > 0.01 and look.Unit:Dot(offset.Unit) > -0.1)
				local seen = distance <= Config.BotSightRange
					and inView
					and not self.Hooks.smokeBlocks(eye, position, t)
					and self:lineClear(eye, position + Vector3.new(0, 1, 0), player.Character)
				local heard = false
				if not seen and distance <= Config.BotHearingRange then
					local velocity = targetRoot.AssemblyLinearVelocity
					heard = flat(velocity).Magnitude >= Config.ScratchMarkSpeed
				end
				if (seen or heard) and (not best or distance < best.Distance) then
					-- Can it run straight there? A knee-height ray catches window sills.
					local knee = root.Position - Vector3.new(0, 1.5, 0)
					local clear = seen and self:lineClear(knee, Vector3.new(position.X, knee.Y, position.Z), player.Character)
					best = { Id = id, Distance = distance, ClearPath = clear }
					bestPos = position
				end
			end
		end
	end
	return best, bestPos
end

-- Movement ------------------------------------------------------------------------

function ChadBot.requestPath(self: Bot, goal: Vector3)
	if self.Computing then
		return
	end
	self.Computing = true
	self.PathToken += 1
	local token = self.PathToken
	local from = self.Root.Position
	task.spawn(function()
		local ok = pcall(function()
			self.Path:ComputeAsync(from, goal)
		end)
		self.Computing = false
		if token ~= self.PathToken or not self.Character.Parent then
			return
		end
		self.PathGoal = goal
		self.PathAt = os.clock()
		if ok and self.Path.Status == Enum.PathStatus.Success then
			self.Waypoints = self.Path:GetWaypoints()
			self.WaypointIndex = math.min(2, #self.Waypoints)
		else
			-- No route found: walk straight and let the stuck check pick another goal.
			self.Waypoints = {}
			self.WaypointIndex = 1
		end
	end)
end

-- Moves toward a goal, pathing around walls unless the way is straight and clear.
function ChadBot.moveTo(self: Bot, goal: Vector3, direct: boolean?)
	self.Goal = goal
	if direct then
		self.Waypoints = {}
		self.PathGoal = nil
		self.Humanoid:MoveTo(goal)
		return
	end
	local stale = self.PathGoal == nil
		or flatDistance(self.PathGoal :: Vector3, goal) > 6
		or os.clock() - self.PathAt > 4
	if stale then
		self:requestPath(goal)
	end
	local waypoint = self.Waypoints[self.WaypointIndex]
	while waypoint and flatDistance(waypoint.Position, self.Root.Position) <= WAYPOINT_REACH do
		self.WaypointIndex += 1
		waypoint = self.Waypoints[self.WaypointIndex]
	end
	self.Humanoid:MoveTo(if waypoint then waypoint.Position else goal)
end

function ChadBot.stop(self: Bot)
	self.Goal = nil
	self.Humanoid:MoveTo(self.Root.Position)
end

function ChadBot.face(self: Bot, position: Vector3)
	local root = self.Root
	local direction = flat(position - root.Position)
	if direction.Magnitude > 0.05 then
		root.CFrame = CFrame.lookAt(root.Position, root.Position + direction)
	end
end

-- Vaults a window sill directly ahead when the knee-height path is blocked by one.
function ChadBot.tryVault(self: Bot, toward: Vector3): boolean
	local root = self.Root
	local knee = root.Position - Vector3.new(0, 1.5, 0)
	local direction = flat(toward - root.Position)
	if direction.Magnitude < 0.1 then
		return false
	end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { self.Character }
	local hit = Workspace:Raycast(knee, direction.Unit * (Config.VaultRange + 1), params)
	local sill = hit and hit.Instance
	if not sill or sill.Name ~= "VaultSill" or not sill:IsA("BasePart") then
		return false
	end
	local axis = sill:GetAttribute("VaultAxis")
	local normal = if axis == "X" then Vector3.new(0, 0, 1) else Vector3.new(1, 0, 0)
	local across = (root.Position - sill.Position):Dot(normal)
	local landing = root.Position + normal * (if across > 0 then -1 else 1) * (math.abs(across) + 3.2)
	self.Vault = {
		Start = root.Position,
		Landing = landing,
		Peak = sill.Position.Y + sill.Size.Y / 2 + 3.3,
		Began = os.clock(),
		Duration = Config.KillerVaultSeconds,
	}
	self:face(landing)
	self.Humanoid.PlatformStand = true
	return true
end

function ChadBot.stepVault(self: Bot): boolean
	local vault = self.Vault
	if not vault then
		return false
	end
	local alpha = math.clamp((os.clock() - vault.Began) / vault.Duration, 0, 1)
	local position = vault.Start:Lerp(vault.Landing, alpha)
	local height = vault.Start.Y + (math.max(vault.Peak, vault.Start.Y) - vault.Start.Y) * math.sin(alpha * math.pi)
	self.Root.CFrame = CFrame.new(position.X, height, position.Z) * self.Root.CFrame.Rotation
	self.Root.AssemblyLinearVelocity = Vector3.zero
	if alpha >= 1 then
		self.Vault = nil
		self.Humanoid.PlatformStand = false
		self.Waypoints = {}
		self.PathGoal = nil
	end
	return true
end

-- Chooses somewhere to patrol: a random terminal, away from the last cage.
function ChadBot.pickPatrol(self: Bot, arena: any): Vector3
	local options = {}
	for _, terminal in arena.Terminals do
		local position = terminal.Part.Position
		if not self.AvoidNear or flatDistance(position, self.AvoidNear :: Vector3) > 45 then
			table.insert(options, position)
		end
	end
	if #options == 0 then
		for _, terminal in arena.Terminals do
			table.insert(options, terminal.Part.Position)
		end
	end
	self.AvoidNear = nil
	if #options == 0 then
		return arena.KillerSpawn.Position
	end
	local pick = options[self.Random:NextInteger(1, #options)]
	-- Stand a little in front of the terminal rather than inside it.
	local toward = flat(self.Root.Position - pick)
	return pick + (if toward.Magnitude > 0.1 then toward.Unit * 5 else Vector3.new(5, 0, 0))
end

-- Main loop -------------------------------------------------------------------------

function ChadBot.speed(self: Bot, t: number, carrying: boolean): number
	local speed
	if t < attributeNumber(self.Character, "StunnedUntil") then
		speed = 0
	elseif t < attributeNumber(self.Character, "ChargeUntil") then
		speed = Config.KillerChargeSpeed * Config.BotSpeedScale
	elseif t < attributeNumber(self.Character, "SlowUntil") then
		speed = Config.AttackSlowSpeed
	else
		speed = Config.KillerWalkSpeed * Config.BotSpeedScale
	end
	return if carrying then speed * 0.9 else speed
end

function ChadBot.animate(self: Bot)
	local run, idle = self.Tracks.Run, self.Tracks.Idle
	if not run or not idle then
		return
	end
	local speed = flat(self.Root.AssemblyLinearVelocity).Magnitude
	if speed > 1.5 and not self.Vault then
		if not run.IsPlaying then
			run:Play(0.15)
			idle:Stop(0.15)
		end
		run:AdjustSpeed(math.clamp(speed / 16, 0.6, 1.8))
	elseif not idle.IsPlaying then
		idle:Play(0.2)
		run:Stop(0.2)
	end
end

function ChadBot.step(self: Bot, _dt: number)
	if not self.Character.Parent then
		return
	end
	self:animate()
	if self:stepVault() then
		return
	end
	local clock = os.clock()
	if clock < self.NextThink then
		return
	end
	self.NextThink = clock + THINK_SECONDS
	self:think()
end

function ChadBot.think(self: Bot)
	local hooks = self.Hooks
	local round = hooks.round()
	local arena = hooks.arena()
	if not round or round.Ended or not arena then
		self:stop()
		return
	end
	local t = hooks.now()
	local root = self.Root
	if root.Position.Y < -40 then
		self.Character:PivotTo(arena.KillerSpawn)
		root.AssemblyLinearVelocity = Vector3.zero
	end
	local carrying = round.CarryingId ~= nil
	self.Humanoid.WalkSpeed = self:speed(t, carrying)
	local stunned = t < attributeNumber(self.Character, "StunnedUntil")

	-- Measure the world.
	local target, targetPos = self:perceive(round, t)
	if target and targetPos then
		self.LastSeenPos = targetPos
		self.LastSeenAt = t
		if self.LastTargetId ~= target.Id then
			self.LockerPlan = nil
		end
		self.LastTargetId = target.Id
		if target.Distance <= BotBrain.swingRange() then
			self.InRangeSince = self.InRangeSince or t
		else
			self.InRangeSince = nil
		end
	else
		self.InRangeSince = nil
	end

	local cage: { Id: string, Distance: number }? = nil
	local cagePos: Vector3? = nil
	if carrying then
		for _, candidate in arena.Cages do
			local distance = flatDistance(candidate.Panel.Position, root.Position)
			if not cage or distance < cage.Distance then
				cage = { Id = candidate.Id, Distance = distance }
				cagePos = candidate.Panel.Position + candidate.Panel.CFrame.LookVector * 3
			end
		end
	end

	local downed: BotBrain.Seen? = nil
	local downedPos: Vector3? = nil
	if not carrying then
		for id, survivor in round.Survivors do
			if survivor.Status == "Downed" and not survivor.Hidden then
				local player = Players:GetPlayerByUserId(id)
				local downedRoot = player and rootOf(player)
				if downedRoot then
					local distance = flatDistance(downedRoot.Position, root.Position)
					if not downed or distance < downed.Distance then
						downed = { Id = id, Distance = distance }
						downedPos = downedRoot.Position
					end
				end
			end
		end
	end

	-- Plan a locker search once per lost target: the nearest locker to the last-seen spot.
	local lockerSnapshot = nil
	local lockerPos: Vector3? = nil
	if self.LastSeenPos and not target then
		if not self.LockerPlan then
			local nearest, nearestDistance = nil, math.huge
			for _, locker in arena.Lockers do
				local distance = flatDistance(locker.Outside.Position, self.LastSeenPos :: Vector3)
				local searchedAt = self.Searched[locker.Id]
				if distance < nearestDistance and not (searchedAt and t - searchedAt < 6) then
					nearest, nearestDistance = locker, distance
				end
			end
			if nearest then
				self.LockerPlan = { Id = nearest.Id, Search = self.Random:NextNumber() < Config.BotLockerSearchChance }
			end
		end
		local plan = self.LockerPlan
		if plan then
			for _, locker in arena.Lockers do
				if locker.Id == plan.Id then
					lockerPos = locker.Outside.Position
					lockerSnapshot = {
						Id = locker.Id,
						Distance = flatDistance(locker.Outside.Position, root.Position),
						Search = plan.Search,
					}
				end
			end
		end
	end

	local intent = BotBrain.decide({
		Stunned = stunned,
		Carrying = carrying,
		Cage = cage,
		Downed = downed,
		Target = target,
		LastSeen = if self.LastSeenPos
			then { Distance = flatDistance(self.LastSeenPos :: Vector3, root.Position), Age = t - self.LastSeenAt }
			else nil,
		Locker = lockerSnapshot,
		Investigate = if self.NoisePos
			then { Distance = flatDistance(self.NoisePos :: Vector3, root.Position), Age = t - self.NoiseAt }
			else nil,
		InRangeFor = if self.InRangeSince then t - self.InRangeSince else 0,
		AttackReady = hooks.attackReady(t),
		ChargeReady = hooks.abilityReady("Charge", t),
		RevealReady = hooks.abilityReady("Reveal", t),
		SinceSeen = t - self.LastSeenAt,
	})
	self.Intent = intent.Kind

	-- Act on it.
	local kind = intent.Kind
	if kind == "Wait" then
		self:stop()
	elseif kind == "Cage" then
		self:stop()
		hooks.cage(intent.Id, t)
		if cagePos then
			self:leaveArea(cagePos)
		end
	elseif kind == "MoveToCage" and cagePos then
		self:moveTo(cagePos)
	elseif kind == "Pickup" then
		self:stop()
		hooks.pickup(intent.Id, t)
		self.LastSeenPos = nil
	elseif kind == "MoveToDowned" and downedPos then
		self:moveTo(downedPos)
	elseif kind == "Chase" and targetPos then
		self.NoisePos = nil
		if intent.Attack then
			self:face(targetPos)
			hooks.attack(t)
			self.InRangeSince = nil
		end
		if intent.Charge then
			hooks.ability("Charge", t)
		end
		if target and target.ClearPath then
			self:moveTo(targetPos, true)
		else
			self:moveTo(targetPos)
		end
	elseif kind == "Search" and self.LastSeenPos then
		self:moveTo(self.LastSeenPos :: Vector3)
	elseif kind == "SearchLocker" and lockerPos then
		if intent.Open then
			self:stop()
			self.Searched[intent.Id] = t
			hooks.searchLocker(intent.Id, t)
			self.LastSeenPos = nil
			self.LockerPlan = nil
		else
			self:moveTo(lockerPos)
		end
	elseif kind == "Forget" then
		self.LastSeenPos = nil
		self.LockerPlan = nil
	elseif kind == "Investigate" and self.NoisePos then
		self:moveTo(self.NoisePos :: Vector3)
	else
		if intent.Reveal then
			hooks.ability("Reveal", t)
			-- Mog Aura shows every exposed survivor: head for the nearest.
			local nearest, nearestDistance = nil, math.huge
			for id, survivor in round.Survivors do
				local player = if RoundState.isFree(survivor) and not survivor.Hidden then Players:GetPlayerByUserId(id) else nil
				local survivorRoot = player and rootOf(player)
				if survivorRoot then
					local distance = flatDistance(survivorRoot.Position, root.Position)
					if distance < nearestDistance then
						nearest, nearestDistance = survivorRoot.Position, distance
					end
				end
			end
			if nearest then
				self:hear(nearest)
			end
		end
		local patrol = self.PatrolPoint
		if not patrol or flatDistance(patrol, root.Position) < 6 or t > self.PatrolUntil then
			patrol = self:pickPatrol(arena)
			self.PatrolPoint = patrol
			self.PatrolUntil = t + 25
		end
		self:moveTo(patrol :: Vector3)
	end
	if kind == "Investigate" and self.NoisePos and flatDistance(self.NoisePos :: Vector3, root.Position) <= 5 then
		self.NoisePos = nil
	end

	-- Windows: when the survivor (or where they were last seen) is straight
	-- through a sill, vault it instead of pathing the long way round.
	if self.Goal and not stunned and (kind == "Chase" or kind == "Search") then
		if not self:tryVault(self.Goal :: Vector3) then
			local nextPoint = self.Waypoints[self.WaypointIndex]
			if nextPoint then
				self:tryVault(nextPoint.Position)
			end
		end
	end

	-- Stuck: barely moved in 1.5 s while trying to move. Re-path or pick a new patrol point.
	local clock = os.clock()
	if clock - self.StuckCheckAt >= 1.5 then
		local moved = flatDistance(root.Position, self.StuckCheckPos)
		if self.Goal and not stunned and moved < 1.5 and self.Humanoid.WalkSpeed > 0 then
			self.PathGoal = nil
			self.Waypoints = {}
			if kind == "Patrol" then
				self.PatrolPoint = nil
			end
		end
		self.StuckCheckPos = root.Position
		self.StuckCheckAt = clock
	end
end

return ChadBot
