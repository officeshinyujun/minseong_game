local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui") :: PlayerGui

local RESPAWN_EVENT_NAME = "RequestRespawnEvent"
local RESPAWN_COOLDOWN = 1.0

local screenGui: ScreenGui? = nil
local subtitleLabel: TextLabel? = nil
local spectateLabel: TextLabel? = nil
local prevButton: TextButton? = nil
local nextButton: TextButton? = nil
local retryButton: TextButton? = nil

local isGameOverVisible = false
local isRequestingRespawn = false
local lastClickTime = 0
local diedConnection: RBXScriptConnection? = nil
local spectateIndex = 1
local frozenSpectateCFrame: CFrame? = nil

local function getRespawnEvent(): RemoteEvent?
	local existing = ReplicatedStorage:FindFirstChild(RESPAWN_EVENT_NAME)
	if existing and existing:IsA("RemoteEvent") then
		return existing
	end
	return ReplicatedStorage:WaitForChild(RESPAWN_EVENT_NAME, 8) :: RemoteEvent?
end

local function getAliveTargets(): { { player: Player, humanoid: Humanoid } }
	local targets = {}
	for _, other in ipairs(Players:GetPlayers()) do
		if other ~= player then
			local character = other.Character
			local humanoid = character and character:FindFirstChildOfClass("Humanoid")
			local rootPart = character and character:FindFirstChild("HumanoidRootPart")
			if humanoid and humanoid.Health > 0 and rootPart then
				table.insert(targets, { player = other, humanoid = humanoid })
			end
		end
	end
	return targets
end

local function unlockMousePointer()
	player.CameraMode = Enum.CameraMode.Classic
	UserInputService.MouseBehavior = Enum.MouseBehavior.Default
	UserInputService.MouseIconEnabled = true
end

