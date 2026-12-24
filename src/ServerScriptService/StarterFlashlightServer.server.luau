-- 모든 플레이어에게 시작 손전등을 지급한다 (스폰/부활할 때마다, 이미 가지고 있지 않을 때만).
-- 용량/무한 여부는 MonetizationServer가 정한 플레이어 어트리뷰트 FlashlightTier를 따른다.
local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")

local MonetizationConfig = require(script.Parent:WaitForChild("MonetizationConfig"))

local PLACE_FILE_WAIT = 1.5 -- 플레이스 파일에 이미 손전등이 있는지 기다리는 시간(초)
local START_BATTERY_FRACTION = 1 -- 시작 배터리 = MaxBattery * 이 값 (Battery=100 기본)

local FLASHLIGHT_TOOL_NAMES = {
	["Flashlight"] = true,
	["flashlight"] = true,
	["손전등"] = true,
}

local function isFlashlight(inst: Instance): boolean
	return inst:IsA("Tool") and (FLASHLIGHT_TOOL_NAMES[inst.Name] == true or inst:GetAttribute("IsFlashlight") == true)
end

local function hasFlashlight(player: Player): boolean
	local containers = { player.Character, player:FindFirstChildOfClass("Backpack") }
	for _, container in ipairs(containers) do
		if container then
			for _, child in ipairs(container:GetChildren()) do
				if isFlashlight(child) then
					return true
				end
			end
		end
	end
	return false
end

local function getTierStats(player: Player)
	local tier = player:GetAttribute("FlashlightTier")
	local stats = typeof(tier) == "string" and MonetizationConfig.TierStats[tier] or nil
	return stats or MonetizationConfig.TierStats.Basic
end

local function buildFlashlight(player: Player): Tool
	local stats = getTierStats(player)

	local tool = Instance.new("Tool")
	tool.Name = "Flashlight"
	tool.ToolTip = "손전등 (F: 켜기/끄기)"
	tool.RequiresHandle = true
	tool.CanBeDropped = false
	tool.ManualActivationOnly = true
	-- 손잡이를 쥐고 앞(-Z)으로 빛을 비춘다
	tool.GripPos = Vector3.new(0, 0, 0.3)

	tool:SetAttribute("IsFlashlight", true)
	tool:SetAttribute("ItemType", "Flashlight")
	tool:SetAttribute("Undroppable", true) -- DropToolServer가 버리기를 막는 표식
	tool:SetAttribute("MaxBattery", stats.maxBattery)
	tool:SetAttribute("InfiniteBattery", stats.infinite)
	tool:SetAttribute("Battery", stats.maxBattery * START_BATTERY_FRACTION)
	tool:SetAttribute("FlashlightOn", false)
	CollectionService:AddTag(tool, "Item_Flashlight")

	local handle = Instance.new("Part")
	handle.Name = "Handle"
	handle.Size = Vector3.new(0.4, 0.4, 1.3)
	handle.Color = Color3.fromRGB(38, 38, 42)
	handle.Material = Enum.Material.Metal
	handle.CanCollide = false
	handle.Massless = true
	handle.TopSurface = Enum.SurfaceType.Smooth
	handle.BottomSurface = Enum.SurfaceType.Smooth
	handle.Parent = tool

	-- 렌즈(앞쪽 끝) 장식
	local lens = Instance.new("Part")
	lens.Name = "Lens"
	lens.Size = Vector3.new(0.5, 0.5, 0.15)
	lens.Color = Color3.fromRGB(215, 210, 170)
	lens.Material = Enum.Material.Glass
	lens.CanCollide = false
	lens.CanQuery = false
	lens.Massless = true
	lens.CFrame = handle.CFrame * CFrame.new(0, 0, -(handle.Size.Z / 2 + 0.07))
	lens.Parent = tool
	local weld = Instance.new("WeldConstraint")
	weld.Part0 = handle
	weld.Part1 = lens
	weld.Parent = lens

	local spot = Instance.new("SpotLight")
	spot.Name = "Light"
	spot.Face = Enum.NormalId.Front
	spot.Angle = 55
	spot.Range = 60
	spot.Brightness = 3
	spot.Color = Color3.fromRGB(255, 244, 214)
	spot.Shadows = true
	spot.Enabled = false -- 서버/클라이언트의 F 토글이 켠다
	spot.Parent = handle

	return tool
end

local function giveFlashlight(player: Player, character: Model)
	if player:GetAttribute("Eliminated") == true then
		return
	end

	local backpack = player:WaitForChild("Backpack", 10)
	if not backpack then
		return
	end

	-- 플레이스 파일에 들어 있는 손전등(StarterPack 등)이 복제될 시간을 준다
	task.wait(PLACE_FILE_WAIT)

	if not player.Parent or player.Character ~= character then
		return
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not humanoid or humanoid.Health <= 0 then
		return
	end
	if player:GetAttribute("Eliminated") == true or hasFlashlight(player) then
		return
	end

	-- Backpack은 캐릭터마다 새로 만들어지므로 최신 것을 다시 가져온다
	local currentBackpack = player:FindFirstChildOfClass("Backpack")
	if not currentBackpack then
		return
	end
	buildFlashlight(player).Parent = currentBackpack
end

local function onPlayer(player: Player)
	player.CharacterAdded:Connect(function(character)
		task.spawn(giveFlashlight, player, character)
	end)
	if player.Character then
		task.spawn(giveFlashlight, player, player.Character)
	end
end

Players.PlayerAdded:Connect(onPlayer)
for _, player in ipairs(Players:GetPlayers()) do
	onPlayer(player)
end
