-- FlashbangServer: 섬광탄(Flashbang) 도구의 "행동"만 담당한다. (도구 생성/스폰은 루트 담당 워커 몫)
--
-- 동작
--   * Tool(Name "Flashbang" 또는 태그 Item_Flashbang)이 Activated 되면 Handle 복제본을 던진다.
--     (CoinConsumeServer 와 같은 패턴: 쿨다운, Quantity 스택이면 1 감소, 아니면 Tool 삭제)
--   * FUSE_TIME(≈1.5초) 후 현재 위치에서 폭발:
--       1) FLASH_RADIUS 이내 + 시야(LOS)가 있는 모든 플레이어(던진 본인 포함)에게
--          Remotes/FlashbangFlash 를 FireClient -> 클라이언트가 약 1초 하얀 화면
--       2) 괴물이 MONSTER_STUN_RADIUS 이내 + LOS 가 있으면 모델 속성 StunnedUntil 설정
--          (가까우면 5초 -> 먼 가장자리 2초). 벽에 막히면 효과 없음.
--       3) NoiseEvent(폭발위치, NOISE_RADIUS) 발사. 주의: 스턴 중인 괴물은 브레인이 소음 큐를 비우므로
--          스턴이 끝난 뒤 폭발 위치가 아니라 "자기가 서 있던 곳"을 조사한다.
--          이 소음은 스턴 중이 아닌 괴물(범위 밖에서 스턴을 못 받은 경우 등)과 다른 상태의 괴물에게만 경고로 작용한다.
--   * 시각 효과: 순간 PointLight + 네온 구체 + 파티클. 사운드는 FLASH_SOUND_ID(기본 빈 값, 에셋 id 임의 생성 금지).

local CollectionService = game:GetService("CollectionService")
local Debris = game:GetService("Debris")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

---------------------------------------------------------------------------
-- 튜닝 값
---------------------------------------------------------------------------
local TOOL_NAME = "Flashbang"
local ITEM_TAG = "Item_Flashbang"
local MONSTER_MODEL_NAME = "BlindMonster"

local THROW_COOLDOWN = 0.8
local THROW_FORWARD_SPEED = 42
local THROW_UP_SPEED = 14
local FUSE_TIME = 1.5 -- 던진 뒤 폭발까지

local FLASH_RADIUS = 45 -- 플레이어 실명 반경
local MONSTER_STUN_RADIUS = 40 -- 괴물 스턴 반경
local STUN_MAX = 5 -- 가까울 때(초)
local STUN_MIN = 2 -- 반경 끝에서(초)
local NOISE_RADIUS = 30 -- 폭발 소음 (스턴 이후 조사용)

local FLASH_SOUND_ID = "" -- 폭발음 (비워 두면 재생 안 함)
local FLASH_SOUND_VOLUME = 1.0
local EXPLOSION_LIGHT_RANGE = 70
local EXPLOSION_LIGHT_BRIGHTNESS = 14

---------------------------------------------------------------------------
-- 리모트 (get-or-create)
---------------------------------------------------------------------------
local remotesFolder = ReplicatedStorage:FindFirstChild("Remotes")
if not remotesFolder then
	remotesFolder = Instance.new("Folder")
	remotesFolder.Name = "Remotes"
	remotesFolder.Parent = ReplicatedStorage
end

local flashRemote = remotesFolder:FindFirstChild("FlashbangFlash") :: RemoteEvent?
if not flashRemote then
	flashRemote = Instance.new("RemoteEvent")
	flashRemote.Name = "FlashbangFlash"
	flashRemote.Parent = remotesFolder
end

local NOISE_EVENT = ReplicatedStorage:WaitForChild("NoiseEvent") :: BindableEvent

---------------------------------------------------------------------------
-- 유틸
---------------------------------------------------------------------------
local function getMonsterModels(): { Model }
	local list = {}
	for _, desc in ipairs(Workspace:GetDescendants()) do
		if desc:IsA("Model") and desc.Name == MONSTER_MODEL_NAME then
			table.insert(list, desc)
		end
	end
	return list
