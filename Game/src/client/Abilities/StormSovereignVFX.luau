--!strict
-- StormSovereignVFX: the Storm Sovereign ability (Ascended). Shared/Config/Abilities "StormSovereign" holds
-- the numbers; the look is images/abilities/storm sovereign v2.png.
--
-- Timeline (storm seconds, from the key press on the server clock):
--   0   - 2.2  CUTSCENE   one arm to the sky, wind lifts the caster, a ring of storm cloud closes round an
--                         open eye, a bolt strikes them and stays as a CROWN of lightning. Everyone sees it
--                         happen; only the caster's own camera is taken (four shots, black bars)
--   2.5 - 6.6  VOLLEYS    (AbilityStrike, one per bolt) a warning circle closes for 0.6 s, then a bolt drops
--                         from the ring: flash, dust, rocks, scorch
--   7.0 - 8.2  WARNING    the ring shrinks shut, the sky blackens, the crown grows, a ring closes over the zone;
--                         from 7.8 the caster slams down
--   8.2        JUDGMENT   strikes as they land: one giant bolt, a white shockwave and a wall of dust race to the edge
--   8.4 - 12.6 AFTERMATH  the cloud tears apart; cracks and scorch fade
-- The whole storm follows the caster until Judgment, which fixes it where it struck (called bolts stay put).
-- One RenderStepped loop per storm moves everything from Storm.T; bolts are pooled Beams (VFX/LightningBolt).
-- Look checks: StormSovereignVFX.TimeScale, or in Studio the workspace attribute "StormFreezeAt" (storm
-- seconds) holds the next cast's visuals at that moment until the attribute is cleared.

local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared:WaitForChild("Types"))
local Abilities = require(Shared:WaitForChild("Config"):WaitForChild("Abilities"))
local Projectile = require(Shared:WaitForChild("Projectile"))
local LightningBolt = require(script.Parent.Parent:WaitForChild("VFX"):WaitForChild("LightningBolt"))
local Quality = require(script.Parent.Parent:WaitForChild("VFX"):WaitForChild("Quality"))
local Pose = require(script.Parent:WaitForChild("Pose"))
local Keyframes = require(script.Parent:WaitForChild("StormSovereignKeyframes"))

local DEF: Types.AbilityDef = (function()
	for _, def in Abilities do
		if def.Id == "StormSovereign" then
			return def
		end
	end
	error("StormSovereign is missing from Config/Abilities")
end)()

local CORE = Color3.fromRGB(242, 248, 255)
local GLOW = Color3.fromRGB(120, 180, 255)
local MAIN = Color3.fromRGB(30, 90, 255)
local CLOUD = Color3.fromRGB(26, 36, 64)
local CLOUD_LIT = Color3.fromRGB(92, 128, 205)
local CLOUD_BODY = Color3.fromRGB(56, 74, 126)
local SKY = Color3.fromRGB(8, 11, 20)
local DUST = Color3.fromRGB(120, 130, 152)

local CUTSCENE = DEF.WindupSeconds or 2.2
local TOTAL = DEF.StormSeconds or 9.5
local WARN = DEF.StormWarnSeconds or 0.6
local JUDGE_AT = DEF.JudgmentAt or 7
local JUDGE_HIT = JUDGE_AT + (DEF.JudgmentWarnSeconds or 1.2)

