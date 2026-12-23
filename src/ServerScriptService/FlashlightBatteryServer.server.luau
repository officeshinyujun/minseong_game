local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")

local BATTERY_TOOL_NAME = "Battery"
local FLASHLIGHT_TOOL_NAMES = {
	["Flashlight"] = true,
	["flashlight"] = true,
	["손전등"] = true,
}

local BATTERY_ATTR = "Battery"
local MAX_BATTERY = 100
local REFILL_AMOUNT = 50
local USE_COOLDOWN = 0.4

local busyTools: { [Tool]: boolean } = {}

local function findFlashlight(player: Player): Tool?
	local character = player.Character
	if character then
		for _, child in ipairs(character:GetChildren()) do
			if child:IsA("Tool") and (FLASHLIGHT_TOOL_NAMES[child.Name] or child:GetAttribute("IsFlashlight") == true) then
				return child
			end
		end
	end

	local backpack = player:FindFirstChildOfClass("Backpack")
	if backpack then
		for _, child in ipairs(backpack:GetChildren()) do
			if child:IsA("Tool") and (FLASHLIGHT_TOOL_NAMES[child.Name] or child:GetAttribute("IsFlashlight") == true) then
				return child
			end
		end
	end

	return nil
end

local function useBattery(player: Player, Battery: Tool)
	if busyTools[Battery] then
		return
	end

	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not (character and humanoid and humanoid.Health > 0) then
		return
	end

	if Battery.Parent ~= character then
		return
	end

	local flashlight = findFlashlight(player)
	if not flashlight then
		return
	end

	local currentBattery = flashlight:GetAttribute(BATTERY_ATTR)
	if typeof(currentBattery) ~= "number" then
		currentBattery = 0
	end

	-- 이미 가득 찼으면 소모하지 않음
	if currentBattery >= MAX_BATTERY then
		return
	end

	busyTools[Battery] = true

	local nextBattery = math.min(MAX_BATTERY, currentBattery + REFILL_AMOUNT)
	flashlight:SetAttribute(BATTERY_ATTR, nextBattery)

	local qty = Battery:GetAttribute("Quantity")
	if typeof(qty) == "number" and qty > 1 then
		Battery:SetAttribute("Quantity", qty - 1)
		task.delay(USE_COOLDOWN, function()
			busyTools[Battery] = nil
		end)
		return
	end

	humanoid:UnequipTools()
	Battery:Destroy()
	busyTools[Battery] = nil
end

local function hookBattery(tool: Tool)
	if not tool:IsA("Tool") or tool.Name ~= BATTERY_TOOL_NAME then
		return
	end
	if tool:GetAttribute("BatteryHooked") == true then
		return
	end
	tool:SetAttribute("BatteryHooked", true)

	tool.Activated:Connect(function()
		local character = tool.Parent
		if not (character and character:IsA("Model")) then
			return
		end
		local player = Players:GetPlayerFromCharacter(character)
		if not player then
			return
		end
		useBattery(player, tool)
	end)
end

for _, desc in ipairs(Workspace:GetDescendants()) do
	if desc:IsA("Tool") and desc.Name == BATTERY_TOOL_NAME then
		hookBattery(desc)
	end
end

Workspace.DescendantAdded:Connect(function(desc)
	if desc:IsA("Tool") and desc.Name == BATTERY_TOOL_NAME then
		task.defer(hookBattery, desc)
	end
end)

Players.PlayerAdded:Connect(function(player)
	local function bindContainer(container: Instance)
		container.ChildAdded:Connect(function(child)
			if child:IsA("Tool") and child.Name == BATTERY_TOOL_NAME then
				hookBattery(child)
			end
		end)
	end

	local backpack = player:WaitForChild("Backpack")
	bindContainer(backpack)

	player.CharacterAdded:Connect(function(character)
		bindContainer(character)
		for _, child in ipairs(character:GetChildren()) do
			if child:IsA("Tool") and child.Name == BATTERY_TOOL_NAME then
				hookBattery(child)
			end
		end
	end)
end)