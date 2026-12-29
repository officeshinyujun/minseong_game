-- MonsterBrain: the ONLY script that moves or rotates the monster ("BlindMonster" or "Monster").
--
-- States
--   IDLE        Stand still. On entry it walks once (bounded by WALL_DRIFT_TIMEOUT) to the
--               nearest wall and faces the room, then only turns slowly now and then.
--   INVESTIGATE Path to where a sound was heard (a guess that gets less exact with distance).
--               A louder/closer sound re-targets. Gives up after INVESTIGATE_TIMEOUT.
--   LOOK_AROUND On arrival: stands and sweeps left/right while listening. Any new audible
--               sound interrupts it. Afterwards -> IDLE.
--   CHASE       MonsterDetectionServer Alerted + TargetUserId, its own line of sight, or a
--               heard player SHOUT (ShoutId/ShoutPos/ShoutUserId/ShoutRadius attrs from the voice
--               script). Attacks within ATTACK_DISTANCE. Lost target -> INVESTIGATE last known spot.
--   EXECUTING   Model attr ExecutingUntil (MonsterCatchServer) is in the future: stands still facing
--               ExecutePos, hears nothing. When it ends -> IDLE.
--   STUNNED     Model attr StunnedUntil (Workspace server time, written by the flashbang script)
--               is in the future: stands still, deaf and blind (noises, shouts and coin lures
--               arriving during the stun are discarded, not queued). When it ends -> INVESTIGATE
--               the spot where it was stunned (never snaps to a player).
--
-- Hearing is computed here every SENSE_INTERVAL from each player's velocity (the client-set
-- IsSprinting/IsCrouching attributes do not replicate, they are only honoured if they ever do),
-- plus NoiseEvent(pos, radius) and the NoisePos/NoiseId coin lure from CoinConsumeServer.
-- Walking speed is a fixed per-state constant (STATE_SPEED), it does NOT scale with the station:
-- chase is only just above the player's sprint (15); escalation lives in hearing radius etc.
-- Model attr IsRunning (bool) is true while INVESTIGATE/CHASE actually moves (for MonsterAnimate).
--
-- MonsterSpawnGate drives three model attributes that this script obeys:
--   Dormant (true)  parked, does nothing at all (first station / while the train is in the tunnel)
--   GraceUntil      Workspace server time; before it the monster hears and sees nothing
--   ActivatedAt     server time of release; hearing fades in over HEARING_RAMP_SECONDS afterwards
-- Players inside the train (character attribute InTrain, TrainSafeZone) do not exist for the monster.
-- Killing is done by MonsterCatchServer (touch = instant death), not here.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Nav = require(script.Parent:WaitForChild("MonsterNavigation"))
local flat, flatDist, countBlockers = Nav.flat, Nav.flatDist, Nav.countBlockers

local DEBUG = false
local MONSTER_NAMES = { BlindMonster = true, Monster = true }
local TICK = 0.1
local SENSE_INTERVAL = 0.2

-- Hearing (radii in studs)
local LOUD_CROUCH = 8
local LOUD_WALK = 18
local LOUD_SPRINT = 42
local LOUD_JUMP = 50
local SPEED_SILENT = 1.0 -- horizontal speed below this = standing still = silent
local SPEED_CROUCH_MAX = 7.0 -- player speeds: crouch 4.5 / walk 10 / sprint 15
local SPEED_WALK_MAX = 12.5
local AIRBORNE_SPEED_Y = 8 -- vertical speed above this = jumping / landing
local WALL_MUFFLE = 0.6 -- every wall between sound and monster multiplies the radius by this
local MAX_MUFFLE_WALLS = 3
local HEARING_REFERENCE = 55 -- HearingRadius attribute value that means x1.0 hearing
local MAX_HEARING_MULT = 2.5
local UNCERTAINTY_PER_STUD = 0.12 -- far sounds are searched near, not exactly at, the source
local MAX_UNCERTAINTY = 10
local INTENSITY_DECAY = 0.12 -- per second; how fast the current sound loses priority
local LOST_TARGET_PRIORITY = 0.6
local RETARGET_MIN_SHIFT = 4
local MAX_QUEUED_SOUNDS = 16

