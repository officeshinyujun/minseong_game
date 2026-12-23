local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")

local FUEL_TOOL_NAME = "FuelTool"
local FUEL_ADD = 20
local MAX_FUEL = 100
local COOLDOWN_SEC = 0.6

local busyPlayers: { [Player]: boolean } = {}

local function resolvePrompt(): ProximityPrompt?
	if script.Parent and script.Parent:IsA("ProximityPrompt") then
		return script.Parent
	end

	local descendantPrompt = script.Parent and script.Parent:FindFirstChildWhichIsA("ProximityPrompt", true)
	if descendantPrompt then
		return descendantPrompt
	end

	local train = Workspace:FindFirstChild("SubwayTrain")
	if train then
		local fuelPrompt = train:FindFirstChild("FuelPrompt", true)
		if fuelPrompt and fuelPrompt:IsA("ProximityPrompt") then
			return fuelPrompt
		end
	end

	return nil
end

local prompt = resolvePrompt()
if not prompt then
	return
end

local function findTrainModel(): Model?
	local direct = Workspace:FindFirstChild("SubwayTrain")
	if direct and direct:IsA("Model") then
		return direct
	end

	for _, desc in ipairs(Workspace:GetDescendants()) do
		if desc:IsA("Model") and desc.Name == "SubwayTrain" then
			return desc
		end
	end

	return nil
end

local function hasEquippedFuelTool(player: Player): boolean
	local char = player.Character
	if not char then
		return false
	end

	for _, child in ipairs(char:GetChildren()) do
		if child:IsA("Tool") and child.Name == FUEL_TOOL_NAME then
			return true
		end
	end

	return false
end

local function consumeEquippedFuelTool(player: Player, expectedName: string): boolean
	local char = player.Character
	if not char then
		return false
	end

	for _, child in ipairs(char:GetChildren()) do
		if child:IsA("Tool") and child.Name == expectedName then
			local ok = pcall(function()
				child.Parent = nil
				child:Destroy()
			end)
			return ok
		end
	end

	return false
end

local function syncPromptState(fuel: number)
	if fuel >= MAX_FUEL then
		prompt.ActionText = "연료 가득 참"
	else
		prompt.ActionText = "연료 주입"
	end
end

prompt.Triggered:Connect(function(player: Player)
	if busyPlayers[player] then
		return
	end
	busyPlayers[player] = true

	local ok = pcall(function()
		local train = findTrainModel()
		if not train then
			return
		end

		local current = tonumber(train:GetAttribute("Fuel")) or 0
		if current >= MAX_FUEL then
			syncPromptState(current)
			return
		end

		if not hasEquippedFuelTool(player) then
			prompt.ActionText = "FuelTool을 손에 드세요"
			return
		end

		if not consumeEquippedFuelTool(player, FUEL_TOOL_NAME) then
			return
		end

		local latestFuel = tonumber(train:GetAttribute("Fuel")) or current
		local nextFuel = math.clamp(latestFuel + FUEL_ADD, 0, MAX_FUEL)
		train:SetAttribute("Fuel", nextFuel)
		syncPromptState(nextFuel)
	end)

	if not ok then
		busyPlayers[player] = nil
		return
	end

	task.delay(COOLDOWN_SEC, function()
		busyPlayers[player] = nil
		if prompt and prompt.Parent then
			local train = findTrainModel()
			local fuel = train and (tonumber(train:GetAttribute("Fuel")) or 0) or 0
			syncPromptState(fuel)
		end
	end)
end)