local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local TRAIN_MODEL = require(script.Parent:WaitForChild("WaitForTrain"))() :: Model
local TRAIN_PRIMARY = (TRAIN_MODEL.PrimaryPart or TRAIN_MODEL:WaitForChild("TrainBody")) :: BasePart
local CABIN_ZONE = TRAIN_MODEL:FindFirstChild("CabinZone", true) :: BasePart?
local TRAIN_SPAWN = TRAIN_MODEL:FindFirstChild("TrainSpawn", true) :: BasePart?
local DOORS_FOLDER = TRAIN_MODEL:WaitForChild("Doors") :: Folder
local ANNOUNCE_SOUND = TRAIN_MODEL:FindFirstChild("AnnounceSound") :: Sound?

local STATION_TEMPLATES = ServerStorage:WaitForChild("StationTemplates") :: Folder
local STATIONS_FOLDER = Workspace:FindFirstChild("Stations") :: Folder?
local TRAIN_STATUS_EVENT = ReplicatedStorage:WaitForChild("TrainStatusEvent") :: RemoteEvent

local StationPopulatorModule = script.Parent:FindFirstChild("StationPopulator")
local StationPopulator = StationPopulatorModule and require(StationPopulatorModule :: ModuleScript) or nil

local TrainState = {
	Boarding = "Boarding",
	ClosingDoors = "Closing",
	InTunnel = "InTunnel",
	Arriving = "Arriving",
}

local BOARDING_TIME = 300 -- 5분 (300초)
local MIN_BOARDING_TIME = 240 -- 역 진행 시에도 최소 4분 유지
local DOOR_OPEN_OFFSET = 3.2
local DOOR_TWEEN_TIME = 1.05
local DOOR_TWEEN_INFO = TweenInfo.new(DOOR_TWEEN_TIME, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut)
local INITIAL_APPROACH_TIME = 6.0 -- 시작 지점 -> 1역 진입 시간
local TUNNEL_TRAVEL_TIME = 8.0
local STATION_SPACING = 320
local MIN_MONSTER_STATION = 2 -- 2번째 역부터 괴물 스폰

-- "local": 열차 자체 앞머리(LookVector) 기준, "world": 월드 좌표계 기준
local MOVE_SPACE = "world"
local MOVE_DIRECTION = Vector3.new(0, 0, -1)

-- 연료 설정
local MAX_FUEL = 100
local FUEL_REQUIRED_TO_DEPART = 20
local FUEL_COST_PER_DEPART = 20
local FUEL_RETRY_INTERVAL = 3.0

-- 문 밖 승객 감지 및 탑승 유지 설정 (CabinZone [Part] 기준)
local CABIN_MARGIN = Vector3.new(0.25, 1.0, 0.25)
local CARRY_MARGIN = Vector3.new(1.2, 2.0, 1.2)
local OUTSIDE_WAIT_INTERVAL = 2.5
local OUTSIDE_MAX_HOLD_TIME = 15.0

-- 승강장(출구) 쪽 문만 열린다. 문 이름이 아니라 위치로 고른다: 문이 열차 로컬 어느 쪽(±X) 벽에 있는지 보고,
-- 그 벽이 승강장 안쪽(맵 +Z, TrainStopAnchor의 StopCFrame.ZVector) 방향이면 출구 쪽이다. 선로 쪽 문은 닫힌 채로 둔다.
-- 앵커를 못 찾으면 예전 가정(열차 로컬 -X = LeftDoor_*)을 쓴다.
local EXIT_DOOR_PREFIX = "LeftDoor"
-- 반대쪽 문이 열리면 이 값을 -1 / 1 로 고정한다 (-1 = 열차 로컬 왼쪽 벽, 1 = 오른쪽 벽). nil이면 자동 판정.
local EXIT_SIDE_OVERRIDE: number? = nil

