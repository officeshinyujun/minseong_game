-- 플레이스 하나로 로비와 게임을 겸한다.
--   * 예약 서버(PrivateServerId 있음 + PrivateServerOwnerId == 0) = 게임 서버: 팀이 도착하면 GameStarted 를 켠다.
--   * 그 밖(공개/VIP 서버, Studio) = 로비: 방(LobbyState)을 만들어 모이고, 방장이 시작하면 예약 서버로 보낸다.
--     Studio 에서는 TeleportService 를 쓸 수 없어 같은 서버에서 GameStarted 를 켠다.
-- TrainStateMachine 은 workspace 속성 GameStarted 가 true 가 될 때까지 출발하지 않는다.
--
-- 클라이언트(LobbyUI, GameOverController)가 읽는 값
--   workspace: ServerRole("Lobby"/"Game"), GameStarted
--   player:    LobbyMoving(함께 가는 인원, 없으면 nil), LobbyError(문구, 없으면 nil)
-- ReplicatedStorage.LobbyRequest
--   클라이언트 -> 서버: "sync" / "create"(인원, 공개) / "join"(방 번호) / "joinCode"(코드) / "leave"
--                       / "ready"(bool) / "start" / "cancel" / "return"(게임 서버에서 로비로)
--   서버 -> 클라이언트: "rooms"(snapshot) / "codeError"("nocode"|"full"|"starting", 인원, 최대)
--   비공개 방과 모든 방 코드는 그 방 사람에게만 보낸다.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TeleportService = game:GetService("TeleportService")
local Workspace = game:GetService("Workspace")

local LobbyState = require(script.Parent:WaitForChild("LobbyState"))

local COUNTDOWN_SECONDS = 10
local CODE_COOLDOWN = 0.8 -- 코드 대입 방지
local TELEPORT_TIMEOUT = 45 -- 이만큼 지나도 서버에 남아 있으면 실패로 본다
local ARRIVAL_MAX_WAIT = 30 -- 게임 서버: 첫 사람이 도착한 뒤 늦는 사람을 기다리는 최대 시간
local ARRIVAL_UNKNOWN_WAIT = 10 -- 인원 정보가 없을 때
local ARRIVAL_SETTLE = 3 -- 다 모인 뒤 출발까지
local STUDIO_MOVING_SECONDS = 1.5 -- Studio: '이동 중' 화면을 잠깐 보여 준 뒤 시작
local FAIL_MESSAGE = "게임 서버로 이동하지 못했습니다. 다시 시작해 주세요"
local RETURN_FAIL_MESSAGE = "로비로 이동하지 못했습니다. 다시 눌러 주세요"

local isGameServer = game.PrivateServerId ~= "" and game.PrivateServerOwnerId == 0
local request = ReplicatedStorage:WaitForChild("LobbyRequest") :: RemoteEvent

Workspace:SetAttribute("GameStarted", false)
Workspace:SetAttribute("ServerRole", if isGameServer then "Game" else "Lobby")

-- ── 게임 중 로비로 돌아가기 (누른 사람만) ──
local returning: { [Player]: boolean } = {}

local function returnFailed(player: Player)
	if player.Parent == Players and returning[player] then
		returning[player] = nil
		player:SetAttribute("LobbyError", RETURN_FAIL_MESSAGE)
	end
end

local function returnToLobby(player: Player)
	if returning[player] or Workspace:GetAttribute("GameStarted") ~= true then
		return
	end
	returning[player] = true
	player:SetAttribute("LobbyError", nil)
	if RunService:IsStudio() then
		task.delay(1, returnFailed, player)
		return
	end
	local ok, err = pcall(function()
		TeleportService:TeleportAsync(game.PlaceId, { player }) -- 예약 코드가 없으면 공개 서버 = 로비
	end)
	if ok then
		task.delay(TELEPORT_TIMEOUT, returnFailed, player)
	else
		warn("[LobbyServer] 로비 복귀 실패: " .. tostring(err))
		returnFailed(player)
	end
end

Players.PlayerRemoving:Connect(function(player: Player)
	returning[player] = nil
end)

