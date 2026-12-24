-- MonsterAnimate: procedural animation for the BlindMonster's Blender mesh (client side only).
--
-- Works through the Motor6D joints created by MonsterSkin (server). Motor6D.Transform is local to each
-- client and never replicated, so this costs the server nothing. Everything is computed in ROOT space
-- (the monster faces -Z; +X is its right) and converted per part with Transform = C0^-1 * motion * C0.
--
-- Two modes, picked by what MonsterSkin found (Skin attribute SkinMode):
--  * Split model (pieces ArmL/ArmR/ForearmL/ForearmR/Head with their own motors): the whole body bobs,
--    rolls and leans around the feet, and on top of that
--      - walk / idle: arms hang loose and sway slowly, head drifts a little;
--      - chase: arms reach forward and up, one after the other, forearms lagging behind the upper arms and
--        a loose wobble on top; the head is thrust forward;
--      - stun (BrainState == "STUNNED" or StunnedUntil in the future): hunched, head bowed, both hands
--        clamped to the sides of the head (ears), body trembling.
--  * Single rigid body (old import, only "SkinMotor"): the same body motion, a bigger lunge while chasing and
--    a hunch + shake while stunned.
-- Real skeletal animation would need a rigged mesh and an uploaded Animation; this is the stand-in.

local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local MONSTER_NAME = "BlindMonster"

-- body motion (feet are the pivot)
local STRIDE_PER_STUD = 0.5 -- gait phase advance per stud walked
local CHASE_STRIDE_MULT = 1.25 -- faster steps when running after the player
local MAX_SPEED_REF = 16 -- speed that counts as "full" movement
local CHASE_SPEED = 8 -- BrainState CHASE/INVESTIGATE only counts as running above this speed
local BOB = 0.45 -- studs of vertical bounce at full movement
local CHASE_BOB_MULT = 1.2
local ROCK = math.rad(7) -- roll at full movement
local LEAN_WALK = math.rad(8)
local LEAN_CHASE = math.rad(26)
local IDLE_SWAY = math.rad(1.8)
local IDLE_BREATH = 0.06
local SMOOTH = 8

-- stun
local STUN_HUNCH = math.rad(20) -- whole body pitched forward
local STUN_SAG = 0.18 -- studs the body sinks
local STUN_SHAKE_ROLL = math.rad(2.2)
local STUN_SHAKE_BOB = 0.05
local STUN_SHAKE_HZ = 43 -- rad/s
local STUN_IN = 14 -- blend speed in (fast)
local STUN_OUT = 5 -- blend speed out
local STUN_HEAD_BOW = math.rad(32)
-- palms on the ears: solved against the mesh in Blender (assets/blender/build_monster_painted.py preview)
local STUN_SHOULDER = math.rad(0)
local STUN_ABDUCT = math.rad(17) -- upper arm tilted away from the body
local STUN_ELBOW = math.rad(132) -- forearm folded up and back to the head

-- chase: arms reach forward/up with a loose, lagging wobble
local REACH_SHOULDER = math.rad(66) -- forward-up pitch of the upper arm
local REACH_SWING = math.rad(14) -- alternating swing amplitude, locked to the stride
local REACH_SIDE_OFFSET = 2.2 -- rad of stride phase between the two arms
local REACH_ELBOW = math.rad(22)
local REACH_ELBOW_SWING = math.rad(24)
local REACH_LAG = 1.1 -- rad: forearm lags behind the upper arm
local REACH_ABDUCT = math.rad(6)
local REACH_WOBBLE = math.rad(5) -- loose noise on the shoulder
local REACH_HEAD = math.rad(10) -- head thrust forward/down
local CHASE_IN = 7
local CHASE_OUT = 4

-- walk / idle: arms hang
local HANG_SWING = math.rad(11) -- arm swing at full walking speed
local HANG_SWAY = math.rad(4) -- slow sway at rest
local HANG_ELBOW = math.rad(7)
local HANG_ABDUCT = math.rad(3)

local phase = 0
local clock = 0
local moveAmt = 0
local leanAmt = 0
local chaseAmt = 0
local stunAmt = 0

type Limb = { motor: Motor6D, joint: Vector3, side: number }
type Rig = { skin: Instance, body: { Motor6D }, limbs: { [string]: Limb }, split: boolean }

local rig: Rig? = nil