type DoorSpec = {
	part: BasePart,
	closedLocalCF: CFrame,
	openSign: number, -- -1: -Z 방향, 1: +Z 방향
	isExit: boolean, -- true인 문만 열린다 (animateDoors가 열 때마다 다시 계산)
	localSide: number, -- 열차 로컬 X 부호 (-1 왼쪽 벽, 1 오른쪽 벽)
}

local doorSpecs: { DoorSpec } = {}
local activeDoorTweens: { [BasePart]: Tween } = {}
local doorSequenceToken = 0

local function ensureTrainPrimary(): BasePart
	if TRAIN_MODEL.PrimaryPart and TRAIN_MODEL.PrimaryPart:IsA("BasePart") then
		TRAIN_PRIMARY = TRAIN_MODEL.PrimaryPart
		return TRAIN_PRIMARY
	end
	if TRAIN_PRIMARY and TRAIN_PRIMARY.Parent then
		return TRAIN_PRIMARY
	end
	local body = TRAIN_MODEL:FindFirstChild("TrainBody", true)
	if body and body:IsA("BasePart") then
		TRAIN_PRIMARY = body
		TRAIN_MODEL.PrimaryPart = body
		return body
	end
	return TRAIN_PRIMARY
end

local TRAIN_ORIGIN_CF = ensureTrainPrimary().CFrame

local function getMoveUnitVector(): Vector3
	if MOVE_DIRECTION.Magnitude > 0 then
		return MOVE_DIRECTION.Unit
	end
	return Vector3.new(0, 0, -1)
end

local function getStationTargetCFrame(stationNumber: number): CFrame
	local offset = getMoveUnitVector() * (stationNumber * STATION_SPACING)
	if MOVE_SPACE == "local" then
		return TRAIN_ORIGIN_CF * CFrame.new(offset)
	end
	return CFrame.fromMatrix(
		TRAIN_ORIGIN_CF.Position + offset,
		TRAIN_ORIGIN_CF.XVector,
		TRAIN_ORIGIN_CF.YVector,
		TRAIN_ORIGIN_CF.ZVector
	)
end

local function getDoorOpenSign(part: BasePart): number
	local name = part.Name
	if name:sub(-1) == "A" then
		return -1
	elseif name:sub(-1) == "B" then
		return 1
	end
	return part.Name:lower():find("left") and -1 or 1
end

