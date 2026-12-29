-- 게임 HUD: 상단 상태 카드(역·안내·남은 시간·열차 연료), 알림, 소음 미터, 손전등 배터리.
-- 로비·처형 연출·게임 오버에서는 UiKit 규칙에 따라 통째로 숨는다.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Kit = require(script.Parent:WaitForChild("UiKit") :: ModuleScript)
local C, F = Kit.Color, Kit.Font

local player = Players.LocalPlayer

local DEPART_FUEL = 20 -- 출발에 필요한 연료(%) - TrainStateMachine과 동일
local LOW_BATTERY_PCT = 20 -- 이 이하에서 빨갛게
local CLOSING_SECONDS = 20 -- 정차 시간이 이만큼 남으면 '곧 문이 닫힙니다'
local TOAST_SECONDS = 4
local TOAST_REPEAT_SECONDS = 20 -- 같은 문구가 이 시간 안에 반복되면 무시
local MAX_TOASTS = 2
local POLL_INTERVAL = 0.1

-- 소음: NoiseEmitter 가 보내는 반경(걷기 18, 달리기 42, 점프 50)을 그대로 읽는다
local MAX_NOISE_RADIUS = 50
local NOISE_DECAY = 28 -- 초당 줄어드는 반경
local NOISE_SEGMENTS = 10

local FLASHLIGHT_TOOL_NAMES = {
	["Flashlight"] = true,
	["flashlight"] = true,
	["손전등"] = true,
}

local RIGHT = Enum.TextXAlignment.Right

local gui = Kit.screen("GameHudGui", 40)
gui.Enabled = false

------------------------------------------------------------------
-- 상태 (화면을 다시 만들어도 유지)
------------------------------------------------------------------
local compact = false
local scale = 1

local station = 0
local message = ""
local compactMessage = ""
local remaining: number? = nil
local syncedAt = 0
local arriving = false

local lastFuel: number? = nil
local lowFuelWarned = false
local currentNoise = 0

type Toast = { frame: Frame?, text: string, short: string, kind: string }
local toasts: { Toast } = {}
local lastToastAt: { [string]: number } = {}

type View = {
	card: Frame,
	cardStroke: UIStroke,
	tag: Frame,
	message: TextLabel,
	time: TextLabel,
	fuelTitle: TextLabel,
	fuelValue: TextLabel,
	fuelFill: Frame,
	toastList: Frame,
	noiseStroke: UIStroke,
	noiseState: TextLabel,
	segments: { Frame },
	battery: Frame,
	batteryStroke: UIStroke,
	batteryTitle: TextLabel,
	batteryValue: TextLabel,
	batteryFill: Frame,
}
local view: View

local function pick<T>(desktop: T, phone: T): T
	return if compact then phone else desktop
end

------------------------------------------------------------------
-- 알림
------------------------------------------------------------------
local TOAST_STYLES = {
	warning = { dot = C.warning, line = C.warning },
	danger = { dot = C.danger, line = C.dangerLine },
	success = { dot = C.success, line = C.success },
}

local function drawToast(toast: Toast, order: number)
	local style = TOAST_STYLES[toast.kind]
	local frame = Instance.new("Frame")
	frame.AutomaticSize = Enum.AutomaticSize.X
	frame.Size = UDim2.fromOffset(0, pick(36, 28))
	frame.BackgroundColor3 = C.surface1
	frame.BorderSizePixel = 0
	frame.LayoutOrder = order
	Kit.corner(frame, 8)
	Kit.stroke(frame, style.line)
	Kit.padding(frame, pick(16, 10), 0)
	Kit.row(frame, pick(8, 4))
	Kit.frame(frame, 0, 0, 8, 8, { color = style.dot, radius = 9999 })
	local label = Kit.label(frame, 0, 0, 0, pick(36, 28), if compact then toast.short else toast.text, pick(14, 12))
	label.RichText = false -- 플레이어 이름이 들어갈 수 있다
	label.AutomaticSize = Enum.AutomaticSize.X
	label.LayoutOrder = 1
	frame.Parent = view.toastList
	toast.frame = frame
end

local function removeToast(toast: Toast)
	local index = table.find(toasts, toast)
	if index then
		table.remove(toasts, index)
	end
	if toast.frame then
		toast.frame:Destroy()
	end
end

local toastOrder = 0

