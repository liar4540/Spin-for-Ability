--!strict
-- AbilityService: storage, equip slots and using abilities (vault: 03 Systems → Abilities & Equip).
-- Status: storage + equip (EquipAbility / UnequipAbility) and UseAbility for melee and
-- projectile abilities, and dashes (Movement: moved by the client, distance-checked here).
-- Every use goes through CombatService: BeginCast (state, AirUsable) → wind-up → IsCastCurrent
-- (interrupted casts never land) → AbilityHit (block, scaling, once-per-combo, OnHit…).
-- AoE / Defense use come with those abilities. Delete/Lock come
-- with the full Inventory screen.

local CollectionService = game:GetService("CollectionService")
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = Shared:WaitForChild("Config")
local Remotes = require(Shared:WaitForChild("Remotes"))
local Projectile = require(Shared:WaitForChild("Projectile"))
local Teleport = require(Shared:WaitForChild("Teleport"))
local Types = require(Shared:WaitForChild("Types"))
local Economy = require(Config:WaitForChild("Economy"))
local Abilities = require(Config:WaitForChild("Abilities"))
local Rarities = require(Config:WaitForChild("Rarities"))

local DataService = require(script.Parent.DataService)
local MonetizationService = require(script.Parent.MonetizationService)
local RemoteGuard = require(script.Parent.RemoteGuard)
local HitboxService = require(script.Parent.HitboxService)
local CombatService = require(script.Parent.CombatService)
local StateService = require(script.Parent.StateService)

type AbilityDef = Types.AbilityDef

-- Studio only: every player starts with these in storage, so abilities can be tested
-- without spinning for them. Never runs in the live game.
local STUDIO_STARTER_ABILITIES = { "EmberFist", "PebbleToss", "GaleStep", "FrostJab", "ThunderLance", "FrostBloom", "ShadowSwap", "BloodMoonSlash", "StarCannon", "Sever", "AltarOfRuin", "StormSovereign" }

-- Small allowance so a press sent the moment the cooldown ends isn't rejected because of ping.
local LATENCY_ALLOWANCE = 0.2
-- Melee abilities hit at most this many targets.
local MELEE_MAX_TARGETS = 4
-- Where a thrown projectile leaves the hand, from the HumanoidRootPart: right, up, forward (studs).
-- Measured on the Pebble Toss release frame. The server can't use the hand itself: it doesn't
-- run the thrower's animation, so their hand is in its rest pose here.
local THROW_OFFSET = Vector3.new(0.86, 0.47, 3.04)
-- Server-clock projectiles (Thunder Lance) are announced to players this close to where they leave
-- the hand (Vault: Replicating VFX - 250 studs, just beyond the 220-stud client cull).
local LAUNCH_RADIUS = 250
-- Sky strike (Thunder Lance stage 7B): it lands this long after the hit (game seconds; the clients play
-- the same timeline from the server time), on the ground found straight below the target within this.
local STRIKE_DELAY = 0.15
local STRIKE_GROUND_DROP = 20
local seeds = Random.new()

local AbilityService = {}

local defsById: { [string]: AbilityDef } = {}
for _, def in Abilities do
	defsById[def.Id] = def
end

-- [player][abilityId] = server clock when it can be used again
local readyAt: { [Player]: { [string]: number } } = {}
-- [player][abilityId] = server clock of the last request (MinRequestSeconds), accepted or not
local lastRequest: { [Player]: { [string]: number } } = {}
-- Studio test hook casts get their own ids (negative, so they never match a real cast).
local hookCasts = 0
local abilityUsed: RemoteEvent
local abilityHit: RemoteEvent
local combatResult: RemoteEvent
local abilityImpact: RemoteEvent
local abilityLaunch: RemoteEvent
local abilityStrike: RemoteEvent
local abilityTeleport: RemoteEvent
local abilityBeam: RemoteEvent
local abilityZone: RemoteEvent

local function storageCount(data: DataService.PlayerData): number
	local count = 0
	for _ in data.Inventory do
		count += 1
	end
	return count
end

local function isEquipped(data: DataService.PlayerData, uniqueId: string): boolean
	for _, equipped in data.Equipped do
		if equipped == uniqueId then
			return true
		end
	end
	return false
end

-- How many equip slots the player can use (vault plans 2, +1 at 100 KOs / with the
-- +1 Equip Slot pass; for now FreeSlots opens all of them). Never more than MaxSlots.
function AbilityService.SlotCount(player: Player): number
	local data = DataService.Get(player)
	local count = Economy.FreeSlots
	if data and (data.KOs >= Economy.ThirdSlotKOs or MonetizationService.HasPass(player, "ExtraSlot")) then
		count += 1
	end
	return math.min(count, Economy.MaxSlots)
end

function AbilityService.IsStorageFull(player: Player): boolean
	local data = DataService.Get(player)
	return data == nil or storageCount(data) >= data.MaxStorage
end

-- Put an ability in storage. If storage is full, replaceUniqueId must name an owned,
-- unlocked, unequipped ability to throw away. Returns the new uniqueId, or nil + reason.
function AbilityService.AddToStorage(player: Player, abilityId: string, replaceUniqueId: string?): (string?, string?)
	local data = DataService.Get(player)
	if not data then
		return nil, "NotLoaded"
	end

	if storageCount(data) >= data.MaxStorage then
		if not replaceUniqueId then
			return nil, "StorageFull"
		end
		if not data.Inventory[replaceUniqueId] then
			return nil, "NotOwned"
		end
		if data.Locked[replaceUniqueId] then
			return nil, "Locked"
		end
		if isEquipped(data, replaceUniqueId) then
			return nil, "Equipped"
		end
		data.Inventory[replaceUniqueId] = nil
	end

	local uniqueId = HttpService:GenerateGUID(false)
	data.Inventory[uniqueId] = { AbilityId = abilityId, Level = 1 }
	DataService.Changed(player, { "Inventory" })
	return uniqueId, nil
end

-- Put an owned ability in a slot. If it's already in another slot, it moves.
function AbilityService.Equip(player: Player, uniqueId: string, slot: number): (boolean, string?)
	local data = DataService.Get(player)
	if not data then
		return false, "NotLoaded"
	end
	if not data.Inventory[uniqueId] then
		return false, "NotOwned"
	end
	if slot % 1 ~= 0 or slot < 1 or slot > AbilityService.SlotCount(player) then
		return false, "BadSlot"
	end
	for i, equipped in data.Equipped do
		if equipped == uniqueId then
			data.Equipped[i] = false
		end
	end
	data.Equipped[slot] = uniqueId
	DataService.Changed(player, { "Equipped" })
	return true, nil