end

local function getModelRoot(model: Model): BasePart?
	if model.PrimaryPart then
		return model.PrimaryPart
	end
	local hrp = model:FindFirstChild("HumanoidRootPart")
	if hrp and hrp:IsA("BasePart") then
		return hrp
	end
	return model:FindFirstChildWhichIsA("BasePart", true)
end

-- 모든 캐릭터/괴물/던진 파트는 제외하고 "월드"만 시야를 막는다.
local function makeLosParams(extraIgnore: { Instance }): RaycastParams
	local ignore: { Instance } = {}
	for _, p in ipairs(Players:GetPlayers()) do
		if p.Character then
			table.insert(ignore, p.Character)
		end
	end
	for _, m in ipairs(getMonsterModels()) do
		table.insert(ignore, m)
	end
	for _, inst in ipairs(extraIgnore) do
		table.insert(ignore, inst)
	end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = ignore
	params.RespectCanCollide = true -- 충돌 없는 장식 파트는 시야를 막지 않음
	return params
end

local function hasLineOfSight(origin: Vector3, target: Vector3, params: RaycastParams): boolean
	local result = Workspace:Raycast(origin, target - origin, params)
	return result == nil
end

---------------------------------------------------------------------------
-- 폭발 시각 효과
---------------------------------------------------------------------------
local function playExplosionEffects(pos: Vector3)
	local holder = Instance.new("Part")
	holder.Name = "FlashbangFX"
	holder.Anchored = true
	holder.CanCollide = false
	holder.CanQuery = false
	holder.CanTouch = false
	holder.Transparency = 1
	holder.Size = Vector3.new(1, 1, 1)
	holder.Position = pos
	holder.Parent = Workspace

	local light = Instance.new("PointLight")
	light.Color = Color3.fromRGB(255, 255, 255)
	light.Brightness = EXPLOSION_LIGHT_BRIGHTNESS
	light.Range = EXPLOSION_LIGHT_RANGE
	light.Shadows = false
	light.Parent = holder
	TweenService:Create(light, TweenInfo.new(0.6, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Brightness = 0,
		Range = 8,
	}):Play()

	local flashPart = Instance.new("Part")
	flashPart.Name = "FlashbangBurst"
	flashPart.Shape = Enum.PartType.Ball
	flashPart.Material = Enum.Material.Neon
	flashPart.Color = Color3.fromRGB(255, 255, 255)
	flashPart.Anchored = true
	flashPart.CanCollide = false
	flashPart.CanQuery = false
	flashPart.CanTouch = false
	flashPart.CastShadow = false
	flashPart.Size = Vector3.new(2, 2, 2)
	flashPart.Position = pos
	flashPart.Parent = Workspace
	TweenService:Create(flashPart, TweenInfo.new(0.35, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Size = Vector3.new(14, 14, 14),
		Transparency = 1,
	}):Play()
	Debris:AddItem(flashPart, 0.5)

	local emitter = Instance.new("ParticleEmitter")
	emitter.Enabled = false
	emitter.Color = ColorSequence.new(Color3.fromRGB(255, 255, 255))
	emitter.LightEmission = 1
	emitter.Lifetime = NumberRange.new(0.3, 0.7)
	emitter.Speed = NumberRange.new(20, 40)
	emitter.SpreadAngle = Vector2.new(180, 180)
	emitter.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1.6),
		NumberSequenceKeypoint.new(1, 0),
	})
	emitter.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0),
		NumberSequenceKeypoint.new(1, 1),
	})
	emitter.Parent = holder
	emitter:Emit(30)

	if FLASH_SOUND_ID ~= "" then
		local sound = Instance.new("Sound")
		sound.SoundId = FLASH_SOUND_ID
		sound.Volume = FLASH_SOUND_VOLUME
		sound.RollOffMode = Enum.RollOffMode.Linear
		sound.RollOffMinDistance = 20
		sound.RollOffMaxDistance = 140
		sound.Parent = holder
		sound:Play()
	end

	Debris:AddItem(holder, 3)
