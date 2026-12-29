local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local BATTERY_ATTR = "Battery"
local ON_ATTR = "FlashlightOn"
local MAX_ATTR = "MaxBattery"
local INFINITE_ATTR = "InfiniteBattery"
local DEFAULT_MAX_BATTERY = 100
-- 초당 소모량: 켜진 상태로 100% 기준 약 150초 (100 / 150 ≈ 0.667/s). 이 값을 바꾸면 전체 밸런스가 바뀐다.
local DRAIN_PER_SEC = 100 / 150
local TICK_INTERVAL = 0.25

local FLASHLIGHT_TOOL_NAMES = {
	["Flashlight"] = true,
	["flashlight"] = true,
	["손전등"] = true,
}

-- 클라이언트 토글 요청용 RemoteEvent (없으면 자동 생성)
local remoteFolder = ReplicatedStorage:FindFirstChild("Remotes")
if not remoteFolder then
	remoteFolder = Instance.new("Folder")
	remoteFolder.Name = "Remotes"
	remoteFolder.Parent = ReplicatedStorage
end

local toggleRemote = remoteFolder:FindFirstChild("FlashlightToggleRemote")
if not toggleRemote then
	toggleRemote = Instance.new("RemoteEvent")
	toggleRemote.Name = "FlashlightToggleRemote"
	toggleRemote.Parent = remoteFolder
end

local function getMaxBattery(tool: Tool): number
	local m = tool:GetAttribute(MAX_ATTR)
	if typeof(m) ~= "number" or m <= 0 then
		return DEFAULT_MAX_BATTERY
	end
	return m
end

local function isInfinite(tool: Tool): boolean
	return tool:GetAttribute(INFINITE_ATTR) == true
end

local function isFlashlightTool(inst: Instance?): boolean
	if not inst or not inst:IsA("Tool") then
		return false
	end
	return FLASHLIGHT_TOOL_NAMES[inst.Name] == true or inst:GetAttribute("IsFlashlight") == true
end

local function getEquippedFlashlight(player: Player): Tool?
	local character = player.Character
	if not character then
		return nil
	end
	for _, child in ipairs(character:GetChildren()) do
		if isFlashlightTool(child) then
			return child
		end
	end
	return nil
end

local function hasEnabledLight(tool: Tool): boolean
	for _, desc in ipairs(tool:GetDescendants()) do
		if (desc:IsA("SpotLight") or desc:IsA("PointLight") or desc:IsA("SurfaceLight")) and desc.Enabled then
			return true
		end
	end
	return false
end

local function setAllLights(tool: Tool, enabled: boolean)
	for _, desc in ipairs(tool:GetDescendants()) do
		if desc:IsA("SpotLight") or desc:IsA("PointLight") or desc:IsA("SurfaceLight") then
			desc.Enabled = enabled
		end
	end
end

-- 서버 권위 토글 검증 (Battery <= 0이면 켜기 거부)
(toggleRemote :: RemoteEvent).OnServerEvent:Connect(function(player: Player, desiredState: boolean)
	if typeof(desiredState) ~= "boolean" then
		return
	end
	local tool = getEquippedFlashlight(player)
	if not tool then
		return
	end

	local battery = tool:GetAttribute(BATTERY_ATTR)
	if typeof(battery) ~= "number" then
		battery = getMaxBattery(tool)
		tool:SetAttribute(BATTERY_ATTR, battery)
	end

	-- 닳지 않는 손전등은 항상 가득 찬 상태로 유지 (꺼짐 방지)
	if isInfinite(tool) and battery < getMaxBattery(tool) then
		battery = getMaxBattery(tool)
		tool:SetAttribute(BATTERY_ATTR, battery)
	end

	local finalState = desiredState
	if battery <= 0 then
		finalState = false
	end

	tool:SetAttribute(ON_ATTR, finalState)
	setAllLights(tool, finalState)
end)

local accum = 0

RunService.Heartbeat:Connect(function(dt: number)
	accum += dt
	if accum < TICK_INTERVAL then
		return
	end
	local step = accum
	accum = 0

	for _, player in ipairs(Players:GetPlayers()) do
		local character = player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		if not (character and humanoid and humanoid.Health > 0) then
			continue
		end

		-- Backpack에 들어간 손전등은 절대 소모하지 않고 Character에 장착된 것만 검사
		local tool = getEquippedFlashlight(player)
		if not tool then
			continue
		end

		local battery = tool:GetAttribute(BATTERY_ATTR)
		if typeof(battery) ~= "number" then
			battery = getMaxBattery(tool)
			tool:SetAttribute(BATTERY_ATTR, battery)
		end

		-- 닳지 않는 손전등: 소모 없음, 항상 가득 유지
		if isInfinite(tool) then
			local maxB = getMaxBattery(tool)
			if battery ~= maxB then
				tool:SetAttribute(BATTERY_ATTR, maxB)
			end
			continue
		end

		-- 용량 축소(등급 변경 등) 시 초과분 잘라냄
		local maxBattery = getMaxBattery(tool)
		if battery > maxBattery then
			battery = maxBattery
			tool:SetAttribute(BATTERY_ATTR, battery)
		end

		local isOnAttr = tool:GetAttribute(ON_ATTR) == true
		local lightActive = hasEnabledLight(tool)

		-- 꺼져 있는데 켜짐 Attribute만 남아 있으면 정리
		if not isOnAttr and lightActive then
			setAllLights(tool, false)
			lightActive = false
		end

		if isOnAttr and lightActive and battery > 0 then
			local nextBattery = math.max(0, battery - DRAIN_PER_SEC * step)
			tool:SetAttribute(BATTERY_ATTR, nextBattery)

			if nextBattery <= 0 then
				tool:SetAttribute(ON_ATTR, false)
				setAllLights(tool, false)
			end
		elseif battery <= 0 and isOnAttr then
			tool:SetAttribute(ON_ATTR, false)
			setAllLights(tool, false)
		end
	end
end)