local function showToast(text: string, kind: string, short: string?)
	local now = os.clock()
	if lastToastAt[text] and now - lastToastAt[text] < TOAST_REPEAT_SECONDS then
		return
	end
	lastToastAt[text] = now

	while #toasts >= MAX_TOASTS do
		removeToast(toasts[1])
	end
	local toast: Toast = { frame = nil, text = text, short = short or text, kind = kind }
	table.insert(toasts, toast)
	toastOrder += 1
	if view then
		drawToast(toast, toastOrder)
	end
	task.delay(TOAST_SECONDS, removeToast, toast)
end

------------------------------------------------------------------
-- 화면
------------------------------------------------------------------
local function meterCard(parent: Instance, x: number, title: string): (Frame, UIStroke, TextLabel, TextLabel, number, number)
	local w, h = pick(172, 129), pick(52, 36)
	local px = pick(10, 8)
	local top = pick(11, 5)
	local card = Kit.frame(parent, x, 0, w, h, { color = C.surface1, radius = 8 })
	local stroke = Kit.stroke(card, C.border)
	local name = Kit.label(card, px, top, w - px * 2, 16, title, 12, { color = C.secondary, font = F.regular })
	local value = Kit.label(card, px, top, w - px * 2, 16, "", 12, { font = F.regular, align = RIGHT })
	return card, stroke, name, value, px, top + 16 + pick(8, 4)
end

local function build(): View
	gui:ClearAllChildren()

	-- 상단 상태 카드
	local cardW, cardH = pick(480, 360), pick(76, 56)
	local top = pick(12, 8)
	local cardHolder, cardScale = Kit.holder(gui, Vector2.new(0.5, 0), cardW, cardH)
	cardScale.Scale = scale
	cardHolder.Position = UDim2.new(0.5, 0, 0, top * scale)
	local card = Kit.frame(cardHolder, 0, 0, cardW, cardH, { color = C.surface1, radius = 12 })
	local cardStroke = Kit.stroke(card, C.border)

	local px, py = pick(12, 8), pick(12, 6)
	local inner = cardW - px * 2
	local rowH = pick(28, 24)

	local first = Kit.frame(card, px, py, inner, rowH)
	Kit.row(first, 8)
	local tag = Kit.tag(first, 0, 0, "1역", "success")
	local messageLabel = Kit.label(first, 0, 0, 0, rowH, "", pick(14, 12))
	messageLabel.LayoutOrder = 2
	messageLabel.RichText = false
	messageLabel.TextTruncate = Enum.TextTruncate.AtEnd
	Kit.fill(messageLabel)
	local time = Kit.label(first, 0, 0, 0, rowH, "", pick(18, 16), { font = F.semibold, align = RIGHT })
	time.AutomaticSize = Enum.AutomaticSize.X
	time.LayoutOrder = 3

	local second = Kit.frame(card, px, py + rowH + pick(8, 4), inner, 16)
	Kit.row(second, 8)
	local fuelTitle = Kit.label(second, 0, 0, 0, 16, "열차 연료", 12, { font = F.regular })
	fuelTitle.AutomaticSize = Enum.AutomaticSize.X
	fuelTitle.LayoutOrder = 1
	local track = Kit.frame(second, 0, 0, 0, 16)
	track.LayoutOrder = 2
	Kit.fill(track)
	local back, fuelFill = Kit.bar(track, 0, 5, 0, C.warning)
	back.Size = UDim2.new(1, 0, 0, 6)
	-- 출발 기준(20%) 눈금
	local tick = Kit.frame(back, 0, 0, 2, 12, { color = C.text })
	tick.AnchorPoint = Vector2.new(0.5, 0.5)
	tick.Position = UDim2.fromScale(DEPART_FUEL / 100, 0.5)
	tick.ZIndex = 2
	local fuelValue = Kit.label(second, 0, 0, 0, 16, "", 12, { font = F.regular, align = RIGHT })
	fuelValue.AutomaticSize = Enum.AutomaticSize.X
	fuelValue.LayoutOrder = 3

	-- 알림: 상태 카드 아래
	local toastHolder, toastScale = Kit.holder(gui, Vector2.new(0.5, 0), 820, 100)
	toastScale.Scale = scale
	toastHolder.Position = UDim2.new(0.5, 0, 0, (top + cardH + pick(8, 6)) * scale)
	local list = Instance.new("UIListLayout")
	list.HorizontalAlignment = Enum.HorizontalAlignment.Center
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Padding = UDim.new(0, pick(8, 4))
	list.Parent = toastHolder

	-- 내 상태: 인벤토리 위
	local gap = pick(8, 6)
	local meterW, meterH = pick(172, 129), pick(52, 36)
	local statusHolder, statusScale = Kit.holder(gui, Vector2.new(0.5, 1), meterW * 2 + gap, meterH)
	statusScale.Scale = scale
	statusHolder.Position = UDim2.new(0.5, 0, 1, -pick(88, 62) * scale)

	local noiseCard, noiseStroke, _, noiseState, mx, barY = meterCard(statusHolder, 0, "소음")
	local segments = {}
	local segmentW = (meterW - mx * 2 - 2 * (NOISE_SEGMENTS - 1)) / NOISE_SEGMENTS
	for i = 1, NOISE_SEGMENTS do
		segments[i] = Kit.frame(noiseCard, mx + (i - 1) * (segmentW + 2), barY, segmentW, 6, {
			color = C.pressed,
			radius = 2,
		})
	end

	local battery, batteryStroke, batteryTitle, batteryValue = meterCard(statusHolder, meterW + gap, "손전등")
	battery.Visible = false
	local _, batteryFill = Kit.bar(battery, mx, barY, meterW - mx * 2, C.primary)

	return {
		card = cardHolder,
		cardStroke = cardStroke,
		tag = tag,
		message = messageLabel,
		time = time,
		fuelTitle = fuelTitle,
		fuelValue = fuelValue,
		fuelFill = fuelFill,
		toastList = toastHolder,
		noiseStroke = noiseStroke,
		noiseState = noiseState,
		segments = segments,
		battery = battery,
		batteryStroke = batteryStroke,
		batteryTitle = batteryTitle,
		batteryValue = batteryValue,
		batteryFill = batteryFill,
	}
