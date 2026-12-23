local Workspace = game:GetService("Workspace")
local ServerStorage = game:GetService("ServerStorage")

local MODULE_FOLDER_NAME = "StationModules"

-- 지하철이 도착하는 실제 목적지 좌표 (시작 지점과 분리)
local ARRIVAL_ORIGIN = Vector3.new(-23, 2, -321)
local MAP_YAW_DEG = 90
local MAP_ROTATION = CFrame.Angles(0, math.rad(MAP_YAW_DEG), 0)

-- true면 TrainMovementServer가 기록한 도착 좌표(AppliedStopCFrame/StopCFrame)를 우선 반영
local SYNC_TO_TRAIN_STOP_ANCHOR = true
local SYNC_WAIT_SECONDS = 5

local WALL_HEIGHT = 18
local WALL_THICKNESS = 3

local ARRIVAL_BASE_CF = CFrame.new(ARRIVAL_ORIGIN)
local currentPivotCF = CFrame.new(ARRIVAL_ORIGIN) * MAP_ROTATION

local function toWorldCFrame(localCF: CFrame): CFrame
	return ARRIVAL_BASE_CF * MAP_ROTATION * localCF
end

local function toWorldPos(localPos: Vector3): Vector3
	return (ARRIVAL_BASE_CF * MAP_ROTATION * CFrame.new(localPos)).Position
end

local function ensureFolder(parent: Instance, name: string): Folder
	local existing = parent:FindFirstChild(name)
	if existing and existing:IsA("Folder") then
		return existing
	end
	local folder = Instance.new("Folder")
	folder.Name = name
	folder.Parent = parent
	return folder
end

local function makePart(
	parent: Instance,
	name: string,
	size: Vector3,
	cframe: CFrame,
	color: Color3,
	material: Enum.Material?,
	canCollide: boolean?,
	transparency: number?
): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Size = size
	part.CFrame = cframe
	part.Color = color
	part.Material = material or Enum.Material.Concrete
	part.Anchored = true
	part.CanCollide = (canCollide == nil) and true or canCollide
	part.Transparency = transparency or 0
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.Parent = parent
	return part
end

local function buildWallSegment(
	parent: Instance,
	name: string,
	p1: Vector3,
	p2: Vector3,
	height: number,
	thickness: number,
	color: Color3
)
	local diff = p2 - p1
	local length = diff.Magnitude
	if length < 0.5 then
		return
	end
	local mid = (p1 + p2) * 0.5 + Vector3.new(0, height * 0.5, 0)
	local cf = CFrame.lookAt(mid, mid + Vector3.new(diff.X, 0, diff.Z))
	makePart(
		parent,
		name,
		Vector3.new(thickness, height, length + thickness),
		cf,
		color,
		Enum.Material.Slate,
		true,
		0
	)
end

