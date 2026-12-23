local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")
local Workspace = game:GetService("Workspace")

local TRAIN_MODEL = require(script.Parent:WaitForChild("WaitForTrain"))() :: Model
local TRAIN_STATUS_EVENT = ReplicatedStorage:FindFirstChild("TrainStatusEvent") :: RemoteEvent?

local TOOL_NAME = "FuelCanTool"
local FUEL_PORT_NAME = "FuelPort"
local FUEL_PROMPT_NAME = "FuelPrompt"

local MAX_FUEL = 100
local DEFAULT_FUEL_AMOUNT = 25
local CANS_PER_STATION = 2
local PICKUP_COOLDOWN = 0.8
local REFUEL_COOLDOWN = 1.0

local playerPickupCooldown: { [Player]: number } = {}
local playerRefuelCooldown: { [Player]: number } = {}
local boundPortPrompts: { [ProximityPrompt]: boolean } = {}
local populatedStations: { [Model]: boolean } = {}

if TRAIN_MODEL:GetAttribute("Fuel") == nil then
	TRAIN_MODEL:SetAttribute("Fuel", 30)
end

local function getFuel(): number
	return math.clamp(tonumber(TRAIN_MODEL:GetAttribute("Fuel")) or 0, 0, MAX_FUEL)
end

local function setFuel(value: number)
	TRAIN_MODEL:SetAttribute("Fuel", math.clamp(value, 0, MAX_FUEL))
end

local function notifyPlayer(player: Player, message: string)
	if TRAIN_STATUS_EVENT then
		local stateName = tostring(TRAIN_MODEL:GetAttribute("TrainState") or "Boarding")
		local stationCount = tonumber(TRAIN_MODEL:GetAttribute("StationCount")) or 0
		TRAIN_STATUS_EVENT:FireClient(player, stateName, message, stationCount, 2)
	end
end

local function getTemplateTool(): Tool
	local toolsFolder = ServerStorage:FindFirstChild("Tools")
	if toolsFolder then
		local found = toolsFolder:FindFirstChild(TOOL_NAME)
		if found and found:IsA("Tool") then
			return found
		end
	end

	local fallback = ServerStorage:FindFirstChild(TOOL_NAME)
	if fallback and fallback:IsA("Tool") then
		return fallback
	end

	-- 템플릿이 없을 때 기본 FuelCanTool [Tool] 생성
	local tool = Instance.new("Tool")
	tool.Name = TOOL_NAME
	tool.RequiresHandle = true
	tool.CanBeDropped = true
	tool:SetAttribute("FuelAmount", DEFAULT_FUEL_AMOUNT)
	tool:SetAttribute("IsFuelCan", true)

	local handle = Instance.new("Part")
	handle.Name = "Handle"
	handle.Size = Vector3.new(1.1, 1.6, 1.1)
	handle.Color = Color3.fromRGB(210, 55, 55)
	handle.Material = Enum.Material.Metal
	handle.Parent = tool

	return tool
end