end

------------------------------------------------------------------
-- 열차 상태
------------------------------------------------------------------
local function onTrainStatus(state: any, text: any, count: any, seconds: any)
	if typeof(text) ~= "string" or text == "" then
		return
	end
	local left = math.max(0, tonumber(seconds) or 0)

	-- 나에게만 오는 연료 주입 안내와 경고는 알림으로
	if string.find(text, "연료 부족", 1, true) then
		showToast(`연료 부족 - 출발하려면 {DEPART_FUEL}% 이상 필요합니다`, "danger")
		message, compactMessage = "정차 중 · 출발 보류", "정차 중 · 출발 보류"
		remaining = 0
	elseif string.find(text, "열차 밖 승객", 1, true) then
		showToast(text, "warning", (string.gsub(text, "^경고! ", "")))
		message, compactMessage = "정차 중 · 곧 문이 닫힙니다", "정차 중 · 곧 문이 닫힙니다"
		remaining = left
	elseif string.find(text, "^연료") then
		showToast(text, if string.find(text, "주입 완료", 1, true) then "success" else "warning")
		return
	elseif string.find(text, "^%d+역 %- ") then
		-- 정차 안내 (1초마다 온다)
		local goal = string.gsub(text, "^%d+역 %- ", "")
		if left <= CLOSING_SECONDS then
			message, compactMessage = "정차 중 · 곧 문이 닫힙니다", "정차 중 · 곧 문이 닫힙니다"
		else
			message, compactMessage = "정차 중 · " .. goal, goal
		end
		remaining = left
	else
		message, compactMessage = text, text
		remaining = left
	end

	station = math.max(1, math.floor(tonumber(count) or 1))
	arriving = state == "Arriving"
	syncedAt = os.clock()
end

------------------------------------------------------------------
-- 손전등 배터리
------------------------------------------------------------------
local function findFlashlight(): Tool?
	for _, container in { player.Character, player:FindFirstChildOfClass("Backpack") } do
		for _, child in container:GetChildren() do
			if child:IsA("Tool") and (FLASHLIGHT_TOOL_NAMES[child.Name] or child:GetAttribute("IsFlashlight") == true) then
				return child
			end
		end
	end
	return nil
end

local function updateBattery()
	local tool = findFlashlight()
	view.battery.Visible = tool ~= nil
	if not tool then
		return
	end

	local maxB = tool:GetAttribute("MaxBattery")
	if typeof(maxB) ~= "number" or maxB <= 0 then
		maxB = 100
	end
	local current = tool:GetAttribute("Battery")
	if typeof(current) ~= "number" then
		current = maxB
	end
	local infinite = tool:GetAttribute("InfiniteBattery") == true

	local pct = math.clamp(current / maxB * 100, 0, 100)
	local low = not infinite and pct <= LOW_BATTERY_PCT

	view.batteryFill.Size = UDim2.fromScale(if infinite then 1 else pct / 100, 1)
	view.batteryFill.BackgroundColor3 = if low then C.danger else C.primary
	view.batteryStroke.Color = if low then C.dangerLine else C.border
	view.batteryValue.Text = if infinite then "∞" else `{math.ceil(pct - 0.0001)}%`
	view.batteryValue.TextColor3 = if low then C.danger else C.text
	view.batteryTitle.TextColor3 = if low then C.danger else C.secondary
	view.batteryTitle.Text = if infinite then "손전등 · 무한" elseif maxB ~= 100 then `손전등 · 용량 {maxB}` else "손전등"
