-- ItemFactory: 모든 수집 아이템 [Tool]을 코드로만 만든다 (ServerStorage 템플릿에 의존하지 않음).
--
-- 계약 (다른 스크립트가 이 이름에 의존한다)
--   Tool.Name / Attribute ItemType : "Coin" | "Battery" | "FuelCan" | "GlassShard" | "Flashbang"
--   Attribute DisplayName (한글), Quantity(스택 가능 아이템), FuelAmount(FuelCan)
--   CollectionService 태그 "Item_<Type>" (예: Item_FuelCan)
--   Handle [Part]: 들고 있을 때 CanCollide false
-- 월드 픽업 = Workspace 안의 Tool 그 자체(+ Handle의 "EPickupPrompt").  프롬프트/줍기 로직은 PickupPromptServer 한 곳뿐이다.
--
-- 줍기 규칙(giveTool): 슬롯 5칸, 스택 가능 타입(Coin/Battery/GlassShard/Flashbang)은 이미 들고 있으면 Quantity만 늘고 슬롯을 쓰지 않는다. FuelCan은 스택 안 됨.

local CollectionService = game:GetService("CollectionService")
local Workspace = game:GetService("Workspace")

local ItemFactory = {}

ItemFactory.MAX_SLOTS = 5
ItemFactory.MAX_STACK = 99
ItemFactory.SPAWN_FOLDER_NAME = "SpawnedEntities"
ItemFactory.DEFAULT_FUEL_AMOUNT = 25

local STACKABLE: { [string]: boolean } = {
	Coin = true,
	Battery = true,
	GlassShard = true,
	Flashbang = true,
	FuelCan = false,
}

local DISPLAY_NAMES: { [string]: string } = {
	Coin = "동전",
	Battery = "배터리",
	FuelCan = "연료통",
	GlassShard = "유리 조각",
	Flashbang = "섬광탄",
}

ItemFactory.ITEM_TYPES = { "Coin", "Battery", "FuelCan", "GlassShard", "Flashbang" }

function ItemFactory.isValidType(itemType: string): boolean
	return DISPLAY_NAMES[itemType] ~= nil
end

function ItemFactory.isStackable(itemType: string?): boolean
	return itemType ~= nil and STACKABLE[itemType] == true
end

function ItemFactory.displayNameOf(itemType: string): string
	return DISPLAY_NAMES[itemType] or itemType
end

function ItemFactory.getQuantity(tool: Instance): number
	local q = tool:GetAttribute("Quantity")
	if typeof(q) == "number" and q >= 1 then
		return math.floor(q)
	end
	return 1
end

-- ───────────────────────── 모양 만들기 ─────────────────────────

local function newPart(className: string, name: string, size: Vector3, color: Color3, material: Enum.Material): BasePart
	local part = Instance.new(className) :: BasePart
	part.Name = name
	part.Size = size
	part.Color = color
	part.Material = material
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.CanCollide = false
	part.CanQuery = false -- 아이템이 괴물 시야/경로 Raycast를 막지 않게
	return part
end

-- Handle에 붙는 장식 파트 (Weld C0로 상대 위치를 명시 -> 월드/손 어디서든 위치가 틀어지지 않음)
local function attach(handle: BasePart, part: BasePart, offset: CFrame)
	part.Massless = true
	part.CFrame = handle.CFrame * offset
	local weld = Instance.new("Weld")
	weld.Name = "Weld_" .. part.Name
	weld.Part0 = handle
	weld.Part1 = part
	weld.C0 = offset
	weld.Parent = part
	part.Parent = handle.Parent
end

local function cylinder(name: string, length: number, diameter: number, color: Color3, material: Enum.Material): BasePart
	local part = newPart("Part", name, Vector3.new(length, diameter, diameter), color, material) :: Part
	part.Shape = Enum.PartType.Cylinder
	return part
end

local BUILDERS: { [string]: (tool: Tool) -> BasePart } = {}

-- 동전: 작은 금색 원판
BUILDERS.Coin = function(tool: Tool): BasePart
	local handle = cylinder("Handle", 0.12, 1.0, Color3.fromRGB(235, 190, 55), Enum.Material.Metal)
	handle.Parent = tool
	tool.Grip = CFrame.new(0, -0.2, 0)
	local rim = cylinder("Rim", 0.16, 0.82, Color3.fromRGB(255, 218, 96), Enum.Material.Metal)
	attach(handle, rim, CFrame.new(0, 0, 0))
	return handle
end

-- 배터리: 어두운 원통 + 금색 + 캡
BUILDERS.Battery = function(tool: Tool): BasePart
	local handle = cylinder("Handle", 1.6, 0.7, Color3.fromRGB(38, 40, 44), Enum.Material.Metal)
	handle.Parent = tool
	local cap = cylinder("PlusCap", 0.3, 0.34, Color3.fromRGB(215, 180, 70), Enum.Material.Metal)
	attach(handle, cap, CFrame.new(0.95, 0, 0))
	local band = cylinder("Band", 0.35, 0.74, Color3.fromRGB(70, 150, 90), Enum.Material.SmoothPlastic)
	attach(handle, band, CFrame.new(-0.3, 0, 0))
	return handle
