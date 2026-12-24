-- LootSystem: 역이 바뀔 때마다 그 역의 수집 아이템을 바닥에 뿌리고, 이전 역의 남은 아이템을 치운다.
--
-- 언제: 열차 속성 StationCount = N 이고 TrainState 가 "Arriving" 또는 "Boarding" 이 되면(= 열차가 역에 도착) N역을 한 번만 채운다. 1역부터 적용.
-- 몇 개: LootPlan.roll(N)  (연료통 항상 1~3개, 개당 25 / 배터리 0~3 / 동전 0~4 / 유리 1~4 / 섬광탄 0~1)
-- 어디에(우선순위):
--   1) Workspace.StationMap.LootSpawns 파트(속성 LootPool, SpawnChance) - 열차에서 MAX_TRAIN_DISTANCE 안에 있을 때
--   2) 현재 역 [Model](Workspace.Stations 안, 속성 StationCount == N)의 LootSpawn / SpawnPoint / FuelCanSpawn 파트
--   3) 같은 역 [Model]의 바닥처럼 보이는 큰 파트에서 임의 표본
--   4) 열차 주변 승강장 (마지막 보루)
-- 모든 후보 점은 위에서 아래로 Raycast 해서 "단단하고 평평한 바닥"에 놓고, 열차 영역/선로 구덩이/벽 근처는 버리며, 아이템끼리 최소 간격을 둔다.
-- 연료 워치독: Boarding 중 Fuel < 출발 최소치인데 연료통이 세계/가방/손 어디에도 없으면 열차 옆에 하나 다시 만든다 (출발 불능 방지).
-- 줍기는 PickupPromptServer 한 곳. 월드 픽업은 Workspace.SpawnedEntities 폴더 안의 Tool 이다.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")

local LootPlan = require(script.Parent:WaitForChild("LootPlan"))
local ItemFactory = require(script.Parent:WaitForChild("ItemFactory"))
local TRAIN = require(script.Parent:WaitForChild("WaitForTrain"))() :: Model

-- ───────── 조절 값 ─────────
local MAX_TRAIN_DISTANCE = 320 -- StationMap 스폰이 열차에서 이 거리 안이면 "현재 역"으로 본다 (맵 반경 ~270)
local ITEM_SPACING = 12 -- 아이템 사이 최소 간격 (후보가 모자라면 단계적으로 완화)
local SPACING_RELAX = { 1.0, 0.7, 0.45 }
local JITTER_RADIUS = 9 -- 스폰 파트 주변 무작위 퍼짐
local ATTEMPTS_PER_LEVEL = 25
local FLOOR_TOLERANCE = 2.0 -- 기준 높이에서 이만큼 벗어난 바닥은 벤치/구덩이로 보고 버린다
local RAY_DROP = 16
local WALL_CLEARANCE = 1.2 -- 벽/기둥에 이만큼 가까우면 버린다
local PIT_HALF_WIDTH = 13 -- 선로 중심 +-13 studs (구덩이 11 + 여유)는 금지
local TRAIN_MARGIN = Vector3.new(2.5, 30, 2.5)
local DEPART_FUEL_MIN = LootPlan.DEPART_FUEL_MIN

-- 아이템이 선호하는 LootPool (StationMapGenerator의 Coin/Battery/Rare/Common). 값이 클수록 그 풀 근처를 선호.
local POOL_PREFERENCE: { [string]: { [string]: number } } = {
	FuelCan = { Rare = 1.0, Common = 0.8, Coin = 0.5, Battery = 0.5 },
	Battery = { Battery = 1.0, Common = 0.7, Rare = 0.4, Coin = 0.5 },
	Coin = { Coin = 1.0, Common = 0.7, Rare = 0.4, Battery = 0.5 },
	GlassShard = { Common = 1.0, Coin = 0.7, Battery = 0.7, Rare = 0.4 },
	Flashbang = { Rare = 1.0, Common = 0.6, Coin = 0.3, Battery = 0.3 },
}
local DEFAULT_POOL_WEIGHT = 0.5

local WATCHDOG_INTERVAL = 4
local WATCHDOG_STRIKES = 2 -- 연속으로 "연료통 없음"이 이만큼이면 다시 만든다

local rng = Random.new()
local function rand(): number
	return rng:NextNumber()
end

type Anchor = { pos: Vector3, refY: number, pool: string?, chance: number, used: number }

local lastPopulatedStation = 0
local populating = false

