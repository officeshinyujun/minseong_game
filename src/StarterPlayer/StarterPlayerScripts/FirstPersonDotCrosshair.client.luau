local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Kit = require(script.Parent:WaitForChild("UiKit") :: ModuleScript)

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")
local camera = workspace.CurrentCamera

-- 중앙 점 스타일 설정
local DOT_SIZE = 6 -- 픽셀 단위 크기
local DOT_COLOR = Color3.fromRGB(255, 255, 255)
local DOT_TRANSPARENCY = 0.15
local STROKE_COLOR = Color3.fromRGB(0, 0, 0)
local STROKE_TRANSPARENCY = 0.45

-- 화면 중앙 크로스헤어 GUI 생성
local screenGui = Instance.new("ScreenGui")
screenGui.Name = "FirstPersonDotGui"
screenGui.ResetOnSpawn = false
screenGui.IgnoreGuiInset = true -- 상단바 오프셋 무시하고 진짜 화면 정중앙에 배치
screenGui.DisplayOrder = 50
screenGui.Parent = playerGui
Kit.bindHud(screenGui)

local dotFrame = Instance.new("Frame")
dotFrame.Name = "CenterDot"
dotFrame.AnchorPoint = Vector2.new(0.5, 0.5)
dotFrame.Position = UDim2.fromScale(0.5, 0.5)
dotFrame.Size = UDim2.fromOffset(DOT_SIZE, DOT_SIZE)
dotFrame.BackgroundColor3 = DOT_COLOR
dotFrame.BackgroundTransparency = DOT_TRANSPARENCY
dotFrame.BorderSizePixel = 0
dotFrame.Visible = false
dotFrame.Parent = screenGui

local corner = Instance.new("UICorner")
corner.CornerRadius = UDim.new(1, 0)
corner.Parent = dotFrame

local stroke = Instance.new("UIStroke")
stroke.Color = STROKE_COLOR
stroke.Transparency = STROKE_TRANSPARENCY
stroke.Thickness = 1
stroke.Parent = dotFrame

-- 현재 1인칭 여부 판별
local function isFirstPerson(): boolean
	local currentCam = workspace.CurrentCamera
	if not currentCam then
		return false
	end

	local character = player.Character
	local head = character and character:FindFirstChild("Head")
	if head and head:IsA("BasePart") then
		local dist = (currentCam.CFrame.Position - head.Position).Magnitude
		return dist < 2.2
	end

	return player.CameraMode == Enum.CameraMode.LockFirstPerson
end

local lastFirstPersonState: boolean? = nil

local function setCursorIconHidden(hidden: boolean)
	-- 기본 커서 아이콘을 투명 이미지로 교체(마우스 락 유지)
	pcall(function()
		UserInputService.MouseIconEnabled = not hidden
	end)
	local mouse = player:GetMouse()
	if mouse then
		mouse.Icon = hidden and "rbxassetid://0" or ""
	end
end

RunService.RenderStepped:Connect(function()
	-- 로비/하는 법 창이 열려 있으면 점을 숨기고 커서를 보여 준다 (UiKit.setWindow)
	local firstPerson = isFirstPerson() and player:GetAttribute("UiWindowOpen") ~= true
	dotFrame.Visible = firstPerson

	if firstPerson ~= lastFirstPersonState then
		lastFirstPersonState = firstPerson
		setCursorIconHidden(firstPerson)
	end
end)

player.AncestryChanged:Connect(function()
	if not player:IsDescendantOf(game) then
		setCursorIconHidden(false)
	end
end)