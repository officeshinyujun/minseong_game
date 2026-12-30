-- 화면 UI 공용 토큰과 부품. 좌표와 크기는 Figma 시안의 px 값을 그대로 넣고 UIScale 로 키우거나 줄인다.
-- 창이 하나라도 열려 있으면 마우스를 풀어 준다 (setWindow + backdrop 의 Modal).

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local player = Players.LocalPlayer

local Kit = {}

-- HowToUI 가 채운다 (LobbyUI 의 '하는 법' 버튼이 부른다)
Kit.openHowTo = nil :: (() -> ())?
Kit.closeHowTo = nil :: (() -> ())?

-- 키보드와 터치 버튼이 같이 쓰는 동작. 각 컨트롤러가 채우고 TouchControls 가 부른다.
Kit.actions = {} :: {
	toggleCrouch: (() -> ())?,
	toggleSprint: (() -> ())?,
	toggleFlashlight: (() -> ())?,
	flashlightState: (() -> (boolean, boolean))?, -- 켜짐, 누를 수 있음
	drop: (() -> ())?,
	canDrop: (() -> boolean)?,
}

-- 디자인 "막차 기록": 낡은 종이·잉크·마른 피. 화면은 이 이름만 쓴다.
Kit.Color = {
	canvas = Color3.fromHex("080706"),
	surface = Color3.fromHex("100E0C"),
	surface2 = Color3.fromHex("1A1714"),
	text = Color3.fromHex("E8E0CF"),
	secondary = Color3.fromHex("B4AB9A"),
	faint = Color3.fromHex("6E665A"), -- 장식·테두리만. 글자에는 쓰지 않는다
	line = Color3.fromHex("E8E0CF"),
	accent = Color3.fromHex("9E2B25"), -- 채움에만. 빨간 글자는 danger
	onPrimary = Color3.fromHex("F4ECDB"),
	danger = Color3.fromHex("F08A7C"),
	warning = Color3.fromHex("DCAE5C"),
	success = Color3.fromHex("A3C09E"),
	alert = Color3.fromHex("2A1C0C"), -- 알림의 갈색 잉크 막
	alertText = Color3.fromHex("F6E3BC"),
}
local C = Kit.Color

-- 한글을 자체 글리프로 그리는 글꼴은 이 둘뿐이다. 명조(Serif)는 SemiBold 이상만 (그 아래는 흐리다)
local SERIF = 12187366846 -- Noto Serif HK
local GOTHIC = 12187361718 -- Nanum Gothic
Kit.Font = {
	title = Font.fromId(SERIF, Enum.FontWeight.Heavy),
	bold = Font.fromId(SERIF, Enum.FontWeight.Bold),
	body = Font.fromId(SERIF, Enum.FontWeight.SemiBold),
	small = Font.fromId(GOTHIC, Enum.FontWeight.Regular),
	smallBold = Font.fromId(GOTHIC, Enum.FontWeight.Bold),
	smallHeavy = Font.fromId(GOTHIC, Enum.FontWeight.ExtraBold),
}
local F = Kit.Font

-- Roblox TextSize 는 줄 높이에 가까워서 시안 px 보다 조금 크게 준다
function Kit.textSize(css: number): number
	return math.floor(css * 1.15 + 0.5)
end

function Kit.stroke(parent: Instance, color: Color3, thickness: number?, transparency: number?): UIStroke
	local stroke = Instance.new("UIStroke")
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Color = color
	stroke.Thickness = thickness or 1
	stroke.Transparency = transparency or 0
	stroke.Parent = parent
	return stroke
end

type BoxOptions = {
	color: Color3?,
	transparency: number?,
	stroke: Color3?,
	thickness: number?,
	strokeTransparency: number?,
}

function Kit.frame(parent: Instance, x: number, y: number, w: number, h: number, options: BoxOptions?): Frame
	local o: BoxOptions = options or {}
	local frame = Instance.new("Frame")
	frame.Position = UDim2.fromOffset(x, y)
	frame.Size = UDim2.fromOffset(w, h)
	frame.BorderSizePixel = 0
	frame.BackgroundColor3 = o.color or C.surface
	frame.BackgroundTransparency = o.transparency or (if o.color then 0 else 1)
	if o.stroke then
		Kit.stroke(frame, o.stroke, o.thickness, o.strokeTransparency)
	end
	frame.Parent = parent
	return frame
end

type TextOptions = {
	color: Color3?,
	font: Font?,
	align: Enum.TextXAlignment?,
}

