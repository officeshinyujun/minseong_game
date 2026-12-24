local Debris = game:GetService("Debris")
local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")

local COIN_TOOL_NAME = "Coin"
local USE_COOLDOWN = 0.4

local THROW_FORWARD_SPEED = 38
local THROW_UP_SPEED = 12
local THROW_LIFETIME = 4.0

local FALLBACK_DROP_SOUND_ID = ""
local DROP_SOUND_VOLUME = 1.0
local DROP_ROLLOFF_MIN = 8
local DROP_ROLLOFF_MAX = 80

local MONSTER_MODEL_NAME = "BlindMonster"
local COIN_NOISE_RADIUS = 60 -- 동전 소음 반경 (예전 테스트 값 120에서 정식 값으로 조정)
local COIN_NOISE_DURATION = 6.0

local consumingTools: { [Tool]: boolean } = {}

local function isMonsterModel(inst: Instance): boolean
	if not inst:IsA("Model") then
		return false
	end
	if inst.Name == MONSTER_MODEL_NAME then
		return true
	end
	return string.find(string.lower(inst.Name), "BlindMonster") ~= nil
end

local function getMonsterRoot(model: Model): BasePart?
	if model.PrimaryPart and model.PrimaryPart:IsA("BasePart") then
		return model.PrimaryPart
	end
	local hrp = model:FindFirstChild("HumanoidRootPart")
	if hrp and hrp:IsA("BasePart") then
		return hrp
	end
	return model:FindFirstChildWhichIsA("BasePart")
end

local function lureNearbyMonsters(noisePos: Vector3)
	local expireAt = Workspace:GetServerTimeNow() + COIN_NOISE_DURATION

	for _, desc in ipairs(Workspace:GetDescendants()) do
		if not isMonsterModel(desc) then
			continue
		end
		local model = desc :: Model
		if model:GetAttribute("Alerted") == true then
			continue
		end

		local root = getMonsterRoot(model)
		if not root then
			continue
		end

		if (root.Position - noisePos).Magnitude <= COIN_NOISE_RADIUS then
			model:SetAttribute("NoisePos", noisePos)
			model:SetAttribute("NoiseExpireAt", expireAt)
			model:SetAttribute("NoiseId", (model:GetAttribute("NoiseId") or 0) + 1)
		end
	end
end

local function playDropSoundAt(part: BasePart, sourceHandle: BasePart?)
	local sound: Sound? = nil
	local existing = part:FindFirstChild("DropSound") or (sourceHandle and sourceHandle:FindFirstChild("DropSound"))
	if existing and existing:IsA("Sound") then
		sound = existing:Clone()
		sound.Parent = part
	elseif FALLBACK_DROP_SOUND_ID ~= "" then
		local created = Instance.new("Sound")
		created.Name = "DropSound"
		created.SoundId = FALLBACK_DROP_SOUND_ID
		created.Parent = part
		sound = created
	end

	if not sound then
		return
	end

	sound.Volume = DROP_SOUND_VOLUME
	sound.RollOffMode = Enum.RollOffMode.Linear
	sound.RollOffMinDistance = DROP_ROLLOFF_MIN
	sound.RollOffMaxDistance = DROP_ROLLOFF_MAX
	sound.Looped = false
	sound:Play()
end

