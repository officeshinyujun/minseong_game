local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local NOISE_EVENT = ReplicatedStorage:WaitForChild("NoiseEvent") :: BindableEvent

local GLASS_TAG = "GlassTrap"
local GLASS_NOISE_RADIUS = 48 -- 유리 밟는 소리 반경 (studs)
local TRAP_COOLDOWN = 2.0     -- 같은 유리 조각 [Part] 재울림 방지 시간(초)

local cooldownByPart: { [BasePart]: number } = {}
local connectedParts: { [BasePart]: boolean } = {}

local function ensureGlassSound(part: BasePart): Sound
	local existing = part:FindFirstChild("GlassCrunchSound")
	if existing and existing:IsA("Sound") then
		return existing
	end

	local sound = Instance.new("Sound")
	sound.Name = "GlassCrunchSound"
	sound.SoundId = "rbxassetid://0" -- 로블록스 크리에이터 스토어에서 유리 깨지는 소리 ID 입력
	sound.Volume = 1.8
	sound.RollOffMaxDistance = GLASS_NOISE_RADIUS
	sound.Parent = part
	return sound
end

local function getPlayerFromHit(hit: BasePart): Player?
	local model = hit.Parent
	if not model then
		return nil
	end

	local humanoid = model:FindFirstChildOfClass("Humanoid")
	if not humanoid or humanoid.Health <= 0 then
		return nil
	end

	local Players = game:GetService("Players")
	return Players:GetPlayerFromCharacter(model)
end

local function bindGlassPart(part: BasePart)
	if connectedParts[part] then
		return
	end
	connectedParts[part] = true

	local sound = ensureGlassSound(part)

	part.Touched:Connect(function(hit: BasePart)
		local player = getPlayerFromHit(hit)
		if not player then
			return
		end

		local now = os.clock()
		local lastTriggered = cooldownByPart[part]
		if lastTriggered and (now - lastTriggered) < TRAP_COOLDOWN then
			return
		end
		cooldownByPart[part] = now

		-- 1. 유리 밟는 소리 재생
		sound:Play()

		-- 2. 괴물 AI [Script]가 듣는 BindableEvent로 위치와 반경 전달
		local character = player.Character
		local rootPart = character and character:FindFirstChild("HumanoidRootPart")
		local noisePos = (rootPart and rootPart:IsA("BasePart")) and rootPart.Position or part.Position

		NOISE_EVENT:Fire(noisePos, GLASS_NOISE_RADIUS)
	end)

	part.Destroying:Connect(function()
		cooldownByPart[part] = nil
		connectedParts[part] = nil
	end)
end

local function isGlassTrapPart(instance: Instance): boolean
	if not instance:IsA("BasePart") then
		return false
	end
	-- GlassShardServer가 놓는 일회용 함정(ShardTrap)은 여기서 다루지 않는다
	if instance:GetAttribute("PlacedShardTrap") == true or instance.Name == "ShardPiece" or instance.Name == "ShardTrap" then
		return false
	end
	return CollectionService:HasTag(instance, GLASS_TAG) or instance.Name:find("Glass") ~= nil
end

-- 이미 Workspace에 있는 유리 조각 [Part] 연결
for _, desc in ipairs(Workspace:GetDescendants()) do
	if isGlassTrapPart(desc) then
		bindGlassPart(desc :: BasePart)
	end
end

-- 역이 새로 생성될 때 추가되는 유리 조각 [Part] 자동 연결
Workspace.DescendantAdded:Connect(function(desc: Instance)
	if isGlassTrapPart(desc) then
		bindGlassPart(desc :: BasePart)
	end
end)

CollectionService:GetInstanceAddedSignal(GLASS_TAG):Connect(function(instance: Instance)
	if instance:IsA("BasePart") then
		bindGlassPart(instance)
	end
end)