function Kit.label(parent: Instance, x: number, y: number, w: number, h: number, text: string, css: number, options: TextOptions?): TextLabel
	local o: TextOptions = options or {}
	local label = Instance.new("TextLabel")
	label.Position = UDim2.fromOffset(x, y)
	label.Size = UDim2.fromOffset(w, h)
	label.BackgroundTransparency = 1
	label.RichText = true
	label.Text = text
	label.TextSize = Kit.textSize(css)
	label.FontFace = o.font or (if css <= 12 then F.small else F.body)
	label.TextColor3 = o.color or C.text
	label.TextXAlignment = o.align or Enum.TextXAlignment.Left
	label.Parent = parent
	return label
end

-- RichText 안에서 일부 글자만 강조한다
function Kit.strong(text: string, color: Color3?): string
	return `<font weight="bold" color="#{(color or C.text):ToHex()}">{text}</font>`
end

local function padding(parent: Instance, x: number, y: number)
	local pad = Instance.new("UIPadding")
	pad.PaddingLeft = UDim.new(0, x)
	pad.PaddingRight = UDim.new(0, x)
	pad.PaddingTop = UDim.new(0, y)
	pad.PaddingBottom = UDim.new(0, y)
	pad.Parent = parent
end
Kit.padding = padding

function Kit.row(parent: Instance, gap: number, align: Enum.HorizontalAlignment?): UIListLayout
	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Horizontal
	layout.VerticalAlignment = Enum.VerticalAlignment.Center
	layout.HorizontalAlignment = align or Enum.HorizontalAlignment.Left
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, gap)
	layout.Parent = parent
	return layout
end

-- 남은 너비를 채우는 항목
function Kit.fill(item: GuiObject)
	local flex = Instance.new("UIFlexItem")
	flex.FlexMode = Enum.UIFlexMode.Fill
	flex.Parent = item
end

-- ───────── 장식: 겹줄 · 패널 · 도장 · 마름모 ─────────

local function fadeEdges(parent: Instance, edge: number)
	local gradient = Instance.new("UIGradient")
	gradient.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(edge, 0),
		NumberSequenceKeypoint.new(1 - edge, 0),
		NumberSequenceKeypoint.new(1, 1),
	})
	gradient.Parent = parent
end

-- 겹줄: 2px + 간격 2px + 1px (높이 5)
function Kit.rule(parent: Instance, x: number, y: number, w: number, transparency: number?): (Frame, Frame)
	local t = transparency or 0.35
	local thick = Kit.frame(parent, x, y, w, 2, { color = C.line, transparency = t })
	local thin = Kit.frame(parent, x, y + 4, w, 1, { color = C.line, transparency = t + 0.25 })
	return thick, thin
end

type PanelOptions = {
	transparency: number?,
	fade: boolean?, -- 좌우 가장자리가 번지며 사라진다 (HUD 카드)
	tone: Color3?, -- 줄 색으로 상태를 알린다
}

-- 잉크 막 + 위 겹줄, 아래 한 줄. 모서리는 각지게. 줄은 비율 크기라 패널 높이를 바꿔도 따라간다.
function Kit.panel(parent: Instance, x: number, y: number, w: number, h: number, options: PanelOptions?): Frame
	local o: PanelOptions = options or {}
	local panel = Kit.frame(parent, x, y, w, h, { color = C.surface, transparency = o.transparency or 0.08 })
	local inset = 0
	if o.fade then
		fadeEdges(panel, 0.14)
		inset = 0.06
	end
	for _, spec in { { 0, 0, 2, 0.35 }, { 0, 4, 1, 0.6 }, { 1, -1, 1, 0.6 } } do
		local rule = Instance.new("Frame")
		rule.Name = "Rule"
		rule.Position = UDim2.new(inset, 0, spec[1], spec[2])
		rule.Size = UDim2.new(1 - inset * 2, 0, 0, spec[3])
		rule.BorderSizePixel = 0
		rule:SetAttribute("Base", spec[4])
		rule.Parent = panel
	end
	Kit.setTone(panel, o.tone)
	return panel
end

function Kit.setTone(panel: Frame, tone: Color3?)
	for _, child in panel:GetChildren() do
		if child.Name == "Rule" and child:IsA("Frame") then
			local base = child:GetAttribute("Base") :: number
			child.BackgroundColor3 = tone or C.line
			child.BackgroundTransparency = if tone then base - 0.25 else base
		end
	end
