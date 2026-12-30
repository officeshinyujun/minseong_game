-- ItemFactory: 모든 수집 아이템 [Tool]을 코드로만 만든다 (ServerStorage 템플릿에 의존하지 않음).
--
-- 계약 (다른 스크립트가 이 이름에 의존한다)
--   Tool.Name / Attribute ItemType : "Coin" | "Battery" | "FuelCan" | "Flashbang"
--   Attribute DisplayName (한글), Quantity(스택 가능 아이템), FuelAmount(FuelCan)
--   CollectionService 태그 "Item_<Type>" (예: Item_FuelCan)
--   Handle [Part]: 들고 있을 때 CanCollide false
-- 월드 픽업 = Workspace 안의 Tool 그 자체(+ Handle의 "EPickupPrompt").  프롬프트/줍기 로직은 PickupPromptServer 한 곳뿐이다.
--
-- 줍기 규칙(giveTool): 슬롯 5칸, 스택 가능 타입(Coin/Battery/Flashbang)은 이미 들고 있으면 Quantity만 늘고 슬롯을 쓰지 않는다. FuelCan은 스택 안 됨.

local CollectionService = game:GetService("CollectionService")
local ServerStorage = game:GetService("ServerStorage")
local Workspace = game:GetService("Workspace")

local ItemFactory = {}

ItemFactory.MAX_SLOTS = 5
ItemFactory.MAX_STACK = 99
ItemFactory.SPAWN_FOLDER_NAME = "SpawnedEntities"
ItemFactory.DEFAULT_FUEL_AMOUNT = 25

local STACKABLE: { [string]: boolean } = {
	Coin = true,
	Battery = true,
	Flashbang = true,
	FuelCan = false,
}

local DISPLAY_NAMES: { [string]: string } = {
	Coin = "동전",
	Battery = "배터리",
	FuelCan = "연료통",
	Flashbang = "섬광탄",
}

ItemFactory.ITEM_TYPES = { "Coin", "Battery", "FuelCan", "Flashbang" }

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

-- 동전: 어두운 테두리 + 밝은 안쪽 면 + 양면의 큰 "1"
BUILDERS.Coin = function(tool: Tool): BasePart
	local handle = cylinder("Handle", 0.12, 1.0, Color3.fromRGB(196, 140, 30), Enum.Material.Metal)
	handle.Parent = tool
	tool.Grip = CFrame.new(0, -0.2, 0)
	local field = cylinder("Field", 0.14, 0.8, Color3.fromRGB(255, 214, 82), Enum.Material.Metal)
	attach(handle, field, CFrame.new(0, 0, 0))
	local mark = Color3.fromRGB(132, 88, 14)
	for _, side in ipairs({ 1, -1 }) do
		local x = 0.078 * side
		local stem = newPart("Part", "OneStem", Vector3.new(0.02, 0.48, 0.11), mark, Enum.Material.SmoothPlastic)
		attach(handle, stem, CFrame.new(x, 0, 0))
		local flag = newPart("Part", "OneFlag", Vector3.new(0.02, 0.1, 0.22), mark, Enum.Material.SmoothPlastic)
		attach(handle, flag, CFrame.new(x, 0.15, 0.08 * side) * CFrame.Angles(math.rad(35 * side), 0, 0))
		local foot = newPart("Part", "OneBase", Vector3.new(0.02, 0.09, 0.3), mark, Enum.Material.SmoothPlastic)
		attach(handle, foot, CFrame.new(x, -0.22, 0))
	end
	return handle
end

-- 배터리: 초록 몸통 + 구리색 윗단 + 은색 단자 + 윗면 흰 + 표시
BUILDERS.Battery = function(tool: Tool): BasePart
	local handle = cylinder("Handle", 1.6, 0.7, Color3.fromRGB(48, 168, 82), Enum.Material.SmoothPlastic)
	handle.Parent = tool
	local silver = Color3.fromRGB(205, 208, 214)
	local white = Color3.fromRGB(240, 242, 240)
	local copper = cylinder("CopperTop", 0.48, 0.73, Color3.fromRGB(214, 128, 58), Enum.Material.Metal)
	attach(handle, copper, CFrame.new(0.57, 0, 0))
	attach(handle, cylinder("TopPlate", 0.08, 0.6, silver, Enum.Material.Metal), CFrame.new(0.84, 0, 0))
	attach(handle, cylinder("PlusCap", 0.22, 0.32, silver, Enum.Material.Metal), CFrame.new(0.98, 0, 0))
	attach(handle, cylinder("BasePlate", 0.1, 0.72, silver, Enum.Material.Metal), CFrame.new(-0.79, 0, 0))
	local ring = cylinder("Ring", 0.07, 0.74, Color3.fromRGB(24, 26, 28), Enum.Material.SmoothPlastic)
	attach(handle, ring, CFrame.new(0.3, 0, 0))
	local plusH = newPart("Part", "PlusH", Vector3.new(0.42, 0.06, 0.13), white, Enum.Material.SmoothPlastic)
	attach(handle, plusH, CFrame.new(-0.25, 0.34, 0))
	local plusV = newPart("Part", "PlusV", Vector3.new(0.13, 0.06, 0.42), white, Enum.Material.SmoothPlastic)
	attach(handle, plusV, CFrame.new(-0.25, 0.338, 0))
	return handle
end

-- 메시 경계상자 중심이 몸통(Handle) 중심에서 떨어진 거리. 180도 돌리면 라벨이 드는 사람 쪽(+Z), 주둥이가 +X
local FUEL_CAN_SKIN_OFFSET = CFrame.new(0.054, 0.228, 0) * CFrame.Angles(0, math.pi, 0)

