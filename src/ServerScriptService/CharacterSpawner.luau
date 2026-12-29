-- 캐릭터 생성 + 열차 안 배치 공용 모듈 (GameOverRespawnServer / MonetizationServer가 함께 사용)
local Workspace = game:GetService("Workspace")

local CharacterSpawner = {}

local spawningByUserId: { [number]: boolean } = {}

function CharacterSpawner.placeInTrainIfAvailable(character: Model)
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

function CharacterSpawner.isSpawning(player: Player): boolean
	return spawningByUserId[player.UserId] == true
end

-- LoadCharacter(최대 6회 재시도) 후 열차 안으로 배치. 코루틴을 양보(yield)하며 성공 여부를 반환한다.
-- 이미 같은 플레이어의 스폰이 진행 중이면 즉시 false.
function CharacterSpawner.loadAndPlace(player: Player, tag: string): boolean
	if not player.Parent then
		return false
	end
	if spawningByUserId[player.UserId] then
		return false
	end

	spawningByUserId[player.UserId] = true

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
				CharacterSpawner.placeInTrainIfAvailable(char)
			end
			break
		elseif not ok then
			warn(("[CharacterSpawner] %s 실패 (%s, %d): %s"):format(player.Name, tag, attempt, tostring(err)))
		end
		task.wait(0.35 * attempt)
	end

	if not success then
		warn(("[CharacterSpawner] %s 최종 스폰 실패 (%s)"):format(player.Name, tag))
	end

	spawningByUserId[player.UserId] = nil
	return success
end

function CharacterSpawner.forget(player: Player)
	spawningByUserId[player.UserId] = nil
end

return CharacterSpawner