-- Sight / chase / attack (attack matches the old MonsterChaseAI)
local SIGHT_RANGE = 14
local SIGHT_DOT = 0.6
local PROXIMITY_RANGE = 5
local CHASE_LOSE_TIME = 2.5 -- default; MonsterEscalationServer overrides via model attr LoseTargetTime
local SHOUT_TRACK_TIME = 4 -- after identifying a shouter it knows where they are for this long
local ATTACK_DISTANCE = 2.6 -- stops this close to its prey; MonsterCatchServer kills on contact
local HEARING_RAMP_SECONDS = 70 -- after the grace period hearing grows from RAMP_START to full
local HEARING_RAMP_START = 0.4

-- Movement
-- player speeds: walk 10 / crouch 4.5 / sprint 15
local CHASE_SPEED = 16 -- ~player sprint + 1 (tunable)
local INVESTIGATE_SPEED = 15 -- runs to a heard sound (~player sprint, tunable)
local IDLE_SPEED = 7
local STATE_SPEED = { IDLE = IDLE_SPEED, INVESTIGATE = INVESTIGATE_SPEED, LOOK_AROUND = 0, CHASE = CHASE_SPEED, STUNNED = 0 }
local RUN_MIN_SPEED = 3 -- horizontal velocity above this counts as moving for IsRunning
local RUN_HOLD = 0.4 -- IsRunning stays true this long after the last movement (no flicker at corners)
local STUN_INVESTIGATE_INTENSITY = 0.6
local ARRIVE_LOOK_DISTANCE = 12 -- path gave up this close to the goal: still look around
local INVESTIGATE_TIMEOUT = 15

-- Look around / idle
local LOOK_DURATION = 5
local LOOK_SWEEP = math.rad(70)
local LOOK_PERIOD = 2.5
local IDLE_TURN_MIN, IDLE_TURN_MAX = 5, 9
local IDLE_TURN_ANGLE = math.rad(45)
local WALL_DRIFT_TIMEOUT = 5
local TURN_RESPONSIVENESS = 10
local TURN_MAX_ANGULAR_SPEED = 3

local controllers = {}

local function log(ctl, ...)
	if DEBUG then
		print("[MonsterBrain]", ctl.model.Name, ...)
	end
end

local function yawOf(look: Vector3): number
	return math.atan2(-look.X, -look.Z)
end

local function livingPlayers()
	local alive, characters = {}, {}
	for _, player in Players:GetPlayers() do
		local char = player.Character
		if char then
			table.insert(characters, char)
			local humanoid = char:FindFirstChildOfClass("Humanoid")
			local root = char:FindFirstChild("HumanoidRootPart")
			if humanoid and root and root:IsA("BasePart") and humanoid.Health > 0 and char:GetAttribute("InTrain") ~= true then
				table.insert(alive, { player = player, char = char, humanoid = humanoid, root = root })
			end
		end
	end
	return alive, characters
end

local function flagged(p, attr: string): boolean
	return p.char:GetAttribute(attr) == true or p.player:GetAttribute(attr) == true
end

-- Jump/land only counts when the Humanoid is Jumping or the player was airborne in two
-- consecutive samples, so stepping off a small ledge (one sample) is not a radius-50 noise.
local function loudnessOf(ctl, p): number
	local vel = p.root.AssemblyLinearVelocity
	local airborne = math.abs(vel.Y) > AIRBORNE_SPEED_Y
	local wasAirborne = ctl.airborne[p.player]
	ctl.airborne[p.player] = airborne
	if airborne and (wasAirborne or p.humanoid:GetState() == Enum.HumanoidStateType.Jumping) then
		return LOUD_JUMP
	end
	local speed = flat(vel).Magnitude
	if speed < SPEED_SILENT then
		return 0
	end
	if speed <= SPEED_CROUCH_MAX or flagged(p, "IsCrouching") then
		return LOUD_CROUCH
	end
	if speed > SPEED_WALK_MAX or flagged(p, "IsSprinting") then
		return LOUD_SPRINT
	end
	return LOUD_WALK
end

local function setState(ctl, state: string, why: string)
	log(ctl, ctl.state or "-", "->", state, "(" .. why .. ")")
	ctl.state = state
	ctl.stateAt = os.clock()
	ctl.model:SetAttribute("BrainState", state)
end

local function faceYaw(ctl, yaw: number)
	ctl.align.CFrame = CFrame.Angles(0, yaw, 0)
end

-- AutoRotate (Humanoid faces its walk direction) and AlignOrientation never run together.
local function setTurning(ctl, on: boolean)
	if on and not ctl.align.Enabled then
		faceYaw(ctl, yawOf(ctl.root.CFrame.LookVector))
	end
	ctl.humanoid.AutoRotate = not on
	ctl.align.Enabled = on