end

function AbilityService.Unequip(player: Player, slot: number): (boolean, string?)
	local data = DataService.Get(player)
	if not data then
		return false, "NotLoaded"
	end
	if slot % 1 ~= 0 or slot < 1 or slot > Economy.MaxSlots then
		return false, "BadSlot"
	end
	data.Equipped[slot] = false
	DataService.Changed(player, { "Equipped" })
	return true, nil
end

-- ===== Using abilities =====

local function useMelee(player: Player, character: Model, root: BasePart, def: AbilityDef, aim: Vector3, castId: number, fromHook: boolean?)
	-- The hit lands when the animation's punch does, not when the key was pressed.
	task.wait(def.WindupSeconds or 0)
	-- Stunned, ragdolled, dead or respawned during the wind-up → the cast never lands.
	if (not fromHook and not CombatService.IsCastCurrent(player, castId)) or not root.Parent then
		return
	end
	-- One query, so every target is hit at most once per cast. Damage, block, scaling, stun and
	-- once-per-combo all come from the shared pipeline (CombatService.AbilityHit).
	-- An exact box when the ability sets a height (Frost Jab), else the older taller box.
	local targets = if def.HitboxHeight
		then HitboxService.InBox(character, root, aim, def.HitboxWidth or 5, def.HitboxHeight, def.Range, MELEE_MAX_TARGETS)
		else HitboxService.InFront(character, root, aim, def.Range, def.HitboxWidth or 5, MELEE_MAX_TARGETS)
	local impacts: { { Target: Model, Position: Vector3 } } = {}
	for _, target in targets do
		local model = target.Parent
		if model and model:IsA("Model") then
			local landed, result = CombatService.AbilityHit(player, model, def, castId)
			if landed and result == "Hit" then
				-- Status effects only on a clean hit (not blocked / guard broken).
				if def.SlowMultiplier and def.SlowSeconds then
					StateService.ApplySlow(model, def.SlowMultiplier, def.SlowSeconds, def.SlowJumpMultiplier)
				end
				local targetRoot = model:FindFirstChild("HumanoidRootPart") :: BasePart?
				if targetRoot then
					table.insert(impacts, { Target = model, Position = targetRoot.Position })
				end
			end
		end
	end
	-- Every client plays the on-hit VFX (the attacker played the startup VFX on its own already).
	-- Only server-owned characters and positions are sent, plus the server time of the hit, so a
	-- client that gets this late skips effects that have already finished.
	if #impacts > 0 then
		abilityImpact:FireAllClients(character, def.Id, impacts, workspace:GetServerTimeNow())
	end
end

-- Flies a projectile in a straight line, one Projectile.Step every frame (a big hitbox sphere for
-- characters, a small one the size of the projectile for walls and the ground). The first thing it
-- touches is the hit: damage (characters only). Every client then plays the impact (AbilityHit),
-- also when it flies its full range without touching anything (it shatters in the air there).
-- Once thrown, it flies on even if the thrower gets hit; only the wind-up can be interrupted.
local function useProjectile(player: Player, character: Model, root: BasePart, def: AbilityDef, aim: Vector3, castId: number)
	task.wait(def.WindupSeconds or 0)
	if not CombatService.IsCastCurrent(player, castId) or not root.Parent then
		return
	end

	local flat = Vector3.new(aim.X, 0, aim.Z).Unit
	local right = flat:Cross(Vector3.yAxis)
	local chest = root.Position + Vector3.new(0, THROW_OFFSET.Y, 0)
	local hand = chest + right * THROW_OFFSET.X + flat * THROW_OFFSET.Z
	local speed = def.ProjectileSpeed or 80
	local hitboxRadius = def.HitboxRadius or 0.5
	local bodyRadius = def.ProjectileRadius or 0.5
	local filters = Projectile.Filters(character)

	-- First sweep: from the chest to the hand, so a target standing right in front still gets hit.
	local position = chest
	local travelled = -(hand - chest).Magnitude
	local step = hand - chest
	local hit: Projectile.Hit? = nil
	while true do
		hit = Projectile.Step(position, step, hitboxRadius, bodyRadius, filters)
		if hit then
			break
		end
		position += step
		travelled += step.Magnitude
		if travelled >= def.Range then
			break
		end
		local dt = RunService.Heartbeat:Wait()
		step = flat * math.min(speed * dt, def.Range - travelled)
	end

	if hit then
		local target = hit.Humanoid
		local model = target and target.Parent
		if target and target.Health > 0 and model and model:IsA("Model") then
			-- Pushed along the flight path; blocked from the side the projectile came from.
			local kb = def.Knockback or 0
			CombatService.AbilityHit(player, model, def, castId, {
				origin = hit.Position - flat * 2,
				worldLaunch = if kb > 0 then flat * kb + Vector3.new(0, kb * 0.4, 0) else nil,
			})
		end
		abilityHit:FireAllClients(character, def.Id, hit.Position, hit.Normal)
	else
		abilityHit:FireAllClients(character, def.Id, position, -flat) -- end of its range
	end
end

export type ClockShot = {
	Hit: boolean, -- it touched something (a character or the world) before its full range
	Position: Vector3, -- where it stopped
	Target: Model?, -- the character hit, if any
	Travelled: number, -- studs from the origin
}

