local ReplicatedStorage = game:GetService("ReplicatedStorage")
local PathfindingService = game:GetService("PathfindingService")
local Workspace = game:GetService("Workspace")

local MONSTER = Workspace:WaitForChild("BlindMonster") :: Model
local HUMANOID = MONSTER:WaitForChild("Humanoid") :: Humanoid
local ROOT_PART = MONSTER:WaitForChild("HumanoidRootPart") :: BasePart

local NOISE_EVENT = ReplicatedStorage:WaitForChild("NoiseEvent") :: BindableEvent
local STATION_CHANGED = ReplicatedStorage:WaitForChild("StationChanged") :: BindableEvent

-- 기본 스탯 (1역 기준)
local BASE_HEARING_MULTIPLIER = 1.0 -- 기본 소음 감지 배율
local BASE_WALK_SPEED = 12          -- 기본 걷기 속도 (플레이어 걷기 보통 16)
local BASE_CHASE_SPEED = 18         -- 소리를 듣고 달려갈 때 기본 속도

-- 최대치 (너무 빨라서 절대 못 피하는 현상 방지)
local MAX_HEARING_MULTIPLIER = 2.2
local MAX_WALK_SPEED = 18
local MAX_CHASE_SPEED = 26

-- 현재 역 번호에 따라 적용되는 실제 스탯
local currentStationCount = 1
local hearingMultiplier = BASE_HEARING_MULTIPLIER
local patrolSpeed = BASE_WALK_SPEED
local chaseSpeed = BASE_CHASE_SPEED

-- 역 번호(StationCount)에 따라 난이도를 계산하는 함수
local function updateDifficulty(stationCount: number)
	currentStationCount = stationCount

	-- 역이 1개 올라갈 때마다 소음 감지 배율 +0.1 (최대 2.2배)
	hearingMultiplier = math.min(
		BASE_HEARING_MULTIPLIER + (stationCount - 1) * 0.1,
		MAX_HEARING_MULTIPLIER
	)

	-- 역이 1개 올라갈 때마다 순찰 속도 +0.5, 추격 속도 +0.8
	patrolSpeed = math.min(
		BASE_WALK_SPEED + (stationCount - 1) * 0.5,
		MAX_WALK_SPEED
	)
	chaseSpeed = math.min(
		BASE_CHASE_SPEED + (stationCount - 1) * 0.8,
		MAX_CHASE_SPEED
	)

	-- 괴물 모델 [Model]의 속성에도 기록해두면 디버깅하기 편함
	MONSTER:SetAttribute("HearingMultiplier", hearingMultiplier)
	MONSTER:SetAttribute("ChaseSpeed", chaseSpeed)
	HUMANOID.WalkSpeed = patrolSpeed

	print(("[MonsterAI] %d역 난이도 적용 | 청력 배율: %.2f | 순찰: %.1f | 추격: %.1f"):format(
		currentStationCount, hearingMultiplier, patrolSpeed, chaseSpeed
		))
end

-- 지정된 좌표로 길찾기(Pathfinding) 이동하는 함수
local function moveToPosition(targetPos: Vector3, speed: number)
	HUMANOID.WalkSpeed = speed

	local path = PathfindingService:CreatePath({
		AgentRadius = 2.5,
		AgentHeight = 6,
		AgentCanJump = false,
	})

	local success = pcall(function()
		path:ComputeAsync(ROOT_PART.Position, targetPos)
	end)

	if success and path.Status == Enum.PathStatus.Success then
		for _, waypoint in ipairs(path:GetWaypoints()) do
			HUMANOID:MoveTo(waypoint.Position)
			HUMANOID.MoveToFinished:Wait()
		end
	else
		-- 길이 막혀 있으면 직선으로 이동 시도
		HUMANOID:MoveTo(targetPos)
	end
end

-- 1. 새 역이 생성될 때마다 난이도 갱신
STATION_CHANGED.Event:Connect(function(newStationCount: number)
	updateDifficulty(newStationCount)
end)

-- 2. 소리 이벤트 수신 (soundPos: 소리 난 위치, baseRadius: 원래 소음 반경)
NOISE_EVENT.Event:Connect(function(soundPos: Vector3, baseRadius: number)
	local distance = (ROOT_PART.Position - soundPos).Magnitude
	local effectiveRadius = baseRadius * hearingMultiplier

	-- 괴물이 소리를 들을 수 있는 범위 안인지 체크
	if distance <= effectiveRadius then
		print(("[MonsterAI] 소리 감지! 거리: %.1f / 감지 범위: %.1f"):format(distance, effectiveRadius))
		moveToPosition(soundPos, chaseSpeed)
	end
end)

-- 초기 1역 난이도 세팅
updateDifficulty(1)