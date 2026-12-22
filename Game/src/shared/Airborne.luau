--!strict
-- Airborne: is a fighter really in the air? One rule for the server (which decides) and the client (which
-- checks first, so it never plays a ground-only ability the server will refuse).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Combat = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"):WaitForChild("Combat"))

local Airborne = {}

-- Height of the root above the ground under it (fighters ignored, so a dummy underneath doesn't count as
-- ground) vs. its normal standing height.
-- landingSeconds: a fighter who'll have landed within this time counts as grounded already.
function Airborne.Check(character: Model, landingSeconds: number?): boolean
	local root = character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not root then
		return false
	end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { character }
	params.CollisionGroup = "Fighters"
	local result = workspace:Raycast(root.Position, Vector3.new(0, -50, 0), params)
	local height = if result then root.Position.Y - result.Position.Y else math.huge
	local ahead = landingSeconds or 0
	height += root.AssemblyLinearVelocity.Y * ahead - workspace.Gravity * ahead * ahead / 2
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local standing = (if humanoid then humanoid.HipHeight else 2) + root.Size.Y / 2
	return height >= standing + Combat.Downslam.MinHeight
end

return Airborne
