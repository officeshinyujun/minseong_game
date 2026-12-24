-- DEPRECATED: 아무도 require 하지 않는다. 역 아이템 배치는 LootSystem.server.luau(+ LootPlan, ItemFactory)가 맡는다.
-- 이 모듈은 존재하지 않을 수 있는 ServerStorage 템플릿(SpawnTemplates)에 의존하므로 다시 쓰지 말 것.
local Workspace = game:GetService("Workspace")

local StationPopulator = {}

local COIN_VALUE = 10
local FUEL_PER_CANISTER = 20

local function clearExistingPickups(stationModel: Model)
	for _, desc in ipairs(stationModel:GetDescendants()) do
		if desc:IsA("BasePart") and (desc.Name == "CoinPickup" or desc.Name == "FuelPickup") then
			desc:Destroy()
		end
	end
end

local function createCoinPickup(parent: Instance, cframe: CFrame): Part
	local coin = Instance.new("Part")
	coin.Name = "CoinPickup"
	coin.Shape = Enum.PartType.Cylinder
	coin.Size = Vector3.new(0.35, 1.8, 1.8)
	coin.CFrame = cframe * CFrame.Angles(0, 0, math.rad(90))
	coin.Color = Color3.fromRGB(245, 195, 55)
	coin.Material = Enum.Material.Neon
	coin.Anchored = true
	coin.CanCollide = false
	coin.TopSurface = Enum.SurfaceType.Smooth
	coin.BottomSurface = Enum.SurfaceType.Smooth
	coin:SetAttribute("Consumed", false)
	coin:SetAttribute("CoinValue", COIN_VALUE)
	coin.Parent = parent

	local collected = false
	coin.Touched:Connect(function(hit: BasePart)
		if collected or coin:GetAttribute("Consumed") == true then
			return
		end

		local character = hit.Parent
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		if not humanoid or humanoid.Health <= 0 then
			return
		end

		collected = true
		coin:SetAttribute("Consumed", true)
		coin:SetAttribute("ConsumedAt", Workspace:GetServerTimeNow())

		-- 1회용 처리: 즉시 충돌·가시성 차단 후 파괴(재사용 불가)
		coin.CanTouch = false
		coin.Transparency = 1

		-- 플레이어 leaderstats Coins가 있으면 지급
		local Players = game:GetService("Players")
		local player = Players:GetPlayerFromCharacter(character)
		if player then
			local leaderstats = player:FindFirstChild("leaderstats")
			local coinsStat = leaderstats and leaderstats:FindFirstChild("Coins")
			if coinsStat and (coinsStat:IsA("IntValue") or coinsStat:IsA("NumberValue")) then
				coinsStat.Value += COIN_VALUE
			end
		end

		coin:Destroy()
	end)

	return coin
end

local function createFuelPickup(parent: Instance, cframe: CFrame): Part
	local trainModel = Workspace:FindFirstChild("SubwayTrain") :: Model?
	local canister = Instance.new("Part")
	canister.Name = "FuelPickup"
	canister.Size = Vector3.new(1.4, 2.2, 1.4)
	canister.CFrame = cframe
	canister.Color = Color3.fromRGB(190, 80, 45)
	canister.Material = Enum.Material.DiamondPlate
	canister.Anchored = true
	canister.CanCollide = false
	canister:SetAttribute("Consumed", false)
	canister.Parent = parent

	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "CollectFuelPrompt"
	prompt.ActionText = "연료통 회수"
	prompt.ObjectText = ("연료 +%d"):format(FUEL_PER_CANISTER)
	prompt.HoldDuration = 0.35
	prompt.MaxActivationDistance = 10
	prompt.RequiresLineOfSight = false
	prompt.Parent = canister

	prompt.Triggered:Connect(function()
		if canister:GetAttribute("Consumed") == true then
			return
		end
		canister:SetAttribute("Consumed", true)
		prompt.Enabled = false

		if trainModel then
			local currentFuel = tonumber(trainModel:GetAttribute("Fuel")) or 0
			trainModel:SetAttribute("Fuel", math.clamp(currentFuel + FUEL_PER_CANISTER, 0, 100))
		end

		canister:Destroy()
	end)

	return canister
end

function StationPopulator.Populate(stationModel: Model, density: number?)
	if not stationModel or not stationModel.Parent then
		return
	end

	clearExistingPickups(stationModel)

	local anchor = stationModel.PrimaryPart or stationModel:FindFirstChildWhichIsA("BasePart", true)
	local baseCF = anchor and anchor.CFrame or stationModel:GetPivot()

	local spawnRatio = math.clamp(tonumber(density) or 0.65, 0.1, 1.0)
	local coinSlots = {
		Vector3.new(-14, 2.0, -35),
		Vector3.new(14, 2.0, -20),
		Vector3.new(-12, 2.0, 5),
		Vector3.new(15, 2.0, 22),
		Vector3.new(-16, 2.0, 42),
	}

	for _, offset in ipairs(coinSlots) do
		if math.random() <= spawnRatio then
			createCoinPickup(stationModel, baseCF * CFrame.new(offset))
		end
	end

	if math.random() <= math.clamp(spawnRatio + 0.15, 0, 1) then
		createFuelPickup(stationModel, baseCF * CFrame.new(13, 2.2, -5))
	end
end

return StationPopulator