end

------------------------------------------------------------------
-- 열차 연료 · 시간 · 소음
------------------------------------------------------------------
local function updateFuel()
	local train = Workspace:FindFirstChild("SubwayTrain")
	local value = train and train:GetAttribute("Fuel")
	if typeof(value) == "number" then
		lastFuel = value
	end

	if lastFuel == nil then
		view.fuelValue.Text = "--"
		view.fuelFill.Size = UDim2.fromScale(0, 1)
		return
	end

	local fuel = math.clamp(lastFuel, 0, 100)
	local low = fuel < DEPART_FUEL
	view.fuelFill.Size = UDim2.fromScale(fuel / 100, 1)
	view.fuelFill.BackgroundColor3 = if low then C.danger else C.warning
	view.fuelValue.Text = `{math.floor(fuel + 0.5)}%`
	view.fuelValue.TextColor3 = if low then C.danger else C.text
	view.fuelTitle.TextColor3 = if low then C.danger else C.secondary
	view.cardStroke.Color = if low then C.dangerLine else C.border

	-- 출발 기준 아래로 떨어질 때 한 번 경고
	if low and not lowFuelWarned then
		lowFuelWarned = true
		showToast(`연료 부족 - 출발하려면 {DEPART_FUEL}% 이상 필요합니다`, "danger")
	elseif not low then
		lowFuelWarned = false
	end
end

local function updateStatus()
	view.tag.Visible = station > 0
	Kit.setTag(view.tag, `{station}역`, "success")
	view.message.Text = if compact then compactMessage else message

	if remaining == nil then
		view.time.Text = ""
		return
	end
	local seconds = math.max(0, math.ceil(remaining - (os.clock() - syncedAt)))
	if arriving and seconds <= 2 then
		view.time.Text = "도착"
	else
		view.time.Text = string.format("%d:%02d", seconds // 60, seconds % 60)
	end
end

local function updateNoise()
	local ratio = math.clamp(currentNoise / MAX_NOISE_RADIUS, 0, 1)
	local text, color, loud = "조용함", C.success, false
	if ratio >= 0.7 then
		text, color, loud = "시끄러움", C.warning, true
	elseif ratio >= 0.3 then
		text, color = "주의", C.warning
	end
	local lit = math.clamp(math.ceil(ratio * NOISE_SEGMENTS), 1, NOISE_SEGMENTS)
	view.noiseState.Text = text
	view.noiseState.TextColor3 = color
	view.noiseStroke.Color = if loud then C.warning else C.border
	for i, segment in view.segments do
		segment.BackgroundColor3 = if i <= lit then color else C.pressed
	end
end

------------------------------------------------------------------
-- 연결
------------------------------------------------------------------
Kit.onLayout(gui, function(nowCompact: boolean, nowScale: number)
	compact, scale = nowCompact, nowScale
	view = build()
	for index, toast in toasts do
		drawToast(toast, index)
	end
	updateBattery()
	updateFuel()
	updateStatus()
	updateNoise()
end)
Kit.bindHud(gui)

task.spawn(function()
	local event = ReplicatedStorage:WaitForChild("TrainStatusEvent", 30)
	if event and event:IsA("RemoteEvent") then
		event.OnClientEvent:Connect(onTrainStatus)
	else
		warn("[GameHud] TrainStatusEvent를 찾지 못했습니다.")
	end
end)

task.spawn(function()
	local signal = ReplicatedStorage:WaitForChild("LocalNoiseSignal", 30)
	if signal and signal:IsA("BindableEvent") then
		signal.Event:Connect(function(radius: number)
			-- 지금 값보다 큰 소리가 들어오면 바로 올린다
			currentNoise = math.max(currentNoise, math.min(radius, MAX_NOISE_RADIUS))
		end)
	else
		warn("[GameHud] LocalNoiseSignal을 찾지 못했습니다.")
	end
end)

local accum = 0
RunService.Heartbeat:Connect(function(dt: number)
	currentNoise = math.max(0, currentNoise - NOISE_DECAY * dt)
	if not view or not gui.Enabled then
		return
	end
	updateNoise()
	accum += dt
	if accum < POLL_INTERVAL then
		return
	end
	accum = 0
	updateBattery()
	updateFuel()
	updateStatus()
end)
