-- GlassTrapManager: 바닥의 유리 조각(태그 "GlassTrap", StationMapGenerator가 역마다 랜덤한 곳에 만든다)을 플레이어가 밟으면
--   * 유리 소리가 나고, 괴물이 그 소리를 듣는다 (NoiseEvent)
--   * 잠깐 느려진다: 캐릭터 속성 SlowMultiplier (속도 적용은 클라이언트 CrouchController)
-- 플레이어만 검사하므로 괴물이 밟으면 아무 일도 없다 (소리도 둔화도 없음).

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local NOISE_EVENT = ReplicatedStorage:WaitForChild("NoiseEvent") :: BindableEvent

local GLASS_TAG = "GlassTrap"
local GLASS_SOUND_ID = "rbxassetid://12222005" -- Roblox 공식 "glassbreak.wav"
local GLASS_SOUND_VOLUME = 0.45
local GLASS_NOISE_RADIUS = 48 -- 유리 밟는 소리 반경 (studs)
local SOUND_COOLDOWN = 2.0 -- 한 사람이 같은 더미에서 다시 소리를 내기까지 (초)

local SLOW_ATTR = "SlowMultiplier"
local SLOW_MULTIPLIER = 0.5 -- 이동 속도 배율
local SLOW_DURATION = 3.0 -- 유리에서 벗어난 뒤에도 느린 시간 (초)

local POLL_INTERVAL = 0.1
local EDGE_MARGIN = 0.5
local MAX_ROOT_HEIGHT = 4.5 -- 루트가 유리보다 이만큼 높으면 밟은 것이 아니다 (점프로 넘기)

local lastCrunch: { [Model]: { part: BasePart, at: number } } = setmetatable({}, { __mode = "k" }) :: any
local standingOn: { [Model]: BasePart } = {}
local slowedUntil: { [Model]: number } = {}

local function findGlassUnder(position: Vector3): BasePart?
	for _, part in ipairs(CollectionService:GetTagged(GLASS_TAG)) do
		if part:IsA("BasePart") and part:IsDescendantOf(Workspace) then
			local offset = part.CFrame:PointToObjectSpace(position)
			if
				math.abs(offset.X) <= part.Size.X / 2 + EDGE_MARGIN
				and math.abs(offset.Z) <= part.Size.Z / 2 + EDGE_MARGIN
				and offset.Y >= 0
				and offset.Y <= MAX_ROOT_HEIGHT
			then
				return part
			end
		end
	end
	return nil
end

local function playCrunch(character: Model, part: BasePart, position: Vector3, now: number)
	-- 경계에서 들락날락할 때만 막는다. 다른 플레이어가 밟으면 바로 소리가 난다.
	local last = lastCrunch[character]
	if last and last.part == part and now - last.at < SOUND_COOLDOWN then
		return
	end
	lastCrunch[character] = { part = part, at = now }

	local sound = part:FindFirstChild("GlassCrunchSound") :: Sound?
	if not sound then
		local created = Instance.new("Sound")
		created.Name = "GlassCrunchSound"
		created.SoundId = GLASS_SOUND_ID
		created.Volume = GLASS_SOUND_VOLUME
		created.RollOffMode = Enum.RollOffMode.Linear
		created.RollOffMinDistance = 8
		created.RollOffMaxDistance = GLASS_NOISE_RADIUS
		created.Parent = part
		sound = created
	end
	local crunch = sound :: Sound
	crunch.PlaybackSpeed = 0.9 + math.random() * 0.2
	crunch:Play()

	NOISE_EVENT:Fire(position, GLASS_NOISE_RADIUS)
end

local function checkCharacter(character: Model, now: number)
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local root = character:FindFirstChild("HumanoidRootPart")
	if not (humanoid and humanoid.Health > 0 and root and root:IsA("BasePart")) then
		return
	end

	local glass = findGlassUnder(root.Position)
	if not glass then
		standingOn[character] = nil
		return
	end

	slowedUntil[character] = now + SLOW_DURATION
	character:SetAttribute(SLOW_ATTR, SLOW_MULTIPLIER)

	-- 새로 밟았을 때만 소리 (가만히 서 있으면 반복하지 않는다)
	if standingOn[character] ~= glass then
		standingOn[character] = glass
		playCrunch(character, glass, root.Position, now)
	end
end

while true do
	task.wait(POLL_INTERVAL)
	local now = os.clock()
	for _, player in ipairs(Players:GetPlayers()) do
		if player.Character then
			checkCharacter(player.Character, now)
		end
	end
	for character, untilTime in pairs(slowedUntil) do
		if now >= untilTime or not character.Parent then
			character:SetAttribute(SLOW_ATTR, nil)
			slowedUntil[character] = nil
			standingOn[character] = nil
		end
	end
end