-- ───────── 지오메트리 보조 ─────────

local function getStopFrame(): CFrame?
	local map = Workspace:FindFirstChild("StationMap")
	local props = map and map:FindFirstChild("LightingProps")
	local anchor = props and props:FindFirstChild("TrainStopAnchor")
	if anchor and anchor:IsA("BasePart") then
		local stop = anchor:GetAttribute("StopCFrame")
		if typeof(stop) == "CFrame" then
			return stop
		end
		return anchor.CFrame
	end
	return nil
end

local function getTrainPosition(): Vector3
	local primary = TRAIN.PrimaryPart or TRAIN:FindFirstChild("TrainBody", true)
	if primary and primary:IsA("BasePart") then
		return primary.Position
	end
	return TRAIN:GetPivot().Position
end

-- 열차 경계 상자는 배치 한 번당 한 번만 계산한다 (후보마다 GetBoundingBox를 부르면 낭비)
local trainBoxCF: CFrame? = nil
local trainBoxSize: Vector3? = nil

local function refreshTrainBox()
	local ok, cf, size = pcall(function()
		return TRAIN:GetBoundingBox()
	end)
	if ok then
		trainBoxCF = cf :: CFrame
		trainBoxSize = size :: Vector3
	end
end

local function isInsideTrainBox(pos: Vector3): boolean
	if not (trainBoxCF and trainBoxSize) then
		return false
	end
	local localPos = trainBoxCF:PointToObjectSpace(pos)
	local half = trainBoxSize * 0.5 + TRAIN_MARGIN
	return math.abs(localPos.X) <= half.X and math.abs(localPos.Y) <= half.Y and math.abs(localPos.Z) <= half.Z
end

local function isInTrackPit(pos: Vector3, stop: CFrame?): boolean
	if not stop then
		return false
	end
	-- 이 정차 기준이 현재 열차 근처일 때만 의미가 있다
	if (stop.Position - getTrainPosition()).Magnitude > MAX_TRAIN_DISTANCE then
		return false
	end
	return math.abs(stop:PointToObjectSpace(pos).Z) < PIT_HALF_WIDTH
end

local function makeRayParams(): RaycastParams
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	local ignore: { Instance } = { ItemFactory.getSpawnFolder(), TRAIN }
	local spawns = Workspace:FindFirstChild("StationMap")
	local lootFolder = spawns and spawns:FindFirstChild("LootSpawns")
	if lootFolder then
		table.insert(ignore, lootFolder)
	end
	for _, player in ipairs(Players:GetPlayers()) do
		if player.Character then
			table.insert(ignore, player.Character)
		end
	end
	for _, desc in ipairs(CollectionService:GetTagged("GlassTrap")) do
		table.insert(ignore, desc)
	end
	params.FilterDescendantsInstances = ignore
	params.IgnoreWater = true
	return params
end

-- (x, refY, z) 위에서 아래로 쏴서 refY 근처의 단단하고 평평한 바닥 점을 찾는다. 충돌 없는 투명 파트(트리거 등)는 통과한다.
local function findFloor(x: number, refY: number, z: number, params: RaycastParams): Vector3?
	local origin = Vector3.new(x, refY + 5, z)
	local filter = table.clone(params.FilterDescendantsInstances)
	local p = RaycastParams.new()
	p.FilterType = Enum.RaycastFilterType.Exclude
	p.IgnoreWater = true

	for _ = 1, 6 do
		p.FilterDescendantsInstances = filter
		local result = Workspace:Raycast(origin, Vector3.new(0, -RAY_DROP, 0), p)
		if not result then
			return nil
		end
		local inst = result.Instance
		if not inst.CanCollide then
			table.insert(filter, inst)
		else
			if result.Normal.Y < 0.85 then
				return nil
			end
			if math.abs(result.Position.Y - refY) > FLOOR_TOLERANCE then
				return nil
			end
			return result.Position
		end
	end
	return nil
end

-- 벽/기둥에 너무 붙어 있으면 false
local DIRS = {
	Vector3.new(1, 0, 0),
	Vector3.new(-1, 0, 0),
	Vector3.new(0, 0, 1),
	Vector3.new(0, 0, -1),
}
local function hasClearance(floorPos: Vector3, params: RaycastParams): boolean
	local from = floorPos + Vector3.new(0, 1.6, 0)
	for _, dir in ipairs(DIRS) do
		local hit = Workspace:Raycast(from, dir * WALL_CLEARANCE, params)
		if hit and hit.Instance.CanCollide then
			return false
		end
	end
	return true