end

-- Stops walking and cancels any route (in-flight path results become stale).
local function stop(ctl)
	Nav.cancel(ctl)
	ctl.drift = nil
	ctl.humanoid:MoveTo(ctl.root.Position)
end

local function settle(ctl, face: Vector3?)
	ctl.drift = nil
	ctl.humanoid:MoveTo(ctl.root.Position)
	setTurning(ctl, true)
	ctl.homeYaw = yawOf(face or ctl.root.CFrame.LookVector)
	faceYaw(ctl, ctl.homeYaw)
end

local function enterIdle(ctl, why: string)
	setState(ctl, "IDLE", why)
	stop(ctl)
	setTurning(ctl, false)
	ctl.nextTurnAt = os.clock() + IDLE_TURN_MIN + math.random() * (IDLE_TURN_MAX - IDLE_TURN_MIN)
	local spot = Nav.findWallSpot(ctl)
	if spot and flatDist(spot.pos, ctl.root.Position) > 1.2 then
		ctl.drift, ctl.driftDeadline = spot, os.clock() + WALL_DRIFT_TIMEOUT
	else
		settle(ctl, spot and spot.face)
	end
end

local function enterLook(ctl, why: string)
	setState(ctl, "LOOK_AROUND", why)
	stop(ctl)
	setTurning(ctl, true)
	ctl.lookBaseYaw = yawOf(ctl.root.CFrame.LookVector)
end

local function beginInvestigate(ctl, src: Vector3, guess: Vector3, intensity: number, why: string)
	if ctl.state ~= "INVESTIGATE" then
		setState(ctl, "INVESTIGATE", why)
		stop(ctl)
		setTurning(ctl, false)
	else
		log(ctl, "re-target", why)
		ctl.waypoints, ctl.pathFailed = nil, false -- drop the old route; a running compute finishes first
	end
	ctl.soundSrc, ctl.soundIntensity, ctl.soundAt = src, intensity, os.clock()
	ctl.goal, ctl.allowRing, ctl.needRepath, ctl.stuckCount = guess, true, true, 0
	ctl.investigateUntil = os.clock() + INVESTIGATE_TIMEOUT
end

local function considerSound(ctl, src: Vector3, guess: Vector3, intensity: number, why: string)
	if ctl.state == "INVESTIGATE" then
		local current = ctl.soundIntensity - (os.clock() - ctl.soundAt) * INTENSITY_DECAY
		if intensity < current then
			return
		end
		if flatDist(src, ctl.soundSrc) < RETARGET_MIN_SHIFT then
			ctl.soundIntensity, ctl.soundAt = intensity, os.clock()
			return
		end
	end
	beginInvestigate(ctl, src, guess, intensity, why)
end

local function beginChase(ctl, p, why: string)
	if ctl.state ~= "CHASE" then
		setState(ctl, "CHASE", why)
		stop(ctl)
		setTurning(ctl, false)
		ctl.forcePathUntil, ctl.goal = 0, p.root.Position
	end
	ctl.targetUserId, ctl.lastSeenAt, ctl.lastKnown = p.player.UserId, os.clock(), p.root.Position
end

local function guessPosition(ctl, src: Vector3, dist: number, walls: number): Vector3
	local spread = math.min(MAX_UNCERTAINTY, dist * UNCERTAINTY_PER_STUD * (1 + 0.5 * walls))
	local a, r = math.random() * math.pi * 2, spread * math.sqrt(math.random())
	if r < 0.5 then
		return src
	end
	local offset = Vector3.new(math.cos(a) * r, 0, math.sin(a) * r)
	local hit = Workspace:Raycast(src, offset, ctl.moveParams) -- keep the guess on this side of walls
	if hit then
		return src + offset.Unit * math.max(0, hit.Distance - Nav.AGENT_PARAMS.AgentRadius)
	end
	return src + offset
end

-- Returns intensity (0..1] and a guessed position, or nil when inaudible.
local function hear(ctl, src: Vector3, radius: number, forced: boolean)
	local dist = (src - ctl.root.Position).Magnitude
	if forced then
		return 1, guessPosition(ctl, src, dist, 0)
	end
	local effective = radius * ctl.hearingMult
	if radius <= 0 or dist > effective then
		return nil
	end
	local walls = countBlockers(src, ctl.root.Position, ctl.exclude, MAX_MUFFLE_WALLS)
	effective *= WALL_MUFFLE ^ walls
	if dist > effective then
		return nil
	end
	return 1 - dist / effective, guessPosition(ctl, src, dist, walls)
