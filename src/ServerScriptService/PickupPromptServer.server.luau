local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")

local MAX_SLOTS = 5
local PICKUP_HOLD_DURATION = 0
local PICKUP_MAX_DISTANCE = 9
local PICKUP_ACTION_TEXT = "줍기"

local function getToolCount(player: Player): number
	local count = 0

	local backpack = player:FindFirstChildOfClass("Backpack")
	if backpack then
		for _, child in ipairs(backpack:GetChildren()) do
			if child:IsA("Tool") then
				count += 1
			end
		end
	end

	local character = player.Character
	if character then
		for _, child in ipairs(character:GetChildren()) do
			if child:IsA("Tool") then
				count += 1
			end
		end
	end

	return count
end

local function isToolOwnedByAnyPlayer(tool: Tool): boolean
	local parent = tool.Parent
	if not parent then
		return false
	end
	if parent:IsA("Backpack") then
		return true
	end
	if parent:IsA("Model") and Players:GetPlayerFromCharacter(parent) ~= nil then
		return true
	end
	return false
end

local function findPickupAdornee(tool: Tool): BasePart?
	local handle = tool:FindFirstChild("Handle")
	if handle and handle:IsA("BasePart") then
		return handle
	end
	if tool.PrimaryPart then
		return tool.PrimaryPart
	end
	for _, desc in ipairs(tool:GetDescendants()) do
		if desc:IsA("BasePart") then
			return desc
		end
	end
	return nil
end

local function setToolPhysicsForGround(tool: Tool, grounded: boolean)
	for _, desc in ipairs(tool:GetDescendants()) do
		if desc:IsA("BasePart") then
			desc.Anchored = false
			if grounded then
				desc.CanCollide = true
			end
		end
	end
end

local function disableAllPromptsInTool(tool: Tool)
	for _, desc in ipairs(tool:GetDescendants()) do
		if desc:IsA("ProximityPrompt") then
			desc.Enabled = false
		end
	end
end

local function ensurePromptForTool(tool: Tool)
	if isToolOwnedByAnyPlayer(tool) or not tool:IsDescendantOf(Workspace) then
		disableAllPromptsInTool(tool)
		return
	end

	local adornee = findPickupAdornee(tool)
	if not adornee then
		return
	end

	local existing = adornee:FindFirstChild("EPickupPrompt") :: ProximityPrompt?
	if existing then
		existing.Enabled = true
		existing.ObjectText = tool.Name
		return
	end

	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "EPickupPrompt"
	prompt.KeyboardKeyCode = Enum.KeyCode.E
	prompt.GamepadKeyCode = Enum.KeyCode.ButtonX
	prompt.ActionText = PICKUP_ACTION_TEXT
	prompt.ObjectText = tool.Name
	prompt.HoldDuration = PICKUP_HOLD_DURATION
	prompt.MaxActivationDistance = PICKUP_MAX_DISTANCE
	prompt.RequiresLineOfSight = false
	prompt:SetAttribute("IsItemPickup", true)
	prompt.Parent = adornee

	local busy = false
	prompt.Triggered:Connect(function(player: Player)
		if busy then
			return
		end
		if isToolOwnedByAnyPlayer(tool) or not tool:IsDescendantOf(Workspace) then
			prompt.Enabled = false
			return
		end

		local cooldownUntil = tool:GetAttribute("DropCooldownUntil")
		if typeof(cooldownUntil) == "number" and Workspace:GetServerTimeNow() < cooldownUntil then
			return
		end

		if getToolCount(player) >= MAX_SLOTS then
			player:SetAttribute("InventoryFull", true)
			return
		end

		local backpack = player:FindFirstChildOfClass("Backpack")
		if not backpack then
			return
		end

		busy = true
		prompt.Enabled = false
		disableAllPromptsInTool(tool)
		tool:SetAttribute("DropCooldownUntil", nil)
		setToolPhysicsForGround(tool, false)
		tool.Parent = backpack
		player:SetAttribute("InventoryFull", getToolCount(player) >= MAX_SLOTS)
		busy = false
	end)
end

local function refreshToolPrompt(tool: Tool)
	if isToolOwnedByAnyPlayer(tool) or not tool:IsDescendantOf(Workspace) then
		disableAllPromptsInTool(tool)
		return
	end
	ensurePromptForTool(tool)
end

for _, desc in ipairs(Workspace:GetDescendants()) do
	if desc:IsA("Tool") then
		refreshToolPrompt(desc)
	end
end

Workspace.DescendantAdded:Connect(function(desc)
	if desc:IsA("Tool") then
		task.defer(function()
			refreshToolPrompt(desc)
		end)
	elseif desc:IsA("ProximityPrompt") then
		local tool = desc:FindFirstAncestorOfClass("Tool")
		if tool and isToolOwnedByAnyPlayer(tool) then
			desc.Enabled = false
		end
	elseif desc:IsA("BasePart") then
		local tool = desc:FindFirstAncestorOfClass("Tool")
		if tool then
			task.defer(function()
				refreshToolPrompt(tool)
			end)
		end
	end
end)

Players.PlayerAdded:Connect(function(player)
	local function hookContainer(container: Instance)
		container.ChildAdded:Connect(function(child)
			if child:IsA("Tool") then
				disableAllPromptsInTool(child)
			end
		end)
		container.ChildRemoved:Connect(function(child)
			if child:IsA("Tool") then
				task.defer(function()
					refreshToolPrompt(child)
				end)
			end
		end)
	end

	local backpack = player:WaitForChild("Backpack")
	hookContainer(backpack)

	player.CharacterAdded:Connect(function(character)
		hookContainer(character)
		for _, child in ipairs(character:GetChildren()) do
			if child:IsA("Tool") then
				disableAllPromptsInTool(child)
			end
		end
	end)
end)