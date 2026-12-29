local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Kit = require(script.Parent:WaitForChild("UiKit") :: ModuleScript)
local C, F = Kit.Color, Kit.Font

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui") :: PlayerGui

local screenGui: ScreenGui? = nil
local subtitleLabel: TextLabel? = nil
local spectateLabel: TextLabel? = nil
local prevButton: TextButton? = nil
local nextButton: TextButton? = nil
local reviveButton: TextButton? = nil

local isGameOverVisible = false
local isRequestingRevive = false
local diedConnection: RBXScriptConnection? = nil
local spectateIndex = 1
local frozenSpectateCFrame: CFrame? = nil
local compact = false
local subtitleText = "승객이 생존하지 못했습니다."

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
			Kit.setEnabled(prevButton, #targets > 1)
		end
		if nextButton then
			Kit.setEnabled(nextButton, #targets > 1)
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
		spectateLabel.Text = if compact then "관전 대상 없음\n(고정 시점)" else "관전 대상 없음 (고정 시점)"
	end
	if prevButton then
		Kit.setEnabled(prevButton, false)
	end
	if nextButton then
		Kit.setEnabled(nextButton, false)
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

-- 부활 버튼 상태: 서버가 정한 플레이어 어트리뷰트 ReviveMode로 결정
-- "Real" = 실제 결제, "StudioFake" = Studio 테스트(결제 없음), 그 외 = 상품 미설정
local REVIVE_LABEL = "50 Robux로 부활"

local function refreshReviveButton()
	local btn = reviveButton
	if not btn then
		return
	end
	local mode = player:GetAttribute("ReviveMode")
	if mode == "Real" then
		btn.Text = isRequestingRevive and "결제 진행 중..." or REVIVE_LABEL
		Kit.setStyle(btn, "primary")
		Kit.setEnabled(btn, not isRequestingRevive)
	elseif mode == "StudioFake" then
		btn.Text = isRequestingRevive and "부활 중..." or "부활 (Studio 테스트)"
		Kit.setStyle(btn, "primary")
		Kit.setEnabled(btn, not isRequestingRevive)
	else
		btn.Text = REVIVE_LABEL .. " (상품 미설정)"
		Kit.setStyle(btn, "secondary")
		Kit.setEnabled(btn, false)
	end
end

local function getReviveRemote(): RemoteEvent?
	local remotes = ReplicatedStorage:WaitForChild("Remotes", 8)
	local remote = remotes and remotes:WaitForChild("RequestRevive", 8)
	return (remote and remote:IsA("RemoteEvent")) and remote or nil
end

local function resetReviveRequest()
	isRequestingRevive = false
	refreshReviveButton()
end

local function triggerReviveRequest()
	if isRequestingRevive or not isGameOverVisible then
		return
	end
	local mode = player:GetAttribute("ReviveMode")
	if mode ~= "Real" and mode ~= "StudioFake" then
		return
	end

	isRequestingRevive = true
	refreshReviveButton()

	local remote = getReviveRemote()
	if remote then
		remote:FireServer()
	else
		warn("[GameOverController] RequestRevive를 찾지 못했습니다.")
	end

	-- 취소/실패해도 버튼이 영구히 잠기지 않도록 안전 타임아웃
	task.delay(15, function()
		if isGameOverVisible and isRequestingRevive then
			resetReviveRequest()
		end
	end)
end

-- 데스크톱 480 패널, 휴대폰 가로는 560 패널(버튼 한 줄)
local function buildPanel(gui: ScreenGui, scale: number)
	gui:ClearAllChildren()

	local function pick<T>(desktop: T, phone: T): T
		return if compact then phone else desktop
	end

	local width, height = pick(480, 560), pick(216, 124)
	local holder, holderScale = Kit.holder(gui, Vector2.new(0.5, 1), width, height)
	holderScale.Scale = scale
	holder.Position = UDim2.new(0.5, 0, 1, -pick(24, 8) * scale)

	local panel = Kit.frame(holder, 0, 0, width, height, {
		color = C.surface1,
		radius = 12,
		stroke = C.dangerLine,
		thickness = 2,
	})
	panel.Name = "Panel"
	panel.Active = true

	local center = Enum.TextXAlignment.Center
	Kit.label(panel, 0, pick(21, 14), width, pick(34, 24), "GAME OVER · 관전 모드", pick(28, 18), {
		color = C.danger,
		font = F.semibold,
		align = center,
	})
	local subtitle = Kit.label(panel, 0, pick(59, 41), width, 18, subtitleText, pick(14, 12), {
		color = C.secondary,
		font = F.regular,
		align = center,
	})

	local rowY = pick(91, 67)
	local buttonW, groupW, edge = pick(112, 64), pick(440, 264), pick(20, 12)
	local prevBtn = Kit.button(panel, edge, rowY, buttonW, 44, pick("< 이전 (Q)", "< 이전"), 14, "secondary")
	local spectateText = Kit.label(panel, edge + buttonW, rowY, groupW - buttonW * 2, 44, "관전 대상 확인 중...", pick(14, 12), {
		color = C.info,
		align = center,
	})
	spectateText.RichText = false -- 표시 이름은 그대로
	spectateText.TextTruncate = Enum.TextTruncate.AtEnd
	local nextBtn = Kit.button(panel, edge + groupW - buttonW, rowY, buttonW, 44, pick("다음 (E) >", "다음 >"), 14, "secondary")

	-- 부활 버튼 (재시작은 없음: 인당 목숨 하나, 서버도 막는다)
	local reviveBtn = Kit.button(
		panel,
		pick(20, 284),
		pick(147, rowY),
		pick(440, 264),
		pick(48, 44),
		REVIVE_LABEL,
		pick(18, 14),
		"primary"
	)

	prevBtn.Activated:Connect(function()
		cycleSpectate(-1)
	end)
	nextBtn.Activated:Connect(function()
		cycleSpectate(1)
	end)
	reviveBtn.Activated:Connect(triggerReviveRequest)

	subtitleLabel = subtitle
	spectateLabel = spectateText
	prevButton = prevBtn
	nextButton = nextBtn
	reviveButton = reviveBtn
	refreshReviveButton()
end

local function buildGameOverGui()
	if screenGui and screenGui.Parent then
		return
	end

	local old = playerGui:FindFirstChild("GameOverGui")
	if old then
		old:Destroy()
	end

	local gui = Kit.screen("GameOverGui", 999)
	gui.Enabled = false
	screenGui = gui

	Kit.onLayout(gui, function(nowCompact: boolean, scale: number)
		compact = nowCompact
		buildPanel(gui, scale)
	end)
end

local function showGameOver()
	buildGameOverGui()
	if not screenGui then
		return
	end

	isGameOverVisible = true
	isRequestingRevive = false
	spectateIndex = 1

	local camera = Workspace.CurrentCamera
	frozenSpectateCFrame = camera and camera.CFrame or nil

	local trainModel = Workspace:FindFirstChild("SubwayTrain")
	local stationCount = trainModel and tonumber(trainModel:GetAttribute("StationCount")) or 0
	if stationCount > 0 then
		subtitleText = ("%d역에서 탈락했습니다. 관전 중입니다."):format(stationCount)
	else
		subtitleText = "승객이 생존하지 못했습니다. 관전 중입니다."
	end
	if subtitleLabel then
		subtitleLabel.Text = subtitleText
	end

	refreshReviveButton()
	screenGui.Enabled = true
	unlockMousePointer()
	updateSpectateCamera()
end

local function hideGameOver()
	isGameOverVisible = false
	isRequestingRevive = false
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

player:GetAttributeChangedSignal("ReviveMode"):Connect(refreshReviveButton)

-- 결제창이 닫혔을 때(취소 포함) 버튼을 풀어 준다. 구매 성공이면 서버가 곧 부활시키므로 잠시 둔다.
pcall(function()
	MarketplaceService.PromptProductPurchaseFinished:Connect(function(userId: number, _productId: number, isPurchased: boolean)
		if userId ~= player.UserId then
			return
		end
		if not isPurchased then
			resetReviveRequest()
		end
	end)
end)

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