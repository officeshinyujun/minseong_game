local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Kit = require(script.Parent:WaitForChild("UiKit") :: ModuleScript)

local player = Players.LocalPlayer

-- RemoteEvent 확보 (서버 스크립트가 먼저 만들거나 대기)
local remotesFolder = ReplicatedStorage:WaitForChild("Remotes", 10)
local dropEvent: RemoteEvent? = remotesFolder and remotesFolder:FindFirstChild("DropEquippedTool") :: RemoteEvent?

local lastDropTime = 0
local DROP_DEBOUNCE = 0.25

local function findEquippedTool(): Tool?
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not (character and humanoid) or humanoid.Health <= 0 then
		return nil
	end
	return character:FindFirstChildOfClass("Tool")
end

local function drop()
	-- 인벤토리 메뉴 열림 중엔 오작동 방지 (필요 시 제거 가능)
	if player:GetAttribute("InventoryOpen") == true then
		return
	end

	local now = os.clock()
	if now - lastDropTime < DROP_DEBOUNCE then
		return
	end

	-- 현재 장착 중인 Tool 확인
	if not findEquippedTool() then
		return
	end

	if not dropEvent then
		local folder = ReplicatedStorage:FindFirstChild("Remotes")
		dropEvent = folder and folder:FindFirstChild("DropEquippedTool") :: RemoteEvent?
	end

	if dropEvent then
		lastDropTime = now
		dropEvent:FireServer()
	end
end

Kit.actions.drop = drop
Kit.actions.canDrop = function(): boolean
	local tool = findEquippedTool()
	return tool ~= nil and tool:GetAttribute("Undroppable") ~= true -- 서버가 버리기를 막는 도구(손전등)
end

UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
	if gameProcessed or input.KeyCode ~= Enum.KeyCode.G then
		return
	end
	drop()
end)
