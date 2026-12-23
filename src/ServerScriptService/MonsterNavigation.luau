-- MonsterNavigation: wall-aware movement for MonsterBrain (PathfindingService + local avoidance).
-- Works on the brain's controller table `ctl`; only stepMove/steer results are ever fed to
-- Humanoid:MoveTo by the brain, so there is exactly one walker per monster. Every path request
-- bumps ctl.pathId; results of older requests are discarded.

local PathfindingService = game:GetService("PathfindingService")
local Workspace = game:GetService("Workspace")

local Nav = {}

Nav.AGENT_PARAMS = { AgentRadius = 2.5, AgentHeight = 6, AgentCanJump = false }
local PATH_MIN_INTERVAL = 0.5 -- seconds between path computations per monster
local WAYPOINT_REACHED = 2
local ARRIVE_RADIUS = 3.5
local STUCK_WINDOW = 1.2 -- seconds; less than STUCK_MIN_PROGRESS studs moved = stuck
local STUCK_MIN_PROGRESS = 0.8
local MAX_STUCK = 3 -- consecutive stuck checks before giving up
local FEELER_LENGTH = 4
local FEELER_ANGLE = math.rad(35)
local STEER_ANGLE = math.rad(60)
local KNEE_HEIGHT = 1
local RING_RADII = { 5, 10 } -- fallback goals around an unreachable target
local RING_SAMPLES = 6
local WALL_SEARCH_RANGE = 14
local WALL_STANDOFF = 3
local TRANSPARENT_SKIP = 0.9 -- parts at least this transparent block neither sound nor sight

function Nav.flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

function Nav.flatDist(a: Vector3, b: Vector3): number
	return Nav.flat(a - b).Magnitude
end

function Nav.rotateY(v: Vector3, angle: number): Vector3
	return CFrame.Angles(0, angle, 0):VectorToWorldSpace(v)
end

function Nav.makeParams(exclude)
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = exclude
	params.RespectCanCollide = true
	return params
end

-- Number of solid, visible parts between two points (stops counting at cap).
function Nav.countBlockers(from: Vector3, to: Vector3, exclude, cap: number): number
	local list = table.clone(exclude)
	local params = Nav.makeParams(list)
	local count = 0
	for _ = 1, cap + 4 do
		local dir = to - from
		if dir.Magnitude < 0.05 then
			break
		end
		local hit = Workspace:Raycast(from, dir, params)
		if not hit then
			break
		end
		if hit.Instance.Transparency < TRANSPARENT_SKIP then
			count += 1
			if count >= cap then
				break
			end
		end
		table.insert(list, hit.Instance)
		params.FilterDescendantsInstances = list
		from = hit.Position
	end
	return count
end

function Nav.resetProgress(ctl)
	ctl.progressAt, ctl.progressPos = os.clock(), ctl.root.Position
end

-- nil while the window is still open, otherwise true when the monster barely moved.
function Nav.progressStuck(ctl, now: number): boolean?
	if now - ctl.progressAt < STUCK_WINDOW then
		return nil
	end
	local moved = Nav.flatDist(ctl.root.Position, ctl.progressPos)
	Nav.resetProgress(ctl)
	return moved < STUCK_MIN_PROGRESS
end

-- Drops the current route and makes any in-flight path computation stale.
function Nav.cancel(ctl)
	ctl.pathId += 1
	ctl.waypoints, ctl.needRepath, ctl.pathFailed = nil, false, false
	if ctl.blockedConn then
		ctl.blockedConn:Disconnect()
		ctl.blockedConn = nil
	end
	Nav.resetProgress(ctl)
end

-- Local avoidance: if a wall is right ahead, aim at an angle toward the freer side.
function Nav.steer(ctl, target: Vector3): Vector3
	local pos = ctl.root.Position
	local offset = Nav.flat(target - pos)
	local dist = offset.Magnitude
	if dist < 0.5 then
		return target
	end
	local dir = offset / dist
	-- Root-height ray plus a knee-height ray (~KNEE_HEIGHT above the floor) for low obstacles.
	local floor = Workspace:Raycast(pos, Vector3.new(0, -8, 0), ctl.moveParams)
	local knee = floor and Vector3.new(pos.X, floor.Position.Y + KNEE_HEIGHT, pos.Z)
	local function feel(d: Vector3, len: number): number?
		local hit = Workspace:Raycast(pos, d * len, ctl.moveParams)
		local low = knee and Workspace:Raycast(knee, d * len, ctl.moveParams)
		if hit and low then
			return math.min(hit.Distance, low.Distance)
		end
		return (hit and hit.Distance) or (low and low.Distance)
	end
	if not feel(dir, math.min(FEELER_LENGTH, dist)) then
		return target
	end
	local left = feel(Nav.rotateY(dir, FEELER_ANGLE), FEELER_LENGTH) or math.huge
	local right = feel(Nav.rotateY(dir, -FEELER_ANGLE), FEELER_LENGTH) or math.huge
	local side = if left >= right then 1 else -1
	return pos + Nav.rotateY(dir, side * STEER_ANGLE) * 3
end

local function groundAt(pos: Vector3, params): Vector3?
	local hit = Workspace:Raycast(pos + Vector3.new(0, 4, 0), Vector3.new(0, -14, 0), params)
	return hit and (hit.Position + Vector3.new(0, 1, 0))
end

