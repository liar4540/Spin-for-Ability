--!strict
-- World Cutting Slash: a charge while the caster turns with the camera. Holding the key for ChargeTime fires the
-- full # grid; letting go sooner fires a quick horizontal slash. Both go through blocks. The server times the move and
-- resolves every hit through CombatServer's resolveHit; clients only play the windup and slash visuals.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")
local Debris = game:GetService("Debris")

local Modules = ReplicatedStorage:WaitForChild("Modules")
local Config = require(Modules:WaitForChild("Config"))
local StateHandler = require(Modules:WaitForChild("StateHandler"))
local HitboxService = require(Modules:WaitForChild("HitboxService"))

local W = Config.WorldSlash
local now = StateHandler.Now
local FLAT = Vector3.new(1, 0, 1)

local WorldSlash = {}

local effects: RemoteEvent? = nil
local resolve: ((Model, Model, any) -> string)? = nil
type Charge = { released: boolean, start: number }
local active: { [Model]: Charge } = {}

local fireSound: Sound? = nil
local tapSound: Sound? = nil
local tapFireSound: Sound? = nil
local fireLayerSound: Sound? = nil
local chants: { Sound } = {}

local function normalize(name: string): string
	return (string.lower(name):gsub("[^%w]", ""))
end

-- The Sound named `name` in ServerStorage, ReplicatedStorage or Workspace, or nil.
local function findSound(name: string): Sound?
	local wanted = normalize(name)
	for _, container in { ServerStorage :: Instance, ReplicatedStorage :: Instance, workspace :: Instance } do
		for _, d in container:GetDescendants() do
			if d:IsA("Sound") and normalize(d.Name) == wanted then
				return d
			end
		end
	end
	return nil
end

-- findSound, warning (or debug-printing) by name.
local function lookUp(name: string): Sound?
	if name == "" then
		return nil
	end
	local sound = findSound(name)
	if not sound then
		warn(string.format('[WorldSlash] Sound "%s" not found in ServerStorage, ReplicatedStorage or Workspace', name))
	elseif Config.Server.DebugMoves then
		print(string.format("[WorldSlash] sound: %s (%s)", sound:GetFullName(), sound.SoundId))
	end
	return sound
end

function WorldSlash.Init(remote: RemoteEvent, resolveHit: (Model, Model, any) -> string)
	effects = remote
	resolve = resolveHit
	fireSound = lookUp(W.FireSoundName)
	tapSound = lookUp(W.TapSoundName)
	tapFireSound = lookUp(W.TapFireSoundName or "")
	fireLayerSound = lookUp(W.FireLayerSoundName or "")
	for _, name in W.ChantSoundNames do
		local sound = lookUp(name)
		if sound then
			table.insert(chants, sound)
		end
	end
end

-- Plays a copy of `sound` from `parent` so everyone hears it from the caster.
local function playSound(sound: Sound, parent: Instance): Sound
	local copy = sound:Clone()
	copy.Looped = false
	copy.Parent = parent
	copy:Play()
	Debris:AddItem(copy, math.max(copy.TimeLength, 5) + 1)
	return copy
end

-- When each chant starts (seconds into the charge) and how long the whole charge is: the chants back to back with
-- ChantPause between them. A chant that hasn't loaded (length 0) counts as ChantFallback; no chants = ChargeTime.
function WorldSlash.ChargePlan(lengths: { number }): ({ number }, number)
	if #lengths == 0 then
		return {}, W.ChargeTime
	end
	local starts, t = {}, 0
	for i, length in lengths do
		if i > 1 then
			t += W.ChantPause
		end
		starts[i] = t
		t += if length > 0 then length else W.ChantFallback
	end
	return starts, t
end

local function chantLengths(): { number }
	local lengths = {}
	for i, sound in chants do
		lengths[i] = sound.TimeLength
	end
	return lengths
end

-- The line hitbox: a box Length long that starts at the caster and points along `look`, `lift` studs up.
function WorldSlash.HitboxCFrame(origin: Vector3, look: Vector3, lift: number): CFrame
	return CFrame.lookAt(origin, origin + look) * CFrame.new(0, lift, -W.Length / 2)
end