local function buildRoomBox(
	zonesFolder: Folder,
	name: string,
	localCenter: Vector3,
	width: number,
	depth: number,
	doors: { [string]: number }?,
	color: Color3?
): Model
	local zoneModel = Instance.new("Model")
	zoneModel.Name = name
	zoneModel.Parent = zonesFolder

	local wallColor = color or Color3.fromRGB(72, 78, 86)
	local floorColor = Color3.fromRGB(92, 96, 102)
	local halfW = width * 0.5
	local halfD = depth * 0.5

	local centerCF = toWorldCFrame(CFrame.new(localCenter.X, 0, localCenter.Z))

	makePart(
		zoneModel,
		"Floor",
		Vector3.new(width + WALL_THICKNESS, 2, depth + WALL_THICKNESS),
		centerCF * CFrame.new(0, -1, 0),
		floorColor,
		Enum.Material.Concrete,
		true,
		0
	)
	makePart(
		zoneModel,
		"Ceiling",
		Vector3.new(width + WALL_THICKNESS, 1.8, depth + WALL_THICKNESS),
		centerCF * CFrame.new(0, WALL_HEIGHT + 0.9, 0),
		Color3.fromRGB(44, 48, 54),
		Enum.Material.Metal,
		true,
		0
	)

	local function localCorner(x: number, z: number): Vector3
		return toWorldPos(Vector3.new(localCenter.X + x, 0, localCenter.Z + z))
	end

	local nw = localCorner(-halfW, -halfD)
	local ne = localCorner(halfW, -halfD)
	local sw = localCorner(-halfW, halfD)
	local se = localCorner(halfW, halfD)

	local d = doors or {}
	local nGap = d.N or 0
	local sGap = d.S or 0
	local eGap = d.E or 0
	local wGap = d.W or 0

	if nGap > 0 then
		local g = math.min(nGap, width - 8)
		buildWallSegment(zoneModel, "Wall_N_L", nw, localCorner(-g * 0.5, -halfD), WALL_HEIGHT, WALL_THICKNESS, wallColor)
		buildWallSegment(zoneModel, "Wall_N_R", localCorner(g * 0.5, -halfD), ne, WALL_HEIGHT, WALL_THICKNESS, wallColor)
	else
		buildWallSegment(zoneModel, "Wall_N", nw, ne, WALL_HEIGHT, WALL_THICKNESS, wallColor)
	end

	if sGap > 0 then
		local g = math.min(sGap, width - 8)
		buildWallSegment(zoneModel, "Wall_S_L", sw, localCorner(-g * 0.5, halfD), WALL_HEIGHT, WALL_THICKNESS, wallColor)
		buildWallSegment(zoneModel, "Wall_S_R", localCorner(g * 0.5, halfD), se, WALL_HEIGHT, WALL_THICKNESS, wallColor)
	else
		buildWallSegment(zoneModel, "Wall_S", sw, se, WALL_HEIGHT, WALL_THICKNESS, wallColor)
	end

	if wGap > 0 then
		local g = math.min(wGap, depth - 8)
		buildWallSegment(zoneModel, "Wall_W_L", nw, localCorner(-halfW, -g * 0.5), WALL_HEIGHT, WALL_THICKNESS, wallColor)
		buildWallSegment(zoneModel, "Wall_W_R", localCorner(-halfW, g * 0.5), sw, WALL_HEIGHT, WALL_THICKNESS, wallColor)
	else
		buildWallSegment(zoneModel, "Wall_W", nw, sw, WALL_HEIGHT, WALL_THICKNESS, wallColor)
	end

	if eGap > 0 then
		local g = math.min(eGap, depth - 8)
		buildWallSegment(zoneModel, "Wall_E_L", ne, localCorner(halfW, -g * 0.5), WALL_HEIGHT, WALL_THICKNESS, wallColor)
		buildWallSegment(zoneModel, "Wall_E_R", localCorner(halfW, g * 0.5), se, WALL_HEIGHT, WALL_THICKNESS, wallColor)
	else
		buildWallSegment(zoneModel, "Wall_E", ne, se, WALL_HEIGHT, WALL_THICKNESS, wallColor)
	end

	return zoneModel
end

local function addPillars(parent: Instance, localCenter: Vector3, cols: number, rows: number, spacingX: number, spacingZ: number)
	local folder = ensureFolder(parent, "Pillars")
	local startX = localCenter.X - ((cols - 1) * spacingX) * 0.5
	local startZ = localCenter.Z - ((rows - 1) * spacingZ) * 0.5
	for r = 0, rows - 1 do
		for c = 0, cols - 1 do
			local lx = startX + c * spacingX
			local lz = startZ + r * spacingZ
			local cf = toWorldCFrame(CFrame.new(lx, WALL_HEIGHT * 0.5, lz))
			makePart(folder, string.format("Pillar_%d_%d", r + 1, c + 1), Vector3.new(4.2, WALL_HEIGHT, 4.2), cf, Color3.fromRGB(115, 120, 128), Enum.Material.Concrete, true, 0)
		end
	end
end

local function addCeilingLights(propsFolder: Instance, localCenter: Vector3, width: number, depth: number, brightness: number)
	local offsets = {
		Vector3.new(-width * 0.22, 0, 0),
		Vector3.new(width * 0.22, 0, 0),
	}
	for i, off in ipairs(offsets) do
		local cf = toWorldCFrame(CFrame.new(localCenter.X + off.X, WALL_HEIGHT - 0.6, localCenter.Z + off.Z))
		local lamp = makePart(
			propsFolder,
			string.format("StationLamp_%d", i),
			Vector3.new(12, 0.7, 2.4),
			cf,
			Color3.fromRGB(235, 240, 225),
			Enum.Material.Neon,
			false,
			0
		)
		local light = Instance.new("PointLight")
		light.Brightness = brightness
		light.Range = math.max(width, depth) * 0.65
		light.Color = Color3.fromRGB(215, 228, 210)
		light.Parent = lamp
	end
