local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local MONSTER = Workspace:WaitForChild("BlindMonster") :: Model
local MONSTER_ROOT = MONSTER:WaitForChild("HumanoidRootPart") :: BasePart
local JUMPSCARE_EVENT = ReplicatedStorage:WaitForChild("JumpscareEvent") :: RemoteEvent

local CATCH_COOLDOWN = 3.0       -- 같은 플레이어 중복 포획 방지 시간(초)
local JUMPSCARE_DURATION = 1.05  -- 연출 재생 후 사망 처리까지 대기 시간(초)

local catchingPlayers: { [Player]: boolean } = {}

local function handleCatch(player: Player)
	if catchingPlayers[player] then
		return
	end

	local character = player.Character
	if not character then
		return
	end

	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local rootPart = character:FindFirstChild("HumanoidRootPart")
	if not humanoid or not rootPart or not rootPart:IsA("BasePart") or humanoid.Health <= 0 then
		return
	end

	catchingPlayers[player] = true

	-- 잡히는 동안 이동·제어 일시 제한
	humanoid.WalkSpeed = 0
	humanoid.JumpPower = 0
	rootPart.Anchored = true

	-- 해당 플레이어 화면에만 점프스케어 재생
	JUMPSCARE_EVENT:FireClient(player, JUMPSCARE_DURATION)

	task.delay(JUMPSCARE_DURATION, function()
		if character.Parent and humanoid.Health > 0 then
			rootPart.Anchored = false
			humanoid.Health = 0
		end

		task.delay(CATCH_COOLDOWN, function()
			catchingPlayers[player] = nil
		end)
	end)
end

MONSTER_ROOT.Touched:Connect(function(hit: BasePart)
	local characterModel = hit.Parent
	if not characterModel then
		return
	end

	local player = Players:GetPlayerFromCharacter(characterModel)
	if not player then
		return
	end

	handleCatch(player)
end)

Players.PlayerRemoving:Connect(function(player: Player)
	catchingPlayers[player] = nil
end)