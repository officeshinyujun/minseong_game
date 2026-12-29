local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = require(script.Parent:WaitForChild("StanceShared") :: ModuleScript)
local Kit = require(script.Parent:WaitForChild("UiKit") :: ModuleScript)

local player = Players.LocalPlayer
local camera = workspace.CurrentCamera

-- Attribute 이름 (서버 괴물 AI 연동용)
local CROUCH_ATTR = "IsCrouching"
local SPRINT_ATTR = "IsSprinting"

-- 자세 애니메이션은 StanceAnimator(절차적 포즈)가 담당한다. 여기서는 Animation 에셋을 재생하지 않는다.

-- 이동 속도
local NORMAL_WALK_SPEED = 10
local CROUCH_WALK_SPEED = 4.5
local SPRINT_WALK_SPEED = 15
-- 둔화 배율: 서버(GlassTrapManager)가 캐릭터에 거는 속성
local SLOW_ATTR = "SlowMultiplier"

-- 발소리 볼륨
local NORMAL_FOOTSTEP_VOLUME = 0.5
local CROUCH_FOOTSTEP_VOLUME = 0
local SPRINT_FOOTSTEP_VOLUME = 0.9

-- 카메라 시점: Humanoid.CameraOffset 의 "유일한 작성자"는 이 스크립트다.
--   최종 오프셋 = StanceShared.eyeOffset(앉은 머리 이동량; 포즈와 같은 CROUCH_DROP 사용)
--               + (0, 0, FIRST_PERSON_Z_OFFSET) + StanceShared.bobOffset(FirstPersonController가 계산)
-- 1인칭 팔·몸통 시야 보정용 Z축 오프셋
local FIRST_PERSON_Z_OFFSET = -0.25 -- 몸 안이 비치면 -0.35 ~ -0.6 사이로 조절

-- 1인칭에서 보이게 할 R6 부위 (Head와 일반 악세사리는 숨김)
local VISIBLE_BODY_PARTS = {
	["Torso"] = true,
	["Left Arm"] = true,
	["Right Arm"] = true,
	["Left Leg"] = true,
	["Right Leg"] = true,
}