end

local function buildStationSign(propsFolder: Instance, localPos: Vector3, text: string)
	local board = makePart(
		propsFolder,
		"StationSign",
		Vector3.new(22, 4.2, 0.8),
		toWorldCFrame(CFrame.new(localPos)),
		Color3.fromRGB(28, 36, 48),
		Enum.Material.SmoothPlastic,
		false,
		0
	)
	local gui = Instance.new("SurfaceGui")
	gui.Face = Enum.NormalId.Front
	gui.Parent = board

	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.Text = text
	label.TextColor3 = Color3.fromRGB(238, 244, 255)
	label.TextScaled = true
	label.Font = Enum.Font.GothamBold
	label.Parent = gui
end

local function buildArrivalPlatformOnly(platformModel: Model, propsFolder: Instance, platformLocal: Vector3): BasePart
	local trackZ = platformLocal.Z - 16
	local trackLength = 128

	local staleTrain = propsFolder:FindFirstChild("SubwayTrain")
	if staleTrain then
		staleTrain:Destroy()
	end

	makePart(
		platformModel,
		"TrackPit",
		Vector3.new(trackLength, 1, 22),
		toWorldCFrame(CFrame.new(platformLocal.X, -4.5, trackZ)),
		Color3.fromRGB(26, 28, 33),
		Enum.Material.Slate,
		true,
		0
	)
	for _, railOff in ipairs({ -4.5, 4.5 }) do
		makePart(
			platformModel,
			"Rail",
			Vector3.new(trackLength, 0.6, 0.8),
			toWorldCFrame(CFrame.new(platformLocal.X, -3.6, trackZ + railOff)),
			Color3.fromRGB(135, 142, 152),
			Enum.Material.Metal,
			true,
			0
		)
	end

	makePart(
		platformModel,
		"PlatformSafetyLine",
		Vector3.new(trackLength, 0.15, 1.5),
		toWorldCFrame(CFrame.new(platformLocal.X, 0.08, trackZ + 11.8)),
		Color3.fromRGB(225, 185, 40),
		Enum.Material.SmoothPlastic,
		false,
		0
	)

	ensureFolder(propsFolder, "PlatformScreenDoors")
	buildStationSign(propsFolder, Vector3.new(platformLocal.X, 12.2, platformLocal.Z + 33.5), "STATION 01 // -23,2,-321")

	local stopCFrame = toWorldCFrame(CFrame.new(platformLocal.X, 0, trackZ))
	local stopMarker = propsFolder:FindFirstChild("TrainStopAnchor")
	if not (stopMarker and stopMarker:IsA("BasePart")) then
		stopMarker = makePart(
			propsFolder,
			"TrainStopAnchor",
			Vector3.new(2, 0.5, 2),
			stopCFrame,
			Color3.fromRGB(70, 190, 255),
			Enum.Material.Neon,
			false,
			1
		)
	else
		stopMarker.CFrame = stopCFrame
	end
	stopMarker:SetAttribute("StopCFrame", stopCFrame)
	return stopMarker :: BasePart
end

local function buildGateTurnstiles(propsFolder: Instance, gateLocal: Vector3)
	local folder = ensureFolder(propsFolder, "GateTurnstiles")
	for _, xOff in ipairs({ -12, -6, 0, 6, 12 }) do
		makePart(
			folder,
			"Turnstile",
			Vector3.new(1.2, 3.6, 4.2),
			toWorldCFrame(CFrame.new(gateLocal.X + xOff, 1.8, gateLocal.Z + 8)),
			Color3.fromRGB(68, 76, 86),
			Enum.Material.Metal,
			true,
			0
		)
	end
end

local function addLootSpawn(lootSpawnsFolder: Instance, name: string, localPos: Vector3, pool: string, chance: number)
	local cf = toWorldCFrame(CFrame.new(localPos.X, 0.2, localPos.Z))
	local p = makePart(lootSpawnsFolder, name, Vector3.new(2.5, 0.4, 2.5), cf, Color3.fromRGB(90, 180, 120), Enum.Material.SmoothPlastic, false, 1)
	p:SetAttribute("LootPool", pool)
	p:SetAttribute("SpawnChance", chance)
end

