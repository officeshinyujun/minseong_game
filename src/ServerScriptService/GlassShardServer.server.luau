-- GlassShardServer: 유리 조각([Tool] ItemType=GlassShard)을 들고 클릭하면 발밑 바닥에 "소음 함정"을 놓는다.
--   * 놓인 함정 위를 플레이어 또는 괴물이 지나가면 딱 한 번 깨지며 큰 유리 소리: NoiseEvent:Fire(위치, 55). 함정은 소모(삭제)된다.
--   * 놓은 사람은 처음 PLACER_GRACE 초 동안, 그리고 한 번 함정에서 벗어나기 전까지는 밟아도 깨지지 않는다 (제자리에 서 있다가 자기 함정이 깨지는 것 방지).
--   * 맵에 박힌 재사용 유리 함정은 GlassTrapManager(태그 "GlassTrap")가 그대로 맡는다. 이 스크립트의 함정은 이름 "ShardTrap" + 속성 PlacedShardTrap.
--   * 감지는 Touched 대신 0.1초 폴링이다: 괴물 파트가 Anchored면 Touched가 발생하지 않기 때문에, 플레이어/괴물 모두 같은 방식으로 거리 검사를 한다.
-- 소리 에셋은 아직 없다: SHATTER_SOUND_ID를 채우면 재생된다 (임의 에셋 ID를 만들어 넣지 말 것).

local CollectionService = game:GetService("CollectionService")
local Debris = game:GetService("Debris")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local ItemFactory = require(script.Parent:WaitForChild("ItemFactory"))
local NOISE_EVENT = ReplicatedStorage:WaitForChild("NoiseEvent") :: BindableEvent

local ITEM_TAG = "Item_GlassShard"
local SHATTER_NOISE_RADIUS = 55
local SHATTER_SOUND_ID = "" -- TODO(에셋): 유리 깨지는 소리 rbxassetid 입력. 비어 있으면 소리 없이 소음 이벤트만 발생.
local SHATTER_SOUND_VOLUME = 2.0

local USE_COOLDOWN = 0.6
local PLACE_RAY_UP = 1.5
local PLACE_RAY_DOWN = 8
local PLACER_GRACE = 1.5
local PLAYER_TRIGGER_RADIUS = 2.4 -- 수평 거리(studs)
local MONSTER_TRIGGER_RADIUS = 3.2
local TRIGGER_HEIGHT = 4.0 -- 함정 기준 +-높이
local POLL_INTERVAL = 0.1
local MAX_ACTIVE_TRAPS = 14
local MONSTER_NAMES: { [string]: boolean } = { BlindMonster = true, Monster = true }
local MONSTER_SCAN_INTERVAL = 1.0

type Trap = {
	part: BasePart,
	placedBy: number,
	placedAt: number,
	placerLeft: boolean, -- 놓은 사람이 한 번 함정 반경 밖으로 나갔는가 (그 전에는 놓은 사람이 밟아도 안 깨진다)
	used: boolean,
}

local traps: { Trap } = {}
local hooked: { [Tool]: boolean } = {}
local lastUse: { [Tool]: number } = {}
local trapFolder: Folder? = nil
local monsterRoots: { BasePart } = {}
local lastMonsterScan = 0

local function getTrapFolder(): Folder
	if trapFolder and trapFolder.Parent then
		return trapFolder
	end
	local folder = Instance.new("Folder")
	folder.Name = "PlacedShardTraps"
	folder.Parent = Workspace
	trapFolder = folder
	return folder
end

local function rootOfModel(model: Model): BasePart?
	if model.PrimaryPart then
		return model.PrimaryPart
	end
	local hrp = model:FindFirstChild("HumanoidRootPart")
	if hrp and hrp:IsA("BasePart") then
		return hrp
	end
	return model:FindFirstChildWhichIsA("BasePart")
end

local function refreshMonsters()
	table.clear(monsterRoots)
	for _, desc in ipairs(Workspace:GetDescendants()) do
		if desc:IsA("Model") and MONSTER_NAMES[desc.Name] then
			local root = rootOfModel(desc)
			if root then
				table.insert(monsterRoots, root)
			end
		end
	end
	lastMonsterScan = os.clock()
