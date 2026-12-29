local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Kit = require(script.Parent:WaitForChild("UiKit") :: ModuleScript)

local player = Players.LocalPlayer

local TOGGLE_KEY = Enum.KeyCode.F
local SOUND_ATTR = "FlashlightSoundRadius"
local BATTERY_ATTR = "Battery"
local ON_ATTR = "FlashlightOn"
local TOGGLE_COOLDOWN = 0.15

local VALID_TOOL_NAMES = {
	["Flashlight"] = true,
	["flashlight"] = true,
	["손전등"] = true,
}

local isFlashlightOn = false
local lastToggleAt = 0
local batteryConn: RBXScriptConnection? = nil
local onAttrConn: RBXScriptConnection? = nil

local function getToggleRemote(): RemoteEvent?
	local remotes = ReplicatedStorage:FindFirstChild("Remotes")
	local ev = remotes and remotes:FindFirstChild("FlashlightToggleRemote")
	return (ev and ev:IsA("RemoteEvent")) and ev or nil
end

local function isFlashlightTool(instance: Instance?): boolean
	if not instance or not instance:IsA("Tool") then
		return false
	end
	if VALID_TOOL_NAMES[instance.Name] then
		return true
	end
	if instance:GetAttribute("IsFlashlight") == true then
		return true
	end
	for _, desc in ipairs(instance:GetDescendants()) do
		if desc:IsA("SpotLight") or desc:IsA("PointLight") or desc:IsA("SurfaceLight") then
			return true
		end
	end
	return false
end

local function getEquippedFlashlight(): Tool?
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

local function getBattery(tool: Tool): number
	local value = tool:GetAttribute(BATTERY_ATTR)
	if typeof(value) ~= "number" then
		return 100
	end
	return value
end

local function setLightEnabled(tool: Tool?, enabled: boolean)
	if not tool then
		return
	end
	for _, desc in ipairs(tool:GetDescendants()) do
		if desc:IsA("SpotLight") or desc:IsA("PointLight") or desc:IsA("SurfaceLight") then
			desc.Enabled = enabled
		end
		if desc:IsA("BasePart") and desc.Name == "Handle" then
			desc.LocalTransparencyModifier = 0
		end
	end
end

local function syncFlashlightState()
	local character = player.Character
	local equipped = getEquippedFlashlight()

	if not equipped then
		isFlashlightOn = false
		if character then
			character:SetAttribute(SOUND_ATTR, 0)
		end
		return
	end

	equipped.ManualActivationOnly = true

	if getBattery(equipped) <= 0 then
		isFlashlightOn = false
	end

	setLightEnabled(equipped, isFlashlightOn)

	if character then
		character:SetAttribute(SOUND_ATTR, 0)
	end
end

local function bindToolListeners(tool: Tool?)
	if batteryConn then
		batteryConn:Disconnect()
		batteryConn = nil
	end
	if onAttrConn then
		onAttrConn:Disconnect()
		onAttrConn = nil
	end
	if not tool then
		return
	end

	batteryConn = tool:GetAttributeChangedSignal(BATTERY_ATTR):Connect(function()
		if getBattery(tool) <= 0 then
			isFlashlightOn = false
		end
		syncFlashlightState()
	end)

	onAttrConn = tool:GetAttributeChangedSignal(ON_ATTR):Connect(function()
		local serverOn = tool:GetAttribute(ON_ATTR) == true
		if getBattery(tool) <= 0 then
			serverOn = false
		end
		isFlashlightOn = serverOn
		syncFlashlightState()
	end)
end

local function toggleFlashlight()
	local now = os.clock()
	if (now - lastToggleAt) < TOGGLE_COOLDOWN then
		return
	end

	local equipped = getEquippedFlashlight()
	if not equipped then
		return
	end

	local nextState = not isFlashlightOn
	if nextState and getBattery(equipped) <= 0 then
		isFlashlightOn = false
		syncFlashlightState()
		return
	end

	lastToggleAt = now
	isFlashlightOn = nextState
	syncFlashlightState()

	local remote = getToggleRemote()
	if remote then
		remote:FireServer(nextState)
	end
end

Kit.actions.toggleFlashlight = toggleFlashlight
Kit.actions.flashlightState = function(): (boolean, boolean)
	local equipped = getEquippedFlashlight()
	return isFlashlightOn, equipped ~= nil and (isFlashlightOn or getBattery(equipped) > 0)
end

UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
	if gameProcessed or input.KeyCode ~= TOGGLE_KEY then
		return
	end
	toggleFlashlight()
end)

local function hookToolDescendants(tool: Tool)
	tool.ManualActivationOnly = true
	tool.DescendantAdded:Connect(function(desc)
		if desc:IsA("SpotLight") or desc:IsA("PointLight") or desc:IsA("SurfaceLight") then
			task.defer(syncFlashlightState)
		end
	end)
end

local function bindCharacter(character: Model)
	isFlashlightOn = false
	character:SetAttribute(SOUND_ATTR, 0)
	bindToolListeners(nil)

	for _, child in ipairs(character:GetChildren()) do
		if isFlashlightTool(child) then
			hookToolDescendants(child)
			bindToolListeners(child)
		end
	end

	character.ChildAdded:Connect(function(child)
		if isFlashlightTool(child) then
			hookToolDescendants(child)
			bindToolListeners(child)
			task.defer(syncFlashlightState)
		end
	end)

	character.ChildRemoved:Connect(function(child)
		if isFlashlightTool(child) then
			isFlashlightOn = false
			bindToolListeners(nil)
			local remote = getToggleRemote()
			if remote then
				remote:FireServer(false)
			end
			task.defer(syncFlashlightState)
		end
	end)

	task.defer(syncFlashlightState)
end

if player.Character then
	task.spawn(bindCharacter, player.Character)
end
player.CharacterAdded:Connect(bindCharacter)