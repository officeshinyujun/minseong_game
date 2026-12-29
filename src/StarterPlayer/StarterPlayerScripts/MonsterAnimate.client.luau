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
--  * Execution (ExecutingUntil in the future, overrides everything): keyframed (EXEC_KEYS): arms fling wide,
--    clamp on the victim while crouching, rise and lift, head tilts one way then the other, rear back, slam.
--    Timing shared with the victim's camera in ExecutionTimeline.
--  * Legs (split model with LegL/R + ShinL/R): two-bone IK. Each foot is given a position on the floor: during
--    stance it travels backward at exactly the walking speed (no sliding), during swing it lifts and steps
--    forward; hip and knee angles follow. Body crouch / bob / lean happen about the hips, so the feet stay put.
--    Walk and run are blended by speed. Models without legs keep the old whole-body motion about the feet.
-- Real skeletal animation would need a rigged mesh and an uploaded Animation; this is the stand-in.

local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Timeline = require(script.Parent:WaitForChild("ExecutionTimeline") :: ModuleScript)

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

-- legs (only when the model has them). stride = studs travelled per full left+right cycle, duty = fraction of
-- the cycle each foot is on the floor (under 0.5 there is a moment with both feet in the air: running)
local WALK = { stride = 4.8, duty = 0.6, lift = 0.65, crouch = 0.35, bob = 0.11 }
local RUN = { stride = 8.5, duty = 0.34, lift = 1.3, crouch = 0.6, bob = 0.2 }
local RUN_FROM, RUN_FULL = 8, 14 -- speed range over which walk turns into run
local GAIT_FULL_SPEED = 2.5 -- below this the steps shrink to nothing
local GAIT_MAX_SPEED = 20
local LEGGED_CARRY_SHOULDER = math.rad(5)
local LEGGED_CARRY_ELBOW = math.rad(16)
local IDLE_CROUCH = 0.06 -- keeps the knees from locking while breathing
local STRIDE_FORWARD = 0.3 -- studs the middle of a step sits ahead of the hip
local CLAW_LIFT = 0.25 -- lift the heel this much (x sin of the shin's backward swing) so the claws clear the floor
local STUN_CROUCH = 0.6
local STUN_STANCE = 0.3 -- feet slide apart this far
local STUN_KNOCK_KNEES = 0.9
local EXEC_STANCE = 0.55 -- one foot forward, one back

-- execution keyframes. Angles in degrees, pitch < 0 = torso bent forward, crouch in studs.
-- sh/abd/yaw/el = shoulder raise, arm out from the body, arm turned inward, elbow bend. The hand positions were
-- solved in Blender's coordinates so the claws frame the monster's face, where the victim camera looks.
-- snap = true: accelerate into this key (a strike) instead of easing.
local GRAB, REAR, BITE = Timeline.GRAB, Timeline.REAR, Timeline.BITE
local EXEC_KEYS = {
	{ t = 0, pitch = 0, crouch = 0.2, sh = 20, abd = 30, yaw = -10, el = 40, head = 0, tilt = 0 },
	{ t = 0.16, pitch = 2, crouch = 0.3, sh = 35, abd = 68, yaw = -22, el = 75, head = 8, tilt = 0 }, -- wind up
	{ t = GRAB, pitch = -24, crouch = 0.95, sh = 14, abd = -17, yaw = 3, el = 104, head = 22, tilt = 0, snap = true }, -- clamp
	{ t = 0.65, pitch = -24, crouch = 0.95, sh = 14, abd = -17, yaw = 3, el = 108, head = 22, tilt = 0 },
	{ t = 1.1, pitch = -6, crouch = 0.1, sh = -2, abd = 75, yaw = -5, el = 106, head = 4, tilt = 0 }, -- rise, lift
	{ t = 1.25, pitch = -7, crouch = 0.12, sh = 0, abd = 68, yaw = -4, el = 107, head = 5, tilt = 34 }, -- tilt
	{ t = 1.5, pitch = -9, crouch = 0.18, sh = 2, abd = 58, yaw = -4, el = 108, head = 6, tilt = 36 },
	{ t = 1.58, pitch = -10, crouch = 0.2, sh = 3, abd = 52, yaw = -3, el = 108, head = 7, tilt = -26, snap = true }, -- jerk
	{ t = REAR, pitch = -13, crouch = 0.25, sh = 5, abd = 42, yaw = -3, el = 109, head = 8, tilt = -26 },
	{ t = BITE - 0.07, pitch = 20, crouch = 0, sh = 5, abd = 74, yaw = -15, el = 98, head = 22, tilt = 0 }, -- rear back
	{ t = BITE, pitch = 22, crouch = 0, sh = 6, abd = 76, yaw = -16, el = 94, head = 24, tilt = 0 },
	{ t = BITE + 0.12, pitch = -30, crouch = 0.8, sh = 4, abd = -3, yaw = 6, el = 120, head = 14, tilt = 0, snap = true }, -- slam, face first
}

local function sampleExec(t: number, field: string): number
	local prev = EXEC_KEYS[1]
	for _, key in EXEC_KEYS do
		if t < key.t then
			local u = math.clamp((t - prev.t) / math.max(key.t - prev.t, 1e-3), 0, 1)
			u = if key.snap then u * u * u else u * u * (3 - 2 * u)
			return prev[field] + (key[field] - prev[field]) * u
		end
		prev = key
	end
	return prev[field]
end

local phase = 0
local cycle = 0 -- leg gait, 0..1
local gaitAmt = 0
local runAmt = 0
local stepDir = Vector3.new(0, 0, -1) -- walking direction in root space
local lastExecT = 0
local clock = 0
local moveAmt = 0
local leanAmt = 0
local chaseAmt = 0
local stunAmt = 0
local execAmt = 0

type Limb = { motor: Motor6D, joint: Vector3, side: number, tip: Vector3? }
type Leg = { thigh: Limb, shin: Limb, tip: Vector3 }
type Rig = { skin: Instance, body: { Motor6D }, limbs: { [string]: Limb }, legs: { Leg }, hips: Vector3, split: boolean }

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
				local tip = desc:GetAttribute("Tip")
				limbs[desc.Name] = { motor = desc, joint = joint, side = if joint.X >= 0 then 1 else -1, tip = tip }
			elseif desc.Name == "SkinMotor" then
				table.insert(body, desc)
			end
		end
	end
	local legs = {}
	for _, name in { "L", "R" } do
		local thigh, shin = limbs["Leg" .. name], limbs["Shin" .. name]
		if thigh and shin and shin.tip then
			table.insert(legs, { thigh = thigh, shin = shin, tip = shin.tip })
		end
	end
	local hips = Vector3.zero
	if #legs == 2 then
		hips = (legs[1].thigh.joint + legs[2].thigh.joint) / 2
	else
		legs = {}
	end
	return { skin = skin, body = body, limbs = limbs, legs = legs, hips = hips, split = next(limbs) ~= nil }
end

local function setTransform(motor: Motor6D, motion: CFrame)
	-- part CFrame in root space = motion * C0  =>  Transform = C0^-1 * motion * C0
	motor.Transform = motor.C0:Inverse() * motion * motor.C0
end

-- Two-bone IK. Rest pose: hip -> knee -> tip. Returns the root-space motions of thigh and shin that put the hip
-- at hipNow and the tip at target (as close as the leg reaches), knee bending the way it does at rest (+ knock).
local function solveLeg(leg: Leg, hipNow: Vector3, target: Vector3, knock: Vector3): (CFrame, CFrame, Vector3)
	local hip, knee, tip = leg.thigh.joint, leg.shin.joint, leg.tip
	local a, b = knee - hip, tip - knee
	local upper, lower = a.Magnitude, b.Magnitude
	local restDir = (tip - hip).Unit
	local restBend = (a - restDir * a:Dot(restDir)).Unit
	local restNormal = restDir:Cross(restBend)

	local d = target - hipNow
	local len = math.clamp(d.Magnitude, math.abs(upper - lower) + 0.05, upper + lower - 0.001)
	local dir = d.Unit
	local pole = restBend + knock
	local bend = (pole - dir * pole:Dot(dir)).Unit
	local normal = dir:Cross(bend)
	local cosA = math.clamp((upper * upper + len * len - lower * lower) / (2 * upper * len), -1, 1)
	local kneeNow = hipNow + dir * (upper * cosA) + bend * (upper * math.sqrt(1 - cosA * cosA))
	local shinNow = hipNow + dir * len - kneeNow

	local function segment(from: Vector3, restSeg: Vector3, to: Vector3, seg: Vector3): CFrame
		return CFrame.new(to)
			* CFrame.fromMatrix(Vector3.zero, normal, seg.Unit)
			* CFrame.fromMatrix(Vector3.zero, restNormal, restSeg.Unit):Inverse()
			* CFrame.new(-from)
	end
	return segment(hip, a, hipNow, kneeNow - hipNow), segment(knee, b, kneeNow, shinNow), shinNow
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
	local executeT = Timeline.elapsed(monster)
	local executing = executeT ~= nil
	local stunned = not executing and isStunned(monster)
	if stunned or executing then
		running = false
	end
	execAmt += ((if executing then 1 else 0) - execAmt) * math.min(1, dt * (if executing then 14 else 6))
	local t = executeT or 0
	local rear = Timeline.ramp(t, Timeline.REAR, Timeline.BITE)
	local lunge = Timeline.ramp(t, Timeline.BITE, Timeline.BITE + 0.15)
	chaseAmt += ((if running then 1 else 0) - chaseAmt) * math.min(1, dt * (if running then CHASE_IN else CHASE_OUT))
	stunAmt += ((if stunned then 1 else 0) - stunAmt) * math.min(1, dt * (if stunned then STUN_IN else STUN_OUT))

	local targetMove = math.clamp(speed / MAX_SPEED_REF, 0, 1)
	if speed < 0.5 then
		targetMove = 0
	end
	targetMove *= (1 - stunAmt) * (1 - execAmt)
	moveAmt += (targetMove - moveAmt) * math.min(1, dt * SMOOTH)

	local targetLean = if moveAmt > 0.05 then lerp(LEAN_WALK, LEAN_CHASE, chaseAmt) else 0
	leanAmt += (targetLean - leanAmt) * math.min(1, dt * 5)

	local legged = #r.legs == 2
	if legged then
		local groundSpeed = math.min(speed, GAIT_MAX_SPEED)
		local moving = not stunned and not executing and groundSpeed > 0.5
		local targetGait = if moving then math.clamp(groundSpeed / GAIT_FULL_SPEED, 0, 1) else 0
		gaitAmt += (targetGait - gaitAmt) * math.min(1, dt * 10)
		runAmt += (math.clamp((groundSpeed - RUN_FROM) / (RUN_FULL - RUN_FROM), 0, 1) - runAmt) * math.min(1, dt * 6)
		if moving then
			local localVel = root.CFrame:VectorToObjectSpace(Vector3.new(velocity.X, 0, velocity.Z))
			local flat = Vector3.new(localVel.X, 0, localVel.Z)
			if flat.Magnitude > 0.5 then
				local blended = stepDir:Lerp(flat.Unit, math.min(1, dt * 8))
				stepDir = if blended.Magnitude > 0.1 then blended.Unit else flat.Unit
			end
			cycle = (cycle + dt * groundSpeed / lerp(WALK.stride, RUN.stride, runAmt)) % 1
		end
		phase = cycle * math.pi * 2 + math.pi / 2 -- arms swing against the legs
	else
		phase += dt * speed * STRIDE_PER_STUD * lerp(1, CHASE_STRIDE_MULT, chaseAmt)
	end
	local duty = lerp(WALK.duty, RUN.duty, runAmt)
	local swingAmt = if legged then gaitAmt * (1 - execAmt) else moveAmt

	-- whole-body motion ---------------------------------------------------------------------------
	local bob = math.abs(math.sin(phase)) * BOB * lerp(1, CHASE_BOB_MULT, chaseAmt) * moveAmt
	local roll = math.sin(phase) * ROCK * moveAmt
	if legged then
		-- walk: highest over the planted foot; run: highest while airborne. Weight rolls onto the planted foot.
		local step = math.cos(math.pi * 4 * (cycle - duty / 2))
		bob = step * lerp(WALK.bob, -RUN.bob, runAmt) * gaitAmt
			- lerp(IDLE_CROUCH, lerp(WALK.crouch, RUN.crouch, runAmt), gaitAmt)
			- STUN_CROUCH * stunAmt
		roll = math.cos(math.pi * 2 * (cycle - duty / 2)) * ROCK * 0.6 * gaitAmt * (1 - execAmt)
	end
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

	-- execution. keyT keeps its last value so the pose does not jump while execAmt fades out
	lastExecT = executeT or lastExecT
	local keyT = lastExecT
	if legged then
		pitch = lerp(pitch, math.rad(sampleExec(keyT, "pitch")), execAmt)
		bob = lerp(bob, -sampleExec(keyT, "crouch"), execAmt)
	else
		-- no legs to crouch with: lean in, rear back, snap forward about the feet
		pitch += (-math.rad(8) + math.rad(16) * rear * (1 - lunge) - math.rad(16) * lunge) * execAmt
	end

	local foot = r.skin:GetAttribute("FootOffset")
	local pivot = CFrame.new(0, -(typeof(foot) == "number" and foot or 0), 0) -- feet, in root space
	if legged then
		pivot = CFrame.new(r.hips)
	end
	local motion = pivot * CFrame.new(0, bob, 0) * CFrame.Angles(pitch, 0, roll) * pivot:Inverse()

	for _, motor in r.body do
		setTransform(motor, motion)
	end
	if not r.split then
		return
	end

	-- legs --------------------------------------------------------------------------------------------
	if legged then
		local sweep = duty * lerp(WALK.stride, RUN.stride, runAmt) -- floor covered by one planted foot
		local lift = lerp(WALK.lift, RUN.lift, runAmt)
		for _, leg in r.legs do
			local side = leg.thigh.side
			local hipNow = motion * leg.thigh.joint
			local u = (cycle + (if side > 0 then 0.5 else 0)) % 1
			local along, height
			if u < duty then
				along, height = sweep * (0.5 - u / duty), 0
			else
				local s = (u - duty) / (1 - duty)
				along, height = sweep * (s * s * (3 - 2 * s) - 0.5), lift * math.sin(math.pi * s)
			end
			local tip = leg.tip
			local middle = lerp(tip.Z, r.hips.Z + (motion * r.hips - r.hips).Z - STRIDE_FORWARD, gaitAmt)
			local target = Vector3.new(tip.X + side * STUN_STANCE * stunAmt, tip.Y, middle + side * EXEC_STANCE * execAmt)
				+ (stepDir * along + Vector3.new(0, height, 0)) * gaitAmt
			local knock = Vector3.new(-side * STUN_KNOCK_KNEES * stunAmt, 0, 0)

			local thighMotion, shinMotion, shin = solveLeg(leg, hipNow, target, knock)
			local rest = tip - leg.shin.joint
			local swungBack = math.atan2(shin.Z, -shin.Y) - math.atan2(rest.Z, -rest.Y)
			if swungBack > 0 then
				target += Vector3.new(0, CLAW_LIFT * math.sin(swungBack), 0)
				thighMotion, shinMotion = solveLeg(leg, hipNow, target, knock)
			end
			setTransform(leg.thigh.motor, thighMotion)
			setTransform(leg.shin.motor, shinMotion)
		end
	else
		-- half a leg (a part went missing): keep it on the body
		for _, name in { "LegL", "LegR", "ShinL", "ShinR" } do
			local limb = r.limbs[name]
			if limb then
				setTransform(limb.motor, motion)
			end
		end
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
			local hangSh = math.sin(phase + offset) * HANG_SWING * swingAmt
				+ math.sin(clock * 0.9 + seed) * HANG_SWAY * idle
			if legged then -- the walking crouch and lean lower the hands: carry them a bit higher so claws clear the floor
				hangSh += LEGGED_CARRY_SHOULDER * gaitAmt
			end
			local hangAbd = HANG_ABDUCT + math.sin(clock * 0.6 + seed) * math.rad(2) * idle
			local hangEl = HANG_ELBOW + math.max(0, -math.sin(phase + offset)) * math.rad(8) * swingAmt
				+ (if legged then LEGGED_CARRY_ELBOW * gaitAmt else 0)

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

			-- execution: keyframed; one hand a beat behind the other, forearms a beat behind the upper arms
			local shake = math.sin(clock * 37 + seed) * math.rad(2)
			local armT = keyT - (if side > 0 then 0 else 0.02) -- small lag, so the slam still closes symmetrically
			sh = lerp(sh, math.rad(sampleExec(armT, "sh")) + shake, execAmt)
			abd = lerp(abd, math.rad(sampleExec(armT, "abd")), execAmt)
			el = lerp(el, math.rad(sampleExec(armT - 0.04, "el")) + shake, execAmt)
			local yaw = math.rad(sampleExec(armT, "yaw")) * execAmt

			-- swing outward, pitch (positive = raise forward), then turn inward; all about the shoulder
			local shoulderRot = CFrame.Angles(0, side * yaw, 0) * CFrame.Angles(sh, 0, 0) * CFrame.Angles(0, 0, side * abd)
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
		headPitch += math.sin(phase * 2) * math.rad(3) * swingAmt
		if legged then
			headPitch += leanAmt * 0.7 * chaseAmt -- the torso folds over its hips: keep the face on the prey
		end
		local headYaw = math.sin(clock * 0.55) * math.rad(5) * idle * (1 - stunAmt)
			+ math.sin(clock * STUN_SHAKE_HZ * 1.1) * math.rad(3) * stunAmt
		-- execution: tilt one way, jerk to the other, head thrown back, then bite
		local tilt = math.rad(sampleExec(keyT, "tilt"))
		local twitch = math.sin(clock * 31) * math.rad(3)
		headPitch = lerp(headPitch, math.rad(sampleExec(keyT, "head")), execAmt)
		headYaw = lerp(headYaw, twitch * (1 - lunge), execAmt)
		setTransform(head.motor, motion * about(head.joint, CFrame.Angles(headPitch, headYaw, tilt * execAmt)))
	end
end)