end

local function emitBurst(pos: Vector3)
	local burst = Instance.new("Part")
	burst.Name = "ShardBurst"
	burst.Size = Vector3.new(0.5, 0.5, 0.5)
	burst.Transparency = 1
	burst.Anchored = true
	burst.CanCollide = false
	burst.CanQuery = false
	burst.CanTouch = false
	burst.CFrame = CFrame.new(pos + Vector3.new(0, 0.3, 0))
	burst.Parent = getTrapFolder()

	local emitter = Instance.new("ParticleEmitter")
	emitter.Rate = 0
	emitter.Lifetime = NumberRange.new(0.5, 1.0)
	emitter.Speed = NumberRange.new(8, 15)
	emitter.SpreadAngle = Vector2.new(70, 70)
	emitter.Acceleration = Vector3.new(0, -35, 0)
	emitter.Size = NumberSequence.new(0.35, 0.05)
	emitter.Transparency = NumberSequence.new(0.1, 1)
	emitter.Color = ColorSequence.new(Color3.fromRGB(215, 235, 245))
	emitter.LightEmission = 0.4
	emitter.Parent = burst
	emitter:Emit(18)

	if SHATTER_SOUND_ID ~= "" then
		local sound = Instance.new("Sound")
		sound.Name = "ShatterSound"
		sound.SoundId = SHATTER_SOUND_ID
		sound.Volume = SHATTER_SOUND_VOLUME
		sound.RollOffMode = Enum.RollOffMode.Linear
		sound.RollOffMinDistance = 10
		sound.RollOffMaxDistance = SHATTER_NOISE_RADIUS
		sound.Parent = burst
		sound:Play()
	end

	Debris:AddItem(burst, 2)
end

local function shatter(trap: Trap)
	if trap.used then
		return
	end
	trap.used = true
	local pos = trap.part.Position
	emitBurst(pos)
	NOISE_EVENT:Fire(pos, SHATTER_NOISE_RADIUS)
	trap.part:Destroy()
end

local function addTrap(player: Player, floorPos: Vector3)
	-- 개수 제한: 가장 오래된 함정을 지운다
	while #traps >= MAX_ACTIVE_TRAPS do
		local oldest = table.remove(traps, 1)
		if oldest and oldest.part.Parent then
			oldest.part:Destroy()
		end
	end

	local part = Instance.new("Part")
	part.Name = "ShardTrap" -- 이름에 "Glass"를 넣지 않는다 (GlassTrapManager가 재사용 함정으로 오인함)
	part.Size = Vector3.new(2.4, 0.2, 2.4)
	part.Color = Color3.fromRGB(205, 228, 236)
	part.Material = Enum.Material.Glass
	part.Transparency = 0.55
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CFrame = CFrame.new(floorPos + Vector3.new(0, 0.12, 0)) * CFrame.Angles(0, math.random() * math.pi * 2, 0)
	part:SetAttribute("PlacedShardTrap", true)
	part:SetAttribute("PlacedBy", player.UserId)

	-- 눈에 띄는 작은 파편 몇 개 (장식)
	for i = 1, 4 do
		local shard = Instance.new("WedgePart")
		shard.Name = "ShardPiece"
		shard.Size = Vector3.new(0.12, 0.5 + math.random() * 0.4, 0.5 + math.random() * 0.3)
		shard.Color = Color3.fromRGB(215, 236, 244)
		shard.Material = Enum.Material.Glass
		shard.Transparency = 0.35
		shard.Anchored = true
		shard.CanCollide = false
		shard.CanQuery = false
		shard.CFrame = part.CFrame
			* CFrame.new((math.random() - 0.5) * 1.6, 0.15, (math.random() - 0.5) * 1.6)
			* CFrame.Angles(math.rad(70 + i * 10), math.random() * math.pi * 2, math.rad(math.random(-25, 25)))
		shard.Parent = part
	end

	part.Parent = getTrapFolder()
	table.insert(traps, { part = part, placedBy = player.UserId, placedAt = os.clock(), placerLeft = false, used = false })
end

local function consumeOne(tool: Tool, humanoid: Humanoid)
	local qty = ItemFactory.getQuantity(tool)
	if qty > 1 then
		tool:SetAttribute("Quantity", qty - 1)
	else
		humanoid:UnequipTools()
		tool:Destroy()
	end
