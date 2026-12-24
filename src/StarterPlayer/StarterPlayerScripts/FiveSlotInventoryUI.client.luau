local Players = game:GetService("Players")
local StarterGui = game:GetService("StarterGui")
local UserInputService = game:GetService("UserInputService")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

-- 기본 Roblox 핫바(Backpack UI) 숨김 여부 (5칸 커스텀 인벤토리만 쓸 때 true)
local HIDE_DEFAULT_BACKPACK = true
local SLOT_COUNT = 5
local OPEN_ATTR = "InventoryOpen"

-- 색상 테마 (어두운 지하철 공포 톤)
local SLOT_COLOR = Color3.fromRGB(28, 31, 38)
local SELECTED_BG_COLOR = Color3.fromRGB(46, 52, 64)
local SELECTED_COLOR = Color3.fromRGB(235, 240, 248)
local BORDER_IDLE = Color3.fromRGB(68, 74, 86)
local BORDER_SELECTED = Color3.fromRGB(255, 214, 102)
local TEXT_COLOR = Color3.fromRGB(235, 238, 242)
local MUTED_COLOR = Color3.fromRGB(150, 158, 170)

if HIDE_DEFAULT_BACKPACK then
	pcall(function()
		StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Backpack, false)
	end)
end

-- ScreenGui 생성
local screenGui = Instance.new("ScreenGui")
screenGui.Name = "FiveSlotInventoryGui"
screenGui.ResetOnSpawn = false
screenGui.IgnoreGuiInset = true
screenGui.DisplayOrder = 60
screenGui.Parent = playerGui

-- 하단 5칸 컨테이너
local container = Instance.new("Frame")
container.Name = "SlotsContainer"
container.AnchorPoint = Vector2.new(0.5, 1)
container.Position = UDim2.new(0.5, 0, 1, -24)
container.Size = UDim2.fromOffset(SLOT_COUNT * 74 + (SLOT_COUNT - 1) * 8, 78)
container.BackgroundTransparency = 1
container.Parent = screenGui

local layout = Instance.new("UIListLayout")
layout.FillDirection = Enum.FillDirection.Horizontal
layout.HorizontalAlignment = Enum.HorizontalAlignment.Center
layout.VerticalAlignment = Enum.VerticalAlignment.Center
layout.Padding = UDim.new(0, 8)
layout.Parent = container

type SlotUI = {
	index: number,
	button: TextButton,
	stroke: UIStroke,
	keyLabel: TextLabel,
	nameLabel: TextLabel,
	countLabel: TextLabel,
	tool: Tool?,
}

local slots: { SlotUI } = {}
local selectedIndex: number? = nil
local isInventoryMenuOpen = false
local toolAttrConnections: { [Tool]: RBXScriptConnection } = {}

-- 슬롯 5개 생성
for i = 1, SLOT_COUNT do
	local button = Instance.new("TextButton")
	button.Name = "Slot_" .. i
	button.Size = UDim2.fromOffset(74, 74)
	button.BackgroundColor3 = SLOT_COLOR
	button.BackgroundTransparency = 0.12
	button.BorderSizePixel = 0
	button.Text = ""
	button.AutoButtonColor = false
	button.Parent = container

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 8)
	corner.Parent = button

	local stroke = Instance.new("UIStroke")
	stroke.Color = BORDER_IDLE
	stroke.Thickness = 1.5
	stroke.Transparency = 0.25
	stroke.Parent = button

	local keyLabel = Instance.new("TextLabel")
	keyLabel.Name = "KeyHint"
	keyLabel.Size = UDim2.new(0, 20, 0, 18)
	keyLabel.Position = UDim2.fromOffset(6, 4)
	keyLabel.BackgroundTransparency = 1
	keyLabel.Text = tostring(i)
	keyLabel.TextColor3 = MUTED_COLOR
	keyLabel.TextSize = 12
	keyLabel.Font = Enum.Font.GothamBold
	keyLabel.TextXAlignment = Enum.TextXAlignment.Left
	keyLabel.Parent = button

	local nameLabel = Instance.new("TextLabel")
	nameLabel.Name = "ItemName"
	nameLabel.Size = UDim2.new(1, -10, 0, 34)
	nameLabel.Position = UDim2.new(0, 5, 0.5, -12)
	nameLabel.BackgroundTransparency = 1
	nameLabel.Text = ""
	nameLabel.TextColor3 = TEXT_COLOR
	nameLabel.TextSize = 12
	nameLabel.Font = Enum.Font.GothamMedium
	nameLabel.TextWrapped = true
	nameLabel.TextTruncate = Enum.TextTruncate.AtEnd
	nameLabel.Parent = button

	local countLabel = Instance.new("TextLabel")
	countLabel.Name = "Count"
	countLabel.Size = UDim2.new(1, -8, 0, 16)
	countLabel.Position = UDim2.new(0, 4, 1, -20)
	countLabel.BackgroundTransparency = 1
	countLabel.Text = ""
	countLabel.TextColor3 = SELECTED_COLOR
	countLabel.TextSize = 11
	countLabel.Font = Enum.Font.GothamBold
	countLabel.TextXAlignment = Enum.TextXAlignment.Right
	countLabel.Parent = button

	local slotData: SlotUI = {
		index = i,
		button = button,
		stroke = stroke,
		keyLabel = keyLabel,
		nameLabel = nameLabel,
		countLabel = countLabel,
		tool = nil,
	}
	table.insert(slots, slotData)