end

-- 연료통: 빨간 제리캔
BUILDERS.FuelCan = function(tool: Tool): BasePart
	local handle = newPart("Part", "Handle", Vector3.new(1.2, 1.5, 0.6), Color3.fromRGB(190, 40, 36), Enum.Material.Metal)
	handle.Parent = tool
	local top = newPart("Part", "TopHandle", Vector3.new(0.5, 0.18, 0.45), Color3.fromRGB(120, 24, 22), Enum.Material.Metal)
	attach(handle, top, CFrame.new(-0.25, 0.8, 0))
	local spout = cylinder("Spout", 0.4, 0.28, Color3.fromRGB(235, 200, 60), Enum.Material.SmoothPlastic)
	attach(handle, spout, CFrame.new(0.35, 0.9, 0) * CFrame.Angles(0, 0, math.rad(90)))
	local stripe = newPart("Part", "Stripe", Vector3.new(1.24, 0.22, 0.64), Color3.fromRGB(235, 200, 60), Enum.Material.SmoothPlastic)
	attach(handle, stripe, CFrame.new(0, 0, 0))
	return handle
end

-- 유리 조각: 옅고 반투명한 쐐기
BUILDERS.GlassShard = function(tool: Tool): BasePart
	local handle = newPart("WedgePart", "Handle", Vector3.new(0.35, 1.3, 0.9), Color3.fromRGB(200, 226, 232), Enum.Material.Glass)
	handle.Transparency = 0.4
	handle.Reflectance = 0.15
	handle.Parent = tool
	local chip = newPart("WedgePart", "Chip", Vector3.new(0.3, 0.7, 0.5), Color3.fromRGB(190, 220, 228), Enum.Material.Glass)
	chip.Transparency = 0.45
	attach(handle, chip, CFrame.new(0.05, -0.2, 0.55) * CFrame.Angles(0, math.rad(30), math.rad(12)))
	return handle
end

-- 섬광탄: 짙은 회색 원통 + 띠
BUILDERS.Flashbang = function(tool: Tool): BasePart
	local handle = cylinder("Handle", 1.4, 0.8, Color3.fromRGB(58, 60, 64), Enum.Material.Metal)
	handle.Parent = tool
	local band = cylinder("Band", 0.3, 0.86, Color3.fromRGB(225, 205, 90), Enum.Material.SmoothPlastic)
	attach(handle, band, CFrame.new(0.15, 0, 0))
	local pin = cylinder("Pin", 0.25, 0.5, Color3.fromRGB(150, 152, 158), Enum.Material.Metal)
	attach(handle, pin, CFrame.new(0.8, 0, 0))
	return handle
end

-- ───────────────────────── Tool 만들기 ─────────────────────────

-- opts: { Quantity: number?, FuelAmount: number? }
function ItemFactory.new(itemType: string, opts: { [string]: any }?): Tool
	local builder = BUILDERS[itemType]
	assert(builder ~= nil, ("[ItemFactory] 알 수 없는 아이템 타입: %s"):format(tostring(itemType)))
	local options = opts or {}

	local tool = Instance.new("Tool")
	tool.Name = itemType
	tool.RequiresHandle = true
	tool.CanBeDropped = false -- 버리기는 G키(DropToolServer)만 쓴다
	tool.ToolTip = DISPLAY_NAMES[itemType]
	tool:SetAttribute("ItemType", itemType)
	tool:SetAttribute("DisplayName", DISPLAY_NAMES[itemType])

	local handle = builder(tool)
	handle.Name = "Handle"
	handle.CanCollide = false -- 들고 있을 때. 바닥에 놓일 때만 placeInWorld가 켠다

	if STACKABLE[itemType] then
		local q = tonumber(options.Quantity) or 1
		tool:SetAttribute("Quantity", math.max(1, math.floor(q)))
	end
	if itemType == "FuelCan" then
		tool:SetAttribute("FuelAmount", tonumber(options.FuelAmount) or ItemFactory.DEFAULT_FUEL_AMOUNT)
	end

	CollectionService:AddTag(tool, "Item_" .. itemType)
	return tool
end

-- ───────────────────────── 월드 배치 / 줍기 ─────────────────────────

function ItemFactory.getSpawnFolder(): Folder
	local folder = Workspace:FindFirstChild(ItemFactory.SPAWN_FOLDER_NAME)
	if folder and folder:IsA("Folder") then
		return folder
	end
	local created = Instance.new("Folder")
	created.Name = ItemFactory.SPAWN_FOLDER_NAME
	created.Parent = Workspace
	return created
end

-- 손에서 내려 바닥에 둘 준비: 모든 파트 고정/충돌 설정
function ItemFactory.setGroundState(tool: Tool, anchored: boolean)
	for _, desc in ipairs(tool:GetDescendants()) do
		if desc:IsA("BasePart") then
			desc.Anchored = anchored
			desc.CanCollide = (desc.Name == "Handle") and not anchored
			-- 월드에 놓인 아이템은 CanTouch=false: Roblox의 "닿으면 자동으로 줍기"가 E 프롬프트/스택/5칸 규칙을 우회하지 못하게 한다
			desc.CanTouch = false
		end
	end
