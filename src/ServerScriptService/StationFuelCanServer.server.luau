-- StationFuelCanServer: 열차 FuelPort의 "연료 주입" 프롬프트(FuelPrompt)를 처리하는 유일한 핸들러.
--   * 연료통 [Tool](ItemType=FuelCan, 속성 FuelAmount)을 손에 들고 눌러야 한다. Fuel = min(100, Fuel + FuelAmount), 연료통은 소모된다.
--   * 연료통 생성은 LootSystem 담당이다 (이 스크립트는 더 이상 연료통을 뿌리지 않는다. 15~25 감쇠 로직도 삭제).
--   * 안내 문구는 TrainStatusEvent(state, message, stationCount, seconds)로 해당 플레이어에게만 보낸다.
-- 대체된 스크립트: TrainFuelServer (존재하지 않는 "FuelTool"을 요구하던 중복 핸들러 -> 비활성화됨).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local TRAIN_MODEL = require(script.Parent:WaitForChild("WaitForTrain"))() :: Model
local TRAIN_STATUS_EVENT = ReplicatedStorage:FindFirstChild("TrainStatusEvent") :: RemoteEvent?

local FUEL_PORT_NAME = "FuelPort"
local FUEL_PROMPT_NAME = "FuelPrompt"
local FUEL_ITEM_TYPE = "FuelCan"

local MAX_FUEL = 100
local DEFAULT_FUEL_AMOUNT = 25
local REFUEL_COOLDOWN = 0.8
local MESSAGE_SECONDS = 3

local playerRefuelCooldown: { [Player]: number } = {}
local boundPrompts: { [ProximityPrompt]: boolean } = {}

if TRAIN_MODEL:GetAttribute("Fuel") == nil then
	TRAIN_MODEL:SetAttribute("Fuel", 30)
end

local function getFuel(): number
	return math.clamp(tonumber(TRAIN_MODEL:GetAttribute("Fuel")) or 0, 0, MAX_FUEL)
end

local function notifyPlayer(player: Player, message: string)
	if TRAIN_STATUS_EVENT then
		local stateName = tostring(TRAIN_MODEL:GetAttribute("TrainState") or "Boarding")
		local stationCount = tonumber(TRAIN_MODEL:GetAttribute("StationCount")) or 0
		TRAIN_STATUS_EVENT:FireClient(player, stateName, message, stationCount, MESSAGE_SECONDS)
	end
end

local function isFuelCan(tool: Instance): boolean
	return tool:IsA("Tool") and (tool:GetAttribute("ItemType") == FUEL_ITEM_TYPE or tool.Name == FUEL_ITEM_TYPE)
end

local function findEquippedFuelCan(player: Player): Tool?
	local character = player.Character
	if not character then
		return nil
	end
	for _, child in ipairs(character:GetChildren()) do
		if isFuelCan(child) then
			return child :: Tool
		end
	end
	return nil
end

local function hasFuelCanInBackpack(player: Player): boolean
	local backpack = player:FindFirstChildOfClass("Backpack")
	if backpack then
		for _, child in ipairs(backpack:GetChildren()) do
			if isFuelCan(child) then
				return true
			end
		end
	end
	return false
end

local function refreshPromptText(prompt: ProximityPrompt)
	local fuel = math.floor(getFuel() + 0.5)
	prompt.ActionText = fuel >= MAX_FUEL and "연료 가득 참" or "연료 주입"
	prompt.ObjectText = ("연료 %d/%d"):format(fuel, MAX_FUEL)
end

local function bindPrompt(prompt: ProximityPrompt, port: BasePart)
	refreshPromptText(prompt)
	prompt.HoldDuration = 0.5
	prompt.MaxActivationDistance = 10
	prompt.RequiresLineOfSight = false

	if boundPrompts[prompt] then
		return
	end
	boundPrompts[prompt] = true

	prompt.Triggered:Connect(function(player: Player)
		local now = os.clock()
		if now - (playerRefuelCooldown[player] or 0) < REFUEL_COOLDOWN then
			return
		end
		playerRefuelCooldown[player] = now

		local current = getFuel()
		if current >= MAX_FUEL then
			notifyPlayer(player, "연료가 이미 가득 찼습니다 (100/100).")
			return
		end

		local tool = findEquippedFuelCan(player)
		if not tool then
			if hasFuelCanInBackpack(player) then
				notifyPlayer(player, "연료통을 손에 들고(슬롯 선택) 다시 시도하세요.")
			else
				notifyPlayer(player, "연료통이 필요합니다. 역에서 연료통을 찾아 오세요.")
			end
			return
		end

		local amount = tonumber(tool:GetAttribute("FuelAmount")) or DEFAULT_FUEL_AMOUNT
		local nextFuel = math.min(MAX_FUEL, current + amount)
		TRAIN_MODEL:SetAttribute("Fuel", nextFuel)
		tool:Destroy()

		local sound = port:FindFirstChild("RefuelSound")
		if sound and sound:IsA("Sound") and sound.SoundId ~= "" then
			sound.TimePosition = 0
			sound:Play()
		end

		notifyPlayer(player, ("연료 주입 완료 (+%d -> %d/%d)"):format(math.floor(nextFuel - current + 0.5), math.floor(nextFuel + 0.5), MAX_FUEL))
	end)
end

local function bindFuelPort()
	local port = TRAIN_MODEL:FindFirstChild(FUEL_PORT_NAME, true)
	if not (port and port:IsA("BasePart")) then
		return
	end
	local prompt = port:FindFirstChild(FUEL_PROMPT_NAME)
	if not (prompt and prompt:IsA("ProximityPrompt")) then
		local created = Instance.new("ProximityPrompt")
		created.Name = FUEL_PROMPT_NAME
		created.Parent = port
		prompt = created
	end
	bindPrompt(prompt :: ProximityPrompt, port)
end

bindFuelPort()
TRAIN_MODEL:GetAttributeChangedSignal("Fuel"):Connect(function()
	local port = TRAIN_MODEL:FindFirstChild(FUEL_PORT_NAME, true)
	local prompt = port and port:FindFirstChild(FUEL_PROMPT_NAME)
	if prompt and prompt:IsA("ProximityPrompt") then
		refreshPromptText(prompt)
	end
end)
TRAIN_MODEL.DescendantAdded:Connect(function(desc: Instance)
	if desc.Name == FUEL_PORT_NAME and desc:IsA("BasePart") then
		task.defer(bindFuelPort)
	end
end)

Players.PlayerRemoving:Connect(function(player: Player)
	playerRefuelCooldown[player] = nil
end)