local function lerp(a: number, b: number, t: number): number
	return a + (b - a) * t
end

local function about(joint: Vector3, rotation: CFrame): CFrame
	return CFrame.new(joint) * rotation * CFrame.new(-joint)
end

local function buildRig(skin: Instance): Rig
	local body = {}
	local limbs = {}
	for _, desc in skin:GetDescendants() do -- limb motors carry a Joint attribute; everything else (Body) is rigid
		if desc:IsA("Motor6D") then
			local joint = desc:GetAttribute("Joint")
			if typeof(joint) == "Vector3" then
				limbs[desc.Name] = { motor = desc, joint = joint, side = if joint.X >= 0 then 1 else -1 }
			elseif desc.Name == "SkinMotor" then
				table.insert(body, desc)
			end
		end
	end
	return { skin = skin, body = body, limbs = limbs, split = next(limbs) ~= nil }
end

local function setTransform(motor: Motor6D, motion: CFrame)
	-- part CFrame in root space = motion * C0  =>  Transform = C0^-1 * motion * C0
	motor.Transform = motor.C0:Inverse() * motion * motor.C0
end

local function isStunned(monster: Instance): boolean
	if monster:GetAttribute("BrainState") == "STUNNED" then
		return true
	end
	local untilT = monster:GetAttribute("StunnedUntil")
	return typeof(untilT) == "number" and Workspace:GetServerTimeNow() < untilT
end

