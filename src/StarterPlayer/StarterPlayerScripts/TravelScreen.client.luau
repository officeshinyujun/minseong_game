-- TravelScreen: 열차가 달리는 동안 화면을 검게 덮고 "이동 중..." 을 보여 준다.
--   SubwayTrain 에 MotionStart 속성이 있는 동안(출발 -> 터널 -> 진입)이 '이동 중'이다 (TrainStateMachine).
--   서서히 나타나고, 도착해 속성이 사라지면 서서히 걷힌다. 역 교체도 이 뒤에서 일어난다.

local GuiService = game:GetService("GuiService")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Kit = require(script.Parent:WaitForChild("UiKit") :: ModuleScript)
local C, F = Kit.Color, Kit.Font

local FADE_IN = 1.0
local FADE_OUT = 1.6
local ARRIVE_HOLD = 0.4 -- 도착 뒤 위치 복제가 끝나도록 잠깐 더 덮어 둔다
local DOT_INTERVAL = 0.5

local gui = Kit.screen("TravelScreenGui", 900) -- HUD 위, 게임 오버(999)·처형 연출(1000) 아래
gui.ScreenInsets = Enum.ScreenInsets.None
gui.Enabled = false

local veil = Instance.new("Frame")
veil.Size = UDim2.fromScale(1, 1)
veil.BackgroundColor3 = Color3.new(0, 0, 0)
veil.BorderSizePixel = 0
veil.Parent = gui

-- alpha 에 맞춰 함께 흐려지는 것들. base 는 다 덮였을 때의 투명도
local fades: { { item: Instance, property: string, base: number } } = {}

local function fade(item: Instance, property: string, base: number)
	table.insert(fades, { item = item, property = property, base = base })
end

-- 창밖을 스치는 터널등: { 시작 x, y, 너비, 투명도, 화면을 지나는 시간(초) }
local LIGHTS = {
	{ 0.02, 0.14, 0.24, 0.55, 0.9 },
	{ 0.46, 0.14, 0.09, 0.78, 0.7 },
	{ 0.72, 0.14, 0.2, 0.68, 1.1 },
	{ 0.12, 0.85, 0.12, 0.76, 0.8 },
	{ 0.38, 0.85, 0.3, 0.62, 1.2 },
	{ 0.86, 0.85, 0.1, 0.8, 0.6 },
}

local function streak(height: number, offsetY: number, y: number, width: number, transparency: number, tail: number): Frame
	local frame = Instance.new("Frame")
	frame.Position = UDim2.new(0, 0, y, offsetY)
	frame.Size = UDim2.new(width, 0, 0, height)
	frame.BackgroundColor3 = C.text
	frame.BorderSizePixel = 0
	local gradient = Instance.new("UIGradient")
	gradient.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.75, 0),
		NumberSequenceKeypoint.new(1, tail),
	})
	gradient.Parent = frame
	fade(frame, "BackgroundTransparency", transparency)
	frame.Parent = veil
	return frame
end

local lights = {}
for i, spec in LIGHTS do
	local x, y, width, transparency, period = spec[1], spec[2], spec[3], spec[4], spec[5]
	lights[i] = {
		parts = { streak(3, 0, y, width, transparency, 0.1), streak(15, -6, y, width, 0.95, 0.4) },
		x = x,
		width = width,
		period = period,
		phase = (1 - x) / (1 + width), -- 처음 위치가 시안과 같게
	}
end

-- 왼쪽으로 흐르게 한다. 가끔 하나는 건너뛴다. 움직임 줄이기 설정이면 시안 자리에 멈춘다.
local function moveLights(now: number)
	local still = GuiService.ReducedMotionEnabled
	for i, light in lights do
		local turn = now / light.period + light.phase
		local x = if still then light.x else 1 - (turn % 1) * (1 + light.width)
		local lit = still or (math.floor(turn) * 3 + i) % 7 ~= 0
		for _, part in light.parts do
			part.Position = UDim2.new(x, 0, part.Position.Y.Scale, part.Position.Y.Offset)
			part.Visible = lit
		end
	end
end

local stage, stageScale = Kit.holder(veil, Vector2.new(0.5, 0.5), 720, 300)
stage.Position = UDim2.fromScale(0.5, 0.5)

local CENTER = Enum.TextXAlignment.Center
local title = Kit.label(stage, 0, 0, 0, 0, "", 48, { font = F.title, align = CENTER })
local ruleThick, ruleThin = Kit.rule(stage, 0, 0, 220, 0.4)
local subtitle = Kit.label(stage, 0, 0, 0, 30, "", 20, { color = C.secondary, font = F.body, align = CENTER })
local diamond = Kit.diamond(stage, 0, 0, 10, C.accent)
fade(title, "TextTransparency", 0)
fade(subtitle, "TextTransparency", 0)
fade(ruleThick, "BackgroundTransparency", 0.4)
fade(ruleThin, "BackgroundTransparency", 0.65)
fade(diamond, "BackgroundTransparency", 0)

Kit.onLayout(gui, function(compact: boolean, scale: number)
	local w, h = if compact then 520 else 720, if compact then 220 else 300
	local middle = h / 2
	stage.Size = UDim2.fromOffset(w, h)
	stageScale.Scale = scale
	title.Position = UDim2.fromOffset(0, middle - (if compact then 58 else 78))
	title.Size = UDim2.fromOffset(w, if compact then 48 else 64)
	title.TextSize = Kit.textSize(if compact then 36 else 48)
	ruleThick.Position = UDim2.fromOffset(w / 2 - 110, middle + 2)
	ruleThin.Position = UDim2.fromOffset(w / 2 - 110, middle + 6)
	subtitle.Position = UDim2.fromOffset(0, middle + (if compact then 16 else 20))
	subtitle.Size = UDim2.fromOffset(w, 30)
	subtitle.TextSize = Kit.textSize(if compact then 17 else 20)
	diamond.Position = UDim2.fromOffset(w / 2 - 5, middle + (if compact then 56 else 66))
end)

local alpha = 0 -- 0 = 안 보임, 1 = 완전히 덮음
local travelling = false
local arrivedAt: number? = nil

RunService.RenderStepped:Connect(function(dt: number)
	local train = Workspace:FindFirstChild("SubwayTrain")
	local moving = train ~= nil and train:GetAttribute("MotionStart") ~= nil

	if train and moving and not travelling then
		travelling, arrivedAt = true, nil
		local station = tonumber(train:GetAttribute("StationCount")) or 1
		-- 정차 위치(0)에서 떠나는 중이면 다음 역, 첫 진입이면 지금 번호
		if train:GetAttribute("MotionFrom") == 0 then
			station += 1
		end
		subtitle.Text = `다음 역 · {station}역`
	elseif not moving and travelling then
		travelling, arrivedAt = false, os.clock()
	end

	local covering = travelling or (arrivedAt ~= nil and os.clock() - arrivedAt < ARRIVE_HOLD)
	if not Kit.hudVisible() then
		alpha = 0
	elseif covering then
		alpha = math.min(1, alpha + dt / FADE_IN)
	else
		alpha = math.max(0, alpha - dt / FADE_OUT)
	end

	gui.Enabled = alpha > 0
	if not gui.Enabled then
		return
	end
	local hidden = 1 - alpha
	veil.BackgroundTransparency = hidden
	for _, entry in fades do
		(entry.item :: any)[entry.property] = 1 - (1 - entry.base) * alpha
	end
	moveLights(os.clock())
	title.Text = "이동 중" .. string.rep(".", 1 + math.floor(os.clock() / DOT_INTERVAL) % 3)
end)
