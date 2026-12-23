local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Debris = game:GetService("Debris")

local THROW_COIN = ReplicatedStorage:WaitForChild("ThrowCoin") :: RemoteEvent
local NOISE_EVENT = ReplicatedStorage:WaitForChild("NoiseEvent") :: BindableEvent

local COIN_NOISE_RADIUS = 55 -- 동전 착지 소음 반경 (studs)
local THROW_SPEED = 55
local COOLDOWN = 1.2
local lastThrowByPlayer: { [Player]: number } = {}

local function createThrownCoin(spawnCFrame: CFrame, velocity: Vector3): Part
	local coinPart = Instance.new("Part")
	coinPart.Name = "ThrownCoin"
	coinPart.Shape = Enum.PartType.Cylinder
	coinPart.Size = Vector3.new(0.18, 0.85, 0.85)
	coinPart.Material = Enum.Material.Metal
	coinPart.Color = Color3.fromRGB(235, 195, 65)
	coinPart.CFrame = spawnCFrame
	coinPart.AssemblyLinearVelocity = velocity
	coinPart.Anchored = false
	coinPart.CanCollide = true
	coinPart.Parent = workspace

	-- 착지 사운드 [Sound] (원하는 SoundId로 교체 가능)
	local clinkSound = Instance.new("Sound")
	clinkSound.Name = "CoinClink"
	clinkSound.SoundId = "rbxassetid://0" -- 로블록스 크리에이터 스토어에서 금속/동전 소리 ID 입력
	clinkSound.Volume = 1.5
	clinkSound.RollOffMaxDistance = COIN_NOISE_RADIUS
	clinkSound.Parent = coinPart

	local hasTriggeredNoise = false
	local connection: RBXScriptConnection

	connection = coinPart.Touched:Connect(function(hit: BasePart)
		if hasTriggeredNoise then
			return
		end
		-- 플레이어 캐릭터 [Model]이나 다른 동전 [Part]에 스친 경우는 무시
		if hit.Parent and hit.Parent:FindFirstChildOfClass("Humanoid") then
			return
		end
		if hit.Name == "ThrownCoin" then
			return
		end

		hasTriggeredNoise = true
		if connection then
			connection:Disconnect()
		end

		clinkSound:Play()

		-- 괴물 AI [Script]가 듣는 BindableEvent로 착지 위치와 반경 전달
		NOISE_EVENT:Fire(coinPart.Position, COIN_NOISE_RADIUS)
	end)

	-- 5초 뒤 바닥에 남은 동전 [Part] 자동 정리
	Debris:AddItem(coinPart, 5)
	return coinPart
end

THROW_COIN.OnServerEvent:Connect(function(player: Player, aimDirection: Vector3)
	if typeof(aimDirection) ~= "Vector3" or aimDirection.Magnitude < 0.01 then
		return
	end

	local now = os.clock()
	if lastThrowByPlayer[player] and (now - lastThrowByPlayer[player]) < COOLDOWN then
		return
	end
	lastThrowByPlayer[player] = now

	local character = player.Character
	if not character then
		return
	end

	local tool = character:FindFirstChild("Coin")
	if not tool or not tool:IsA("Tool") then
		return
	end

	local rootPart = character:FindFirstChild("HumanoidRootPart")
	if not rootPart or not rootPart:IsA("BasePart") then
		return
	end

	local safeDir = aimDirection.Unit
	local spawnPos = rootPart.Position + safeDir * 3 + Vector3.new(0, 1.2, 0)
	local spawnCFrame = CFrame.lookAt(spawnPos, spawnPos + safeDir) * CFrame.Angles(0, 0, math.rad(90))
	local velocity = safeDir * THROW_SPEED

	createThrownCoin(spawnCFrame, velocity)

	-- 1회용으로 쓰려면 아래 주석을 해제하세요.
	-- tool:Destroy()
end)

game:GetService("Players").PlayerRemoving:Connect(function(player: Player)
	lastThrowByPlayer[player] = nil
end)