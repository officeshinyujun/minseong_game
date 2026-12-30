-- Studio 전용 "잡히기 테스트" 버튼. 1인칭에서는 마우스가 고정되므로 T 키로도 누를 수 있다.
-- 처리: MonsterCatchServer. 게시된 게임에서는 아무것도 만들지 않는다.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

if not RunService:IsStudio() then
	return
end

local Kit = require(script.Parent:WaitForChild("UiKit") :: ModuleScript)

local debugCatch = ReplicatedStorage:WaitForChild("DebugCatchEvent") :: RemoteEvent
local playerGui = Players.LocalPlayer:WaitForChild("PlayerGui")

local gui = Instance.new("ScreenGui")
gui.Name = "DebugCatchGui"
gui.ResetOnSpawn = false
gui.Parent = playerGui
Kit.bindHud(gui) -- 로비·게임 오버에서는 다른 HUD 와 함께 숨긴다

local button = Kit.button(gui, 0, 0, 170, 44, "잡히기 테스트 [T]", 14, "danger")
button.Position = UDim2.new(0, 16, 0.4, 0)

local function request()
	debugCatch:FireServer()
end

button.Activated:Connect(request)

UserInputService.InputBegan:Connect(function(input, gameProcessed)
	if not gameProcessed and input.KeyCode == Enum.KeyCode.T then
		request()
	end
end)
