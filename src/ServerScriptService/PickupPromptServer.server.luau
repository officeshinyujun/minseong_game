-- PickupPromptServer: 월드에 놓인 Tool을 줍는 "단 하나의" 경로.
--   * Workspace 안에 놓인(플레이어가 들고 있지 않은) Tool의 Handle에 ProximityPrompt "EPickupPrompt"(E, 짧게 누르기)를 붙인다.
--   * 5칸 제한 + 타입별 스택(Quantity)은 ItemFactory.giveTool 이 처리한다.
--   * 가득 차면 거부하고 플레이어 Attribute InventoryFull=true, InventoryFullPing(+1)로 UI에 알린다.
--   * 대체된 스크립트: ToolPickupManager(PickupPrompt), InventoryLimitServer의 프롬프트 후킹 -> 더는 프롬프트를 만들거나 연결하지 않는다.
-- 버려진 Tool(DropToolServer, 괴물이 못 먹는 오버플로 드롭)도 Workspace로 돌아오면 자동으로 다시 줍기 가능해진다.

local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")

local ItemFactory = require(script.Parent:WaitForChild("ItemFactory"))

local PROMPT_NAME = "EPickupPrompt"
local PICKUP_HOLD_DURATION = 0.3
local PICKUP_MAX_DISTANCE = 9
local DISTANCE_SLACK = 5 -- 서버 거리 검증 여유 (지연 대비)
local ACTION_TEXT = "줍기"

local tracked: { [Tool]: RBXScriptConnection } = {}

local function isHeldByCharacter(tool: Tool): boolean
	local parent = tool.Parent
	if not parent then
		return false
	end
	if parent:IsA("Backpack") then
		return true
	end
	if parent:IsA("Model") and parent:FindFirstChildOfClass("Humanoid") then
		return true
	end
	return false
end

local function isWorldPickup(tool: Tool): boolean
	if not tool.Parent or not tool:IsDescendantOf(Workspace) then
		return false
	end
	if isHeldByCharacter(tool) then
		return false
	end
	if tool:GetAttribute("NoPickup") == true then
		return false
	end
	return true
end

local function findHandle(tool: Tool): BasePart?
	local handle = tool:FindFirstChild("Handle")
	if handle and handle:IsA("BasePart") then
		return handle
	end
	return tool:FindFirstChildWhichIsA("BasePart", true)
end

local function objectTextFor(tool: Tool): string
	local name = tool:GetAttribute("DisplayName")
	local text = (typeof(name) == "string" and name ~= "") and name or tool.Name
	local qty = ItemFactory.getQuantity(tool)
	if qty > 1 then
		text = ("%s x%d"):format(text, qty)
	end
	return text
end

local function markFull(player: Player)
	player:SetAttribute("InventoryFull", true)
	player:SetAttribute("InventoryFullPing", (tonumber(player:GetAttribute("InventoryFullPing")) or 0) + 1)
end

local function onTriggered(player: Player, tool: Tool, handle: BasePart)
	if not isWorldPickup(tool) then
		return
	end

	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if not (humanoid and humanoid.Health > 0 and root and root:IsA("BasePart")) then
		return
	end
	if (root.Position - handle.Position).Magnitude > PICKUP_MAX_DISTANCE + DISTANCE_SLACK then
		return
	end

	local cooldownUntil = tool:GetAttribute("DropCooldownUntil")
	if typeof(cooldownUntil) == "number" and Workspace:GetServerTimeNow() < cooldownUntil then
		return
	end

	-- 이 함수 안에는 yield가 없다: 같은 프레임에 두 명이 눌러도 두 번째는 위의 isWorldPickup에서 걸러진다.
	local ok, _reason = ItemFactory.giveTool(player, tool)
	if not ok then
		markFull(player) -- "Full" / "StackFull" 모두 가득 참 피드백 (프롬프트는 그대로 남는다)
		return
	end

	player:SetAttribute("InventoryFull", ItemFactory.getToolCount(player) >= ItemFactory.MAX_SLOTS)
end

local function refresh(tool: Tool)
	local handle = findHandle(tool)
	if not handle then
		return
	end

	local existing = handle:FindFirstChild(PROMPT_NAME)

	if not isWorldPickup(tool) then
		if existing then
			existing:Destroy()
		end
		return
	end

	if existing and existing:IsA("ProximityPrompt") then
		existing.ObjectText = objectTextFor(tool)
		return
	end

	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = PROMPT_NAME
	prompt.KeyboardKeyCode = Enum.KeyCode.E
	prompt.GamepadKeyCode = Enum.KeyCode.ButtonX
	prompt.ActionText = ACTION_TEXT
	prompt.ObjectText = objectTextFor(tool)
	prompt.HoldDuration = PICKUP_HOLD_DURATION
	prompt.MaxActivationDistance = PICKUP_MAX_DISTANCE
	prompt.RequiresLineOfSight = false
	prompt.Parent = handle

	prompt.Triggered:Connect(function(player: Player)
		onTriggered(player, tool, handle)
	end)
end

local function track(tool: Tool)
	if tracked[tool] then
		refresh(tool)
		return
	end
	local conn = tool.AncestryChanged:Connect(function()
		if tool.Parent then
			refresh(tool)
		end
	end)
	tracked[tool] = conn
	tool.Destroying:Connect(function()
		local c = tracked[tool]
		if c then
			c:Disconnect()
		end
		tracked[tool] = nil
	end)
	-- Quantity/DisplayName이 바뀌면 프롬프트 문구 갱신 (재줍기 포함)
	tool.AttributeChanged:Connect(function(attr: string)
		if attr == "Quantity" or attr == "DisplayName" then
			refresh(tool)
		end
	end)
	refresh(tool)
end

-- Handle이 늦게 복제되는 경우를 위해 한 틱 뒤에 연결한다
local function onToolSeen(tool: Tool)
	task.defer(function()
		if tool.Parent then
			track(tool)
		end
	end)
end

for _, desc in ipairs(Workspace:GetDescendants()) do
	if desc:IsA("Tool") then
		onToolSeen(desc)
	end
end

Workspace.DescendantAdded:Connect(function(desc: Instance)
	if desc:IsA("Tool") then
		onToolSeen(desc)
	end
end)

Players.PlayerAdded:Connect(function(player: Player)
	player:SetAttribute("InventoryFull", false)
end)