local function updateSpectateCamera()
	local camera = Workspace.CurrentCamera
	if not camera then
		return
	end

	local targets = getAliveTargets()
	if #targets > 0 then
		if spectateIndex < 1 then
			spectateIndex = #targets
		elseif spectateIndex > #targets then
			spectateIndex = 1
		end

		local current = targets[spectateIndex]
		camera.CameraType = Enum.CameraType.Custom
		camera.CameraSubject = current.humanoid

		if spectateLabel then
			spectateLabel.Text = ("관전 중: %s (%d/%d)"):format(current.player.DisplayName, spectateIndex, #targets)
		end
		if prevButton then
			prevButton.Active = #targets > 1
		end
		if nextButton then
			nextButton.Active = #targets > 1
		end
		return
	end

	if not frozenSpectateCFrame then
		local trainModel = Workspace:FindFirstChild("SubwayTrain") :: Model?
		local trainBody = trainModel and (trainModel.PrimaryPart or trainModel:FindFirstChild("TrainBody"))
		if trainBody and trainBody:IsA("BasePart") then
			frozenSpectateCFrame = CFrame.lookAt(camera.CFrame.Position, trainBody.Position)
		else
			frozenSpectateCFrame = camera.CFrame
		end
	end

	camera.CameraType = Enum.CameraType.Scriptable
	camera.CFrame = frozenSpectateCFrame

	if spectateLabel then
		spectateLabel.Text = "관전 대상 없음 (고정 시점)"
	end
	if prevButton then
		prevButton.Active = false
	end
	if nextButton then
		nextButton.Active = false
	end
end

local function cycleSpectate(delta: number)
	if not isGameOverVisible then
		return
	end
	local targets = getAliveTargets()
	if #targets == 0 then
		updateSpectateCamera()
		return
	end
	spectateIndex = ((spectateIndex - 1 + delta) % #targets) + 1
	updateSpectateCamera()
end

local function triggerRespawnRequest()
	if isRequestingRespawn then
		return
	end
	local now = os.clock()
	if now - lastClickTime < RESPAWN_COOLDOWN then
		return
	end
	lastClickTime = now

	isRequestingRespawn = true
	if retryButton then
		retryButton.Active = false
		retryButton.Text = "재시작 중..."
	end

	local event = getRespawnEvent()
	if event then
		event:FireServer()
	else
		warn("[GameOverController] RequestRespawnEvent를 찾지 못했습니다.")
	end

	task.delay(3.0, function()
		if isGameOverVisible and isRequestingRespawn then
			isRequestingRespawn = false
			if retryButton then
				retryButton.Active = true
				retryButton.Text = "재시작"
			end
		end
	end)
end

local function buildGameOverGui()
	if screenGui and screenGui.Parent then
		return
	end

	local old = playerGui:FindFirstChild("GameOverGui")
	if old then
		old:Destroy()
	end

	local gui = Instance.new("ScreenGui")
	gui.Name = "GameOverGui"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = 999
	gui.Enabled = false
	gui.Parent = playerGui

	local panel = Instance.new("Frame")
	panel.Name = "Panel"
	panel.AnchorPoint = Vector2.new(0.5, 1)
	panel.Position = UDim2.new(0.5, 0, 1, -28)
	panel.Size = UDim2.fromOffset(450, 210)
	panel.BackgroundColor3 = Color3.fromRGB(20, 21, 25)
	panel.BackgroundTransparency = 0.12
	panel.BorderSizePixel = 0
	panel.ZIndex = 10
	panel.Parent = gui

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 12)
	corner.Parent = panel

	local stroke = Instance.new("UIStroke")
	stroke.Color = Color3.fromRGB(145, 38, 38)
	stroke.Thickness = 2
	stroke.Parent = panel

	local title = Instance.new("TextLabel")
	title.Name = "Title"
	title.Size = UDim2.new(1, -32, 0, 42)
	title.Position = UDim2.fromOffset(16, 14)
	title.BackgroundTransparency = 1
	title.Font = Enum.Font.GothamBlack
	title.TextSize = 30
	title.TextColor3 = Color3.fromRGB(235, 72, 72)
	title.Text = "GAME OVER · 관전 모드"
	title.ZIndex = 11
	title.Parent = panel

	local subtitle = Instance.new("TextLabel")
	subtitle.Name = "Subtitle"
	subtitle.Size = UDim2.new(1, -32, 0, 26)
	subtitle.Position = UDim2.fromOffset(16, 56)
	subtitle.BackgroundTransparency = 1
	subtitle.Font = Enum.Font.GothamMedium
	subtitle.TextSize = 14
	subtitle.TextColor3 = Color3.fromRGB(195, 198, 205)
	subtitle.Text = "승객이 생존하지 못했습니다."
	subtitle.ZIndex = 11
	subtitle.Parent = panel

	local spectateText = Instance.new("TextLabel")
	spectateText.Name = "SpectateLabel"
	spectateText.Size = UDim2.new(1, -32, 0, 24)
	spectateText.Position = UDim2.fromOffset(16, 84)
	spectateText.BackgroundTransparency = 1
	spectateText.Font = Enum.Font.Gotham
	spectateText.TextSize = 13
	spectateText.TextColor3 = Color3.fromRGB(150, 205, 255)
	spectateText.Text = "관전 대상 확인 중..."
	spectateText.ZIndex = 11
	spectateText.Parent = panel

	local prevBtn = Instance.new("TextButton")
	prevBtn.Name = "PrevButton"
	prevBtn.Position = UDim2.fromOffset(16, 118)
	prevBtn.Size = UDim2.fromOffset(96, 36)
	prevBtn.BackgroundColor3 = Color3.fromRGB(48, 52, 62)
	prevBtn.BorderSizePixel = 0
	prevBtn.Font = Enum.Font.GothamBold
	prevBtn.TextSize = 14
	prevBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
	prevBtn.Text = "< 이전 (Q)"
	prevBtn.ZIndex = 12
	prevBtn.Parent = panel

	local nextBtn = Instance.new("TextButton")
	nextBtn.Name = "NextButton"
	nextBtn.Position = UDim2.fromOffset(122, 118)
	nextBtn.Size = UDim2.fromOffset(96, 36)
	nextBtn.BackgroundColor3 = Color3.fromRGB(48, 52, 62)
	nextBtn.BorderSizePixel = 0
	nextBtn.Font = Enum.Font.GothamBold
	nextBtn.TextSize = 14
	nextBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
	nextBtn.Text = "다음 (E) >"
	nextBtn.ZIndex = 12
	nextBtn.Parent = panel

	local retryBtn = Instance.new("TextButton")
	retryBtn.Name = "RetryButton"
	retryBtn.Position = UDim2.fromOffset(228, 118)
	retryBtn.Size = UDim2.fromOffset(206, 36)
	retryBtn.BackgroundColor3 = Color3.fromRGB(165, 38, 38)
	retryBtn.BorderSizePixel = 0
	retryBtn.Font = Enum.Font.GothamBold
	retryBtn.TextSize = 15
	retryBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
	retryBtn.Text = "재시작"
	retryBtn.ZIndex = 12
	retryBtn.Visible = false -- 인당 목숨 하나: 재시작 없음, 관전만 (서버도 막는다)
	retryBtn.Active = false
	retryBtn.Parent = panel

	for _, btn in ipairs({ prevBtn, nextBtn, retryBtn }) do
		local btnCorner = Instance.new("UICorner")
		btnCorner.CornerRadius = UDim.new(0, 8)
		btnCorner.Parent = btn
	end

	prevBtn.MouseButton1Click:Connect(function()
		cycleSpectate(-1)
	end)

	nextBtn.MouseButton1Click:Connect(function()
		cycleSpectate(1)
	end)

	retryBtn.MouseButton1Click:Connect(triggerRespawnRequest)

	screenGui = gui
	subtitleLabel = subtitle
	spectateLabel = spectateText
	prevButton = prevBtn
	nextButton = nextBtn
	retryButton = retryBtn
end

local function showGameOver()
	buildGameOverGui()
	if not screenGui then
		return
	end

	isGameOverVisible = true
	isRequestingRespawn = false
	spectateIndex = 1

	local camera = Workspace.CurrentCamera
	frozenSpectateCFrame = camera and camera.CFrame or nil

	if retryButton then
		retryButton.Active = true
		retryButton.Text = "재시작"
	end
	if subtitleLabel then
		local trainModel = Workspace:FindFirstChild("SubwayTrain")
		local stationCount = trainModel and tonumber(trainModel:GetAttribute("StationCount")) or 0
		if stationCount > 0 then
			subtitleLabel.Text = ("%d역에서 탈락했습니다. 관전 중입니다."):format(stationCount)
		else
			subtitleLabel.Text = "승객이 생존하지 못했습니다. 관전 중입니다."
		end
	end

	screenGui.Enabled = true
	unlockMousePointer()
	updateSpectateCamera()
end

local function hideGameOver()
	isGameOverVisible = false
	isRequestingRespawn = false
	frozenSpectateCFrame = nil

	if screenGui then
		screenGui.Enabled = false
	end

	local camera = Workspace.CurrentCamera
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if camera and humanoid then
		camera.CameraType = Enum.CameraType.Custom
		camera.CameraSubject = humanoid
	end
end

local function bindHumanoid(character: Model)
	if diedConnection then
		diedConnection:Disconnect()
		diedConnection = nil
	end

	local humanoid = character:WaitForChild("Humanoid", 10) :: Humanoid?
	if not humanoid then
		return
	end

	if humanoid.Health <= 0 then
		showGameOver()
	else
		hideGameOver()
	end

	diedConnection = humanoid.Died:Connect(function()
		showGameOver()
	end)
end

UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
	if gameProcessed or not isGameOverVisible then
		return
	end
	if input.KeyCode == Enum.KeyCode.Q then
		cycleSpectate(-1)
	elseif input.KeyCode == Enum.KeyCode.E then
		cycleSpectate(1)
	end
end)

buildGameOverGui()

if player.Character then
	task.spawn(bindHumanoid, player.Character)
end

player.CharacterAdded:Connect(function(character: Model)
	hideGameOver()
	task.spawn(bindHumanoid, character)
end)

RunService.RenderStepped:Connect(function()
	if not isGameOverVisible then
		return
	end
	if UserInputService.MouseBehavior ~= Enum.MouseBehavior.Default or not UserInputService.MouseIconEnabled then
		unlockMousePointer()
	end
	updateSpectateCamera()
end)