end

function Kit.diamond(parent: Instance, x: number, y: number, size: number, color: Color3): Frame
	local diamond = Kit.frame(parent, x, y, size, size, { color = color })
	diamond.Rotation = 45
	return diamond
end

-- 붉은 도장 (역 번호·순서 번호). inner 는 안쪽 1px 테두리 (작은 화면에서는 뺀다)
function Kit.stamp(parent: Instance, x: number, y: number, w: number, h: number, text: string, css: number, inner: boolean): (Frame, TextLabel)
	local stamp = Kit.frame(parent, x, y, w, h, { color = C.accent, transparency = 0.1 })
	stamp.Rotation = -4
	if inner then
		local edge = Kit.frame(stamp, 0, 0, 0, 0, { stroke = C.onPrimary, strokeTransparency = 0.2 })
		edge.Position = UDim2.fromOffset(2, 2)
		edge.Size = UDim2.new(1, -4, 1, -4)
	end
	local label = Kit.label(stamp, 0, 0, 0, 0, text, css, {
		color = C.onPrimary,
		font = F.title,
		align = Enum.TextXAlignment.Center,
	})
	label.Size = UDim2.fromScale(1, 1)
	return stamp, label
end

-- 알림: 갈색 잉크 막 + 마름모. 글 길이에 맞춰 늘어난다.
function Kit.toast(parent: Instance, text: string, color: Color3, compact: boolean): (Frame, TextLabel)
	local height = if compact then 28 else 36
	local toast = Instance.new("Frame")
	toast.AutomaticSize = Enum.AutomaticSize.X
	toast.Size = UDim2.fromOffset(if compact then 268 else 330, height) -- 최소 크기
	toast.BackgroundColor3 = C.alert
	toast.BackgroundTransparency = 0.04
	toast.BorderSizePixel = 0
	fadeEdges(toast, 0.12)
	padding(toast, if compact then 30 else 40, 0)
	Kit.row(toast, if compact then 8 else 10, Enum.HorizontalAlignment.Center)
	Kit.diamond(toast, 0, 0, 8, color)
	local label = Kit.label(toast, 0, 0, 0, height, "", if compact then 12 else 14, { color = C.alertText, font = F.body })
	label.RichText = false -- 플레이어 이름이 들어갈 수 있다
	label.Text = text
	label.AutomaticSize = Enum.AutomaticSize.X
	label.LayoutOrder = 1
	toast.Parent = parent
	return toast, label
end

-- ───────── 버튼 ─────────

export type ButtonStyle = "primary" | "secondary" | "filled" | "soft" | "ghost" | "danger"

type ButtonLook = {
	bg: Color3,
	bgTransparency: number,
	text: Color3,
	line: Color3?,
	lineTransparency: number?,
	thickness: number?,
	inner: boolean?, -- 채움 안쪽의 1px 선
}

local QUIET: ButtonLook =
	{ bg = C.surface2, bgTransparency = 0.25, text = C.text, line = C.line, lineTransparency = 0.6 }

local BUTTON_STYLES: { [string]: ButtonLook } = {
	primary = { bg = C.accent, bgTransparency = 0, text = C.onPrimary, inner = true },
	secondary = QUIET,
	filled = QUIET,
	soft = { bg = C.surface2, bgTransparency = 0, text = C.text, line = C.line, lineTransparency = 0, thickness = 2 },
	ghost = { bg = C.surface2, bgTransparency = 1, text = C.secondary },
	danger = { bg = C.surface2, bgTransparency = 0, text = C.danger, line = C.danger, thickness = 2 },
}

-- 눌린 동안 1px 아래로
local function sink(button: TextButton, down: boolean)
	if (button:GetAttribute("Sunk") == true) == down then
		return
	end
	button:SetAttribute("Sunk", down)
	button.Position += UDim2.fromOffset(0, if down then 1 else -1)
end