end

-- 인벤토리가 가득 차서 줍기가 거부되면(서버가 InventoryFullPing을 올림) 잠깐 안내를 띄운다
local fullToast = Instance.new("TextLabel")
fullToast.Name = "InventoryFullToast"
fullToast.AnchorPoint = Vector2.new(0.5, 1)
fullToast.Position = UDim2.new(0.5, 0, 1, -112)
fullToast.Size = UDim2.fromOffset(260, 28)
fullToast.BackgroundColor3 = SLOT_COLOR
fullToast.BackgroundTransparency = 0.25
fullToast.BorderSizePixel = 0
fullToast.Text = "인벤토리가 가득 찼습니다"
fullToast.TextColor3 = BORDER_SELECTED
fullToast.TextSize = 14
fullToast.Font = Enum.Font.GothamMedium
fullToast.Visible = false
fullToast.Parent = screenGui
do
	local toastCorner = Instance.new("UICorner")
	toastCorner.CornerRadius = UDim.new(0, 6)
	toastCorner.Parent = fullToast
end

local toastToken = 0
local function showFullToast()
	toastToken += 1
	local myToken = toastToken
	fullToast.Visible = true
	task.delay(1.6, function()
		if toastToken == myToken then
			fullToast.Visible = false
		end
	end)
end

player:GetAttributeChangedSignal("InventoryFullPing"):Connect(showFullToast)

local function refreshVisuals()
	for _, slot in ipairs(slots) do
		local isSelected = (selectedIndex == slot.index) and (slot.tool ~= nil)
		slot.stroke.Color = isSelected and BORDER_SELECTED or BORDER_IDLE
		slot.stroke.Thickness = isSelected and 2.5 or 1.5
		slot.button.BackgroundColor3 = isSelected and SELECTED_BG_COLOR or SLOT_COLOR
		slot.keyLabel.TextColor3 = isSelected and BORDER_SELECTED or MUTED_COLOR

		if slot.tool then
			-- 표시 이름: Attribute DisplayName(한글) 우선, 없으면 Tool.Name
			local displayName = slot.tool:GetAttribute("DisplayName")
			slot.nameLabel.Text = (typeof(displayName) == "string" and displayName ~= "") and displayName or slot.tool.Name
			local qty = slot.tool:GetAttribute("Quantity")
			if typeof(qty) == "number" and qty > 1 then
				slot.countLabel.Text = "x" .. tostring(qty)
			else
				slot.countLabel.Text = ""
			end
		else
			slot.nameLabel.Text = ""
			slot.countLabel.Text = ""
		end
	end
end

local function equipSlot(index: number?)
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not humanoid then
		return
	end

	-- 같은 슬롯을 다시 누르면 장착 해제(토글)
	if index ~= nil and selectedIndex == index then
		humanoid:UnequipTools()
		selectedIndex = nil
		refreshVisuals()
		return
	end

	if index == nil then
		humanoid:UnequipTools()
		selectedIndex = nil
		refreshVisuals()
		return
	end

	local slot = slots[index]
	if slot and slot.tool and slot.tool.Parent then
		humanoid:EquipTool(slot.tool)
		selectedIndex = index
	else
		humanoid:UnequipTools()
		selectedIndex = nil
	end
	refreshVisuals()
end

local function collectTools(): { Tool }
	local found: { Tool } = {}
	local seen: { [Tool]: boolean } = {}

	local backpack = player:FindFirstChildOfClass("Backpack")
	if backpack then
		for _, child in ipairs(backpack:GetChildren()) do
			if child:IsA("Tool") and not seen[child] then
				seen[child] = true
				table.insert(found, child)
			end
		end
	end

	local character = player.Character
	if character then
		for _, child in ipairs(character:GetChildren()) do
			if child:IsA("Tool") and not seen[child] then
				seen[child] = true
				table.insert(found, child)
			end
		end
	end

	return found
end

local syncSlots: () -> ()

local function scheduleSync()
	task.defer(syncSlots)
end

local function refreshToolAttrWatchers(tools: { Tool })
	local activeSet: { [Tool]: boolean } = {}
	for _, tool in ipairs(tools) do
		activeSet[tool] = true
		if not toolAttrConnections[tool] then
			toolAttrConnections[tool] = tool.AttributeChanged:Connect(function(attrName: string)
				if attrName == "Quantity" or attrName == "DisplayName" then
					scheduleSync()
				end
			end)
		end
	end

	for tool, conn in pairs(toolAttrConnections) do
		if not activeSet[tool] then
			conn:Disconnect()
			toolAttrConnections[tool] = nil
		end
	end