RunService.RenderStepped:Connect(function(dt: number)
	clock += dt
	local monster = Workspace:FindFirstChild(MONSTER_NAME)
	local skin = monster and monster:FindFirstChild("Skin")
	local root = monster and monster:FindFirstChild("HumanoidRootPart")
	if not (monster and skin and root and root:IsA("BasePart")) then
		return
	end
	if not rig or rig.skin ~= skin then
		rig = buildRig(skin)
	end
	local r = rig :: Rig

	local velocity = root.AssemblyLinearVelocity
	local speed = Vector3.new(velocity.X, 0, velocity.Z).Magnitude

	-- state blends -------------------------------------------------------------------------------
	local state = monster:GetAttribute("BrainState")
	local running = monster:GetAttribute("IsRunning") == true
		or ((state == "CHASE" or state == "INVESTIGATE") and speed > CHASE_SPEED)
	local stunned = isStunned(monster)
	if stunned then
		running = false
	end
	chaseAmt += ((if running then 1 else 0) - chaseAmt) * math.min(1, dt * (if running then CHASE_IN else CHASE_OUT))
	stunAmt += ((if stunned then 1 else 0) - stunAmt) * math.min(1, dt * (if stunned then STUN_IN else STUN_OUT))

	local targetMove = math.clamp(speed / MAX_SPEED_REF, 0, 1)
	if speed < 0.5 then
		targetMove = 0
	end
	targetMove *= (1 - stunAmt)
	moveAmt += (targetMove - moveAmt) * math.min(1, dt * SMOOTH)

	local targetLean = if moveAmt > 0.05 then lerp(LEAN_WALK, LEAN_CHASE, chaseAmt) else 0
	leanAmt += (targetLean - leanAmt) * math.min(1, dt * 5)

	phase += dt * speed * STRIDE_PER_STUD * lerp(1, CHASE_STRIDE_MULT, chaseAmt)

	-- whole-body motion ---------------------------------------------------------------------------
	local bob = math.abs(math.sin(phase)) * BOB * lerp(1, CHASE_BOB_MULT, chaseAmt) * moveAmt
	local roll = math.sin(phase) * ROCK * moveAmt
	local idle = 1 - moveAmt
	bob += math.sin(clock * 1.6) * IDLE_BREATH * idle
	roll += math.sin(clock * 0.7) * IDLE_SWAY * idle
	-- the monster faces -Z; a negative X rotation tips the head toward -Z (forward)
	local pitch = -leanAmt + math.sin(clock * 1.1) * IDLE_SWAY * 0.5 * idle
	if not r.split then
		-- single rigid body: no arms to reach with, so lunge the whole body a little harder
		pitch -= chaseAmt * moveAmt * (math.rad(5) + math.rad(4) * math.sin(phase * 2))
	end
	-- stun: hunch, sink, tremble
	pitch -= STUN_HUNCH * stunAmt
	bob -= STUN_SAG * stunAmt
	bob += math.sin(clock * (STUN_SHAKE_HZ + 11)) * STUN_SHAKE_BOB * stunAmt
	roll += math.sin(clock * STUN_SHAKE_HZ) * STUN_SHAKE_ROLL * stunAmt

	local foot = r.skin:GetAttribute("FootOffset")
	local pivot = CFrame.new(0, -(typeof(foot) == "number" and foot or 0), 0) -- feet, in root space
	local motion = pivot * CFrame.new(0, bob, 0) * CFrame.Angles(pitch, 0, roll) * pivot:Inverse()

	for _, motor in r.body do
		setTransform(motor, motion)
	end
	if not r.split then
		return
	end

	-- arms --------------------------------------------------------------------------------------------
	local tremble = math.sin(clock * (STUN_SHAKE_HZ * 1.3)) * math.rad(2) * stunAmt
	for _, name in { "L", "R" } do
		local arm = r.limbs["Arm" .. name]
		local fore = r.limbs["Forearm" .. name]
		local ref = arm or fore
		if ref then
			local side = ref.side
			local offset = if side > 0 then 0 else math.pi -- walking swing is opposite between the arms
			local seed = side * 1.7

			-- hanging (walk / idle): loose swing with the stride, slow sway at rest
			local hangSh = math.sin(phase + offset) * HANG_SWING * moveAmt
				+ math.sin(clock * 0.9 + seed) * HANG_SWAY * idle
			local hangAbd = HANG_ABDUCT + math.sin(clock * 0.6 + seed) * math.rad(2) * idle
			local hangEl = HANG_ELBOW + math.max(0, -math.sin(phase + offset)) * math.rad(8) * moveAmt

			-- reaching (chase): forward-up, alternating, forearm lagging, loose wobble
			local reachPhase = phase + side * REACH_SIDE_OFFSET * 0.5
			local wobble = (math.sin(clock * 9.3 + seed) * 0.6 + math.sin(clock * 14.1 + seed * 2.3) * 0.4) * REACH_WOBBLE
			local reachSh = REACH_SHOULDER + math.sin(reachPhase) * REACH_SWING + wobble
			local reachEl = REACH_ELBOW + (0.5 + 0.5 * math.sin(reachPhase - REACH_LAG)) * REACH_ELBOW_SWING
				+ math.sin(clock * 11.7 + seed * 1.3) * math.rad(4)
			local reachAbd = REACH_ABDUCT + math.sin(reachPhase * 0.5 + seed) * math.rad(4)

			local sh = lerp(hangSh, reachSh, chaseAmt)
			local abd = lerp(hangAbd, reachAbd, chaseAmt)
			local el = lerp(hangEl, reachEl, chaseAmt)

			-- stunned: palms on the ears
			sh = lerp(sh, STUN_SHOULDER + tremble, stunAmt)
			abd = lerp(abd, STUN_ABDUCT + tremble * 0.5, stunAmt)
			el = lerp(el, STUN_ELBOW + tremble, stunAmt)

			-- pitch (positive = raise forward) then swing outward, both about the shoulder
			local shoulderRot = CFrame.Angles(sh, 0, 0) * CFrame.Angles(0, 0, side * abd)
			local armMotion = if arm then motion * about(arm.joint, shoulderRot) else motion
			if arm then
				setTransform(arm.motor, armMotion)
			end
			if fore then
				-- the elbow bends about its own joint in the (already moved) upper-arm frame
				setTransform(fore.motor, armMotion * about(fore.joint, CFrame.Angles(el, 0, 0)))
			end
		end
	end

	-- head ---------------------------------------------------------------------------------------------
	local head = r.limbs.HeadMotor
	if head then
		local nod = math.sin(clock * 0.8) * math.rad(2) * idle
		local headPitch = nod - REACH_HEAD * chaseAmt - STUN_HEAD_BOW * stunAmt
		headPitch += math.sin(phase * 2) * math.rad(3) * moveAmt
		local headYaw = math.sin(clock * 0.55) * math.rad(5) * idle * (1 - stunAmt)
			+ math.sin(clock * STUN_SHAKE_HZ * 1.1) * math.rad(3) * stunAmt
		setTransform(head.motor, motion * about(head.joint, CFrame.Angles(headPitch, headYaw, 0)))
	end
end)
