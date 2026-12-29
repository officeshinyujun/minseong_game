-- 로비(대기실) 화면. 상태는 LobbyServer 가 올리는 속성을 읽기만 하고, 버튼은 LobbyRequest 로 보낸다.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local StarterGui = game:GetService("StarterGui")
local Workspace = game:GetService("Workspace")

local Kit = require(script.Parent:WaitForChild("UiKit") :: ModuleScript)
local C, F = Kit.Color, Kit.Font

local player = Players.LocalPlayer

local MAX_SHOWN = 8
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

type Row = {
	frame: Frame,
	stroke: UIStroke,
	name: TextLabel,
	avatar: ImageLabel?,
	initial: TextLabel?,
	tag: Frame,
}
type View = {
	compact: boolean,
	banner: Frame,
	bannerStroke: UIStroke,
	badge: Frame,
	message: TextLabel,
	value: TextLabel,
	panel: Frame,
	total: TextLabel,
	rows: { Row },
	hint: TextLabel,
	alert: Frame,
	alertTitle: TextLabel,
	alertText: TextLabel,
	main: TextButton,
	now: TextButton,
	howto: Frame,
	count: Frame,
	countNumber: TextLabel,
	move: Frame,
	moveCount: TextLabel,
	dots: { Frame },
	place: (scale: number) -> (),
}

local view: View