local function spawnThrownCoinVisual(player: Player, tool: Tool)
	local character = player.Character
	local rootPart = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not rootPart then
		return
	end

	local sourceHandle = tool:FindFirstChild("Handle") :: BasePart?
	local thrownCoin: BasePart

	if sourceHandle and sourceHandle:IsA("BasePart") then
		thrownCoin = sourceHandle:Clone()
		for _, child in ipairs(thrownCoin:GetDescendants()) do
			if child:IsA("Script") or child:IsA("LocalScript") or child:IsA("ProximityPrompt") or child:IsA("WeldConstraint") or child:IsA("JointInstance") then
				child:Destroy()
			end
		end
	else
		thrownCoin = Instance.new("Part")
		thrownCoin.Shape = Enum.PartType.Cylinder
		thrownCoin.Size = Vector3.new(0.15, 0.7, 0.7)
		thrownCoin.Color = Color3.fromRGB(255, 210, 60)
		thrownCoin.Material = Enum.Material.Metal
	end

	thrownCoin.Name = "ThrownCoinVisual"
	thrownCoin.Transparency = 0
	thrownCoin.LocalTransparencyModifier = 0
	thrownCoin.Anchored = false
	thrownCoin.CanCollide = true
	thrownCoin.Massless = false
	thrownCoin.CanTouch = true
	thrownCoin.CanQuery = true -- 아이템 Handle은 CanQuery=false 로 만들어지므로 던진 동전만 켠다

	local lookDir = rootPart.CFrame.LookVector
	local spawnPos = rootPart.Position + Vector3.new(0, 1.5, 0) + lookDir * 2.0
	thrownCoin.CFrame = CFrame.new(spawnPos) * CFrame.Angles(0, 0, math.rad(90))
	thrownCoin.Parent = Workspace

	pcall(function()
		thrownCoin:SetNetworkOwner(nil)
	end)

	local spawnedAt = os.clock()
	local hitTriggered = false
	local touchedConn: RBXScriptConnection? = nil

	local function triggerNoise(pos: Vector3)
		if hitTriggered then
			return
		end
		hitTriggered = true
		if touchedConn then
			touchedConn:Disconnect()
			touchedConn = nil
		end
		playDropSoundAt(thrownCoin, sourceHandle)
		lureNearbyMonsters(pos)
	end

	touchedConn = thrownCoin.Touched:Connect(function(hit: BasePart)
		if hitTriggered or (os.clock() - spawnedAt) < 0.15 then
			return
		end
		if hit:IsDescendantOf(character) or hit.Name == "ThrownCoinVisual" then
			return
		end
		local hitModel = hit:FindFirstAncestorOfClass("Model")
		if hitModel and isMonsterModel(hitModel) then
			return
		end
		triggerNoise(thrownCoin.Position)
	end)

	thrownCoin.AssemblyLinearVelocity = lookDir * THROW_FORWARD_SPEED + Vector3.new(0, THROW_UP_SPEED, 0)
	thrownCoin.AssemblyAngularVelocity = Vector3.new(12, 6, 18)

	-- Touched 누락 대비 폴백
	task.delay(1.1, function()
		if not hitTriggered and thrownCoin.Parent then
			triggerNoise(thrownCoin.Position)
		end
	end)

	Debris:AddItem(thrownCoin, THROW_LIFETIME)
end

local function consumeCoin(player: Player, tool: Tool)
	if consumingTools[tool] then
		return
	end

	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not (character and humanoid and humanoid.Health > 0) then
		return
	end

	if tool.Parent ~= character then
		return
	end

	consumingTools[tool] = true
	spawnThrownCoinVisual(player, tool)

	local qtyAttr = tool:GetAttribute("Quantity")
	if typeof(qtyAttr) == "number" and qtyAttr > 1 then
		tool:SetAttribute("Quantity", qtyAttr - 1)
		task.delay(USE_COOLDOWN, function()
			consumingTools[tool] = nil
		end)
		return
	end

	humanoid:UnequipTools()
	tool:Destroy()
	consumingTools[tool] = nil
end

local function hookCoinTool(tool: Tool)
	if not tool:IsA("Tool") or tool.Name ~= COIN_TOOL_NAME then
		return
	end
	if tool:GetAttribute("CoinConsumeHooked") == true then
		return
	end
	tool:SetAttribute("CoinConsumeHooked", true)

	tool.Activated:Connect(function()
		local character = tool.Parent
		if not (character and character:IsA("Model")) then
			return
		end
		local player = Players:GetPlayerFromCharacter(character)
		if not player then
			return
		end
		consumeCoin(player, tool)
	end)
end

for _, desc in ipairs(Workspace:GetDescendants()) do
	if desc:IsA("Tool") and desc.Name == COIN_TOOL_NAME then
		hookCoinTool(desc)
	end
end

Workspace.DescendantAdded:Connect(function(desc)
	if desc:IsA("Tool") and desc.Name == COIN_TOOL_NAME then
		task.defer(function()
			hookCoinTool(desc)
		end)
	end
end)

Players.PlayerAdded:Connect(function(player)
	local function bindContainer(container: Instance)
		container.ChildAdded:Connect(function(child)
			if child:IsA("Tool") and child.Name == COIN_TOOL_NAME then
				hookCoinTool(child)
			end
		end)
	end

	local backpack = player:WaitForChild("Backpack")
	bindContainer(backpack)

	player.CharacterAdded:Connect(function(character)
		bindContainer(character)
		for _, child in ipairs(character:GetChildren()) do
			if child:IsA("Tool") and child.Name == COIN_TOOL_NAME then
				hookCoinTool(child)
			end
		end
	end)
end)