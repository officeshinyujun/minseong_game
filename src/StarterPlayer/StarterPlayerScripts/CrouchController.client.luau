local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local player = Players.LocalPlayer
local camera = workspace.CurrentCamera

-- Attribute 이름 (서버 괴물 AI 연동용)
local CROUCH_ATTR = "IsCrouching"
local SPRINT_ATTR = "IsSprinting"

-- 애니메이션 ID (R6 적용 완료)
local CROUCH_ANIMATION_ID = "rbxassetid://135768231679979"
local SPRINT_ANIMATION_ID = "rbxassetid://74786975960674"
local FADE_TIME = 0.15

-- 이동 속도
local NORMAL_WALK_SPEED = 10
local CROUCH_WALK_SPEED = 4.5
local SPRINT_WALK_SPEED = 15

-- 발소리 볼륨
local NORMAL_FOOTSTEP_VOLUME = 0.5
local CROUCH_FOOTSTEP_VOLUME = 0
local SPRINT_FOOTSTEP_VOLUME = 0.9

-- 카메라 시점 높이 및 Z축 오프셋 (1인칭 팔·몸통 시야 보정)
local NORMAL_CAMERA_Y = 0
local CROUCH_CAMERA_Y = -1.35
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

-- 카메라 흔들림(Head Bobbing) 강도 및 속도
local BOB_CONFIG = {
	walk = { speed = 8.5, x = 0.08, y = 0.12 },
	crouch = { speed = 5.5, x = 0.05, y = 0.07 },
	sprint = { speed = 13.5, x = 0.16, y = 0.24 },
}

-- 애니메이션 재생 속도 보정
local IDLE_CROUCH_SPEED = 0.25
local MIN_MOVE_SPEED = 0.7
local MAX_MOVE_SPEED = 1.45
local SPEED_EPSILON = 0.03

local isCrouching = false
local isSprinting = false

local crouchTrack: AnimationTrack? = nil
local sprintTrack: AnimationTrack? = nil
local lastCrouchSpeed: number? = nil
local lastSprintSpeed: number? = nil
local activeFovTween: Tween? = nil

-- 카메라 보간 상태
local bobTimer = 0
local currentBaseY = NORMAL_CAMERA_Y
local currentBobOffset = Vector3.zero

local function stopAndDestroyTrack(track: AnimationTrack?)
	if not track then
		return
	end
	pcall(function()
		if track.IsPlaying then
			track:Stop(FADE_TIME)
		end
		track:Destroy()
	end)
end

local function loadAnimationTrack(humanoid: Humanoid, animId: string): AnimationTrack?
	if animId == "" or animId == "rbxassetid://0" then
		return nil
	end

	local animator = humanoid:FindFirstChildOfClass("Animator")
	if not animator then
		animator = Instance.new("Animator")
		animator.Parent = humanoid
	end

	local anim = Instance.new("Animation")
	anim.AnimationId = animId

	local ok, track = pcall(function()
		return animator:LoadAnimation(anim)
	end)
	anim:Destroy()

	if ok and track then
		track.Looped = true
		track.Priority = Enum.AnimationPriority.Action
		return track
	end
	return nil
end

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

	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if humanoid and humanoid.Health > 0 then
		if isCrouching then
			humanoid.WalkSpeed = CROUCH_WALK_SPEED
		elseif isSprinting then
			humanoid.WalkSpeed = SPRINT_WALK_SPEED
		else
			humanoid.WalkSpeed = NORMAL_WALK_SPEED
		end
	end

	local moving = getMoveMetrics(character)
	updateFov(moving)

	-- 앉기 애니메이션
	if crouchTrack then
		if isCrouching then
			if not crouchTrack.IsPlaying then
				crouchTrack:Play(FADE_TIME)
			end
		else
			lastCrouchSpeed = nil
			if crouchTrack.IsPlaying then
				crouchTrack:Stop(FADE_TIME)
			end
		end
	end

	-- 뛰기 애니메이션 (실제 이동 중일 때만)
	if sprintTrack then
		if isSprinting and not isCrouching and moving then
			if not sprintTrack.IsPlaying then
				sprintTrack:Play(FADE_TIME)
			end
		else
			lastSprintSpeed = nil
			if sprintTrack.IsPlaying then
				sprintTrack:Stop(FADE_TIME)
			end
		end
	end
end

