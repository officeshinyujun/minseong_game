local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local TRAIN_MODEL = require(script.Parent:WaitForChild("WaitForTrain"))() :: Model
local CEILING_LIGHTS = TRAIN_MODEL:FindFirstChild("CeilingLights") :: Folder?
local WARNING_LAMP = TRAIN_MODEL:FindFirstChild("WarningLamp", true) :: BasePart?
local TRAIN_STATUS_EVENT = ReplicatedStorage:FindFirstChild("TrainStatusEvent") :: RemoteEvent?

local LOW_FUEL_THRESHOLD = 20
local MAX_FUEL = 100
local LAMP_DIM = 0.3 -- 발광판(Neon)을 조명색에서 이만큼 어둡게. 밝으면 번져서 객실이 환해 보인다
local FLICKER_GAP_MIN, FLICKER_GAP_MAX = 3, 9 -- 형광등이 깜빡거리는 간격(초)

local STATE_PROFILES = {
	Boarding = {
		lampColor = Color3.fromRGB(75, 215, 145),
		lightColor = Color3.fromRGB(186, 200, 158),
		brightness = 0.7,
		blinkSpeed = 0,
	},
	Closing = {
		lampColor = Color3.fromRGB(245, 185, 60),
		lightColor = Color3.fromRGB(214, 168, 98),
		brightness = 0.55,
		blinkSpeed = 8,
	},
	InTunnel = {
		lampColor = Color3.fromRGB(235, 75, 75),
		lightColor = Color3.fromRGB(110, 130, 160),
		brightness = 0.3,
		blinkSpeed = 3.5,
	},
	Arriving = {
		lampColor = Color3.fromRGB(95, 170, 255),
		lightColor = Color3.fromRGB(176, 190, 160),
		brightness = 0.6,
		blinkSpeed = 0,
	},
	Alert = {
		lampColor = Color3.fromRGB(255, 45, 45),
		lightColor = Color3.fromRGB(200, 58, 48),
		brightness = 0.55,
		blinkSpeed = 14,
	},
}

local currentState = "Boarding"
local isAlertOverride = false
local alertResetTask: thread? = nil

local function getFuelValue(): number
	return math.clamp(tonumber(TRAIN_MODEL:GetAttribute("Fuel")) or MAX_FUEL, 0, MAX_FUEL)
end

local function getLightInstances(): { Light }
	local lights: { Light } = {}
	if not CEILING_LIGHTS then
		return lights
	end
	for _, desc in ipairs(CEILING_LIGHTS:GetDescendants()) do
		if desc:IsA("Light") then
			table.insert(lights, desc)
		end
	end
	return lights
end

local function getLampParts(): { BasePart }
	local lamps: { BasePart } = {}
	if WARNING_LAMP then
		table.insert(lamps, WARNING_LAMP)
	end
	if CEILING_LIGHTS then
		for _, child in ipairs(CEILING_LIGHTS:GetChildren()) do
			if child:IsA("BasePart") then
				table.insert(lamps, child)
			end
		end
	end
	return lamps
end

local function resolveProfile()
	local fuel = getFuelValue()
	if isAlertOverride then
		return STATE_PROFILES.Alert
	end
	if fuel < LOW_FUEL_THRESHOLD then
		return STATE_PROFILES.Alert
	end
	return STATE_PROFILES[currentState] or STATE_PROFILES.Boarding
end

-- 낡은 형광등: 가끔 등 하나가 몇 번 꺼졌다 켜진다
local flickerFrames = 0
local flickerTarget = 1
local nextFlickerAt = os.clock() + FLICKER_GAP_MIN

local function updateFlicker()
	if flickerFrames > 0 then
		flickerFrames -= 1
	elseif os.clock() >= nextFlickerAt then
		flickerFrames = math.random(5, 12)
		flickerTarget = math.random(1, 3)
		nextFlickerAt = os.clock() + math.random(FLICKER_GAP_MIN, FLICKER_GAP_MAX)
	end
end

local function flickerFactor(lampName: string): number
	if flickerFrames % 3 == 0 or lampName ~= "LightFixture_" .. flickerTarget then
		return 1
	end
	return 0.08
end

local function dimmed(color: Color3, amount: number): Color3
	return Color3.new(0, 0, 0):Lerp(color, LAMP_DIM * amount)
end

local function applyLightingFrame(pulseFactor: number)
	local profile = resolveProfile()
	local fuel = getFuelValue()
	local fuelScale = math.clamp(fuel / MAX_FUEL, 0.25, 1.0)

	local effectiveBrightness = profile.brightness * (0.65 + 0.35 * fuelScale) * pulseFactor

	for _, light in ipairs(getLightInstances()) do
		light.Color = profile.lightColor
		light.Brightness = effectiveBrightness * flickerFactor((light.Parent :: Instance).Name)
	end

	for _, lamp in ipairs(getLampParts()) do
		if lamp == WARNING_LAMP then
			lamp.Color = profile.lampColor
			lamp.Material = Enum.Material.Neon
			lamp.Transparency = math.clamp(0.15 + (1 - pulseFactor) * 0.55, 0, 0.85)
		else
			lamp.Color = dimmed(profile.lightColor, pulseFactor * flickerFactor(lamp.Name))
		end
	end

	-- 칠한 열차 모델의 발광 조각 (TrainSkin 이 나중에 붙인다)
	local skin = TRAIN_MODEL:FindFirstChild("Skin")
	local strips = skin and skin:FindFirstChild("Lights")
	if strips and strips:IsA("BasePart") then
		strips.Color = dimmed(profile.lightColor, pulseFactor)
	end
end

local function setStateFromAttribute()
	local attrState = TRAIN_MODEL:GetAttribute("TrainState")
	if typeof(attrState) == "string" and attrState ~= "" then
		currentState = attrState
	end
end

-- TrainStateMachine [Script]에서 SubWayTrain [Model]의 TrainState Attribute를 갱신할 때 반영
setStateFromAttribute()
TRAIN_MODEL:GetAttributeChangedSignal("TrainState"):Connect(setStateFromAttribute)
TRAIN_MODEL:GetAttributeChangedSignal("Fuel"):Connect(function()
	applyLightingFrame(1)
end)

-- 선택: 서버에서 RemoteEvent를 직접 후킹하거나 디버그용 경고 상태를 켤 때 대비
if TRAIN_STATUS_EVENT then
	TRAIN_STATUS_EVENT.OnServerEvent:Connect(function()
		-- 클라이언트의 불필요한 서버 호출은 무시
	end)
end

-- 외부(같은 서버 환경의 BindableEvent 등)에서 경고 문구를 넘길 수 있도록 헬퍼 노출
local alertEvent = script:FindFirstChild("TriggerAlert")
if alertEvent and alertEvent:IsA("BindableEvent") then
	alertEvent.Event:Connect(function(duration: number?)
		isAlertOverride = true
		if alertResetTask then
			task.cancel(alertResetTask)
		end
		alertResetTask = task.delay(duration or 4, function()
			isAlertOverride = false
			alertResetTask = nil
		end)
	end)
end

-- 조명 색상 및 점멸 루프
local phase = 0
task.spawn(function()
	while true do
		local dt = task.wait(0.08)
		local profile = resolveProfile()
		updateFlicker()

		if profile.blinkSpeed > 0 then
			phase += dt * profile.blinkSpeed
			local wave = (math.sin(phase) + 1) * 0.5
			local pulse = 0.25 + wave * 0.75
			applyLightingFrame(pulse)
		else
			phase = 0
			applyLightingFrame(1)
		end
	end
end)