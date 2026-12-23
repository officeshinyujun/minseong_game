local Workspace = game:GetService("Workspace")
local Players = game:GetService("Players")

local PROMPT_NAME = "PickupPrompt"
local PICKUP_COOLDOWN = 0.5

local busyTools: { [Tool]: boolean } = {}

-- 바닥에 놓인 [Tool]이 떨어지거나 굴러가지 않게 [Part] 고정 상태 조절
local function setToolAnchored(tool: Tool, anchored: boolean)
	for _, desc in ipairs(tool:GetDescendants()) do
		if desc:IsA("BasePart") then
			desc.Anchored = anchored
		end
	end
end

-- 줍기용 [ProximityPrompt]가 없으면 생성
local function ensurePickupPrompt(tool: Tool): ProximityPrompt?
	local handle = tool:FindFirstChild("Handle")
	if not handle or not handle:IsA("BasePart") then
		return nil
	end

	local existing = tool:FindFirstChild(PROMPT_NAME)
	if existing and existing:IsA("ProximityPrompt") then
		return existing
	end

	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = PROMPT_NAME
	prompt.ActionText = "줍기"
	prompt.ObjectText = tool.Name
	prompt.HoldDuration = 0
	prompt.MaxActivationDistance = 10
	prompt.RequiresLineOfSight = false
	prompt.Parent = tool

	return prompt
end

-- [Tool]이 역의 SpawnedEntities [Folder] 안에 있는지 확인
local function isSpawnedStationTool(tool: Tool): boolean
	local parent = tool.Parent
	return parent ~= nil and parent:IsA("Folder") and parent.Name == "SpawnedEntities"
end

local function bindToolPickup(tool: Tool)
	if not isSpawnedStationTool(tool) then
		return
	end

	local prompt = ensurePickupPrompt(tool)
	if not prompt then
		return
	end

	-- 바닥에 놓인 상태에서는 떠 있거나 굴러가지 않게 고정
	setToolAnchored(tool, true)

	prompt.Triggered:Connect(function(player: Player)
		if busyTools[tool] then
			return
		end
		if not isSpawnedStationTool(tool) then
			return
		end

		local backpack = player:FindFirstChildOfClass("Backpack")
		local character = player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")

		if not backpack or not humanoid or humanoid.Health <= 0 then
			return
		end

		busyTools[tool] = true
		prompt.Enabled = false

		-- 플레이어 [Backpack]으로 넘기기 전 물리 고정 해제
		setToolAnchored(tool, false)
		tool.Parent = backpack

		-- [Tool]이 인벤토리로 이동했으므로 프롬프트 제거
		prompt:Destroy()

		task.delay(PICKUP_COOLDOWN, function()
			busyTools[tool] = nil
		end)
	end)

	tool.Destroying:Connect(function()
		busyTools[tool] = nil
	end)
end

-- 이미 배치된 [Tool] 연결
for _, desc in ipairs(Workspace:GetDescendants()) do
	if desc:IsA("Tool") then
		bindToolPickup(desc)
	end
end

-- 역이 새로 생성될 때 SpawnedEntities [Folder]에 들어오는 [Tool] 자동 연결
Workspace.DescendantAdded:Connect(function(desc: Instance)
	if desc:IsA("Tool") then
		-- [Tool] 내부 Handle [Part]와 하위 객체가 복제될 시간을 아주 잠깐 확보
		task.defer(function()
			if desc.Parent then
				bindToolPickup(desc)
			end
		end)
	end
end)