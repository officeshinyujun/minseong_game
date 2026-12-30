-- 로비 화면: 방 목록 / 방 만들기 / 코드로 입장 / 방 대기실. 상태는 LobbyServer 가 보내는 snapshot 이고,
-- 버튼은 LobbyRequest 로 보낸다. 좌표는 Figma 시안(1440x810, 844x390)의 값이다.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local StarterGui = game:GetService("StarterGui")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Kit = require(script.Parent:WaitForChild("UiKit") :: ModuleScript)
local C, F = Kit.Color, Kit.Font

local player = Players.LocalPlayer

local SLOTS = 8
local COUNTDOWN_SECONDS = 10 -- LobbyServer 와 같은 값 (표시 상한)
local CENTER = Enum.TextXAlignment.Center
local RIGHT = Enum.TextXAlignment.Right

while Workspace:GetAttribute("ServerRole") == nil do
	Workspace:GetAttributeChangedSignal("ServerRole"):Wait()
end

local function inLobby(): boolean
	return Workspace:GetAttribute("GameStarted") ~= true
end

if Workspace:GetAttribute("ServerRole") ~= "Lobby" or not inLobby() then
	return
end

local request = ReplicatedStorage:WaitForChild("LobbyRequest") :: RemoteEvent
local gui = Kit.screen("LobbyGui", 200)

-- 서버 상태
local rooms: { any } = {}
local mine: any = nil
local roomsVersion = 0

-- 화면 상태
local screen = "list" -- 방에 없을 때: "list" | "create" | "code"
local createMax = 4
local createPublic = true
local typed = ""
local codeError: { title: string, detail: string }? = nil

local view: any
local render: () -> ()

local function show(name: string)
	screen = name
	typed, codeError = "", nil
	render()
end

local function pressDigit(digit: string)
	if codeError then
		typed, codeError = "", nil
	end
	if #typed >= 4 then
		return
	end
	typed ..= digit
	if #typed == 4 then
		request:FireServer("joinCode", typed)
	end
	render()
end

local function eraseDigit(all: boolean)
	typed = if all or codeError then "" else string.sub(typed, 1, -2)
	codeError = nil
	render()
end

