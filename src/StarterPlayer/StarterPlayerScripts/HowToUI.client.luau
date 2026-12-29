-- '하는 법' 화면. 로비에 처음 들어오면 열리고, 닫은 뒤에는 '하는 법' 버튼이나 H 키로 다시 연다.
-- 데스크톱은 한 장(1440x810 시안), 휴대폰 가로는 탭 3개(844x390 시안).

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Kit = require(script.Parent:WaitForChild("UiKit") :: ModuleScript)
local C, F = Kit.Color, Kit.Font

local player = Players.LocalPlayer

local OPEN_KEY = Enum.KeyCode.H
local NEXT_TEXT = { "다음: 괴물", "다음: 조작", "알겠어요" }
local CENTER = Enum.TextXAlignment.Center

local window = Kit.screen("HowToGui", 1001) -- 게임오버(999)에 가리지 않게
window.Enabled = false
local hud = Kit.screen("HowToButtonGui", 70)

local isOpen = false
local compact = false
local tab = 1
local stage: Frame
local stageScale: UIScale
local tabButtons: { TextButton } = {}
local sections: { Frame } = {}
local nextButton: TextButton? = nil
local fuelRule: Frame? = nil
local hudHolder: Frame? = nil
local hudScale: UIScale? = nil

local function setOpen(open: boolean)
	isOpen = open
	window.Enabled = open
	Kit.setWindow("howto", open)
end

local function showTab(index: number)
	tab = index
	if not compact then
		return
	end
	for i, button in tabButtons do
		Kit.setStyle(button, if i == index then "soft" else "ghost")
	end
	for i, section in sections do
		section.Visible = i == index
	end
	if nextButton then
		nextButton.Text = NEXT_TEXT[index]
	end
	if fuelRule then
		fuelRule.Visible = index == 1
	end
end

-- ───────── 조각들 ─────────

local function line(parent: Instance, x: number, y: number, w: number, segments: { Kit.Segment }, css: number, color: Color3, font: Font?)
	Kit.line(parent, x, y, w, segments, css, color, stageScale, font)
end

local function text(parent: Instance, x: number, y: number, w: number, value: string, css: number, color: Color3?, font: Font?): TextLabel
	-- y 는 줄의 가운데
	return Kit.label(parent, x, y - 12, w, 24, value, css, { color = color, font = font or F.regular })
end

-- 연료통: ItemFactory BUILDERS.FuelCan 의 색과 모양
local function fuelCan(parent: Instance, x: number, y: number, scale: number)
	local function part(px: number, py: number, w: number, h: number, radius: number, color: Color3)
		Kit.frame(parent, x + px * scale, y + py * scale, w * scale, h * scale, { color = color, radius = radius })
	end
	part(5, 3, 20, 8, 3, Color3.fromRGB(120, 24, 22))
	part(32, 0, 10, 11, 2, Color3.fromRGB(235, 200, 60))
	part(0, 10, 48, 56, 6, Color3.fromRGB(190, 40, 36))
	part(0, 33, 48, 9, 0, Color3.fromRGB(235, 200, 60))
end

local b = Kit.strong

local function yellow(value: string): string
	return Kit.strong(value, C.warning)
end

local E = { key = "E" }

local function card(parent: Instance, x: number, y: number, w: number, h: number): Frame
	return Kit.frame(parent, x, y, w, h, { color = C.surface2, radius = 8, stroke = C.border })
end