local function addMonsterSpawn(monsterSpawnsFolder: Instance, name: string, localPos: Vector3, patrolRadius: number)
	local cf = toWorldCFrame(CFrame.new(localPos.X, 0.25, localPos.Z))
	local p = makePart(monsterSpawnsFolder, name, Vector3.new(3.5, 0.5, 3.5), cf, Color3.fromRGB(200, 60, 60), Enum.Material.SmoothPlastic, false, 1)
	p:SetAttribute("MonsterName", "BlindMonster")
	p:SetAttribute("PatrolRadius", patrolRadius)
end

local function resolveArrivalAnchorPosition(): Vector3
	local origin = ARRIVAL_ORIGIN
	if not SYNC_TO_TRAIN_STOP_ANCHOR then
		return origin
	end

	local deadline = os.clock() + SYNC_WAIT_SECONDS
	while os.clock() < deadline do
		local stationMap = Workspace:FindFirstChild("StationMap")
		local props = stationMap and stationMap:FindFirstChild("LightingProps")
		local anchor = props and props:FindFirstChild("TrainStopAnchor")
		if anchor and anchor:IsA("BasePart") then
			local applied = anchor:GetAttribute("AppliedStopCFrame")
			if typeof(applied) == "CFrame" then
				return applied.Position
			end
			local stopCF = anchor:GetAttribute("StopCFrame")
			if typeof(stopCF) == "CFrame" then
				return stopCF.Position
			end
		end
		task.wait(0.2)
	end

	return origin
end

local function shiftStationMapTo(newOrigin: Vector3)
	local stationMap = Workspace:FindFirstChild("StationMap")
	if not (stationMap and stationMap:IsA("Folder")) then
		return
	end

	local targetPivot = CFrame.new(newOrigin) * MAP_ROTATION
	local delta = targetPivot * currentPivotCF:Inverse()

	for _, desc in ipairs(stationMap:GetDescendants()) do
		if desc:IsA("BasePart") then
			desc.CFrame = delta * desc.CFrame
		end
	end

	currentPivotCF = targetPivot
	ARRIVAL_BASE_CF = CFrame.new(newOrigin)
	ARRIVAL_ORIGIN = newOrigin
	stationMap:SetAttribute("ArrivalPoint", newOrigin)
end