local function build(compact: boolean): any
	gui:ClearAllChildren()

	local function pick<T>(desktop: T, phone: T): T
		return if compact then phone else desktop
	end

	Kit.backdrop(gui, C.canvas, 0.42)

	-- 상단 상태줄
	local bannerW, bannerH = pick(440, 263), pick(56, 44)
	local banner, bannerScale = Kit.holder(gui, Vector2.new(0, 0), bannerW, bannerH)
	local bannerBox = Kit.panel(banner, 0, 0, bannerW, bannerH)
	local bannerRow = Kit.frame(bannerBox, 0, 0, bannerW, bannerH)
	Kit.padding(bannerRow, pick(12, 8), 0)
	Kit.row(bannerRow, pick(12, 8))
	local badge = Kit.tag(bannerRow, 0, 0, "로비", "success")
	local message = Kit.label(bannerRow, 0, 0, 0, bannerH, "", pick(16, 13), { font = F.body })
	message.LayoutOrder = 2
	message.TextTruncate = Enum.TextTruncate.AtEnd
	Kit.fill(message)
	local value = Kit.label(bannerRow, 0, 0, 0, bannerH, "", pick(16, 13), { font = F.title, align = RIGHT })
	value.AutomaticSize = Enum.AutomaticSize.X
	value.LayoutOrder = 3

	-- 오른쪽 패널
	local panelW, panelH = pick(384, 344), pick(778, 374)
	local panelHolder, panelScale = Kit.holder(gui, Vector2.new(1, 0), panelW, panelH)
	local panel = Kit.panel(panelHolder, 0, 0, panelW, panelH, { transparency = 0.04 })
	panel.Active = true
	local pad = pick(24, 12)
	local inner = panelW - pad * 2
	local mainY, mainH = pick(701, 313), pick(52, 48)

	local function page(): Frame
		local frame = Kit.frame(panel, 0, 0, panelW, panelH)
		frame.Visible = false
		Kit.rule(frame, pad, pick(72, 53), inner) -- 머리말 아래 겹줄
		return frame
	end

	local function title(parent: Instance, x: number, text: string): TextLabel
		local label = Kit.label(parent, x, pick(30, 18), panelW - x - pad, pick(34, 30), text, pick(26, 20), { font = F.title })
		label.RichText = false
		label.TextTruncate = Enum.TextTruncate.AtEnd
		return label
	end

	local function backButton(parent: Instance)
		local back = Kit.button(parent, pad + pick(1, 0), pick(22, 6), 72, 44, "< 뒤로", 14, "secondary")
		back.Activated:Connect(function()
			show("list")
		end)
	end

	-- ── 방 목록 ──
	local listPage = page()
	title(listPage, pad + pick(1, 0), "방 목록")
	local total = Kit.label(listPage, panelW - pad - 100, pick(32, 20), 100, pick(30, 28), "", 14, {
		color = C.secondary,
		align = RIGHT,
	})
	local listTop, listH = pick(88, 63), pick(532, 240)
	local listW = inner + pick(0, 0)
	local scroller = Instance.new("ScrollingFrame")
	scroller.Position = UDim2.fromOffset(pad, listTop)
	scroller.Size = UDim2.fromOffset(listW, listH)
	scroller.BackgroundTransparency = 1
	scroller.BorderSizePixel = 0
	scroller.ScrollBarThickness = 4
	scroller.ScrollBarImageColor3 = C.faint
	scroller.CanvasSize = UDim2.new()
	scroller.Parent = listPage
	local empty = Kit.frame(listPage, pad, listTop, listW, listH, { stroke = C.faint })
	Kit.label(empty, 0, listH / 2 - pick(34, 30), listW, 24, "아직 방이 없습니다", pick(18, 16), {
		font = F.bold,
		align = CENTER,
	})
	for i, line in { "방을 만들어 보세요.", "혼자서도 출발할 수 있습니다." } do
		Kit.label(empty, 0, listH / 2 + (i - 1) * 20, listW, 20, line, pick(14, 12), {
			color = C.secondary,
			font = F.small,
			align = CENTER,
		})
	end
	local createOpen = Kit.button(listPage, pad, pick(637, 313), pick(inner, 156), mainH, "방 만들기", 18, "primary")
	local codeOpen = if compact
		then Kit.button(listPage, pad + 164, 313, 156, mainH, "코드로 입장", 18, "secondary")
		else Kit.button(listPage, pad, 705, inner, 48, "코드로 입장", 14, "secondary")
	createOpen.Activated:Connect(function()
		show("create")
	end)
	codeOpen.Activated:Connect(function()
		show("code")
	end)

	-- ── 방 만들기 ──
	local createPage = page()
	backButton(createPage)
	title(createPage, pick(108, 96), "방 만들기")
	Kit.label(createPage, pad + pick(1, 0), pick(102, 72), inner, 20, "최대 인원 (2~8명)", 14, { color = C.secondary, font = F.small })
	local stepY, stepH, stepW = pick(121, 95), pick(56, 48), pick(72, 64)
	local minus = Kit.button(createPage, pad, stepY, stepW, stepH, "−", 20, "filled")
	local maxBox = Kit.frame(createPage, pad + stepW + 8, stepY, inner - stepW * 2 - 16, stepH, {
		color = C.surface2,
		stroke = C.line,
		strokeTransparency = 0.75,
	})
	local maxLabel = Kit.label(maxBox, 0, 0, inner - stepW * 2 - 16, stepH, "", pick(24, 18), { font = F.title, align = CENTER })
	local plus = Kit.button(createPage, panelW - pad - stepW, stepY, stepW, stepH, "+", 20, "filled")
	minus.Activated:Connect(function()
		createMax = math.max(2, createMax - 1)
		render()
	end)
	plus.Activated:Connect(function()
		createMax = math.min(SLOTS, createMax + 1)
		render()
	end)
	Kit.label(createPage, pad + pick(1, 0), pick(210, 158), inner, 20, "공개 설정", 14, { color = C.secondary, font = F.small })

	local function option(x: number, y: number, w: number, h: number, public: boolean, name: string, detail: string)
		local button = Kit.button(createPage, x, y, w, h, "", 14, "secondary")
		local ring = Kit.frame(button, 13, h / 2 - 9, 18, 18, { stroke = C.secondary, thickness = 2 })
		local dot = Kit.frame(ring, 5, 5, 8, 8, { color = C.text })
		Kit.label(button, 41, h / 2 - 20, w - 49, 20, name, 14)
		Kit.label(button, 41, h / 2 + 2, w - 49, 18, detail, 12, { color = C.secondary })
		button.Activated:Connect(function()
			createPublic = public
			render()
		end)
		return { button = button, dot = dot, public = public }
	end
	local options = if compact
		then {
			option(pad, 181, 156, 64, true, "공개", "목록에 보임"),
			option(pad + 164, 181, 156, 64, false, "비공개", "코드로만 입장"),
		}
		else {
			option(pad, 229, inner, 72, true, "공개", "방 목록에 보입니다"),
			option(pad, 309, inner, 72, false, "비공개", "코드를 아는 사람만 들어옵니다"),
		}
	local createGo = Kit.button(createPage, pad, mainY, inner, mainH, "방 만들기", 18, "primary")
	createGo.Activated:Connect(function()
		request:FireServer("create", createMax, createPublic)
	end)

	-- ── 코드로 입장 ──
	local codePage = page()
	backButton(codePage)
	title(codePage, pick(108, 96), "코드로 입장")
	if not compact then
		Kit.label(codePage, pad, 85, inner, 20, "방 코드 4자리를 누르면 바로 입장합니다", 14, {
			color = C.secondary,
			font = F.small,
			align = CENTER,
		})
		for i, line in { "지금 있는 서버의 방만 들어갈 수 있습니다", "키보드 숫자키로도 입력할 수 있습니다" } do
			Kit.label(codePage, pad, 718 + (i - 1) * 16, inner, 16, line, 12, {
				color = C.secondary,
				font = F.small,
				align = CENTER,
			})
		end
	end
	local boxes = {}
	local boxW, boxH = pick(64, 52), pick(72, 44)
	for i = 1, 4 do
		local frame = Kit.frame(codePage, pick(47, 56) + (i - 1) * pick(76, 60), pick(121, 63), boxW, boxH, {
			color = C.canvas,
		})
		local stroke = Kit.stroke(frame, C.line)
		local digit = Kit.label(frame, 0, 0, boxW, boxH, "", pick(28, 20), { font = F.title, align = CENTER })
		boxes[i] = { stroke = stroke, digit = digit }
	end
	local errorTitle = Kit.label(codePage, pad, pick(210, 111), inner, 20, "", pick(14, 12), { color = C.danger, align = CENTER })
	local errorDetail = Kit.label(codePage, pad, pick(232, 128), inner, 20, "", pick(14, 12), {
		color = C.secondary,
		font = F.small,
		align = CENTER,
	})
	local keys = { "1", "2", "3", "4", "5", "6", "7", "8", "9", "전체 삭제", "0", "지우기" }
	local keyW, keyH = pick(106, 102), pick(56, 44)
	for i, text in keys do
		local x = pad + ((i - 1) % 3) * pick(114, 108)
		local y = pick(269, 151) + ((i - 1) // 3) * pick(64, 50)
		local isDigit = tonumber(text) ~= nil
		local key = Kit.button(codePage, x, y, keyW, keyH, text, if isDigit then 18 else 14, "filled")
		key.Activated:Connect(function()
			if isDigit then
				pressDigit(text)
			else
				eraseDigit(text == "전체 삭제")
			end
		end)
	end

	-- ── 방 대기실 ──
	local roomPage = page()
	local roomTitle = title(roomPage, pad + pick(1, 0), "")
	roomTitle.Size = UDim2.fromOffset(inner - 92, pick(34, 30))
	local leave = Kit.button(roomPage, panelW - pad - 80, pick(22, 6), 80, 44, "나가기", 14, "secondary")
	leave.Activated:Connect(function()
		request:FireServer("leave")
		screen = "list"
	end)

	local codeBoxY, codeBoxH = pick(88, 63), pick(64, 40)
	local codeBox = Kit.frame(roomPage, pad, codeBoxY, inner, codeBoxH)
	Kit.label(codeBox, 0, 0, 60, codeBoxH, "방 코드", 12, { color = C.secondary, font = F.smallBold })
	local codeText = Kit.label(codeBox, 60, 0, 150, codeBoxH, "", pick(28, 22), { font = F.title })
	local visibility = Kit.tag(codeBox, 0, 0, "공개", "neutral")
	visibility.AnchorPoint = Vector2.new(1, 0.5)
	visibility.Position = UDim2.fromOffset(inner - 66, codeBoxH / 2)
	local count = Kit.label(codeBox, inner - 62, 0, 62, codeBoxH, "", 13, { font = F.smallHeavy, align = RIGHT })

	local slots = {}
	local rowW, rowH = pick(inner, (inner - 7) / 2), pick(48, 36)
	for i = 1, SLOTS do
		local x, y = pad, 166 + (i - 1) * 56
		if compact then
			x, y = pad + ((i - 1) % 2) * (rowW + 7), 111 + ((i - 1) // 2) * 42
		end
		-- 장부처럼 아래 줄만 긋는다
		local frame = Kit.frame(roomPage, x, y, rowW, rowH)
		local underline = Kit.frame(frame, 0, rowH - 1, rowW, 1, { color = C.line })
		local content = Kit.frame(frame, 0, 0, rowW, rowH)
		Kit.padding(content, pick(12, 10), 0)
		Kit.row(content, pick(10, 8))
		local avatar, initial = nil, nil
		if not compact then
			local image = Instance.new("ImageLabel")
			image.Size = UDim2.fromOffset(24, 24)
			image.BackgroundColor3 = C.surface2
			image.BorderSizePixel = 0
			image.LayoutOrder = 1
			Kit.stroke(image, C.faint)
			image.Parent = content
			-- 머리 이미지가 뜨기 전에는 이름 첫 글자를 보여 준다
			initial = Kit.label(image, 0, 0, 24, 24, "", 12, { color = C.secondary, font = F.smallBold, align = CENTER })
			avatar = image
		end
		local name = Kit.label(content, 0, 0, 0, rowH, "", 14, { font = F.body })
		name.LayoutOrder = 2
		name.TextTruncate = Enum.TextTruncate.AtEnd
		name.RichText = false -- 표시 이름은 그대로
		Kit.fill(name)
		local tag = Kit.tag(content, 0, 0, "대기", "neutral")
		tag.LayoutOrder = 3
		slots[i] = { frame = frame, underline = underline, name = name, avatar = avatar, initial = initial, tag = tag }
	end

	local hint = Kit.label(roomPage, pad, mainY - pick(32, 20), inner, pick(20, 18), "", pick(14, 12), {
		color = C.secondary,
		font = F.small,
		align = CENTER,
	})
	local roomMain = Kit.button(roomPage, pad, mainY, inner, mainH, "", 18, "primary")
	roomMain.Activated:Connect(function()
		if not mine then
			return
		end
		if mine.hostId == player.UserId then
			request:FireServer(if mine.deadline then "cancel" else "start")
		else
			local ready = false
			for _, member in mine.members do
				if member.userId == player.UserId then
					ready = member.ready
				end
			end
			request:FireServer("ready", not ready)
		end
	end)

	-- 이동 실패 안내 (목록과 대기실 어느 쪽에도 뜬다)
	local alert = Kit.frame(panel, pad, pick(562, 230), inner, pick(66, 44), { color = C.alert, stroke = C.danger })
	alert.ZIndex = 3
	Kit.diamond(alert, pick(14, 11), pick(18, 10), 8, C.danger)
	local alertTitle = Kit.label(alert, pick(30, 26), pick(12, 4), inner - pick(40, 34), 20, "", pick(14, 12), {
		color = C.alertText,
	})
	alertTitle.TextTruncate = Enum.TextTruncate.AtEnd
	local alertText = Kit.label(alert, pick(30, 26), pick(36, 23), inner - pick(40, 34), 18, "", pick(14, 12), {
		color = C.secondary,
		font = F.small,
	})
	alertText.TextTruncate = Enum.TextTruncate.AtEnd

	-- 하는 법 (휴대폰은 왼쪽 아래가 조이스틱 자리라 위로)
	local howtoW, howtoH = pick(160, 104), pick(48, 44)
	local howtoHolder, howtoScale = Kit.holder(gui, Vector2.new(0, if compact then 0 else 1), howtoW, howtoH)
	local howto = Kit.button(howtoHolder, 0, 0, howtoW, howtoH, "하는 법", 14, "secondary")
	howto.Activated:Connect(function()
		if Kit.openHowTo then
			Kit.openHowTo()
		end
	end)

	-- 카운트다운
	local countW, countH = pick(360, 260), pick(248, 162)
	local countHolder, countScale = Kit.holder(gui, Vector2.new(0.5, 0), countW, countH)
	local countBox = Kit.panel(countHolder, 0, 0, countW, countH, { transparency = 0.04, tone = C.warning })
	local countNumber = Kit.label(countBox, 0, pick(28, 16), countW, pick(132, 82), "", pick(112, 72), {
		color = C.warning,
		font = F.title,
		align = CENTER,
	})
	Kit.label(countBox, 0, pick(169, 103), countW, pick(20, 18), "초 뒤 게임으로 출발합니다", pick(16, 14), {
		align = CENTER,
	})
	Kit.label(countBox, 0, pick(199, 126), countW, pick(20, 18), "방장이 취소하면 멈춥니다", pick(14, 12), {
		color = C.secondary,
		font = F.small,
		align = CENTER,
	})

	-- 이동 중
	local move = Instance.new("Frame")
	move.Size = UDim2.fromScale(1, 1)
	move.BackgroundTransparency = 1
	move.ZIndex = 5
	move.Visible = false
	move.Parent = gui
	Kit.backdrop(move, C.canvas, 0.07)
	local moveBox, moveScale = Kit.holder(move, Vector2.new(0.5, 0.5), 600, 206)
	moveBox.Position = UDim2.fromScale(0.5, 0.5)
	moveBox.ZIndex = 2
	Kit.label(moveBox, 0, 0, 600, 34, "게임 서버로 이동 중", 28, { font = F.title, align = CENTER })
	local moveCount = Kit.label(moveBox, 0, 50, 600, 20, "", 16, { color = C.secondary, align = CENTER })
	local dots = {}
	for i = 1, 3 do
		dots[i] = Kit.diamond(moveBox, 271 + (i - 1) * 24, 103, 10, C.faint)
	end
	local tip = Kit.panel(moveBox, 90, 149, 420, 57)
	Kit.label(tip, 0, 0, 420, 57, `먼저 할 일: {Kit.strong("빨간 연료통", C.warning)}을 찾아 열차에 넣으세요`, 16, {
		color = C.secondary,
		align = CENTER,
	})

	-- 방 목록의 한 줄 한 줄 (snapshot 이 바뀔 때만 다시 만든다)
	local builtVersion = -1
	local function fillList()
		if builtVersion == roomsVersion then
			return
		end
		builtVersion = roomsVersion
		scroller:ClearAllChildren()
		local h, step = pick(64, 52), pick(72, 58)
		scroller.CanvasSize = UDim2.fromOffset(0, math.max(0, #rooms * step - (step - h)))
		for i, room in rooms do
			local joinable = not room.starting and room.count < room.max
			local row = Kit.button(scroller, 1, (i - 1) * step + 1, listW - 2, h - 2, "", 14, "secondary")
			local x = 12
			if not compact then
				local photo = Kit.frame(row, 12, h / 2 - 13, 24, 24, { color = C.surface2, stroke = C.faint })
				local first = utf8.char(utf8.codepoint(room.hostName, 1))
				Kit.label(photo, 0, 0, 24, 24, string.upper(first), 12, {
					color = C.secondary,
					font = F.smallBold,
					align = CENTER,
				})
				x = 46
			end
			local name = Kit.label(row, x, h / 2 - 22, listW - x - 90, 20, `{room.hostName}의 방`, 14, {
				color = if joinable then C.text else C.secondary,
				font = F.body,
			})
			name.RichText = false
			name.TextTruncate = Enum.TextTruncate.AtEnd
			Kit.label(row, x, h / 2 - 1, 120, 18, `{room.count} / {room.max}명`, 12, { color = C.secondary })
			if joinable then
				Kit.label(row, listW - 74, 0, 60, h - 2, "참가 >", 14, { font = F.bold, align = RIGHT })
				row.Activated:Connect(function()
					request:FireServer("join", room.id)
				end)
			else
				local tag = Kit.tag(
					row,
					0,
					0,
					if room.starting then "출발 중" else "가득 참",
					if room.starting then "warning" else "neutral"
				)
				tag.AnchorPoint = Vector2.new(1, 0.5)
				tag.Position = UDim2.new(1, -12, 0.5, 0)
				Kit.setEnabled(row, false)
				row.BackgroundTransparency = 1
			end
		end
	end

	local function place(s: number)
		for _, scale in { bannerScale, panelScale, howtoScale, countScale, moveScale } do
			scale.Scale = s
		end
		local right = Kit.sideMargin(gui, pick(24, 47), s)
		local left = Kit.sideMargin(gui, pick(24, 47), s)
		local top = pick(16, 8) * s
		panelHolder.Position = UDim2.new(1, -right, 0, top)
		howtoHolder.Position = if compact then UDim2.fromOffset(left, 66 * s) else UDim2.new(0, left, 1, -24 * s)
		-- 상태줄과 카운트다운은 패널을 뺀 남은 영역의 가운데 (휴대폰은 왼쪽 위 Roblox 버튼을 피한다)
		local free = gui.AbsoluteSize.X - right - panelW * s
		local center = free / 2
		if compact then
			banner.Position = UDim2.fromOffset(free - (8 + bannerW) * s, top)
			countHolder.Position = UDim2.fromOffset(center + 25 * s, 128 * s)
		else
			banner.Position = UDim2.fromOffset(center - bannerW / 2 * s, top)
			countHolder.Position = UDim2.fromOffset(center, 240 * s)
		end
	end

	return {
		compact = compact,
		banner = banner,
		bannerBox = bannerBox,
		badge = badge,
		message = message,
		value = value,
		panel = panelHolder,
		pages = { list = listPage, create = createPage, code = codePage, room = roomPage },
		total = total,
		scroller = scroller,
		empty = empty,
		fillList = fillList,
		minus = minus,
		plus = plus,
		maxLabel = maxLabel,
		options = options,
		boxes = boxes,
		errorTitle = errorTitle,
		errorDetail = errorDetail,
		roomTitle = roomTitle,
		codeText = codeText,
		visibility = visibility,
		count = count,
		slots = slots,
		hint = hint,
		roomMain = roomMain,
		alert = alert,
		alertTitle = alertTitle,
		alertText = alertText,
		howto = howtoHolder,
		countBox = countHolder,
		countNumber = countNumber,
		move = move,
		moveCount = moveCount,
		dots = dots,
		place = place,
	}
end

local function renderRoom(): (string, string, boolean)
	local isHost = mine.hostId == player.UserId
	local counting = mine.deadline ~= nil

	-- 나 먼저, 나머지는 들어온 순서
	local roster = {}
	local iAmReady = false
	for _, member in mine.members do
		if member.userId == player.UserId then
			table.insert(roster, 1, member)
			iAmReady = member.ready
		else
			table.insert(roster, member)
		end
	end
	local others, readyCount = 0, 0
	for _, member in mine.members do
		if member.userId ~= mine.hostId then
			others += 1
			if member.ready then
				readyCount += 1
			end
		end
	end

	view.roomTitle.Text = if isHost then "나의 방" else `{mine.hostName}의 방`
	view.codeText.Text = table.concat(string.split(mine.code, ""), "  ")
	Kit.setTag(view.visibility, if mine.public then "공개" else "비공개", "neutral")
	view.count.Text = `{#mine.members} / {mine.max}명`

	for i, row in view.slots do
		local member = roster[i]
		local isMe = member ~= nil and member.userId == player.UserId
		row.frame.Visible = i <= mine.max
		row.underline.BackgroundTransparency = if isMe then 0.35 elseif member then 0.72 else 0.88
		row.name.Text = if isMe then "나" elseif member then member.name else "빈 자리"
		row.name.TextColor3 = if member then C.text else C.secondary
		row.tag.Visible = member ~= nil
		if member then
			local host = member.userId == mine.hostId
			Kit.setTag(
				row.tag,
				if host then "방장" elseif member.ready then "준비" else "대기",
				if host then "host" elseif member.ready then "success" else "neutral"
			)
		end
		local avatar, initial = row.avatar, row.initial
		if avatar and initial then
			avatar.Visible = member ~= nil
			if member then
				local image = `rbxthumb://type=AvatarHeadShot&id={member.userId}&w=48&h=48`
				if member.userId > 0 and avatar.Image ~= image then
					avatar.Image = image
				end
				initial.Text = string.upper(utf8.char(utf8.codepoint(member.name, 1)))
				initial.Visible = not avatar.IsLoaded or avatar.Image == ""
			else
				avatar.Image = ""
			end
		end
	end

	local message
	if isHost then
		view.roomMain.Text = if counting then "시작 취소" else "게임 시작"
		Kit.setStyle(view.roomMain, if counting then "secondary" else "primary")
		view.hint.Text = if others == 0
			then "혼자 출발합니다"
			elseif readyCount == others then "모두 준비했습니다"
			else `준비 안 한 {others - readyCount}명은 방에 남습니다`
		message = if others == 0
			then "바로 시작할 수 있습니다"
			elseif readyCount == others then "시작할 수 있습니다"
			else "팀원을 기다리는 중"
	else
		view.roomMain.Text = if iAmReady then "준비 취소" else "준비하기"
		Kit.setStyle(view.roomMain, if iAmReady then "secondary" else "primary")
		view.hint.Text = "방장이 시작하면 준비한 사람만 출발합니다"
		message = if iAmReady then "방장을 기다리는 중" else "준비해 주세요"
	end
	return message, if others == 0 then "" else `준비 {readyCount}/{others}`, counting
end

render = function()
	if not view then
		return
	end
	local moving = player:GetAttribute("LobbyMoving")
	local isMoving = type(moving) == "number"
	view.move.Visible = isMoving
	view.banner.Visible = not isMoving
	view.panel.Visible = not isMoving
	view.howto.Visible = not isMoving
	if isMoving then
		view.countBox.Visible = false
		view.moveCount.Text = `{moving}명이 함께 갑니다`
		local lit = math.floor(os.clock() * 3) % 3 + 1
		for i, dot in view.dots do
			dot.BackgroundColor3 = if i == lit then C.text else C.faint
		end
		return
	end

	local current = if mine then "room" else screen
	for name, frame in view.pages do
		frame.Visible = name == current
	end

	local message, value, counting = "", "", false
	if current == "room" then
		message, value, counting = renderRoom()
	elseif current == "list" then
		view.total.Text = `{#rooms}개`
		view.scroller.Visible = #rooms > 0
		view.empty.Visible = #rooms == 0
		view.fillList()
		message = if #rooms == 0 then "방을 만들어 보세요" elseif view.compact then "방을 고르세요" else "방을 고르거나 만드세요"
		value = `방 {#rooms}개`
	elseif current == "create" then
		view.maxLabel.Text = `{createMax}명`
		Kit.setEnabled(view.minus, createMax > 2)
		Kit.setEnabled(view.plus, createMax < SLOTS)
		for _, item in view.options do
			local selected = item.public == createPublic
			item.dot.Visible = selected
			Kit.setStyle(item.button, if selected then "soft" else "secondary")
		end
		message = "새 방 설정"
	else
		for i, box in view.boxes do
			box.digit.Text = string.sub(typed, i, i)
			box.digit.TextColor3 = if codeError then C.danger else C.text
			local active = codeError ~= nil or i == #typed + 1
			box.stroke.Color = if codeError then C.danger else C.line
			box.stroke.Thickness = if active then 2 else 1
			box.stroke.Transparency = if active then 0 else 0.75
		end
		view.errorTitle.Text = if codeError then codeError.title else ""
		view.errorDetail.Text = if codeError then codeError.detail else ""
		message = "코드로 입장"
	end

	local deadline = mine and mine.deadline
	local remaining = if type(deadline) == "number"
		then math.clamp(math.ceil(deadline - Workspace:GetServerTimeNow()), 0, COUNTDOWN_SECONDS)
		else 0
	view.countBox.Visible = counting
	view.countNumber.Text = tostring(remaining)
	Kit.setTone(view.bannerBox, if counting then C.warning else nil)
	Kit.setTag(view.badge, "로비", if counting then "warning" else "success")
	view.message.Text = if counting then "곧 출발합니다" else message
	view.value.Text = if counting then `{remaining}초` else value
	view.value.TextColor3 = if counting then C.warning else C.text

	local errorText = player:GetAttribute("LobbyError")
	view.alert.Visible = type(errorText) == "string" and (current == "list" or current == "room")
	if type(errorText) == "string" then
		-- 첫 문장은 제목, 나머지는 설명
		local title, rest = string.match(errorText, "^(.-)%.%s*(.*)$")
		view.alertTitle.Text = title or errorText
		view.alertText.Text = rest or ""
	end
end

request.OnClientEvent:Connect(function(kind: string, a: any, b: any, c: any)
	if kind == "rooms" then
		rooms, mine = a.rooms, a.mine
		roomsVersion += 1
		if mine then
			screen = "list" -- 방을 나오면 목록부터
			typed, codeError = "", nil
		end
	elseif kind == "codeError" then
		codeError = if a == "full"
			then { title = `방이 가득 찼습니다 ({b} / {c}명)`, detail = "자리가 나면 다시 입력해 주세요" }
			elseif a == "starting" then { title = "곧 출발하는 방입니다", detail = "다른 방에 들어가 주세요" }
			else { title = "이 서버에 없는 코드입니다", detail = "방이 이미 출발했을 수 있습니다" }
	end
	render()
end)

local DIGIT_KEYS = {
	Zero = "0", One = "1", Two = "2", Three = "3", Four = "4", Five = "5", Six = "6", Seven = "7", Eight = "8", Nine = "9",
}
local typingConnection = UserInputService.InputBegan:Connect(function(input: InputObject, processed: boolean)
	if processed or mine or screen ~= "code" then
		return
	end
	local name = input.KeyCode.Name
	local digit = DIGIT_KEYS[(string.gsub(name, "^Keypad", ""))]
	if digit then
		pressDigit(digit)
	elseif name == "Backspace" then
		eraseDigit(false)
	end
end)

local function setPlayerList(enabled: boolean)
	pcall(function()
		StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.PlayerList, enabled)
	end)
end

setPlayerList(false)
Kit.setWindow("lobby", true)

local stopLayout = Kit.onLayout(gui, function(compact: boolean, scale: number)
	if view == nil or view.compact ~= compact then
		view = build(compact)
	end
	view.place(scale)
	render()
end)
request:FireServer("sync")

local wasMoving = false
while inLobby() do
	local isMoving = player:GetAttribute("LobbyMoving") ~= nil
	if isMoving and not wasMoving and Kit.closeHowTo then
		Kit.closeHowTo()
	end
	wasMoving = isMoving
	render()
	task.wait(0.1)
end

stopLayout()
typingConnection:Disconnect()
gui:Destroy()
setPlayerList(true)
Kit.setWindow("lobby", false)
