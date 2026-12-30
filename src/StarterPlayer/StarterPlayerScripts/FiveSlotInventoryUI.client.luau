local Players = game:GetService("Players")
local StarterGui = game:GetService("StarterGui")
local UserInputService = game:GetService("UserInputService")

local Kit = require(script.Parent:WaitForChild("UiKit") :: ModuleScript)
local C, F = Kit.Color, Kit.Font

local player = Players.LocalPlayer

-- 기본 Roblox 핫바(Backpack UI) 숨김 여부 (5칸 커스텀 인벤토리만 쓸 때 true)
local HIDE_DEFAULT_BACKPACK = true
local SLOT_COUNT = 5
local OPEN_ATTR = "InventoryOpen"

if HIDE_DEFAULT_BACKPACK then
	pcall(function()
		StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Backpack, false)
	end)
end

-- ScreenGui 생성
local screenGui = Kit.screen("FiveSlotInventoryGui", 60)
screenGui.Enabled = false

-- 하단 5칸 컨테이너 (크기와 자리는 applyLayout 이 정한다)
local container, containerScale = Kit.holder(screenGui, Vector2.new(0.5, 1), 0, 0)
container.Name = "SlotsContainer"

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
	button.BorderSizePixel = 0
	button.Text = ""
	button.AutoButtonColor = false
	button.Parent = container

	local stroke = Kit.stroke(button, C.line)

	local keyLabel = Kit.label(button, 0, 0, 16, 16, tostring(i), 12, { font = F.bold, color = C.secondary })
	keyLabel.Name = "KeyHint"

	local nameLabel = Kit.label(button, 0, 0, 0, 0, "", 12, { font = F.smallBold, align = Enum.TextXAlignment.Center })
	nameLabel.Name = "ItemName"
	nameLabel.RichText = false
	nameLabel.TextWrapped = true
	nameLabel.TextTruncate = Enum.TextTruncate.AtEnd

	local countLabel = Kit.label(button, 0, 0, 0, 16, "", 12, {
		font = F.smallBold,
		color = C.secondary,
		align = Enum.TextXAlignment.Right,
	})
	countLabel.Name = "Count"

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
local toastHolder, toastScale = Kit.holder(screenGui, Vector2.new(0.5, 1), 400, 36)
local fullToast: Frame? = nil -- 화면 크기에 맞춰 applyLayout 이 만든다
local fullToastVisible = false

local function applyLayout(compact: boolean, scale: number)
	local size = if compact then 48 else 64
	local gap = if compact then 6 else 8
	local bottom = if compact then 8 else 16

	containerScale.Scale = scale
	container.Size = UDim2.fromOffset(SLOT_COUNT * size + (SLOT_COUNT - 1) * gap, size)
	container.Position = UDim2.new(0.5, 0, 1, -bottom * scale)
	for i, slot in slots do
		slot.button.Position = UDim2.fromOffset((i - 1) * (size + gap), 0)
		slot.button.Size = UDim2.fromOffset(size, size)
		slot.keyLabel.Position = UDim2.fromOffset(if compact then 5 else 7, if compact then 2 else 4)
		slot.nameLabel.TextSize = Kit.textSize(if compact then 12 else 13)
		slot.nameLabel.Position = UDim2.fromOffset(1, size / 2 - 14)
		slot.nameLabel.Size = UDim2.fromOffset(size - 2, 28)
		slot.countLabel.Position = UDim2.fromOffset(if compact then 5 else 7, size - (if compact then 16 else 20))
		slot.countLabel.Size = UDim2.fromOffset(size - (if compact then 10 else 14), 16)
	end

	-- 안내는 소음·배터리 카드 위
	local statusHeight = if compact then 36 else 52
	toastScale.Scale = scale
	toastHolder.Position = UDim2.new(0.5, 0, 1, -(bottom + size + gap + statusHeight + gap) * scale)
	if fullToast then
		fullToast:Destroy()
	end
	local toast = Kit.toast(toastHolder, "인벤토리가 가득 찼습니다", C.warning, compact)
	toast.Name = "InventoryFullToast"
	toast.AnchorPoint = Vector2.new(0.5, 1)
	toast.Position = UDim2.fromScale(0.5, 1)
	toast.Visible = fullToastVisible
	fullToast = toast
end

local function setFullToast(visible: boolean)
	fullToastVisible = visible
	if fullToast then
		fullToast.Visible = visible
	end
end

local toastToken = 0
local function showFullToast()
	toastToken += 1
	local myToken = toastToken
	setFullToast(true)
	task.delay(1.6, function()
		if toastToken == myToken then
			setFullToast(false)
		end
	end)
end

player:GetAttributeChangedSignal("InventoryFullPing"):Connect(showFullToast)

local function refreshVisuals()
	for _, slot in ipairs(slots) do
		local isSelected = (selectedIndex == slot.index) and (slot.tool ~= nil)
		slot.stroke.Thickness = if isSelected then 2 else 1
		slot.stroke.Transparency = if isSelected then 0 else 0.75
		slot.button.BackgroundColor3 = if isSelected then C.surface2 else C.surface
		slot.button.BackgroundTransparency = if isSelected then 0.02 else 0.22
		slot.keyLabel.TextColor3 = if isSelected then C.text else C.secondary

		if slot.tool then
			-- 표시 이름: Attribute DisplayName(한글) 우선, 없으면 Tool.Name
			local displayName = slot.tool:GetAttribute("DisplayName")
			local fallback = if slot.tool.Name == "Flashlight" then "손전등" else slot.tool.Name
			slot.nameLabel.Text = (typeof(displayName) == "string" and displayName ~= "") and displayName or fallback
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
Kit.onLayout(screenGui, applyLayout)
Kit.bindHud(screenGui)