end

---------------------------------------------------------------------------
-- 폭발 처리
---------------------------------------------------------------------------
local function explode(pos: Vector3, thrownPart: BasePart?)
	playExplosionEffects(pos)

	local extraIgnore: { Instance } = {}
	if thrownPart then
		table.insert(extraIgnore, thrownPart)
	end
	local params = makeLosParams(extraIgnore)
	local origin = pos + Vector3.new(0, 1, 0)

	-- 1) 플레이어 실명 (던진 본인 포함)
	for _, player in ipairs(Players:GetPlayers()) do
		local character = player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		local head = character and character:FindFirstChild("Head")
		if not (character and humanoid and humanoid.Health > 0 and head and head:IsA("BasePart")) then
			continue
		end

		local dist = (head.Position - pos).Magnitude
		if dist > FLASH_RADIUS then
			continue
		end

		local visible = hasLineOfSight(origin, head.Position, params)
		if not visible then
			local root = character:FindFirstChild("HumanoidRootPart")
			if root and root:IsA("BasePart") then
				visible = hasLineOfSight(origin, root.Position, params)
			end
		end
		if not visible then
			continue
		end

		-- 가까울수록 강하게 (1.0 -> 0.85)
		local strength = 1 - 0.15 * math.clamp(dist / FLASH_RADIUS, 0, 1)
		flashRemote:FireClient(player, strength)
	end

	-- 2) 괴물 스턴
	local now = Workspace:GetServerTimeNow()
	for _, monster in ipairs(getMonsterModels()) do
		local root = getModelRoot(monster)
		if not root then
			continue
		end
		local dist = (root.Position - pos).Magnitude
		if dist > MONSTER_STUN_RADIUS then
			continue
		end

		local visible = hasLineOfSight(origin, root.Position, params)
		if not visible then
			visible = hasLineOfSight(origin, root.Position + Vector3.new(0, 2, 0), params)
		end
		if not visible then
			continue -- 벽에 막힘
		end

		local alpha = math.clamp(dist / MONSTER_STUN_RADIUS, 0, 1)
		local duration = math.clamp(STUN_MAX + (STUN_MIN - STUN_MAX) * alpha, STUN_MIN, STUN_MAX)
		local newUntil = now + duration
		local existing = monster:GetAttribute("StunnedUntil")
		if typeof(existing) == "number" and existing > newUntil then
			newUntil = existing -- 더 긴 스턴을 줄이지 않는다
		end
		monster:SetAttribute("StunnedUntil", newUntil)
	end

	-- 3) 폭발 소음 (스턴 중인 괴물은 브레인이 무시/비움 -> 비스턴 괴물과 다른 상태 경고용)
	NOISE_EVENT:Fire(pos, NOISE_RADIUS)
end

