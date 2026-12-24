-- 손전등 배터리(좌하단) + 열차 연료(상단 중앙) HUD, 열차 상태 토스트
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui") :: PlayerGui

local DEPART_FUEL = 20 -- 출발에 필요한 연료(%) - TrainStateMachine과 동일
local LOW_BATTERY_PCT = 20 -- 이 이하에서 빨갛게
local TOAST_SECONDS = 4
local TOAST_REPEAT_SECONDS = 20 -- 같은 문구가 이 시간 안에 반복되면 무시
local POLL_INTERVAL = 0.1

local FLASHLIGHT_TOOL_NAMES = {
	["Flashlight"] = true,
	["flashlight"] = true,
	["손전등"] = true,
}

local COLOR_TEXT = Color3.fromRGB(200, 203, 210)
local COLOR_DIM = Color3.fromRGB(120, 124, 132)
local COLOR_BAR_BG = Color3.fromRGB(14, 15, 18)
local COLOR_BATTERY = Color3.fromRGB(226, 220, 190)
local COLOR_LOW = Color3.fromRGB(210, 56, 56)
local COLOR_FUEL = Color3.fromRGB(205, 150, 70)

------------------------------------------------------------------
-- UI 생성
------------------------------------------------------------------
local old = playerGui:FindFirstChild("BatteryHud")
if old then
	old:Destroy()
end

local gui = Instance.new("ScreenGui")
gui.Name = "BatteryHud"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.DisplayOrder = 5
gui.Parent = playerGui

local function makeLabel(parent: Instance, name: string, size: UDim2, pos: UDim2, textSize: number): TextLabel
	local label = Instance.new("TextLabel")
	label.Name = name
	label.Size = size
	label.Position = pos
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.Code
	label.TextSize = textSize
	label.TextColor3 = COLOR_TEXT
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.TextStrokeTransparency = 0.6
	label.Text = ""
	label.Parent = parent
	return label
end

local function makeBar(parent: Instance, name: string, size: UDim2, pos: UDim2): (Frame, Frame)
	local back = Instance.new("Frame")
	back.Name = name
	back.Size = size
	back.Position = pos
	back.BackgroundColor3 = COLOR_BAR_BG
	back.BackgroundTransparency = 0.25
	back.BorderSizePixel = 0
	back.Parent = parent

	local stroke = Instance.new("UIStroke")
	stroke.Color = Color3.fromRGB(70, 72, 80)
	stroke.Thickness = 1
	stroke.Transparency = 0.3
	stroke.Parent = back

	local fill = Instance.new("Frame")
	fill.Name = "Fill"
	fill.Size = UDim2.fromScale(1, 1)
	fill.BackgroundColor3 = COLOR_BATTERY
	fill.BorderSizePixel = 0
	fill.Parent = back
	return back, fill
end

-- 좌하단: 손전등 배터리
local batteryRoot = Instance.new("Frame")
batteryRoot.Name = "Battery"
batteryRoot.AnchorPoint = Vector2.new(0, 1)
batteryRoot.Position = UDim2.new(0, 18, 1, -18)
batteryRoot.Size = UDim2.fromOffset(150, 34)
batteryRoot.BackgroundTransparency = 1
batteryRoot.Visible = false
batteryRoot.Parent = gui

local batteryTitle = makeLabel(batteryRoot, "Title", UDim2.new(1, -46, 0, 14), UDim2.fromOffset(0, 0), 12)
batteryTitle.Text = "손전등"
local batteryValue = makeLabel(batteryRoot, "Value", UDim2.fromOffset(46, 14), UDim2.new(1, -46, 0, 0), 12)
batteryValue.TextXAlignment = Enum.TextXAlignment.Right
local _, batteryFill = makeBar(batteryRoot, "Bar", UDim2.new(1, 0, 0, 8), UDim2.fromOffset(0, 18))