if isGameServer then
	request.OnServerEvent:Connect(function(player: Player, action: unknown)
		if action == "return" then
			returnToLobby(player)
		end
	end)
	TeleportService.TeleportInitFailed:Connect(function(player: Player, result: Enum.TeleportResult, message: string)
		warn(("[LobbyServer] %s 이동 실패: %s %s"):format(player.Name, tostring(result), message))
		returnFailed(player)
	end)

	while #Players:GetPlayers() == 0 do
		task.wait(0.2)
	end

	local function partySize(): number?
		local size: number? = nil
		for _, player in Players:GetPlayers() do
			local data = player:GetJoinData().TeleportData
			if type(data) == "table" and type(data.partySize) == "number" then
				size = math.max(size or 1, data.partySize)
			end
		end
		return size
	end

	local firstAt = os.clock()
	while true do
		local expected = partySize()
		local limit = if expected then ARRIVAL_MAX_WAIT else ARRIVAL_UNKNOWN_WAIT
		if (expected and #Players:GetPlayers() >= expected) or os.clock() - firstAt >= limit then
			break
		end
		task.wait(0.5)
	end
	task.wait(ARRIVAL_SETTLE)
	Workspace:SetAttribute("GameStarted", true)
	return
end

-- ── 로비 ──
local state = LobbyState.new(COUNTDOWN_SECONDS)
local moving: { [Player]: { attempt: number, room: any } } = {}
local lastCodeTry: { [Player]: number } = {}
local attempts = 0
local random = Random.new()

local function newCode(): string
	return ("%04d"):format(random:NextInteger(0, 9999))
end

local function snapshotFor(player: Player)
	local rooms = {}
	for _, room in state.rooms do
		if room.public then
			table.insert(rooms, {
				id = room.id,
				hostName = (room.host :: Player).DisplayName,
				count = #room.members,
				max = room.max,
				starting = room.deadline ~= nil,
			})
		end
	end
	table.sort(rooms, function(a, b)
		return a.id < b.id
	end)

	local mine = nil
	local room = LobbyState.roomFor(state, player)
	if room then
		local members = {}
		for _, member in room.members do
			table.insert(members, { userId = member.UserId, name = member.DisplayName, ready = room.ready[member] == true })
		end
		mine = {
			code = room.code,
			public = room.public,
			max = room.max,
			hostId = (room.host :: Player).UserId,
			hostName = (room.host :: Player).DisplayName,
			deadline = room.deadline,
			members = members,
		}
	end
	return { rooms = rooms, mine = mine }
end

local function publish()
	for _, player in Players:GetPlayers() do
		request:FireClient(player, "rooms", snapshotFor(player))
	end
end

local function failTeleport(player: Player, attempt: number?)
	local trip = moving[player]
	if player.Parent ~= Players or not trip or (attempt and trip.attempt ~= attempt) then
		return
	end
	moving[player] = nil
	player:SetAttribute("LobbyMoving", nil)
	player:SetAttribute("LobbyError", FAIL_MESSAGE)
	LobbyState.restore(state, player, trip.room)
	publish()
end

local function depart(departure: any)
	attempts += 1
	local attempt = attempts
	local group: { Player } = departure.group
	for _, player in group do
		moving[player] = { attempt = attempt, room = departure.room }
		player:SetAttribute("LobbyError", nil)
		player:SetAttribute("LobbyMoving", #group)
	end

	if RunService:IsStudio() then
		task.delay(STUDIO_MOVING_SECONDS, function()
			Workspace:SetAttribute("GameStarted", true)
		end)
		return
	end

	task.spawn(function()
		local ok, err = pcall(function()
			local accessCode = TeleportService:ReserveServerAsync(game.PlaceId)
			local present = {}
			for _, player in group do
				if player.Parent == Players then
					table.insert(present, player)
				end
			end
			if #present == 0 then
				return
			end
			local options = Instance.new("TeleportOptions")
			options.ReservedServerAccessCode = accessCode
			options:SetTeleportData({ partySize = #present })
			TeleportService:TeleportAsync(game.PlaceId, present, options)
		end)
		if not ok then
			warn("[LobbyServer] 텔레포트 실패: " .. tostring(err))
		end
		if ok then
			task.wait(TELEPORT_TIMEOUT)
		end
		for _, player in group do
			failTeleport(player, attempt)
		end
	end)
end

TeleportService.TeleportInitFailed:Connect(function(player: Player, result: Enum.TeleportResult, message: string)
	warn(("[LobbyServer] %s 이동 실패: %s %s"):format(player.Name, tostring(result), message))
	failTeleport(player)
end)

Players.PlayerAdded:Connect(publish)

Players.PlayerRemoving:Connect(function(player: Player)
	moving[player] = nil
	lastCodeTry[player] = nil
	LobbyState.leave(state, player)
	publish()
end)

local function tryCode(player: Player, code: string)
	local now = os.clock()
	if now - (lastCodeTry[player] or 0) < CODE_COOLDOWN then
		task.wait(CODE_COOLDOWN - (now - (lastCodeTry[player] or 0)))
		if player.Parent ~= Players or moving[player] then
			return
		end
	end
	lastCodeTry[player] = os.clock()

	local room = LobbyState.findCode(state, code)
	if not room then
		request:FireClient(player, "codeError", "nocode")
		return
	end
	local ok, why = LobbyState.join(state, player, room.id)
	if not ok and (why == "full" or why == "starting") then
		request:FireClient(player, "codeError", why, #room.members, room.max)
	end
end

local busyCode: { [Player]: boolean } = {}

request.OnServerEvent:Connect(function(player: Player, action: unknown, a: unknown, b: unknown)
	if action == "return" then
		returnToLobby(player) -- Studio 에서는 같은 서버가 게임도 한다
		return
	end
	if action == "sync" then
		request:FireClient(player, "rooms", snapshotFor(player))
		return
	end
	if Workspace:GetAttribute("GameStarted") == true or moving[player] then
		return
	end

	if action == "create" and type(a) == "number" and a == a and type(b) == "boolean" then
		LobbyState.create(state, player, a, b, newCode)
	elseif action == "join" and type(a) == "number" then
		LobbyState.join(state, player, a)
	elseif action == "joinCode" and type(a) == "string" and #a == 4 then
		if busyCode[player] then
			return
		end
		busyCode[player] = true
		tryCode(player, a)
		busyCode[player] = nil
	elseif action == "leave" then
		LobbyState.leave(state, player)
	elseif action == "ready" and type(a) == "boolean" then
		LobbyState.setReady(state, player, a)
	elseif action == "start" then
		LobbyState.start(state, player, Workspace:GetServerTimeNow())
	elseif action == "cancel" then
		LobbyState.cancel(state, player)
	else
		return
	end
	player:SetAttribute("LobbyError", nil)
	publish()
end)

while Workspace:GetAttribute("GameStarted") ~= true do
	local departures = LobbyState.tick(state, Workspace:GetServerTimeNow())
	for _, departure in departures do
		depart(departure)
	end
	if #departures > 0 then
		publish()
	end
	task.wait(0.2)
end
