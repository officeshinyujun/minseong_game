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

Kit.Color = {
	canvas = Color3.fromHex("0a0a0a"),
	surface1 = Color3.fromHex("151515"),
	surface2 = Color3.fromHex("1a1a1a"),
	surface3 = Color3.fromHex("1f1f1f"),
	border = Color3.fromHex("2a2a2a"),
	borderSubtle = Color3.fromHex("242424"),
	borderStrong = Color3.fromHex("6e6e6e"),
	pressed = Color3.fromHex("2a2a2a"),
	hover = Color3.fromHex("1f1f1f"),
	text = Color3.fromHex("ededed"),
	secondary = Color3.fromHex("adadad"),
	tertiary = Color3.fromHex("858585"),
	primary = Color3.fromHex("ededed"),
	primaryPressed = Color3.fromHex("d8d8d8"),
	onPrimary = Color3.fromHex("0a0a0a"),
	success = Color3.fromHex("77b88b"),
	successBg = Color3.fromHex("193b29"),
	warning = Color3.fromHex("e9b456"),
	warningBg = Color3.fromHex("473114"),
	danger = Color3.fromHex("e77d70"),
	dangerBg = Color3.fromHex("4c1c1b"),
	dangerLine = Color3.fromHex("bc4039"),
	info = Color3.fromHex("79a9ed"),
}
local C = Kit.Color

local FAMILY = "rbxasset://fonts/families/BuilderSans.json"
Kit.Font = {
	regular = Font.new(FAMILY, Enum.FontWeight.Regular),
	medium = Font.new(FAMILY, Enum.FontWeight.Medium),
	semibold = Font.new(FAMILY, Enum.FontWeight.SemiBold),
}
local F = Kit.Font

-- Roblox TextSize 는 줄 높이에 가까워서 시안 px 보다 조금 크게 준다
function Kit.textSize(css: number): number
	return math.floor(css * 1.15 + 0.5)
end

function Kit.corner(parent: Instance, radius: number)
	local corner = Instance.new("UICorner")
	corner.CornerRadius = if radius >= 9999 then UDim.new(1, 0) else UDim.new(0, radius)
	corner.Parent = parent
end

function Kit.stroke(parent: Instance, color: Color3, thickness: number?): UIStroke
	local stroke = Instance.new("UIStroke")
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Color = color
	stroke.Thickness = thickness or 1
	stroke.Parent = parent
	return stroke
end

type BoxOptions = {
	color: Color3?,
	transparency: number?,
	radius: number?,
	stroke: Color3?,
	thickness: number?,
}

function Kit.frame(parent: Instance, x: number, y: number, w: number, h: number, options: BoxOptions?): Frame
	local o: BoxOptions = options or {}
	local frame = Instance.new("Frame")
	frame.Position = UDim2.fromOffset(x, y)
	frame.Size = UDim2.fromOffset(w, h)
	frame.BorderSizePixel = 0
	frame.BackgroundColor3 = o.color or C.surface1
	frame.BackgroundTransparency = o.transparency or (if o.color then 0 else 1)
	if o.radius then
		Kit.corner(frame, o.radius)
	end
	if o.stroke then
		Kit.stroke(frame, o.stroke, o.thickness)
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
	label.FontFace = o.font or F.medium
	label.TextColor3 = o.color or C.text
	label.TextXAlignment = o.align or Enum.TextXAlignment.Left
	label.Parent = parent
	return label
end

-- RichText 안에서 일부 글자만 강조한다
function Kit.strong(text: string, color: Color3?): string
	return `<font weight="semibold" color="#{(color or C.text):ToHex()}">{text}</font>`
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

-- ───────── 버튼 ─────────

export type ButtonStyle = "primary" | "secondary" | "filled" | "soft" | "ghost"

type ButtonLook = { bg: Color3?, hover: Color3, pressed: Color3, text: Color3, line: Color3? }

local BUTTON_STYLES: { [string]: ButtonLook } = {
	primary = { bg = C.primary, hover = C.primaryPressed, pressed = C.primaryPressed, text = C.onPrimary },
	secondary = { hover = C.hover, pressed = C.pressed, text = C.text, line = C.border },
	filled = { bg = C.surface2, hover = C.hover, pressed = C.pressed, text = C.text, line = C.border },
	soft = { bg = C.surface3, hover = C.hover, pressed = C.pressed, text = C.text },
	ghost = { hover = C.hover, pressed = C.pressed, text = C.text },
}

