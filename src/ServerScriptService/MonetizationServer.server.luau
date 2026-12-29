-- 현금 상품 처리: 손전등 게임패스 등급 + 부활 개발자 제품
--  * 플레이어 어트리뷰트 FlashlightTier = "Basic" | "Cap150" | "Cap200" | "Infinite" (가장 높은 보유 등급)
--  * 플레이어 어트리뷰트 ReviveMode = "Real" | "StudioFake" | "Unset"  (클라이언트 부활 버튼 표시용)
--  * Remotes/RequestRevive (RemoteEvent): 탈락한 플레이어가 부활 버튼을 눌렀을 때
-- ID와 설정은 MonetizationConfig.luau 참고.
local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local MonetizationConfig = require(script.Parent:WaitForChild("MonetizationConfig"))
local CharacterSpawner = require(script.Parent:WaitForChild("CharacterSpawner"))

local TIER_ORDER = MonetizationConfig.TierOrder
local TIER_STATS = MonetizationConfig.TierStats
local REVIVE_PRODUCT_ID: number = MonetizationConfig.Products.ReviveProduct
local PROMPT_COOLDOWN = 2.0

local FLASHLIGHT_TOOL_NAMES = {
	["Flashlight"] = true,
	["flashlight"] = true,
	["손전등"] = true,
}

-- 게임패스 키 -> 등급 (표시 순서는 TIER_ORDER가 결정)
local PASS_TO_TIER = {
	{ key = "FlashlightCap150", tier = "Cap150" },
	{ key = "FlashlightCap200", tier = "Cap200" },
	{ key = "FlashlightInfinite", tier = "Infinite" },
}

------------------------------------------------------------------
-- Remote
------------------------------------------------------------------
local remoteFolder = ReplicatedStorage:FindFirstChild("Remotes")
if not remoteFolder then
	remoteFolder = Instance.new("Folder")
	remoteFolder.Name = "Remotes"
	remoteFolder.Parent = ReplicatedStorage
end

local reviveRemote = remoteFolder:FindFirstChild("RequestRevive")
if not reviveRemote then
	reviveRemote = Instance.new("RemoteEvent")
	reviveRemote.Name = "RequestRevive"
	reviveRemote.Parent = remoteFolder
end

------------------------------------------------------------------
-- 안전장치: Studio 전용 경로는 호출 시점마다 IsStudio()를 다시 확인한다
------------------------------------------------------------------
local function studioFakeAllowed(): boolean
	return RunService:IsStudio() and MonetizationConfig.STUDIO_FAKE_PURCHASE == true and REVIVE_PRODUCT_ID == 0
end

local function getReviveMode(): string
	if REVIVE_PRODUCT_ID ~= 0 then
		return "Real"
	end
	if studioFakeAllowed() then
		return "StudioFake"
	end
	return "Unset"
end

------------------------------------------------------------------
-- 손전등 등급
------------------------------------------------------------------
local ownedPasses: { [Player]: { [string]: boolean } } = {}

local function isFlashlightTool(inst: Instance): boolean
	return inst:IsA("Tool") and (FLASHLIGHT_TOOL_NAMES[inst.Name] == true or inst:GetAttribute("IsFlashlight") == true)
end

local function tierIndex(tier: string): number
	return table.find(TIER_ORDER, tier) or 1
end

local function applyTierToTool(tool: Tool, tier: string)
	local stats = TIER_STATS[tier] or TIER_STATS.Basic
	local newMax = stats.maxBattery

	local oldMax = tool:GetAttribute("MaxBattery")
	local battery = tool:GetAttribute("Battery")

	tool:SetAttribute("MaxBattery", newMax)
	tool:SetAttribute("InfiniteBattery", stats.infinite)

	if typeof(battery) ~= "number" then
		battery = newMax
	elseif typeof(oldMax) == "number" and newMax > oldMax then
		-- 용량 업그레이드를 샀으면 늘어난 만큼 바로 채워 준다
		battery += newMax - oldMax
	end
	if stats.infinite then
		battery = newMax
	end
	tool:SetAttribute("Battery", math.clamp(battery, 0, newMax))
end

local function applyTierToPlayer(player: Player)
	local tier = player:GetAttribute("FlashlightTier")
	if typeof(tier) ~= "string" then
		return
	end
	local containers = { player.Character, player:FindFirstChildOfClass("Backpack") }
	for _, container in ipairs(containers) do
		if container then
			for _, child in ipairs(container:GetChildren()) do
				if isFlashlightTool(child) then
					applyTierToTool(child, tier)
				end
			end
		end
	end
end

