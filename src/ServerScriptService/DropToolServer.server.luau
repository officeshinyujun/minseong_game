local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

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
	equippedTool:SetAttribute("DropCooldownUntil", workspace:GetServerTimeNow() + DROP_COOLDOWN)
	equippedTool:SetAttribute("LastDroppedBy", player.UserId)

	humanoid:UnequipTools()
	task.wait()

	-- UnequipTools 이후에도 캐릭터에 남아 있으면 강제 분리
	if equippedTool.Parent == character then
		equippedTool.Parent = player:FindFirstChildOfClass("Backpack")
	end

	if equippedTool.Parent and equippedTool.Parent:IsA("Backpack") then
		equippedTool.Parent = Workspace
	end

	local dropCFrame = rootPart.CFrame * CFrame.new(0, DROP_HEIGHT, -DROP_FORWARD_DIST)
	local handle = equippedTool:FindFirstChild("Handle")
	if handle and handle:IsA("BasePart") then
		handle.Anchored = false
		handle.CFrame = dropCFrame
		handle.AssemblyLinearVelocity = rootPart.CFrame.LookVector * 10 + Vector3.new(0, 4, 0)
	elseif equippedTool.PrimaryPart then
		equippedTool:PivotTo(dropCFrame)
	end

	setToolDescendantsCollide(equippedTool, true)
end)

Players.PlayerRemoving:Connect(function(player: Player)
	playerLastDrop[player] = nil
end)