--!strict
-- Storm Sovereign (9.5 s). Pose format: client/Abilities/Pose. Seconds from the key press:
--   0-0.6 one arm to the sky | 0.6-1.8 lifted, arms opening | 1.8 crowned | 2.2-7 hovering, conducting one
--   volley per arm swing (raise on the warning, throw down as the bolts land) | 7.0-7.8 both arms haul the
--   sky up | 7.8-8.2 slams down with it, landing on one knee as Judgment strikes | 9.1-9.5 stands.

local Pose = require(script.Parent.Pose)

type P = { [string]: Pose.JointPose }

local function rot(x: number, y: number, z: number): Pose.JointPose
	return { Rot = Vector3.new(x, y, z) }
end

local function with(base: P, extra: P): P
	local out = table.clone(base)
	for k, v in extra do
		out[k] = v
	end
	return out
end

-- legs hanging in the air: one bent, one trailing; `sway` keeps them drifting
local function hang(sway: number): P
	return {
		Root = rot(-4 + sway, 0, 0),
		RightHip = rot(28 + sway * 2, 0, 5),
		RightKnee = rot(-58 - sway * 3, 0, 0),
		RightAnkle = rot(-25, 0, 0),
		LeftHip = rot(-6 - sway, 0, -5),
		LeftKnee = rot(-16 - sway * 2, 0, 0),
		LeftAnkle = rot(-30, 0, 0),
	}
end

local CALL: P = {
	Waist = rot(6, 10, 0),
	Neck = rot(20, 0, 0),
	RightShoulder = rot(172, 0, 8),
	RightElbow = rot(4, 0, 0),
	LeftShoulder = rot(-18, 0, -16),
	LeftElbow = rot(28, 0, 0),
	RightHip = rot(-6, 0, 9),
	LeftHip = rot(8, 0, -9),
}

local function open(raise: number, sway: number): P
	return with(hang(sway), {
		Waist = rot(8, 0, 0),
		Neck = rot(14, 0, 0),
		RightShoulder = rot(18, 0, 38 + raise),
		RightElbow = rot(16, 0, 0),
		RightWrist = rot(-18, 0, 0),
		LeftShoulder = rot(18, 0, -38 - raise),
		LeftElbow = rot(16, 0, 0),
		LeftWrist = rot(-18, 0, 0),
	})
end

-- one arm up (right = 1, left = -1) while the circles fill, then thrown down
local function raise(side: number, sway: number): P
	local up, low = rot(158, 0, 12 * side), rot(10, 0, -34 * side)
	return with(hang(sway), {
		Waist = rot(6, 16 * side, 0),
		Neck = rot(2, -10 * side, 0),
		RightShoulder = if side > 0 then up else low,
		RightElbow = rot(if side > 0 then 22 else 14, 0, 0),
		LeftShoulder = if side > 0 then low else up,
		LeftElbow = rot(if side > 0 then 14 else 22, 0, 0),
	})
end
local function throw(side: number, sway: number): P
	local down, low = rot(52, 0, 10 * side), rot(-14, 0, -42 * side)
	return with(hang(sway), {
		Waist = rot(-12, -18 * side, 0),
		Neck = rot(-8, 12 * side, 0),
		RightShoulder = if side > 0 then down else low,
		RightElbow = rot(6, 0, 0),
		LeftShoulder = if side > 0 then low else down,
		LeftElbow = rot(6, 0, 0),
	})
end

local HAUL: P = with(hang(3), {
	Waist = rot(18, 0, 0),
	Neck = rot(24, 0, 0),
	RightShoulder = rot(178, 0, 22),
	RightElbow = rot(18, 0, 0),
	LeftShoulder = rot(178, 0, -22),
	LeftElbow = rot(18, 0, 0),
})
local JUDGE: P = with(hang(-2), {
	Waist = rot(-26, 0, 0),
	Neck = rot(-6, 0, 0),
	RightShoulder = rot(48, 0, 14),
	RightElbow = rot(4, 0, 0),
	LeftShoulder = rot(48, 0, -14),
	LeftElbow = rot(4, 0, 0),
})
local KNEE: P = {
	Root = { Pos = Vector3.new(0, -1.15, 0), Rot = Vector3.new(-6, 0, 0) },
	Waist = rot(-22, 0, 0),
	Neck = rot(-16, 0, 0),
	RightShoulder = rot(38, 0, 6),
	RightElbow = rot(12, 0, 0),
	LeftShoulder = rot(30, 0, -14),
	LeftElbow = rot(48, 0, 0),
	RightHip = rot(4, 0, 4),
	RightKnee = rot(-92, 0, 0),
	RightAnkle = rot(-30, 0, 0),
	LeftHip = rot(92, 0, -4),
	LeftKnee = rot(-90, 0, 0),
	LeftAnkle = rot(4, 0, 0),
}

local SINE = Enum.EasingStyle.Sine
local QUAD = Enum.EasingStyle.Quad
local IN_OUT = Enum.EasingDirection.InOut
local OUT = Enum.EasingDirection.Out

local KEYFRAMES: { Pose.Keyframe } = {
	{ Time = 0, Pose = {} },
	{ Time = 0.28, Style = QUAD, Direction = OUT, Pose = CALL },
	{ Time = 0.6, Style = SINE, Direction = IN_OUT, Pose = CALL },
	{ Time = 1.0, Style = SINE, Direction = IN_OUT, Pose = open(10, 3) },
	{ Time = 1.7, Style = SINE, Direction = IN_OUT, Pose = open(34, -2) },
	{ Time = 1.86, Style = QUAD, Direction = OUT, Pose = open(52, 4) }, -- the crown strikes home
	{ Time = 2.4, Style = SINE, Direction = IN_OUT, Pose = open(6, 0) },
}
for i, warnAt in { 2.5, 3.6, 4.7, 5.8 } do
	local side = if i % 2 == 1 then 1 else -1
	table.insert(KEYFRAMES, { Time = warnAt + 0.35, Style = SINE, Direction = IN_OUT, Pose = raise(side, 3) })
	table.insert(KEYFRAMES, { Time = warnAt + 0.52, Style = SINE, Direction = IN_OUT, Pose = raise(side, 1) })
	table.insert(KEYFRAMES, { Time = warnAt + 0.64, Style = QUAD, Direction = OUT, Pose = throw(side, -2) })
	table.insert(KEYFRAMES, { Time = warnAt + 0.88, Style = SINE, Direction = IN_OUT, Pose = throw(side, 0) })
end
for _, keyframe in
	{
		{ Time = 7.0, Style = SINE, Direction = IN_OUT, Pose = open(10, 0) },
		{ Time = 7.5, Style = SINE, Direction = IN_OUT, Pose = HAUL },
		{ Time = 7.73, Style = SINE, Direction = IN_OUT, Pose = HAUL },
		{ Time = 7.92, Style = QUAD, Direction = OUT, Pose = JUDGE },
		{ Time = 8.1, Style = QUAD, Direction = OUT, Markers = { "Judgment" }, Pose = KNEE },
		{ Time = 9.05, Style = SINE, Direction = IN_OUT, Pose = KNEE },
		{ Time = 9.5, Style = SINE, Direction = IN_OUT, Pose = {} },
	} :: { Pose.Keyframe }
do
	table.insert(KEYFRAMES, keyframe)
end

return KEYFRAMES