local function computeTier(player: Player): string
	-- Studio 전용 미리보기 (상수 < 플레이어 어트리뷰트)
	if RunService:IsStudio() then
		local debugTier = player:GetAttribute("DebugFlashlightTier")
		if typeof(debugTier) ~= "string" then
			debugTier = MonetizationConfig.DEBUG_FLASHLIGHT_TIER
		end
		if typeof(debugTier) == "string" and TIER_STATS[debugTier] then
			return debugTier
		end
	end

	local owned = ownedPasses[player]
	local best = "Basic"
	if owned then
		for _, entry in ipairs(PASS_TO_TIER) do
			if owned[entry.key] and tierIndex(entry.tier) > tierIndex(best) then
				best = entry.tier
			end
		end
	end
	return best
end

local function refreshTier(player: Player)
	if not player.Parent then
		return
	end
	local tier = computeTier(player)
	if player:GetAttribute("FlashlightTier") ~= tier then
		player:SetAttribute("FlashlightTier", tier)
	end
	applyTierToPlayer(player)
end

local function ownsPass(player: Player, passId: number): boolean
	for _ = 1, 3 do
		local ok, result = pcall(function()
			return MarketplaceService:UserOwnsGamePassAsync(player.UserId, passId)
		end)
		if ok then
			return result == true
		end
		task.wait(1)
	end
	warn(("[MonetizationServer] 게임패스 소유 확인 실패: %s (%d)"):format(player.Name, passId))
	return false
end

local function hookToolContainer(player: Player, container: Instance)
	container.ChildAdded:Connect(function(child)
		if isFlashlightTool(child) then
			local tier = player:GetAttribute("FlashlightTier")
			if typeof(tier) == "string" then
				applyTierToTool(child :: Tool, tier)
			end
		end
	end)
end

local tryConsumeCredit: (player: Player) -> () -- 아래 부활 섹션에서 정의

local function onPlayerAdded(player: Player)
	player:SetAttribute("ReviveMode", getReviveMode())
	ownedPasses[player] = {}

	-- Backpack/Character는 스폰마다 새로 생기므로 그때마다 ChildAdded를 건다 (플레이스 파일 손전등도 등급 적용)
	player.ChildAdded:Connect(function(child)
		if child:IsA("Backpack") then
			hookToolContainer(player, child)
		end
	end)
	local existingBackpack = player:FindFirstChildOfClass("Backpack")
	if existingBackpack then
		hookToolContainer(player, existingBackpack)
	end
	player.CharacterAdded:Connect(function(character)
		hookToolContainer(player, character)
	end)
	if player.Character then
		hookToolContainer(player, player.Character)
	end

	player:GetAttributeChangedSignal("DebugFlashlightTier"):Connect(function()
		refreshTier(player)
	end)

	player:GetAttributeChangedSignal("Eliminated"):Connect(function()
		tryConsumeCredit(player)
	end)

	-- 미설정 상태에서도 기본/디버그 등급은 즉시 반영
	refreshTier(player)

	task.spawn(function()
		for _, entry in ipairs(PASS_TO_TIER) do
			local passId = MonetizationConfig.GamePasses[entry.key]
			if typeof(passId) == "number" and passId ~= 0 then
				if ownsPass(player, passId) and ownedPasses[player] then
					ownedPasses[player][entry.key] = true
				end
			end
		end
		refreshTier(player)
	end)
end

MarketplaceService.PromptGamePassPurchaseFinished:Connect(function(player: Player, passId: number, wasPurchased: boolean)
	if not wasPurchased or not ownedPasses[player] then
		return
	end
	for _, entry in ipairs(PASS_TO_TIER) do
		if MonetizationConfig.GamePasses[entry.key] == passId and passId ~= 0 then
			ownedPasses[player][entry.key] = true
		end
	end
	refreshTier(player)
end)

------------------------------------------------------------------
-- 부활
------------------------------------------------------------------
local revivingPlayers: { [Player]: boolean } = {}
local lastPromptAt: { [Player]: number } = {}

-- 탈락한 플레이어를 되살린다. 성공하면 true (그 후에야 영수증을 Granted 처리)
local function performRevive(player: Player, tag: string): boolean
	if not player.Parent then
		return false
	end
	if revivingPlayers[player] then
		return false
	end
	if player:GetAttribute("Eliminated") ~= true then
		-- 탈락 상태가 아니면 되살릴 대상이 없음
		return false
	end

	revivingPlayers[player] = true
	player:SetAttribute("Eliminated", false)

	local ok, success = pcall(CharacterSpawner.loadAndPlace, player, tag)
	if not ok or not success then
		if player.Parent then
			player:SetAttribute("Eliminated", true) -- 실패하면 원래 상태로 되돌림
		end
		revivingPlayers[player] = nil
		warn(("[MonetizationServer] 부활 실패: %s"):format(player.Name))
		return false
	end

	revivingPlayers[player] = nil
	return true
