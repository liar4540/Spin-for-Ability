--!strict
-- Every ability's stats. Starter set from the vault's Ideas Inbox (original names).
-- Placeholder set until ability design: Ascended and Divine have none yet, so the
-- odds screen leaves them out and their chance is shared by the other tiers.
-- Damage here is BASE damage; the rarity's Power (x1.35 per tier) and level are applied on top.
-- Numbers are placeholders: tune them in playtests.

local Types = require(script.Parent.Parent.Types)
local Assets = require(script.Parent.Assets)

type AbilityDef = Types.AbilityDef

local Abilities: { AbilityDef } = {
	{
		Id = "EmberFist",
		Name = "Ember Fist",
		Rarity = "Common",
		Type = "Melee",
		Damage = 12,
		Cooldown = 5,
		Range = 6,
		WindupSeconds = 0.27,
		HitboxWidth = 5,
		Knockback = 22, -- "small knockback" (vault): about 4 studs on a dummy
		AnimationId = nil, -- uploaded animation id; nil plays the Studio test animation (client/Abilities/Pose)
		Icon = Assets.Icons.EmberFist,
		-- Combat metadata: the first real example of the ability ↔ combat contract.
		-- After any finisher the target lies in a ragdoll; Ember Fist's stun stands it back up stunned,
		-- so the M1 string can start again once the finisher's end lag (1.5 s) is over. After a Knockback
		-- you have to dash in first (and the target can ragdoll-cancel). Once per combo per target.
		Followup = { "Knockback", "GroundSmash", "Downslam" },
		AirUsable = false,
		OnHit = "Stun",
		-- Long enough to bridge into the next M1 string when cast ~0.4 s after a finisher (the finisher's
		-- 1.5 s M1 lock must run out while the target is still stunned). Tune in playtests.
		Stun = 0.8,
		GuardBreak = false,
		RecoverySeconds = 0.25,
		Description = "A fiery punch with a small knockback.",
	},
	{
		Id = "PebbleToss",
		Name = "Pebble Toss",
		Rarity = "Common",
		Type = "Projectile",
		Damage = 8,
		Cooldown = 4,
		Range = 60, -- about 1.1 s of flight; shatters at the end if it hits nothing
		WindupSeconds = 0.4, -- the animation's "Release" marker (frame 12 @ 30 fps)
		ProjectileSpeed = 55,
		ProjectileRadius = 0.6, -- the rock (1.2 across): what stops it at walls and the ground
		HitboxRadius = 2.5, -- the sphere that finds characters; much bigger than the rock, so near misses hit
		Knockback = 8,
		AirUsable = true, -- kept usable in the air like before the combat rules existed (ability team: decide)
		OnHit = "None",
		AnimationId = nil, -- uploaded animation id; nil plays the Studio test animation (client/Abilities/Pose)
		Description = "Throws a quick rock that shatters into chips on hit.",
	},
	{
		Id = "GaleStep",
		Name = "Gale Step",
		Rarity = "Uncommon",
		Type = "Movement",
		Damage = 0,
		Cooldown = 4, -- the server checks this one (client/Abilities/GaleStepVFX CONFIG.COOLDOWN reads it)
		Range = 30, -- studs dashed, toward where the camera faces; stops 2 studs short of walls
		WindupSeconds = 0.2, -- the animation's "DashStart" marker (frame 6 @ 30 fps)
		MaxDashStuds = 32, -- the server pulls a player back if one dash moves them further than this
		DashWindowSeconds = 1, -- how long after the key press the server watches the dash
		AirUsable = true, -- kept usable in the air like before the combat rules existed (ability team: decide)
		AnimationId = "rbxassetid://130755455737261", -- GaleStep_Dash (Game/assets/gale_step.blend)
		Description = "An extremely fast dash with wind trails.",
	},
	{
		-- Numbers from Prompts/frost_jab_prompt.md; client/Abilities/FrostJabVFX CONFIG reads them.
		Id = "FrostJab",
		Name = "Frost Jab",
		Rarity = "Uncommon",
		Type = "Melee",
		Damage = 8 / 1.35, -- the hit deals exactly 8 after Uncommon's Power (x1.35)
		Cooldown = 3,
		Range = 6, -- box length in front of the HumanoidRootPart (HitboxService adds its 1.5-stud lag margin)
		WindupSeconds = 4 / 30, -- the animation's "Hit" marker: frame 4, where the fist is furthest out
		HitboxWidth = 5,
		HitboxHeight = 5,
		SlowMultiplier = 0.6, -- WalkSpeed x 0.6...
		SlowSeconds = 1.5, -- ...for 1.5 s; a new hit refreshes it
		MinRequestSeconds = 0.25, -- at most 1 request per 0.25 s
		DurationSeconds = 0.45,
		AnimationId = "rbxassetid://78544021138400", -- FrostJab_Punch (Game/assets/frost_jab.blend)
		Description = "An icy punch that slows briefly.",
	},
	{
		-- Numbers from Prompts/thunder_lance_prompt; client/Abilities/ThunderLanceVFX CONFIG reads them.
		Id = "ThunderLance",
		Name = "Thunder Lance",
		Rarity = "Rare",
		Type = "Projectile",
		Damage = 18 / 1.35 ^ 2, -- the hit deals exactly 18 after Rare's Power (x1.35 per tier above Common)
		Cooldown = 6,
		Range = 120, -- studs of flight; at the end it fades out with no impact
		WindupSeconds = 15 / 30, -- the animation's "Release" marker: frame 15, the hand's fastest frame
		ProjectileSpeed = 160,
		ProjectileRadius = 0.175, -- the spear (0.35 thick): what stops it at walls and the ground
		HitboxRadius = 2.5, -- finds characters; deliberately much bigger than the spear (Pebble Toss lesson)
		ThrowOffset = Vector3.new(0.85, 1.33, 2.97), -- the hand on the Release frame (thunder_lance.blend F15)
		ProjectileLead = 4, -- the spear's tip is 4 studs ahead of the grip; the flight tracks the tip
		ServerClock = true, -- flown on the server clock and announced with AbilityLaunch (AbilityService)
		MinRequestSeconds = 0.25, -- at most 1 request per 0.25 s
		SkyStrike = true, -- stage 7B: a character hit calls a lightning strike down onto the target (AbilityStrike)
		StrikeDamage = 0, -- balance number: the strike is visual only for now (dealt 0.15 s after the hit)
		AnimationId = "rbxassetid://71580696171096", -- ThunderLance_Throw (Game/assets/thunder_lance.blend); markers Summon F4, Release F15
		Description = "A fast lightning spear that flies in a straight line.",
	},
	{
		-- Numbers from the Frost Bloom prompt (2026-11-24); client/Abilities/FrostBloomVFX CONFIG reads them.
		-- Timeline: rune gathers 0-0.6 s (wind-up), flower opens 0.6-1.0 s, the hit lands at full bloom.
		Id = "FrostBloom",
		Name = "Frost Bloom",
		Rarity = "Epic",
		Type = "AoE",
		Damage = 20 / 1.35 ^ 3, -- the bloom deals exactly 20 after Epic's Power (x1.35 per tier above Common)
		Cooldown = 14,
		Range = 18, -- radius in studs: a flat circle centred on the caster's feet (HitboxService.InCircle)
		WindupSeconds = 1.0, -- key press -> full bloom (0.6 s rune wind-up + 0.4 s petals opening)
		RecoverySeconds = 0.2,
		AoeMaxTargets = 8,
		OnHit = "None", -- not a stun: targets can still move and attack, only slower
		SlowMultiplier = 0.6, -- Frozen Chill: WalkSpeed -40%...
		SlowJumpMultiplier = 0.7, -- ...jump -30%...
		SlowSeconds = 3, -- ...for 3 s; a new hit refreshes it, never stacks
		AirUsable = false,
		MinRequestSeconds = 0.25,
		AnimationId = "rbxassetid://103663794525019", -- generated in Studio (Studio MCP generate_animation), 1.57 s
		Description = "A crystal ice flower blooms around you, chilling everyone nearby.",
	},
	{
		-- From the Shadow Swap prompt (2026-11-26), changed with the user: no damage and no slow (the
		-- auto-lock + landing behind the target is strong enough), cooldown 15 s instead of 16.
		-- A combo opener: a better Gale Step that finds the enemy. client/Abilities/ShadowSwapVFX reads it.
		-- Timeline: shadows gather 0-0.15 s (wind-up), vanish at 0.15 s, reappear behind the target ~0.27 s.
		Id = "ShadowSwap",
		Name = "Shadow Swap",
		Rarity = "Epic",
		Type = "Movement",
		Damage = 0,
		Cooldown = 15,
		Range = 35, -- lock-on radius: the nearest enemy within this (no enemy = not cast, cooldown refunded)
		Teleport = true,
		BehindStuds = 3, -- lands this far behind the target, facing it
		WindupSeconds = 0.15, -- crouch + shadows gather, then the caster vanishes and the server moves them
		RecoverySeconds = 0.05, -- free to M1 / use abilities right after arriving
		AirUsable = true,
		MinRequestSeconds = 0.25,
		AnimationId = "rbxassetid://133124508136712", -- generated in Studio (generate_animation), 0.97 s; played at 1.5x
		Description = "Melt into shadow and reappear behind the nearest enemy.",
	},
	{
		-- From the Blood Moon Slash prompt (2026-11-26); decided with the user: damage stays 20 + 5 bleed,
		-- the crescent stops at walls; v2 (user feedback): a real katana drawn from a sheath at the left
		-- hip (iaido), release at 0.58 s (the draw's fastest moment, BloodMoonSlashKeyframes), crescent
		-- flies 30 studs in 0.33 s. client/Abilities/BloodMoonSlashVFX reads it.
		Id = "BloodMoonSlash",
		Name = "Blood Moon Slash",
		Rarity = "Legendary",
		Type = "Melee",
		Damage = 20 / 1.35 ^ 4, -- each enemy takes exactly 20 after Legendary's Power (x1.35 per tier above Common)
		Cooldown = 20,
		Range = 30, -- studs the crescent travels (less if a wall is in the way: it stops there)
		Crescent = true,
		CrescentWidth = 30,
		CrescentHeight = 10,
		ProjectileSpeed = 90,
		WindupSeconds = 0.58, -- the draw's fastest moment (client/Abilities/BloodMoonSlashKeyframes): the release
		RecoverySeconds = 0.35, -- follow-through before the caster is free
		OnHit = "None", -- no stun or knockback: the damage + bleed are the payoff
		BleedPerTick = 1, -- Bleeding Wound: 1 damage a second...
		BleedSeconds = 5, -- ...for 5 s (5 total); a new hit refreshes it
		MinRequestSeconds = 0.25,
		AirUsable = false,
		AnimationId = "rbxassetid://110314848067099", -- the hand-made draw (BloodMoonSlashKeyframes), uploaded 2026-11-26
		Description = "A giant crimson crescent that cuts through every enemy in front of you.",
	},
	{
		-- From the Star Cannon prompt (2026-11-26); decided with the user: the beam is locked to the
		-- direction faced at release (no sweeping), a heavy slow so enemies can't walk out (Kamehameha-
		-- inspired), a stun / ragdoll on the caster cancels the charge or the beam (cooldown still spent),
		-- a front block stops it but drains guard every tick. client/Abilities/StarCannonVFX reads it.
		-- Timeline: rooted charge 1.5 s (orb + aura), beam 2 s, arms lower 0.4 s.
		Id = "StarCannon",
		Name = "Star Cannon",
		Rarity = "Legendary",
		Type = "Projectile",
		Damage = 10 / 1.35 ^ 4, -- first contact deals exactly 10 after Legendary's Power
		Cooldown = 20,
		Range = 80, -- beam length (less if a wall is in the way: it stops there)
		Beam = true,
		BeamWidth = 12,
		BeamSeconds = 2,
		BeamTickSeconds = 0.2,
		BeamTickDamage = 2, -- every 0.2 s while inside after the first contact (final damage)
		BeamMaxDamage = 30, -- 10 + 10 ticks x 2: the most one enemy takes from one beam
		WindupSeconds = 1.5, -- the charge (caster rooted, can't turn); stun / ragdoll cancels it
		RecoverySeconds = 2.4, -- the beam (2 s) + lowering the arms; stays rooted, a stun stops the beam
		SlowMultiplier = 0.3, -- walk -70% while being hit...
		SlowJumpMultiplier = 0.5, -- ...jump -50%...
		SlowSeconds = 0.5, -- ...lasting 0.5 s after the last tick that hit them
		SlowKind = "Heavy",
		GuardDamage = 1, -- per blocked tick (guard 6: holding block into the beam breaks in ~1 s)
		AirUsable = false,
		MinRequestSeconds = 0.25,
		AnimationId = "rbxassetid://73106483251546", -- the hand-made charge + thrust (StarCannonKeyframes), uploaded 2026-11-27
		Description = "Charge a star in your hands and unleash a massive beam of stellar energy.",
	},
	{
		-- The friend's "World Cutting Slash" (2026-11-29, the user's call): his version, cast by HIS combat system
		-- (ServerScriptService.WorldSlash + StarterCharacterScripts.CombatClient, numbers in
		-- ReplicatedStorage.Modules.Config.WorldSlash). This entry only puts it in the spin pool, the inventory
		-- and the hotbar: the slot's key is passed to his client (hold = full grid, tap = quick slash), and his
		-- server checks that the caster has it equipped (CombatBridge). Tap: 15 damage, 15 s cooldown.
		-- Full charge: 30 damage, 25 s cooldown. 240 studs. Both go through block.
		Id = "Sever",
		Name = "Sever",
		Rarity = "Ascended",
		Type = "Melee",
		Damage = 30, -- the full grid (shown on cards; his Config.WorldSlash deals it, no rarity Power)
		Cooldown = 25, -- the full grid's; a tap's is 15 (his Config.WorldSlash.TapCooldown)
		Range = 240,
		External = "WorldSlash", -- cast by the friend's combat system, not AbilityService
		GuardBreak = true,
		Description = "Hold to weave hand signs and tear a giant grid of blades across the battlefield, or tap for a quick slash. Cuts through any block.",
	},
	{
		-- From the Storm Sovereign v2 storyboard (2026-12-22), approved by the user: 4 volleys of 5 damage and
		-- a 15-damage finisher (35 at most per enemy), 45-stud radius, 40 s cooldown.
		-- Timeline: cutscene 0-2.2 s (caster immune; only their own camera is taken), volleys 2.5-6.6 s,
		-- Judgment warning 7.0 s, strike 8.2 s, landed 9.5 s. client/Abilities/StormSovereignVFX draws it.
		Id = "StormSovereign",
		Name = "Storm Sovereign",
		Rarity = "Ascended",
		Type = "AoE",
		Damage = 5 / 1.35 ^ 5, -- each bolt deals exactly 5 after Ascended's Power (x1.35 per tier above Common)
		Cooldown = 40,
		Range = 45, -- radius of the storm; it follows the caster until Judgment strikes
		Storm = true,
		WindupSeconds = 2.2, -- the cutscene: caster rooted and immune
		RecoverySeconds = 7.3, -- busy (no M1, block, dash or other ability) until the storm is over
		StormSeconds = 9.5,
		StormFloatStuds = 11,
		StormDriftMultiplier = 0.4,
		StormSlamSeconds = 0.47, -- dropped to the ground just as Judgment (8.2 s) strikes them
		StormKneelSeconds = 0.9,
		StormVolleys = { 2.5, 3.6, 4.7, 5.8 },
		StormWarnSeconds = 0.6,
		StormStaggerSeconds = 0.05,
		StormBoltRadius = 7,
		StormRandomBolts = 3,
		StormMaxTargets = 8,
		StormBoltStun = 0.45, -- over before the next volley's circles are half full, so it can be dodged
		GuardDamage = 1, -- per blocked bolt (guard 6: blocking all four holds)
		JudgmentAt = 7.0,
		JudgmentWarnSeconds = 1.2,
		JudgmentDamage = 15, -- final damage; goes through block
		RagdollSeconds = 1.4, -- Judgment throws everyone outward
		MinRequestSeconds = 0.25,
		AirUsable = false,
		AnimationId = nil, -- StormSovereignKeyframes; upload it before release (nil only animates in Studio)
		Description = "Take the storm's crown. Lightning hunts every enemy around you, then the sky itself passes judgment.",
	},
	{
		-- From the friend's combat repo ("Malevolent Shrine"), renamed and rebalanced with the user
		-- (2026-11-28): an altar rises behind the caster and a storm of slashes fills a 120-stud radius for
		-- 15 s: 0.3 damage every 0.1 s (45 total); someone blocking takes 0.2 and loses guard instead;
		-- everyone inside walks 25% slower. 60 s cooldown. client/Abilities/AltarOfRuinVFX reads it.
		-- Timeline: cast 0-1.5 s (caster locked), altar rises 1.5-3.5 s, slashes + damage 3.5-18.5 s.
		Id = "AltarOfRuin",
		Name = "Altar of Ruin",
		Rarity = "Secret",
		Type = "AoE",
		Damage = 0.3 / 1.35 ^ 8, -- each tick deals exactly 0.3 after Secret's Power (x1.35 per tier above Common)
		Cooldown = 60,
		Range = 120, -- radius of the zone, measured from the altar
		Domain = true,
		WindupSeconds = 1.5, -- the cast: caster locked; a stun / ragdoll in this time cancels it
		RecoverySeconds = 0.25,
		DomainBehindStuds = 12, -- the altar stands this far behind the caster
		DomainRiseSeconds = 2.0, -- it rises out of the ground after the cast; the slashes start when it's up
		DomainSeconds = 15,
		DomainTickSeconds = 0.1,
		DomainBlockedTickDamage = 0.2, -- per tick while holding block (final damage)...
		DomainGuardDrainPerSecond = 1, -- ...and guard drains this fast (guard 6: a held block breaks after ~6 s)
		DomainHeightLimit = 30, -- studs above / below the altar that still count
		SlowMultiplier = 0.75, -- walk -25% while inside...
		SlowSeconds = 0.3, -- ...refreshed every tick, so it ends 0.3 s after leaving the zone
		SlowKind = "Domain",
		MinRequestSeconds = 0.25,
		AirUsable = false,
		Description = "Raise an altar of ruin. A storm of slashes tears through everything around it for 15 seconds.",
	},
	{
		Id = "VoidEclipse",
		Name = "Void Eclipse",
		Rarity = "Mythic",
		Type = "AoE",
		Damage = 30,
		Cooldown = 20,
		Range = 18,
		Description = "A black sphere that pulls players in.",
	},
	{
		Id = "ZeroHour",
		Name = "Zero Hour",
		Rarity = "Secret",
		Type = "AoE",
		Damage = 20,
		Cooldown = 25,
		Range = 24,
		Description = "Freezes time around you for 1.5 seconds.",
	},
}

return Abilities
