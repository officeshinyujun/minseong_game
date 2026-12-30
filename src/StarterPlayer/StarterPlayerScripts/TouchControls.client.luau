-- 모바일 터치 버튼(앉기·달리기·손전등·버리기). Roblox 점프 버튼 위에 둔다.
-- 작은 폰에서도 44 이상이 되도록 UIScale 없이 고정 px 로 그린다.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Kit = require(script.Parent:WaitForChild("UiKit") :: ModuleScript)
local C = Kit.Color

local player = Players.LocalPlayer

if not UserInputService.TouchEnabled then
	return
end

local SIZE = 56
local GAP = 8
local SMALL_SCREEN = 500 -- 짧은 변이 이 이하면 점프 버튼이 70px (Roblox TouchJump 규칙)

local gui = Instance.new("ScreenGui")
gui.Name = "TouchControlsGui"
gui.ResetOnSpawn = false
gui.DisplayOrder = 45
gui.Enabled = false
gui.Parent = player:WaitForChild("PlayerGui")

type TouchButton = { button: TextButton, stroke: UIStroke, held: boolean, on: boolean, enabled: boolean }

local function paint(item: TouchButton)
	local button = item.button
	if item.on then
		button.BackgroundColor3 = if item.held then C.accent:Lerp(Color3.new(0, 0, 0), 0.1) else C.accent
	else
		button.BackgroundColor3 = if item.held and item.enabled then C.surface2 else C.surface
	end
	button.BackgroundTransparency = if item.on then 0 else 0.25
	button.TextColor3 = if not item.enabled then C.secondary elseif item.on then C.onPrimary else C.text
	item.stroke.Color = if item.on then C.onPrimary else C.line
	item.stroke.Transparency = if not item.enabled then 0.85 elseif item.on then 0.45 else 0.6
end

local buttons: { [string]: TouchButton } = {}

-- column 0 이 오른쪽, row 0 이 아랫줄
local function add(name: string, column: number, row: number, press: () -> ())
	local button = Instance.new("TextButton")
	button.Name = name
	button.AnchorPoint = Vector2.new(1, 1)
	button.Size = UDim2.fromOffset(SIZE, SIZE)
	button.BorderSizePixel = 0
	button.AutoButtonColor = false
	button.Text = name
	button.TextSize = Kit.textSize(12)
	button.FontFace = Kit.Font.smallHeavy
	local item: TouchButton = {
		button = button,
		stroke = Kit.stroke(button, C.line),
		held = false,
		on = false,
		enabled = true,
	}
	button:SetAttribute("Column", column)
	button:SetAttribute("Row", row)

	local function isPointer(input: InputObject): boolean
		return input.UserInputType == Enum.UserInputType.Touch or input.UserInputType == Enum.UserInputType.MouseButton1
	end
	button.InputBegan:Connect(function(input: InputObject)
		if isPointer(input) and input.UserInputState == Enum.UserInputState.Begin then
			item.held = true
			if item.enabled then
				press()
			end
			paint(item)
		end
	end)
	button.InputEnded:Connect(function(input: InputObject)
		if isPointer(input) then
			item.held = false
			paint(item)
		end
	end)

	paint(item)
	button.Parent = gui
	buttons[name] = item
end

local actions = Kit.actions
add("앉기", 0, 0, function()
	if actions.toggleCrouch then
		actions.toggleCrouch()
	end
end)
add("달리기", 1, 0, function()
	if actions.toggleSprint then
		actions.toggleSprint()
	end
end)
add("손전등", 0, 1, function()
	if actions.toggleFlashlight then
		actions.toggleFlashlight()
	end
end)
add("버리기", 1, 1, function()
	if actions.drop then
		actions.drop()
	end
end)

local function layout()
	local size = gui.AbsoluteSize
	local small = math.min(size.X, size.Y) <= SMALL_SCREEN
	-- 폰: 점프 버튼 (1,-95,1,-90) 70px 위. 태블릿: (1,-170,1,-210) 120px 위.
	local bottom = if small then 104 else 224
	for _, item in buttons do
		local column = item.button:GetAttribute("Column") :: number
		local row = item.button:GetAttribute("Row") :: number
		item.button.Position = UDim2.new(1, -47 - column * (SIZE + GAP), 1, -bottom - row * (SIZE + GAP))
	end
end

gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(layout)
layout()

local function set(name: string, on: boolean, enabled: boolean)
	local item = buttons[name]
	if item.on ~= on or item.enabled ~= enabled then
		item.on, item.enabled = on, enabled
		paint(item)
	end
end

RunService.Heartbeat:Connect(function()
	local visible = Kit.hudVisible() and player:GetAttribute("UiWindowOpen") ~= true
	gui.Enabled = visible
	if not visible then
		for _, item in buttons do
			item.held = false
		end
		return
	end
	local lit, usable = false, false
	if actions.flashlightState then
		lit, usable = actions.flashlightState()
	end
	set("앉기", player:GetAttribute("IsCrouching") == true, true)
	set("달리기", player:GetAttribute("IsSprinting") == true, true)
	set("손전등", lit, usable)
	set("버리기", false, actions.canDrop ~= nil and actions.canDrop())
end)
