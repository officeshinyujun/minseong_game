-- 자세(서기/앉기/달리기)를 클라이언트로부터 받아 캐릭터 Attribute "Stance"로 복제한다.
-- 다른 플레이어의 StanceAnimator가 이 Attribute를 읽어 자세 애니메이션을 그린다.
-- 이 값은 "연출용"이다. 속도/소음 판정(MonsterBrain)은 계속 실제 속도로 추정한다.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local STANCE_ATTR = "Stance"
local DEFAULT_STANCE = "Stand"

local VALID_STANCES = {
	Stand = true,
	Crouch = true,
	Sprint = true,
}

-- 스팸 방지: 플레이어별 토큰 버킷 (버스트 6회, 초당 4회 회복)
local BUCKET_MAX = 6
local BUCKET_REFILL_PER_SEC = 4

local remotesFolder = ReplicatedStorage:FindFirstChild("Remotes")
if not remotesFolder then
	remotesFolder = Instance.new("Folder")
	remotesFolder.Name = "Remotes"
	remotesFolder.Parent = ReplicatedStorage
end

local stanceRemote = remotesFolder:FindFirstChild("StanceChanged")
if not stanceRemote then
	stanceRemote = Instance.new("RemoteEvent")
	stanceRemote.Name = "StanceChanged"
	stanceRemote.Parent = remotesFolder
end

local buckets: { [Player]: { tokens: number, last: number } } = {}

local function takeToken(player: Player): boolean
	local now = os.clock()
	local bucket = buckets[player]
	if not bucket then
		bucket = { tokens = BUCKET_MAX, last = now }
		buckets[player] = bucket
	end

	bucket.tokens = math.min(BUCKET_MAX, bucket.tokens + (now - bucket.last) * BUCKET_REFILL_PER_SEC)
	bucket.last = now

	if bucket.tokens < 1 then
		return false
	end
	bucket.tokens -= 1
	return true
end

local function bindCharacter(character: Model)
	-- 리스폰/최초 스폰 시 항상 서있는 자세로 시작
	character:SetAttribute(STANCE_ATTR, DEFAULT_STANCE)

	local humanoid = character:WaitForChild("Humanoid", 10)
	if humanoid and humanoid:IsA("Humanoid") then
		humanoid.Died:Connect(function()
			character:SetAttribute(STANCE_ATTR, DEFAULT_STANCE)
		end)
	end
end

local function bindPlayer(player: Player)
	player.CharacterAdded:Connect(bindCharacter)
	if player.Character then
		task.spawn(bindCharacter, player.Character)
	end
end

Players.PlayerAdded:Connect(bindPlayer)
for _, player in ipairs(Players:GetPlayers()) do
	bindPlayer(player)
end

Players.PlayerRemoving:Connect(function(player: Player)
	buckets[player] = nil
end)

stanceRemote.OnServerEvent:Connect(function(player: Player, stance: any)
	if typeof(stance) ~= "string" or not VALID_STANCES[stance] then
		return
	end
	if not takeToken(player) then
		return
	end

	local character = player.Character
	if not character then
		return
	end

	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not humanoid or humanoid.Health <= 0 then
		return
	end

	if character:GetAttribute(STANCE_ATTR) ~= stance then
		character:SetAttribute(STANCE_ATTR, stance)
	end
end)