end

local function canSee(ctl, p): boolean
	local toTarget = p.root.Position - ctl.root.Position
	local dist = toTarget.Magnitude
	if dist > SIGHT_RANGE then
		return false
	end
	if dist > PROXIMITY_RANGE and ctl.root.CFrame.LookVector:Dot(toTarget.Unit) < SIGHT_DOT then
		return false
	end
	return countBlockers(ctl.root.Position, p.root.Position, ctl.exclude, 1) == 0
end

local function sense(ctl, now: number)
	local players, characters = livingPlayers()
	ctl.exclude = { ctl.model, table.unpack(characters) }
	ctl.moveParams = Nav.makeParams(ctl.exclude)
	local hearingRadius = ctl.model:GetAttribute("HearingRadius")
	ctl.hearingMult = if typeof(hearingRadius) == "number"
		then math.clamp(hearingRadius / HEARING_REFERENCE, 0.5, MAX_HEARING_MULT)
		else 1

	-- grace period after MonsterSpawnGate released it: deaf and blind; then hearing fades in
	local serverNow = Workspace:GetServerTimeNow()
	local graceUntil = ctl.model:GetAttribute("GraceUntil")
	local activatedAt = ctl.model:GetAttribute("ActivatedAt")
	-- a new shout is consumed even during the grace period (then it is simply ignored)
	local shoutPos, shoutUserId, shoutRadius = nil, nil, nil
	local shoutId = ctl.model:GetAttribute("ShoutId")
	if shoutId ~= ctl.lastShoutId then
		ctl.lastShoutId = shoutId
		shoutPos, shoutUserId, shoutRadius =
			ctl.model:GetAttribute("ShoutPos"), ctl.model:GetAttribute("ShoutUserId"), ctl.model:GetAttribute("ShoutRadius")
	end
	if typeof(graceUntil) == "number" and serverNow < graceUntil then
		table.clear(ctl.sounds)
		return
	end
	if typeof(graceUntil) == "number" and typeof(activatedAt) == "number" then
		local ramp = math.clamp((serverNow - graceUntil) / HEARING_RAMP_SECONDS, 0, 1)
		ctl.hearingMult *= HEARING_RAMP_START + (1 - HEARING_RAMP_START) * ramp
	end

	-- shout: if it is audible (same muffling model as footsteps) the monster identifies the shouter
	if typeof(shoutPos) == "Vector3" and typeof(shoutUserId) == "number" and typeof(shoutRadius) == "number" then
		for _, p in players do -- `players` already excludes dead and InTrain players
			if p.player.UserId == shoutUserId and hear(ctl, shoutPos, shoutRadius, false) then
				if ctl.state ~= "CHASE" or ctl.targetUserId == shoutUserId then
					beginChase(ctl, p, "shout")
					ctl.shoutTrackUntil = now + SHOUT_TRACK_TIME
				end
				break
			end
		end
	end

	local alerted = ctl.model:GetAttribute("Alerted") == true
	local detectedId = ctl.model:GetAttribute("TargetUserId")
	local seen, seenDist = nil, math.huge
	for _, p in players do
		local spotted = (alerted and p.player.UserId == detectedId) or canSee(ctl, p)
			or (ctl.state == "CHASE" and p.player.UserId == ctl.targetUserId and now < ctl.shoutTrackUntil)
		local dist = (p.root.Position - ctl.root.Position).Magnitude
		if spotted and ctl.state == "CHASE" and p.player.UserId == ctl.targetUserId then
			ctl.lastSeenAt, ctl.lastKnown = now, p.root.Position
		elseif spotted and dist < seenDist then
			seen, seenDist = p, dist
		end
	end
	if ctl.state == "CHASE" or seen then
		if seen and ctl.state ~= "CHASE" then
			beginChase(ctl, seen, if alerted then "detection" else "sight")
		end
		table.clear(ctl.sounds)
		return
	end

	local bestI, bestSrc, bestGuess, bestWhy = 0, nil, nil, nil
	local function offer(src, radius, forced, why)
		local intensity, guess = hear(ctl, src, radius, forced)
		if intensity and intensity > bestI then
			bestI, bestSrc, bestGuess, bestWhy = intensity, src, guess, why
		end
	end
	for _, p in players do
		offer(p.root.Position, loudnessOf(ctl, p), false, "steps:" .. p.player.Name)
	end
	for _, s in ctl.sounds do
		offer(s.pos, s.radius, false, "noise event")
	end
	table.clear(ctl.sounds)
	local noiseId = ctl.model:GetAttribute("NoiseId")
	if noiseId ~= ctl.lastNoiseId then
		ctl.lastNoiseId = noiseId
		local pos, expireAt = ctl.model:GetAttribute("NoisePos"), ctl.model:GetAttribute("NoiseExpireAt")
		if typeof(pos) == "Vector3" and typeof(expireAt) == "number" and Workspace:GetServerTimeNow() < expireAt then
			offer(pos, 0, true, "coin lure")
		end
	end
	if bestSrc then
		considerSound(ctl, bestSrc, bestGuess, bestI, bestWhy)
	end
