local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

-- 괴물 모델 이름 및 감지 기준 (바로 앞 위주, 소음 감지 최소화)
local MONSTER_MODEL_NAME = "BlindMonster"
local CHECK_INTERVAL = 0.25

-- 1. 바로 앞 시야/근접 기준
local FRONT_MAX_DIST = 14 -- 정면 인식 최대 거리 (스터드)
local FRONT_DOT_THRESHOLD = 0.65 -- 1에 가까울수록 아주 좁은 정면 각도
local REQUIRE_LINE_OF_SIGHT = true -- 기둥/벽 뒤에서 안 보이게 Raycast 적용

-- 2. 아주 가까운 달리기 반응 기준 (앉기 IsCrouching은 무시/은신)
local SPRINT_HEAR_DIST = 10 -- 달릴 때만 아주 가까이서 듣는 거리
local CROUCH_ATTR = "IsCrouching"
local SPRINT_ATTR = "IsSprinting"

-- 3. 추격 유지 시간
local MEMORY_DURATION = 2.0

type MonsterState = {
	model: Model,
	root: BasePart,
	lastDetectedAt: number,
	targetCharacter: Model?,
}

local monsters: { [Model]: MonsterState } = {}

local function getMonsterRoot(model: Model): BasePart?
	if model.PrimaryPart and model.PrimaryPart:IsA("BasePart") then
		return model.PrimaryPart
	end
	local hrp = model:FindFirstChild("HumanoidRootPart")
	if hrp and hrp:IsA("BasePart") then
		return hrp
	end
	for _, desc in ipairs(model:GetDescendants()) do
		if desc:IsA("BasePart") then
			return desc
		end
	end
	return nil
end

local function hasLineOfSight(origin: Vector3, targetPos: Vector3, monsterModel: Model, playerCharacter: Model): boolean
	if not REQUIRE_LINE_OF_SIGHT then
		return true
	end

	local direction = targetPos - origin
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { monsterModel, playerCharacter }

	local result = Workspace:Raycast(origin, direction, params)
	return result == nil
end

local function isPlayerCrouching(player: Player, character: Model): boolean
	if character:GetAttribute(CROUCH_ATTR) == true then
		return true
	end
	return player:GetAttribute(CROUCH_ATTR) == true
end

local function isPlayerSprinting(player: Player, character: Model): boolean
	if character:GetAttribute(SPRINT_ATTR) == true then
		return true
	end
	return player:GetAttribute(SPRINT_ATTR) == true
end

-- 핵심 감지 함수: 손전등 소음은 쓰지 않고 바로 앞/초근접 달리기만 판정
local function evaluatePlayerDetection(monsterRoot: BasePart, monsterModel: Model, player: Player): (boolean, string)
	local character = player.Character
	if not character then
		return false, "none"
	end

	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local targetRoot = character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not (humanoid and targetRoot and humanoid.Health > 0) then
		return false, "none"
	end

	local crouching = isPlayerCrouching(player, character)
	local sprinting = isPlayerSprinting(player, character)

	local toPlayer = targetRoot.Position - monsterRoot.Position
	local dist = toPlayer.Magnitude
	if dist < 0.01 then
		return true, "front"
	end

	-- A. 바로 앞 시야 감지 (앉아 있어도 정면 코앞이면 피할 수 있게 할지 여부: 여기선 은신 우선)
	if not crouching and dist <= FRONT_MAX_DIST then
		local forwardDot = monsterRoot.CFrame.LookVector:Dot(toPlayer.Unit)
		if forwardDot >= FRONT_DOT_THRESHOLD then
			if hasLineOfSight(monsterRoot.Position, targetRoot.Position, monsterModel, character) then
				return true, "front"
			end
		end
	end

	-- B. 소음 감지 (손전등 F키 토글은 제외, 앉기 은신 시 무시, 달리기만 아주 가까이서 반응)
	if not crouching and sprinting and dist <= SPRINT_HEAR_DIST then
		return true, "sprint_close"
	end

	return false, "none"
end

local function registerMonster(model: Model)
	if not model:IsA("Model") or model.Name ~= MONSTER_MODEL_NAME then
		return
	end
	if monsters[model] then
		return
	end

	local root = getMonsterRoot(model)
	if not root then
		return
	end

	monsters[model] = {
		model = model,
		root = root,
		lastDetectedAt = -math.huge,
		targetCharacter = nil,
	}

	model:SetAttribute("Alerted", false)
	model:SetAttribute("DetectionReason", "none")
end

-- 기존 및 신규 괴물 등록
for _, desc in ipairs(Workspace:GetDescendants()) do
	if desc:IsA("Model") and desc.Name == MONSTER_MODEL_NAME then
		registerMonster(desc)
	end
end

Workspace.DescendantAdded:Connect(function(desc)
	if desc:IsA("Model") and desc.Name == MONSTER_MODEL_NAME then
		task.defer(function()
			registerMonster(desc)
		end)
	end
end)

Workspace.DescendantRemoving:Connect(function(desc)
	if desc:IsA("Model") and monsters[desc] then
		monsters[desc] = nil
	end
end)

-- 주기적 감지 루프
local elapsed = 0
RunService.Heartbeat:Connect(function(dt: number)
	elapsed += dt
	if elapsed < CHECK_INTERVAL then
		return
	end
	elapsed = 0

	local now = os.clock()

	for model, state in pairs(monsters) do
		if not model.Parent then
			monsters[model] = nil
			continue
		end

		local root = getMonsterRoot(model)
		if not root then
			continue
		end
		state.root = root

		local bestPlayer: Player? = nil
		local bestDist = math.huge
		local bestReason = "none"

		for _, player in ipairs(Players:GetPlayers()) do
			local detected, reason = evaluatePlayerDetection(root, model, player)
			if detected and player.Character then
				local targetRoot = player.Character:FindFirstChild("HumanoidRootPart") :: BasePart?
				local dist = targetRoot and (targetRoot.Position - root.Position).Magnitude or math.huge
				if dist < bestDist then
					bestDist = dist
					bestPlayer = player
					bestReason = reason
				end
			end
		end

		if bestPlayer and bestPlayer.Character then
			state.lastDetectedAt = now
			state.targetCharacter = bestPlayer.Character
			model:SetAttribute("Alerted", true)
			model:SetAttribute("DetectionReason", bestReason)
			model:SetAttribute("TargetUserId", bestPlayer.UserId)
		elseif (now - state.lastDetectedAt) > MEMORY_DURATION then
			state.targetCharacter = nil
			model:SetAttribute("Alerted", false)
			model:SetAttribute("DetectionReason", "none")
			model:SetAttribute("TargetUserId", 0)
		end
	end
end)