---------------------------------------------------------------------------
-- 던지기
---------------------------------------------------------------------------
local function launchFlashbang(character: Model, rootPart: BasePart, tool: Tool)
	local sourceHandle = tool:FindFirstChild("Handle")
	local thrown: BasePart

	if sourceHandle and sourceHandle:IsA("BasePart") then
		thrown = sourceHandle:Clone()
		for _, child in ipairs(thrown:GetDescendants()) do
			if
				child:IsA("Script")
				or child:IsA("LocalScript")
				or child:IsA("ProximityPrompt")
				or child:IsA("WeldConstraint")
				or child:IsA("JointInstance")
			then
				child:Destroy()
			end
		end
	else
		thrown = Instance.new("Part")
		thrown.Shape = Enum.PartType.Cylinder
		thrown.Size = Vector3.new(1.2, 0.6, 0.6)
		thrown.Color = Color3.fromRGB(70, 70, 75)
		thrown.Material = Enum.Material.Metal
	end

	thrown.Name = "ThrownFlashbang"
	thrown.Transparency = 0
	thrown.LocalTransparencyModifier = 0
	thrown.Anchored = false
	thrown.CanCollide = true
	thrown.Massless = false

	local lookDir = rootPart.CFrame.LookVector
	local spawnPos = rootPart.Position + Vector3.new(0, 1.5, 0) + lookDir * 2.0
	thrown.CFrame = CFrame.new(spawnPos)
	thrown.Parent = Workspace

	pcall(function()
		thrown:SetNetworkOwner(nil)
	end)

	thrown.AssemblyLinearVelocity = lookDir * THROW_FORWARD_SPEED + Vector3.new(0, THROW_UP_SPEED, 0)
	thrown.AssemblyAngularVelocity = Vector3.new(10, 4, 14)

	-- 파트가 먼저 사라지는 경우를 대비해 마지막 위치를 기억
	local lastPos = spawnPos
	local hbConn: RBXScriptConnection? = nil
	hbConn = game:GetService("RunService").Heartbeat:Connect(function()
		if thrown.Parent then
			lastPos = thrown.Position
		elseif hbConn then
			hbConn:Disconnect()
			hbConn = nil
		end
	end)

	Debris:AddItem(thrown, FUSE_TIME + 1)

	task.delay(FUSE_TIME, function()
		if hbConn then
			hbConn:Disconnect()
			hbConn = nil
		end
		local pos = thrown.Parent and thrown.Position or lastPos
		explode(pos, thrown)
		if thrown.Parent then
			thrown:Destroy()
		end
	end)
end

local throwCooldown: { [Tool]: boolean } = setmetatable({}, { __mode = "k" }) :: any

local function onActivated(tool: Tool)
	if throwCooldown[tool] then
		return
	end

	local character = tool.Parent
	if not (character and character:IsA("Model")) then
		return
	end
	local player = Players:GetPlayerFromCharacter(character)
	if not player then
		return
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local rootPart = character:FindFirstChild("HumanoidRootPart")
	if not (humanoid and humanoid.Health > 0 and rootPart and rootPart:IsA("BasePart")) then
		return
	end

	throwCooldown[tool] = true
	launchFlashbang(character, rootPart, tool)

	local qty = tool:GetAttribute("Quantity")
	if typeof(qty) == "number" and qty > 1 then
		tool:SetAttribute("Quantity", qty - 1)
		task.delay(THROW_COOLDOWN, function()
			throwCooldown[tool] = nil
		end)
		return
	end

	humanoid:UnequipTools()
	tool:Destroy()
end

---------------------------------------------------------------------------
-- 도구 감지 (태그 + 이름 폴백)
---------------------------------------------------------------------------
local hooked: { [Instance]: boolean } = setmetatable({}, { __mode = "k" }) :: any

local function hookTool(inst: Instance)
	if not inst:IsA("Tool") or hooked[inst] then
		return
	end
	hooked[inst] = true
	inst.Activated:Connect(function()
		onActivated(inst)
	end)
end

local function maybeHook(inst: Instance)
	if inst:IsA("Tool") and (inst.Name == TOOL_NAME or CollectionService:HasTag(inst, ITEM_TAG)) then
		hookTool(inst)
	end
end

for _, inst in ipairs(CollectionService:GetTagged(ITEM_TAG)) do
	hookTool(inst)
end
CollectionService:GetInstanceAddedSignal(ITEM_TAG):Connect(hookTool)

-- 태그가 늦게 붙거나 없는 경우: 플레이어(Backpack) / 캐릭터 안의 Tool 을 이름으로도 감지
local function watchPlayer(player: Player)
	for _, d in ipairs(player:GetDescendants()) do
		maybeHook(d)
	end
	player.DescendantAdded:Connect(maybeHook)

	local function watchCharacter(character: Model)
		for _, d in ipairs(character:GetDescendants()) do
			maybeHook(d)
		end
		character.DescendantAdded:Connect(maybeHook)
	end
	if player.Character then
		watchCharacter(player.Character)
	end
	player.CharacterAdded:Connect(watchCharacter)
end

for _, player in ipairs(Players:GetPlayers()) do
	task.spawn(watchPlayer, player)
end
Players.PlayerAdded:Connect(watchPlayer)