end

local STATE_STEP = {}

function STATE_STEP.IDLE(ctl, now: number)
	if ctl.drift then
		if flatDist(ctl.root.Position, ctl.drift.pos) < 1.2 or now > ctl.driftDeadline then
			settle(ctl, ctl.drift.face)
		else
			ctl.humanoid:MoveTo(Nav.steer(ctl, ctl.drift.pos))
		end
	elseif now >= ctl.nextTurnAt then
		ctl.nextTurnAt = now + IDLE_TURN_MIN + math.random() * (IDLE_TURN_MAX - IDLE_TURN_MIN)
		faceYaw(ctl, ctl.homeYaw + (math.random() * 2 - 1) * IDLE_TURN_ANGLE)
	end
end

function STATE_STEP.INVESTIGATE(ctl, now: number)
	local result = Nav.stepMove(ctl, now)
	if result == "arrived" then
		enterLook(ctl, "arrived")
	elseif result == "failed" then
		if flatDist(ctl.root.Position, ctl.goal) <= ARRIVE_LOOK_DISTANCE then
			enterLook(ctl, "stopped near goal") -- e.g. a thrown coin it cannot quite reach
		else
			enterIdle(ctl, "no path")
		end
	elseif now > ctl.investigateUntil then
		enterLook(ctl, "timeout")
	end
end

function STATE_STEP.LOOK_AROUND(ctl, now: number)
	local t = now - ctl.stateAt
	faceYaw(ctl, ctl.lookBaseYaw + LOOK_SWEEP * math.sin(t / LOOK_PERIOD * math.pi * 2))
	if t >= LOOK_DURATION then
		enterIdle(ctl, "look done")
	end
end

function STATE_STEP.STUNNED() end -- handled in step()

local function loseTime(ctl): number
	local v = ctl.model:GetAttribute("LoseTargetTime")
	return if typeof(v) == "number" then math.clamp(v, 1, 6) else CHASE_LOSE_TIME
end

function STATE_STEP.CHASE(ctl, now: number)
	local player = Players:GetPlayerByUserId(ctl.targetUserId)
	local char = player and player.Character
	local humanoid = char and char:FindFirstChildOfClass("Humanoid")
	local root = char and char:FindFirstChild("HumanoidRootPart")
	if
		not (humanoid and root and humanoid.Health > 0)
		or char:GetAttribute("InTrain") == true
		or now - ctl.lastSeenAt > loseTime(ctl)
	then
		beginInvestigate(ctl, ctl.lastKnown, ctl.lastKnown, LOST_TARGET_PRIORITY, "lost target")
		return
	end
	local myPos, targetPos = ctl.root.Position, root.Position
	if (targetPos - myPos).Magnitude <= ATTACK_DISTANCE then
		ctl.humanoid:MoveTo(myPos)
		Nav.resetProgress(ctl)
		return
	end
	local direct = now >= ctl.forcePathUntil
		and math.abs(targetPos.Y - myPos.Y) < 5
		and countBlockers(myPos, targetPos, ctl.exclude, 1) == 0
	if direct then
		ctl.waypoints, ctl.needRepath = nil, false
		if Nav.progressStuck(ctl, now) then
			ctl.forcePathUntil = now + 2 -- grinding on a corner: use the pathfinder for a while
		end
		ctl.humanoid:MoveTo(Nav.steer(ctl, targetPos))
		return
	end
	if not ctl.waypoints or flatDist(targetPos, ctl.goal) > 3 then
		ctl.goal, ctl.allowRing, ctl.needRepath = targetPos, false, true
	end
	local result = Nav.stepMove(ctl, now)
	if result == "arrived" or result == "failed" then
		-- route used up or no path: drop it and ask again (throttled, one compute at a time)
		ctl.waypoints, ctl.pathFailed, ctl.stuckCount, ctl.needRepath = nil, false, 0, true
	end
	if result ~= "moving" then
		-- no usable route right now: head straight at the target, feelers steer around walls
		ctl.humanoid:MoveTo(Nav.steer(ctl, targetPos))
	end
