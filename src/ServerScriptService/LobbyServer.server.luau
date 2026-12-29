-- 플레이스 하나로 로비와 게임을 겸한다.
--   * 예약 서버(PrivateServerId 있음 + PrivateServerOwnerId == 0) = 게임 서버: 팀이 도착하면 GameStarted 를 켠다.
--   * 그 밖(공개/VIP 서버, Studio) = 로비: 준비가 끝난 사람들을 예약 서버로 보낸다.
--     Studio 에서는 TeleportService 를 쓸 수 없어 같은 서버에서 GameStarted 를 켠다.
-- TrainStateMachine 은 workspace 속성 GameStarted 가 true 가 될 때까지 출발하지 않는다.
--
-- 클라이언트(LobbyUI)가 읽는 값
--   workspace: ServerRole("Lobby"/"Game"), GameStarted, LobbyCountdownEnd(서버 시각, 없으면 nil)
--   player:    LobbyReady, LobbyMoving(함께 가는 인원, 없으면 nil), LobbyError(문구, 없으면 nil)
-- 클라이언트 -> 서버: ReplicatedStorage.LobbyRequest ("ready", bool) / ("now")

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TeleportService = game:GetService("TeleportService")
local Workspace = game:GetService("Workspace")

local LobbyState = require(script.Parent:WaitForChild("LobbyState"))

local COUNTDOWN_SECONDS = 10
local TELEPORT_TIMEOUT = 45 -- 이만큼 지나도 서버에 남아 있으면 실패로 본다
local ARRIVAL_MAX_WAIT = 30 -- 게임 서버: 첫 사람이 도착한 뒤 늦는 사람을 기다리는 최대 시간
local ARRIVAL_UNKNOWN_WAIT = 10 -- 인원 정보가 없을 때
local ARRIVAL_SETTLE = 3 -- 다 모인 뒤 출발까지
local STUDIO_MOVING_SECONDS = 1.5 -- Studio: '이동 중' 화면을 잠깐 보여 준 뒤 시작
local FAIL_MESSAGE = "게임 서버로 이동하지 못했습니다. 다시 준비해 주세요"

local isGameServer = game.PrivateServerId ~= "" and game.PrivateServerOwnerId == 0

Workspace:SetAttribute("GameStarted", false)
Workspace:SetAttribute("ServerRole", if isGameServer then "Game" else "Lobby")

if isGameServer then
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

local request = ReplicatedStorage:WaitForChild("LobbyRequest") :: RemoteEvent
local state = LobbyState.new(COUNTDOWN_SECONDS)
local moving: { [Player]: number } = {} -- 이동 중인 사람 -> 시도 번호
local attempts = 0

local function publish()
	Workspace:SetAttribute("LobbyCountdownEnd", state.deadline)
	for _, player in Players:GetPlayers() do
		player:SetAttribute("LobbyReady", state.members[player] == true)
	end
end

local function failTeleport(player: Player, attempt: number?)
	if player.Parent ~= Players or not moving[player] or (attempt and moving[player] ~= attempt) then
		return
	end
	moving[player] = nil
	player:SetAttribute("LobbyMoving", nil)
	player:SetAttribute("LobbyError", FAIL_MESSAGE)
	LobbyState.join(state, player, Workspace:GetServerTimeNow())
	publish()
end

local function depart(group: { any })
	attempts += 1
	local attempt = attempts
	for _, player in group do
		moving[player] = attempt
		player:SetAttribute("LobbyError", nil)
		player:SetAttribute("LobbyMoving", #group)
	end
	publish()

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

local function onPlayerAdded(player: Player)
	LobbyState.join(state, player, Workspace:GetServerTimeNow())
	publish()
end

Players.PlayerAdded:Connect(onPlayerAdded)
for _, player in Players:GetPlayers() do
	onPlayerAdded(player)
end

Players.PlayerRemoving:Connect(function(player: Player)
	moving[player] = nil
	LobbyState.leave(state, player, Workspace:GetServerTimeNow())
	publish()
end)

request.OnServerEvent:Connect(function(player: Player, action: unknown, value: unknown)
	if Workspace:GetAttribute("GameStarted") == true or moving[player] then
		return
	end
	if action == "ready" and type(value) == "boolean" then
		player:SetAttribute("LobbyError", nil)
		LobbyState.setReady(state, player, value, Workspace:GetServerTimeNow())
		publish()
	elseif action == "now" then
		local group = LobbyState.departNow(state, player)
		if group then
			depart(group)
		end
	end
end)

while Workspace:GetAttribute("GameStarted") ~= true do
	local group = LobbyState.tick(state, Workspace:GetServerTimeNow())
	if group then
		depart(group)
	end
	task.wait(0.2)
end
Workspace:SetAttribute("LobbyCountdownEnd", nil)