-- 상단 중앙: 열차 연료 + 토스트
local fuelRoot = Instance.new("Frame")
fuelRoot.Name = "Fuel"
fuelRoot.AnchorPoint = Vector2.new(0.5, 0)
fuelRoot.Position = UDim2.new(0.5, 0, 0, 14)
fuelRoot.Size = UDim2.fromOffset(190, 30)
fuelRoot.BackgroundTransparency = 1
fuelRoot.Parent = gui

local fuelTitle = makeLabel(fuelRoot, "Title", UDim2.new(1, -46, 0, 14), UDim2.fromOffset(0, 0), 12)
fuelTitle.Text = "열차 연료"
local fuelValue = makeLabel(fuelRoot, "Value", UDim2.fromOffset(46, 14), UDim2.new(1, -46, 0, 0), 12)
fuelValue.TextXAlignment = Enum.TextXAlignment.Right
local fuelBack, fuelFill = makeBar(fuelRoot, "Bar", UDim2.new(1, 0, 0, 8), UDim2.fromOffset(0, 18))
fuelFill.BackgroundColor3 = COLOR_FUEL

-- 출발 기준(20%) 눈금
local tick = Instance.new("Frame")
tick.Name = "DepartTick"
tick.AnchorPoint = Vector2.new(0.5, 0.5)
tick.Position = UDim2.new(DEPART_FUEL / 100, 0, 0.5, 0)
tick.Size = UDim2.new(0, 2, 1, 6)
tick.BackgroundColor3 = Color3.fromRGB(235, 235, 235)
tick.BackgroundTransparency = 0.1
tick.BorderSizePixel = 0
tick.ZIndex = 3
tick.Parent = fuelBack

local toast = Instance.new("TextLabel")
toast.Name = "Toast"
toast.AnchorPoint = Vector2.new(0.5, 0)
toast.Position = UDim2.new(0.5, 0, 0, 52)
toast.Size = UDim2.fromOffset(460, 24)
toast.BackgroundTransparency = 1
toast.Font = Enum.Font.Code
toast.TextSize = 15
toast.TextColor3 = Color3.fromRGB(225, 225, 230)
toast.TextTransparency = 1
toast.TextStrokeTransparency = 1
toast.TextWrapped = true
toast.Text = ""
toast.Parent = gui

------------------------------------------------------------------
-- 손전등 배터리
------------------------------------------------------------------
local function isFlashlightTool(inst: Instance): boolean
	return inst:IsA("Tool") and (FLASHLIGHT_TOOL_NAMES[inst.Name] == true or inst:GetAttribute("IsFlashlight") == true)
end

local function findFlashlight(): Tool?
	local containers = { player.Character, player:FindFirstChildOfClass("Backpack") }
	for _, container in ipairs(containers) do
		if container then
			for _, child in ipairs(container:GetChildren()) do
				if isFlashlightTool(child) then
					return child :: Tool
				end
			end
		end
	end
	return nil
end

local lastBatteryKey = ""

local function updateBattery()
	local tool = findFlashlight()
	if not tool then
		batteryRoot.Visible = false
		lastBatteryKey = ""
		return
	end

	local maxB = tool:GetAttribute("MaxBattery")
	if typeof(maxB) ~= "number" or maxB <= 0 then
		maxB = 100
	end
	local cur = tool:GetAttribute("Battery")
	if typeof(cur) ~= "number" then
		cur = maxB
	end
	local infinite = tool:GetAttribute("InfiniteBattery") == true

	local pct = math.clamp(cur / maxB * 100, 0, 100)
	local shown = math.ceil(pct - 0.0001)
	local key = ("%d|%d|%s"):format(shown, maxB, tostring(infinite))
	if key == lastBatteryKey and batteryRoot.Visible then
		return
	end
	lastBatteryKey = key

	batteryRoot.Visible = true
	local low = not infinite and pct <= LOW_BATTERY_PCT
	local color = low and COLOR_LOW or COLOR_BATTERY

	batteryFill.Size = UDim2.fromScale(infinite and 1 or pct / 100, 1)
	batteryFill.BackgroundColor3 = color
	batteryValue.Text = infinite and "∞" or ("%d%%"):format(shown)
	batteryValue.TextColor3 = low and COLOR_LOW or COLOR_TEXT
	batteryTitle.TextColor3 = low and COLOR_LOW or COLOR_TEXT
	if infinite then
		batteryTitle.Text = "손전등 · 무한"
	elseif maxB ~= 100 then
		batteryTitle.Text = ("손전등 · 용량 %d"):format(maxB)
	else
		batteryTitle.Text = "손전등"
	end
