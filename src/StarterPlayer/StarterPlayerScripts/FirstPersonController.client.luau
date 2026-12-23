local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local player = Players.LocalPlayer
local camera = Workspace.CurrentCamera

-- 1인칭 시점 설정
local FIRST_PERSON_ZOOM_MIN = 0.5
local FIRST_PERSON_ZOOM_MAX = 0.5
local ALIVE_CAMERA_MODE = Enum.CameraMode.LockFirstPerson
local DEAD_CAMERA_MODE = Enum.CameraMode.Classic

-- 미세한 공포 연출용 헤드밥(이동 중 시야 흔들림)
local BOB_FREQUENCY = 9.5
local BOB_AMPLITUDE_Y = 0.14
local BOB_AMPLITUDE_X = 0.06
local BOB_SMOOTHNESS = 12

local bobTime = 0
local currentBobOffset = Vector3.zero
local hiddenParts: { [BasePart]: number } = {}
local isDeadState = false
local diedConnection: RBXScriptConnection? = nil

local function isCharacterAlive(character: Model?): boolean
	if not character then
		return false
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	return humanoid ~= nil and humanoid.Health > 0
end

local function applyAliveCameraRules()
	isDeadState = false
	player.CameraMode = ALIVE_CAMERA_MODE
	player.CameraMinZoomDistance = FIRST_PERSON_ZOOM_MIN
	player.CameraMaxZoomDistance = FIRST_PERSON_ZOOM_MAX
	UserInputService.MouseBehavior = Enum.MouseBehavior.LockCenter
end

local function applyDeadCursorRules()
	isDeadState = true
	player.CameraMode = DEAD_CAMERA_MODE
	player.CameraMinZoomDistance = 0.5
	player.CameraMaxZoomDistance = 24
	UserInputService.MouseBehavior = Enum.MouseBehavior.Default
	UserInputService.MouseIconEnabled = true
end

local function clearHiddenParts()
	for part, origTransparency in pairs(hiddenParts) do
		if part and part.Parent then
			part.LocalTransparencyModifier = origTransparency
		end
	end
	table.clear(hiddenParts)
end

local function hideCharacterHeadAndAccessories(character: Model)
	for _, desc in ipairs(character:GetDescendants()) do
		if desc:IsA("BasePart") then
			local lower = desc.Name:lower()
			local isHeadPart = desc.Name == "Head" or lower:find("hair") ~= nil or lower:find("face") ~= nil
			local isAccessoryPart = desc.Parent ~= nil and desc.Parent:IsA("Accessory")
			if isHeadPart or isAccessoryPart then
				if hiddenParts[desc] == nil then
					hiddenParts[desc] = desc.LocalTransparencyModifier
				end
				desc.LocalTransparencyModifier = 1
			end
		end
	end
end

local function bindCharacter(character: Model)
	if diedConnection then
		diedConnection:Disconnect()
		diedConnection = nil
	end

	clearHiddenParts()
	local humanoid = character:WaitForChild("Humanoid", 10) :: Humanoid?
	if not humanoid then
		return
	end

	humanoid.CameraOffset = Vector3.zero
	bobTime = 0
	currentBobOffset = Vector3.zero

	if humanoid.Health > 0 then
		applyAliveCameraRules()
	else
		applyDeadCursorRules()
	end

	diedConnection = humanoid.Died:Connect(function()
		clearHiddenParts()
		humanoid.CameraOffset = Vector3.zero
		applyDeadCursorRules()
	end)

	character.DescendantAdded:Connect(function(desc: Instance)
		if isDeadState then
			return
		end
		if desc:IsA("BasePart") and desc.Parent and desc.Parent:IsA("Accessory") then
			desc.LocalTransparencyModifier = 1
		end
	end)
end

if isCharacterAlive(player.Character) then
	applyAliveCameraRules()
else
	applyDeadCursorRules()
end

if player.Character then
	task.spawn(bindCharacter, player.Character)
end

player.CharacterAdded:Connect(function(character: Model)
	task.spawn(bindCharacter, character)
end)

RunService.RenderStepped:Connect(function(dt: number)
	if not camera then
		camera = Workspace.CurrentCamera
		return
	end

	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local rootPart = character and character:FindFirstChild("HumanoidRootPart")

	if not (character and humanoid and humanoid.Health > 0) then
		if not isDeadState then
			clearHiddenParts()
			if humanoid then
				humanoid.CameraOffset = Vector3.zero
			end
			applyDeadCursorRules()
		end
		if UserInputService.MouseBehavior == Enum.MouseBehavior.LockCenter then
			UserInputService.MouseBehavior = Enum.MouseBehavior.Default
		end
		return
	end

	if isDeadState then
		applyAliveCameraRules()
	else
		player.CameraMode = ALIVE_CAMERA_MODE
		player.CameraMinZoomDistance = FIRST_PERSON_ZOOM_MIN
		player.CameraMaxZoomDistance = FIRST_PERSON_ZOOM_MAX
	end

	if not (rootPart and rootPart:IsA("BasePart")) then
		return
	end

	hideCharacterHeadAndAccessories(character)

	local trainModel = Workspace:FindFirstChild("SubwayTrain") :: Model?
	local trainState = trainModel and tostring(trainModel:GetAttribute("TrainState") or "") or ""
	local isMoving = (trainState == "InTunnel") or rootPart.Anchored

	local horizontalSpeed = Vector3.new(rootPart.AssemblyLinearVelocity.X, 0, rootPart.AssemblyLinearVelocity.Z).Magnitude
	local targetBob = Vector3.zero

	if not isMoving and humanoid.FloorMaterial ~= Enum.Material.Air and horizontalSpeed > 1.2 then
		bobTime += dt * BOB_FREQUENCY
		targetBob = Vector3.new(
			math.cos(bobTime * 0.5) * BOB_AMPLITUDE_X,
			math.abs(math.sin(bobTime)) * BOB_AMPLITUDE_Y,
			0
		)
	else
		bobTime = 0
	end

	if isMoving then
		local t = os.clock() * 18
		targetBob = Vector3.new(math.sin(t * 1.7) * 0.02, math.cos(t * 2.3) * 0.03, 0)
	end

	local alpha = math.clamp(dt * BOB_SMOOTHNESS, 0, 1)
	currentBobOffset = currentBobOffset:Lerp(targetBob, alpha)
	humanoid.CameraOffset = currentBobOffset
end)