local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

-- 버린 Tool은 Workspace에 놓이면 PickupPromptServer(유일한 줍기 경로)가 자동으로 E 프롬프트를 붙인다.
-- 스택(Quantity)은 Tool 속성이므로 그대로 보존된다 (스택 전체를 한 번에 버림).
local ItemFactory = require(script.Parent:WaitForChild("ItemFactory"))

-- RemoteEvent 생성
local remotesFolder = ReplicatedStorage:FindFirstChild("Remotes")
if not remotesFolder then
	remotesFolder = Instance.new("Folder")
	remotesFolder.Name = "Remotes"
	remotesFolder.Parent = ReplicatedStorage
end

local dropEvent = remotesFolder:FindFirstChild("DropEquippedTool") :: RemoteEvent?
if not dropEvent then
	dropEvent = Instance.new("RemoteEvent")
	dropEvent.Name = "DropEquippedTool"
	dropEvent.Parent = remotesFolder
end

local DROP_COOLDOWN = 1.2
local DROP_FORWARD_DIST = 3.5
local DROP_HEIGHT = 1.2
local playerLastDrop: { [Player]: number } = {}

local function setToolDescendantsCollide(tool: Tool, canCollide: boolean)
	for _, desc in ipairs(tool:GetDescendants()) do
		if desc:IsA("BasePart") then
			desc.CanCollide = canCollide
		end
	end
end

dropEvent.OnServerEvent:Connect(function(player: Player)
	local now = os.clock()
	local prev = playerLastDrop[player] or 0
	if now - prev < 0.2 then
		return
	end
	playerLastDrop[player] = now

	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local rootPart = character and character:FindFirstChild("HumanoidRootPart")
	if not (character and humanoid and rootPart and humanoid.Health > 0 and rootPart:IsA("BasePart")) then
		return
	end

	-- 서버 기준으로 실제 손에 들고 있는 Tool만 검증
	local equippedTool: Tool? = nil
	for _, child in ipairs(character:GetChildren()) do
		if child:IsA("Tool") then
			equippedTool = child
			break
		end
	end
	if not equippedTool then
		return
	end

	-- 버리기 불가 아이템 표시용 Attribute (예: 열쇠/퀘스트템)
	if equippedTool:GetAttribute("Undroppable") == true then
		return
	end

	-- 재줍기 방지 마킹 후 해제 및 드랍
	equippedTool:SetAttribute("DropCooldownUntil", Workspace:GetServerTimeNow() + DROP_COOLDOWN)
	equippedTool:SetAttribute("LastDroppedBy", player.UserId)

	humanoid:UnequipTools()
	task.wait()

	-- 그 사이 죽거나 Tool이 사라졌으면 중단
	if not equippedTool.Parent or humanoid.Health <= 0 then
		return
	end

	-- UnequipTools 이후에도 캐릭터에 남아 있으면 강제 분리
	if equippedTool.Parent == character then
		equippedTool.Parent = player:FindFirstChildOfClass("Backpack")
	end

	local dropCFrame = rootPart.CFrame * CFrame.new(0, DROP_HEIGHT, -DROP_FORWARD_DIST)
	local handle = equippedTool:FindFirstChild("Handle")
	if handle and handle:IsA("BasePart") then
		-- 바닥 상태(고정 해제 + Handle 충돌)로 만든 뒤 위치/속도를 준다
		ItemFactory.placeInWorld(equippedTool, dropCFrame, false)
		equippedTool.Parent = Workspace
		handle.AssemblyLinearVelocity = rootPart.CFrame.LookVector * 10 + Vector3.new(0, 4, 0)
	else
		ItemFactory.setGroundState(equippedTool, false) -- CanTouch=false 포함
		equippedTool.Parent = Workspace
		if equippedTool.PrimaryPart then
			equippedTool:PivotTo(dropCFrame)
		end
		setToolDescendantsCollide(equippedTool, true)
	end
end)

Players.PlayerRemoving:Connect(function(player: Player)
	playerLastDrop[player] = nil
end)