local function paintButton(button: TextButton)
	local look = BUTTON_STYLES[button:GetAttribute("Style") :: string]
	local enabled = button:GetAttribute("Disabled") ~= true
	local state = if enabled then button:GetAttribute("Pointer") else nil
	local bg, transparency = look.bg, look.bgTransparency
	if not enabled then
		bg, transparency = C.surface2, 0.25
	elseif state == "pressed" then
		bg, transparency = look.bg:Lerp(Color3.new(0, 0, 0), 0.1), math.min(transparency, 0.1)
	elseif state == "hover" then
		bg, transparency = look.bg:Lerp(Color3.new(1, 1, 1), 0.08), math.min(transparency, 0.1)
	end
	sink(button, state == "pressed")
	button.BackgroundColor3 = bg
	button.BackgroundTransparency = transparency
	button.TextColor3 = if enabled then look.text else C.secondary
	button.Active = enabled
	local stroke = button:FindFirstChildOfClass("UIStroke")
	if stroke then
		stroke.Enabled = not enabled or look.line ~= nil
		stroke.Color = if enabled then look.line or C.line else C.line
		stroke.Thickness = if enabled then look.thickness or 1 else 1
		stroke.Transparency = if enabled then look.lineTransparency or 0 else 0.85
	end
	local inner = button:FindFirstChild("Inner") :: Frame?
	if inner then
		inner.Visible = enabled and look.inner == true
	end
end

function Kit.setStyle(button: TextButton, style: ButtonStyle)
	button:SetAttribute("Style", style)
	paintButton(button)
end

function Kit.setEnabled(button: TextButton, enabled: boolean)
	button:SetAttribute("Disabled", not enabled)
	paintButton(button)
end

function Kit.button(parent: Instance, x: number, y: number, w: number, h: number, text: string, css: number, style: ButtonStyle): TextButton
	local button = Instance.new("TextButton")
	button.Position = UDim2.fromOffset(x, y)
	button.Size = UDim2.fromOffset(w, h)
	button.BorderSizePixel = 0
	button.Text = text
	button.TextSize = Kit.textSize(css)
	button.FontFace = if css <= 12 then F.smallHeavy else F.bold
	button.AutoButtonColor = false
	Kit.stroke(button, C.line)
	local inner = Kit.frame(button, 4, 4, 0, 0, { stroke = C.onPrimary, strokeTransparency = 0.55 })
	inner.Name = "Inner"
	inner.Size = UDim2.new(1, -8, 1, -8)
	Kit.setStyle(button, style)

	local function pointer(state: string?)
		button:SetAttribute("Pointer", state)
		paintButton(button)
	end
	button.MouseEnter:Connect(function()
		pointer("hover")
	end)
	button.MouseLeave:Connect(function()
		pointer(nil)
	end)
	button.MouseButton1Down:Connect(function()
		pointer("pressed")
	end)
	button.MouseButton1Up:Connect(function()
		pointer("hover")
	end)

	button.Parent = parent
	return button
end

-- ───────── 태그 · 키 · 게이지 ─────────

-- 도장 테두리. host 는 방장 (2px, 비뚤게)
export type TagKind = "neutral" | "success" | "warning" | "danger" | "host"

local TAG_STYLES = {
	neutral = { color = C.secondary, thickness = 1, rotation = 0 },
	success = { color = C.success, thickness = 1, rotation = 0 },
	warning = { color = C.warning, thickness = 1, rotation = 0 },
	danger = { color = C.danger, thickness = 1, rotation = 0 },
	host = { color = C.danger, thickness = 2, rotation = -3 },
}

-- 글자 길이에 맞춰 늘어나는 태그 (높이 22)
function Kit.tag(parent: Instance, x: number, y: number, text: string, kind: TagKind): Frame
	local tag = Instance.new("Frame")
	tag.Position = UDim2.fromOffset(x, y)
	tag.AutomaticSize = Enum.AutomaticSize.X
	tag.Size = UDim2.fromOffset(0, 22)
	tag.BackgroundTransparency = 1
	tag.BorderSizePixel = 0
	Kit.stroke(tag, C.secondary)
	padding(tag, 10, 0)
	Kit.row(tag, 4)
	local label = Kit.label(tag, 0, 0, 0, 22, text, 12, { font = F.bold })
	label.Name = "Label"
	label.AutomaticSize = Enum.AutomaticSize.X
	Kit.setTag(tag, text, kind)
	tag.Parent = parent
	return tag
end

function Kit.setTag(tag: Frame, text: string, kind: TagKind)
	local style = TAG_STYLES[kind]
	local label = tag:FindFirstChild("Label") :: TextLabel
	label.Text = text
	label.TextColor3 = style.color
	tag.Rotation = style.rotation
	local stroke = tag:FindFirstChildOfClass("UIStroke") :: UIStroke
	stroke.Color = style.color
	stroke.Thickness = style.thickness
end