end

local function onActivated(tool: Tool)
	local character = tool.Parent
	if not (character and character:IsA("Model")) then
		return
	end
	local player = Players:GetPlayerFromCharacter(character)
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local root = character:FindFirstChild("HumanoidRootPart")
	if not (player and humanoid and humanoid.Health > 0 and root and root:IsA("BasePart")) then
		return
	end

	local now = os.clock()
	if now - (lastUse[tool] or 0) < USE_COOLDOWN then
		return
	end
	lastUse[tool] = now

	-- 발밑 바닥 찾기 (자기 캐릭터와 놓인 함정/아이템은 무시, 충돌 없는 파트는 통과)
	local filter: { Instance } = { character, getTrapFolder(), ItemFactory.getSpawnFolder() }
	local origin = root.Position + Vector3.new(0, PLACE_RAY_UP, 0)
	local floorHit: RaycastResult? = nil
	for _ = 1, 5 do
		local params = RaycastParams.new()
		params.FilterType = Enum.RaycastFilterType.Exclude
		params.FilterDescendantsInstances = filter
		local result = Workspace:Raycast(origin, Vector3.new(0, -(PLACE_RAY_UP + PLACE_RAY_DOWN), 0), params)
		if not result then
			break
		end
		if result.Instance.CanCollide then
			floorHit = result
			break
		end
		table.insert(filter, result.Instance)
	end
	if not floorHit or floorHit.Normal.Y < 0.5 then
		return -- 바닥이 없으면(공중 등) 소모하지 않는다
	end

	addTrap(player, floorHit.Position)
	consumeOne(tool, humanoid)
end

local function hookTool(tool: Instance)
	if not tool:IsA("Tool") or hooked[tool] then
		return
	end
	hooked[tool] = true
	tool.Activated:Connect(function()
		onActivated(tool)
	end)
	tool.Destroying:Connect(function()
		hooked[tool] = nil
		lastUse[tool] = nil
	end)
end

for _, tool in ipairs(CollectionService:GetTagged(ITEM_TAG)) do
	hookTool(tool)
end
CollectionService:GetInstanceAddedSignal(ITEM_TAG):Connect(hookTool)

-- ───────── 폴링: 누가 함정 위에 있나 ─────────

local function horizontalDistance(a: Vector3, b: Vector3): number
	return Vector3.new(a.X - b.X, 0, a.Z - b.Z).Magnitude
end

local function isTriggeredBy(trap: Trap, now: number): boolean
	local pos = trap.part.Position

	for _, player in ipairs(Players:GetPlayers()) do
		local character = player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		local root = character and character:FindFirstChild("HumanoidRootPart")
		if humanoid and humanoid.Health > 0 and root and root:IsA("BasePart") then
			local dist = horizontalDistance(root.Position, pos)
			local inside = dist <= PLAYER_TRIGGER_RADIUS and math.abs(root.Position.Y - pos.Y) <= TRIGGER_HEIGHT
			local skip = false
			if player.UserId == trap.placedBy then
				if not inside then
					trap.placerLeft = true
				end
				skip = (now - trap.placedAt) < PLACER_GRACE or not trap.placerLeft
			end
			if inside and not skip then
				return true
			end
		end
	end

	for _, root in ipairs(monsterRoots) do
		if
			root.Parent
			and horizontalDistance(root.Position, pos) <= MONSTER_TRIGGER_RADIUS
			and math.abs(root.Position.Y - pos.Y) <= TRIGGER_HEIGHT + 2
		then
			return true
		end
	end
	return false
end

task.spawn(function()
	while true do
		task.wait(POLL_INTERVAL)
		if #traps > 0 then
			local now = os.clock()
			if now - lastMonsterScan > MONSTER_SCAN_INTERVAL then
				refreshMonsters()
			end
			for i = #traps, 1, -1 do
				local trap = traps[i]
				if trap.used or not trap.part.Parent then
					table.remove(traps, i)
				elseif isTriggeredBy(trap, now) then
					table.remove(traps, i)
					shatter(trap)
				end
			end
		end
	end
end)
