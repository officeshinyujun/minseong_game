-- MonsterSpawnGate: decides WHEN and WHERE the BlindMonster exists.
--
--   * Stations before MIN_STATION: the monster is parked far below the map (Dormant = true,
--     root anchored). MonsterBrain, MonsterCatchServer and the other monster scripts skip it.
--   * When the train arrives at a station >= MIN_STATION the monster is put down far from the
--     train (a station SpawnPoint, else a ring around the train), released, and given a grace
--     period (GraceUntil) in which it neither hears nor sees anyone, then its hearing fades in
--     (ActivatedAt, read by MonsterBrain). So it never finds the player the moment the doors open.
--   * When the train leaves for the next station it is parked again (old stations get destroyed).
--
-- Model attributes written here: Dormant (bool), ActivatedAt, GraceUntil (both Workspace server time).

local Workspace = game:GetService("Workspace")
local Players = game:GetService("Players")

local MONSTER_NAME = "BlindMonster"
local MIN_STATION = 2 -- same value as TrainStateMachine.MIN_MONSTER_STATION
local PARK_POSITION = Vector3.new(0, -200, 0) -- above FallenPartsDestroyHeight (-500)
local GRACE_BASE = 50 -- seconds of blindness/deafness on the first monster station
local GRACE_MIN = 20
local GRACE_STEP = 5 -- less grace per later station
local MIN_DIST_FROM_TRAIN = 70
local POLL = 0.25

local activatedFor: number? = nil

local function findMonster(): (Model?, Humanoid?, BasePart?)
	local model = Workspace:FindFirstChild(MONSTER_NAME)
	if not (model and model:IsA("Model")) then
		return nil, nil, nil
	end
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	local root = model:FindFirstChild("HumanoidRootPart") or model.PrimaryPart
	if humanoid and root and root:IsA("BasePart") then
		return model, humanoid, root
	end
	return nil, nil, nil
end

local function park(model: Model, root: BasePart)
	model:SetAttribute("Dormant", true)
	root.Anchored = true
	root.AssemblyLinearVelocity = Vector3.zero
	root.AssemblyAngularVelocity = Vector3.zero
	model:PivotTo(CFrame.new(PARK_POSITION))
	activatedFor = nil
end

local function characters(): { Instance }
	local list = {}
	for _, player in Players:GetPlayers() do
		if player.Character then
			table.insert(list, player.Character)
		end
	end
	return list
end

-- y of the floor under (x, z), looking down from a little above refY; nil when nothing is there
local function floorAt(x: number, z: number, refY: number, ignore: { Instance }): number?
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = ignore
	params.IgnoreWater = true
	local hit = Workspace:Raycast(Vector3.new(x, refY + 6, z), Vector3.new(0, -60, 0), params)
	if hit and math.abs(hit.Position.Y - refY) <= 14 then
		return hit.Position.Y
	end
	return nil
end

local function findStationModel(count: number): Model?
	local container = Workspace:FindFirstChild("Stations") or Workspace
	for _, child in container:GetChildren() do
		if child:IsA("Model") and tonumber(child:GetAttribute("StationCount")) == count then
			return child
		end
	end
	return nil
end

-- Returns a floor position far from the train, or nil.
local function pickSpawn(count: number, train: Model, ignore: { Instance }): Vector3?
	local trainCF = train:GetPivot()
	local trainPos = trainCF.Position
	local station = findStationModel(count)

	local candidates: { Vector3 } = {}
	if station then
		for _, desc in station:GetDescendants() do
			if desc:IsA("BasePart") and (desc.Name == "SpawnPoint" or desc.Name == "MonsterSpawn") then
				table.insert(candidates, desc.Position)
			end
		end
	end
	local best, bestDist = nil, -1
	for _, pos in candidates do
		local y = floorAt(pos.X, pos.Z, pos.Y, ignore)
		local dist = (Vector3.new(pos.X, 0, pos.Z) - Vector3.new(trainPos.X, 0, trainPos.Z)).Magnitude
		if y and dist > bestDist then
			best, bestDist = Vector3.new(pos.X, y, pos.Z), dist
		end
	end
	if best and bestDist >= MIN_DIST_FROM_TRAIN then
		return best
	end

	-- no usable SpawnPoint far enough: look for floor on a ring around the train, farthest first
	local rings = { 130, 110, 90, 75 }
	for _, radius in rings do
		local start = math.random() * math.pi * 2
		for i = 0, 11 do
			local a = start + i * math.pi / 6
			local x, z = trainPos.X + math.cos(a) * radius, trainPos.Z + math.sin(a) * radius
			local y = floorAt(x, z, trainPos.Y, ignore)
			if y then
				return Vector3.new(x, y, z)
			end
		end
	end
	return best
end

local function activate(model: Model, humanoid: Humanoid, root: BasePart, train: Model, count: number)
	local ignore = { model, train, table.unpack(characters()) }
	local floor = pickSpawn(count, train, ignore)
	if not floor then
		return -- nowhere safe to stand yet; try again next poll
	end
	local grace = math.max(GRACE_MIN, GRACE_BASE - (count - MIN_STATION) * GRACE_STEP)
	local now = Workspace:GetServerTimeNow()

	root.AssemblyLinearVelocity = Vector3.zero
	root.AssemblyAngularVelocity = Vector3.zero
	model:PivotTo(CFrame.new(floor + Vector3.new(0, humanoid.HipHeight + root.Size.Y / 2 + 1, 0)))
	root.Anchored = false
	pcall(root.SetNetworkOwner, root, nil)
	model:SetAttribute("ActivatedAt", now)
	model:SetAttribute("GraceUntil", now + grace)
	model:SetAttribute("Dormant", false)
	activatedFor = count
end

task.spawn(function()
	while true do
		local model, humanoid, root = findMonster()
		if model and humanoid and root then
			local train = Workspace:FindFirstChild("SubwayTrain")
			local count = train and tonumber(train:GetAttribute("StationCount")) or 0
			local state = train and train:GetAttribute("TrainState")
			local atStation = state == "Arriving" or state == "Boarding"
			local dormant = model:GetAttribute("Dormant") == true

			if not train or count < MIN_STATION or state == "InTunnel" then
				if not dormant or not root.Anchored then
					park(model, root)
				end
			elseif atStation and activatedFor ~= count and train:IsA("Model") then
				activate(model, humanoid, root, train, count)
			end
		end
		task.wait(POLL)
	end
end)