local function buildSteps(parent: Instance, x: number, y: number, width: number, height: number, gap: number)
	local cardWidth = (width - gap * 2) / 3
	local titles = {
		{ "빨간 연료통", "찾기" },
		{ "열차에", "연료 넣기" },
		{ "시간 안에", "열차로 돌아오기" },
	}
	local bodies: { { { Kit.Segment } } } = {
		if compact
			then {
				{ "모아야 하는 건 " .. b("빨간 연료통") },
				{ "입니다. 역을 뒤져 찾고" },
				{ E, "로 주우세요." },
			}
			else { { "모아야 하는 건 " .. b("빨간 연료통") .. "입니다." }, { "역을 뒤져 찾고", E, "로 주우세요." } },
		if compact
			then {
				{ "연료통을 " .. b("손에 든 채") .. ", 열차" },
				{ b("앞쪽 오른쪽 벽 주유구") .. "에서" },
				{ E, "를 " .. b("길게") .. " 누르세요." },
			}
			else {
				{ "연료통을 " .. b("손에 든 채") .. ", 열차 " .. b("앞쪽 오른쪽 벽") },
				{ b("주유구") .. "에서", E, "를 " .. b("길게") .. " 누르세요." },
			},
		if compact
			then {
				{ "정차 시간은 " .. b("4분 이상") .. ". 밖에" },
				{ "사람이 있으면 열차가" },
				{ b("최대 15초") .. " 더 기다립니다." },
			}
			else {
				{ "정차 시간은 " .. b("4분 이상") .. ". 밖에 사람이 있으면" },
				{ "열차가 " .. b("최대 15초") .. " 더 기다립니다." },
			},
	}

	for i = 1, 3 do
		local box = card(parent, x + (i - 1) * (cardWidth + gap), y, cardWidth, height)
		local pad = if compact then 12 else 16
		local titleY = if compact then 33 else 41
		local num = Kit.label(box, pad, titleY - 12, 24, 24, tostring(i), 12, {
			color = C.onPrimary,
			align = CENTER,
		})
		num.BackgroundColor3 = C.primary
		num.BackgroundTransparency = 0
		Kit.corner(num, 9999)

		local titleX = pad + 24 + (if compact then 8 else 12)
		local titleCss = if compact then 14 else 16
		local titleStep = if compact then 20 else 24
		for n, value in titles[i] do
			local lineY = titleY + (n - 1.5) * titleStep
			text(box, titleX, lineY, cardWidth - titleX - 8, value, titleCss, C.text, if compact then F.medium else F.semibold)
		end
		if i == 1 then
			if compact then
				fuelCan(box, cardWidth - 36, 10, 0.55)
			else
				fuelCan(box, cardWidth - 50, 14, 0.75)
			end
		end

		for n, segments in bodies[i] do
			local lineY = if compact then 70 + (n - 1) * 20 else 87 + (n - 1) * 24
			line(box, pad, lineY, cardWidth - pad - 8, segments, if compact then 12 else 14, C.secondary)
		end
	end
end

local function buildFuelBar(parent: Instance, x: number, y: number, width: number): Frame
	local bar = Kit.frame(parent, x, y, width, 44, { color = C.surface1, radius = 8, stroke = C.warning })
	local css = if compact then 12 else 14
	local content = Kit.frame(bar, 0, 0, width, 44)
	Kit.padding(content, if compact then 12 else 16, 0)
	Kit.row(content, if compact then 10 else 16)
	local function part(order: number, value: string)
		local label = Kit.label(content, 0, 0, 0, 44, value, css, { font = F.regular })
		label.AutomaticSize = Enum.AutomaticSize.X
		label.LayoutOrder = order
	end
	part(1, "출발할 때마다 연료 " .. yellow("20 사용"))
	Kit.frame(content, 0, 0, 1, 20, { color = C.borderStrong }).LayoutOrder = 2
	part(3, "연료통 하나를 넣으면 " .. yellow("+25"))
	return bar
end

local function buildMonsterRows(parent: Instance, x: number, firstY: number, step: number, width: number)
	local rows: { { any } } = {
		{ "조용함", "success", { { key = "C" }, "앉아서 걷기" } },
		{ "시끄러움", "warning", { { key = "Shift" }, "달리기" } },
		{ "시끄러움", "warning", { "유리 밟기 (소리가 나고 느려짐)" } },
		{ "시끄러움", "warning", { "마이크 말소리도 들림. 외치면 쫓아옴" } },
		{ "안전", "success", { "열차 안" } },
		{ "탈락", "danger", { "잡히면 탈락, 이후 관전 (", { key = "Q" }, E, "전환)" } },
	}
	for i, row in rows do
		local y = firstY + (i - 1) * step
		Kit.tag(parent, x, y - 12, row[1], row[2])
		line(parent, x + 84, y, width - 84, row[3], 14, C.text)
	end
end