local function paintButton(button: TextButton)
	local look = BUTTON_STYLES[button:GetAttribute("Style") :: string]
	local enabled = button:GetAttribute("Disabled") ~= true
	local state = if enabled then button:GetAttribute("Pointer") else nil
	local bg = look.bg
	if state == "pressed" then
		bg = look.pressed
	elseif state == "hover" then
		bg = look.hover
	end
	-- 사용 불가는 불투명도 40%
	button.BackgroundColor3 = bg or C.surface1
	button.BackgroundTransparency = if not bg then 1 elseif enabled then 0 else 0.6
	button.TextColor3 = look.text
	button.TextTransparency = if enabled then 0 else 0.6
	button.Active = enabled
	local stroke = button:FindFirstChildOfClass("UIStroke")
	if stroke then
		stroke.Enabled = look.line ~= nil
		stroke.Color = look.line or C.border
		stroke.Transparency = if enabled then 0 else 0.6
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
	button.FontFace = if css >= 16 then F.semibold else F.medium
	button.AutoButtonColor = false
	Kit.corner(button, 8)
	Kit.stroke(button, C.border)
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

export type TagKind = "neutral" | "success" | "warning" | "danger"

local TAG_STYLES = {
	neutral = { bg = C.surface3, text = C.secondary },
	success = { bg = C.successBg, text = C.success },
	warning = { bg = C.warningBg, text = C.warning },
	danger = { bg = C.dangerBg, text = C.danger },
}

-- 글자 길이에 맞춰 늘어나는 태그. dot 이면 앞에 점을 붙인다.
function Kit.tag(parent: Instance, x: number, y: number, text: string, kind: TagKind, dot: boolean?): Frame
	local tag = Instance.new("Frame")
	tag.Position = UDim2.fromOffset(x, y)
	tag.AutomaticSize = Enum.AutomaticSize.X
	tag.Size = UDim2.fromOffset(0, 24)
	tag.BorderSizePixel = 0
	Kit.corner(tag, 6)
	padding(tag, 8, 0)
	Kit.row(tag, 4)
	if dot then
		local point = Kit.frame(tag, 0, 0, 6, 6, { color = C.secondary, radius = 9999 })
		point.Name = "Dot"
	end
	local label = Kit.label(tag, 0, 0, 0, 24, text, 12)
	label.Name = "Label"
	label.LayoutOrder = 1
	label.AutomaticSize = Enum.AutomaticSize.X
	Kit.setTag(tag, text, kind)
	tag.Parent = parent
	return tag
end

function Kit.setTag(tag: Frame, text: string, kind: TagKind)
	local style = TAG_STYLES[kind]
	tag.BackgroundColor3 = style.bg
	local label = tag:FindFirstChild("Label") :: TextLabel
	label.Text = text
	label.TextColor3 = style.text
	local dot = tag:FindFirstChild("Dot") :: Frame?
	if dot then
		dot.BackgroundColor3 = style.text
	end
end

function Kit.kbd(parent: Instance, text: string, order: number?): TextLabel
	local cap = Instance.new("TextLabel")
	cap.LayoutOrder = order or 0
	cap.AutomaticSize = Enum.AutomaticSize.X
	cap.Size = UDim2.fromOffset(8, 20) -- 좌우 padding 6 을 더해 최소 20
	cap.BackgroundColor3 = C.surface3
	cap.BorderSizePixel = 0
	cap.Text = text
	cap.TextColor3 = C.secondary
	cap.TextSize = Kit.textSize(12)
	cap.FontFace = F.medium
	padding(cap, 6, 0)
	Kit.corner(cap, 6)
	Kit.stroke(cap, C.border)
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
			local label = Kit.label(row, 0, 0, 0, 24, segment, css, { color = color, font = font or F.regular })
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

-- 높이 6 게이지. 채움 Frame 을 돌려준다.
function Kit.bar(parent: Instance, x: number, y: number, w: number, color: Color3): (Frame, Frame)
	local back = Kit.frame(parent, x, y, w, 6, { color = C.pressed, radius = 9999 })
	local fill = Kit.frame(back, 0, 0, 0, 6, { color = color, radius = 9999 })
	fill.Name = "Fill"
	fill.Size = UDim2.fromScale(1, 1)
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
