local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local RESPAWN_EVENT_NAME = "RequestRespawnEvent"
local COOLDOWN_SECONDS = 1.0

-- 자동 재생성 차단(최초 접속·재시작 버튼만 허용)
Players.CharacterAutoLoads = false

local respawnEventInstance = ReplicatedStorage:FindFirstChild(RESPAWN_EVENT_NAME)
if not respawnEventInstance or not respawnEventInstance:IsA("RemoteEvent") then
	if respawnEventInstance then
		respawnEventInstance:Destroy()
	end
	local created = Instance.new("RemoteEvent")
	created.Name = RESPAWN_EVENT_NAME
	created.Parent = ReplicatedStorage
	respawnEventInstance = created
end

local respawnEvent = respawnEventInstance :: RemoteEvent

local lastRequestByUserId: { [number]: number } = {}
local spawningByUserId: { [number]: boolean } = {}

local function placeInTrainIfAvailable(character: Model)
	local trainModel = Workspace:FindFirstChild("SubwayTrain") :: Model?
	if not trainModel then
		return
	end

	local spawnPart = trainModel:FindFirstChild("TrainSpawn", true)
	local primary = trainModel.PrimaryPart or trainModel:FindFirstChild("TrainBody", true)
	local targetCF: CFrame? = nil

	if spawnPart and spawnPart:IsA("BasePart") then
		targetCF = spawnPart.CFrame * CFrame.new(0, 2.5, 0)
	elseif primary and primary:IsA("BasePart") then
		targetCF = primary.CFrame * CFrame.new(0, 3.5, -4)
	end

	if not targetCF then
		return
	end

	local rootPart = character:FindFirstChild("HumanoidRootPart")
	if rootPart and rootPart:IsA("BasePart") then
		rootPart.Anchored = false
		rootPart.AssemblyLinearVelocity = Vector3.zero
		rootPart.AssemblyAngularVelocity = Vector3.zero
	end

	character:PivotTo(targetCF)
end

-- 인당 목숨 하나: 한 번 죽으면(역이 바뀌어도) 다시 살아나지 않고 관전만 한다.
-- 플레이어 어트리뷰트 "Eliminated"로 표시하며 RespawnServer도 이것을 본다. 서버를 나갔다 다시 들어오면 초기화된다.
local function watchLife(player: Player, character: Model)
	local humanoid = character:WaitForChild("Humanoid", 10)
	if humanoid and humanoid:IsA("Humanoid") then
		humanoid.Died:Connect(function()
			player:SetAttribute("Eliminated", true)
		end)
	end
end

local function loadCharacterSafe(player: Player, tag: string)
	if not player.Parent then
		return
	end
	if player:GetAttribute("Eliminated") == true then
		return
	end
	if spawningByUserId[player.UserId] then
		return
	end

	spawningByUserId[player.UserId] = true
	task.spawn(function()
		local success = false
		for attempt = 1, 6 do
			if not player.Parent then
				break
			end
			local ok, err = pcall(function()
				player:LoadCharacter()
			end)
			if ok and player.Character then
				success = true
				local char = player.Character
				char:WaitForChild("HumanoidRootPart", 5)
				task.wait(0.15)
				if char.Parent then
					placeInTrainIfAvailable(char)
				end
				break
			elseif not ok then
				warn(("[GameOverRespawnServer] %s 실패 (%s, %d): %s"):format(player.Name, tag, attempt, tostring(err)))
			end
			task.wait(0.35 * attempt)
		end

		if not success then
			warn(("[GameOverRespawnServer] %s 최종 스폰 실패 (%s)"):format(player.Name, tag))
		end

		spawningByUserId[player.UserId] = nil
	end)
end

local function canManualRespawn(player: Player): boolean
	if player:GetAttribute("Eliminated") == true then
		return false
	end
	local character = player.Character
	if not character then
		return true
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	return humanoid == nil or humanoid.Health <= 0
end

for _, player in ipairs(Players:GetPlayers()) do
	player.CharacterAdded:Connect(function(character: Model)
		watchLife(player, character)
	end)
	if player.Character then
		task.spawn(watchLife, player, player.Character)
	else
		loadCharacterSafe(player, "existing_initial")
	end
end

Players.PlayerAdded:Connect(function(player: Player)
	player.CharacterAdded:Connect(function(character: Model)
		watchLife(player, character)
	end)
	task.wait(0.2)
	if player.Parent and not player.Character then
		loadCharacterSafe(player, "join_initial")
	end
end)

respawnEvent.OnServerEvent:Connect(function(player: Player)
	local now = os.clock()
	local prev = lastRequestByUserId[player.UserId] or 0
	if now - prev < COOLDOWN_SECONDS then
		return
	end
	lastRequestByUserId[player.UserId] = now

	if not canManualRespawn(player) then
		return
	end

	loadCharacterSafe(player, "retry_button")
end)

Players.PlayerRemoving:Connect(function(player: Player)
	lastRequestByUserId[player.UserId] = nil
	spawningByUserId[player.UserId] = nil
end)