local function build(compact: boolean): View
	gui:ClearAllChildren()

	local function pick<T>(desktop: T, phone: T): T
		return if compact then phone else desktop
	end

	Kit.backdrop(gui, C.canvas, 0.5)

	-- 상단 상태줄
	local bannerW, bannerH = pick(440, 263), pick(56, 44)
	local banner, bannerScale = Kit.holder(gui, Vector2.new(0, 0), bannerW, bannerH)
	local bannerBox = Kit.frame(banner, 0, 0, bannerW, bannerH, { color = C.surface1, radius = 12 })
	local bannerStroke = Kit.stroke(bannerBox, C.border)
	local bannerRow = Kit.frame(bannerBox, 0, 0, bannerW, bannerH)
	Kit.padding(bannerRow, pick(12, 8), 0)
	Kit.row(bannerRow, pick(12, 8))
	local badge = Kit.tag(bannerRow, 0, 0, "로비", "success")
	local message = Kit.label(bannerRow, 0, 0, 0, bannerH, "", pick(16, 14), { font = pick(F.semibold, F.medium) })
	message.LayoutOrder = 2
	Kit.fill(message)
	local value = Kit.label(bannerRow, 0, 0, 0, bannerH, "", pick(16, 14), { font = pick(F.semibold, F.medium), align = RIGHT })
	value.AutomaticSize = Enum.AutomaticSize.X
	value.LayoutOrder = 3

	-- 대기실 패널
	local panelW, panelH = pick(384, 344), pick(778, 374)
	local panelHolder, panelScale = Kit.holder(gui, Vector2.new(1, 0), panelW, panelH)
	local panel = Kit.frame(panelHolder, 0, 0, panelW, panelH, {
		color = C.surface1,
		radius = 12,
		stroke = C.border,
	})
	panel.Active = true
	local pad = pick(24, 12)
	local inner = panelW - pad * 2
	local headerH = pick(30, 22)
	Kit.label(panel, pad, pad + pick(0, 4), 200, headerH, "대기실", pick(24, 18), { font = F.semibold })
	local total = Kit.label(panel, panelW - pad - 140, pad + pick(0, 4), 140, headerH, "", 14, {
		color = C.secondary,
		align = RIGHT,
	})

	local rows: { Row } = {}
	local rowW, rowH = pick(inner, (inner - 6) / 2), pick(48, 36)
	for i = 1, MAX_SHOWN do
		local x, y = pad, 69 + (i - 1) * 56
		if compact then
			x, y = pad + ((i - 1) % 2) * (rowW + 6), 49 + ((i - 1) // 2) * 42
		end
		local frame = Kit.frame(panel, x, y, rowW, rowH, { color = C.surface2, radius = 8 })
		local stroke = Kit.stroke(frame, C.border)
		local inset = pick(12, 10)

		local content = Kit.frame(frame, 0, 0, rowW, rowH)
		Kit.padding(content, inset, 0)
		Kit.row(content, pick(10, 8))

		local avatar: ImageLabel? = nil
		local initial: TextLabel? = nil
		if not compact then
			local image = Instance.new("ImageLabel")
			image.Size = UDim2.fromOffset(24, 24)
			image.BackgroundColor3 = C.surface3
			image.BorderSizePixel = 0
			image.LayoutOrder = 1
			Kit.corner(image, 9999)
			image.Parent = content
			-- 머리 이미지가 뜨기 전에는 이름 첫 글자를 보여 준다
			initial = Kit.label(image, 0, 0, 24, 24, "", 12, { color = C.secondary, align = CENTER })
			avatar = image
		end

		local name = Kit.label(content, 0, 0, 0, rowH, "", 14)
		name.LayoutOrder = 2
		name.TextTruncate = Enum.TextTruncate.AtEnd
		name.RichText = false -- 표시 이름은 그대로
		Kit.fill(name)

		local tag = Kit.tag(content, 0, 0, "대기", "neutral", true)
		tag.LayoutOrder = 3
		rows[i] = { frame = frame, stroke = stroke, name = name, avatar = avatar, initial = initial, tag = tag }
	end

	local mainY, nowY = pick(636, 261), pick(704, 317)
	local mainH, nowH = pick(52, 48), pick(48, 44)
	local hint = Kit.label(panel, pad, mainY - pick(36, 26), inner, 20, "", pick(14, 12), {
		color = C.secondary,
		font = F.regular,
		align = CENTER,
	})
	-- 이동 실패 안내
	local alert = Kit.frame(panel, pad, mainY - pick(82, 50), inner, pick(66, 44), { color = C.dangerBg, radius = 8 })
	local alertTitle = Kit.label(alert, pick(12, 10), pick(12, 4), inner - 24, 20, "", pick(14, 12))
	alertTitle.TextTruncate = Enum.TextTruncate.AtEnd
	local alertText = Kit.label(alert, pick(12, 10), pick(36, 23), inner - 24, 18, "", pick(14, 12), {
		color = C.secondary,
		font = F.regular,
	})

	local main = Kit.button(panel, pad, mainY, inner, mainH, "준비하기", 18, "primary")
	local now = Kit.button(panel, pad, nowY, inner, nowH, "", 14, "secondary")
	main.Activated:Connect(function()
		request:FireServer("ready", player:GetAttribute("LobbyReady") ~= true)
	end)
	now.Activated:Connect(function()
		if player:GetAttribute("LobbyReady") == true then
			request:FireServer("now")
		end
	end)

	-- 하는 법 (휴대폰은 왼쪽 아래가 조이스틱 자리라 위로)
	local howtoW, howtoH = pick(160, 104), pick(48, 44)
	local howtoHolder, howtoScale = Kit.holder(gui, Vector2.new(0, if compact then 0 else 1), howtoW, howtoH)
	local howto = Kit.button(howtoHolder, 0, 0, howtoW, howtoH, "하는 법", 14, "filled")
	howto.Activated:Connect(function()
		if Kit.openHowTo then
			Kit.openHowTo()
		end
	end)

	-- 카운트다운
	local countW, countH = pick(360, 260), pick(248, 162)
	local countHolder, countScale = Kit.holder(gui, Vector2.new(0.5, 0), countW, countH)
	local countBox = Kit.frame(countHolder, 0, 0, countW, countH, {
		color = C.surface1,
		radius = 12,
		stroke = C.warning,
		thickness = 2,
	})
	local countNumber = Kit.label(countBox, 0, pick(28, 16), countW, pick(132, 82), "", pick(112, 72), {
		color = C.warning,
		font = F.semibold,
		align = CENTER,
	})
	Kit.label(countBox, 0, pick(169, 103), countW, pick(20, 18), "초 뒤 게임으로 출발합니다", pick(16, 14), {
		font = pick(F.semibold, F.medium),
		align = CENTER,
	})
	Kit.label(countBox, 0, pick(199, 126), countW, pick(20, 18), "준비를 취소하면 멈춥니다", pick(14, 12), {
		color = C.secondary,
		font = F.regular,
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
	Kit.label(moveBox, 0, 0, 600, 34, "게임 서버로 이동 중", 28, { font = F.semibold, align = CENTER })
	local moveCount = Kit.label(moveBox, 0, 50, 600, 20, "", 16, { color = C.secondary, align = CENTER })
	local dots = {}
	for i = 1, 3 do
		dots[i] = Kit.frame(moveBox, 270 + (i - 1) * 24, 102, 12, 12, { color = C.borderStrong, radius = 9999 })
	end
	local tip = Kit.label(
		moveBox,
		132,
		149,
		336,
		57,
		`먼저 할 일: {Kit.strong("빨간 연료통", C.warning)}을 찾아 열차에 넣으세요`,
		16,
		{ color = C.secondary, align = CENTER }
	)
	tip.BackgroundColor3 = C.surface1
	tip.BackgroundTransparency = 0
	Kit.corner(tip, 12)
	Kit.stroke(tip, C.border)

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
		bannerStroke = bannerStroke,
		badge = badge,
		message = message,
		value = value,
		panel = panelHolder,
		total = total,
		rows = rows,
		hint = hint,
		alert = alert,
		alertTitle = alertTitle,
		alertText = alertText,
		main = main,
		now = now,
		howto = howtoHolder,
		count = countHolder,
		countNumber = countNumber,
		move = move,
		moveCount = moveCount,
		dots = dots,
		place = place,
	}
end

local wasMoving = false

local function render()
	local moving = player:GetAttribute("LobbyMoving")
	local isMoving = type(moving) == "number"
	if isMoving and not wasMoving and Kit.closeHowTo then
		Kit.closeHowTo()
	end
	wasMoving = isMoving

	view.move.Visible = isMoving
	view.banner.Visible = not isMoving
	view.panel.Visible = not isMoving
	view.howto.Visible = not isMoving
	if isMoving then
		view.count.Visible = false
		view.moveCount.Text = `{moving}명이 함께 갑니다`
		local lit = math.floor(os.clock() * 3) % 3 + 1
		for i, dot in view.dots do
			dot.BackgroundColor3 = if i == lit then C.primary else C.borderStrong
		end
		return
	end

	-- 대기실 목록: 나 먼저, 이동 중인 사람은 제외
	local roster = { player }
	for _, other in Players:GetPlayers() do
		if other ~= player and other:GetAttribute("LobbyMoving") == nil then
			table.insert(roster, other)
		end
	end
	local readyCount = 0
	for _, member in roster do
		if member:GetAttribute("LobbyReady") == true then
			readyCount += 1
		end
	end

	view.total.Text = `{math.min(#roster, MAX_SHOWN)} / {MAX_SHOWN}명`
	for i, row in view.rows do
		local member = roster[i]
		local isMe = member == player
		local ready = member ~= nil and member:GetAttribute("LobbyReady") == true
		row.frame.BackgroundColor3 = if isMe then C.surface3 else C.surface2
		row.frame.BackgroundTransparency = if member then 0 else 1
		row.stroke.Color = if isMe then C.borderStrong elseif member then C.border else C.borderSubtle
		row.name.Text = if isMe then "나" elseif member then member.DisplayName else "빈 자리"
		row.name.TextColor3 = if member then C.text else C.tertiary
		row.name.FontFace = if member then F.medium else F.regular
		row.tag.Visible = member ~= nil
		Kit.setTag(row.tag, if ready then "준비" else "대기", if ready then "success" else "neutral")
		local avatar, initial = row.avatar, row.initial
		if avatar and initial then
			avatar.Visible = member ~= nil
			if member then
				local image = `rbxthumb://type=AvatarHeadShot&id={member.UserId}&w=48&h=48`
				if member.UserId > 0 and avatar.Image ~= image then
					avatar.Image = image
				end
				local first = utf8.char(utf8.codepoint(member.DisplayName, 1))
				initial.Text = string.upper(first)
				initial.Visible = not avatar.IsLoaded or avatar.Image == ""
			else
				avatar.Image = ""
			end
		end
	end

	local iAmReady = player:GetAttribute("LobbyReady") == true
	local deadline = Workspace:GetAttribute("LobbyCountdownEnd")
	local counting = type(deadline) == "number"
	local remaining = if type(deadline) == "number"
		then math.clamp(math.ceil(deadline - Workspace:GetServerTimeNow()), 0, COUNTDOWN_SECONDS)
		else 0

	view.count.Visible = counting
	view.countNumber.Text = tostring(remaining)
	view.bannerStroke.Color = if counting then C.warning else C.border
	Kit.setTag(view.badge, "로비", if counting then "warning" else "success")
	view.message.Text = if counting then "곧 출발합니다" else "사람을 기다리는 중"
	view.value.Text = if counting then `{remaining}초` else `준비 {readyCount}/{#roster}`
	view.value.TextColor3 = if counting then C.warning else C.secondary

	local errorText = player:GetAttribute("LobbyError")
	local failed = type(errorText) == "string"
	view.alert.Visible = failed
	view.hint.Visible = not failed
	if type(errorText) == "string" then
		-- 첫 문장은 제목, 나머지는 설명
		local title, rest = string.match(errorText, "^(.-)%.%s*(.*)$")
		view.alertTitle.Text = title or errorText
		view.alertText.Text = rest or ""
	end
	view.hint.Text = if counting then "모두 준비했습니다" else "모두 준비하면 자동으로 출발합니다"

	view.main.Text = if iAmReady then "준비 취소" else "준비하기"
	Kit.setStyle(view.main, if iAmReady then "secondary" else "primary")
	view.now.Text = if iAmReady then "지금 출발" else "지금 출발 (준비 후 가능)"
	Kit.setStyle(view.now, if iAmReady then "filled" else "secondary")
	Kit.setEnabled(view.now, iAmReady)
end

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
end)

while inLobby() do
	if view then
		render()
	end
	task.wait(0.1)
end

stopLayout()
gui:Destroy()
setPlayerList(true)
Kit.setWindow("lobby", false)