local function generateStationMap()
	local existingMap = Workspace:FindFirstChild("StationMap")
	if existingMap then
		existingMap:Destroy()
	end

	ARRIVAL_ORIGIN = resolveArrivalAnchorPosition()
	ARRIVAL_BASE_CF = CFrame.new(ARRIVAL_ORIGIN)
	currentPivotCF = CFrame.new(ARRIVAL_ORIGIN) * MAP_ROTATION

	local stationMap = ensureFolder(Workspace, "StationMap")
	stationMap:SetAttribute("Generated", true)
	stationMap:SetAttribute("StationIndex", 1)
	stationMap:SetAttribute("ArrivalPoint", ARRIVAL_ORIGIN)
	stationMap:SetAttribute("YawDeg", MAP_YAW_DEG)

	local zonesFolder = ensureFolder(stationMap, "Zones")
	ensureFolder(stationMap, "Connectors")
	local lootSpawnsFolder = ensureFolder(stationMap, "LootSpawns")
	local monsterSpawnsFolder = ensureFolder(stationMap, "MonsterSpawns")
	local extractionFolder = ensureFolder(stationMap, "ExtractionZone")
	local propsFolder = ensureFolder(stationMap, "LightingProps")

	local _customModules = ServerStorage:FindFirstChild(MODULE_FOLDER_NAME)

	-- 1. 도착 승강장 (기준: (-23, 2, -321) + 90도 회전)
	local platformLocal = Vector3.new(0, 0, 16)
	local platformModel = buildRoomBox(zonesFolder, "ArrivalPlatform", platformLocal, 128, 70, { S = 26, E = 20, W = 20 }, Color3.fromRGB(68, 74, 84))
	local anchor = buildArrivalPlatformOnly(platformModel, propsFolder, platformLocal)
	addCeilingLights(propsFolder, platformLocal, 128, 70, 2.8)

	-- 2. 대합실
	local concourseLocal = Vector3.new(0, 0, 90)
	buildRoomBox(zonesFolder, "Concourse", concourseLocal, 96, 78, { N = 26, S = 22, E = 20, W = 20 }, Color3.fromRGB(74, 78, 86))
	addPillars(zonesFolder:FindFirstChild("Concourse") :: Model, concourseLocal, 4, 3, 24, 22)
	addCeilingLights(propsFolder, concourseLocal, 96, 78, 3.2)

	-- 3. 개찰구 / 회수 거점
	local gateLocal = Vector3.new(0, 0, 147)
	buildRoomBox(zonesFolder, "EntranceGate", gateLocal, 44, 36, { N = 22 }, Color3.fromRGB(64, 82, 76))
	buildGateTurnstiles(propsFolder, gateLocal)
	addCeilingLights(propsFolder, gateLocal, 44, 36, 4.5)

	makePart(
		extractionFolder,
		"Trigger",
		Vector3.new(26, 10, 8),
		toWorldCFrame(CFrame.new(gateLocal.X, 5, gateLocal.Z + 12)),
		Color3.fromRGB(70, 220, 140),
		Enum.Material.ForceField,
		false,
		0.85
	)

	-- 4. 동·서 분기 통로 & 유지보수실
	buildRoomBox(zonesFolder, "Corridor_East", Vector3.new(80, 0, 90), 64, 22, { W = 20, N = 18 }, Color3.fromRGB(60, 64, 72))
	buildRoomBox(zonesFolder, "Maintenance_East", Vector3.new(80, 0, 37), 48, 84, { S = 18, W = 20 }, Color3.fromRGB(82, 70, 58))
	buildRoomBox(zonesFolder, "Corridor_West", Vector3.new(-80, 0, 90), 64, 22, { E = 20, N = 18 }, Color3.fromRGB(60, 64, 72))
	buildRoomBox(zonesFolder, "Maintenance_West", Vector3.new(-80, 0, 37), 48, 84, { S = 18, E = 20 }, Color3.fromRGB(82, 70, 58))

	local lootCoords = {
		{ Vector3.new(-28, 0, 34), "Coin", 0.9 },
		{ Vector3.new(28, 0, 34), "Battery", 0.9 },
		{ Vector3.new(0, 0, 38), "Rare", 0.9 },
		{ Vector3.new(-22, 0, 92), "Coin", 0.85 },
		{ Vector3.new(22, 0, 92), "Battery", 0.85 },
		{ Vector3.new(80, 0, 26), "Rare", 0.95 },
		{ Vector3.new(-80, 0, 26), "Rare", 0.95 },
		{ Vector3.new(80, 0, 60), "Battery", 0.85 },
		{ Vector3.new(-80, 0, 60), "Coin", 0.85 },
		{ Vector3.new(78, 0, 90), "Common", 0.8 },
		{ Vector3.new(-78, 0, 90), "Common", 0.8 },
	}
	for i, entry in ipairs(lootCoords) do
		addLootSpawn(lootSpawnsFolder, string.format("Spawn_%02d", i), entry[1], entry[2], entry[3])
	end

	addMonsterSpawn(monsterSpawnsFolder, "MonsterSpawn_01", Vector3.new(0, 0, 34), 85)
	addMonsterSpawn(monsterSpawnsFolder, "MonsterSpawn_02", Vector3.new(80, 0, 40), 60)

	local existingMonster = Workspace:FindFirstChild("BlindMonster")
	if existingMonster and existingMonster:IsA("Model") then
		local root = existingMonster.PrimaryPart or existingMonster:FindFirstChild("HumanoidRootPart")
		if root and root:IsA("BasePart") and not root.Anchored then
			existingMonster:PivotTo(toWorldCFrame(CFrame.new(0, 3.5, 42)))
		end
	end

	local spawn = Workspace:FindFirstChildOfClass("SpawnLocation")
	if not spawn then
		spawn = Instance.new("SpawnLocation")
		spawn.Size = Vector3.new(10, 1, 10)
		spawn.Anchored = true
		spawn.Neutral = true
		spawn.Parent = Workspace
	end
	spawn.CFrame = toWorldCFrame(CFrame.new(gateLocal.X, 0, gateLocal.Z + 14))

	anchor:GetAttributeChangedSignal("AppliedStopCFrame"):Connect(function()
		local applied = anchor:GetAttribute("AppliedStopCFrame")
		if typeof(applied) == "CFrame" then
			local nextOrigin = applied.Position
			if (nextOrigin - ARRIVAL_ORIGIN).Magnitude > 0.5 then
				shiftStationMapTo(nextOrigin)
			end
		end
	end)
end

generateStationMap()