end

reviveRemote.OnServerEvent:Connect(function(player: Player)
	if player:GetAttribute("Eliminated") ~= true or revivingPlayers[player] then
		return
	end

	local now = os.clock()
	if now - (lastPromptAt[player] or 0) < PROMPT_COOLDOWN then
		return
	end
	lastPromptAt[player] = now

	if REVIVE_PRODUCT_ID ~= 0 then
		local ok, err = pcall(function()
			MarketplaceService:PromptProductPurchase(player, REVIVE_PRODUCT_ID)
		end)
		if not ok then
			warn(("[MonetizationServer] 결제창 열기 실패: %s"):format(tostring(err)))
		end
	elseif studioFakeAllowed() then
		-- Studio 전용 테스트: 실제 결제 없이 부활 (studioFakeAllowed가 호출 시점마다 IsStudio 확인)
		task.spawn(performRevive, player, "studio_fake_revive")
	end
	-- ID가 0이고 Studio가 아니면 아무 것도 하지 않는다
end)

-- 부활권(ReviveCredit) 자동 소모: 탈락(Eliminated=true)이 되는 순간 크레딧이 있으면 바로 부활
local autoReviveAttempts: { [Player]: number } = {}
local MAX_AUTO_REVIVE_ATTEMPTS = 2

function tryConsumeCredit(player: Player)
	if player:GetAttribute("Eliminated") ~= true or revivingPlayers[player] then
		return
	end
	local credit = player:GetAttribute("ReviveCredit")
	if typeof(credit) ~= "number" or credit < 1 then
		return
	end
	local attempts = autoReviveAttempts[player] or 0
	if attempts >= MAX_AUTO_REVIVE_ATTEMPTS then
		return
	end
	autoReviveAttempts[player] = attempts + 1

	player:SetAttribute("ReviveCredit", credit - 1)
	local ok, revived = pcall(performRevive, player, "revive_credit")
	if ok and revived then
		autoReviveAttempts[player] = nil
	else
		player:SetAttribute("ReviveCredit", credit) -- 실패하면 부활권 반환
	end
end

local processedPurchases: { [any]: boolean } = {}
local inProgressPurchases: { [any]: boolean } = {}

-- ProcessReceipt는 게임 전체에서 단 한 번만 할당한다
MarketplaceService.ProcessReceipt = function(receiptInfo)
	local purchaseId = receiptInfo.PurchaseId

	if processedPurchases[purchaseId] then
		return Enum.ProductPurchaseDecision.PurchaseGranted
	end
	if inProgressPurchases[purchaseId] then
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end

	if REVIVE_PRODUCT_ID == 0 or receiptInfo.ProductId ~= REVIVE_PRODUCT_ID then
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end

	local player = Players:GetPlayerByUserId(receiptInfo.PlayerId)
	if not player then
		-- 서버에 없으면 재접속 시 Roblox가 다시 호출한다
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end

	inProgressPurchases[purchaseId] = true

	-- 탈락 상태가 아닐 때 도착한 영수증(재접속 등)은 부활권으로 적립하고 Granted 처리한다.
	-- 다음에 탈락하면 자동으로 소모되어 결제 없이 바로 부활한다.
	if player:GetAttribute("Eliminated") ~= true and not revivingPlayers[player] then
		local credit = player:GetAttribute("ReviveCredit")
		player:SetAttribute("ReviveCredit", (typeof(credit) == "number" and credit or 0) + 1)
		processedPurchases[purchaseId] = true
		inProgressPurchases[purchaseId] = nil
		return Enum.ProductPurchaseDecision.PurchaseGranted
	end

	local ok, revived = pcall(performRevive, player, "revive_purchase")
	inProgressPurchases[purchaseId] = nil

	if ok and revived then
		processedPurchases[purchaseId] = true
		return Enum.ProductPurchaseDecision.PurchaseGranted
	end
	return Enum.ProductPurchaseDecision.NotProcessedYet
end

------------------------------------------------------------------
Players.PlayerAdded:Connect(onPlayerAdded)
for _, player in ipairs(Players:GetPlayers()) do
	task.spawn(onPlayerAdded, player)
end

Players.PlayerRemoving:Connect(function(player: Player)
	ownedPasses[player] = nil
	revivingPlayers[player] = nil
	lastPromptAt[player] = nil
	autoReviveAttempts[player] = nil
end)
