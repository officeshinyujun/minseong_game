local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")

local BATTERY_TOOL_NAME = "Battery"
local FLASHLIGHT_TOOL_NAMES = {
	["Flashlight"] = true,
	["flashlight"] = true,
	["손전등"] = true,
}

local BATTERY_ATTR = "Battery"
local MAX_ATTR = "MaxBattery"
local INFINITE_ATTR = "InfiniteBattery"
local DEFAULT_MAX_BATTERY = 100
-- 배터리 아이템 1개당 충전량 (절대값, MaxBattery까지만 채워짐). 희소성을 위해 40으로 설정.
local BATTERY_CHARGE = 40
local USE_COOLDOWN = 0.4

local busyTools: { [Tool]: boolean } = {}

-- 월드/상점 쪽 배터리 도구는 이름이 "Battery"이거나 ItemType 어트리뷰트가 "Battery"
local function isBatteryItem(inst: Instance): boolean
	return inst:IsA("Tool") and (inst.Name == BATTERY_TOOL_NAME or inst:GetAttribute("ItemType") == "Battery")
end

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

	-- 닳지 않는 손전등(게임패스)은 배터리 아이템을 소모하지 않음
	if flashlight:GetAttribute(INFINITE_ATTR) == true then
		return
	end

	local maxBattery = flashlight:GetAttribute(MAX_ATTR)
	if typeof(maxBattery) ~= "number" or maxBattery <= 0 then
		maxBattery = DEFAULT_MAX_BATTERY
	end

	local currentBattery = flashlight:GetAttribute(BATTERY_ATTR)
	if typeof(currentBattery) ~= "number" then
		currentBattery = 0
	end

	-- 이미 가득 찼으면 소모하지 않음
	if currentBattery >= maxBattery then
		return
	end

	busyTools[Battery] = true

	local nextBattery = math.min(maxBattery, currentBattery + BATTERY_CHARGE)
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
	if not isBatteryItem(tool) then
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
	if isBatteryItem(desc) then
		hookBattery(desc)
	end
end

Workspace.DescendantAdded:Connect(function(desc)
	if isBatteryItem(desc) then
		task.defer(hookBattery, desc)
	end
end)

Players.PlayerAdded:Connect(function(player)
	local function bindContainer(container: Instance)
		container.ChildAdded:Connect(function(child)
			if isBatteryItem(child) then
				hookBattery(child)
			end
		end)
	end

	local backpack = player:WaitForChild("Backpack")
	bindContainer(backpack)

	player.CharacterAdded:Connect(function(character)
		bindContainer(character)
		for _, child in ipairs(character:GetChildren()) do
			if isBatteryItem(child) then
				hookBattery(child)
			end
		end
	end)
end)