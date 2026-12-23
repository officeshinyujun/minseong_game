local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local RESPAWN_REQUEST = ReplicatedStorage:WaitForChild("RespawnRequest") :: RemoteEvent

local RESPAWN_COOLDOWN = 2.0
local lastRequestByPlayer: { [Player]: number } = {}

local function isPlayerDead(player: Player): boolean
	local character = player.Character
	if not character then
		return true
	end

	local humanoid = character:FindFirstChildOfClass("Humanoid")
	return not humanoid or humanoid.Health <= 0
end

RESPAWN_REQUEST.OnServerEvent:Connect(function(player: Player)
	local now = os.clock()
	local lastTime = lastRequestByPlayer[player]
	if lastTime and (now - lastTime) < RESPAWN_COOLDOWN then
		return
	end

	-- 인당 목숨 하나: 탈락한 플레이어는 다시 생성되지 않는다 (GameOverRespawnServer가 표시)
	if player:GetAttribute("Eliminated") == true then
		return
	end

	-- 살아 있는 상태에서의 무단 리스폰 요청은 무시 (필요 시 로비 복귀용으로 확장 가능)
	if not isPlayerDead(player) then
		return
	end

	lastRequestByPlayer[player] = now
	player:LoadCharacter()
end)

Players.PlayerRemoving:Connect(function(player: Player)
	lastRequestByPlayer[player] = nil
end)