local Workspace = game:GetService("Workspace")

local MONSTER_NAME = "BlindMonster"

-- 기본값 및 역당 상승량 설정
-- 이동 속도는 역마다 오르지 않는다: MonsterBrain이 상태별 고정 속도(추격 16 ≈ 플레이어 달리기 15 + 1)를 쓴다.
-- 난이도는 청력 반경과 타깃 놓치는 시간(LoseTargetTime)으로만 올린다.
local BASE_LOSE_TARGET_TIME = 2.5
local LOSE_TIME_PER_STATION = 0.15
local MAX_LOSE_TARGET_TIME = 4.5

local BASE_HEARING_RADIUS = 55
local RADIUS_PER_STATION = 6
local MAX_HEARING_RADIUS = 140

local currentStationCount = 1
local watchedTrain: Model? = nil
local trainAttrConn: RBXScriptConnection? = nil
local watchedStation: Model? = nil
local stationAttrConn: RBXScriptConnection? = nil

local function findMonsterModel(): Model?
	local monster = Workspace:FindFirstChild(MONSTER_NAME)
	if monster and monster:IsA("Model") then
		return monster
	end
	return nil
end

local function applyDifficultyToMonster(stationCount: number)
	local safeCount = math.max(1, math.floor(tonumber(stationCount) or 1))
	currentStationCount = math.max(currentStationCount, safeCount)

	local steps = math.max(0, currentStationCount - 1)
	local targetLoseTime = math.min(MAX_LOSE_TARGET_TIME, BASE_LOSE_TARGET_TIME + steps * LOSE_TIME_PER_STATION)
	local targetRadius = math.min(MAX_HEARING_RADIUS, BASE_HEARING_RADIUS + steps * RADIUS_PER_STATION)

	local monster = findMonsterModel()
	if not monster then
		return
	end

	-- MonsterBrain owns Humanoid.WalkSpeed (fixed per state); it reads LoseTargetTime and HearingRadius.
	monster:SetAttribute("LoseTargetTime", targetLoseTime)
	monster:SetAttribute("StationCount", currentStationCount)
	monster:SetAttribute("HearingRadius", targetRadius)
end

local function syncFromStationCount(rawValue: any)
	local count = tonumber(rawValue)
	if not count then
		return
	end
	applyDifficultyToMonster(count)
end

local function bindTrain(trainModel: Model?)
	if trainAttrConn then
		trainAttrConn:Disconnect()
		trainAttrConn = nil
	end
	watchedTrain = trainModel

	if not trainModel then
		return
	end

	syncFromStationCount(trainModel:GetAttribute("StationCount"))
	trainAttrConn = trainModel:GetAttributeChangedSignal("StationCount"):Connect(function()
		syncFromStationCount(trainModel:GetAttribute("StationCount"))
	end)
end

local function findHighestStationModel(): Model?
	local containers: { Instance } = { Workspace }
	local stationsFolder = Workspace:FindFirstChild("Stations")
	if stationsFolder and stationsFolder:IsA("Folder") then
		table.insert(containers, stationsFolder)
	end

	local bestModel: Model? = nil
	local bestCount = -1

	for _, container in ipairs(containers) do
		for _, child in ipairs(container:GetChildren()) do
			if child:IsA("Model") then
				local count = tonumber(child:GetAttribute("StationCount"))
				if count and count >= bestCount then
					bestCount = count
					bestModel = child
				end
			end
		end
	end

	return bestModel
end

local function bindStation(stationModel: Model?)
	if stationAttrConn then
		stationAttrConn:Disconnect()
		stationAttrConn = nil
	end
	watchedStation = stationModel

	if not stationModel then
		return
	end

	syncFromStationCount(stationModel:GetAttribute("StationCount"))
	stationAttrConn = stationModel:GetAttributeChangedSignal("StationCount"):Connect(function()
		syncFromStationCount(stationModel:GetAttribute("StationCount"))
	end)
end

-- 초기 연결
local initialTrain = Workspace:FindFirstChild("SubwayTrain")
if initialTrain and initialTrain:IsA("Model") then
	bindTrain(initialTrain)
end

bindStation(findHighestStationModel())
applyDifficultyToMonster(currentStationCount)

-- 열차 [Model] 또는 역 [Model]이 새로 생기거나 바뀔 때 재연결
Workspace.ChildAdded:Connect(function(child: Instance)
	if child.Name == "SubwayTrain" and child:IsA("Model") then
		bindTrain(child)
	elseif child:IsA("Model") and child:GetAttribute("StationCount") ~= nil then
		task.defer(function()
			bindStation(findHighestStationModel())
		end)
	elseif child.Name == MONSTER_NAME and child:IsA("Model") then
		task.defer(function()
			applyDifficultyToMonster(currentStationCount)
		end)
	end
end)

local stationsFolder = Workspace:FindFirstChild("Stations")
if stationsFolder and stationsFolder:IsA("Folder") then
	stationsFolder.ChildAdded:Connect(function(child: Instance)
		if child:IsA("Model") then
			task.defer(function()
				bindStation(findHighestStationModel())
			end)
		end
	end)
end