end

syncSlots = function()
	local tools = collectTools()
	refreshToolAttrWatchers(tools)

	local equippedTool: Tool? = nil
	local character = player.Character
	if character then
		for _, child in ipairs(character:GetChildren()) do
			if child:IsA("Tool") then
				equippedTool = child
				break
			end
		end
	end

	-- 기존 슬롯에 남아 있는 Tool 유지
	local usedTools: { [Tool]: boolean } = {}
	for _, slot in ipairs(slots) do
		if slot.tool and table.find(tools, slot.tool) then
			usedTools[slot.tool] = true
		else
			slot.tool = nil
		end
	end

	-- 새 Tool을 빈 슬롯(최대 5칸)에 배치
	for _, tool in ipairs(tools) do
		if not usedTools[tool] then
			for _, slot in ipairs(slots) do
				if slot.tool == nil then
					slot.tool = tool
					usedTools[tool] = true
					break
				end
			end
		end
	end

	-- 현재 장착 중인 Tool의 슬롯 번호 동기화
	selectedIndex = nil
	if equippedTool then
		for _, slot in ipairs(slots) do
			if slot.tool == equippedTool then
				selectedIndex = slot.index
				break
			end
		end
	end

	refreshVisuals()
end

local function setInventoryMenuOpen(open: boolean)
	isInventoryMenuOpen = open
	player:SetAttribute(OPEN_ATTR, open)
	if open then
		UserInputService.MouseIconEnabled = true
		UserInputService.MouseBehavior = Enum.MouseBehavior.Default
	else
		UserInputService.MouseBehavior = Enum.MouseBehavior.LockCenter
	end
end

-- 클릭 이벤트 연결
for _, slot in ipairs(slots) do
	slot.button.MouseButton1Click:Connect(function()
		equipSlot(slot.index)
	end)
end

-- 숫자키 1~5 및 Tab(커서/메뉴 토글)
local NUMBER_KEYS = {
	[Enum.KeyCode.One] = 1,
	[Enum.KeyCode.Two] = 2,
	[Enum.KeyCode.Three] = 3,
	[Enum.KeyCode.Four] = 4,
	[Enum.KeyCode.Five] = 5,
}

UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
	if gameProcessed and input.KeyCode ~= Enum.KeyCode.Tab then
		return
	end

	local slotNum = NUMBER_KEYS[input.KeyCode]
	if slotNum then
		equipSlot(slotNum)
	elseif input.KeyCode == Enum.KeyCode.Tab then
		setInventoryMenuOpen(not isInventoryMenuOpen)
	end
end)

-- 마우스 휠로 1~5칸 순환
UserInputService.PointerAction:Connect(function(wheelDelta: number, _: number, _: Vector2)
	if isInventoryMenuOpen or wheelDelta == 0 then
		return
	end
	local current = selectedIndex or 1
	local nextIndex = current + (wheelDelta > 0 and -1 or 1)
	if nextIndex < 1 then
		nextIndex = SLOT_COUNT
	elseif nextIndex > SLOT_COUNT then
		nextIndex = 1
	end
	equipSlot(nextIndex)
end)

-- Backpack / Character 변경 감지 (리스폰 재바인딩 + 복제 지연 보완)
local backpackConnAdded: RBXScriptConnection? = nil
local backpackConnRemoved: RBXScriptConnection? = nil
local characterConnAdded: RBXScriptConnection? = nil
local characterConnRemoved: RBXScriptConnection? = nil

local function bindBackpack()
	local backpack = player:WaitForChild("Backpack")

	if backpackConnAdded then
		backpackConnAdded:Disconnect()
		backpackConnAdded = nil
	end
	if backpackConnRemoved then
		backpackConnRemoved:Disconnect()
		backpackConnRemoved = nil
	end

	backpackConnAdded = backpack.ChildAdded:Connect(function(child)
		if child:IsA("Tool") then
			scheduleSync()
			task.delay(0.15, syncSlots)
		end
	end)

	backpackConnRemoved = backpack.ChildRemoved:Connect(function(child)
		if child:IsA("Tool") then
			scheduleSync()
		end
	end)

	scheduleSync()
end

local function bindCharacter(character: Model)
	if characterConnAdded then
		characterConnAdded:Disconnect()
		characterConnAdded = nil
	end
	if characterConnRemoved then
		characterConnRemoved:Disconnect()
		characterConnRemoved = nil
	end

	task.spawn(bindBackpack)

	characterConnAdded = character.ChildAdded:Connect(function(child)
		if child:IsA("Tool") then
			scheduleSync()
			task.delay(0.15, syncSlots)
		end
	end)

	characterConnRemoved = character.ChildRemoved:Connect(function(child)
		if child:IsA("Tool") then
			scheduleSync()
		end
	end)

	scheduleSync()
end

task.spawn(bindBackpack)
if player.Character then
	bindCharacter(player.Character)
end
player.CharacterAdded:Connect(bindCharacter)

player:SetAttribute(OPEN_ATTR, false)
refreshVisuals()