local function rebuildDoorSpecs()
	table.clear(doorSpecs)
	local primary = ensureTrainPrimary()
	local primaryCF = primary.CFrame

	for _, desc in ipairs(DOORS_FOLDER:GetDescendants()) do
		if desc:IsA("BasePart") then
			desc.Anchored = true
			table.insert(doorSpecs, {
				part = desc,
				closedLocalCF = primaryCF:ToObjectSpace(desc.CFrame),
				openSign = getDoorOpenSign(desc),
				isExit = desc.Name:sub(1, #EXIT_DOOR_PREFIX) == EXIT_DOOR_PREFIX,
				localSide = if primaryCF:ToObjectSpace(desc.CFrame).Position.X < 0 then -1 else 1,
			})
		end
	end
	print(("[TrainStateMachine] 등록된 문 파트 수: %d"):format(#doorSpecs))
end

rebuildDoorSpecs()

local stationCount = 0
local currentStationModel: Model? = nil
local isTrainMoving = false

if TRAIN_MODEL:GetAttribute("Fuel") == nil then
	TRAIN_MODEL:SetAttribute("Fuel", 30)
end
if TRAIN_MODEL:GetAttribute("TrainState") == nil then
	TRAIN_MODEL:SetAttribute("TrainState", TrainState.Boarding)
end

local function getTrainFuel(): number
	return math.clamp(tonumber(TRAIN_MODEL:GetAttribute("Fuel")) or 0, 0, MAX_FUEL)
end

local function broadcastStatus(stateName: string, message: string, remaining: number)
	local safeState = (typeof(stateName) == "string" and stateName ~= "") and stateName or TrainState.Boarding

	pcall(function()
		TRAIN_MODEL:SetAttribute("TrainState", safeState)
		TRAIN_MODEL:SetAttribute("StationCount", stationCount)
		TRAIN_STATUS_EVENT:FireAllClients(safeState, message, stationCount, remaining)
	end)
end

local function playAnnouncement(soundId: string?)
	if not ANNOUNCE_SOUND then
		return
	end
	pcall(function()
		if soundId and soundId ~= "" then
			ANNOUNCE_SOUND.SoundId = soundId
		end
		if ANNOUNCE_SOUND.SoundId ~= "" and ANNOUNCE_SOUND.SoundId ~= "rbxassetid://0" then
			ANNOUNCE_SOUND.TimePosition = 0
			ANNOUNCE_SOUND:Play()
		end
	end)
end

local function cancelActiveDoorTweens()
	for part, tween in pairs(activeDoorTweens) do
		if tween then
			pcall(function()
				tween:Cancel()
			end)
		end
		activeDoorTweens[part] = nil
	end
end

-- 열차 어느 쪽 벽(-1/1)이 승강장 안쪽을 보는지. 알 수 없으면 nil.
local function getExitSide(primaryCF: CFrame): number?
	local map = Workspace:FindFirstChild("StationMap")
	local props = map and map:FindFirstChild("LightingProps")
	local anchor = props and props:FindFirstChild("TrainStopAnchor")
	local stop = anchor and anchor:GetAttribute("StopCFrame")
	if typeof(stop) ~= "CFrame" then
		return nil
	end
	local dot = primaryCF.XVector:Dot(stop.ZVector)
	if math.abs(dot) < 0.3 then
		return nil
	end
	return if dot > 0 then 1 else -1
end

local function animateDoors(open: boolean)
	doorSequenceToken += 1
	local myToken = doorSequenceToken

	if #doorSpecs == 0 then
		rebuildDoorSpecs()
	end

	cancelActiveDoorTweens()

	local primary = ensureTrainPrimary()
	local primaryCF = primary.CFrame

	if open then
		local exitSide = EXIT_SIDE_OVERRIDE or getExitSide(primaryCF)
		if exitSide then
			for _, spec in ipairs(doorSpecs) do
				spec.isExit = spec.localSide == exitSide
			end
		end
		-- 어떤 이유로든 열릴 문이 하나도 없으면 전부 연다: 열차 안에 갇히는 것보다 낫다
		local anyExit = false
		for _, spec in ipairs(doorSpecs) do
			anyExit = anyExit or spec.isExit
		end
		if not anyExit then
			warn("[TrainStateMachine] 열릴 문을 못 골라 양쪽 문을 모두 엽니다.")
			for _, spec in ipairs(doorSpecs) do
				spec.isExit = true
			end
		end
		print(("[TrainStateMachine] 열리는 문 쪽: %s"):format(exitSide and (exitSide < 0 and "왼쪽(-X)" or "오른쪽(+X)") or "앵커 없음, 이름 기준"))
	end

	for _, spec in ipairs(doorSpecs) do
		local part = spec.part
		if not part or not part.Parent then
			continue
		end

		part.Anchored = true
		part.AssemblyLinearVelocity = Vector3.zero
		part.AssemblyAngularVelocity = Vector3.zero

		local opens = open and spec.isExit
		if opens then
			part.CanCollide = false
		end

		local baseWorldCF = primaryCF * spec.closedLocalCF
		local targetWorldCF = baseWorldCF
		if opens then
			targetWorldCF = baseWorldCF * CFrame.new(0, 0, spec.openSign * DOOR_OPEN_OFFSET)
		end

		local ok, tween = pcall(function()
			return TweenService:Create(part, DOOR_TWEEN_INFO, { CFrame = targetWorldCF })
		end)

		if ok and tween then
			activeDoorTweens[part] = tween
			tween:Play()
		else
			part.CFrame = targetWorldCF
		end
	end

	local elapsed = 0
	while elapsed < DOOR_TWEEN_TIME + 0.05 do
		if doorSequenceToken ~= myToken then
			return
		end
		local dt = task.wait(0.05)
		elapsed += dt
	end

	if doorSequenceToken ~= myToken then
		return
	end

	cancelActiveDoorTweens()

	local finalPrimaryCF = ensureTrainPrimary().CFrame
	for _, spec in ipairs(doorSpecs) do
		local part = spec.part
		if part and part.Parent then
			local baseWorldCF = finalPrimaryCF * spec.closedLocalCF
			local opens = open and spec.isExit
			local finalCF = opens and (baseWorldCF * CFrame.new(0, 0, spec.openSign * DOOR_OPEN_OFFSET)) or baseWorldCF
			part.Anchored = true
			part.CFrame = finalCF
			part.CanCollide = not opens
		end
	end
end

local function getBoardingDuration(currentStation: number): number
	local shortened = BOARDING_TIME - math.max(0, currentStation - 1) * 2
	return math.max(MIN_BOARDING_TIME, shortened)
end

local function pickStationTemplate(): Model?
	local templates: { Model } = {}
	for _, child in ipairs(STATION_TEMPLATES:GetChildren()) do
		if child:IsA("Model") then
			table.insert(templates, child)
		end
	end
	if #templates == 0 then
		return nil
	end
	return templates[math.random(1, #templates)]
end

local function spawnNextStation(nextNumber: number): Model?
	local template = pickStationTemplate()
	if not template then
		warn("[TrainStateMachine] StationTemplates [Folder]에 역 [Model]이 없습니다.")
		return nil
	end

	local nextStation = template:Clone()
	nextStation.Name = ("Station_%d_%s"):format(nextNumber, template.Name)
	nextStation:SetAttribute("StationCount", nextNumber)

	local targetCFrame = getStationTargetCFrame(nextNumber)
	nextStation:PivotTo(targetCFrame)
	nextStation.Parent = STATIONS_FOLDER or Workspace

	if nextNumber >= MIN_MONSTER_STATION and StationPopulator and type(StationPopulator.Populate) == "function" then
		pcall(function()
			StationPopulator.Populate(nextStation, 0.65)
		end)
	end

	return nextStation
end

local function resolveCabinZone(): BasePart?
	if CABIN_ZONE and CABIN_ZONE.Parent == TRAIN_MODEL then
		return CABIN_ZONE
	end
	local found = TRAIN_MODEL:FindFirstChild("CabinZone", true)
	if found and found:IsA("BasePart") then
		CABIN_ZONE = found
		return found
	end
	return nil
end

local function resolveTrainSpawn(): BasePart?
	if TRAIN_SPAWN and TRAIN_SPAWN.Parent == TRAIN_MODEL then
		return TRAIN_SPAWN
	end
	local found = TRAIN_MODEL:FindFirstChild("TrainSpawn", true)
	if found and found:IsA("BasePart") then
		TRAIN_SPAWN = found
		return found
	end
	return nil
end

local function isPositionInsideTrain(worldPos: Vector3, margin: Vector3?): boolean
	local useMargin = margin or CABIN_MARGIN
	local zone = resolveCabinZone()
	if zone then
		local localPos = zone.CFrame:PointToObjectSpace(worldPos)
		local half = (zone.Size * 0.5) + useMargin
		return math.abs(localPos.X) <= half.X
			and math.abs(localPos.Y) <= half.Y
			and math.abs(localPos.Z) <= half.Z
	end

	local boxCFrame, boxSize = TRAIN_MODEL:GetBoundingBox()
	local localPos = boxCFrame:PointToObjectSpace(worldPos)
	local half = (boxSize * 0.5) + Vector3.new(1.5, 4.0, 2.0)
	return math.abs(localPos.X) <= half.X
		and math.abs(localPos.Y) <= half.Y
		and math.abs(localPos.Z) <= half.Z
end

local function getSafeCabinCFrame(offsetIndex: number): CFrame
	local spawnPart = resolveTrainSpawn()
	if spawnPart then
		return spawnPart.CFrame * CFrame.new((offsetIndex - 1) * 2.5, 2.5, 0)
	end
	return ensureTrainPrimary().CFrame * CFrame.new((offsetIndex - 1) * 2.5, 3.5, -4)
end

local function placeCharacterInTrain(character: Model, offsetIndex: number)
	local rootPart = character:FindFirstChild("HumanoidRootPart")
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not (rootPart and rootPart:IsA("BasePart") and humanoid and humanoid.Health > 0) then
		return
	end

	rootPart.Anchored = false
	rootPart.AssemblyLinearVelocity = Vector3.zero
	rootPart.AssemblyAngularVelocity = Vector3.zero
	character:PivotTo(getSafeCabinCFrame(offsetIndex))
end

local function seatPlayersInsideTrain()
	local idx = 0
	local primaryY = ensureTrainPrimary().Position.Y
	for _, player in ipairs(Players:GetPlayers()) do
		local character = player.Character
		if character then
			local rootPart = character:FindFirstChild("HumanoidRootPart")
			local humanoid = character:FindFirstChildOfClass("Humanoid")
			if humanoid and humanoid.Health > 0 and rootPart and rootPart:IsA("BasePart") then
				local fallenBelow = rootPart.Position.Y < primaryY - 2
				if fallenBelow or (stationCount <= 1 and not isPositionInsideTrain(rootPart.Position, CARRY_MARGIN)) then
					idx += 1
					placeCharacterInTrain(character, idx)
				end
			end
		end
	end
end

local function capturePassengerOffsets(forceIncludeAllAlive: boolean?): { [Player]: CFrame }
	local offsets: { [Player]: CFrame } = {}
	local originCF = ensureTrainPrimary().CFrame
	local fallbackIdx = 0

	for _, player in ipairs(Players:GetPlayers()) do
		local character = player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		local rootPart = character and character:FindFirstChild("HumanoidRootPart")

		if humanoid and humanoid.Health > 0 and rootPart and rootPart:IsA("BasePart") then
			if forceIncludeAllAlive or isPositionInsideTrain(rootPart.Position, CARRY_MARGIN) then
				local baseCF = rootPart.CFrame
				if forceIncludeAllAlive and not isPositionInsideTrain(baseCF.Position, CARRY_MARGIN) then
					fallbackIdx += 1
					baseCF = getSafeCabinCFrame(fallbackIdx)
				end
				offsets[player] = originCF:ToObjectSpace(baseCF)
			end
		end
	end

	return offsets
end

local function syncPassengersToTrain(offsets: { [Player]: CFrame }, anchorOnMove: boolean)
	local originCF = ensureTrainPrimary().CFrame
	local fallbackIdx = 0

	for player, localCF in pairs(offsets) do
		local character = player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		local rootPart = character and character:FindFirstChild("HumanoidRootPart")

		if humanoid and humanoid.Health > 0 and rootPart and rootPart:IsA("BasePart") then
			local desiredCF = originCF * localCF
			if not isPositionInsideTrain(desiredCF.Position, CARRY_MARGIN) then
				fallbackIdx += 1
				desiredCF = getSafeCabinCFrame(fallbackIdx)
				offsets[player] = originCF:ToObjectSpace(desiredCF)
			end

			rootPart.AssemblyLinearVelocity = Vector3.zero
			rootPart.AssemblyAngularVelocity = Vector3.zero
			rootPart.CFrame = desiredCF

			if anchorOnMove then
				rootPart.Anchored = true
			elseif rootPart.Anchored then
				rootPart.Anchored = false
			end
		end
	end
end

local function releasePassengerAnchors(offsets: { [Player]: CFrame })
	for player, _ in pairs(offsets) do
		local character = player.Character
		local rootPart = character and character:FindFirstChild("HumanoidRootPart")
		if rootPart and rootPart:IsA("BasePart") then
			rootPart.Anchored = false
			rootPart.AssemblyLinearVelocity = Vector3.zero
			rootPart.AssemblyAngularVelocity = Vector3.zero
		end
	end
end

local function moveTrainToStation(stationModel: Model?, travelDuration: number?, forceCapturePassengers: boolean?)
	local primary = ensureTrainPrimary()
	if not primary or not primary.Parent then
		return
	end

	local duration = math.max(0.5, travelDuration or TUNNEL_TRAVEL_TIME)

	isTrainMoving = true
	local passengerOffsets = capturePassengerOffsets(forceCapturePassengers == true)
	local startCF = primary.CFrame
	local offsetVec = getMoveUnitVector() * STATION_SPACING
	local goalCF = if MOVE_SPACE == "local"
		then startCF * CFrame.new(offsetVec)
		else CFrame.fromMatrix(startCF.Position + offsetVec, startCF.XVector, startCF.YVector, startCF.ZVector)

	local ok, err = pcall(function()
		syncPassengersToTrain(passengerOffsets, true)

		local elapsed = 0
		while elapsed < duration do
			local dt = task.wait(0.03)
			elapsed += math.min(dt, 0.25)
			local alpha = math.clamp(elapsed / duration, 0, 1)
			local eased = TweenService:GetValue(alpha, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut)
			local nextCF = startCF:Lerp(goalCF, eased)

			TRAIN_MODEL:PivotTo(nextCF)
			syncPassengersToTrain(passengerOffsets, true)
		end

		TRAIN_MODEL:PivotTo(goalCF)
		syncPassengersToTrain(passengerOffsets, true)
		task.wait(0.05)
	end)

	releasePassengerAnchors(passengerOffsets)
	isTrainMoving = false

	if not ok then
		warn(("[TrainStateMachine] moveTrainToStation 오류 복구: %s"):format(tostring(err)))
		pcall(function()
			TRAIN_MODEL:PivotTo(goalCF)
		end)
	end

	if stationModel and stationModel.Parent then
		stationModel:SetAttribute("TrainArrived", true)
	end
end

local function cleanupPreviousStation(keepModel: Model?)
	local container = STATIONS_FOLDER or Workspace
	for _, child in ipairs(container:GetChildren()) do
		if child:IsA("Model") and child ~= keepModel and child:GetAttribute("StationCount") ~= nil then
			child:Destroy()
		end
	end
end

local function getOutsideAlivePlayers(): { Player }
	local outside: { Player } = {}
	for _, player in ipairs(Players:GetPlayers()) do
		local character = player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		local rootPart = character and character:FindFirstChild("HumanoidRootPart")

		if humanoid and humanoid.Health > 0 and rootPart and rootPart:IsA("BasePart") then
			if not isPositionInsideTrain(rootPart.Position, CABIN_MARGIN) then
				table.insert(outside, player)
			end
		end
	end
	return outside
end

local function waitUntilFuelReady()
	local warnedOnce = false
	while getTrainFuel() < FUEL_REQUIRED_TO_DEPART do
		local fuel = math.floor(getTrainFuel() + 0.5)
		if not warnedOnce then
			playAnnouncement(nil)
			warnedOnce = true
		end
		broadcastStatus(
			TrainState.Boarding,
			("연료 부족(%d/%d)! 출발 보류 - FuelPrompt로 연료를 주입하세요."):format(fuel, FUEL_REQUIRED_TO_DEPART),
			FUEL_RETRY_INTERVAL
		)
		task.wait(FUEL_RETRY_INTERVAL)
	end
end

local function waitForOutsidePlayers(maxHoldSeconds: number)
	local heldElapsed = 0
	local outsidePlayers = getOutsideAlivePlayers()

	while #outsidePlayers > 0 and heldElapsed < maxHoldSeconds do
		playAnnouncement(nil)

		local names = {}
		for i = 1, math.min(3, #outsidePlayers) do
			table.insert(names, outsidePlayers[i].DisplayName)
		end
		local suffix = #outsidePlayers > 3 and (" 외 %d명"):format(#outsidePlayers - 3) or ""
		local remainHold = math.max(0, maxHoldSeconds - heldElapsed)

		broadcastStatus(
			TrainState.Boarding,
			("경고! 열차 밖 승객 감지 (%s%s) - 어서 탑승하세요!"):format(table.concat(names, ", "), suffix),
			remainHold
		)

		task.wait(OUTSIDE_WAIT_INTERVAL)
		heldElapsed += OUTSIDE_WAIT_INTERVAL
		outsidePlayers = getOutsideAlivePlayers()
	end
end

Players.PlayerAdded:Connect(function(player: Player)
	player.CharacterAdded:Connect(function(character: Model)
		task.wait(0.25)
		if stationCount <= 1 or isTrainMoving then
			placeCharacterInTrain(character, 1)
		end
	end)
end)

task.spawn(function()
	-- [초기 출발] 시작 위치에서 문을 닫은 채 1역으로 주행 진입
	stationCount = 1
	animateDoors(false)
	currentStationModel = spawnNextStation(stationCount)
	seatPlayersInsideTrain()
	task.wait(0.15)

	playAnnouncement(nil)
	broadcastStatus(TrainState.InTunnel, "출발했습니다. 1역으로 이동 중...", INITIAL_APPROACH_TIME)
	moveTrainToStation(currentStationModel, INITIAL_APPROACH_TIME, true)

	broadcastStatus(TrainState.Arriving, "1역에 진입했습니다.", 2)
	task.wait(2)

	while true do
		local ok, err = pcall(function()
			playAnnouncement(nil)
			broadcastStatus(TrainState.Boarding, ("%d역 도착. 문이 열립니다."):format(stationCount), BOARDING_TIME)
			animateDoors(true)

			local boardingLeft = getBoardingDuration(stationCount)
			while boardingLeft > 0 do
				broadcastStatus(TrainState.Boarding, ("%d역 정차 중 - 파밍하세요"):format(stationCount), boardingLeft)
				task.wait(1)
				boardingLeft -= 1
			end

			waitUntilFuelReady()
			waitForOutsidePlayers(OUTSIDE_MAX_HOLD_TIME)

			local updatedFuel = math.max(0, getTrainFuel() - FUEL_COST_PER_DEPART)
			TRAIN_MODEL:SetAttribute("Fuel", updatedFuel)

			broadcastStatus(TrainState.ClosingDoors, "문이 닫힙니다. 곧 출발합니다.", 2)
			animateDoors(false)
			playAnnouncement(nil)
			task.wait(1.5)

			stationCount += 1
			broadcastStatus(TrainState.InTunnel, ("터널 이동 중... 다음 역: %d역"):format(stationCount), TUNNEL_TRAVEL_TIME)

			local nextStation = spawnNextStation(stationCount)
			if nextStation then
				moveTrainToStation(nextStation, TUNNEL_TRAVEL_TIME, false)
				cleanupPreviousStation(nextStation)
				currentStationModel = nextStation
			else
				moveTrainToStation(nil, TUNNEL_TRAVEL_TIME, false)
			end

			broadcastStatus(TrainState.Arriving, ("%d역에 진입했습니다."):format(stationCount), 2)
			task.wait(2)
		end)

		if not ok then
			warn(("[TrainStateMachine] 메인 루프 오류 보호: %s"):format(tostring(err)))
			isTrainMoving = false
			cancelActiveDoorTweens()
			task.wait(2)
		end
	end
end)