end

-- ───────── 후보 앵커 수집 ─────────

local function collectStationModel(stationNumber: number): Model?
	local container = Workspace:FindFirstChild("Stations") or Workspace
	for _, child in ipairs(container:GetChildren()) do
		if child:IsA("Model") and tonumber(child:GetAttribute("StationCount")) == stationNumber then
			return child
		end
	end
	return nil
end

local function anchorFromPart(part: BasePart): Anchor
	local chance = part:GetAttribute("SpawnChance")
	local pool = part:GetAttribute("LootPool")
	return {
		pos = part.Position,
		refY = part.Position.Y,
		pool = typeof(pool) == "string" and pool or nil,
		chance = typeof(chance) == "number" and chance or 1,
		used = 0,
	}
end

local function gatherAnchors(stationNumber: number): ({ Anchor }, string)
	local anchors: { Anchor } = {}
	local trainPos = getTrainPosition()

	-- 1) StationMap.LootSpawns
	local map = Workspace:FindFirstChild("StationMap")
	local lootFolder = map and map:FindFirstChild("LootSpawns")
	if lootFolder then
		for _, part in ipairs(lootFolder:GetChildren()) do
			if part:IsA("BasePart") and (part.Position - trainPos).Magnitude <= MAX_TRAIN_DISTANCE then
				table.insert(anchors, anchorFromPart(part))
			end
		end
	end
	if #anchors > 0 then
		return anchors, "StationMap.LootSpawns"
	end

	-- 2) 현재 역 모델의 스폰 파트 / 3) 바닥 표본
	local station = collectStationModel(stationNumber)
	if station then
		local floors: { BasePart } = {}
		for _, desc in ipairs(station:GetDescendants()) do
			if desc:IsA("BasePart") then
				if desc.Name == "LootSpawn" or desc.Name == "SpawnPoint" or desc.Name == "FuelCanSpawn" then
					table.insert(anchors, anchorFromPart(desc))
				elseif desc.Anchored and desc.CanCollide and desc.Size.X >= 8 and desc.Size.Z >= 8 and desc.Size.Y <= 4 then
					table.insert(floors, desc)
				end
			end
		end
		if #anchors > 0 then
			return anchors, "StationModel.SpawnPoints"
		end
		-- 큰 바닥 파트마다 표본 몇 개
		for _, floor in ipairs(floors) do
			local samples = math.clamp(math.floor(floor.Size.X * floor.Size.Z / 600) + 1, 1, 6)
			for _ = 1, samples do
				local lx = (rand() - 0.5) * math.max(1, floor.Size.X - 4)
				local lz = (rand() - 0.5) * math.max(1, floor.Size.Z - 4)
				local world = floor.CFrame:PointToWorldSpace(Vector3.new(lx, floor.Size.Y * 0.5, lz))
				table.insert(anchors, { pos = world, refY = world.Y, pool = nil, chance = 1, used = 0 })
			end
		end
		if #anchors > 0 then
			return anchors, "StationModel.Floors"
		end
	end

	-- 4) 열차 주변 승강장 (링 표본)
	local floorY = trainPos.Y + 0.4
	for _ = 1, 24 do
		local angle = rand() * math.pi * 2
		local radius = 14 + rand() * 50
		table.insert(anchors, {
			pos = Vector3.new(trainPos.X + math.cos(angle) * radius, floorY, trainPos.Z + math.sin(angle) * radius),
			refY = floorY,
			pool = nil,
			chance = 1,
			used = 0,
		})
	end
	return anchors, "TrainRing"
end

-- ───────── 배치 ─────────