local function buildKeys(parent: Instance, x: number, firstY: number, step: number, columnWidth: number, columns: number, keys: { { any } })
	for i, entry in keys do
		local column = (i - 1) % columns
		local y = firstY + ((i - 1) // columns) * step
		local left = x + column * (columnWidth + 12)
		line(parent, left, y, 64, entry[1], 14, C.secondary)
		text(parent, left + 72, y, columnWidth - 72, entry[2], 14)
	end
end

local function buildItems(parent: Instance, x: number, y: number, width: number, height: number)
	local items = { { "배터리", "손전등 충전" }, { "동전", "던져서 괴물 유인" }, { "섬광탄", "괴물 기절" } }
	local boxWidth = (width - 16) / 3
	for i, item in items do
		local box = card(parent, x + (i - 1) * (boxWidth + 8), y, boxWidth, height)
		local titleY = if compact then 16 else 21
		text(box, 12, titleY, boxWidth - 16, item[1], 14, C.text, F.medium)
		text(box, 12, height - titleY, boxWidth - 16, item[2], if compact then 12 else 14, C.secondary)
	end
end

local KEY_E = { { { key = "E" } }, "줍기, 길게 눌러 주유" }
local KEY_F = { { { key = "F" } }, "손전등" }
local KEY_C = { { { key = "C" } }, "앉기" }
local KEY_SHIFT = { { { key = "Shift" } }, "달리기" }
local KEY_SLOTS = { { { key = "1" }, "~", { key = "5" } }, "슬롯 선택" }
local KEY_TAB = { { { key = "Tab" } }, "가방" }
local KEY_G = { { { key = "G" } }, "버리기" }
local KEYS = { KEY_E, KEY_F, KEY_C, KEY_SHIFT, KEY_SLOTS, KEY_TAB, KEY_G }

local USE_TEXT = "아이템은 손에 들고 " .. b("클릭") .. "해서 씁니다"

-- ───────── 화면 ─────────

local function closeButton(panel: Frame, x: number, y: number, w: number)
	Kit.button(panel, x, y, w, 44, "닫기", 14, "secondary").Activated:Connect(function()
		setOpen(false)
	end)
end

local function buildDesktop(panel: Frame)
	Kit.label(panel, 32, 24, 300, 34, "하는 법", 28, { font = F.semibold })
	text(panel, 32, 74, 800, "목표: 열차를 타고 역을 하나씩 지나며 " .. yellow("최대한 오래 살아남기"), 16, C.secondary)
	closeButton(panel, 920, 24, 88)

	text(panel, 32, 116, 420, "열차가 역에 서면", 14, C.tertiary, F.medium)
	buildSteps(panel, 32, 134, 976, 138, 12)
	buildFuelBar(panel, 32, 280, 976)

	text(panel, 32, 354, 440, "괴물 (2역부터 나옵니다)", 14, C.tertiary, F.medium)
	line(panel, 32, 384, 440, { "앞을 못 봅니다. " .. yellow("소리로") .. " 찾아옵니다." }, 16, C.text, F.semibold)
	buildMonsterRows(panel, 32, 416, 32, 440)

	text(panel, 504, 354, 420, "조작", 14, C.tertiary, F.medium)
	buildKeys(panel, 504, 384, 32, 246, 2, KEYS)
	line(panel, 504, 522, 504, { USE_TEXT }, 14, C.secondary)
	buildItems(panel, 504, 540, 504, 63)

	text(panel, 32, 648, 640, "오른쪽 위 '하는 법' 버튼으로 언제든 다시 볼 수 있어요", 14, C.tertiary)
	Kit.button(panel, 788, 624, 220, 48, "알겠어요", 18, "primary").Activated:Connect(function()
		setOpen(false)
	end)
end

local function buildCompact(panel: Frame)
	Kit.label(panel, 12, 24, 62, 22, "하는 법", 18, { font = F.semibold })
	for i, name in { "할 일", "괴물", "조작" } do
		local button = Kit.button(panel, 77 + (i - 1) * 96, 12, 92, 44, name, 14, "ghost")
		button.Activated:Connect(function()
			showTab(i)
		end)
		tabButtons[i] = button
		sections[i] = Kit.frame(panel, 0, 0, 750, 324)
	end
	closeButton(panel, 666, 12, 72)

	local todo, monster, keys = sections[1], sections[2], sections[3]
	line(todo, 12, 75, 720, { "목표: 역을 하나씩 지나며 " .. yellow("최대한 오래 살아남기") }, 14, C.secondary)
	buildSteps(todo, 12, 93, 726, 130, 8)
	fuelRule = buildFuelBar(panel, 12, 268, 568)

	line(monster, 12, 75, 726, { "2역부터 나옵니다. 앞을 못 봅니다. " .. yellow("소리로") .. " 찾아옵니다." }, 14, C.text)
	buildMonsterRows(monster, 12, 105, 28, 726)

	buildKeys(keys, 12, 77, 28, 234, 3, KEYS)
	line(keys, 12, 163, 726, { USE_TEXT }, 14, C.secondary)
	buildItems(keys, 12, 181, 726, 52)

	local advance = Kit.button(panel, 588, 268, 150, 44, NEXT_TEXT[1], 14, "primary")
	advance.Activated:Connect(function()
		if tab < 3 then
			showTab(tab + 1)
		else
			setOpen(false)
		end
	end)
	nextButton = advance
end

local function build()
	window:ClearAllChildren()
	table.clear(tabButtons)
	table.clear(sections)
	nextButton = nil
	fuelRule = nil

	Kit.backdrop(window, C.canvas, 0.4)

	local scale: UIScale
	stage, scale = Kit.holder(window, Vector2.new(0.5, 0.5), if compact then 844 else 1440, if compact then 390 else 810)
	stage.Position = UDim2.fromScale(0.5, 0.5)
	stageScale = scale

	local x, y, w, h = 200, 57, 1040, 696
	if compact then
		x, y, w, h = 47, 58, 750, 324
	end
	local panel = Kit.frame(stage, x, y, w, h, {
		color = C.surface1,
		radius = 12,
		stroke = C.border,
	})
	panel.Active = true

	hud:ClearAllChildren()
	local width = if compact then 80 else 104
	local holder, buttonScale = Kit.holder(hud, Vector2.new(1, 0), width, 44)
	hudHolder, hudScale = holder, buttonScale
	local reopen = Kit.button(holder, 0, 0, width, 44, "하는 법", 14, "filled")
	reopen.Activated:Connect(function()
		tab = 1
		showTab(1)
		setOpen(true)
	end)

	if compact then
		buildCompact(panel)
		showTab(tab)
	else
		buildDesktop(panel)
	end
end

local function relayout(nowCompact: boolean, scale: number)
	if nowCompact ~= compact or stage == nil then
		compact = nowCompact
		build()
	end
	stageScale.Scale = scale
	if hudHolder and hudScale then
		hudScale.Scale = scale
		local right = Kit.sideMargin(hud, if compact then 47 else 16, scale)
		hudHolder.Position = UDim2.new(1, -right, 0, (if compact then 8 else 12) * scale)
	end
end

local function open()
	local character = player.Character
	if character and character:GetAttribute("BeingExecuted") == true then
		return
	end
	tab = 1
	showTab(1)
	setOpen(true)
end

local function close()
	if isOpen then
		setOpen(false)
	end
end

Kit.openHowTo = open
Kit.closeHowTo = close

Kit.onLayout(window, relayout)

UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
	if gameProcessed or input.KeyCode ~= OPEN_KEY then
		return
	end
	if isOpen then
		close()
	else
		open()
	end
end)

-- 죽거나 잡히는 연출이 시작되면 닫는다
local function watchCharacter(character: Model)
	character:GetAttributeChangedSignal("BeingExecuted"):Connect(function()
		if character:GetAttribute("BeingExecuted") == true then
			close()
		end
	end)
	local humanoid = character:WaitForChild("Humanoid", 10)
	if humanoid and humanoid:IsA("Humanoid") then
		humanoid.Died:Connect(close)
	end
end

if player.Character then
	task.spawn(watchCharacter, player.Character)
end
player.CharacterAdded:Connect(watchCharacter)

local function inLobby(): boolean
	return Workspace:GetAttribute("ServerRole") == "Lobby" and Workspace:GetAttribute("GameStarted") ~= true
end

while Workspace:GetAttribute("ServerRole") == nil do
	Workspace:GetAttributeChangedSignal("ServerRole"):Wait()
end
-- 로비에는 자체 '하는 법' 버튼이 있고, 게임 오버·처형 중에도 숨긴다
Kit.bindHud(hud)
if inLobby() then
	open()
end