function Kit.kbd(parent: Instance, text: string, order: number?): TextLabel
	local cap = Instance.new("TextLabel")
	cap.LayoutOrder = order or 0
	cap.AutomaticSize = Enum.AutomaticSize.X
	cap.Size = UDim2.fromOffset(8, 20) -- 좌우 padding 6 을 더해 최소 20
	cap.BackgroundColor3 = C.surface2
	cap.BorderSizePixel = 0
	cap.Text = text
	cap.TextColor3 = C.text
	cap.TextSize = Kit.textSize(12)
	cap.FontFace = F.smallBold
	padding(cap, 6, 0)
	Kit.stroke(cap, C.line, 1, 0.6)
	cap.Parent = parent
	return cap
end

export type Segment = string | { key: string }

-- 글자와 키 모양이 섞인 한 줄. centerY 는 줄의 가운데. maxWidth 를 넘으면 줄 전체를 줄인다.
-- stageScale 은 이 줄이 올라간 화면의 UIScale.
function Kit.line(
	parent: Instance,
	x: number,
	centerY: number,
	maxWidth: number,
	segments: { Segment },
	css: number,
	color: Color3,
	stageScale: UIScale,
	font: Font?
): Frame
	local gap = 4
	local row = Instance.new("Frame")
	row.AnchorPoint = Vector2.new(0, 0.5)
	row.Position = UDim2.fromOffset(x, centerY)
	row.AutomaticSize = Enum.AutomaticSize.X
	row.Size = UDim2.fromOffset(0, 24)
	row.BackgroundTransparency = 1
	Kit.row(row, gap)

	for order, segment in segments do
		if type(segment) == "string" then
			local label = Kit.label(row, 0, 0, 0, 24, segment, css, { color = color, font = font or F.small })
			label.LayoutOrder = order
			label.AutomaticSize = Enum.AutomaticSize.X
		else
			Kit.kbd(row, segment.key, order)
		end
	end

	local rowScale = Instance.new("UIScale")
	rowScale.Parent = row
	row.Parent = parent

	local function fit()
		local total, count = 0, 0
		for _, child in row:GetChildren() do
			if child:IsA("GuiObject") then
				total += child.AbsoluteSize.X
				count += 1
			end
		end
		local factor = stageScale.Scale * rowScale.Scale
		if total <= 0 or factor <= 0 then
			return
		end
		local natural = total / factor + gap * (count - 1)
		local target = math.min(1, maxWidth / natural)
		if math.abs(target - rowScale.Scale) > 0.02 then
			rowScale.Scale = target
		end
	end
	for _, child in row:GetChildren() do
		if child:IsA("GuiObject") then
			child:GetPropertyChangedSignal("AbsoluteSize"):Connect(fit)
		end
	end
	task.defer(fit)
	return row
end

-- 게이지. cells 를 주면 그 수만큼 눈금으로 끊는다. 배경 Frame 과 채움 Frame 을 돌려준다.
function Kit.bar(parent: Instance, x: number, y: number, w: number, color: Color3, height: number?, cells: number?): (Frame, Frame)
	local back = Kit.frame(parent, x, y, w, height or 6, { color = C.line, transparency = 0.82 })
	local fill = Kit.frame(back, 0, 0, 0, 0, { color = color })
	fill.Name = "Fill"
	fill.Size = UDim2.fromScale(1, 1)
	for i = 1, (cells or 1) - 1 do
		local gap = Kit.frame(back, 0, 0, 0, 0, { color = C.surface })
		gap.Position = UDim2.new(i / (cells :: number), 0, 0, -1)
		gap.Size = UDim2.new(0, 1, 1, 2)
		gap.ZIndex = 2
	end
	return back, fill
end

-- ───────── 화면 · 배율 ─────────

function Kit.screen(name: string, displayOrder: number): ScreenGui
	local playerGui = player:WaitForChild("PlayerGui")
	local gui = Instance.new("ScreenGui")
	gui.Name = name
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
	gui.ClipToDeviceSafeArea = false -- 어두운 막이 노치까지 덮도록
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.DisplayOrder = displayOrder
	gui.Parent = playerGui
	return gui
end

-- 화면 가장자리에 붙는 조각: anchor 를 기준으로 시안 크기를 scale 배 한다
function Kit.holder(parent: Instance, anchor: Vector2, width: number, height: number): (Frame, UIScale)
	local frame = Instance.new("Frame")
	frame.AnchorPoint = anchor
	frame.Size = UDim2.fromOffset(width, height)
	frame.BackgroundTransparency = 1
	local scale = Instance.new("UIScale")
	scale.Parent = frame
	frame.Parent = parent
	return frame, scale