end

local function setupBody(ctl)
	local root = ctl.root
	local attachment = root:FindFirstChild("MonsterBrainAttachment")
	if not attachment then
		attachment = Instance.new("Attachment")
		attachment.Name = "MonsterBrainAttachment"
		attachment.Parent = root
	end
	local align = root:FindFirstChild("MonsterBrainAlign")
	if not align then
		align = Instance.new("AlignOrientation")
		align.Name = "MonsterBrainAlign"
	end
	align.Mode = Enum.OrientationAlignmentMode.OneAttachment
	align.Attachment0 = attachment
	align.RigidityEnabled = false
	align.Responsiveness = TURN_RESPONSIVENESS
	align.MaxTorque = math.huge
	align.MaxAngularVelocity = TURN_MAX_ANGULAR_SPEED
	align.Enabled = false
	align.Parent = root
	ctl.align = align
	if root.Anchored then
		warn("[MonsterBrain] " .. ctl.model:GetFullName() .. " root is Anchored; it cannot walk")
	else
		pcall(root.SetNetworkOwner, root, nil)
	end
end

-- Re-resolves Humanoid/root if they were replaced (respawn). Returns true when usable.
local function refreshParts(ctl): boolean
	local humanoid, root = ctl.humanoid, ctl.root
	if not (humanoid and humanoid.Parent == ctl.model and root and root:IsDescendantOf(ctl.model)) then
		humanoid = ctl.model:FindFirstChildOfClass("Humanoid")
		root = ctl.model:FindFirstChild("HumanoidRootPart") or ctl.model.PrimaryPart
		if not (humanoid and root and root:IsA("BasePart")) then
			return false
		end
		ctl.humanoid, ctl.root, ctl.ready = humanoid, root, false
		setupBody(ctl)
	end
	return humanoid.Health > 0
end

local function setRunning(ctl, on: boolean)
	if ctl.model:GetAttribute("IsRunning") ~= on then
		ctl.model:SetAttribute("IsRunning", on)
	end
end

local function step(ctl, dt: number)
	if not refreshParts(ctl) then
		ctl.ready = false
		return
	end
	if ctl.model:GetAttribute("Dormant") == true then
		ctl.ready = false -- on release it starts over in IDLE
		ctl.lastShoutId = ctl.model:GetAttribute("ShoutId") -- shouts made while parked are not replayed
		return
	end
	local now = os.clock()
	if not ctl.ready then
		ctl.ready, ctl.senseAcc = true, SENSE_INTERVAL
		enterIdle(ctl, "ready")
	end

	-- execution (MonsterCatchServer): stand still facing the victim, hear nothing
	local executingUntil = ctl.model:GetAttribute("ExecutingUntil")
	if typeof(executingUntil) == "number" and Workspace:GetServerTimeNow() < executingUntil then
		if not ctl.executing then
			ctl.executing = true
			stop(ctl)
			setTurning(ctl, false)
			local victim = ctl.model:GetAttribute("ExecutePos")
			if typeof(victim) == "Vector3" then
				local pos = ctl.root.Position
				local look = Vector3.new(victim.X, pos.Y, victim.Z)
				if (look - pos).Magnitude > 0.1 then
					ctl.root.CFrame = CFrame.lookAt(pos, look)
				end
			end
			ctl.root.AssemblyLinearVelocity = Vector3.zero
		end
		table.clear(ctl.sounds)
		ctl.lastShoutId = ctl.model:GetAttribute("ShoutId")
		ctl.lastNoiseId = ctl.model:GetAttribute("NoiseId")
		ctl.humanoid.WalkSpeed = 0
		setRunning(ctl, false)
		return
	elseif ctl.executing then
		ctl.executing = false
		enterIdle(ctl, "execution done")
	end

	-- stun (flashbang): stand still, deaf and blind until StunnedUntil, then go look at the stun spot
	local stunnedUntil = ctl.model:GetAttribute("StunnedUntil")
	if typeof(stunnedUntil) == "number" and Workspace:GetServerTimeNow() < stunnedUntil then
		if ctl.state ~= "STUNNED" then
			ctl.stunPos = ctl.root.Position
			setState(ctl, "STUNNED", "flashbang")
			stop(ctl)
			setTurning(ctl, false)
		end
		table.clear(ctl.sounds)
		ctl.lastShoutId = ctl.model:GetAttribute("ShoutId") -- nothing heard while stunned is replayed
		ctl.lastNoiseId = ctl.model:GetAttribute("NoiseId")
		if ctl.humanoid.WalkSpeed ~= 0 then
			ctl.humanoid.WalkSpeed = 0
		end
		setRunning(ctl, false)
		return
	elseif ctl.state == "STUNNED" then
		local spot = ctl.stunPos or ctl.root.Position
		ctl.stunPos = nil
		beginInvestigate(ctl, spot, spot, STUN_INVESTIGATE_INTENSITY, "stun ended")
	end

	local speed = STATE_SPEED[ctl.state]
	if math.abs(ctl.humanoid.WalkSpeed - speed) > 0.01 then
		ctl.humanoid.WalkSpeed = speed
	end
	if ctl.state == "INVESTIGATE" or ctl.state == "CHASE" then
		if flat(ctl.root.AssemblyLinearVelocity).Magnitude > RUN_MIN_SPEED then
			ctl.runUntil = now + RUN_HOLD
		end
		setRunning(ctl, now < ctl.runUntil)
	else
		setRunning(ctl, false)
	end
	ctl.senseAcc += dt
	if ctl.senseAcc >= SENSE_INTERVAL then
		ctl.senseAcc = 0
		sense(ctl, now)
	end
	STATE_STEP[ctl.state](ctl, now)