local function collectFloorParts(stationModel: Model): { BasePart }
	local parts: { BasePart } = {}
	local namedSpawns: { BasePart } = {}

	for _, desc in ipairs(stationModel:GetDescendants()) do
		if desc:IsA("BasePart") and desc.Anchored and desc.CanCollide then
			if desc.Name == "FuelCanSpawn" then
				table.insert(namedSpawns, desc)
			elseif desc.Size.X >= 8 and desc.Size.Z >= 8 and desc.Size.Y <= 4 then
				table.insert(parts, desc)
			end
		end
	end

	return (#namedSpawns > 0) and namedSpawns or parts
end

local function attachPickupPrompt(pickupModel: Model, toolTemplate: Tool, fuelAmount: number)
	local handle = pickupModel.PrimaryPart or pickupModel:FindFirstChildWhichIsA("BasePart", true)
	if not handle then
		return
	end

	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "PickupPrompt"
	prompt.ActionText = "연료통 줍기"
	prompt.ObjectText = ("%s (+%d)"):format(TOOL_NAME, fuelAmount)
	prompt.HoldDuration = 0.25
	prompt.MaxActivationDistance = 10
	prompt.RequiresLineOfSight = false
	prompt.Parent = handle

	prompt.Triggered:Connect(function(player: Player)
		local now = os.clock()
		if now - (playerPickupCooldown[player] or 0) < PICKUP_COOLDOWN then
			return
		end
		playerPickupCooldown[player] = now

		local backpack = player:FindFirstChildOfClass("Backpack")
		if not backpack then
			return
		end

		local newTool = toolTemplate:Clone()
		newTool.Name = TOOL_NAME
		newTool:SetAttribute("FuelAmount", fuelAmount)
		newTool:SetAttribute("IsFuelCan", true)
		newTool.Parent = backpack

		notifyPlayer(player, ("연료통을 획득했습니다 (연료 +%d). FuelPort에 주입하세요."):format(fuelAmount))
		pickupModel:Destroy()
	end)
end

local function populateStationFuelCans(stationModel: Model)
	if populatedStations[stationModel] then
		return
	end
	if stationModel:GetAttribute("StationCount") == nil then
		return
	end

	populatedStations[stationModel] = true

	local candidates = collectFloorParts(stationModel)
	if #candidates == 0 then
		return
	end

	local template = getTemplateTool()
	local stationNum = tonumber(stationModel:GetAttribute("StationCount")) or 1
	local fuelAmount = math.max(15, DEFAULT_FUEL_AMOUNT - math.floor((stationNum - 1) * 1.5))

	local dropFolder = Instance.new("Folder")
	dropFolder.Name = "FuelCanDrops"
	dropFolder.Parent = stationModel

	for i = 1, CANS_PER_STATION do
		local floorPart = candidates[math.random(1, #candidates)]
		local rx = (math.random() - 0.5) * math.max(2, floorPart.Size.X - 4)
		local rz = (math.random() - 0.5) * math.max(2, floorPart.Size.Z - 4)
		local topY = floorPart.Position.Y + (floorPart.Size.Y * 0.5) + 1.0
		local spawnCF = CFrame.new(floorPart.Position.X + rx, topY, floorPart.Position.Z + rz)

		local pickupModel = Instance.new("Model")
		pickupModel.Name = ("FuelCanPickup_%d"):format(i)
		pickupModel:SetAttribute("FuelAmount", fuelAmount)

		local canPart = Instance.new("Part")
		canPart.Name = "Handle"
		canPart.Size = Vector3.new(1.2, 1.8, 1.2)
		canPart.Color = Color3.fromRGB(210, 55, 55)
		canPart.Material = Enum.Material.Metal
		canPart.Anchored = true
		canPart.CanCollide = false
		canPart.CFrame = spawnCF
		canPart.Parent = pickupModel

		pickupModel.PrimaryPart = canPart
		pickupModel.Parent = dropFolder

		attachPickupPrompt(pickupModel, template, fuelAmount)
	end
end

local function findEquippedFuelTool(player: Player): Tool?
	local character = player.Character
	if not character then
		return nil
	end

	for _, child in ipairs(character:GetChildren()) do
		if child:IsA("Tool") and (child.Name == TOOL_NAME or child:GetAttribute("IsFuelCan") == true) then
			return child
		end
	end
	return nil
end

local function ensureFuelPortPrompt(port: BasePart)
	local existing = port:FindFirstChild(FUEL_PROMPT_NAME)
	local prompt: ProximityPrompt

	if existing and existing:IsA("ProximityPrompt") then
		prompt = existing
	else
		prompt = Instance.new("ProximityPrompt")
		prompt.Name = FUEL_PROMPT_NAME
		prompt.Parent = port
	end

	prompt.ActionText = "연료 주입"
	prompt.ObjectText = ("연료 %d/%d"):format(math.floor(getFuel() + 0.5), MAX_FUEL)
	prompt.HoldDuration = 0.5
	prompt.MaxActivationDistance = 10
	prompt.RequiresLineOfSight = false

	if boundPortPrompts[prompt] then
		return
	end
	boundPortPrompts[prompt] = true

	prompt.Triggered:Connect(function(player: Player)
		local now = os.clock()
		if now - (playerRefuelCooldown[player] or 0) < REFUEL_COOLDOWN then
			return
		end
		playerRefuelCooldown[player] = now

		local currentFuel = getFuel()
		if currentFuel >= MAX_FUEL then
			notifyPlayer(player, "연료가 이미 가득 찼습니다 (100/100).")
			return
		end

		local tool = findEquippedFuelTool(player)
		if not tool then
			notifyPlayer(player, "FuelCanTool [Tool]을 손에 들고 FuelPort [Part]에 접근하세요.")
			return
		end

		local amount = tonumber(tool:GetAttribute("FuelAmount")) or DEFAULT_FUEL_AMOUNT
		local nextFuel = math.min(MAX_FUEL, currentFuel + amount)
		setFuel(nextFuel)
		tool:Destroy()

		local sound = port:FindFirstChild("RefuelSound")
		if sound and sound:IsA("Sound") and sound.SoundId ~= "" then
			sound.TimePosition = 0
			sound:Play()
		end

		notifyPlayer(player, ("연료 주입 완료 (+%d -> %d/%d)"):format(nextFuel - currentFuel, nextFuel, MAX_FUEL))
	end)
end

local function bindFuelPort()
	local port = TRAIN_MODEL:FindFirstChild(FUEL_PORT_NAME, true)
	if port and port:IsA("BasePart") then
		ensureFuelPortPrompt(port)
	end
end

-- 기존 역 [Model] 및 앞으로 생성될 역 [Model] 감시
local function watchStationContainer(container: Instance)
	for _, child in ipairs(container:GetChildren()) do
		if child:IsA("Model") then
			task.defer(populateStationFuelCans, child)
		end
	end
	container.ChildAdded:Connect(function(child: Instance)
		if child:IsA("Model") then
			task.defer(populateStationFuelCans, child)
		end
	end)
end

bindFuelPort()
TRAIN_MODEL:GetAttributeChangedSignal("Fuel"):Connect(bindFuelPort)
TRAIN_MODEL.DescendantAdded:Connect(function(desc: Instance)
	if desc.Name == FUEL_PORT_NAME and desc:IsA("BasePart") then
		task.defer(bindFuelPort)
	end
end)

local stationsFolder = Workspace:FindFirstChild("Stations")
watchStationContainer(stationsFolder or Workspace)

Players.PlayerRemoving:Connect(function(player: Player)
	playerPickupCooldown[player] = nil
	playerRefuelCooldown[player] = nil
end)