local function updateFrame(character: Model, dt: number)
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local rootPart = character:FindFirstChild("HumanoidRootPart")
	if not (humanoid and rootPart and rootPart:IsA("BasePart")) then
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

	-- 3. 앉기 / 뛰기 애니메이션 속도 및 재생 보정
	if crouchTrack and isCrouching then
		local targetSpeed = moving
			and math.clamp(effectiveSpeed / math.max(0.1, CROUCH_WALK_SPEED), MIN_MOVE_SPEED, MAX_MOVE_SPEED)
			or IDLE_CROUCH_SPEED

		if lastCrouchSpeed == nil or math.abs(targetSpeed - lastCrouchSpeed) >= SPEED_EPSILON then
			pcall(function()
				crouchTrack:AdjustSpeed(targetSpeed)
			end)
			lastCrouchSpeed = targetSpeed
		end
	end

	if sprintTrack then
		local shouldSprintAnim = isSprinting and not isCrouching and moving
		if shouldSprintAnim then
			if not sprintTrack.IsPlaying then
				sprintTrack:Play(FADE_TIME)
				updateFov(true)
			end
			local targetSpeed = math.clamp(effectiveSpeed / math.max(0.1, SPRINT_WALK_SPEED), MIN_MOVE_SPEED, MAX_MOVE_SPEED)
			if lastSprintSpeed == nil or math.abs(targetSpeed - lastSprintSpeed) >= SPEED_EPSILON then
				pcall(function()
					sprintTrack:AdjustSpeed(targetSpeed)
				end)
				lastSprintSpeed = targetSpeed
			end
		elseif sprintTrack.IsPlaying then
			lastSprintSpeed = nil
			sprintTrack:Stop(FADE_TIME)
			updateFov(false)
		end
	end

	-- 4. 카메라 시점 낮춤 + 흔들림(Head Bobbing) + Z축 오프셋
	local targetBaseY = isCrouching and CROUCH_CAMERA_Y or NORMAL_CAMERA_Y
	local alpha = math.clamp(dt * 10, 0, 1)
	currentBaseY = currentBaseY + (targetBaseY - currentBaseY) * alpha

	local targetBob = Vector3.zero
	if moving and humanoid.FloorMaterial ~= Enum.Material.Air then
		local cfg = isCrouching and BOB_CONFIG.crouch or (isSprinting and BOB_CONFIG.sprint or BOB_CONFIG.walk)
		bobTimer = bobTimer + dt * cfg.speed
		targetBob = Vector3.new(
			math.cos(bobTimer * 0.5) * cfg.x,
			math.sin(bobTimer) * cfg.y,
			0
		)
	else
		bobTimer = 0
	end

	currentBobOffset = currentBobOffset:Lerp(targetBob, math.clamp(dt * 12, 0, 1))
	humanoid.CameraOffset = Vector3.new(
		currentBobOffset.X,
		currentBaseY + currentBobOffset.Y,
		FIRST_PERSON_Z_OFFSET
	)
end

local function bindCharacter(character: Model)
	stopAndDestroyTrack(crouchTrack)
	stopAndDestroyTrack(sprintTrack)
	crouchTrack = nil
	sprintTrack = nil
	lastCrouchSpeed = nil
	lastSprintSpeed = nil
	bobTimer = 0
	currentBaseY = NORMAL_CAMERA_Y
	currentBobOffset = Vector3.zero

	local humanoid = character:WaitForChild("Humanoid") :: Humanoid
	character:WaitForChild("HumanoidRootPart")

	crouchTrack = loadAnimationTrack(humanoid, CROUCH_ANIMATION_ID)
	sprintTrack = loadAnimationTrack(humanoid, SPRINT_ANIMATION_ID)

	isCrouching = false
	isSprinting = false
	applyState(character)

	local conn: RBXScriptConnection?
	conn = RunService.RenderStepped:Connect(function(dt: number)
		if not character.Parent then
			if conn then
				conn:Disconnect()
			end
			return
		end
		updateFrame(character, dt)
	end)

	humanoid.Died:Connect(function()
		if conn then
			conn:Disconnect()
		end
		if activeFovTween then
			activeFovTween:Cancel()
			activeFovTween = nil
		end
		isCrouching = false
		isSprinting = false
		stopAndDestroyTrack(crouchTrack)
		stopAndDestroyTrack(sprintTrack)
		crouchTrack = nil
		sprintTrack = nil
	end)
end

UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
	if gameProcessed then
		return
	end

	if input.KeyCode == Enum.KeyCode.C then
		isCrouching = not isCrouching
		if isCrouching then
			isSprinting = false
		end
		applyState(player.Character)
	elseif input.KeyCode == Enum.KeyCode.LeftShift then
		isCrouching = false
		isSprinting = true
		applyState(player.Character)
	end
end)

UserInputService.InputEnded:Connect(function(input: InputObject, gameProcessed: boolean)
	if gameProcessed then
		return
	end

	if input.KeyCode == Enum.KeyCode.LeftShift and isSprinting then
		isSprinting = false
		applyState(player.Character)
	end
end)

if player.Character then
	task.spawn(bindCharacter, player.Character)
end
player.CharacterAdded:Connect(bindCharacter)