local function pickAnchor(itemType: string, anchors: { Anchor }, useChance: boolean): Anchor?
	local pref = POOL_PREFERENCE[itemType] or {}
	local total = 0
	local weights: { number } = {}
	for i, a in ipairs(anchors) do
		local w = (a.pool and pref[a.pool]) or DEFAULT_POOL_WEIGHT
		w = w / (1 + a.used * 1.5)
		if useChance then
			w = w * a.chance
		end
		weights[i] = w
		total += w
	end
	if total <= 0 then
		return nil
	end
	local roll = rand() * total
	local acc = 0
	for i, a in ipairs(anchors) do
		acc += weights[i]
		if roll <= acc then
			return a
		end
	end
	return anchors[#anchors]
end

local function farEnough(pos: Vector3, placed: { Vector3 }, spacing: number): boolean
	for _, other in ipairs(placed) do
		if (pos - other).Magnitude < spacing then
			return false
		end
	end
	return true
end

-- 아이템 하나가 놓일 바닥 점을 찾는다. 못 찾으면 nil.
local function findSpot(itemType: string, anchors: { Anchor }, placed: { Vector3 }, params: RaycastParams, stop: CFrame?): Vector3?
	for _, relax in ipairs(SPACING_RELAX) do
		local spacing = ITEM_SPACING * relax
		for attempt = 1, ATTEMPTS_PER_LEVEL do
			local anchor = pickAnchor(itemType, anchors, relax == 1.0 and attempt <= ATTEMPTS_PER_LEVEL // 2)
			if not anchor then
				break
			end
			-- 첫 시도는 스폰 파트 바로 위, 이후는 주변 무작위
			local angle = rand() * math.pi * 2
			local radius = (attempt == 1 and anchor.used == 0) and 0 or (1 + rand() * JITTER_RADIUS)
			local x = anchor.pos.X + math.cos(angle) * radius
			local z = anchor.pos.Z + math.sin(angle) * radius

			local floorPos = findFloor(x, anchor.refY, z, params)
			if
				floorPos
				and farEnough(floorPos, placed, spacing)
				and not isInsideTrainBox(floorPos)
				and not isInTrackPit(floorPos, stop)
				and hasClearance(floorPos, params)
			then
				anchor.used += 1
				return floorPos
			end
		end
	end
	return nil
end

local function clearPreviousLoot()
	local folder = ItemFactory.getSpawnFolder()
	for _, child in ipairs(folder:GetChildren()) do
		-- 플레이어가 들고 있는 Tool은 폴더 밖(Backpack/Character)에 있으므로 여기엔 월드 픽업만 있다
		child:Destroy()
	end
end

local function populateStation(stationNumber: number)
	clearPreviousLoot()
	refreshTrainBox()

	local folder = ItemFactory.getSpawnFolder()
	local counts = LootPlan.roll(stationNumber, rand)
	local anchors, source = gatherAnchors(stationNumber)
	local params = makeRayParams()
	local stop = getStopFrame()
	local placed: { Vector3 } = {}
	local spawned: { [string]: number } = {}

	-- 연료통을 가장 먼저 놓아야 자리가 남아 있다 (필수), 그다음 희귀한 것 순
	local order = { "FuelCan", "Flashbang", "Battery", "Coin", "GlassShard" }
	for _, itemType in ipairs(order) do
		local count = counts[itemType] or 0
		for _ = 1, count do
			local spot = findSpot(itemType, anchors, placed, params, stop)
			if not spot and itemType == "FuelCan" then
				-- 필수 아이템: 간격/클리어런스 검사 없이라도 스폰 파트 위(바닥 가정)에 놓는다
				local anchor = anchors[math.random(1, #anchors)]
				spot = Vector3.new(anchor.pos.X, anchor.refY, anchor.pos.Z)
				warn(("[LootSystem] %d역 연료통 바닥을 못 찾아 스폰 파트 위치에 놓습니다."):format(stationNumber))
			end
			if spot then
				table.insert(placed, spot)
				local yaw = rand() * math.pi * 2
				ItemFactory.makeWorldPickup(itemType, ItemFactory.restCFrame(itemType, spot, yaw), {
					Parent = folder,
					Station = stationNumber,
					Quantity = 1,
					FuelAmount = LootPlan.fuelAmountFor(stationNumber),
				})
				spawned[itemType] = (spawned[itemType] or 0) + 1
			end
		end
	end

	print(
		("[LootSystem] %d역 아이템 배치 (%s): 연료통 %d, 배터리 %d, 동전 %d, 유리 %d, 섬광탄 %d"):format(
			stationNumber,
			source,
			spawned.FuelCan or 0,
			spawned.Battery or 0,
			spawned.Coin or 0,
			spawned.GlassShard or 0,
			spawned.Flashbang or 0
		)
	)
end

-- ───────── 역 도착 감지 ─────────

local function checkStation()
	if populating then
		return
	end
	local n = tonumber(TRAIN:GetAttribute("StationCount")) or 0
	local state = TRAIN:GetAttribute("TrainState")
	if n < 1 or n <= lastPopulatedStation then
		return
	end
	if state ~= "Arriving" and state ~= "Boarding" then
		return
	end

	populating = true
	lastPopulatedStation = n
	local ok, err = pcall(populateStation, n)
	if not ok then
		warn(("[LootSystem] %d역 배치 중 오류: %s"):format(n, tostring(err)))
	end
	populating = false
end

TRAIN:GetAttributeChangedSignal("StationCount"):Connect(checkStation)
TRAIN:GetAttributeChangedSignal("TrainState"):Connect(checkStation)
task.defer(checkStation)
task.spawn(function()
	while true do
		task.wait(2)
		checkStation() -- 속성 신호를 놓쳤을 때의 보험
	end
end)

-- ───────── 연료 워치독 ─────────

-- 연료통이 "실제로 구할 수 있는 상태"인가. 죽은/탈락한 플레이어의 가방, 맵 밖으로 떨어진 연료통은 세지 않는다.
local MAX_CAN_DISTANCE = 400
local MIN_CAN_Y = -50

local function isPlayerActive(player: Player?): boolean
	if not player or player:GetAttribute("Eliminated") == true then
		return false
	end
	local character = player.Character
	if character then
		local humanoid = character:FindFirstChildOfClass("Humanoid")
		if not humanoid or humanoid.Health <= 0 then
			return false
		end
	end
	return true
end

local function isFuelCanObtainable(tool: Instance): boolean
	if not tool:IsA("Tool") or not tool.Parent then
		return false
	end
	local handle = tool:FindFirstChild("Handle")
	if not (handle and handle:IsA("BasePart")) then
		return false
	end

	local parent = tool.Parent
	if parent:IsA("Backpack") then
		return isPlayerActive(parent.Parent :: Player?)
	end
	if parent:IsA("Model") and parent:FindFirstChildOfClass("Humanoid") then
		return isPlayerActive(Players:GetPlayerFromCharacter(parent))
	end
	if not tool:IsDescendantOf(Workspace) then
		return false
	end
	return handle.Position.Y > MIN_CAN_Y and (handle.Position - getTrainPosition()).Magnitude <= MAX_CAN_DISTANCE
end

local function countFuelCans(): number
	local count = 0
	for _, tool in ipairs(CollectionService:GetTagged("Item_FuelCan")) do
		if isFuelCanObtainable(tool) then
			count += 1
		end
	end
	return count
end

local function findRescueSpot(): Vector3?
	refreshTrainBox()
	local params = makeRayParams()
	local stop = getStopFrame()
	local trainPos = getTrainPosition()
	local spot: Vector3? = nil

	-- 승강장 쪽(StopCFrame +Z)의 열차 문 앞 바닥
	if stop and (stop.Position - trainPos).Magnitude <= MAX_TRAIN_DISTANCE then
		for _ = 1, 12 do
			local world = stop:PointToWorldSpace(Vector3.new((rand() - 0.5) * 20, 0, 15 + rand() * 6))
			local floorPos = findFloor(world.X, world.Y, world.Z, params)
			if floorPos then
				spot = floorPos
				break
			end
		end
	end
	-- 앵커가 없으면 열차 주변 링에서
	if not spot then
		for _ = 1, 40 do
			local angle = rand() * math.pi * 2
			local radius = 12 + rand() * 20
			local x = trainPos.X + math.cos(angle) * radius
			local z = trainPos.Z + math.sin(angle) * radius
			local floorPos = findFloor(x, trainPos.Y + 0.4, z, params)
			if floorPos and not isInsideTrainBox(floorPos) then
				spot = floorPos
				break
			end
		end
	end
	return spot
end

local function spawnRescueFuel()
	local spot = findRescueSpot()
	if not spot then
		return
	end

	local station = tonumber(TRAIN:GetAttribute("StationCount")) or lastPopulatedStation
	ItemFactory.makeWorldPickup("FuelCan", ItemFactory.restCFrame("FuelCan", spot, rand() * math.pi * 2), {
		Parent = ItemFactory.getSpawnFolder(),
		Station = station,
		FuelAmount = LootPlan.fuelAmountFor(station),
	})
	print(("[LootSystem] 연료 워치독: 연료통이 없어 열차 근처에 하나를 다시 만들었습니다 (%.0f, %.0f, %.0f)"):format(spot.X, spot.Y, spot.Z))
end

task.spawn(function()
	local strikes = 0
	while true do
		task.wait(WATCHDOG_INTERVAL)
		local fuel = tonumber(TRAIN:GetAttribute("Fuel")) or 0
		if TRAIN:GetAttribute("TrainState") == "Boarding" and fuel < DEPART_FUEL_MIN and not populating then
			if countFuelCans() == 0 then
				strikes += 1
				if strikes >= WATCHDOG_STRIKES then
					strikes = 0
					local ok, err = pcall(spawnRescueFuel)
					if not ok then
						warn("[LootSystem] 워치독 오류: " .. tostring(err))
					end
				end
			else
				strikes = 0
			end
		else
			strikes = 0
		end
	end
end)

-- ───────── 죽은 플레이어의 연료통 회수 ─────────
-- 플레이어가 죽으면 가진 연료통을 시체 옆 월드로 내놓는다 (탈락자의 가방에 갇혀 열차가 영원히 출발 못 하는 것 방지).
-- 다른 아이템은 건드리지 않는다. 월드 픽업 경로(ItemFactory.placeInWorld + PickupPromptServer)를 그대로 쓴다.

local function dropFuelCansOf(player: Player, character: Model)
	local cans: { Tool } = {}
	local backpack = player:FindFirstChildOfClass("Backpack")
	for _, container in ipairs({ character :: Instance, backpack }) do
		if container then
			for _, child in ipairs(container:GetChildren()) do
				if child:IsA("Tool") and child:GetAttribute("ItemType") == "FuelCan" then
					table.insert(cans, child)
				end
			end
		end
	end
	if #cans == 0 then
		return
	end

	refreshTrainBox()
	local root = character:FindFirstChild("HumanoidRootPart")
	-- 열차 바닥도 "바닥"으로 쳐야 열차 안에서 죽었을 때 선로 구덩이로 빠지지 않는다 -> 열차를 제외하지 않는 별도 필터
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { character, ItemFactory.getSpawnFolder() }
	for _, tool in ipairs(cans) do
		local spot: Vector3? = nil
		if root and root:IsA("BasePart") and root.Position.Y > MIN_CAN_Y then
			local result = Workspace:Raycast(root.Position + Vector3.new(0, 2, 0), Vector3.new(0, -14, 0), params)
			if result and result.Instance.CanCollide and result.Normal.Y > 0.5 then
				local angle = rand() * math.pi * 2
				local offset = Vector3.new(math.cos(angle), 0, math.sin(angle)) * (1 + rand() * 1.5)
				local base = result.Position + offset
				-- 옆으로 밀었을 때 바닥이 있는지 다시 확인, 없으면 시체 바로 아래
				local again = Workspace:Raycast(base + Vector3.new(0, 3, 0), Vector3.new(0, -8, 0), params)
				spot = (again and again.Instance.CanCollide and math.abs(again.Position.Y - result.Position.Y) < 1.5) and again.Position or result.Position
			end
		end
		if not spot or (spot - getTrainPosition()).Magnitude > MAX_CAN_DISTANCE then
			spot = findRescueSpot() -- 맵 밖/바닥 없음: 열차 옆 승강장으로
		end
		if spot then
			tool:SetAttribute("DropCooldownUntil", nil)
			ItemFactory.placeInWorld(tool, ItemFactory.restCFrame("FuelCan", spot, rand() * math.pi * 2), true)
			tool.Parent = Workspace -- SpawnedEntities 밖: 다음 역 청소로 지워지지 않는다
		else
			warn("[LootSystem] 죽은 플레이어의 연료통을 놓을 바닥을 찾지 못했습니다.")
			ItemFactory.makeWorldPickup("FuelCan", CFrame.new(getTrainPosition() + Vector3.new(0, 4, 0)), {
				Parent = Workspace,
				FuelAmount = tonumber(tool:GetAttribute("FuelAmount")) or LootPlan.FUEL_AMOUNT,
				Anchored = false,
			})
			tool:Destroy()
		end
	end
end

local function hookPlayerDeath(player: Player)
	local function onCharacter(character: Model)
		local humanoid = character:WaitForChild("Humanoid", 10)
		if humanoid and humanoid:IsA("Humanoid") then
			humanoid.Died:Connect(function()
				local ok, err = pcall(dropFuelCansOf, player, character)
				if not ok then
					warn("[LootSystem] 연료통 회수 오류: " .. tostring(err))
				end
			end)
		end
	end
	player.CharacterAdded:Connect(onCharacter)
	if player.Character then
		task.spawn(onCharacter, player.Character)
	end
end

Players.PlayerAdded:Connect(hookPlayerDeath)
for _, player in ipairs(Players:GetPlayers()) do
	hookPlayerDeath(player)
end