end

-- 화면 전체를 덮는 막. TextButton + Modal 이라 1인칭에서도 마우스가 풀리고, 뒤의 도구가 클릭되지 않는다.
function Kit.backdrop(parent: Instance, color: Color3, transparency: number): TextButton
	local backdrop = Instance.new("TextButton")
	backdrop.Name = "Backdrop"
	backdrop.Position = UDim2.fromScale(-0.5, -0.5)
	backdrop.Size = UDim2.fromScale(2, 2)
	backdrop.BorderSizePixel = 0
	backdrop.BackgroundColor3 = color
	backdrop.BackgroundTransparency = transparency
	backdrop.AutoButtonColor = false
	backdrop.Selectable = false
	backdrop.Text = ""
	backdrop.Modal = true
	backdrop.ZIndex = 0
	backdrop.Parent = parent
	return backdrop
end

-- 낮은 화면(휴대폰 가로)은 844x390 시안, 그 밖은 1440x810 시안을 쓴다
function Kit.layoutFor(size: Vector2): (boolean, number)
	local compact = size.Y < 600
	local width, height = if compact then 844 else 1440, if compact then 390 else 810
	return compact, math.min(size.X / width, size.Y / height)
end

-- 시안의 좌우 여백(노치 47 포함)에서 기기가 이미 비워 둔 만큼을 뺀 실제 여백
function Kit.sideMargin(gui: ScreenGui, design: number, scale: number): number
	local camera = Workspace.CurrentCamera
	local inset = 0
	if camera and gui.AbsoluteSize.X > 0 then
		inset = math.max(0, (camera.ViewportSize.X - gui.AbsoluteSize.X) / 2)
	end
	return math.max(8 * scale, design * scale - inset)
end

-- 화면 크기가 바뀔 때마다 callback(compact, scale) 을 부른다 (처음 한 번 포함)
function Kit.onLayout(gui: ScreenGui, callback: (boolean, number) -> ())
	local function update()
		local camera = Workspace.CurrentCamera
		local size = if camera then camera.ViewportSize else gui.AbsoluteSize
		if size.X > 1 and size.Y > 1 then
			callback(Kit.layoutFor(size))
		end
	end
	local connections = {}
	if Workspace.CurrentCamera then
		table.insert(connections, Workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(update))
	end
	table.insert(connections, gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(update))
	update()
	return function()
		for _, connection in connections do
			connection:Disconnect()
		end
	end
end

-- ───────── 게임 HUD 표시 규칙 ─────────

-- 로비, 처형 연출, 게임 오버(사망)에서는 게임 HUD 를 숨긴다
function Kit.hudVisible(): boolean
	local role = Workspace:GetAttribute("ServerRole")
	if role == nil or (role == "Lobby" and Workspace:GetAttribute("GameStarted") ~= true) then
		return false
	end
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not (character and humanoid) or humanoid.Health <= 0 then
		return false
	end
	return character:GetAttribute("BeingExecuted") ~= true
end

function Kit.bindHud(gui: ScreenGui)
	local function update()
		local visible = Kit.hudVisible()
		if gui.Enabled ~= visible then
			gui.Enabled = visible
		end
	end
	update()
	RunService.Heartbeat:Connect(update)
end

-- ───────── 창 (마우스 풀기) ─────────

local openWindows: { [string]: boolean } = {}
local MOUSE_BIND = "UiWindowMouse"

local function freeMouse()
	UserInputService.MouseBehavior = Enum.MouseBehavior.Default
	UserInputService.MouseIconEnabled = true
end

function Kit.setWindow(name: string, open: boolean)
	local wasOpen = next(openWindows) ~= nil
	openWindows[name] = if open then true else nil
	local isOpen = next(openWindows) ~= nil
	if isOpen == wasOpen then
		return
	end
	player:SetAttribute("UiWindowOpen", isOpen) -- FirstPersonDotCrosshair 가 점을 숨기고 커서를 되살린다
	if isOpen then
		RunService:BindToRenderStep(MOUSE_BIND, Enum.RenderPriority.Camera.Value + 2, freeMouse)
		return
	end
	RunService:UnbindFromRenderStep(MOUSE_BIND)
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if humanoid and humanoid.Health > 0 and player:GetAttribute("InventoryOpen") ~= true then
		UserInputService.MouseBehavior = Enum.MouseBehavior.LockCenter
	end
end

return Kit
