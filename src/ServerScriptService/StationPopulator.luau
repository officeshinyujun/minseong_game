-- DEPRECATED: 아무도 require 하지 않는다. 역 아이템 배치는 LootSystem.server.luau(+ LootPlan, ItemFactory)가 맡는다.
-- 이 모듈은 존재하지 않을 수 있는 ServerStorage 템플릿(SpawnTemplates)에 의존하므로 다시 쓰지 말 것.
local ServerStorage = game:GetService("ServerStorage")
local CollectionService = game:GetService("CollectionService")

local StationPopulator = {}

local SPAWN_TEMPLATES = ServerStorage:WaitForChild("SpawnTemplates") :: Folder
local GLASS_TAG = "GlassTrap"

-- 역마다 스폰할 항목과 가중치 설정
local POOL_CONFIG = {
	{ name = "Battery", kind = "Item", weight = 25, yOffset = 1.2 },
	{ name = "Fuel",    kind = "Item", weight = 20, yOffset = 1.2 },
	{ name = "Coin",    kind = "Item", weight = 25, yOffset = 1.2 },
	{ name = "GlassTrap",   kind = "Trap", weight = 30, yOffset = 0.05 },
}

-- 역당 최대 배치 개수 비율 (0.0 ~ 1.0)
local DEFAULT_FILL_RATIO = 0.65

local function collectSpawnPoints(stationModel: Model): { BasePart }
	local points: { BasePart } = {}
	for _, desc in ipairs(stationModel:GetDescendants()) do
		if desc:IsA("BasePart") and desc.Name == "SpawnPoint" then
			table.insert(points, desc)
		end
	end
	return points
end

local function shuffleArray<T>(list: { T })
	for i = #list, 2, -1 do
		local j = math.random(1, i)
		list[i], list[j] = list[j], list[i]
	end
end

local function pickEntry(allowedType: string)
	local candidates = {}
	local totalWeight = 0

	for _, entry in ipairs(POOL_CONFIG) do
		if allowedType == "Any" or allowedType == entry.kind then
			table.insert(candidates, entry)
			totalWeight += entry.weight
		end
	end

	if #candidates == 0 or totalWeight <= 0 then
		return nil
	end

	local roll = math.random() * totalWeight
	local acc = 0
	for _, entry in ipairs(candidates) do
		acc += entry.weight
		if roll <= acc then
			return entry
		end
	end

	return candidates[#candidates]
end

local function placeTemplateAtPoint(template: Instance, point: BasePart, yOffset: number, spawnedFolder: Folder): Instance?
	local clone = template:Clone()

	if clone:IsA("Tool") then
		local handle = clone:FindFirstChild("Handle")
		if handle and handle:IsA("BasePart") then
			handle.Anchored = false
			handle.CFrame = point.CFrame * CFrame.new(0, yOffset, 0)
		end
		clone.Parent = spawnedFolder
		return clone
	elseif clone:IsA("BasePart") then
		clone.Anchored = true
		clone.CFrame = point.CFrame * CFrame.new(0, yOffset, 0)
		CollectionService:AddTag(clone, GLASS_TAG)
		clone.Parent = spawnedFolder
		return clone
	elseif clone:IsA("Model") then
		clone:PivotTo(point.CFrame * CFrame.new(0, yOffset, 0))
		clone.Parent = spawnedFolder
		return clone
	end

	clone:Destroy()
	return nil
end

-- stationModel [Model] 내부의 SpawnPoint [Part]들을 읽어 아이템/함정을 배치
function StationPopulator.Populate(stationModel: Model, fillRatio: number?): Folder
	local ratio = math.clamp(fillRatio or DEFAULT_FILL_RATIO, 0, 1)

	-- 기존에 생성된 스폰 폴더가 있으면 정리
	local oldFolder = stationModel:FindFirstChild("SpawnedEntities")
	if oldFolder then
		oldFolder:Destroy()
	end

	local spawnedFolder = Instance.new("Folder")
	spawnedFolder.Name = "SpawnedEntities"
	spawnedFolder.Parent = stationModel

	local spawnPoints = collectSpawnPoints(stationModel)
	if #spawnPoints == 0 then
		warn(("[StationPopulator] '%s' 모델에 SpawnPoint [Part]가 없습니다."):format(stationModel.Name))
		return spawnedFolder
	end

	shuffleArray(spawnPoints)
	local targetCount = math.max(1, math.floor(#spawnPoints * ratio))

	for i = 1, targetCount do
		local point = spawnPoints[i]
		local allowedType = tostring(point:GetAttribute("AllowedType") or "Any")
		local chosen = pickEntry(allowedType)

		if chosen then
			local template = SPAWN_TEMPLATES:FindFirstChild(chosen.name)
			if template then
				placeTemplateAtPoint(template, point, chosen.yOffset, spawnedFolder)
			else
				warn(("[StationPopulator] SpawnTemplates [Folder]에 '%s'가 없습니다."):format(chosen.name))
			end
		end
	end

	return spawnedFolder
end

return StationPopulator