-- Fires the slash along the caster's facing: the full # grid, or the quick horizontal slash when `tap`.
local function fire(char: Model, root: BasePart, tap: boolean, castStart: number)
	local remote = effects :: RemoteEvent
	-- the cooldown depends on what came out: the quick slash (TapCooldown) or the full grid (Cooldown), from the press
	char:SetAttribute("WorldSlashReadyTime", castStart + (if tap then W.TapCooldown else W.Cooldown))
	-- Spin for Abilities' Studio-only "No cooldown" test button
	local caster = Players:GetPlayerFromCharacter(char)
	if game:GetService("RunService"):IsStudio() and caster and caster:GetAttribute("DevNoCooldown") == true then
		char:SetAttribute("WorldSlashReadyTime", 0)
	end
	local player = Players:GetPlayerFromCharacter(char)
	if player then
		remote:FireClient(player, "WorldSlashLock") -- the caster stops turning with the camera
	end
	-- recovery counts from the release, so a tap doesn't keep the caster rooted for the whole charge
	char:SetAttribute("AttackingEndTime", now() + W.Endlag)
	char:SetAttribute("BlockReadyTime", now() + W.Endlag + Config.M1.BlockLockout)

	-- the caster's facing at this moment is the aim (their client kept it on the camera while charging)
	local look = root.CFrame.LookVector * FLAT
	look = if look.Magnitude > 1e-3 then look.Unit else Vector3.new(0, 0, -1)
	-- the release sound: the tap's own (TapFireSoundName) on a tap, otherwise FireSoundName
	local releaseSound = if tap and tapFireSound then tapFireSound else fireSound
	if releaseSound then
		playSound(releaseSound, root)
	end
	if not tap and fireLayerSound then
		playSound(fireLayerSound, root) -- the full grid's second layer
	end
	local origin = root.Position
	remote:FireAllClients("WorldSlashRelease", char, origin, look, tap)
	remote:FireAllClients("Swing", char, "WorldSlashRelease", W.Endlag)

	local size = if tap then Vector3.new(W.TapWidth, W.TapHeight, W.Length) else Vector3.new(W.GridWidth, W.GridHeight, W.Length)
	local lift = if tap then 0 else W.GridLift
	local travelTime = if tap then W.TapTravelTime else W.TravelTime
	local box = { Size = size, Offset = Vector3.zero }
	-- who's in the line is decided now; each one is hit when the flying slash reaches them
	for _, target in HitboxService.Query(char, box, nil, WorldSlash.HitboxCFrame(origin, look, lift)) do
		local targetRoot = HitboxService.RootOf(target)
		local ahead = if targetRoot then (targetRoot.Position - origin):Dot(look) else 0
		task.delay(WorldSlash.ArrivalTime(ahead, travelTime), function()
			local hum = target:FindFirstChildOfClass("Humanoid")
			if not resolve or not target.Parent or not hum or hum.Health <= 0 or StateHandler.IsInvulnerable(target) then
				return
			end
			resolve(char, target, {
				Name = if tap then "WorldSlashTap" else "WorldSlash",
				Damage = if tap then W.TapDamage else W.Damage,
				Stun = if tap then W.TapStun else W.Stun,
				GuardBreak = true, -- cuts through blocks
				Knockback = if tap then W.TapKnockback else W.Knockback,
			})
		end)
	end
end

-- Seconds the slash takes to fly `distance` studs: the inverse of the client's ease-out flight,
-- distance = Length * (1 - (1 - t/travelTime)^2).
function WorldSlash.ArrivalTime(distance: number, travelTime: number): number
	local d = math.clamp(distance / W.Length, 0, 1)
	return travelTime * (1 - math.sqrt(1 - d))
end