end

-- 손에 들 준비 (Backpack으로 넘기기 직전)
function ItemFactory.setHeldState(tool: Tool)
	for _, desc in ipairs(tool:GetDescendants()) do
		if desc:IsA("BasePart") then
			desc.Anchored = false
			desc.CanCollide = false
			desc.CanTouch = true -- 들고 있을 때는 필요 없지만, 던지기 복제본(동전/섬광탄)이 Touched를 쓰므로 원래대로 복구
		end
	end
end

-- Tool을 cframe 위치에 놓는다 (Handle 기준). 부모는 호출자가 정한다.
function ItemFactory.placeInWorld(tool: Tool, cframe: CFrame, anchored: boolean?)
	local handle = tool:FindFirstChild("Handle")
	if not (handle and handle:IsA("BasePart")) then
		return
	end
	local fixed = anchored ~= false
	ItemFactory.setGroundState(tool, fixed)
	handle.CFrame = cframe
	for _, desc in ipairs(tool:GetDescendants()) do
		if desc:IsA("Weld") and desc.Part0 == handle and desc.Part1 then
			desc.Part1.CFrame = cframe * desc.C0
		end
	end
end

-- 바닥(floorPos)에 자연스럽게 놓인 자세의 CFrame (타입마다 눕는 방향/높이가 다르다). yaw: 라디안
local REST_HEIGHT: { [string]: number } = {
	Coin = 0.1,
	Battery = 0.4,
	FuelCan = 0.78,
	GlassShard = 0.25,
	Flashbang = 0.45,
}

function ItemFactory.restCFrame(itemType: string, floorPos: Vector3, yaw: number?): CFrame
	local lift = Vector3.new(0, (REST_HEIGHT[itemType] or 0.5) + 0.03, 0)
	local base = CFrame.new(floorPos + lift) * CFrame.Angles(0, yaw or 0, 0)
	if itemType == "Coin" then
		return base * CFrame.Angles(0, 0, math.rad(90)) -- 원판이 바닥에 눕는다
	elseif itemType == "GlassShard" then
		return base * CFrame.Angles(0, 0, math.rad(90))
	end
	return base
end

-- opts: { Quantity, FuelAmount, Parent: Instance?, Anchored: boolean?, Station: number? }
function ItemFactory.makeWorldPickup(itemType: string, cframe: CFrame, opts: { [string]: any }?): Tool
	local options = opts or {}
	local tool = ItemFactory.new(itemType, options)
	ItemFactory.placeInWorld(tool, cframe, options.Anchored)
	if options.Station then
		tool:SetAttribute("LootStation", options.Station)
	end
	tool.Parent = options.Parent or ItemFactory.getSpawnFolder()
	return tool
end

function ItemFactory.getToolCount(player: Player): number
	local count = 0
	local backpack = player:FindFirstChildOfClass("Backpack")
	if backpack then
		for _, child in ipairs(backpack:GetChildren()) do
			if child:IsA("Tool") then
				count += 1
			end
		end
	end
	local character = player.Character
	if character then
		for _, child in ipairs(character:GetChildren()) do
			if child:IsA("Tool") then
				count += 1
			end
		end
	end
	return count
end

-- 플레이어가 가진(Backpack + 장착) 같은 타입 Tool
function ItemFactory.findHeld(player: Player, itemType: string): Tool?
	local backpack = player:FindFirstChildOfClass("Backpack")
	local character = player.Character
	for _, container in ipairs({ character, backpack }) do
		if container then
			for _, child in ipairs(container:GetChildren()) do
				if child:IsA("Tool") and child:GetAttribute("ItemType") == itemType then
					return child
				end
			end
		end
	end
	return nil
end

-- 줍기 결과를 한 곳에서 처리: 성공 true / 실패 false + 이유("Full", "StackFull", "NoBackpack")
function ItemFactory.giveTool(player: Player, tool: Tool): (boolean, string?)
	local backpack = player:FindFirstChildOfClass("Backpack")
	if not backpack then
		return false, "NoBackpack"
	end

	local itemType = tool:GetAttribute("ItemType")
	if typeof(itemType) == "string" and STACKABLE[itemType] == true then
		local existing = ItemFactory.findHeld(player, itemType)
		if existing and existing ~= tool then
			local have = ItemFactory.getQuantity(existing)
			local add = ItemFactory.getQuantity(tool)
			if have + add > ItemFactory.MAX_STACK then
				return false, "StackFull"
			end
			existing:SetAttribute("Quantity", have + add)
			tool:Destroy()
			return true, "Stacked"
		end
	end

	if ItemFactory.getToolCount(player) >= ItemFactory.MAX_SLOTS then
		return false, "Full"
	end

	tool:SetAttribute("DropCooldownUntil", nil)
	ItemFactory.setHeldState(tool)
	tool.Parent = backpack
	return true, "Added"
end

return ItemFactory
