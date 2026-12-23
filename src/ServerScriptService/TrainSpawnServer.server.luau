local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")

local TRAIN_NAME = "SubwayTrain"
local SPAWN_PART_NAME = "TrainSpawn"

-- TrainSpawn [Part]가 없을 때 열차 기준 위치로 떨어뜨릴 오프셋(studs)
local FALLBACK_OFFSET = CFrame.new(0, 4, 0)
-- 여러 명이 동시에 스폰될 때 겹침을 줄이는 간격
local SPREAD_STEP = 2.5

local function getTrainSpawnCFrame(slotIndex: number): CFrame?
	local train = Workspace:FindFirstChild(TRAIN_NAME)
	if not train or not train:IsA("Model") then
		return nil
	end

	local spawnPart = train:FindFirstChild(SPAWN_PART_NAME, true)
	local baseCFrame: CFrame? = nil

	if spawnPart and spawnPart:IsA("BasePart") then
		baseCFrame = spawnPart.CFrame * CFrame.new(0, 2.5, 0)
	else
		local anchor = train.PrimaryPart or train:FindFirstChildWhichIsA("BasePart", true)
		if anchor then
			baseCFrame = anchor.CFrame * FALLBACK_OFFSET
		end
	end

	if not baseCFrame then
		return nil
	end

	local offsetX = ((slotIndex - 1) % 4 - 1.5) * SPREAD_STEP
	return baseCFrame * CFrame.new(offsetX, 0, 0)
end

local function teleportCharacterToTrain(player: Player, character: Model, slotIndex: number)
	local rootPart = character:WaitForChild("HumanoidRootPart", 5) :: BasePart?
	if not rootPart then
		return
	end

	local targetCFrame = getTrainSpawnCFrame(slotIndex)
	if not targetCFrame then
		return
	end

	-- 스폰 직후 Physics/SpawnLocation 위치 덮어쓰기를 피하기 위해 한 프레임 뒤 보정
	task.defer(function()
		if character.Parent and rootPart.Parent then
			character:PivotTo(targetCFrame)
		end
	end)
end

local function onPlayerAdded(player: Player)
	local slotIndex = #Players:GetPlayers()

	player.CharacterAdded:Connect(function(character: Model)
		teleportCharacterToTrain(player, character, slotIndex)
	end)

	if player.Character then
		teleportCharacterToTrain(player, player.Character, slotIndex)
	end
end

for _, player in ipairs(Players:GetPlayers()) do
	onPlayerAdded(player)
end
Players.PlayerAdded:Connect(onPlayerAdded)