-- Plays the chants in order while charging. Released before the last one ends = quick slash (the chant is
-- cut off); all three finished = full grid.
local function run(char: Model, hum: Humanoid, root: BasePart, charge: Charge, starts: { number }, chargeTime: number)
	local start = now()
	local playing: { Sound } = {}
	local nextChant = 1
	local function silence()
		for _, sound in playing do
			sound:Destroy()
		end
	end
	while now() - start < chargeTime and not charge.released do
		if hum.Health <= 0 or not StateHandler.Is(char, "Attacking") or StateHandler.IsLocked(char) then
			silence()
			return -- interrupted (the move's armor ends when its stun or death clears Attacking)
		end
		if starts[nextChant] and now() - start >= starts[nextChant] then
			table.insert(playing, playSound(chants[nextChant], root))
			nextChant += 1
		end
		task.wait()
	end
	if charge.released then
		silence()
		-- tap: "Kai" first, then the slash releases with the hit sfx
		if tapSound then
			playSound(tapSound, root)
			task.wait(W.TapReleaseDelay)
			if hum.Health <= 0 or not StateHandler.Is(char, "Attacking") or StateHandler.IsLocked(char) then
				return
			end
		end
	end
	fire(char, root, charge.released, charge.start)
end

-- The key came up: a charge still running fires the quick slash.
function WorldSlash.Release(char: Model)
	local charge = active[char]
	if charge then
		charge.released = true
	end
end

-- Starts the move if the caster may use it. Returns whether it started.
function WorldSlash.Cast(char: Model): boolean
	local hum = char:FindFirstChildOfClass("Humanoid")
	local root = HitboxService.RootOf(char)
	local remote = effects
	if not hum or hum.Health <= 0 or not root or not remote then
		return false
	end
	if active[char] or not StateHandler.CanAct(char) or StateHandler.Is(char, "Blocking") then
		return false
	end
	if now() < StateHandler.Number(char, "WorldSlashReadyTime") then
		return false
	end

	local charge: Charge = { released = false, start = now() }
	active[char] = charge
	local starts, windup = WorldSlash.ChargePlan(chantLengths())
	local total = windup + W.Endlag
	-- the shorter (tap) cooldown until the release decides which one it is; an interrupted cast keeps it
	char:SetAttribute("WorldSlashReadyTime", now() + W.TapCooldown)
	char:SetAttribute("BlockReadyTime", now() + total + Config.M1.BlockLockout)
	StateHandler.SetTimed(char, "Attacking", total)
	-- rooted through the hand signs; StateHandler restores movement when Attacking ends
	hum.WalkSpeed = 0
	hum.JumpHeight = 0
	if W.Hyperarmor then
		char:SetAttribute("Hyperarmor", true)
	end
	remote:FireAllClients("WorldSlashWindup", char, windup)
	remote:FireAllClients("Swing", char, "WorldSlashWindup", windup)

	task.spawn(function()
		local ok, err = pcall(run, char, hum, root, charge, starts, windup)
		if not ok then
			warn("[WorldSlash] failed: " .. tostring(err))
		end
		char:SetAttribute("Hyperarmor", nil) -- armor ends at the release (or when the move is cut short)
		active[char] = nil
	end)
	return true
end

-- Checks the hitbox geometry and the timing values.
function WorldSlash.SelfTest()
	local cf = WorldSlash.HitboxCFrame(Vector3.zero, Vector3.new(0, 0, -1), W.GridLift)
	assert((cf.Position - Vector3.new(0, W.GridLift, -W.Length / 2)).Magnitude < 1e-4, "hitbox starts at the caster and reaches Length ahead")
	assert(cf.LookVector:Dot(Vector3.new(0, 0, -1)) > 0.999, "hitbox points where the caster looks")
	local sideways = WorldSlash.HitboxCFrame(Vector3.new(5, 0, 0), Vector3.new(1, 0, 0), 0)
	assert((sideways.Position - Vector3.new(5 + W.Length / 2, 0, 0)).Magnitude < 1e-4, "hitbox follows any facing")
	assert(W.ChargeTime > 0 and W.Damage > W.TapDamage and W.TapDamage > 0, "a full charge out-damages a tap")
	local starts, total = WorldSlash.ChargePlan({ 2, 1, 3 })
	local function near(a: number, b: number): boolean
		return math.abs(a - b) < 1e-6
	end
	assert(starts[1] == 0 and near(starts[2], 2 + W.ChantPause) and near(starts[3], 3 + 2 * W.ChantPause), "chants play back to back with pauses")
	assert(near(total, 6 + 2 * W.ChantPause), "the charge lasts all three chants and both pauses")
	local _, fallback = WorldSlash.ChargePlan({ 0 })
	assert(fallback == W.ChantFallback, "an unloaded chant still takes time")
	assert(WorldSlash.ArrivalTime(0, 2) == 0 and near(WorldSlash.ArrivalTime(W.Length, 2), 2), "hits land from release to the end of the flight")
	local threeQuarters = W.Length * 0.75 -- 1 - (1 - 0.5)^2 = 0.75: three quarters of the way at half the time
	assert(near(WorldSlash.ArrivalTime(threeQuarters, 2), 1), "arrival matches the ease-out flight")
	assert(WorldSlash.ArrivalTime(-5, 2) == 0, "a target just behind the line is hit at once")
	local _, none = WorldSlash.ChargePlan({})
	assert(none == W.ChargeTime, "no chants = ChargeTime")
end

return WorldSlash