end

------------------------------------------------------------------
-- 열차 연료
------------------------------------------------------------------
local lastFuel: number? = nil
local lastFuelShown = -1
local lowFuelWarned = false

local function showToast(message: string)
	-- 같은 토스트의 중복 타이머가 서로를 지우지 않도록 토큰을 쓴다
	local token = (toast:GetAttribute("Token") or 0) + 1
	toast:SetAttribute("Token", token)

	toast.Text = message
	toast.TextTransparency = 0
	toast.TextStrokeTransparency = 0.4

	task.delay(TOAST_SECONDS, function()
		if toast:GetAttribute("Token") ~= token then
			return
		end
		for i = 1, 10 do
			if toast:GetAttribute("Token") ~= token then
				return
			end
			toast.TextTransparency = i / 10
			toast.TextStrokeTransparency = 0.4 + 0.6 * (i / 10)
			task.wait(0.05)
		end
	end)
end

local function updateFuel()
	local train = Workspace:FindFirstChild("SubwayTrain")
	local value = train and train:GetAttribute("Fuel")
	if typeof(value) == "number" then
		lastFuel = value
	end

	if lastFuel == nil then
		if lastFuelShown ~= -2 then
			lastFuelShown = -2
			fuelValue.Text = "--"
			fuelFill.Size = UDim2.fromScale(0, 1)
		end
		return
	end

	local fuel = math.clamp(lastFuel, 0, 100)
	local shown = math.floor(fuel + 0.5)
	if shown == lastFuelShown then
		return
	end
	lastFuelShown = shown

	local low = fuel < DEPART_FUEL
	fuelFill.Size = UDim2.fromScale(fuel / 100, 1)
	fuelFill.BackgroundColor3 = low and COLOR_LOW or COLOR_FUEL
	fuelValue.Text = ("%d%%"):format(shown)
	fuelValue.TextColor3 = low and COLOR_LOW or COLOR_TEXT

	-- 출발 기준 아래로 떨어질 때 한 번 경고
	if low and not lowFuelWarned then
		lowFuelWarned = true
		showToast(("연료 부족 - 출발하려면 %d%% 이상 필요합니다"):format(DEPART_FUEL))
	elseif not low then
		lowFuelWarned = false
	end
end

local lastToastText = ""
local lastToastAt = 0

local function onTrainStatus(_state: any, message: any)
	if typeof(message) ~= "string" or message == "" then
		return
	end
	local now = os.clock()
	if message == lastToastText and now - lastToastAt < TOAST_REPEAT_SECONDS then
		return
	end
	lastToastText = message
	lastToastAt = now
	showToast(message)
end

task.spawn(function()
	local event = ReplicatedStorage:WaitForChild("TrainStatusEvent", 30)
	if event and event:IsA("RemoteEvent") then
		event.OnClientEvent:Connect(onTrainStatus)
	else
		warn("[BatteryHud] TrainStatusEvent를 찾지 못했습니다.")
	end
end)

------------------------------------------------------------------
-- 갱신 루프 (0.1초마다 어트리뷰트를 읽는다)
------------------------------------------------------------------
local accum = 0
RunService.Heartbeat:Connect(function(dt: number)
	accum += dt
	if accum < POLL_INTERVAL then
		return
	end
	accum = 0
	updateBattery()
	updateFuel()
end)

updateBattery()
updateFuel()