end

local function run(ctl)
	local lastError = nil
	while ctl.alive and ctl.model:IsDescendantOf(Workspace) do
		local ok, err = pcall(step, ctl, task.wait(TICK))
		if not ok and err ~= lastError then
			lastError = err
			warn("[MonsterBrain] " .. tostring(err))
		end
	end
	ctl.alive = false
	ctl.pathId += 1
	if ctl.blockedConn then
		ctl.blockedConn:Disconnect()
	end
	controllers[ctl.model] = nil
	log(ctl, "stopped")
end

local function register(inst: Instance)
	if not (inst:IsA("Model") and MONSTER_NAMES[inst.Name]) or controllers[inst] then
		return
	end
	if Players:GetPlayerFromCharacter(inst) then
		return -- a player whose name happens to be "Monster"
	end
	local ctl = {
		model = inst, alive = true, ready = false, state = "IDLE", stateAt = 0,
		sounds = {}, exclude = { inst }, moveParams = Nav.makeParams({ inst }), hearingMult = 1,
		pathId = 0, lastPathAt = 0, stuckCount = 0, wpIndex = 1, progressAt = 0,
		lastSeenAt = 0, forcePathUntil = 0, senseAcc = 0, shoutTrackUntil = 0, runUntil = 0,
		lastShoutId = inst:GetAttribute("ShoutId"),
		lastNoiseId = inst:GetAttribute("NoiseId"),
		airborne = setmetatable({}, { __mode = "k" }), -- [Player] = airborne last sample
	}
	ctl.log = function(...)
		log(ctl, ...)
	end
	controllers[inst] = ctl
	task.spawn(run, ctl)
end

for _, inst in Workspace:GetDescendants() do
	register(inst)
end
Workspace.DescendantAdded:Connect(function(inst)
	if inst:IsA("Model") and MONSTER_NAMES[inst.Name] then
		task.defer(register, inst)
	end
end)

task.spawn(function()
	local noiseEvent = ReplicatedStorage:WaitForChild("NoiseEvent")
	if not noiseEvent:IsA("BindableEvent") then
		warn("[MonsterBrain] ReplicatedStorage.NoiseEvent is not a BindableEvent")
		return
	end
	noiseEvent.Event:Connect(function(pos, radius)
		if typeof(pos) ~= "Vector3" or typeof(radius) ~= "number" then
			return
		end
		for _, ctl in controllers do
			if #ctl.sounds < MAX_QUEUED_SOUNDS then
				table.insert(ctl.sounds, { pos = pos, radius = radius })
			end
		end
	end)
end)