local function computePath(from: Vector3, goal: Vector3)
	local path = PathfindingService:CreatePath(Nav.AGENT_PARAMS)
	local ok = pcall(function()
		path:ComputeAsync(from, goal)
	end)
	if ok and path.Status == Enum.PathStatus.Success then
		local points = {}
		for _, wp in path:GetWaypoints() do
			table.insert(points, wp.Position)
		end
		return points, path
	end
	return nil, nil
end

local function requestPath(ctl, goal: Vector3, allowRing: boolean)
	ctl.pathId += 1
	local id = ctl.pathId
	ctl.lastPathAt = os.clock()
	ctl.pathFailed = false
	ctl.pathInFlight = true
	local from, params = ctl.root.Position, ctl.moveParams
	local function compute()
		local points, path = computePath(from, goal)
		if points or not allowRing then
			return points, path, false
		end
		-- Goal unreachable (inside/behind geometry): try nearby reachable points instead.
		for _, radius in RING_RADII do
			for i = 1, RING_SAMPLES do
				if id ~= ctl.pathId then
					return nil, nil, false
				end
				local a = i / RING_SAMPLES * math.pi * 2
				local candidate = groundAt(goal + Vector3.new(math.cos(a) * radius, 0, math.sin(a) * radius), params)
				if candidate then
					points, path = computePath(from, candidate)
					if points then
						return points, path, true
					end
				end
			end
		end
		return nil, nil, false
	end
	task.spawn(function()
		local points, path, usedRing = compute()
		ctl.pathInFlight = false -- a coalesced request (needRepath) may start on the next tick
		if id ~= ctl.pathId or not ctl.alive then
			return
		end
		if ctl.blockedConn then
			ctl.blockedConn:Disconnect()
			ctl.blockedConn = nil
		end
		if not points then
			ctl.waypoints, ctl.pathFailed = nil, true
			return
		end
		if usedRing and ctl.goal == goal then
			ctl.goal = points[#points]
		end
		ctl.waypoints, ctl.wpIndex, ctl.wpDeadline = points, math.min(2, #points), nil
		Nav.resetProgress(ctl)
		ctl.blockedConn = path.Blocked:Connect(function(blockedIndex: number)
			if id == ctl.pathId and blockedIndex >= ctl.wpIndex then
				ctl.needRepath = true
			end
		end)
	end)
end

-- Follows ctl.waypoints toward ctl.goal (set ctl.needRepath after changing the goal).
-- Only one ComputeAsync runs per monster; while it runs, needRepath waits and the next
-- request uses whatever ctl.goal is latest by then. Returns "moving" | "waiting" | "arrived" | "failed".
function Nav.stepMove(ctl, now: number): string
	if ctl.needRepath and not ctl.pathInFlight and now - ctl.lastPathAt >= PATH_MIN_INTERVAL then
		ctl.needRepath = false
		requestPath(ctl, ctl.goal, ctl.allowRing)
	end
	local pending = ctl.needRepath or ctl.pathInFlight
	local points = ctl.waypoints
	if not points then
		Nav.resetProgress(ctl)
		return if ctl.pathFailed and not pending then "failed" else "waiting"
	end
	local pos = ctl.root.Position
	if Nav.flatDist(pos, ctl.goal) <= ARRIVE_RADIUS and math.abs(pos.Y - ctl.goal.Y) < Nav.AGENT_PARAMS.AgentHeight then
		return "arrived"
	end
	while points[ctl.wpIndex] and Nav.flatDist(pos, points[ctl.wpIndex]) <= WAYPOINT_REACHED do
		ctl.wpIndex += 1
		ctl.wpDeadline = nil
	end
	local wp = points[ctl.wpIndex]
	if not wp then
		return if pending then "waiting" else "arrived" -- old route ran out, newer one coming
	end
	if not ctl.wpDeadline then
		ctl.wpDeadline = now + Nav.flatDist(pos, wp) / math.max(ctl.humanoid.WalkSpeed, 1) * 2 + 1.5
	end
	local stuck = Nav.progressStuck(ctl, now)
	if stuck == false then
		ctl.stuckCount = 0
	end
	if stuck or now > ctl.wpDeadline then
		ctl.stuckCount += 1
		ctl.log("stuck", ctl.stuckCount)
		if ctl.stuckCount > MAX_STUCK then
			ctl.waypoints = nil
			return "failed"
		end
		ctl.wpDeadline, ctl.needRepath = nil, true
	end
	ctl.humanoid:MoveTo(Nav.steer(ctl, wp))
	return "moving"
end

-- Nearest wall within WALL_SEARCH_RANGE: a standing spot in front of it and the outward normal.
function Nav.findWallSpot(ctl)
	local origin = ctl.root.Position
	local best = nil
	for i = 0, 7 do
		local dir = Nav.rotateY(Vector3.new(0, 0, -1), i * math.pi / 4)
		local hit = Workspace:Raycast(origin, dir * WALL_SEARCH_RANGE, ctl.moveParams)
		if hit and math.abs(hit.Normal.Y) < 0.3 and (not best or hit.Distance < best.Distance) then
			best = hit
		end
	end
	if not best then
		return nil
	end
	local normal = Nav.flat(best.Normal).Unit
	local spot = best.Position + normal * WALL_STANDOFF
	return { pos = Vector3.new(spot.X, origin.Y, spot.Z), face = normal }
end

return Nav
