--!strict
-- CombatBridge: what the friend's combat system (ServerScriptService.CombatServer / WorldSlash, kept in the
-- place, not this repo) needs from Spin for Abilities. It requires this module directly.
--   HasEquipped(player, abilityId)  Sever is a hotbar ability: only someone who has it equipped may cast it
--   NoteDamage(attacker, target)    his M1s / Sever count for KO credit and the kill feed
-- The rest of the bridge lives where the rules are: StateService.applyMovement (his flags slow / root /
-- stop movement), CombatService (his block, i-frames and stuns for ability hits; ability stuns lock his
-- moves; casting blocks his moves via the AbilityCastUntil attribute).

local Players = game:GetService("Players")

local Services = script.Parent

local CombatBridge = {}

function CombatBridge.HasEquipped(player: Player, abilityId: string): boolean
	local DataService = require(Services:WaitForChild("DataService")) :: any
	local data = DataService.Get(player)
	if not data then
		return false
	end
	for _, uniqueId in data.Equipped do
		local owned = uniqueId and data.Inventory[uniqueId]
		if owned and owned.AbilityId == abilityId then
			return true
		end
	end
	return false
end

function CombatBridge.NoteDamage(attacker: Model, target: Model)
	local CombatService = require(Services:WaitForChild("CombatService")) :: any
	local player = Players:GetPlayerFromCharacter(attacker)
	if player then
		CombatService.NoteDamage(target, player)
	end
end

return CombatBridge