local CONFIG = {
	CLOUD_HEIGHT = 42,
	RING_RADIUS = 37,
	CLOSED = 0.36, -- the ring's size (x) when the eye has closed for Judgment
	CROWN_AT = 1.8,
	CROWN_RADIUS = 1.25,
	CROWN_LIFT = 1.25, -- studs above the head's centre
	GONE_AT = TOTAL + 3.1, -- the last cracks have faded
	SKY_REACH = 90, -- studs past the zone's edge where the sky still changes
	SHAKE_REACH = 120,
	FLASHES_PER_SECOND = 3,
	BARS = 0.11, -- black bars in the cutscene: share of the screen's height, each
	BLEND_OUT = 0.35, -- the camera's way back to the player
	TEX = {
		Smoke = "rbxassetid://114965428672642", -- 4x4 flipbook
		Glow = "rbxassetid://125847870568618",
		Star = "rbxassetid://102941673848579",
		Spark = "rbxassetid://93020102460287",
		Streak = "rbxassetid://118515517236816",
		Ring = "rbxassetid://130368105005697",
		Scorch = "rbxassetid://74859395701291",
		Crater = "rbxassetid://95185080474814",
		CraterGlow = "rbxassetid://110544073335580",
		Line = "rbxassetid://84034366441002", -- soft_beam: bright along the middle, soft to both sides
	},
	SOUNDS = { -- all Pro Sound Effects (Roblox's licensed library)
		Rumble = { Id = "rbxassetid://9113221411", Volume = 0.8, Pitch = 0.85 }, -- Avalanche Rumble 2
		Storm = { Id = "rbxassetid://9120015808", Volume = 0.7, Pitch = 0.95 }, -- Thunder And Rain 1
		Thunder = { Id = "rbxassetid://9120017068", Volume = 0.9, Pitch = 1.25 }, -- Thunder Distant Boom Thud
		Judgment = { Id = "rbxassetid://9120017068", Volume = 1.6, Pitch = 0.7 },
		ZapA = { Id = "rbxassetid://9116277954", Volume = 0.8, Pitch = 1 }, -- Lightning Flashes Quick Bursts
		ZapB = { Id = "rbxassetid://9116275998", Volume = 0.8, Pitch = 1 },
		ZapC = { Id = "rbxassetid://9116279358", Volume = 0.8, Pitch = 1 },
		Whoosh = { Id = "rbxassetid://9126228629", Volume = 0.6, Pitch = 0.7 },
	},
}

local BOLT_LAYERS: { LightningBolt.Layer } = {
	{ Width = 3.4, Color = Color3.fromRGB(45, 110, 255), Transparency = 0.05, ZOffset = 0.3, LightEmission = 1 },
	{ Width = 1.1, Color = CORE, Transparency = 0, ZOffset = 0.6, LightEmission = 1 },
}
local JUDGE_LAYERS: { LightningBolt.Layer } = {
	{ Width = 6, Color = Color3.fromRGB(45, 110, 255), Transparency = 0, ZOffset = 0.5, LightEmission = 1 },
	{ Width = 1.9, Color = CORE, Transparency = 0, ZOffset = 1, LightEmission = 1 },
}
-- The soft light round a bolt is one straight Beam: a wide layer on every short segment shows its corners.
local HALO_LAYERS: { LightningBolt.Layer } = { { Width = 9, Color = MAIN, Transparency = 0.45, LightEmission = 0.5 } }
local ARC_LAYERS: { LightningBolt.Layer } = {
	{ Width = 0.9, Color = MAIN, Transparency = 0.25, ZOffset = 0, LightEmission = 1 },
	{ Width = 0.22, Color = CORE, Transparency = 0, ZOffset = 0.2, LightEmission = 1 },
}

local StormSovereignVFX = {}
StormSovereignVFX.CONFIG = CONFIG
StormSovereignVFX.TimeScale = 1

local player = Players.LocalPlayer
local STUDIO = RunService:IsStudio()
local castTrack: AnimationTrack? = nil

-- ===== Small helpers =====

local function folder(): Folder
	local existing = workspace:FindFirstChild("ClientVFX")
	if existing and existing:IsA("Folder") then
		return existing
	end
	local f = Instance.new("Folder")
	f.Name = "ClientVFX"
	f.Parent = workspace
	return f
end

local function fxPart(name: string, size: Vector3, parent: Instance): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Size = size
	p.Transparency = 1
	p.Parent = parent
	return p
end

local function seq(points: { { number } }): NumberSequence
	local out = {}
	for _, p in points do
		table.insert(out, NumberSequenceKeypoint.new(p[1], p[2]))
	end
	return NumberSequence.new(out)
end

local function emitter(parent: Instance, props: { [string]: any }): ParticleEmitter
	local e = Instance.new("ParticleEmitter")
	e.Rate = 0
	e.LightInfluence = 0
	e.Shape = Enum.ParticleEmitterShape.Box
	for k, v in props do
		(e :: any)[k] = v
	end
	e.TimeScale = math.clamp(StormSovereignVFX.TimeScale, 0, 1)
	if Quality.Low then
		e.Rate *= 0.5
	end
	e.Parent = parent
	return e
end

local function amount(n: number): number
	return if Quality.Low then math.ceil(n / 2) else n
end

local SMOKE = {
	Texture = CONFIG.TEX.Smoke,
	FlipbookLayout = Enum.ParticleFlipbookLayout.Grid4x4,
	FlipbookMode = Enum.ParticleFlipbookMode.Loop,
	FlipbookFramerate = NumberRange.new(8, 14),
	FlipbookStartRandom = true,
	Rotation = NumberRange.new(0, 360),
}
local function smoke(parent: Instance, props: { [string]: any }): ParticleEmitter
	local merged = table.clone(SMOKE) :: { [string]: any }
	for k, v in props do
		merged[k] = v
	end
	return emitter(parent, merged)
end

-- A flat image lying on the ground: SurfaceGui, so it glows. Resize the part to resize the image.
local function groundImage(name: string, at: CFrame, diameter: number, image: string, color: Color3, parent: Instance, brightness: number?): (Part, ImageLabel)
	local p = fxPart(name, Vector3.new(diameter, 0.05, diameter), parent)
	p.CFrame = at
	local gui = Instance.new("SurfaceGui")
	gui.Face = Enum.NormalId.Top
	gui.LightInfluence = 0
	gui.Brightness = brightness or 1.5
	gui.CanvasSize = Vector2.new(512, 512)
	gui.Parent = p
	local label = Instance.new("ImageLabel")
	label.BackgroundTransparency = 1
	label.Size = UDim2.fromScale(1, 1)
	label.AnchorPoint = Vector2.new(0.5, 0.5)
	label.Position = UDim2.fromScale(0.5, 0.5)
	label.Image = image
	label.ImageColor3 = color
	label.Parent = gui
	return p, label
end

local function groundDecal(name: string, at: CFrame, diameter: number, image: string, parent: Instance): Decal
	local p = fxPart(name, Vector3.new(diameter, 0.05, diameter), parent)
	p.CFrame = at
	local decal = Instance.new("Decal")
	decal.Face = Enum.NormalId.Top
	decal.Texture = image
	decal.Parent = p
	return decal
end

local function playSound(key: string, at: Vector3, pitch: number?, looped: boolean?): Sound
	local info = (CONFIG.SOUNDS :: any)[key]
	local holder = fxPart(`Sound_{key}`, Vector3.one * 0.2, folder())
	holder.CFrame = CFrame.new(at)
	local sound = Instance.new("Sound")
	sound.SoundId = info.Id
	sound.Volume = info.Volume
	sound.PlaybackSpeed = info.Pitch * (pitch or 1)
	sound.RollOffMinDistance = 35
	sound.RollOffMaxDistance = 400
	sound.Looped = looped == true
	sound.Parent = holder
	sound:Play()
	sound.Ended:Once(function()
		holder:Destroy()
	end)
	task.delay(16, function()
		holder:Destroy()
	end)
	return sound
end

local function bolt(params: LightningBolt.Params): LightningBolt.Bolt?
	params.Texture = CONFIG.TEX.Line
	if STUDIO and type(workspace:GetAttribute("StormFreezeAt")) == "number" then
		params.Hold = 3 -- still there when the freeze is looked at
	end
	return LightningBolt.Draw(params)
end

local function quadOut(x: number): number
	x = math.clamp(x, 0, 1)
	return 1 - (1 - x) * (1 - x)
end
local function smooth(x: number): number
	x = math.clamp(x, 0, 1)
	return x * x * (3 - 2 * x)
end
local function between(t: number, from: number, to: number): number
	return math.clamp((t - from) / (to - from), 0, 1)
end

-- ===== Storm state =====

type Rock = { Part: BasePart, Velocity: Vector3, Spin: Vector3, Born: number, Floor: number, Rest: boolean }
type Strike = {
	At: number, -- storm time it lands
	Position: Vector3,
	Seed: number,
	Circle: Part?,
	Rim: ImageLabel?,
	Closing: ImageLabel?,
	Fill: ImageLabel?,
	Landed: boolean,
	Bolt: LightningBolt.Bolt?,
	Scorch: Decal?,
	Wave: Part?,
	WaveImage: ImageLabel?,
}
type CloudPuff = { Attachment: Attachment, Emitter: ParticleEmitter, Angle: number, Radius: number, Height: number }
type CrownLink = { A0: Attachment, A1: Attachment, Beams: { Beam }, Spike: boolean, Angle: number }
type Storm = {
	Character: Model,
	Center: CFrame,
	Radius: number,
	T: number,
	StartedAt: number, -- server time of the key press
	Slowed: boolean,
	Folder: Folder,
	Strikes: { Strike },
	Rocks: { Rock },
	Ended: boolean, -- cut short (the caster died or left)
	CloseAt: number, -- storm time everything is gone
	RingScale: number,
	RingAngle: number,
	Rng: Random,
}
local storms: { [Model]: Storm } = {}

-- ===== Sky =====
-- One set of lighting changes shared by every storm; the originals come back exactly when the last one ends.
type SkyBase = { Brightness: number, Outdoor: Color3, Exposure: number, Atmosphere: Atmosphere?, Density: number, Color: Color3, Decay: Color3, Haze: number }
local skyBase: SkyBase? = nil
local skyLevel = 0
local skyPulse = 0 -- a bolt lights the clouds up for a moment

local function setSky(level: number, dt: number)
	skyLevel += (level - skyLevel) * math.min(1, dt * 5)
	skyPulse = math.max(0, skyPulse - dt * 6)
	if level == 0 and skyLevel < 0.01 then
		local base = skyBase
		if base then
			Lighting.Brightness = base.Brightness
			Lighting.OutdoorAmbient = base.Outdoor
			Lighting.ExposureCompensation = base.Exposure
			local a = base.Atmosphere
			if a then
				a.Density, a.Color, a.Decay, a.Haze = base.Density, base.Color, base.Decay, base.Haze
			end
			skyBase = nil
		end
		skyLevel = 0
		return
	end
	local base = skyBase
	if not base then
		local a = Lighting:FindFirstChildOfClass("Atmosphere")
		base = {
			Brightness = Lighting.Brightness,
			Outdoor = Lighting.OutdoorAmbient,
			Exposure = Lighting.ExposureCompensation,
			Atmosphere = a,
			Density = if a then a.Density else 0,
			Color = if a then a.Color else Color3.new(),
			Decay = if a then a.Decay else Color3.new(),
			Haze = if a then a.Haze else 0,
		}
		skyBase = base
	end
	local b = base :: SkyBase
	local k = math.min(skyLevel, 1)
	local deep = math.max(skyLevel - 1, 0) -- 0..0.5: Judgment is darker still
	Lighting.Brightness = b.Brightness * (1 - 0.8 * k) + skyPulse * 0.8
	Lighting.OutdoorAmbient = b.Outdoor:Lerp(Color3.fromRGB(52, 66, 108), k):Lerp(Color3.fromRGB(26, 34, 62), deep)
	Lighting.ExposureCompensation = b.Exposure - 0.15 * k - 0.5 * deep + skyPulse * 0.15
	local a = b.Atmosphere
	if a then
		a.Density = b.Density + (0.36 - b.Density) * k
		a.Color = b.Color:Lerp(Color3.fromRGB(15, 20, 38), k):Lerp(SKY, deep * 2):Lerp(CLOUD_LIT, skyPulse * 0.35)
		a.Decay = b.Decay:Lerp(SKY, k)
		a.Haze = b.Haze + (4 - b.Haze) * k
	end
end

-- ===== Screen: flash, shake, the caster's cutscene camera =====

local flashTimes: { number } = {}
local function screenFlash(strength: number)
	local now = os.clock()
	for i = #flashTimes, 1, -1 do
		if now - flashTimes[i] > 1 then
			table.remove(flashTimes, i)
		end
	end
	if #flashTimes >= CONFIG.FLASHES_PER_SECOND then
		return
	end
	table.insert(flashTimes, now)
	local effect = Instance.new("ColorCorrectionEffect")
	effect.Name = "StormFlash"
	effect.Brightness = 0.22 * strength
	effect.TintColor = Color3.new(1, 1, 1):Lerp(Color3.fromRGB(205, 225, 255), strength)
	effect.Parent = Lighting
	local connection: RBXScriptConnection
	connection = RunService.RenderStepped:Connect(function(dt)
		effect.Brightness -= dt * 1.2 * strength
		if effect.Brightness <= 0 then
			connection:Disconnect()
			effect:Destroy()
		end
	end)
end

type Cutscene = { Character: Model, Base: CFrame, T: number, Confirmed: boolean, Cancelled: boolean, Gui: ScreenGui, Top: Frame, Bottom: Frame, Fov: number, Hidden: { ScreenGui } }
local cutscene: Cutscene? = nil
local shake = 0 -- degrees now; decays
local shakeClock = 0
local playerView: CFrame? = nil -- the player's own camera, kept apart from what we show
local cameraBound = false

local function shotAt(c: Cutscene, root: Vector3, head: Vector3): (CFrame, number)
	local base, t = c.Base, c.T
	local ground = base.Position
	local up = Vector3.yAxis
	local from: Vector3, to: Vector3, fov: number, roll: number
	if t < 0.6 then -- the call: low, close, looking up the raised arm
		local k = smooth(t / 0.6)
		from = base:PointToWorldSpace(Vector3.new(3.2 - 0.6 * k, -1.5, -6.2 + 0.8 * k))
		to = head + up * (0.6 + 0.7 * k)
		fov, roll = 58, -4
	elseif t < 1.2 then -- ascend: pulls back as the wind takes them up
		local k = quadOut((t - 0.6) / 0.6)
		from = base:PointToWorldSpace(Vector3.new(-5 - 2 * k, -0.6, -7.5 - 3 * k))
		to = root + up * 1.5
		fov, roll = 62, 3
	elseif t < CONFIG.CROWN_AT then -- the eye opens: straight up past the caster into the ring
		local k = smooth((t - 1.2) / 0.6)
		from = base:PointToWorldSpace(Vector3.new(3.4, -1.8, 5.5))
		to = ground + up * CONFIG.CLOUD_HEIGHT + base.LookVector * 3
		fov, roll = 84 - 8 * k, 14 * k
	else -- coronation: the crown, front on
		local k = quadOut((t - CONFIG.CROWN_AT) / 0.4)
		from = head + base.LookVector * (8.2 - 1.8 * k) - up * 0.9 + base.RightVector * 1.2
		to = head + up * 0.75
		fov, roll = 50, 0
	end
	-- never from inside a wall
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { c.Character, folder() }
	local hit = workspace:Raycast(root, from - root, params)
	if hit then
		from = root + (hit.Position - root) * 0.9
	end
	local cf = if (to - from).Unit:Dot(up) > 0.99 then CFrame.lookAt(from, to, base.LookVector) else CFrame.lookAt(from, to)
	return cf * CFrame.Angles(0, 0, math.rad(roll)), fov
end

local function endCutscene()
	local c = cutscene
	if c then
		cutscene = nil
		c.Gui:Destroy()
		for _, gui in c.Hidden do
			gui.Enabled = true
		end
		local camera = workspace.CurrentCamera
		if camera then
			camera.FieldOfView = c.Fov
		end
	end
end

local function unbindCamera()
	if cameraBound then
		cameraBound = false
		playerView = nil
		RunService:UnbindFromRenderStep("StormCameraRestore")
		RunService:UnbindFromRenderStep("StormCamera")
	end
end

-- The default camera script turns whatever CFrame it finds, so its own one is put back before it runs.
local function bindCamera()
	if cameraBound then
		return
	end
	cameraBound = true
	RunService:BindToRenderStep("StormCameraRestore", Enum.RenderPriority.Camera.Value - 1, function()
		local camera = workspace.CurrentCamera
		if camera and playerView then
			camera.CFrame = playerView
		end
	end)
	RunService:BindToRenderStep("StormCamera", Enum.RenderPriority.Camera.Value + 10, function(dt: number)
		local camera = workspace.CurrentCamera
		if not camera then
			return
		end
		playerView = camera.CFrame
		local view = camera.CFrame
		local c = cutscene
		if c then
			c.T += dt * StormSovereignVFX.TimeScale
			local root = c.Character:FindFirstChild("HumanoidRootPart") :: BasePart?
			local head = c.Character:FindFirstChild("Head") :: BasePart?
			if not root or not head or c.Cancelled or c.T >= CUTSCENE + CONFIG.BLEND_OUT or (c.T > 1.2 and not c.Confirmed) then
				endCutscene()
			else
				local shot, fov = shotAt(c, root.Position, head.Position)
				local back = smooth(between(c.T, CUTSCENE, CUTSCENE + CONFIG.BLEND_OUT))
				view = shot:Lerp(view, back)
				camera.FieldOfView = fov + (c.Fov - fov) * back
				local bars = CONFIG.BARS * quadOut(c.T / 0.18) * (1 - back)
				c.Top.Size = UDim2.fromScale(1, bars)
				c.Bottom.Size = UDim2.fromScale(1, bars)
			end
		end
		if shake > 0.02 then
			shakeClock += dt * 24
			local r = math.rad(shake)
			view *= CFrame.Angles(math.noise(shakeClock, 1.7) * r, math.noise(shakeClock, 7.3) * r, math.noise(shakeClock, 3.1) * r * 0.6)
			shake *= math.exp(-dt * 5)
		else
			shake = 0
		end
		camera.CFrame = view
		if not cutscene and shake == 0 then
			camera.CFrame = playerView :: CFrame
			unbindCamera()
		end
	end)
end

local function addShake(at: Vector3, degrees: number)
	local camera = workspace.CurrentCamera
	if not camera then
		return
	end
	local mine = player.Character
	local here = if mine then mine:GetPivot().Position else camera.CFrame.Position
	local k = math.clamp(1 - (here - at).Magnitude / CONFIG.SHAKE_REACH, 0, 1)
	if degrees * k > 0.1 then
		shake = math.min(math.max(shake, degrees * k), 5)
		bindCamera()
	end
end

local function startCutscene(character: Model, root: BasePart)
	endCutscene()
	local camera = workspace.CurrentCamera
	if not camera then
		return
	end
	local look = Vector3.new(root.CFrame.LookVector.X, 0, root.CFrame.LookVector.Z).Unit
	local gui = Instance.new("ScreenGui")
	gui.Name = "StormCutscene"
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = 100
	gui.ResetOnSpawn = false
	local function bar(name: string, y: number): Frame
		local f = Instance.new("Frame")
		f.Name = name
		f.BackgroundColor3 = Color3.new()
		f.BorderSizePixel = 0
		f.AnchorPoint = Vector2.new(0, y)
		f.Position = UDim2.fromScale(0, y)
		f.Size = UDim2.fromScale(1, 0)
		f.Parent = gui
		return f
	end
	local playerGui = player:WaitForChild("PlayerGui")
	local hidden: { ScreenGui } = {}
	for _, other in playerGui:GetChildren() do
		if other:IsA("ScreenGui") and other.Enabled and other.Name ~= "TouchGui" then -- hiding TouchGui would drop a held thumbstick
			other.Enabled = false
			table.insert(hidden, other)
		end
	end
	cutscene = {
		Character = character,
		Base = CFrame.lookAt(root.Position, root.Position + look),
		T = 0,
		Confirmed = storms[character] ~= nil,
		Cancelled = false,
		Gui = gui,
		Top = bar("Top", 0),
		Bottom = bar("Bottom", 1),
		Fov = camera.FieldOfView,
		Hidden = hidden,
	}
	gui.Parent = playerGui
	bindCamera()
end

-- ===== Pieces =====

local function debris(storm: Storm, at: Vector3, count: number, power: number, size: number)
	local templates = ReplicatedStorage:FindFirstChild("VFX")
	local source = templates and templates:FindFirstChild("StarCannon")
	local rock = source and source:FindFirstChild("Rock")
	local floor = workspace:Raycast(at + Vector3.yAxis * 2, Vector3.new(0, -8, 0), RaycastParams.new())
	local tint = if floor then floor.Instance.Color:Lerp(CLOUD, 0.35) else CLOUD_LIT
	for _ = 1, amount(count) do
		local p: BasePart
		if rock and rock:IsA("BasePart") then
			p = rock:Clone()
			p:ClearAllChildren()
		else
			p = Instance.new("Part")
		end
		p.Name = "StormRock"
		p.Anchored = true
		p.CanCollide = false
		p.CanQuery = false
		p.CanTouch = false
		p.CastShadow = false
		p.Transparency = 0
		p.Material = Enum.Material.Slate
		p.Color = tint
		p.Size *= size * storm.Rng:NextNumber(0.6, 1.7) / 0.6
		local angle = storm.Rng:NextNumber(0, math.pi * 2)
		local out = storm.Rng:NextNumber(0.3, 1) * power
		p.CFrame = CFrame.new(at) * CFrame.Angles(angle, angle * 2, 0)
		p.Parent = storm.Folder
		table.insert(storm.Rocks, {
			Part = p,
			Velocity = Vector3.new(math.cos(angle) * out, power * storm.Rng:NextNumber(0.9, 1.7), math.sin(angle) * out),
			Spin = Vector3.new(storm.Rng:NextNumber(-9, 9), storm.Rng:NextNumber(-9, 9), storm.Rng:NextNumber(-9, 9)),
			Born = storm.T,
			Floor = at.Y + p.Size.Y * 0.3,
			Rest = false,
		})
	end
end

local function moveRocks(storm: Storm, dt: number)
	for i = #storm.Rocks, 1, -1 do
		local rock = storm.Rocks[i]
		local age = storm.T - rock.Born
		if not rock.Rest then
			rock.Velocity -= Vector3.new(0, 90 * dt, 0)
			local cf = rock.Part.CFrame + rock.Velocity * dt
			if cf.Position.Y <= rock.Floor and rock.Velocity.Y < 0 then
				cf = cf + Vector3.new(0, rock.Floor - cf.Position.Y, 0)
				if rock.Velocity.Y < -22 then
					rock.Velocity *= Vector3.new(0.5, -0.3, 0.5) -- one bounce
				else
					rock.Rest = true
				end
			end
			rock.Part.CFrame = cf * CFrame.Angles(rock.Spin.X * dt, rock.Spin.Y * dt, rock.Spin.Z * dt)
		end
		rock.Part.Transparency = between(age, 1.6, 2.4)
		if age >= 2.4 then
			rock.Part:Destroy()
			table.remove(storm.Rocks, i)
		end
	end
end

-- The impact's particles: one part per storm, moved to each bolt and fired with :Emit (they stay in the world).
type ImpactKit = { Part: Part, Flash: ParticleEmitter, Halo: ParticleEmitter, Sparks: ParticleEmitter, Dust: ParticleEmitter, Smoke: ParticleEmitter }
local function impactKit(storm: Storm, scale: number): ImpactKit
	local p = fxPart("Impact", Vector3.new(3, 0.4, 3) * scale, storm.Folder)
	return {
		Part = p,
		Flash = emitter(p, {
			Texture = CONFIG.TEX.Star,
			Color = ColorSequence.new(CORE, GLOW),
			LightEmission = 1,
			Size = seq({ { 0, 6 * scale }, { 0.25, 9 * scale }, { 1, 2 * scale } }),
			Transparency = seq({ { 0, 0 }, { 0.5, 0.3 }, { 1, 1 } }),
			Lifetime = NumberRange.new(0.14, 0.2),
			Speed = NumberRange.new(0),
			Rotation = NumberRange.new(0, 360),
			ZOffset = 2,
		}),
		Halo = emitter(p, {
			Texture = CONFIG.TEX.Glow,
			Color = ColorSequence.new(MAIN),
			LightEmission = 0.6,
			Size = seq({ { 0, 9 * scale }, { 1, 15 * scale } }),
			Transparency = seq({ { 0, 0.35 }, { 1, 1 } }),
			Lifetime = NumberRange.new(0.3, 0.4),
			Speed = NumberRange.new(0),
			ZOffset = 1,
		}),
		Sparks = emitter(p, {
			Texture = CONFIG.TEX.Spark,
			Color = ColorSequence.new(CORE, MAIN),
			LightEmission = 0.9,
			Size = seq({ { 0, 0.55 * scale }, { 1, 0 } }),
			Lifetime = NumberRange.new(0.3, 0.75),
			Speed = NumberRange.new(24 * scale, 58 * scale),
			SpreadAngle = Vector2.new(75, 75),
			EmissionDirection = Enum.NormalId.Top,
			Acceleration = Vector3.new(0, -90, 0),
			Drag = 1.5,
		}),
		Dust = smoke(p, { -- low and outward
			Color = ColorSequence.new(DUST, CLOUD_LIT),
			Size = seq({ { 0, 1.5 * scale }, { 0.4, 4.5 * scale }, { 1, 6.5 * scale } }),
			Transparency = seq({ { 0, 0.4 }, { 0.4, 0.62 }, { 1, 1 } }),
			Lifetime = NumberRange.new(0.6, 1.1),
			Speed = NumberRange.new(14 * scale, 26 * scale),
			SpreadAngle = Vector2.new(88, 88),
			EmissionDirection = Enum.NormalId.Top,
			RotSpeed = NumberRange.new(-80, 80),
			Drag = 4,
		}),
		Smoke = smoke(p, { -- the column it leaves
			Color = ColorSequence.new(CLOUD_LIT, CLOUD),
			Size = seq({ { 0, 2 * scale }, { 1, 5.5 * scale } }),
			Transparency = seq({ { 0, 0.45 }, { 0.5, 0.65 }, { 1, 1 } }),
			Lifetime = NumberRange.new(1, 1.7),
			Speed = NumberRange.new(5, 12),
			SpreadAngle = Vector2.new(16, 16),
			EmissionDirection = Enum.NormalId.Top,
			RotSpeed = NumberRange.new(-50, 50),
			Drag = 1,
		}),
	}
end

local function fire(kit: ImpactKit, at: Vector3, k: number)
	kit.Part.CFrame = CFrame.new(at + Vector3.yAxis * 0.4)
	kit.Flash:Emit(2)
	kit.Halo:Emit(1)
	kit.Sparks:Emit(amount(20 * k))
	kit.Dust:Emit(amount(12 * k))
	kit.Smoke:Emit(amount(5 * k))
end

-- The crown: a jagged ring of lightning over the head with seven spikes, redrawn every few hundredths.
type Crown = { Part: Part, Links: { CrownLink }, NextAt: number, Light: PointLight, Halo: ParticleEmitter }
local CROWN_SIDES = 14
local CROWN_SPIKES = 7
local function buildCrown(storm: Storm): Crown
	local part = fxPart("Crown", Vector3.one * 0.2, storm.Folder)
	local links: { CrownLink } = {}
	local function link(spike: boolean, angle: number)
		local a0 = Instance.new("Attachment")
		a0.Parent = part
		local a1 = Instance.new("Attachment")
		a1.Parent = part
		local beams = {}
		for i, layer in { { 0.75, MAIN, 0.1, 1 }, { 0.22, CORE, 0, 1 } } do
			local beam = Instance.new("Beam")
			beam.Texture = CONFIG.TEX.Line
			beam.TextureMode = Enum.TextureMode.Stretch
			beam.FaceCamera = true
			beam.Segments = 1
			beam.LightInfluence = 0
			beam.LightEmission = layer[4] :: number
			beam.Color = ColorSequence.new(layer[2] :: Color3)
			beam.Transparency = NumberSequence.new(layer[3] :: number)
			beam:SetAttribute("Width", layer[1])
			beam.ZOffset = i * 0.1
			beam.Attachment0 = a0
			beam.Attachment1 = a1
			beam.Enabled = false
			beam.Parent = part
			table.insert(beams, beam)
		end
		table.insert(links, { A0 = a0, A1 = a1, Beams = beams, Spike = spike, Angle = angle })
	end
	for i = 1, CROWN_SIDES do
		link(false, (i - 1) / CROWN_SIDES * math.pi * 2)
	end
	for i = 1, CROWN_SPIKES do
		link(true, (i - 1) / CROWN_SPIKES * math.pi * 2)
	end
	local light = Instance.new("PointLight")
	light.Color = GLOW
	light.Range = 18
	light.Brightness = 0
	light.Parent = part
	local halo = emitter(part, {
		Texture = CONFIG.TEX.Glow,
		Color = ColorSequence.new(MAIN),
		LightEmission = 0.5,
		Size = seq({ { 0, 3.6 }, { 1, 4.6 } }),
		Transparency = seq({ { 0, 1 }, { 0.3, 0.72 }, { 1, 1 } }),
		Lifetime = NumberRange.new(0.3, 0.45),
		Speed = NumberRange.new(0),
		LockedToPart = true,
		ZOffset = -1,
	})
	return { Part = part, Links = links, NextAt = 0, Light = light, Halo = halo }
end

local function drawCrown(storm: Storm, crown: Crown, head: BasePart, size: number)
	-- tipped back a little, like a real crown, and turning slowly
	crown.Part.CFrame = CFrame.new(head.Position) * head.CFrame.Rotation * CFrame.new(0, CONFIG.CROWN_LIFT, 0.12) * CFrame.Angles(math.rad(10), storm.T * 0.8, 0)
	local on = size > 0.01
	crown.Light.Brightness = if on then 0.9 + 0.35 * math.noise(storm.T * 9, 4) else 0
	crown.Halo.Rate = if on then 9 else 0
	if storm.T < crown.NextAt and on then
		return
	end
	crown.NextAt = storm.T + 0.055
	local rng = storm.Rng
	local radius = CONFIG.CROWN_RADIUS * size
	local points = {}
	for i = 1, CROWN_SIDES do
		local a = (i - 1) / CROWN_SIDES * math.pi * 2
		local r = radius * rng:NextNumber(0.88, 1.1)
		points[i] = Vector3.new(math.cos(a) * r, rng:NextNumber(-0.12, 0.12) * size, math.sin(a) * r)
	end
	local side = 0
	for _, link in crown.Links do
		if link.Spike then
			local out = Vector3.new(math.cos(link.Angle), 0, math.sin(link.Angle))
			-- the front spike is the tallest
			local front = 0.5 - 0.5 * math.sin(link.Angle + storm.T * 0.8)
			link.A0.Position = out * radius
			link.A1.Position = out * radius * 1.22 + Vector3.new(rng:NextNumber(-0.1, 0.1), (0.75 + 0.55 * front) * size * rng:NextNumber(0.85, 1.2), rng:NextNumber(-0.1, 0.1))
		else
			side += 1
			link.A0.Position = points[side]
			link.A1.Position = points[side % CROWN_SIDES + 1]
		end
		for _, beam in link.Beams do
			local width = (beam:GetAttribute("Width") :: number) * (0.7 + 0.3 * size)
			beam.Enabled = on
			beam.Width0 = width * (if link.Spike then 1.3 else 1)
			beam.Width1 = if link.Spike then 0 else width
		end
	end
end

local function buildCloud(storm: Storm): (Part, { CloudPuff })
	local part = fxPart("StormRing", Vector3.one, storm.Folder)
	local puffs: { CloudPuff } = {}
	local function puff(angle: number, radius: number, height: number, size: number, color: Color3, rate: number, opacity: number)
		local a = Instance.new("Attachment")
		a.Parent = part
		local e = smoke(a, {
			Color = ColorSequence.new(color, CLOUD),
			LightEmission = if color == CLOUD_LIT then 0.25 else 0.08,
			Size = seq({ { 0, size * 0.7 }, { 0.5, size }, { 1, size * 1.2 } }),
			Transparency = seq({ { 0, 1 }, { 0.2, opacity }, { 0.75, opacity }, { 1, 1 } }),
			Lifetime = NumberRange.new(2, 3),
			Rate = rate,
			Speed = NumberRange.new(0.5, 2.5),
			SpreadAngle = Vector2.new(180, 180),
			RotSpeed = NumberRange.new(-22, 22),
			LockedToPart = true,
			Enabled = false,
		})
		table.insert(puffs, { Attachment = a, Emitter = e, Angle = angle, Radius = radius, Height = height })
	end
	local R = CONFIG.RING_RADIUS
	for i = 1, 16 do -- the body of the ring
		puff(i / 16 * math.pi * 2, R + (i % 2) * 5, (i % 3) * 1.5, 27, CLOUD_BODY, 7, 0)
	end
	for i = 1, 12 do -- the eyewall: lower, tighter, lit from inside
		puff((i + 0.5) / 12 * math.pi * 2, R * 0.7, -4.5, 15, CLOUD_LIT, 6, 0.1)
	end
	for arm = 0, 2 do -- three arms trailing out behind the turn
		for i = 1, 4 do
			puff(arm / 3 * math.pi * 2 - i * 0.24, R + 8 + i * 7, 3 + i, 25 - i * 2, CLOUD_BODY, 4, 0.05 + i * 0.09)
		end
	end
	return part, puffs
end

-- ===== One storm =====

local function run(storm: Storm)
	local center = storm.Center
	local ground = center.Position
	local radius = storm.Radius
	local rng = storm.Rng
	local lift = Vector3.yAxis * CONFIG.CLOUD_HEIGHT
	LightningBolt.Prewarm(if Quality.Low then 120 else 300)

	local cloud, puffs = buildCloud(storm)
	local crown = buildCrown(storm)
	local kit = impactKit(storm, 1)
	local bigKit = impactKit(storm, 3)

	-- the eye: a bright turning rim under the clouds
	local eye = fxPart("Eye", Vector3.new(1, 0.05, 1), storm.Folder)
	local eyeGui = Instance.new("SurfaceGui")
	eyeGui.Face = Enum.NormalId.Bottom
	eyeGui.LightInfluence = 0
	eyeGui.Brightness = 1.6
	eyeGui.CanvasSize = Vector2.new(1024, 1024)
	eyeGui.MaxDistance = 1000
	eyeGui.Parent = eye
	local eyeRim = Instance.new("ImageLabel")
	eyeRim.BackgroundTransparency = 1
	eyeRim.Size = UDim2.fromScale(1, 1)
	eyeRim.Image = CONFIG.TEX.Ring
	eyeRim.ImageColor3 = GLOW
	eyeRim.ImageTransparency = 1
	eyeRim.Parent = eyeGui
	local eyeGlow = eyeRim:Clone()
	eyeGlow.Image = CONFIG.TEX.Glow
	eyeGlow.ImageColor3 = MAIN
	eyeGlow.Parent = eyeGui

	local stormLight = Instance.new("PointLight")
	stormLight.Color = GLOW
	stormLight.Range = 60
	stormLight.Brightness = 0
	local lightPart = fxPart("StormLight", Vector3.one * 0.2, storm.Folder)
	lightPart.CFrame = CFrame.new(ground + Vector3.yAxis * 26)
	stormLight.Parent = lightPart
	local boltLight = Instance.new("PointLight")
	boltLight.Color = GLOW
	boltLight.Range = 34
	boltLight.Brightness = 0
	local boltLightPart = fxPart("BoltLight", Vector3.one * 0.2, storm.Folder)
	boltLight.Parent = boltLightPart

	-- rain under the ring, and grit pulled up off the ground
	local rainPart = fxPart("Rain", Vector3.new(radius * 1.8, 1, radius * 1.8), storm.Folder)
	rainPart.CFrame = CFrame.new(ground + Vector3.yAxis * 36)
	local rain = emitter(rainPart, {
		Texture = CONFIG.TEX.Streak,
		Color = ColorSequence.new(Color3.fromRGB(150, 185, 235)),
		LightEmission = 0.2,
		Size = NumberSequence.new(1.6),
		Squash = NumberSequence.new(2.2),
		Transparency = seq({ { 0, 1 }, { 0.1, 0.72 }, { 1, 0.78 } }),
		Lifetime = NumberRange.new(0.42),
		Speed = NumberRange.new(80, 90),
		EmissionDirection = Enum.NormalId.Bottom,
		SpreadAngle = Vector2.new(3, 3),
		Orientation = Enum.ParticleOrientation.VelocityParallel,
	})
	local gritPart = fxPart("Grit", Vector3.new(16, 0.5, 16), storm.Folder)
	gritPart.CFrame = CFrame.new(ground + Vector3.yAxis * 0.4)
	local grit = emitter(gritPart, {
		Texture = CONFIG.TEX.Glow,
		Color = ColorSequence.new(Color3.fromRGB(60, 66, 82)),
		Size = seq({ { 0, 0.35 }, { 0.8, 0.28 }, { 1, 0 } }),
		Lifetime = NumberRange.new(0.8, 1.5),
		Speed = NumberRange.new(2, 7),
		EmissionDirection = Enum.NormalId.Top,
		SpreadAngle = Vector2.new(12, 12),
		Acceleration = Vector3.new(0, 9, 0),
	})
	local swirl = smoke(gritPart, {
		Color = ColorSequence.new(DUST, CLOUD_LIT),
		Size = seq({ { 0, 2 }, { 1, 6 } }),
		Transparency = seq({ { 0, 1 }, { 0.25, 0.6 }, { 1, 1 } }),
		Lifetime = NumberRange.new(0.7, 1.2),
		Speed = NumberRange.new(3, 9),
		EmissionDirection = Enum.NormalId.Top,
		SpreadAngle = Vector2.new(70, 70),
		RotSpeed = NumberRange.new(60, 160),
	})

	-- the wind that carries the caster up: Gale Step's spiral, three of them climbing one after another
	local spirals: { MeshPart } = {}
	local gale = (ReplicatedStorage:FindFirstChild("VFX") :: Instance):FindFirstChild("GaleStep")
	local spiralSource = gale and gale:FindFirstChild("Spiral")
	if spiralSource and spiralSource:IsA("MeshPart") then
		for _ = 1, 3 do
			local s = spiralSource:Clone()
			s:ClearAllChildren()
			s.Anchored = true
			s.CanCollide = false
			s.CanQuery = false
			s.CanTouch = false
			s.CastShadow = false
			s.Material = Enum.Material.Neon
			s.Color = Color3.fromRGB(110, 165, 255)
			s.Transparency = 1
			s.Parent = storm.Folder
			table.insert(spirals, s)
		end
	end

	-- the zone's edge
	local edge, edgeImage = groundImage("ZoneEdge", center + Vector3.yAxis * 0.12, radius * 2, CONFIG.TEX.Ring, MAIN, storm.Folder, 2)
	edgeImage.ImageTransparency = 1
	local floor, floorImage = groundImage("ZoneFloor", center + Vector3.yAxis * 0.1, radius * 2, CONFIG.TEX.Glow, MAIN, storm.Folder, 1)
	floorImage.ImageTransparency = 1

	-- sparks on the caster's body and light in their eyes
	local bodySparks: ParticleEmitter? = nil
	local eyes: { ParticleEmitter } = {}
	local torso = storm.Character:FindFirstChild("UpperTorso")
	local headPart = storm.Character:FindFirstChild("Head") :: BasePart?
	local bodyFx: { Instance } = {}
	if torso and torso:IsA("BasePart") then
		bodySparks = emitter(torso, {
			Name = "StormSparks",
			Texture = CONFIG.TEX.Spark,
			Color = ColorSequence.new(CORE, MAIN),
			LightEmission = 0.8,
			Size = seq({ { 0, 0.4 }, { 1, 0 } }),
			Lifetime = NumberRange.new(0.2, 0.45),
			Speed = NumberRange.new(3, 9),
			SpreadAngle = Vector2.new(180, 180),
		})
		table.insert(bodyFx, bodySparks :: Instance)
	end
	if headPart then
		for _, x in { -0.2, 0.2 } do
			local a = Instance.new("Attachment")
			a.Name = "StormEye"
			a.Position = Vector3.new(x * headPart.Size.X / 1.2, headPart.Size.Y * 0.08, -headPart.Size.Z * 0.5)
			a.Parent = headPart
			table.insert(bodyFx, a)
			table.insert(eyes, emitter(a, {
				Texture = CONFIG.TEX.Glow,
				Color = ColorSequence.new(CORE, GLOW),
				LightEmission = 1,
				Size = NumberSequence.new(0.3),
				Transparency = seq({ { 0, 0.4 }, { 0.5, 0 }, { 1, 1 } }),
				Lifetime = NumberRange.new(0.12, 0.2),
				Speed = NumberRange.new(0),
				LockedToPart = true,
				ZOffset = 0.3,
			}))
		end
	end

	-- Judgment's column of light, wave, cracks and dust wall
	local column = fxPart("JudgmentColumn", Vector3.one * 0.2, storm.Folder)
	column.CFrame = CFrame.new(ground)
	local low = Instance.new("Attachment")
	low.Position = Vector3.new(0, -14, 0) -- the texture fades toward its ends: start and stop out of sight
	low.Parent = column
	local high = Instance.new("Attachment")
	high.Position = lift + Vector3.yAxis * 24
	high.Parent = column
	local columnBeams: { { Beam: Beam, Width: number, Alpha: number } } = {}
	for i, layer in { { 24, MAIN, 0.35, 1 }, { 8, MAIN, 0.1, 1 }, { 2.6, CORE, 0, 1 } } do
		local beam = Instance.new("Beam")
		beam.Texture = CONFIG.TEX.Line
		beam.TextureMode = Enum.TextureMode.Stretch
		beam.FaceCamera = true
		beam.Segments = 1
		beam.LightInfluence = 0
		beam.LightEmission = layer[4] :: number
		beam.Color = ColorSequence.new(layer[2] :: Color3)
		beam.ZOffset = i * 0.4
		beam.Attachment0 = high
		beam.Attachment1 = low
		beam.Enabled = false
		beam.Parent = column
		table.insert(columnBeams, { Beam = beam, Width = layer[1] :: number, Alpha = layer[3] :: number })
	end
	local wallPuffs: { Attachment } = {}
	local wall: { ParticleEmitter } = {}
	local wallPart = fxPart("DustWall", Vector3.one, storm.Folder)
	wallPart.CFrame = CFrame.new(ground)
	for _ = 1, 24 do
		local a = Instance.new("Attachment")
		a.Parent = wallPart
		table.insert(wallPuffs, a)
		table.insert(wall, smoke(a, {
			Color = ColorSequence.new(DUST, CLOUD_LIT),
			Size = seq({ { 0, 3 }, { 0.4, 9 }, { 1, 13 } }),
			Transparency = seq({ { 0, 0.35 }, { 0.4, 0.58 }, { 1, 1 } }),
			Lifetime = NumberRange.new(0.8, 1.5),
			Speed = NumberRange.new(4, 13),
			EmissionDirection = Enum.NormalId.Top,
			SpreadAngle = Vector2.new(35, 35),
			RotSpeed = NumberRange.new(-60, 60),
			Drag = 2,
		}))
	end

	local wave: Part? = nil
	local waveImage: ImageLabel? = nil
	local crater: Decal? = nil
	local craterGlow: ImageLabel? = nil
	local fuse: Part? = nil
	local fuseImage: ImageLabel? = nil

	playSound("Rumble", ground)
	local ambience = playSound("Storm", ground + Vector3.yAxis * 20)
	local ambienceVolume = ambience.Volume
	ambience.Volume = 0

	local crowned, lifting, judged, second, waveSwung = false, false, false, false, false
	local nextArc, nextEdge, nextBody = 0.7, CUTSCENE, 0.3
	local boltGlow = 0
	local lastZap, lastThunder = -1, -1

	local function ringPoint(angle: number, r: number, drop: number): Vector3
		return ground + lift + Vector3.new(math.cos(angle) * r, -drop, math.sin(angle) * r)
	end

	local function landStrike(strike: Strike)
		strike.Landed = true
		if strike.Circle then
			strike.Circle:Destroy()
			strike.Circle = nil
		end
		local at = strike.Position
		local srng = Random.new(strike.Seed) -- the same bolt on every client
		local offset = at - ground
		local angle = math.atan2(offset.Z, offset.X) + srng:NextNumber(-0.5, 0.5)
		local from = ringPoint(angle, CONFIG.RING_RADIUS * 0.75, 5)
		strike.Bolt = bolt({
			From = from,
			To = at,
			Segments = 15,
			MaxOffset = 2.6,
			Thickness = 1,
			Color = GLOW,
			Lifetime = 0.24,
			Hold = 0.12,
			Rng = srng,
			TimeScale = math.max(StormSovereignVFX.TimeScale, 0.02),
			Layers = BOLT_LAYERS,
			Branches = if Quality.Low then nil else {
				Count = 3, LengthMin = 7, LengthMax = 15, AngleMin = 25, AngleMax = 55, Segments = 4, MaxOffset = 1.3, Layers = { 1, 2 }, Width = 0.55,
			},
		})
		bolt({
			From = from, To = at, Segments = 1, Thickness = 1, Color = MAIN, Lifetime = 0.3, Hold = 0.08, Rng = srng,
			TimeScale = math.max(StormSovereignVFX.TimeScale, 0.02), Layers = HALO_LAYERS,
		})
		fire(kit, at, 1)
		boltLightPart.CFrame = CFrame.new(at + Vector3.yAxis * 4)
		boltGlow = 1
		skyPulse = math.max(skyPulse, 0.7)
		debris(storm, at, 6, 20, 0.6)
		local flat = CFrame.new(at + Vector3.yAxis * (0.13 + srng:NextNumber() * 0.05)) * CFrame.Angles(0, srng:NextNumber(0, 6), 0)
		strike.Scorch = groundDecal("Scorch", flat, 10, CONFIG.TEX.Scorch, storm.Folder)
		local w, image = groundImage("BoltWave", flat + Vector3.yAxis * 0.08, 2, CONFIG.TEX.Ring, CORE, storm.Folder, 2)
		strike.Wave, strike.WaveImage = w, image
		local zap = ({ "ZapA", "ZapB", "ZapC" })[srng:NextInteger(1, 3)]
		-- a volley lands within half a second: a few cracks and one thunder, not ten of each on top of each other
		local pitch, deep = srng:NextNumber(0.85, 1.1), srng:NextNumber(0.9, 1.15)
		if storm.T - lastZap >= 0.09 then
			lastZap = storm.T
			playSound(zap, at, pitch)
		end
		if storm.T - lastThunder >= 0.4 then
			lastThunder = storm.T
			playSound("Thunder", at, deep)
		end
		addShake(at, 1.3)
	end

	local function stepStrikes()
		for i = #storm.Strikes, 1, -1 do
			local s = storm.Strikes[i]
			local since = storm.T - s.At
			if not s.Landed then
				local k = math.clamp(1 + since / WARN, 0, 1)
				if not s.Circle and not storm.Ended then
					local size = (DEF.StormBoltRadius or 7) * 2
					local p, rim = groundImage("Warning", CFrame.new(s.Position + Vector3.yAxis * 0.2), size, CONFIG.TEX.Ring, GLOW, storm.Folder, 2)
					s.Circle, s.Rim = p, rim
					local fill = rim:Clone()
					fill.Image = CONFIG.TEX.Glow
					fill.ImageColor3 = MAIN
					fill.Parent = rim.Parent
					s.Fill = fill
					local closing = rim:Clone()
					closing.ImageColor3 = CORE
					closing.Parent = rim.Parent
					s.Closing = closing
				end
				if s.Rim and s.Fill and s.Closing then
					s.Rim.ImageTransparency = 0.5 - 0.5 * quadOut(k * 3)
					s.Fill.ImageTransparency = 0.75 - 0.55 * k
					s.Fill.Size = UDim2.fromScale(1.1, 1.1)
					local closing = 1 - 0.88 * k * k
					s.Closing.Size = UDim2.fromScale(closing, closing)
					s.Closing.ImageTransparency = 0.1
				end
				if storm.Ended then
					if s.Circle then
						s.Circle:Destroy()
					end
					table.remove(storm.Strikes, i)
				elseif since >= 0 then
					landStrike(s)
				end
			else
				-- a flicker: the stroke dips, then strikes again
				LightningBolt.Dim(if since < 0.1 then s.Bolt else nil, if since > 0.045 and since < 0.075 then 0.35 else 1)
				if s.Wave and s.WaveImage then
					local k = between(since, 0, 0.35)
					local size = 2 + 17 * quadOut(k)
					s.Wave.Size = Vector3.new(size, 0.05, size)
					s.WaveImage.ImageTransparency = k
					s.WaveImage.ImageColor3 = CORE:Lerp(MAIN, k)
					if k >= 1 then
						s.Wave:Destroy()
						s.Wave, s.WaveImage = nil, nil
					end
				end
				if s.Scorch then
					s.Scorch.Transparency = 0.1 + 0.9 * between(since, 1.2, 3)
				end
				if since >= 3 then
					if s.Scorch and s.Scorch.Parent then
						s.Scorch.Parent:Destroy()
					end
					table.remove(storm.Strikes, i)
				end
			end
		end
	end

	local function judgment()
		judged = true
		local srng = Random.new(math.floor(storm.StartedAt * 1000) % 2 ^ 30)
		local scale = math.max(StormSovereignVFX.TimeScale, 0.02)
		local function giant()
			bolt({
				From = ground + lift + Vector3.yAxis * 4,
				To = ground,
				Segments = 16,
				MaxOffset = 4,
				Thickness = 1,
				Color = GLOW,
				Lifetime = 0.4,
				Hold = 0.16,
				Rng = srng,
				TimeScale = scale,
				Layers = JUDGE_LAYERS,
				Branches = { Count = if Quality.Low then 2 else 6, LengthMin = 14, LengthMax = 26, AngleMin = 28, AngleMax = 62, Segments = 5, MaxOffset = 2.4, Layers = { 1, 2 }, Width = 0.4 },
			})
		end
		giant()
		for _, layer in columnBeams do
			layer.Beam.Enabled = true
		end
		fire(bigKit, ground, 2)
		debris(storm, ground, 20, 38, 1.5)
		local base = CFrame.new(ground) * CFrame.Angles(0, srng:NextNumber(0, 6), 0)
		crater = groundDecal("Crater", base + Vector3.yAxis * 0.14, 44, CONFIG.TEX.Crater, storm.Folder)
		local _, glow = groundImage("CraterGlow", base + Vector3.yAxis * 0.17, 44, CONFIG.TEX.CraterGlow, GLOW, storm.Folder, 2)
		craterGlow = glow
		wave, waveImage = groundImage("Shockwave", CFrame.new(ground + Vector3.yAxis * 0.6), 4, CONFIG.TEX.Ring, CORE, storm.Folder, 3)
		boltLightPart.CFrame = CFrame.new(ground + Vector3.yAxis * 8)
		boltLight.Range = 60
		boltGlow = 1.4
		skyPulse = 1
		screenFlash(1)
		addShake(ground, 5)
		playSound("Judgment", ground)
		playSound("ZapA", ground, 0.6)
		playSound("Rumble", ground, 1.15)
	end

	-- Keep the storm on the ground under the caster; the height eases, so a step doesn't jolt the sky.
	local world = Projectile.Filters(storm.Character).World
	local turn = center.Rotation
	local function follow(dt: number)
		local root = storm.Character:FindFirstChild("HumanoidRootPart") :: BasePart?
		if not root then
			return
		end
		local below = workspace:Raycast(root.Position, Vector3.new(0, -60, 0), world)
		local y = if below then below.Position.Y else ground.Y
		ground = Vector3.new(root.Position.X, ground.Y + (y - ground.Y) * (1 - math.exp(-dt * 10)), root.Position.Z)
		center = turn + ground
		storm.Center = center
		local here = CFrame.new(ground)
		lightPart.CFrame = here + Vector3.yAxis * 26
		rainPart.CFrame = here + Vector3.yAxis * 36
		gritPart.CFrame = here + Vector3.yAxis * 0.4
		floor.CFrame = center + Vector3.yAxis * 0.1
		column.CFrame = here
		wallPart.CFrame = here
		if fuse then
			fuse.CFrame = here + Vector3.yAxis * 0.24
		end
		local speaker = ambience.Parent
		if speaker and speaker:IsA("BasePart") then
			speaker.CFrame = here + Vector3.yAxis * 20
		end
	end

	local last = os.clock()
	local frozen = false
	local connection: RBXScriptConnection
	connection = RunService.RenderStepped:Connect(function()
		local clock = os.clock()
		if STUDIO then
			local freezeAt = workspace:GetAttribute("StormFreezeAt")
			local wanted = if type(freezeAt) == "number" and storm.T >= freezeAt then 0 else 1
			if frozen ~= (wanted == 0) then
				frozen = wanted == 0
				StormSovereignVFX.TimeScale = wanted
				for _, item in storm.Folder:GetDescendants() do
					if item:IsA("ParticleEmitter") then
						item.TimeScale = wanted
					end
				end
				if castTrack then
					castTrack:AdjustSpeed(wanted)
				end
			end
		end
		local speed = StormSovereignVFX.TimeScale
		local dt = math.min(clock - last, 0.1) * speed
		last = clock
		if speed ~= 1 then
			storm.Slowed = true
		end
		storm.T = if storm.Slowed then storm.T + dt else math.max(storm.T, workspace:GetServerTimeNow() - storm.StartedAt)
		local t = storm.T
		local out = if storm.Ended then between(t, storm.CloseAt - 1, storm.CloseAt - 0.2) else 0
		local alive = not storm.Ended
		if alive and not judged then
			follow(dt)
		end

		-- ===== the ring of cloud: rushes in, turns, shuts for Judgment, is torn apart by it
		local gather = quadOut(between(t, 0.5, 1.45))
		local shut = smooth(between(t, JUDGE_AT, JUDGE_HIT - 0.05))
		local burst = quadOut(between(t, JUDGE_HIT, JUDGE_HIT + 1.2))
		storm.RingScale = (1.9 - 0.9 * gather) * (1 - (1 - CONFIG.CLOSED) * shut) + 1.1 * burst
		storm.RingAngle += dt * (0.45 + 1.6 * (1 - gather) + 2.6 * shut * (1 - burst))
		local breathe = 1 + 0.02 * math.sin(t * 1.7)
		for i, p in puffs do
			local r = p.Radius * storm.RingScale * breathe
			local a = p.Angle
			p.Attachment.Position = Vector3.new(math.cos(a) * r, p.Height + math.sin(t * 0.9 + i) * 0.8, math.sin(a) * r)
			p.Emitter.Enabled = alive and t > 0.5 and t < JUDGE_HIT
			p.Emitter.TimeScale = math.clamp(speed, 0, 1)
		end
		cloud.CFrame = CFrame.new(ground + lift) * CFrame.Angles(0, -storm.RingAngle, 0)

		local eyeOpen = between(t, 1.0, 1.6) * (1 - burst) * (1 - out)
		local eyeSize = CONFIG.RING_RADIUS * 1.35 * storm.RingScale
		eye.Size = Vector3.new(eyeSize, 0.05, eyeSize)
		eye.CFrame = CFrame.new(ground + lift - Vector3.yAxis * 7) * CFrame.Angles(0, -storm.RingAngle * 1.6, 0)
		eyeRim.ImageTransparency = 1 - eyeOpen * (0.16 + 0.4 * shut + 0.15 * math.noise(t * 6, 2))
		eyeGlow.ImageTransparency = 1 - eyeOpen * (0.3 + 0.6 * shut)

		-- arcs inside the cloud
		if alive and t >= nextArc and t < JUDGE_HIT then
			nextArc = t + rng:NextNumber(0.06, 0.2) * (1 - 0.6 * shut)
			local a = rng:NextNumber(0, math.pi * 2)
			local r = CONFIG.RING_RADIUS * storm.RingScale * rng:NextNumber(0.7, 0.95)
			bolt({
				From = ringPoint(a, r, rng:NextNumber(5, 10)),
				To = ringPoint(a + rng:NextNumber(0.4, 0.9), r, rng:NextNumber(5, 10)),
				Segments = 6, MaxOffset = 2.4, Thickness = 1, Color = GLOW, Lifetime = 0.2, Rng = rng,
				TimeScale = math.max(speed, 0.02),
				Layers = { { Width = 1.8, Color = MAIN, Transparency = 0.3, LightEmission = 1 }, { Width = 0.45, Color = CORE, ZOffset = 0.2 } },
			})
			skyPulse = math.max(skyPulse, 0.25)
		end
		stormLight.Brightness = (gather * (0.6 + 0.4 * math.noise(t * 7, 9)) + 0.6 * shut) * (1 - burst) * (1 - out)

		-- ===== the caster
		local root = storm.Character:FindFirstChild("HumanoidRootPart") :: BasePart?
		local head = storm.Character:FindFirstChild("Head") :: BasePart?
		local casting = alive and t < TOTAL
		grit.Rate = if casting and t < JUDGE_HIT then amount(if t < CUTSCENE then 60 else 18) else 0
		swirl.Rate = if casting and t > 0.45 and t < 1.7 then amount(34) else 0
		rain.Rate = if casting and t > 1 and t < JUDGE_HIT then amount(200) else 0
		if bodySparks then
			bodySparks.Rate = if casting and t > 0.2 and t < TOTAL - 0.4 then 14 else 0
		end
		for _, e in eyes do
			e.Rate = if casting and t > 0.25 then 26 else 0
		end
		if root and casting then
			if t >= 0.55 and not lifting then
				lifting = true
				playSound("Whoosh", root.Position)
			end
			for i, s in spirals do
				local k = between(t, 0.45 + i * 0.16, 1.25 + i * 0.16)
				local size = (7 + i * 1.6) * (0.7 + 0.6 * k)
				s.Size = Vector3.new(size, 5 + 3 * k, size)
				s.CFrame = CFrame.new(ground + Vector3.yAxis * (1 + (root.Position.Y - ground.Y + 1.5) * k)) * CFrame.Angles(0, -t * 13 - i * 2, 0)
				s.Transparency = 1 - 0.28 * math.sin(k * math.pi)
			end
			if t >= CONFIG.CROWN_AT and not crowned then -- the bolt that crowns them
				crowned = true
				if head and t < CONFIG.CROWN_AT + 0.4 then
					local top = head.Position + Vector3.yAxis * CONFIG.CROWN_LIFT
					bolt({
						From = ground + lift, To = top, Segments = 14, MaxOffset = 2.6, Thickness = 1, Color = GLOW, Lifetime = 0.25, Hold = 0.1,
						Rng = rng, TimeScale = math.max(speed, 0.02), Layers = BOLT_LAYERS,
						Branches = { Count = 3, LengthMin = 5, LengthMax = 10, AngleMin = 25, AngleMax = 60, Segments = 4, MaxOffset = 1, Layers = { 1, 2 }, Width = 0.5 },
					})
					kit.Part.CFrame = CFrame.new(top)
					kit.Halo:Emit(1)
					kit.Sparks:Emit(amount(24))
					boltLightPart.CFrame = CFrame.new(top)
					boltGlow = 1
					skyPulse = 1
					screenFlash(0.6)
					addShake(ground, 2.2)
					playSound("ZapA", top, 0.9)
					playSound("Thunder", top, 0.9)
				end
			end
			-- small arcs crawling off the body
			if t >= nextBody and t < TOTAL - 0.4 then
				nextBody = t + rng:NextNumber(0.1, 0.22)
				local from = root.Position + rng:NextUnitVector() * 1.2
				bolt({
					From = from, To = from + rng:NextUnitVector() * rng:NextNumber(2, 3.6), Segments = 4, MaxOffset = 0.5, Thickness = 1,
					Color = GLOW, Lifetime = 0.14, Rng = rng, TimeScale = math.max(speed, 0.02),
					Layers = { { Width = 0.45, Color = MAIN, Transparency = 0.2, LightEmission = 1 }, { Width = 0.13, Color = CORE } },
				})
			end
		end
		if head then
			local pop = between(t, CONFIG.CROWN_AT, CONFIG.CROWN_AT + 0.22)
			local size = if pop <= 0 or not casting then 0 else 1 + 0.9 * math.sin(pop * math.pi) * (1 - pop) + 0.75 * shut * (1 - between(t, JUDGE_HIT, JUDGE_HIT + 0.3))
			drawCrown(storm, crown, head, size * (1 - between(t, TOTAL - 0.35, TOTAL)))
		else
			crown.Part.CFrame = CFrame.new(0, -1e4, 0)
		end

		-- ===== the zone
		local shown = quadOut(between(t, CUTSCENE - 0.3, CUTSCENE + 0.15)) * (1 - between(t, JUDGE_HIT + 0.3, JUDGE_HIT + 0.7)) * (1 - out)
		local grown = radius * 2 * (0.3 + 0.7 * shown)
		edge.Size = Vector3.new(grown, 0.05, grown)
		edge.CFrame = center * CFrame.Angles(0, t * 0.2, 0) + Vector3.yAxis * 0.12
		edgeImage.ImageTransparency = 1 - shown * (0.85 + 0.15 * math.noise(t * 8, 5))
		floor.Size = edge.Size
		floorImage.ImageTransparency = 1 - shown * (0.12 + 0.4 * shut * (1 - burst))
		if alive and t >= nextEdge and shown > 0.5 then -- crackling along the edge
			nextEdge = t + 0.07
			for _ = 1, if Quality.Low then 1 else 2 do
				local a = rng:NextNumber(0, math.pi * 2)
				local b = a + rng:NextNumber(0.12, 0.24)
				local function on(angle: number): Vector3
					return ground + Vector3.new(math.cos(angle) * radius, rng:NextNumber(0.3, 3.5), math.sin(angle) * radius)
				end
				bolt({
					From = on(a), To = on(b), Segments = 5, MaxOffset = 1.2, Thickness = 1, Color = GLOW, Lifetime = 0.2, Rng = rng,
					TimeScale = math.max(speed, 0.02), Layers = ARC_LAYERS,
				})
			end
		end

		stepStrikes()

		-- ===== Judgment
		if alive and t >= JUDGE_AT and not judged then
			if not fuse then -- a ring closing over the whole zone: how long is left
				fuse, fuseImage = groundImage("Fuse", CFrame.new(ground + Vector3.yAxis * 0.24), radius * 2, CONFIG.TEX.Ring, CORE, storm.Folder, 2.5)
				playSound("Rumble", ground, 0.8)
			end
			local size = radius * 2 * (1 - 0.94 * shut)
			if fuse and fuseImage then
				fuse.Size = Vector3.new(size, 0.05, size)
				fuseImage.ImageTransparency = 0.5 - 0.45 * shut
			end
			if t >= JUDGE_HIT - 0.12 and not waveSwung then
				waveSwung = true
				playSound("Whoosh", ground + Vector3.yAxis * 12, 0.9)
			end
			if t >= JUDGE_HIT then
				if fuse then
					fuse:Destroy()
				end
				judgment()
			end
		end
		if judged then
			local since = t - JUDGE_HIT
			if since >= 0.13 and not second then -- the return stroke
				second = true
				skyPulse = 1
				screenFlash(0.5)
				bolt({
					From = ground + lift, To = ground, Segments = 16, MaxOffset = 7, Thickness = 1, Color = GLOW, Lifetime = 0.35, Hold = 0.08,
					Rng = rng, TimeScale = math.max(speed, 0.02), Layers = JUDGE_LAYERS, Intensity = 0.75,
				})
			end
			local fade = between(since, 0.2, 0.55)
			for _, layer in columnBeams do
				layer.Beam.Enabled = fade < 1
				local width = layer.Width * (0.35 + 0.65 * quadOut(since / 0.06)) * (1 - 0.6 * fade)
				layer.Beam.Width0 = width
				layer.Beam.Width1 = width * 1.15
				layer.Beam.Transparency = NumberSequence.new(1 - (1 - layer.Alpha) * (1 - fade))
			end
			if wave and waveImage then
				local k = between(since, 0.02, 0.5)
				local size = 4 + radius * 2.15 * quadOut(k)
				wave.Size = Vector3.new(size, 0.05, size)
				waveImage.ImageTransparency = k ^ 3
				waveImage.ImageColor3 = CORE:Lerp(GLOW, k)
				if k < 0.95 then
					for i, a in wallPuffs do
						local angle = i / #wallPuffs * math.pi * 2 + since
						a.Position = Vector3.new(math.cos(angle) * size * 0.46, 1, math.sin(angle) * size * 0.46)
						if rng:NextNumber() < dt * (if Quality.Low then 10 else 22) then
							wall[i]:Emit(1)
						end
					end
				end
				if k >= 1 then
					wave:Destroy()
					wave, waveImage = nil, nil
				end
			end
			if crater and craterGlow then
				crater.Transparency = 0.05 + 0.95 * between(since, 2.4, 4.2)
				craterGlow.ImageTransparency = math.clamp(0.05 + 0.95 * between(since, 0.8, 3.4) + 0.12 * math.noise(t * 5, 1), 0, 1)
			end
		end

		boltGlow = math.max(0, boltGlow - dt * 5)
		boltLight.Brightness = boltGlow * 1.6
		moveRocks(storm, dt)
		ambience.Volume = ambienceVolume * gather * (1 - burst * 0.6) * (1 - out)

		if t >= storm.CloseAt then
			connection:Disconnect()
			for _, item in bodyFx do
				item:Destroy()
			end
			if ambience.Parent then
				ambience.Parent:Destroy()
			end
			storm.Folder:Destroy()
			if storms[storm.Character] == storm then
				storms[storm.Character] = nil
			end
		end
	end)
end

-- The sky follows the nearest storm (darkest wins), wherever the camera is.
RunService.RenderStepped:Connect(function(dt)
	local level = 0
	local camera = workspace.CurrentCamera
	if camera then
		for _, storm in storms do
			local offset = camera.CFrame.Position - storm.Center.Position
			local near = 1 - math.clamp((Vector3.new(offset.X, 0, offset.Z).Magnitude - storm.Radius - 30) / CONFIG.SKY_REACH, 0, 1)
			local t = storm.T
			local mine = smooth(between(t, 0.35, 1.3)) + 0.5 * smooth(between(t, JUDGE_AT, JUDGE_HIT - 0.2))
			if storm.Ended or t > JUDGE_HIT then
				mine = if storm.Ended then 0 else 1 - smooth(between(t, JUDGE_HIT + 0.6, TOTAL + 0.8))
			end
			level = math.max(level, mine * near)
		end
	end
	if level > 0 or skyBase then
		setSky(level, dt * StormSovereignVFX.TimeScale)
	end
end)

-- ===== The ability's events =====

function StormSovereignVFX.Play(character: Model, _aim: Vector3, isLocal: boolean, options: { PlayAnimation: boolean? }?)
	local root = character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not root then
		return
	end
	if isLocal or (options and options.PlayAnimation) then
		local track = Pose.Track(character, "StormSovereign", Keyframes, DEF.AnimationId)
		if track then
			track:Play(0.1, 1, StormSovereignVFX.TimeScale)
			castTrack = track
		end
	end
	if isLocal then
		startCutscene(character, root)
	end
end

-- The server refused the cast: give the camera and HUD back at once.
function StormSovereignVFX.Cancel(character: Model)
	if cutscene and cutscene.Character == character then
		cutscene.Cancelled = true
	end
end

-- AbilityZone: "Start" right after the key press (activeAt = the cutscene's end, endsAt = landed) and "End".
function StormSovereignVFX.Zone(character: Model, phase: string, center: CFrame?, radius: number?, activeAt: number?, endsAt: number?)
	if phase == "Start" and center and radius and activeAt and endsAt then
		local old = storms[character]
		if old then
			old.Ended = true
			old.CloseAt = math.min(old.CloseAt, old.T + 1)
		end
		local f = Instance.new("Folder")
		f.Name = "StormSovereign"
		f.Parent = folder()
		local startedAt = activeAt - CUTSCENE
		local storm: Storm = {
			Character = character,
			Center = center,
			Radius = radius,
			T = math.max(0, workspace:GetServerTimeNow() - startedAt),
			StartedAt = startedAt,
			Slowed = false,
			Folder = f,
			Strikes = {},
			Rocks = {},
			Ended = false,
			CloseAt = CONFIG.GONE_AT,
			RingScale = 1,
			RingAngle = 0,
			Rng = Random.new(),
		}
		storms[character] = storm
		if cutscene and cutscene.Character == character then
			cutscene.Confirmed = true
		end
		run(storm)
	elseif phase == "End" then
		local storm = storms[character]
		-- on time: nothing to do. Early = the caster died or left: the storm falls apart now
		if storm and workspace:GetServerTimeNow() - storm.StartedAt < TOTAL - 0.4 then
			storm.Ended = true
			storm.CloseAt = storm.T + 1.4
			if cutscene and cutscene.Character == character then
				cutscene.Cancelled = true
			end
		end
	end
end

-- AbilityStrike: one bolt was called; it lands at serverTime.
function StormSovereignVFX.Strike(character: Model, _target: Model?, groundPos: Vector3, serverTime: number, seed: number)
	local storm = storms[character]
	if storm and not storm.Ended then
		table.insert(storm.Strikes, { At = serverTime - storm.StartedAt, Position = groundPos, Seed = seed, Landed = false })
	end
end

return StormSovereignVFX