-- A projectile flown on the SERVER CLOCK (Thunder Lance). Its front is at
--     origin + direction * speed * (now - start)        (closed form: no drift, any frame rate)
-- and every Heartbeat sweeps from where it was to there with Projectile.Step (the big HitboxRadius
-- sphere finds characters, the small ProjectileRadius one walls and the ground; the thrower and their
-- accessories are never hit). Before that, one sweep from the thrower's eyes to the spear's tip, so a
-- target or a wall between them is hit first (no throwing through a wall you're hugging).
-- There is no server-side part. The other clients get AbilityLaunch (origin, direction, start, seed)
-- and draw their own spear from it; the thrower's client drew its own on the Release marker.
-- The first thing it touches is the hit: damage once (characters only), then AbilityHit to everyone
-- with the exact point, the target, the server time and the seed (so every client draws the same
-- impact bolts). At full range it just fades out: no AbilityHit. A character hit by a SkyStrike
-- ability also gets AbilityStrike right after (skyStrike).
-- A character hit by a SkyStrike projectile: a lightning strike comes down on it from the sky. The
-- server only decides where (the ground straight below the target's root, or the target itself if
-- there's no ground within STRIKE_GROUND_DROP) and tells everyone at once, so a target that dies,
-- resets or leaves before the strike lands still gets it at that spot. Damage (StrikeDamage, final,
-- no rarity Power) lands STRIKE_DELAY later, only if set above 0 and the target is still alive.
local function skyStrike(player: Player, character: Model, def: AbilityDef, target: Humanoid, filters: Projectile.Filters)
	local model = target.Parent :: Model
	local root = model:FindFirstChild("HumanoidRootPart") :: BasePart?
	local from = if root then root.Position else model:GetPivot().Position
	local ground = workspace:Raycast(from, Vector3.new(0, -STRIKE_GROUND_DROP, 0), filters.World)
	local groundPos = if ground then ground.Position else from
	abilityStrike:FireAllClients(character, def.Id, model, groundPos, workspace:GetServerTimeNow(), seeds:NextInteger(1, 2147483646))
	local damage = def.StrikeDamage or 0
	if damage > 0 then
		task.delay(STRIKE_DELAY, function()
			if target.Parent and target.Health > 0 then
				CombatService.DealDamage(player, target, damage, Vector3.zero, def.Id)
			end
		end)
	end
end

-- override (Studio QA hook only): fly from a given origin / direction, without the wind-up.
local function useClockProjectile(player: Player, character: Model, root: BasePart, def: AbilityDef, aim: Vector3,
	castId: number, override: { Origin: Vector3, Direction: Vector3 }?): ClockShot?
	if not override then
		task.wait(def.WindupSeconds or 0)
		-- Stunned, ragdolled, dead or respawned during the wind-up → never thrown.
		if not CombatService.IsCastCurrent(player, castId) then
			return nil
		end
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not humanoid or humanoid.Health <= 0 or not root.Parent then
		return nil
	end

	local flat = if override then override.Direction.Unit else Vector3.new(aim.X, 0, aim.Z).Unit
	local right = flat:Cross(Vector3.yAxis)
	local offset = def.ThrowOffset or THROW_OFFSET
	local hand = root.Position + right * offset.X + Vector3.yAxis * offset.Y + flat * offset.Z
	local origin = if override then override.Origin else hand + flat * (def.ProjectileLead or 0)
	local head = character:FindFirstChild("Head") :: BasePart?
	local eye = if head then head.Position else root.Position + Vector3.new(0, 1.5, 0)
	local speed = def.ProjectileSpeed or 80
	local hitboxRadius = def.HitboxRadius or 0.5
	local bodyRadius = def.ProjectileRadius or 0.5
	local filters = Projectile.Filters(character)
	local seed = seeds:NextInteger(1, 2147483646)
	local start = workspace:GetServerTimeNow()

	for _, other in Players:GetPlayers() do
		local otherRoot = other.Character and other.Character:FindFirstChild("HumanoidRootPart") :: BasePart?
		if other ~= player and otherRoot and (otherRoot.Position - origin).Magnitude <= LAUNCH_RADIUS + def.Range then
			abilityLaunch:FireClient(other, character, def.Id, origin, flat, start, seed)
		end
	end

	local hit = if override then nil else Projectile.Step(eye, origin - eye, hitboxRadius, bodyRadius, filters)
	local last = origin
	local travelled = 0
	while not hit do
		travelled = math.min(speed * (workspace:GetServerTimeNow() - start), def.Range)
		local now = origin + flat * travelled
		hit = Projectile.Step(last, now - last, hitboxRadius, bodyRadius, filters)
		last = now
		if hit or travelled >= def.Range then
			break
		end
		RunService.Heartbeat:Wait()
	end

	if not hit then
		return { Hit = false, Position = last, Target = nil, Travelled = travelled }
	end
	local target = hit.Humanoid
	local model = target and target.Parent :: Model?
	if target and target.Health > 0 and model and model:IsA("Model") then
		-- Once thrown it flies on even if the thrower gets hit; block, scaling and once-per-combo apply.
		local kb = def.Knockback or 0
		CombatService.AbilityHit(player, model, def, castId, {
			origin = hit.Position - flat * 2,
			worldLaunch = if kb > 0 then flat * kb + Vector3.new(0, kb * 0.4, 0) else nil,
		})
	end
	abilityHit:FireAllClients(character, def.Id, hit.Position, hit.Normal, model, workspace:GetServerTimeNow(), seed)
	if def.SkyStrike and target then
		skyStrike(player, character, def, target, filters) -- characters only: never a wall, the floor or full range
	end
	return { Hit = true, Position = hit.Position, Target = model, Travelled = (hit.Position - origin).Magnitude }
end

-- An area of effect centred on the caster's feet (Frost Bloom). The centre is fixed where the caster
-- stood when the key was pressed (the rune is drawn there), and the hit lands WindupSeconds later
-- (the flower's full bloom), only if the cast wasn't interrupted. Everyone in the circle is hit once
-- through the shared pipeline; a clean hit also slows them. Every client plays the on-target effect
-- from AbilityImpact (who was hit and when).
local AOE_GROUND_DROP = 8
local function useAoe(player: Player, character: Model, root: BasePart, def: AbilityDef, castId: number, fromHook: boolean?)
	local ground = workspace:Raycast(root.Position, Vector3.new(0, -AOE_GROUND_DROP, 0), Projectile.Filters(character).World)
	local center = if ground then ground.Position else root.Position - Vector3.new(0, 3, 0)
	task.wait(def.WindupSeconds or 0)
	if (not fromHook and not CombatService.IsCastCurrent(player, castId)) or not root.Parent then
		return
	end
	local impacts: { { Target: Model, Position: Vector3 } } = {}
	for _, target in HitboxService.InCircle(character, center, def.Range, def.AoeMaxTargets or 8) do
		local model = target.Parent
		if model and model:IsA("Model") then
			local landed, result = CombatService.AbilityHit(player, model, def, castId, { origin = center })
			if landed and result == "Hit" then
				if def.SlowMultiplier and def.SlowSeconds then
					StateService.ApplySlow(model, def.SlowMultiplier, def.SlowSeconds, def.SlowJumpMultiplier)
				end
				local targetRoot = model:FindFirstChild("HumanoidRootPart") :: BasePart?
				if targetRoot then
					table.insert(impacts, { Target = model, Position = targetRoot.Position })
				end
			end
		end
	end
	if #impacts > 0 then
		abilityImpact:FireAllClients(character, def.Id, impacts, workspace:GetServerTimeNow())
	end
end

-- Crescent slash (Blood Moon Slash): after the wind-up a CrescentWidth x CrescentHeight wall of energy
-- sweeps forward from the caster at ProjectileSpeed for Range studs (less if a wall is in the way: it
-- stops there). Every frame the box between where it was and where it is now is checked, so nothing is
-- skipped; it pierces and hits each enemy once. A clean hit (not blocked) also bleeds. Every client
-- draws the crescent from AbilityUsed on its own clock and the bleed from AbilityImpact.
local CRESCENT_GROUND = 3 -- studs from the HumanoidRootPart down to the feet
local function useCrescent(player: Player, character: Model, root: BasePart, def: AbilityDef, aim: Vector3, castId: number, fromHook: boolean?)
	if def.RootDuringWindup then
		-- Sever: no walking through the hand signs and the follow-through (the client still turns the body)
		StateService.SetRooted(character, workspace:GetServerTimeNow() + (def.WindupSeconds or 0) + (def.RecoverySeconds or 0))
	end
	task.wait(def.WindupSeconds or 0)
	if (not fromHook and not CombatService.IsCastCurrent(player, castId)) or not root.Parent then
		if def.RootDuringWindup then
			StateService.SetRooted(character, 0)
		end
		return
	end
	local forward = Vector3.new(aim.X, 0, aim.Z)
	if def.AimAtRelease then
		-- the caster's client kept them facing the camera until the aim locked: that facing is the aim
		forward = Vector3.new(root.CFrame.LookVector.X, 0, root.CFrame.LookVector.Z)
	end
	forward = if forward.Magnitude > 0.01 then forward.Unit else Vector3.new(root.CFrame.LookVector.X, 0, root.CFrame.LookVector.Z).Unit
	local origin = root.Position
	if def.AimAtRelease then
		-- every client (the caster too) draws the release from here: the direction is only known now
		abilityLaunch:FireAllClients(character, def.Id, origin, forward, workspace:GetServerTimeNow(), 0)
	end
	local width = def.CrescentWidth or 30
	local height = def.CrescentHeight or 10
	local speed = def.ProjectileSpeed or 90
	local wall = workspace:Raycast(origin, forward * def.Range, Projectile.Filters(character).World)
	local travel = if wall then math.max(0, wall.Distance - 0.5) else def.Range
	local lift = Vector3.yAxis * (height / 2 - CRESCENT_GROUND)

	local struck: { [Model]: boolean } = {}
	local start = os.clock()
	local last = -1.5 -- starts just behind the caster, so someone hugging them is hit too
	while true do
		local front = math.min(speed * (os.clock() - start), travel)
		if front > last then
			local mid = origin + forward * ((front + last) / 2) + lift
			local box = CFrame.lookAt(mid, mid + forward)
			for _, humanoid in HitboxService.Query(character, box, Vector3.new(width, height, front - last + 2), 16) do
				local model = humanoid.Parent
				if model and model:IsA("Model") and not struck[model] then
					struck[model] = true
					local landed, result = CombatService.AbilityHit(player, model, def, castId, { origin = origin })
					if landed and result == "Hit" then
						if def.BleedPerTick and def.BleedSeconds then
							CombatService.ApplyBleed(player, model, def.BleedPerTick, def.BleedSeconds)
						end
						local targetRoot = model:FindFirstChild("HumanoidRootPart") :: BasePart?
						if targetRoot then
							abilityImpact:FireAllClients(character, def.Id, { { Target = model, Position = targetRoot.Position } }, workspace:GetServerTimeNow())
						end
					end
				end
			end
			last = front
		end
		if front >= travel then
			break
		end
		RunService.Heartbeat:Wait()
	end
end

-- Domain (Altar of Ruin). The cast (WindupSeconds) locks the caster; a stun / ragdoll in that time
-- cancels it. Then an altar rises DomainBehindStuds behind them (on the ground) over DomainRiseSeconds,
-- and for DomainSeconds every DomainTickSeconds everyone within Range (flat radius, DomainHeightLimit up
-- and down) of the altar takes a tick (CombatService.DomainTick: less while blocking, guard drains) and is
-- slowed. The zone stays where the altar is; the caster is free after the cast and is never hit. It ends
-- early if the caster dies or leaves. Every client draws it from AbilityZone ("Start" / "End").
local DOMAIN_GROUND_DROP = 40
local activeDomains: { [Player]: number } = {} -- [caster] = cast id of their running domain
local function useDomain(player: Player, character: Model, root: BasePart, def: AbilityDef, castId: number)
	task.wait(def.WindupSeconds or 0)
	if not CombatService.IsCastCurrent(player, castId) or not root.Parent then
		return
	end
	local back = -Vector3.new(root.CFrame.LookVector.X, 0, root.CFrame.LookVector.Z)
	back = if back.Magnitude > 0.01 then back.Unit else Vector3.new(0, 0, 1)
	local behind = root.Position + back * (def.DomainBehindStuds or 12)
	local ground = workspace:Raycast(behind + Vector3.new(0, 10, 0), Vector3.new(0, -DOMAIN_GROUND_DROP, 0), Projectile.Filters(character).World)
	local center = if ground then ground.Position else behind - Vector3.new(0, 3, 0)
	local radius = def.Range
	local rise = def.DomainRiseSeconds or 2
	local seconds = def.DomainSeconds or 15
	local interval = def.DomainTickSeconds or 0.1
	local t0 = workspace:GetServerTimeNow()
	local activeAt = t0 + rise
	local endsAt = activeAt + seconds
	activeDomains[player] = castId
	-- facing: the altar looks the same way as the caster
	abilityZone:FireAllClients(character, def.Id, "Start", CFrame.lookAt(center, center - back), radius, activeAt, endsAt)

	local amount = def.Damage * Rarities.Defs[def.Rarity].Power
	local blockedAmount = def.DomainBlockedTickDamage or amount
	local drain = (def.DomainGuardDrainPerSecond or 1) * interval
	local height = def.DomainHeightLimit or 30
	local function casterGone(): boolean
		local humanoid = character:FindFirstChildOfClass("Humanoid")
		return player.Parent == nil or player.Character ~= character or not humanoid or humanoid.Health <= 0
	end

	while workspace:GetServerTimeNow() < activeAt do
		if casterGone() then
			break
		end
		RunService.Heartbeat:Wait()
	end
	local nextTick = activeAt
	while not casterGone() and workspace:GetServerTimeNow() < endsAt do
		local t = workspace:GetServerTimeNow()
		if t >= nextTick then
			nextTick += interval
			for _, humanoid in HitboxService.InCircle(character, center, radius, 64, height, height) do
				local model = humanoid.Parent
				local targetRoot = model and model:FindFirstChild("HumanoidRootPart") :: BasePart?
				if model and model:IsA("Model") and targetRoot and math.abs(targetRoot.Position.Y - center.Y) <= height then
					local result = CombatService.DomainTick(player, model, amount, blockedAmount, drain, def.Id)
					if result == "Hit" or result == "Blocked" then
						if def.SlowMultiplier and def.SlowSeconds then
							StateService.ApplySlow(model, def.SlowMultiplier, def.SlowSeconds, def.SlowJumpMultiplier, def.SlowKind)
						end
					end
				end
			end
		end
		RunService.Heartbeat:Wait()
	end
	if activeDomains[player] == castId then
		activeDomains[player] = nil
	end
	abilityZone:FireAllClients(character, def.Id, "End")
end

-- Storm (Storm Sovereign). Every time is seconds after the key press (t0), see Config/Abilities.
--   * Cutscene (WindupSeconds): the caster is rooted, immune and lifted StormFloatStuds; then they drift.
--     The zone is centred on the ground under them and follows them until Judgment.
--   * Volleys: one bolt aimed at the ground under each enemy in the zone, plus StormRandomBolts. Every bolt
--     is announced when its warning circle appears (AbilityStrike, server time = when it lands) and hits
--     whoever is within StormBoltRadius then. One enemy takes at most one bolt per volley.
--   * Judgment: the caster slams down (StormSlamSeconds) and it strikes as they land: everyone in the zone,
--     through block, thrown outward. They kneel, rooted, for StormKneelSeconds.
-- After the cutscene only the caster's death (or leaving) stops the storm: damage and stuns don't.
local STORM_GROUND_DROP = 60
local STORM_UP, STORM_DOWN = 45, 12 -- studs above / below the ground at the centre that count as inside
type StormBolt = { At: number, Position: Vector3, Struck: { [Model]: boolean } }
local function useStorm(player: Player, character: Model, root: BasePart, def: AbilityDef, castId: number)
	local world = Projectile.Filters(character).World
	local t0 = workspace:GetServerTimeNow()
	local cutscene = def.WindupSeconds or 2.2
	local total = def.StormSeconds or 9.5
	local radius = def.Range
	local below = workspace:Raycast(root.Position, Vector3.new(0, -STORM_GROUND_DROP, 0), world)
	local center = if below then below.Position else root.Position - Vector3.new(0, 3, 0)
	local body = character:FindFirstChildOfClass("Humanoid")
	local standing = (if body then body.HipHeight else 2) + root.Size.Y / 2 -- the root's height above the ground when landed
	local look = Vector3.new(root.CFrame.LookVector.X, 0, root.CFrame.LookVector.Z)
	look = if look.Magnitude > 0.01 then look.Unit else Vector3.new(0, 0, -1)

	StateService.SetRooted(character, t0 + cutscene)
	CombatService.GiveIFrames(character, cutscene)
	abilityZone:FireAllClients(character, def.Id, "Start", CFrame.lookAt(center, center + look), radius, t0 + cutscene, t0 + total)

	-- The hover: only the height is held, so the caster's own client still walks (drifts) them sideways.
	local lift = def.StormFloatStuds or 11
	local ceiling = workspace:Raycast(root.Position, Vector3.new(0, lift + 4, 0), world)
	if ceiling then
		lift = math.max(0, ceiling.Distance - 4)
	end
	local attachment = Instance.new("Attachment")
	attachment.Name = "StormHover"
	attachment.Parent = root
	local hover = Instance.new("AlignPosition")
	hover.Name = "StormHover"
	hover.Mode = Enum.PositionAlignmentMode.OneAttachment
	hover.Attachment0 = attachment
	hover.ForceLimitMode = Enum.ForceLimitMode.PerAxis
	hover.ForceRelativeTo = Enum.ActuatorRelativeTo.World
	hover.MaxAxesForce = Vector3.new(0, 1e6, 0)
	hover.MaxVelocity = 16
	hover.Responsiveness = 14
	hover.Position = root.Position
	hover.Enabled = false
	hover.Parent = root

	local warn = def.StormWarnSeconds or 0.6
	local stagger = def.StormStaggerSeconds or 0
	local boltRadius = def.StormBoltRadius or 7
	local volleys = def.StormVolleys or {}
	local judgmentAt = def.JudgmentAt or 7
	local judgmentHit = judgmentAt + (def.JudgmentWarnSeconds or 1.2)
	local nextVolley = 1
	local bolts: { StormBolt } = {}
	local slamAt = judgmentHit - (def.StormSlamSeconds or 0.47)
	local lifted, drifting, judged, slamming, landed = false, false, false, false, false

	local function groundAt(from: Vector3): Vector3
		local hit = workspace:Raycast(from, Vector3.new(0, -STORM_GROUND_DROP, 0), world)
		return if hit then hit.Position else Vector3.new(from.X, center.Y, from.Z)
	end
	local function callVolley(t: number)
		local struck: { [Model]: boolean } = {}
		local at = t0 + t + warn
		local function add(target: Model?, position: Vector3)
			table.insert(bolts, { At = at, Position = position, Struck = struck })
			abilityStrike:FireAllClients(character, def.Id, target, position, at, seeds:NextInteger(1, 2 ^ 30))
			at += stagger
		end
		for _, humanoid in HitboxService.InCircle(character, center, radius, def.StormMaxTargets or 8, STORM_UP, STORM_DOWN) do
			local model = humanoid.Parent
			local targetRoot = model and model:FindFirstChild("HumanoidRootPart") :: BasePart?
			if model and model:IsA("Model") and targetRoot then
				add(model, groundAt(targetRoot.Position))
			end
		end
		for _ = 1, def.StormRandomBolts or 0 do
			local angle = seeds:NextNumber(0, math.pi * 2)
			local distance = (radius - boltRadius / 2) * math.sqrt(seeds:NextNumber())
			add(nil, groundAt(center + Vector3.new(math.cos(angle) * distance, 12, math.sin(angle) * distance)))
		end
	end
	local function land(bolt: StormBolt)
		for _, humanoid in HitboxService.InCircle(character, bolt.Position, boltRadius, 16, 30, 6) do
			local model = humanoid.Parent
			local targetRoot = model and model:FindFirstChild("HumanoidRootPart") :: BasePart?
			if model and model:IsA("Model") and targetRoot and not bolt.Struck[model] then
				bolt.Struck[model] = true
				CombatService.AbilityHit(player, model, def, castId, {
					origin = targetRoot.Position, -- from straight above: a block facing any way stops it
					stun = def.StormBoltStun or 0.45,
					worldLaunch = Vector3.new(0, 38, 0),
					hang = 0.2,
				})
			end
		end
	end
	local function judgment()
		for _, humanoid in HitboxService.InCircle(character, center, radius, 64, STORM_UP, STORM_DOWN) do
			local model = humanoid.Parent
			local targetRoot = model and model:FindFirstChild("HumanoidRootPart") :: BasePart?
			if model and model:IsA("Model") and targetRoot then
				local offset = targetRoot.Position - center
				local out = Vector3.new(offset.X, 0, offset.Z)
				out = if out.Magnitude > 0.1 then out.Unit else look
				CombatService.AbilityHit(player, model, def, castId, {
					damage = def.JudgmentDamage or 15,
					guardBreak = true,
					origin = center,
					ragdoll = def.RagdollSeconds or 1.4,
					worldLaunch = out * 40 + Vector3.new(0, 38, 0),
				})
			end
		end
	end

	while true do
		RunService.Heartbeat:Wait()
		local t = workspace:GetServerTimeNow() - t0
		local humanoid = character:FindFirstChildOfClass("Humanoid")
		if t >= total or player.Parent == nil or player.Character ~= character or not humanoid or humanoid.Health <= 0 or not root.Parent then
			break
		end
		if not judged then -- the storm goes where the caster goes
			center = groundAt(root.Position)
		end
		if t >= 0.6 and not slamming then
			local height = center.Y + standing + lift
			if not lifted or math.abs(hover.Position.Y - height) > 0.05 then
				hover.Position = Vector3.new(root.Position.X, height, root.Position.Z)
			end
			if not lifted then
				lifted = true
				hover.Enabled = true
			end
		end
		if not drifting and t >= cutscene then
			drifting = true
			StateService.ApplySlow(character, def.StormDriftMultiplier or 0.4, total - t, 0, "Float")
		end
		-- a stun that ran out leaves the caster Idle: they are still busy with the storm
		if drifting and StateService.GetState(character) == "Idle" then
			StateService.Set(character, "Casting", total - t)
		end
		local volleyAt = volleys[nextVolley]
		if volleyAt and t >= volleyAt then
			nextVolley += 1
			callVolley(t)
		end
		for i = #bolts, 1, -1 do
			if t0 + t >= bolts[i].At then
				land(table.remove(bolts, i) :: StormBolt)
			end
		end
		if not judged and t >= judgmentHit then
			judged = true
			judgment()
		end
		if not slamming and t >= slamAt then -- down in part of the time: the rest is for lag
			slamming = true
			StateService.SetRooted(character, t0 + judgmentHit + (def.StormKneelSeconds or 0.9))
			local floor = center + Vector3.new(0, standing, 0)
			hover.Responsiveness = 80
			hover.MaxVelocity = math.max(20, (root.Position.Y - floor.Y) / ((judgmentHit - slamAt) * 0.58))
			hover.Position = floor
		end
		if not landed and t >= judgmentHit + 0.2 then
			landed = true
			hover.Enabled = false
		end
	end
	hover:Destroy()
	attachment:Destroy()
	abilityZone:FireAllClients(character, def.Id, "End")
end

-- Channelled beam (Star Cannon). The caster is rooted from the key press (can't walk, jump or turn;
-- the direction is the aim at the press). After the charge (WindupSeconds) the beam fires from the
-- hands for BeamSeconds: every BeamTickSeconds a BeamWidth-square box along it (Range studs, less at
-- a wall) is checked. An enemy's first contact deals Damage (x rarity Power), every later tick
-- BeamTickDamage, up to BeamMaxDamage per enemy; each clean tick slows them (refreshing). A front
-- block stops a tick but drains GuardDamage guard. A stun / ragdoll / death on the caster (the cast is
-- no longer current) cancels the charge or stops the beam; everyone is told (AbilityBeam "Stop").
local BEAM_HANDS = Vector3.new(0, -0.1, 1.65) -- between the palms at the thrust (StarCannonKeyframes, forward kinematics): right, up, forward from the root
local BEAM_LOWER = 0.4 -- arms come down after the beam
local function useBeam(player: Player, character: Model, root: BasePart, def: AbilityDef, aim: Vector3, castId: number)
	local forward = Vector3.new(aim.X, 0, aim.Z)
	forward = if forward.Magnitude > 0.01 then forward.Unit else Vector3.new(root.CFrame.LookVector.X, 0, root.CFrame.LookVector.Z).Unit
	local charge = def.WindupSeconds or 1.5
	local seconds = def.BeamSeconds or 2
	local t0 = workspace:GetServerTimeNow()
	StateService.SetRooted(character, t0 + charge + seconds + BEAM_LOWER)
	root.CFrame = CFrame.lookAt(root.Position, root.Position + forward)
	local function cancel()
		StateService.SetRooted(character, 0)
		abilityBeam:FireAllClients(character, def.Id, "Stop")
	end

	-- the charge: watched every frame so an interruption frees the caster at once
	local chargeEnds = os.clock() + charge
	while os.clock() < chargeEnds do
		if not CombatService.IsCastCurrent(player, castId) or not root.Parent then
			cancel()
			return
		end
		RunService.Heartbeat:Wait()
	end

	local origin = root.Position + forward * BEAM_HANDS.Z + Vector3.yAxis * BEAM_HANDS.Y
	local wall = workspace:Raycast(origin, forward * def.Range, Projectile.Filters(character).World)
	local length = if wall then math.max(1, wall.Distance) else def.Range
	abilityBeam:FireAllClients(character, def.Id, "Fire", origin, forward, length, workspace:GetServerTimeNow())

	local width = def.BeamWidth or 12
	local interval = def.BeamTickSeconds or 0.2
	local first = def.Damage * Rarities.Defs[def.Rarity].Power
	local tick = def.BeamTickDamage or 2
	local cap = def.BeamMaxDamage or math.huge
	local box = CFrame.lookAt(origin + forward * (length / 2), origin + forward * length)
	local size = Vector3.new(width, width, length)
	local dealt: { [Model]: number } = {}
	local ticks = math.floor(seconds / interval + 0.5)
	for i = 0, ticks do
		if not CombatService.IsCastCurrent(player, castId) or not root.Parent then
			cancel()
			return
		end
		local impacts: { { Target: Model, Position: Vector3 } } = {}
		for _, humanoid in HitboxService.Query(character, box, size, 24) do
			local model = humanoid.Parent
			if not model or not model:IsA("Model") then
				continue
			end
			local isFirst = dealt[model] == nil
			local amount = math.min(if isFirst then first else tick, cap - (dealt[model] or 0))
			if amount <= 0 then
				continue
			end
			dealt[model] = dealt[model] or 0
			local result = CombatService.TickHit(player, model, amount, origin, def.Id, if isFirst then 2 else (def.GuardDamage or 1))
			if result == "Hit" then
				dealt[model] += amount
				if def.SlowMultiplier and def.SlowSeconds then
					StateService.ApplySlow(model, def.SlowMultiplier, def.SlowSeconds + interval, def.SlowJumpMultiplier, def.SlowKind)
				end
				if isFirst then
					local targetRoot = model:FindFirstChild("HumanoidRootPart") :: BasePart?
					if targetRoot then
						table.insert(impacts, { Target = model, Position = targetRoot.Position })
					end
				end
			end
		end
		if #impacts > 0 then
			abilityImpact:FireAllClients(character, def.Id, impacts, workspace:GetServerTimeNow())
		end
		if i < ticks then
			task.wait(interval)
		end
	end
end

-- Lock-on teleport (Shadow Swap): after the wind-up the SERVER moves the caster behind the target
-- (shared/Teleport: the same rules the caster's client predicted with). If the target died or left
-- range during the wind-up, the nearest other enemy is used; if there's none, the caster stays put.
-- Every client then plays the vanish -> ribbon -> reappear from AbilityTeleport. No damage, no status:
-- it only sets up the next attack (landing behind also gets past a front block).
local TELEPORT_RANGE_GRACE = 5 -- the target may step this much further away during the wind-up
local function validTeleportPick(character: Model, root: BasePart, pick: Model, range: number): boolean
	if pick == character or not pick:IsDescendantOf(workspace) or not CollectionService:HasTag(pick, "Fighter") then
		return false
	end
	local humanoid = pick:FindFirstChildOfClass("Humanoid")
	local pickRoot = pick:FindFirstChild("HumanoidRootPart") :: BasePart?
	return humanoid ~= nil and humanoid.Health > 0 and pickRoot ~= nil
		and (pickRoot.Position - root.Position).Magnitude <= range + TELEPORT_RANGE_GRACE
end
local function useTeleport(player: Player, character: Model, root: BasePart, def: AbilityDef, castId: number, target: Model)
	task.wait(def.WindupSeconds or 0)
	if not CombatService.IsCastCurrent(player, castId) or not root.Parent then
		return
	end
	local targetRoot = target:FindFirstChild("HumanoidRootPart") :: BasePart?
	local humanoid = target:FindFirstChildOfClass("Humanoid")
	if not target.Parent or not targetRoot or not humanoid or humanoid.Health <= 0
		or (targetRoot.Position - root.Position).Magnitude > def.Range + TELEPORT_RANGE_GRACE then
		local other = Teleport.Nearest(character, def.Range)
		if not other then
			return
		end
		target = other
	end
	local landing = Teleport.Behind(character, target, def.BehindStuds or 3)
	if not landing then
		return
	end
	local from = root.Position
	character:PivotTo(landing)
	root.AssemblyLinearVelocity = Vector3.zero
	abilityTeleport:FireAllClients(character, def.Id, from, landing.Position, target, workspace:GetServerTimeNow())
end

-- The dash itself already happened on the player's client; check it stays within MaxDashStuds.
local function useDash(player: Player, root: BasePart, def: AbilityDef)
	CombatService.WatchMovement(player, root, def.MaxDashStuds or def.Range + 2, def.DashWindowSeconds or 1)
end

local function onUseAbility(player: Player, slot: number, aim: Vector3, pick: Model?)
	local data = DataService.Get(player)
	if not data or slot > AbilityService.SlotCount(player) then
		return
	end
	local uniqueId = data.Equipped[slot]
	if not uniqueId then
		return
	end
	local owned = data.Inventory[uniqueId]
	local def = owned and defsById[owned.AbilityId]
	if not def or def.External then
		return -- (External: cast by the friend's combat system, e.g. Sever through his CombatServer)
	end

	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not character or not humanoid or humanoid.Health <= 0 or not root then
		return
	end

	local now = os.clock()
	local perPlayer = readyAt[player]
	if not perPlayer then
		perPlayer = {}
		readyAt[player] = perPlayer
	end
	local function reject(reason: string)
		-- Tell the client so it puts its local cooldown back (it started it optimistically).
		combatResult:FireClient(player, "Ability", slot, false, math.max(0, (perPlayer[def.Id] or 0) - now), reason)
		if def.Type == "Movement" then
			-- Its client may have dashed anyway (a cheat, or a clock that drifted); only normal walking
			-- is let through.
			CombatService.WatchMovement(player, root, humanoid.WalkSpeed * (def.DashWindowSeconds or 1) + 2, def.DashWindowSeconds or 1)
		end
	end

	-- Per-ability request limit (on top of RemoteGuard's shared one): every request counts, even rejected ones.
	if def.MinRequestSeconds then
		local requests = lastRequest[player]
		if not requests then
			requests = {}
			lastRequest[player] = requests
		end
		local last = requests[def.Id]
		requests[def.Id] = now
		if last and now - last < def.MinRequestSeconds then
			reject("TooSoon") -- never silent: the client has already started its animation
			return
		end
	end

	-- Cooldown on the server clock.
	if now < (perPlayer[def.Id] or 0) - LATENCY_ALLOWANCE then
		reject("Cooldown")
		return
	end
	-- Lock-on teleport with no enemy in range: not cast, so no cooldown is spent (the client puts its
	-- local cooldown back from this reject).
	local lockTarget: Model? = nil
	if def.Teleport then
		-- The client's own pick when it checks out (a living fighter within range, plus a little for
		-- lag), so the caster lands where their screen predicted; otherwise the server's nearest.
		lockTarget = if pick and validTeleportPick(character, root, pick, def.Range) then pick else Teleport.Nearest(character, def.Range)
		if not lockTarget then
			reject("NoTarget")
			return
		end
	end
	-- Combat state: not stunned / ragdolled / blocking / mid-cast / in an M1's startup, and
	-- AirUsable if in the air. This also starts the cast (its id cancels with interruptions).
	local castId = CombatService.BeginCast(player, def)
	if not castId then
		reject("State")
		return
	end
	-- Studio-only test toggle (the "No cooldown" button): never applies in the live game.
	local devNoCooldown = RunService:IsStudio() and player:GetAttribute("DevNoCooldown") == true
	perPlayer[def.Id] = now + (if devNoCooldown then 0 else def.Cooldown)

	-- Everyone else plays the animation + VFX (the attacker already did, instantly).
	for _, other in Players:GetPlayers() do
		if other ~= player then
			abilityUsed:FireClient(other, character, def.Id, aim)
		end
	end

	if def.Crescent then
		useCrescent(player, character, root, def, aim, castId)
	elseif def.Domain then
		useDomain(player, character, root, def, castId)
	elseif def.Storm then
		useStorm(player, character, root, def, castId)
	elseif def.Beam then
		useBeam(player, character, root, def, aim, castId)
	elseif def.Type == "Melee" then
		useMelee(player, character, root, def, aim, castId)
	elseif def.Type == "Projectile" and def.ServerClock then
		useClockProjectile(player, character, root, def, aim, castId)
	elseif def.Type == "Projectile" then
		useProjectile(player, character, root, def, aim, castId)
	elseif def.Type == "AoE" then
		useAoe(player, character, root, def, castId)
	elseif def.Type == "Movement" and def.Teleport and lockTarget then
		useTeleport(player, character, root, def, castId, lockTarget)
	elseif def.Type == "Movement" then
		useDash(player, root, def)
	end
end

local function isUnitVector(x: unknown): boolean
	if typeof(x) ~= "Vector3" then
		return false
	end
	local v = x :: Vector3
	return RemoteGuard.IsFiniteNumber(v.X)
		and RemoteGuard.IsFiniteNumber(v.Y)
		and RemoteGuard.IsFiniteNumber(v.Z)
		and math.abs(v.Magnitude - 1) < 0.05
end

local function giveStudioStarters(player: Player)
	-- PlayerAdded handlers run in no fixed order, so wait for DataService to load the player.
	while not DataService.Get(player) and player.Parent do
		task.wait()
	end
	local data = DataService.Get(player)
	for slot, abilityId in STUDIO_STARTER_ABILITIES do
		local uniqueId = AbilityService.AddToStorage(player, abilityId, nil)
		-- Also put it on the hotbar (slot 1, 2, ...) if that slot is free and it isn't there already.
		local alreadyEquipped = false
		if data then
			for _, equipped in data.Equipped do
				local owned = equipped and data.Inventory[equipped]
				if owned and owned.AbilityId == abilityId then
					alreadyEquipped = true
				end
			end
		end
		if uniqueId and data and not alreadyEquipped and not data.Equipped[slot] then
			AbilityService.Equip(player, uniqueId, slot)
		end
	end
end

function AbilityService.Init()
	abilityUsed = Remotes.Event("AbilityUsed")
	abilityHit = Remotes.Event("AbilityHit")
	combatResult = Remotes.Event("CombatResult")
	abilityImpact = Remotes.Event("AbilityImpact")
	abilityLaunch = Remotes.Event("AbilityLaunch")
	abilityStrike = Remotes.Event("AbilityStrike")
	abilityTeleport = Remotes.Event("AbilityTeleport")
	abilityBeam = Remotes.Event("AbilityBeam")
	abilityZone = Remotes.Event("AbilityZone")
end

function AbilityService.Start()
	RemoteGuard.Event("EquipAbility", { PerSecond = 4, Burst = 8 }, function(uniqueId, slot)
		return RemoteGuard.IsString(uniqueId, 64) and RemoteGuard.IsInteger(slot, 1, Economy.MaxSlots)
	end, function(player, uniqueId, slot)
		AbilityService.Equip(player, uniqueId, slot)
	end)

	RemoteGuard.Event("UnequipAbility", { PerSecond = 4, Burst = 8 }, function(slot)
		return RemoteGuard.IsInteger(slot, 1, Economy.MaxSlots)
	end, function(player, slot)
		AbilityService.Unequip(player, slot)
	end)

	RemoteGuard.Event("UseAbility", { PerSecond = 5, Burst = 5 }, function(slot, aim, pick)
		return RemoteGuard.IsInteger(slot, 1, Economy.MaxSlots) and isUnitVector(aim)
			and (pick == nil or (typeof(pick) == "Instance" and pick:IsA("Model")))
	end, onUseAbility)

	if RunService:IsStudio() then
		Players.PlayerAdded:Connect(giveStudioStarters)
		for _, player in Players:GetPlayers() do
			task.spawn(giveStudioStarters, player)
		end

		-- Studio-only QA hook (Frost Jab stage 7: a second hit inside the slow, which the 3 s cooldown
		-- never allows from one player). A server-side BindableFunction, never a remote, never in the
		-- live game: Invoke("Melee", player, abilityId) runs the real melee path (hitbox, damage,
		-- slow, AbilityImpact) once, skipping only the cooldown and request checks.
		-- Thunder Lance stage 7: Invoke("Projectile", player, abilityId, origin, direction) flies the real
		-- server-clock projectile (sweeps, damage, AbilityLaunch / AbilityHit) from an exact origin and
		-- direction, and returns where it stopped and what it hit (a 2-stud pass vs a 3-stud miss, walls).
		local hook = Instance.new("BindableFunction")
		hook.Name = "AbilityTestHook"
		hook.OnInvoke = function(action: string, player: Player, abilityId: string, origin: Vector3?, direction: Vector3?): any
			local def = defsById[abilityId]
			local character = player and player.Character
			local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
			if not def or not character or not root then
				return false
			end
			hookCasts -= 1
			if action == "Projectile" and def.ServerClock and origin and direction then
				return useClockProjectile(player, character, root, def, direction, hookCasts, { Origin = origin, Direction = direction })
			end
			if action == "Crescent" and def.Crescent then
				local look = root.CFrame.LookVector
				task.spawn(useCrescent, player, character, root, def, Vector3.new(look.X, 0, look.Z).Unit, hookCasts, true)
				return true
			end
			if action == "AoE" and def.Type == "AoE" then
				task.spawn(useAoe, player, character, root, def, hookCasts, true)
				return true
			end
			if action ~= "Melee" or def.Type ~= "Melee" then
				return false
			end
			local look = root.CFrame.LookVector
			task.spawn(useMelee, player, character, root, def, Vector3.new(look.X, 0, look.Z).Unit, hookCasts, true)
			return true
		end
		hook.Parent = game:GetService("ServerStorage"):FindFirstChild("Dev") or game:GetService("ServerStorage")

		-- Studio-only "No cooldown" test button (client: AbilityController). The remote is only created
		-- in Studio, so it never exists in the live game; it flips the player's DevNoCooldown attribute.
		local devToggle = Instance.new("RemoteEvent")
		devToggle.Name = "DevNoCooldown"
		devToggle.OnServerEvent:Connect(function(player: Player)
			local on = player:GetAttribute("DevNoCooldown") ~= true
			player:SetAttribute("DevNoCooldown", on)
			if on then
				readyAt[player] = nil -- anything already cooling down is ready now
			end
		end)
		devToggle.Parent = ReplicatedStorage:WaitForChild("Remotes")
	end

	Players.PlayerRemoving:Connect(function(player)
		readyAt[player] = nil
		lastRequest[player] = nil
	end)
end

return AbilityService