-- 카메라 시야각 (달리기 FOV 확대)
local NORMAL_FOV = 70
local SPRINT_FOV = 80
local FOV_TWEEN_INFO = TweenInfo.new(0.25, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

local isCrouching = false
local isSprinting = false

local activeFovTween: Tween? = nil

-- 서버 복제용 RemoteEvent (ReplicatedStorage.Remotes.StanceChanged, StanceServer가 생성)
local stanceRemote: RemoteEvent? = nil
local lastSentStance = "Stand"

local function currentStance(): string
	if isCrouching then
		return "Crouch"
	elseif isSprinting then
		return "Sprint"
	end
	return "Stand"
end

-- 자세가 바뀔 때마다 서버에 알린다 (서버는 캐릭터 Attribute "Stance" 로 복제)
local function sendStance()
	local stance = currentStance()
	Shared.localStance = stance
	if stanceRemote and stance ~= lastSentStance then
		lastSentStance = stance
		stanceRemote:FireServer(stance)
	end
end

task.spawn(function()
	local remotes = ReplicatedStorage:WaitForChild("Remotes", 30)
	local remote = remotes and remotes:WaitForChild("StanceChanged", 30)
	if remote and remote:IsA("RemoteEvent") then
		stanceRemote = remote
		sendStance() -- 연결되기 전에 바뀐 자세가 있으면 동기화
	end
end)

local function updateFirstPersonBody(character: Model)
	for _, child in ipairs(character:GetChildren()) do
		if child:IsA("BasePart") then
			if VISIBLE_BODY_PARTS[child.Name] then
				child.LocalTransparencyModifier = 0
			elseif child.Name == "Head" then
				child.LocalTransparencyModifier = 1
			end
		elseif child:IsA("Accessory") then
			local handle = child:FindFirstChild("Handle")
			if handle and handle:IsA("BasePart") then
				local lowerName = string.lower(child.Name)
				if string.find(lowerName, "arm") or string.find(lowerName, "glove") or string.find(lowerName, "sleeve") then
					handle.LocalTransparencyModifier = 0
				else
					handle.LocalTransparencyModifier = 1
				end
			end
		end
	end
end

local function updateFov(moving: boolean)
	if activeFovTween then
		activeFovTween:Cancel()
		activeFovTween = nil
	end
	if not camera then
		return
	end

	local targetFov = (isSprinting and not isCrouching and moving) and SPRINT_FOV or NORMAL_FOV
	activeFovTween = TweenService:Create(camera, FOV_TWEEN_INFO, {
		FieldOfView = targetFov,
	})
	activeFovTween:Play()
end

local function syncAttributes(character: Model?)
	player:SetAttribute(CROUCH_ATTR, isCrouching)
	player:SetAttribute(SPRINT_ATTR, isSprinting)
	if character then
		character:SetAttribute(CROUCH_ATTR, isCrouching)
		character:SetAttribute(SPRINT_ATTR, isSprinting)
	end
end

local function getMoveMetrics(character: Model?)
	if not character then
		return false, 0
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local rootPart = character:FindFirstChild("HumanoidRootPart")
	if not (humanoid and rootPart and rootPart:IsA("BasePart")) then
		return false, 0
	end

	local horizVel = Vector3.new(rootPart.AssemblyLinearVelocity.X, 0, rootPart.AssemblyLinearVelocity.Z).Magnitude
	local inputMag = math.clamp(humanoid.MoveDirection.Magnitude, 0, 1)
	local effectiveSpeed = math.max(horizVel, humanoid.WalkSpeed * inputMag)
	local moving = inputMag > 0.05 or horizVel > 0.5
	return moving, effectiveSpeed
end

local function applyState(character: Model?)
	syncAttributes(character)
	sendStance()

	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if character and humanoid and humanoid.Health > 0 then
		local speed = NORMAL_WALK_SPEED
		if isCrouching then
			speed = CROUCH_WALK_SPEED
		elseif isSprinting then
			speed = SPRINT_WALK_SPEED
		end
		humanoid.WalkSpeed = speed * (character:GetAttribute(SLOW_ATTR) or 1)
	end

	local moving = getMoveMetrics(character)
	updateFov(moving)
end

local function resetStanceState()
	isCrouching = false
	isSprinting = false
	Shared.localStance = "Stand"
	lastSentStance = "Stand" -- 서버가 리스폰/사망 시 Stand 로 리셋하므로 재전송 불필요
	Shared.localWeights.crouch = 0
	Shared.localWeights.sprint = 0
end

local wasSprintFov = false

-- 매 프레임: 발소리 볼륨, 1인칭 몸 표시, 자세 가중치 보간, 카메라 오프셋(유일한 작성자)
local function updateFrame(dt: number)
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local rootPart = character and character:FindFirstChild("HumanoidRootPart")
	if not (character and humanoid and humanoid.Health > 0 and rootPart and rootPart:IsA("BasePart")) then
		return
	end

	-- 1. 1인칭 팔·몸통·다리 표시 유지
	updateFirstPersonBody(character)

	local moving, effectiveSpeed = getMoveMetrics(character)

	-- 2. 발소리 볼륨 조절
	local runningSound = rootPart:FindFirstChild("Running")
	if runningSound and runningSound:IsA("Sound") then
		if isCrouching then
			runningSound.Volume = CROUCH_FOOTSTEP_VOLUME
		elseif isSprinting and moving then
			runningSound.Volume = SPRINT_FOOTSTEP_VOLUME
		else
			runningSound.Volume = NORMAL_FOOTSTEP_VOLUME
		end
	end

	-- 3. 달리기 시작/정지에 맞춰 FOV 갱신
	local sprintFov = isSprinting and not isCrouching and moving
	if sprintFov ~= wasSprintFov then
		wasSprintFov = sprintFov
		updateFov(moving)
	end

	-- 4. 자세 가중치 보간 (포즈와 카메라가 같은 값을 쓴다)
	Shared.localStance = currentStance()
	local weights = Shared.localWeights
	Shared.stepWeights(weights, Shared.localStance, moving and effectiveSpeed > Shared.SPRINT_MIN_SPEED, dt)

	-- 5. 카메라 오프셋: 앉은 머리 이동량 + 1인칭 Z 보정 + 헤드밥
	local eye = Shared.eyeOffset(weights.crouch, weights.sprint)
	humanoid.CameraOffset = eye + Vector3.new(0, 0, FIRST_PERSON_Z_OFFSET) + Shared.bobOffset
end

local function bindCharacter(character: Model)
	resetStanceState()
	wasSprintFov = false

	local humanoid = character:WaitForChild("Humanoid") :: Humanoid
	character:WaitForChild("HumanoidRootPart")

	humanoid.CameraOffset = Vector3.zero
	applyState(character)
	character:GetAttributeChangedSignal(SLOW_ATTR):Connect(function()
		applyState(character)
	end)

	humanoid.Died:Connect(function()
		if activeFovTween then
			activeFovTween:Cancel()
			activeFovTween = nil
		end
		resetStanceState()
		humanoid.CameraOffset = Vector3.zero
	end)
end

-- 카메라 스크립트(RenderPriority.Camera = 200)가 CameraOffset 을 읽기 전에 써야 하므로 그 직전에 바인드.
-- FirstPersonController 의 헤드밥(Camera - 2)이 먼저 계산되어 Shared.bobOffset 에 들어온다.
RunService:BindToRenderStep("StanceCameraOffset", Enum.RenderPriority.Camera.Value - 1, updateFrame)

local function toggleCrouch()
	isCrouching = not isCrouching
	if isCrouching then
		isSprinting = false
	end
	applyState(player.Character)
end

local function startSprint()
	isCrouching = false
	isSprinting = true
	applyState(player.Character)
end

local function stopSprint()
	isSprinting = false
	applyState(player.Character)
end

-- 터치 버튼은 달리기도 토글
Kit.actions.toggleCrouch = toggleCrouch
Kit.actions.toggleSprint = function()
	if isSprinting then
		stopSprint()
	else
		startSprint()
	end
end

UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
	if gameProcessed then
		return
	end

	if input.KeyCode == Enum.KeyCode.C then
		toggleCrouch()
	elseif input.KeyCode == Enum.KeyCode.LeftShift then
		startSprint()
	end
end)

UserInputService.InputEnded:Connect(function(input: InputObject, gameProcessed: boolean)
	if gameProcessed then
		return
	end

	if input.KeyCode == Enum.KeyCode.LeftShift and isSprinting then
		stopSprint()
	end
end)

if player.Character then
	task.spawn(bindCharacter, player.Character)
end
player.CharacterAdded:Connect(bindCharacter)
