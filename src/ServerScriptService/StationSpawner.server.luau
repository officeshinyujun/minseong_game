local ServerScriptService = game:GetService("ServerScriptService")
local StationPopulator = require(ServerScriptService:WaitForChild("StationPopulator") :: ModuleScript)
local ServerStorage = game:GetService("ServerStorage")
local Workspace = game:GetService("Workspace")

local TEMPLATES_FOLDER = ServerStorage:WaitForChild("StationTemplates")
local TRAIN = Workspace:WaitForChild("Train")
local TRAIN_ANCHOR = TRAIN:WaitForChild("DoorAnchor") :: BasePart -- 열차 문 앞 기준 파트

local stationCount = 0
local currentStation: Model? = nil
local lastTemplateName: string? = nil

-- 난이도(역 번호)에 따른 가중치 예시 (필요에 맞게 이름 수정)
local function pickStationTemplate(): Model?
	local templates = TEMPLATES_FOLDER:GetChildren()
	if #templates == 0 then
		warn("StationTemplates 폴더에 역 모델이 없습니다.")
		return nil
	end

	local weightedPool: { { model: Model, weight: number } } = {}
	for _, item in ipairs(templates) do
		if item:IsA("Model") and item.PrimaryPart then
			local weight = 10
			if stationCount <= 2 and item.Name:find("Flooded") then
				weight = 2 -- 초반엔 침수역 확률 낮춤
			elseif stationCount >= 5 and item.Name:find("Transfer") then
				weight = 18 -- 후반엔 환승역 비중 증가
			end

			-- 직전 역과 연속으로 같은 템플릿이 나오는 것 방지
			if item.Name == lastTemplateName and #templates > 1 then
				weight = math.max(1, math.floor(weight * 0.25))
			end

			table.insert(weightedPool, { model = item, weight = weight })
		else
			warn(("모델 '%s'에 PrimaryPart가 설정되지 않았습니다."):format(item.Name))
		end
	end

	if #weightedPool == 0 then
		return nil
	end

	local totalWeight = 0
	for _, entry in ipairs(weightedPool) do
		totalWeight += entry.weight
	end

	local roll = math.random() * totalWeight
	local acc = 0
	for _, entry in ipairs(weightedPool) do
		acc += entry.weight
		if roll <= acc then
			return entry.model
		end
	end

	return weightedPool[#weightedPool].model
end

local function alignStationToTrain(station: Model)
	local entryAnchor = station:FindFirstChild("EntryAnchor", true)
	if not entryAnchor or not entryAnchor:IsA("BasePart") then
		-- EntryAnchor가 없으면 PrimaryPart 기준으로 앞에 배치
		local targetCFrame = TRAIN_ANCHOR.CFrame * CFrame.new(0, 0, -4)
		station:PivotTo(targetCFrame)
		return
	end

	-- 역 모델의 EntryAnchor 오프셋을 구해 열차 DoorAnchor와 일치시킴
	local stationPivot = station:GetPivot()
	local entryOffset = stationPivot:ToObjectSpace(entryAnchor.CFrame)
	local desiredEntryWorld = TRAIN_ANCHOR.CFrame
	local desiredStationPivot = desiredEntryWorld * entryOffset:Inverse()

	station:PivotTo(desiredStationPivot)
end

local function spawnNextStation()
	-- 1. 이전 역 삭제 (메모리 확보)
	if currentStation then
		currentStation:Destroy()
		currentStation = nil
	end

	-- 2. 템플릿 선택 및 복제
	local template = pickStationTemplate()
	if not template then
		return
	end

	stationCount += 1
	lastTemplateName = template.Name

	local nextStation = template:Clone()
	nextStation.Name = ("Station_%d_%s"):format(stationCount, template.Name)
	nextStation:SetAttribute("StationCount", stationCount)
	nextStation.Parent = Workspace
	StationPopulator.Populate(nextStation, 0.65)

	-- 3. 열차 문 앞에 정렬
	alignStationToTrain(nextStation)
	currentStation = nextStation

	-- 4. 역 내부 스폰 포인트/괴물 초기화 훅 (필요 시 BindableEvent 또는 ModuleScript 연결)
	print(("[StationSpawner] %d번째 역 생성 완료: %s"):format(stationCount, template.Name))
end

-- 게임 루프 연동 예시 (실제 게임에서는 열차 문 닫힘/출발 신호에 맞춰 호출)
task.spawn(function()
	while true do
		spawnNextStation()
		local ReplicatedStorage = game:GetService("ReplicatedStorage")
		local STATION_CHANGED = ReplicatedStorage:WaitForChild("StationChanged") :: BindableEvent

		-- spawnNextStation() 함수 내부에서:
		stationCount += 1
		STATION_CHANGED:Fire(stationCount) -- 괴물 AI 스크립트로 현재 역 번호 전송
		-- 정차 + 파밍 + 출발 연출 대기 시간 (테스트용)
		task.wait(25)
	end
end)