-- 연료통: ServerStorage.FuelCan_Painted(assets/blender/build_fuelcan.py 메시)가 있으면 그것,
-- 없으면 파트로: 빨간 몸통 + 앞뒤 X자 돋을새김 + 틈이 보이는 손잡이 + 기운 주둥이
BUILDERS.FuelCan = function(tool: Tool): BasePart
	local handle = newPart("Part", "Handle", Vector3.new(1.2, 1.5, 0.6), Color3.fromRGB(222, 38, 30), Enum.Material.SmoothPlastic)
	handle.Parent = tool
	local template = ServerStorage:FindFirstChild("FuelCan_Painted")
	if template and template:IsA("MeshPart") then
		handle.Transparency = 1 -- 히트박스/손잡이 역할만
		local skin = template:Clone()
		skin.Name = "Skin"
		attach(handle, skin, FUEL_CAN_SKIN_OFFSET)
		return handle
	end
	local emboss = Color3.fromRGB(122, 14, 12)
	for _, z in ipairs({ 0.31, -0.31 }) do
		for _, deg in ipairs({ 50, -50 }) do
			local cross = newPart("Part", "Cross", Vector3.new(1.3, 0.13, 0.05), emboss, Enum.Material.SmoothPlastic)
			attach(handle, cross, CFrame.new(0, -0.05, z) * CFrame.Angles(0, 0, math.rad(deg)))
		end
	end
	local grip = Color3.fromRGB(178, 26, 22)
	for _, x in ipairs({ -0.48, 0.02 }) do
		local post = newPart("Part", "GripPost", Vector3.new(0.12, 0.36, 0.3), grip, Enum.Material.SmoothPlastic)
		attach(handle, post, CFrame.new(x, 0.92, 0))
	end
	local bar = newPart("Part", "GripBar", Vector3.new(0.66, 0.13, 0.34), grip, Enum.Material.SmoothPlastic)
	attach(handle, bar, CFrame.new(-0.23, 1.15, 0))
	local neck = CFrame.new(0.36, 0.72, 0) * CFrame.Angles(0, 0, math.rad(-35)) -- 오른쪽 위로 35도
	local upright = CFrame.Angles(0, 0, math.rad(90))
	local spout = cylinder("Spout", 0.46, 0.26, Color3.fromRGB(40, 40, 42), Enum.Material.Metal)
	attach(handle, spout, neck * CFrame.new(0, 0.22, 0) * upright)
	local spoutCap = cylinder("SpoutCap", 0.16, 0.36, Color3.fromRGB(245, 196, 40), Enum.Material.SmoothPlastic)
	attach(handle, spoutCap, neck * CFrame.new(0, 0.5, 0) * upright)
	return handle
end

-- 섬광탄: 양끝 테 + 구멍 + 푸른 띠 + 신관 + 안전손잡이 + 고리
BUILDERS.Flashbang = function(tool: Tool): BasePart
	local handle = cylinder("Handle", 1.4, 0.8, Color3.fromRGB(84, 90, 98), Enum.Material.Metal)
	handle.Parent = tool
	local dark = Color3.fromRGB(38, 40, 46)
	local silver = Color3.fromRGB(198, 202, 210)
	local red = Color3.fromRGB(255, 92, 60)
	attach(handle, cylinder("CapBack", 0.2, 0.92, dark, Enum.Material.Metal), CFrame.new(-0.61, 0, 0))
	attach(handle, cylinder("CapFront", 0.2, 0.92, dark, Enum.Material.Metal), CFrame.new(0.61, 0, 0))
	local band = cylinder("Band", 0.2, 0.84, Color3.fromRGB(70, 165, 255), Enum.Material.SmoothPlastic)
	attach(handle, band, CFrame.new(0.3, 0, 0))
	for i, x in ipairs({ -0.33, -0.03 }) do -- 원통 하나가 양옆 구멍 두 개가 된다
		local vent = cylinder("Vent" .. i, 0.82, 0.22, Color3.fromRGB(8, 8, 10), Enum.Material.SmoothPlastic)
		attach(handle, vent, CFrame.new(x, 0, 0) * CFrame.Angles(0, math.rad(90), 0))
	end
	attach(handle, newPart("Part", "Fuze", Vector3.new(0.26, 0.52, 0.32), silver, Enum.Material.Metal), CFrame.new(0.83, 0.2, 0))
	attach(handle, newPart("Part", "Lever", Vector3.new(1.15, 0.07, 0.2), silver, Enum.Material.Metal), CFrame.new(0.33, 0.49, 0))
	local ring = CFrame.new(1.17, 0.3, 0) * CFrame.Angles(math.rad(-35), 0, 0)
	local sides = {
		{ "RingTop", Vector3.new(0.42, 0.09, 0.09), CFrame.new(0, 0.18, 0) },
		{ "RingBottom", Vector3.new(0.42, 0.09, 0.09), CFrame.new(0, -0.18, 0) },
		{ "RingIn", Vector3.new(0.09, 0.36, 0.09), CFrame.new(-0.165, 0, 0) },
		{ "RingOut", Vector3.new(0.09, 0.36, 0.09), CFrame.new(0.165, 0, 0) },
	}
	for _, side in ipairs(sides) do
		attach(handle, newPart("Part", side[1], side[2], red, Enum.Material.SmoothPlastic), ring * side[3])
	end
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
	Flashbang = 0.45,
}

function ItemFactory.restCFrame(itemType: string, floorPos: Vector3, yaw: number?): CFrame
	local lift = Vector3.new(0, (REST_HEIGHT[itemType] or 0.5) + 0.03, 0)
	local base = CFrame.new(floorPos + lift) * CFrame.Angles(0, yaw or 0, 0)
	if itemType == "Coin" then
		return base * CFrame.Angles(0, 0, math.rad(90)) -- 원판이 바닥에 눕는다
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
