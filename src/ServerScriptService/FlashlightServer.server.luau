local ReplicatedStorage = game:GetService("ReplicatedStorage")

local FLASHLIGHT_NOISE = ReplicatedStorage:WaitForChild("FlashlightNoise") :: RemoteEvent
local RECHARGE_FLASHLIGHT = ReplicatedStorage:WaitForChild("RechargeFlashlight") :: RemoteEvent
local NOISE_EVENT = ReplicatedStorage:WaitForChild("NoiseEvent") :: BindableEvent

local MAX_FLASHLIGHT_RADIUS = 30
local RECHARGE_AMOUNT = 45
local RECHARGE_COOLDOWN = 0.8

local lastRechargeByPlayer: { [Player]: number } = {}

local function findTool(player: Player, toolName: string): Tool?
	local character = player.Character
	local backpack = player:FindFirstChildOfClass("Backpack")

	if character then
		local t = character:FindFirstChild(toolName)
		if t and t:IsA("Tool") then
			return t
		end
	end
	if backpack then
		local t = backpack:FindFirstChild(toolName)
		if t and t:IsA("Tool") then
			return t
		end
	end
	return nil
end

-- 손전등 켜기/끄기 소음 전달
FLASHLIGHT_NOISE.OnServerEvent:Connect(function(player: Player, radius: number)
	if typeof(radius) ~= "number" then
		return
	end

	local character = player.Character
	local rootPart = character and character:FindFirstChild("HumanoidRootPart")
	if not rootPart or not rootPart:IsA("BasePart") then
		return
	end

	local clampedRadius = math.clamp(radius, 0, MAX_FLASHLIGHT_RADIUS)
	NOISE_EVENT:Fire(rootPart.Position, clampedRadius)
end)

-- BatteryTool [Tool] 소모 및 Flashlight [Tool] 배터리 충전
RECHARGE_FLASHLIGHT.OnServerEvent:Connect(function(player: Player)
	local now = os.clock()
	if lastRechargeByPlayer[player] and (now - lastRechargeByPlayer[player]) < RECHARGE_COOLDOWN then
		return
	end

	local flashlight = findTool(player, "Flashlight")
	local batteryTool = findTool(player, "BatteryTool")
	if not flashlight or not batteryTool then
		return
	end

	local currentBattery = tonumber(flashlight:GetAttribute("Battery")) or 100
	if currentBattery >= 100 then
		return
	end

	lastRechargeByPlayer[player] = now

	local newBattery = math.min(100, currentBattery + RECHARGE_AMOUNT)
	flashlight:SetAttribute("Battery", newBattery)

	-- 배터리 충전 시 소음(15) 살짝 발생
	local character = player.Character
	local rootPart = character and character:FindFirstChild("HumanoidRootPart")
	if rootPart and rootPart:IsA("BasePart") then
		NOISE_EVENT:Fire(rootPart.Position, 15)
	end

	batteryTool:Destroy()
end)

game:GetService("Players").PlayerRemoving:Connect(function(player: Player)
	lastRechargeByPlayer[player] = nil
end)