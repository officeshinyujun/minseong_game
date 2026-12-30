-- StationMapGenerator: 역 맵(Workspace.StationMap)을 StationLayout 배치(plan)대로 짓는다.
--
-- 언제: 서버 시작 때 1역. 그 뒤 열차가 출발해 터널에 들어가면(TrainState = "InTunnel", StationCount = N) N역을 새 시드로 다시 짓는다.
--   (터널 이동 8초 동안 플레이어는 열차 안. LootSystem/MonsterSpawnGate는 "Arriving"에서 새 맵을 읽는다.)
-- 어떻게: 부모 없는 임시 폴더에 짓고(150 파트마다 한 프레임 쉼), 다 지으면 한 프레임 안에 옛 내용과 통째로 바꾼다.
-- 계속 같은 인스턴스를 쓰는 것 (다른 스크립트가 참조/신호를 붙잡고 있음: 지우지 말 것)
--   Workspace.StationMap 폴더, StationMap.LightingProps.TrainStopAnchor(속성 StopCFrame / AppliedStopCFrame), LightingProps.PlatformScreenDoors 폴더
-- 매번 새로 만드는 것: Zones, Connectors, GlassShards(태그 "GlassTrap"), LootSpawns(LootPool, SpawnChance), MonsterSpawns(MonsterName, PatrolRadius), ExtractionZone.Trigger, 나머지 LightingProps
-- 고정 계약(StationLayout 참고): 선로 중심 Z = 0, 구덩이 Z ±11 (Y -4.5), 안전선 Z 11.8, 승강장 바닥 윗면 Y = 0, 열차 정차 구역에 소품 없음.

local CollectionService = game:GetService("CollectionService")
local Workspace = game:GetService("Workspace")
local ServerStorage = game:GetService("ServerStorage")
local TextService = game:GetService("TextService")

local StationLayout = require(script.Parent:WaitForChild("StationLayout"))
local StationDetail = require(script.Parent:WaitForChild("StationDetail")) -- 승강장 장식과 형광등

local MODULE_FOLDER_NAME = "StationModules"

-- 지하철이 도착하는 실제 목적지 좌표 (시작 지점과 분리)
local ARRIVAL_ORIGIN = Vector3.new(-23, 2, -321)
local MAP_YAW_DEG = 90
local MAP_ROTATION = CFrame.Angles(0, math.rad(MAP_YAW_DEG), 0)

-- true면 TrainMovementServer가 기록한 도착 좌표(AppliedStopCFrame/StopCFrame)를 우선 반영
local SYNC_TO_TRAIN_STOP_ANCHOR = true
local SYNC_WAIT_SECONDS = 5

-- 디버그: 숫자를 넣으면 모든 역이 이 시드로 지어진다 (nil = 매번 무작위)
local FORCED_SEED: number? = nil
-- 이만큼 파트를 만들 때마다 한 프레임 쉰다 (재생성 중 서버 끊김 방지)
local YIELD_EVERY = 150
-- 열차 상태를 놓쳤을 때를 대비한 확인 주기
local TRAIN_POLL_SECONDS = 1

local HALF_WALL = StationLayout.HALF_WALL
local DOOR_HEIGHT = StationLayout.DOOR_H
local H = StationLayout.HEIGHTS

-- ── 선로/승강장 계약 좌표 (TrainMovementServer, PSDAlignToTrain 의존: 바꾸지 말 것) ──
-- 맵 로컬 좌표: 선로 중심선 Z = 0, X 방향으로 뻗음. 열차는 X = 0, Z = +4 (선로 위, 승강장 턱 옆)에 정차한다 (TrainMovementServer의 TRAIN_OFFSET_LOCAL).
local TRACK_Z = 0
local TRACK_HALF_LENGTH = 175 -- 승강장(±100) + 양쪽 터널(±175)
local PIT_HALF_WIDTH = StationLayout.PIT_HALF
local RAIL_OFFSET = 4.5
local SAFETY_LINE_OFFSET = 11.8

local ARRIVAL_BASE_CF = CFrame.new(ARRIVAL_ORIGIN)
local currentPivotCF = CFrame.new(ARRIVAL_ORIGIN) * MAP_ROTATION

local function materialOr(name: string, fallback: Enum.Material): Enum.Material
	local ok, result = pcall(function()
		return (Enum.Material :: any)[name]
	end)
	if ok and typeof(result) == "EnumItem" then
		return result
	end
	return fallback
end

local MAT_TILE = materialOr("CeramicTiles", Enum.Material.SmoothPlastic)
local MAT_SMOOTH = Enum.Material.SmoothPlastic
local MAT_RUBBER = materialOr("Rubber", Enum.Material.SmoothPlastic)
local MAT_CARDBOARD = materialOr("Cardboard", Enum.Material.Concrete)

local COL = {
	tile = Color3.fromRGB(182, 188, 176),
	tileUpper = Color3.fromRGB(124, 130, 122),
	skirt = Color3.fromRGB(36, 38, 40),
	line = Color3.fromRGB(48, 128, 80),
	lineDark = Color3.fromRGB(32, 86, 56),
	floorPlat = Color3.fromRGB(66, 68, 70),
	floorConc = Color3.fromRGB(90, 92, 92),
	floorCorr = Color3.fromRGB(76, 78, 78),
	floorMaint = Color3.fromRGB(70, 68, 64),
	ceiling = Color3.fromRGB(44, 46, 48),
	vault = Color3.fromRGB(78, 80, 80),
	concrete = Color3.fromRGB(102, 100, 94),
	tunnel = Color3.fromRGB(32, 33, 35),
	ballast = Color3.fromRGB(26, 28, 33),
	void = Color3.fromRGB(0, 0, 0),
	metal = Color3.fromRGB(118, 122, 128),
	rail = Color3.fromRGB(135, 142, 152),
	darkMetal = Color3.fromRGB(50, 54, 58),
	hazard = Color3.fromRGB(176, 142, 36),
	rust = Color3.fromRGB(90, 62, 44),
	wood = Color3.fromRGB(92, 74, 50),
	grime = Color3.fromRGB(24, 24, 22),
	lamp = Color3.fromRGB(226, 236, 218),
	lampDim = Color3.fromRGB(150, 158, 144),
	lampLight = Color3.fromRGB(206, 222, 200),
	deadLamp = Color3.fromRGB(64, 66, 64),
	signNavy = Color3.fromRGB(24, 32, 44),
	signText = Color3.fromRGB(236, 240, 244),
	exitGreen = Color3.fromRGB(26, 120, 62),
	safety = Color3.fromRGB(225, 185, 40),
	tactile = Color3.fromRGB(190, 156, 40),
	signalRed = Color3.fromRGB(200, 30, 24),
}

local VENDING_ACCENTS = {
	Color3.fromRGB(120, 34, 34),
	Color3.fromRGB(34, 66, 118),
	Color3.fromRGB(34, 96, 60),
	Color3.fromRGB(110, 84, 30),
}

type WallStyle = {
	face: Color3?,
	faceMat: Enum.Material?,
	skirt: Color3?,
	band: Color3?,
	bandY: number?,
	upper: Color3?,
	upperY: number?,
	skirtMat: Enum.Material?,
	-- 벽 몸체 조각이 하나 만들어질 때마다 (장식 덧입히기)
	onPiece: ((parent: Instance, body: BasePart, axis: string, center: number, s: number, e: number, y0: number, y1: number, inward: number) -> ())?,
}

local STYLE_PLATFORM: WallStyle = {
	skirt = Color3.fromRGB(48, 48, 46),
	skirtMat = Enum.Material.Granite,
	band = Color3.fromRGB(34, 104, 72),
	bandY = 8,
	upper = Color3.fromRGB(74, 76, 72),
	upperY = 15,
	onPiece = function(parent, body, axis, center, s, e, y0, y1, inward)
		body.Reflectance = 0.03
		StationDetail.wallPiece(parent, axis, center, HALF_WALL * 0.5, s, e, y0, y1, inward)
	end,
}
local STYLE_CONCOURSE: WallStyle = { skirt = COL.skirt, band = COL.line, bandY = 7, upper = COL.tileUpper, upperY = 13 }
local STYLE_CORRIDOR: WallStyle = { skirt = COL.skirt, band = COL.lineDark, bandY = 6 }
local STYLE_MAINT: WallStyle = {
	face = COL.concrete,
	faceMat = Enum.Material.Concrete,
	skirt = COL.rust,
	band = COL.hazard,
	bandY = 3,
}

-- 방 종류별 벽/바닥 모양
local ROOM_LOOK = {
	platform = { color = Color3.fromRGB(186, 188, 176), mat = MAT_SMOOTH, style = STYLE_PLATFORM, floor = Color3.fromRGB(84, 86, 82), floorMat = Enum.Material.Granite },
	concourse = { color = COL.tile, mat = MAT_TILE, style = STYLE_CONCOURSE, floor = COL.floorConc, floorMat = MAT_TILE },
	gate = { color = COL.tile, mat = MAT_TILE, style = STYLE_CONCOURSE, floor = COL.floorConc, floorMat = MAT_TILE },
	maintenance = { color = COL.concrete, mat = Enum.Material.Concrete, style = STYLE_MAINT, floor = COL.floorMaint, floorMat = Enum.Material.Concrete },
	corridor = { color = COL.tile, mat = MAT_TILE, style = STYLE_CORRIDOR, floor = COL.floorCorr, floorMat = Enum.Material.Concrete },
	sideroom = { color = COL.tile, mat = MAT_TILE, style = STYLE_CORRIDOR, floor = COL.floorCorr, floorMat = MAT_TILE },
	storage = { color = COL.concrete, mat = Enum.Material.Concrete, style = STYLE_MAINT, floor = COL.floorMaint, floorMat = Enum.Material.Concrete },
	tunnel = { color = COL.tunnel, mat = Enum.Material.Concrete, style = nil, floor = COL.tunnel, floorMat = Enum.Material.Concrete },
}

local partCount = 0
local yieldDuringBuild = false
local plan: any = nil -- 지금 짓고 있는 StationLayout.plan 결과
local drng: any = StationLayout.newRng(20261223) -- 장식용 난수 (시드마다 다시 만든다)
local seedSource = Random.new()

local function round(v: number): number
	return math.floor(v + 0.5)
end

local function toWorldCFrame(localCF: CFrame): CFrame
	return ARRIVAL_BASE_CF * MAP_ROTATION * localCF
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

local function makeZone(zonesFolder: Instance, name: string): Model
	local zone = Instance.new("Model")
	zone.Name = name
	zone.Parent = zonesFolder
	return zone
end

local function countPart()
	partCount += 1
	if yieldDuringBuild and partCount % YIELD_EVERY == 0 then
		task.wait()
	end
end

StationDetail.init(toWorldCFrame, countPart)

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
	countPart()
	return part
end

local function makeWedge(parent: Instance, name: string, size: Vector3, cframe: CFrame, color: Color3, material: Enum.Material): WedgePart
	local wedge = Instance.new("WedgePart")
	wedge.Name = name
	wedge.Size = size
	wedge.CFrame = cframe
	wedge.Color = color
	wedge.Material = material
	wedge.Anchored = true
	wedge.CanCollide = true
	wedge.TopSurface = Enum.SurfaceType.Smooth
	wedge.BottomSurface = Enum.SurfaceType.Smooth
	wedge.Parent = parent
	countPart()
	return wedge
end

-- 맵 로컬 AABB 박스 (x0/x1 순서는 상관없음: 좌우 대칭 배치에 사용)
local function box(
	parent: Instance,
	name: string,
	x0: number,
	x1: number,
	y0: number,
	y1: number,
	z0: number,
	z1: number,
	color: Color3,
	material: Enum.Material?,
	canCollide: boolean?,
	transparency: number?
): Part
	local size = Vector3.new(math.abs(x1 - x0), math.abs(y1 - y0), math.abs(z1 - z0))
	local center = Vector3.new((x0 + x1) * 0.5, (y0 + y1) * 0.5, (z0 + z1) * 0.5)
	return makePart(parent, name, size, toWorldCFrame(CFrame.new(center)), color, material, canCollide, transparency)
end

local function decor(part: BasePart): BasePart
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	return part
end

local function addLight(part: BasePart, brightness: number, range: number, color: Color3): PointLight
	local light = Instance.new("PointLight")
	light.Brightness = brightness
	light.Range = range
	light.Color = color
	light.Shadows = false
	light.Parent = part
	return light
end

-- TextScaled 는 긴 한 줄을 멋대로 접어 낱말을 끊는다. 줄바꿈은 글에 적은 "\n" 만 쓰고, 크기는 판에 맞게 직접 잰다.
local SIGN_PIXELS_PER_STUD = 50
local SIGN_FONT = Font.fromId(12187361718, Enum.FontWeight.ExtraBold) -- Nanum Gothic
local lineWidths: { [string]: number } = {} -- 글자 크기 100 일 때 한 줄의 폭

local function lineWidth(line: string): number
	local width = lineWidths[line]
	if not width then
		local params = Instance.new("GetTextBoundsParams")
		params.Text = line
		params.Font = SIGN_FONT
		params.Size = 100
		-- 글꼴을 못 받아도 역 짓기가 실패하지 않게: 글자 수로 넉넉히 어림한다
		local ok, bounds = pcall(TextService.GetTextBoundsAsync, TextService, params)
		if not ok then
			return 100 * utf8.len(line)
		end
		width = bounds.X
		lineWidths[line] = width
	end
	return width
end

local function fitTextSize(text: string, boxWidth: number, boxHeight: number): number
	local lines = string.split(text, "\n")
	local widest = 1
	for _, line in lines do
		widest = math.max(widest, lineWidth(line))
	end
	-- 100 은 Roblox 의 TextSize 상한. 0.95 는 글꼴 폭 오차 여유
	return math.floor(math.min(100, boxHeight / #lines, boxWidth * 100 / widest * 0.95))
end

local function addTextGui(part: BasePart, face: Enum.NormalId, text: string, textColor: Color3, glow: number?)
	local side = face == Enum.NormalId.Left or face == Enum.NormalId.Right
	local faceWidth = side and part.Size.Z or part.Size.X
	local textSize = fitTextSize(text, faceWidth * SIGN_PIXELS_PER_STUD * 0.94, part.Size.Y * SIGN_PIXELS_PER_STUD * 0.84)
	local gui = Instance.new("SurfaceGui")
	gui.Face = face
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = SIGN_PIXELS_PER_STUD
	if glow then
		gui.LightInfluence = 0
		gui.Brightness = glow
	end
	gui.Parent = part

	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(0.94, 0.84)
	label.Position = UDim2.fromScale(0.03, 0.08)
	label.BackgroundTransparency = 1
	label.Text = text
	label.TextColor3 = textColor
	label.TextSize = textSize
	label.FontFace = SIGN_FONT
	label.Parent = gui
end

-- 표지판: faces 는 글자가 보일 방향 (Back = +Z, Front = -Z, Right = +X, Left = -X)
local function makeSign(
	parent: Instance,
	name: string,
	x0: number,
	x1: number,
	y0: number,
	y1: number,
	z0: number,
	z1: number,
	faces: { Enum.NormalId },
	bg: Color3,
	fg: Color3,
	text: string,
	glow: number?
): Part
	local board = box(parent, name, x0, x1, y0, y1, z0, z1, bg, MAT_SMOOTH, false, 0)
	for _, face in ipairs(faces) do
		addTextGui(board, face, text, fg, glow)
	end
	return board
end

-- X 방향(+1/-1)으로 보이는 면: Right/Left
local function faceX(dir: number): Enum.NormalId
	return dir > 0 and Enum.NormalId.Right or Enum.NormalId.Left
end

local function scatterGrime(parent: Instance, count: number, x0: number, x1: number, z0: number, z1: number, faint: boolean?)
	if x0 > x1 then
		x0, x1 = x1, x0
	end
	if z0 > z1 then
		z0, z1 = z1, z0
	end
	if x1 - x0 < 8 or z1 - z0 < 6 then
		return
	end
	for i = 1, count do
		local w = drng:range(2, 7)
		local d = drng:range(1.5, 5)
		local x = drng:range(x0 + w * 0.5, x1 - w * 0.5)
		local z = drng:range(z0 + d * 0.5, z1 - d * 0.5)
		local top = 0.03 + (i % 5) * 0.004
		local alpha = drng:range(0.72, 0.86)
		local wet = i % 6 == 0 -- 물 고인 자국
		-- 네모난 판은 바닥의 구멍처럼 보인다: 크기가 다른 옅은 원 셋을 겹쳐 얼룩 모양을 만든다
		local base = math.min(w, d)
		for k, blot in { { 0, 0, 1 }, { 0.34, 0.16, 0.7 }, { -0.28, -0.22, 0.55 } } do
			local height = top + k * 0.001
			local stain = makePart(
				parent,
				"Grime",
				Vector3.new(height, base * blot[3], base * blot[3]),
				toWorldCFrame(CFrame.new(x + blot[1] * w, height / 2, z + blot[2] * d) * CFrame.Angles(0, 0, math.rad(90))),
				if wet then Color3.fromRGB(18, 22, 24) else COL.grime,
				MAT_SMOOTH,
				false,
				if wet then 0.6 else alpha
			)
			stain.Shape = Enum.PartType.Cylinder
			if wet then
				stain.Reflectance = faint and 0.12 or 0.15
			elseif faint then
				stain.Transparency = math.max(alpha, 0.9)
			end
			decor(stain)
		end
	end
end

-- 벽에 붙는 장식이 문/단단한 소품을 뚫지 않는지
local function wallFree(axis: string, fixed: number, lo: number, hi: number): boolean
	return StationLayout.wallSpanFree(plan, axis, fixed, lo, hi, 1)
end

local function spotFree(x0: number, x1: number, z0: number, z1: number): boolean
	return StationLayout.clearOfSolids(plan, StationLayout.rect(x0, x1, z0, z1), 0.3)
end

-- ── 벽 ────────────────────────────────────────────────────────────────
-- axis "X": Z = fixed 에서 X 방향으로 [s, e] 구간 / axis "Z": X = fixed 에서 Z 방향으로 [s, e] 구간
local function wallSlab(
	parent: Instance,
	name: string,
	axis: string,
	fixed: number,
	s: number,
	e: number,
	y0: number,
	y1: number,
	off: number,
	t: number,
	color: Color3,
	mat: Enum.Material,
	collide: boolean
): Part?
	if e - s < 0.05 or y1 - y0 < 0.05 then
		return nil
	end
	if axis == "X" then
		return box(parent, name, s, e, y0, y1, fixed + off - t * 0.5, fixed + off + t * 0.5, color, mat, collide, 0)
	end
	return box(parent, name, fixed + off - t * 0.5, fixed + off + t * 0.5, y0, y1, s, e, color, mat, collide, 0)
end

-- 벽 몸체(중심 fixed, 반두께 half)의 sign 쪽 면 장식
local function applyWallStyle(
	parent: Instance,
	name: string,
	axis: string,
	fixed: number,
	half: number,
	s: number,
	e: number,
	y0: number,
	y1: number,
	isLintel: boolean,
	sign: number,
	style: WallStyle
)
	if style.face then
		wallSlab(parent, name .. "_Face", axis, fixed, s, e, y0, y1, sign * (half + 0.05), 0.1, style.face, style.faceMat or Enum.Material.Concrete, false)
	end
	local off = sign * (half + 0.2)
	if not isLintel then
		if style.skirt then
			wallSlab(parent, name .. "_Skirt", axis, fixed, s, e, 0, 1.2, off, 0.2, style.skirt, style.skirtMat or MAT_SMOOTH, false)
		end
		if style.band then
			local by = style.bandY or 8
			wallSlab(parent, name .. "_Band", axis, fixed, s, e, by, by + 1.4, off, 0.2, style.band, MAT_SMOOTH, false)
		end
	end
	if style.upper then
		local uy = math.max(style.upperY or 15, y0)
		if uy < y1 then
			wallSlab(parent, name .. "_Upper", axis, fixed, s, e, uy, y1, off, 0.2, style.upper, Enum.Material.Concrete, false)
		end
	end
end

-- 방 한 면의 벽: 벽 중심선(wall.fixed)에서 방 안쪽(wall.inward)으로 두께 1.5. 맞닿은 방도 자기 쪽 절반을 지어 두께 3이 된다.
local function buildHalfWall(parent: Instance, name: string, wall: any, height: number, mainColor: Color3, mainMat: Enum.Material, style: WallStyle?)
	if wall.skip then
		return
	end
	local ops = table.clone(wall.openings)
	table.sort(ops, function(a, b)
		return a.c < b.c
	end)
	local center = wall.fixed + wall.inward * HALF_WALL * 0.5
	local idx = 0
	local function piece(s: number, e: number, y0: number, y1: number, isLintel: boolean)
		if e - s < 0.05 or y1 - y0 < 0.05 then
			return
		end
		idx += 1
		local pname = string.format("%s_%d", name, idx)
		local body = wallSlab(parent, pname, wall.axis, center, s, e, y0, y1, 0, HALF_WALL, mainColor, mainMat, true)
		if style then
			applyWallStyle(parent, pname, wall.axis, center, HALF_WALL * 0.5, s, e, y0, y1, isLintel, wall.inward, style)
			if style.onPiece and body then
				style.onPiece(parent, body, wall.axis, center, s, e, y0, y1, wall.inward)
			end
		end
	end
	local cursor = wall.lo
	for _, op in ipairs(ops) do
		local s = math.max(wall.lo, op.c - op.w * 0.5)
		local e = math.min(wall.hi, op.c + op.w * 0.5)
		piece(cursor, s, 0, height, false)
		local oh = op.h or DOOR_HEIGHT
		if oh < height then
			piece(s, e, oh, height, true)
		end
		cursor = math.max(cursor, e)
	end
	piece(cursor, wall.hi, 0, height, false)
end

local function floorSlab(parent: Instance, x0: number, x1: number, z0: number, z1: number, depth: number, color: Color3, mat: Enum.Material)
	return box(parent, "Floor", x0, x1, -depth, 0, z0, z1, color, mat, true, 0)
end

local function ceilingSlab(parent: Instance, x0: number, x1: number, z0: number, z1: number, height: number)
	return box(parent, "Ceiling", x0, x1, height, height + 1.5, z0, z1, COL.ceiling, Enum.Material.Concrete, true, 0)
end

local function buildRoomWalls(zone: Instance, room: any, look: any)
	for _, wall in ipairs(StationLayout.roomWalls(plan, room)) do
		buildHalfWall(zone, "Wall_" .. wall.side, wall, room.h, look.color, look.mat, look.style)
	end
end

-- 바닥 + 천장 + 네 벽 (승강장/터널은 따로)
local function buildRoomShell(zone: Instance, room: any, look: any, floorDepth: number)
	floorSlab(zone, room.x0, room.x1, room.z0, room.z1, floorDepth, look.floor, look.floorMat)
	ceilingSlab(zone, room.x0, room.x1, room.z0, room.z1, room.h)
	buildRoomWalls(zone, room, look)
end

-- 이 방에 붙은 문들 (안쪽 방향 dir 포함): 문 앞 바닥 표시, 문 위 표지판용
local function doorsOf(room: any): { any }
	local list = {}
	for _, d in ipairs(plan.doors) do
		if d.a == room.id or d.b == room.id then
			local other = d.a == room.id and d.b or d.a
			local dir
			if d.axis == "X" then
				dir = (math.abs(d.fixed - room.z0) < 0.01) and 1 or -1
			else
				dir = (math.abs(d.fixed - room.x0) < 0.01) and 1 or -1
			end
			table.insert(list, { door = d, other = other, dir = dir })
		end
	end
	return list
end

local function propsOf(roomId: string, kind: string?): { any }
	local list = {}
	for _, p in ipairs(plan.props) do
		if p.room == roomId and (kind == nil or p.kind == kind) then
			table.insert(list, p)
		end
	end
	return list
end

-- ── 소품 ──────────────────────────────────────────────────────────────
-- state: "lit" (네온 + 조명), "dim" (어두운 네온 + 약한 조명), "glow" (네온만), "dead" (꺼짐)
local function ceilingLamp(parent: Instance, name: string, x: number, z: number, ceilingY: number, length: number, state: string, brightness: number, range: number)
	box(parent, name .. "_Housing", x - length * 0.5 - 0.3, x + length * 0.5 + 0.3, ceilingY - 0.5, ceilingY, z - 0.9, z + 0.9, COL.darkMetal, Enum.Material.Metal, false, 0)
	local dead = state == "dead"
	local color = dead and COL.deadLamp or (state == "dim" and COL.lampDim or COL.lamp)
	local tube = box(parent, name, x - length * 0.5, x + length * 0.5, ceilingY - 0.8, ceilingY - 0.5, z - 0.45, z + 0.45, color, dead and MAT_SMOOTH or Enum.Material.Neon, false, 0)
	if state == "lit" then
		addLight(tube, brightness, range, COL.lampLight)
	elseif state == "dim" then
		addLight(tube, brightness * 0.4, range * 0.7, COL.lampLight)
	end
	return tube
end

-- 조명 상태: 역 번호가 클수록(plan.damage) 꺼진/깜빡이는 등이 많다
local function lampState(): string
	local d = plan.damage
	local r = drng:next()
	if r < d * 0.45 then
		return "dead"
	elseif r < d * 0.8 then
		return "dim"
	end
	return drng:chance(0.55) and "lit" or "glow"
end

local function hangingBulb(parent: Instance, name: string, x: number, z: number, ceilingY: number, lit: boolean)
	box(parent, name .. "_Cord", x - 0.06, x + 0.06, ceilingY - 1.2, ceilingY, z - 0.06, z + 0.06, COL.darkMetal, MAT_SMOOTH, false, 0)
	box(parent, name .. "_Cage", x - 0.8, x + 0.8, ceilingY - 1.8, ceilingY - 1.2, z - 0.8, z + 0.8, COL.darkMetal, Enum.Material.Metal, false, 0)
	local bulb = box(
		parent,
		name,
		x - 0.4,
		x + 0.4,
		ceilingY - 2.5,
		ceilingY - 1.8,
		z - 0.4,
		z + 0.4,
		lit and Color3.fromRGB(255, 210, 150) or COL.deadLamp,
		lit and Enum.Material.Neon or MAT_SMOOTH,
		false,
		0
	)
	if lit then
		addLight(bulb, 0.7, 30, Color3.fromRGB(255, 200, 140))
	end
end

local PILLAR_HALF = 2.1

-- aged: 승강장 기둥 (바랜 타일 + 스테인리스 걸레받이). 줄눈 등은 StationDetail.pillars 가 덧붙인다.
local function stationPillar(parent: Instance, name: string, x: number, z: number, height: number, aged: boolean?)
	local h = PILLAR_HALF
	local body = box(parent, name, x - h, x + h, 0, height, z - h, z + h, aged and Color3.fromRGB(176, 178, 164) or COL.tile, aged and MAT_SMOOTH or MAT_TILE, true, 0)
	box(parent, name .. "_Skirt",x - h - 0.2, x + h + 0.2, 0, 1.2, z - h - 0.2, z + h + 0.2, aged and Color3.fromRGB(150, 154, 156) or COL.skirt, aged and Enum.Material.DiamondPlate or MAT_SMOOTH, false, 0)
	local band = box(parent, name .. "_Band", x - h - 0.15, x + h + 0.15, 8, 9.4, z - h - 0.15, z + h + 0.15, aged and Color3.fromRGB(34, 104, 72) or COL.line, MAT_SMOOTH, false, 0)
	box(parent, name .. "_Upper", x - h - 0.1, x + h + 0.1, 14, height, z - h - 0.1, z + h + 0.1, aged and Color3.fromRGB(74, 76, 72) or COL.tileUpper, Enum.Material.Concrete, false, 0)
	if aged then
		body.Reflectance = 0.04
		band.Reflectance = 0.04
	end
end

-- 벤치: yawDeg 0 이면 앉은 사람이 -Z(선로 쪽)를 본다. 등받이는 로컬 +Z.
local function bench(parent: Instance, name: string, x: number, z: number, yawDeg: number, wooden: boolean?)
	local base = CFrame.new(x, 0, z) * CFrame.Angles(0, math.rad(yawDeg), 0)
	local function piece(pn: string, size: Vector3, offset: Vector3, color: Color3, mat: Enum.Material)
		local p = makePart(parent, pn, size, toWorldCFrame(base * CFrame.new(offset)), color, mat, true, wooden and 1 or 0)
		p.CastShadow = not wooden
	end
	piece(name .. "_Seat", Vector3.new(6, 0.4, 1.8), Vector3.new(0, 1.7, -0.1), COL.metal, Enum.Material.Metal)
	piece(name .. "_Back", Vector3.new(6, 1.8, 0.3), Vector3.new(0, 2.8, 0.85), COL.metal, Enum.Material.Metal)
	piece(name .. "_LegL", Vector3.new(0.4, 1.5, 1.6), Vector3.new(-2.4, 0.75, 0), COL.darkMetal, Enum.Material.Metal)
	piece(name .. "_LegR", Vector3.new(0.4, 1.5, 1.6), Vector3.new(2.4, 0.75, 0), COL.darkMetal, Enum.Material.Metal)
	if wooden then
		StationDetail.bench(parent, base)
	end
end

local function trashBin(parent: Instance, name: string, x: number, z: number)
	local upright = CFrame.Angles(0, 0, math.rad(90))
	local body = makePart(parent, name, Vector3.new(2.6, 2, 2), toWorldCFrame(CFrame.new(x, 1.3, z) * upright), Color3.fromRGB(58, 70, 62), Enum.Material.Metal, true, 0)
	body.Shape = Enum.PartType.Cylinder
	local lid = makePart(parent, name .. "_Lid", Vector3.new(0.3, 2.2, 2.2), toWorldCFrame(CFrame.new(x, 2.75, z) * upright), COL.darkMetal, Enum.Material.Metal, false, 0)
	lid.Shape = Enum.PartType.Cylinder
end

-- 벽에 붙는 광고/안내 라이트박스. face 는 글자가 보이는 방향.
local function lightBox(parent: Instance, name: string, x0: number, x1: number, y0: number, y1: number, z0: number, z1: number, face: Enum.NormalId, text: string, panelColor: Color3, lit: boolean)
	if x0 > x1 then
		x0, x1 = x1, x0
	end
	if z0 > z1 then
		z0, z1 = z1, z0
	end
	box(parent, name .. "_Frame", x0, x1, y0, y1, z0, z1, COL.darkMetal, Enum.Material.Metal, false, 0)
	local inset = 0.3
	local px0, px1, pz0, pz1 = x0, x1, z0, z1
	-- 판넬을 바깥쪽으로 0.1 띄운다
	if face == Enum.NormalId.Back then
		px0, px1, pz0, pz1 = x0 + inset, x1 - inset, z1, z1 + 0.1
	elseif face == Enum.NormalId.Front then
		px0, px1, pz0, pz1 = x0 + inset, x1 - inset, z0 - 0.1, z0
	elseif face == Enum.NormalId.Right then
		px0, px1, pz0, pz1 = x1, x1 + 0.1, z0 + inset, z1 - inset
	else
		px0, px1, pz0, pz1 = x0 - 0.1, x0, z0 + inset, z1 - inset
	end
	local panel = box(parent, name, px0, px1, y0 + inset, y1 - inset, pz0, pz1, panelColor, MAT_SMOOTH, false, 0)
	addTextGui(panel, face, text, Color3.fromRGB(26, 28, 30), lit and 0.55 or nil)
	if lit then
		local light = Instance.new("SurfaceLight")
		light.Face = face
		light.Brightness = 0.5
		light.Range = 9
		light.Angle = 100
		light.Color = Color3.fromRGB(220, 226, 210)
		light.Shadows = false
		light.Parent = panel
	end
	return panel
end

local function attachRouteMap(part: BasePart, face: Enum.NormalId, stations: { string }, current: number)
	local gui = Instance.new("SurfaceGui")
	gui.Face = face
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = 30
	gui.LightInfluence = 0.35
	gui.Parent = part

	local bg = Instance.new("Frame")
	bg.Size = UDim2.fromScale(1, 1)
	bg.BackgroundColor3 = Color3.fromRGB(206, 210, 202)
	bg.BorderSizePixel = 0
	bg.Parent = gui

	local title = Instance.new("TextLabel")
	title.Size = UDim2.fromScale(0.9, 0.18)
	title.Position = UDim2.fromScale(0.05, 0.05)
	title.BackgroundTransparency = 1
	title.Text = "노선도  ROUTE MAP"
	title.TextColor3 = Color3.fromRGB(30, 32, 34)
	title.TextScaled = true
	title.Font = Enum.Font.GothamBold
	title.Parent = bg

	local lineBar = Instance.new("Frame")
	lineBar.Size = UDim2.fromScale(0.88, 0.05)
	lineBar.Position = UDim2.fromScale(0.06, 0.52)
	lineBar.BackgroundColor3 = COL.line
	lineBar.BorderSizePixel = 0
	lineBar.Parent = bg

	local n = #stations
	for i, stationName in ipairs(stations) do
		local px = 0.06 + 0.88 * (i - 1) / math.max(n - 1, 1)
		local dot = Instance.new("Frame")
		dot.AnchorPoint = Vector2.new(0.5, 0.5)
		dot.Size = UDim2.fromOffset(i == current and 34 or 22, i == current and 34 or 22)
		dot.Position = UDim2.fromScale(px, 0.545)
		dot.BackgroundColor3 = i == current and Color3.fromRGB(190, 40, 34) or Color3.fromRGB(240, 242, 238)
		dot.BorderSizePixel = 0
		dot.Parent = bg
		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(1, 0)
		corner.Parent = dot
		local stroke = Instance.new("UIStroke")
		stroke.Thickness = 4
		stroke.Color = COL.lineDark
		stroke.Parent = dot

		local label = Instance.new("TextLabel")
		label.AnchorPoint = Vector2.new(0.5, 0)
		label.Size = UDim2.fromScale(0.14, 0.2)
		label.Position = UDim2.fromScale(px, 0.64)
		label.BackgroundTransparency = 1
		label.Text = stationName
		label.TextColor3 = Color3.fromRGB(34, 36, 38)
		label.TextScaled = true
		label.Font = Enum.Font.GothamMedium
		label.Parent = bg
	end
end

-- 노선도에 쓸 역 이름 6개 (현재 역 앞뒤)와 현재 역 칸
local function routeStations(current: number): ({ string }, number)
	local first = math.max(1, current - 2)
	local names = {}
	for i = first, first + 5 do
		table.insert(names, string.format("제%d역", i))
	end
	return names, current - first + 1
end

-- 셔터(닫힌 출구). zFace 는 벽 안쪽 면, dir 은 방 쪽 방향(-1 = -Z)
local function rollShutter(parent: Instance, name: string, x0: number, x1: number, y0: number, y1: number, zFace: number, dir: number)
	box(parent, name, x0, x1, y0, y1, zFace + dir * 0.4, zFace, Color3.fromRGB(88, 90, 92), Enum.Material.CorrodedMetal, true, 0)
	local y = y0 + 1.4
	local i = 0
	while y < y1 - 0.4 do
		i += 1
		box(parent, string.format("%s_Slat_%d", name, i), x0, x1, y, y + 0.15, zFace + dir * 0.5, zFace + dir * 0.4, COL.darkMetal, Enum.Material.Metal, false, 0)
		y += 1.6
	end
	box(parent, name .. "_Box", x0 - 0.4, x1 + 0.4, y1, y1 + 1.2, zFace + dir * 1.2, zFace, COL.darkMetal, Enum.Material.Metal, false, 0)
end

local AD_TEXTS = {
	"분실물 센터\nLOST & FOUND",
	"막차 이후 승강장에\n머무르지 마십시오",
	"돌아오지 않은\n승객을 찾습니다",
	"밝은 내일,\n메트로",
	"지하철 안전 수칙\n선로에 내려가지 마십시오",
	"야간 점검 구간\nNIGHT MAINTENANCE",
	"24시간 운행 중단 안내\n자세한 사항은 역무실로",
	"메트로 정기권",
	"다음 열차는\n오지 않습니다",
	"메트로 고객센터\n1234-5678",
	"소리를\n내지 마십시오",
	"이 역은\n폐쇄되었습니다",
}

local function adText(): string
	return AD_TEXTS[drng:int(1, #AD_TEXTS)]
end

-- ── 승강장 ────────────────────────────────────────────────────────────
-- 눈에 보이는 선로 바닥 높이 (맵 로컬). Workspace.Baseplate 가 구덩이(바닥 -4)를 덮고 있으면 그 윗면.
local function visibleTrackBed(): number
	local baseplate = Workspace:FindFirstChild("Baseplate")
	if not (baseplate and baseplate:IsA("BasePart")) then
		return -4
	end
	local top = baseplate.Position.Y + baseplate.Size.Y / 2 - ARRIVAL_ORIGIN.Y
	return math.clamp(top, -4, -1.5)
end

local function buildTrack(platformModel: Model)
	local len = TRACK_HALF_LENGTH * 2
	makePart(
		platformModel,
		"TrackPit",
		Vector3.new(len, 1, PIT_HALF_WIDTH * 2),
		toWorldCFrame(CFrame.new(0, -4.5, TRACK_Z)),
		Color3.fromRGB(52, 47, 42),
		Enum.Material.Pebble,
		true,
		0
	)
	-- Rail/Sleeper 는 충돌용으로만 남기고 숨긴다. 보이는 I형 레일과 침목은 StationDetail.track
	for _, railOff in ipairs({ -RAIL_OFFSET, RAIL_OFFSET }) do
		local rail = makePart(
			platformModel,
			"Rail",
			Vector3.new(len, 0.6, 0.8),
			toWorldCFrame(CFrame.new(0, -3.6, TRACK_Z + railOff)),
			COL.rail,
			Enum.Material.Metal,
			true,
			1
		)
		rail.CastShadow = false
	end

	-- 제3궤조 (승강장 반대편) + 덮개
	box(platformModel, "ThirdRail", -TRACK_HALF_LENGTH, TRACK_HALF_LENGTH, -3.9, -3.5, TRACK_Z - 7.8, TRACK_Z - 7.2, Color3.fromRGB(92, 96, 100), Enum.Material.Metal, true, 0)
	box(platformModel, "ThirdRailCover", -TRACK_HALF_LENGTH, TRACK_HALF_LENGTH, -3.45, -3.3, TRACK_Z - 8.3, TRACK_Z - 6.7, Color3.fromRGB(150, 128, 60), MAT_SMOOTH, false, 0)

	local ties = ensureFolder(platformModel, "Sleepers")
	local x = -TRACK_HALF_LENGTH + 2.5
	while x <= TRACK_HALF_LENGTH - 2.5 do
		local tie = box(ties, "Sleeper", x - 0.45, x + 0.45, -4.0, -3.7, TRACK_Z - 5.6, TRACK_Z + 5.6, Color3.fromRGB(58, 54, 50), Enum.Material.Concrete, true, 1)
		tie.CastShadow = false
		x += 5
	end

	StationDetail.track(platformModel, RAIL_OFFSET, visibleTrackBed())
end

local function buildVault(platformModel: Model)
	-- 선로 위 볼트 천장: Z ±12.5 에서 Y 17, 정점 Y 23.5 (선로 위 >= 14, 열차 구역 >= 16)
	local folder = ensureFolder(platformModel, "Vault")
	local span = 12.5
	local rise = 6.5
	local radius = (span * span + rise * rise) / (2 * rise)
	local centerY = 23.5 - radius
	local maxAngle = math.asin(span / radius)
	local segments = 8
	local step = (maxAngle * 2) / segments

	local function arc(name: string, x0: number, x1: number, r: number, thickness: number, color: Color3)
		local chord = 2 * r * math.sin(step * 0.5) + 0.25
		for k = 0, segments - 1 do
			local m = -maxAngle + (k + 0.5) * step
			local rr = r + thickness * 0.5
			local cf = CFrame.new((x0 + x1) * 0.5, centerY + rr * math.cos(m), TRACK_Z + rr * math.sin(m)) * CFrame.Angles(m, 0, 0)
			makePart(folder, name, Vector3.new(math.abs(x1 - x0), thickness, chord), toWorldCFrame(cf), color, Enum.Material.Concrete, false, 0)
		end
	end

	arc("VaultShell", -98.5, 98.5, radius, 0.8, COL.vault)
	for rx = -87.5, 87.5, 25 do
		arc("VaultRib", rx - 0.7, rx + 0.7, radius - 1.0, 1.0, Color3.fromRGB(60, 62, 62))
	end
	-- 승강장 쪽 볼트 끝을 천장까지 막는 판 (Y 17 이상)
	box(folder, "VaultSpandrel", -98.5, 98.5, 17, H.platform, TRACK_Z + 12.5, TRACK_Z + 12.9, COL.vault, Enum.Material.Concrete, false, 0)
end

local function buildEscalator(parent: Instance, s: number, zWall: number)
	-- 장식용 정지 에스컬레이터 (울타리로 막혀 있음). s = 1 동쪽, -1 서쪽. zWall = 승강장 남쪽 벽 중심선
	local folder = ensureFolder(parent, s > 0 and "Escalator_East" or "Escalator_West")
	local xLow, xTop = 46, 68
	local rise = 11
	local run = xTop - xLow
	local midX = s * (xLow + xTop) * 0.5
	local yaw = CFrame.Angles(0, s * math.rad(90), 0)
	local z = function(offset: number): number
		return zWall + offset
	end

	for i, zc in ipairs({ z(-9.6), z(-4.8) }) do
		makeWedge(folder, "EscalatorSteps_" .. i, Vector3.new(3.6, rise, run), toWorldCFrame(CFrame.new(midX, rise * 0.5, zc) * yaw), Color3.fromRGB(70, 72, 76), Enum.Material.DiamondPlate)
	end

	local angle = math.atan(rise / run)
	local slopeLen = math.sqrt(rise * rise + run * run)
	for i, zc in ipairs({ z(-11.7), z(-7.2), z(-2.4) }) do
		local cf = CFrame.new(midX, rise * 0.5 + 1.0, zc) * CFrame.Angles(0, 0, s * angle)
		makePart(folder, "Balustrade_" .. i, Vector3.new(slopeLen, 3.2, 0.6), toWorldCFrame(cf), Color3.fromRGB(140, 146, 150), Enum.Material.Metal, true, 0)
		makePart(folder, "Handrail_" .. i, Vector3.new(slopeLen, 0.3, 0.7), toWorldCFrame(cf * CFrame.new(0, 1.75, 0)), Color3.fromRGB(20, 20, 22), MAT_RUBBER, false, 0)
	end

	-- 위쪽 끝을 감싸는 하우징 + 어둠 속으로 사라지는 입구
	box(folder, "EscalatorHousing", s * xTop, s * 76, 0, H.platform, z(-12), z(-1.8), COL.tile, MAT_TILE, true, 0)
	box(folder, "EscalatorHousingBand", s * (xTop - 0.15), s * 76, 8, 9.4, z(-12.15), z(-1.8), COL.line, MAT_SMOOTH, false, 0)
	box(folder, "EscalatorVoid", s * (xTop - 0.1), s * xTop, 7, 16, z(-11.4), z(-2.6), COL.void, MAT_SMOOTH, false, 0)

	-- 아래쪽 출입 차단 게이트 (점검중)
	local gate = box(folder, "OutOfServiceGate", s * (xLow - 1.4), s * (xLow - 1.1), 0, 3.6, z(-12), z(-1.8), Color3.fromRGB(150, 124, 40), Enum.Material.Metal, true, 0)
	addTextGui(gate, s > 0 and Enum.NormalId.Left or Enum.NormalId.Right, "점검중\nOUT OF SERVICE", Color3.fromRGB(20, 20, 20), nil)

	makeSign(folder, "EscalatorSign", s * (xLow + 1), s * (xLow + 11), 12.5, 14.5, z(-12.6), z(-12.2), { Enum.NormalId.Front }, COL.signNavy, COL.signText, "대합실 · 출구  CONCOURSE", 0.6)
end

local function vendingMachine(parent: Instance, name: string, cx: number, zBack: number, accent: Color3, lit: boolean)
	-- 남쪽 벽에 붙고 앞면이 -Z 를 향한다
	box(parent, name, cx - 2.5, cx + 2.5, 0, 7, zBack - 3, zBack, Color3.fromRGB(64, 68, 72), Enum.Material.Metal, true, 0)
	local panel = box(parent, name .. "_Panel", cx - 2, cx + 2, 2.6, 6.4, zBack - 3.1, zBack - 3, accent, MAT_SMOOTH, false, 0)
	addTextGui(panel, Enum.NormalId.Front, "음료\nDRINKS", Color3.fromRGB(240, 240, 236), lit and 0.5 or nil)
	box(parent, name .. "_Slot", cx - 1.8, cx + 1.8, 0.8, 1.8, zBack - 3.15, zBack - 3, Color3.fromRGB(20, 22, 24), MAT_SMOOTH, false, 0)
	if lit then
		addLight(panel, 0.35, 7, accent)
	end
end

local function buildArrivalPlatform(zonesFolder: Instance, room: any): Model
	local platformModel = makeZone(zonesFolder, "ArrivalPlatform")
	local platD = room.z1

	-- 바닥: 선로 북쪽 턱 + 승강장 (윗면 Y = 0, 선로 구덩이 Z[-11, 11] 는 비움)
	local look = ROOM_LOOK.platform
	floorSlab(platformModel, -100, 100, -14, -PIT_HALF_WIDTH, 5, look.floor, look.floorMat).Reflectance = 0.04
	floorSlab(platformModel, -100, 100, PIT_HALF_WIDTH, platD, 5, look.floor, look.floorMat).Reflectance = 0.04
	ceilingSlab(platformModel, -100, 100, -14, platD, H.platform).Color = Color3.fromRGB(52, 54, 54)

	buildTrack(platformModel)
	buildVault(platformModel)

	makePart(
		platformModel,
		"PlatformSafetyLine",
		Vector3.new(200, 0.08, 0.7),
		toWorldCFrame(CFrame.new(0, 0.04, TRACK_Z + SAFETY_LINE_OFFSET)),
		Color3.fromRGB(178, 142, 40),
		Enum.Material.Concrete,
		false,
		0
	)
	StationDetail.platformFloor(platformModel, platD) -- 경계석, 점자블록, 발빠짐 주의, 바닥 줄눈

	-- 벽 (북쪽 = 선로 벽, 남쪽 = 대합실 출입구, 동/서 = 터널 입구 + 기계실 문)
	buildRoomWalls(platformModel, room, ROOM_LOOK.platform)

	-- 기둥 2열 (열차 구역 밖, Z >= 40)
	local pillars = ensureFolder(platformModel, "Pillars")
	local pillarProps = propsOf(room.id, "pillar")
	for _, p in ipairs(pillarProps) do
		stationPillar(pillars, string.format("Pillar_%d_%d", p.x, p.z), p.x, p.z, H.platform, true)
	end
	for _, p in ipairs(propsOf(room.id, "firecab")) do
		-- 소화기함 (뒷줄 기둥 북쪽 면)
		box(pillars, "FireCabinet", p.x - 0.9, p.x + 0.9, 3.5, 6, p.z - 2.7, p.z - 2.1, Color3.fromRGB(128, 30, 26), Enum.Material.Metal, false, 0)
	end
	StationDetail.pillars(platformModel, pillarProps, PILLAR_HALF)
	StationDetail.ceiling(platformModel, pillarProps, platD)
	StationDetail.trackWall(platformModel)

	return platformModel
end

local FADED_PAPER = Color3.fromRGB(170, 166, 148) -- 바랜 광고 종이

local function buildPlatformProps(propsFolder: Instance, room: any)
	local furniture = ensureFolder(propsFolder, "PlatformFurniture")
	local lamps = ensureFolder(propsFolder, "PlatformLamps")
	local signs = ensureFolder(propsFolder, "PlatformSigns")
	local decals = ensureFolder(propsFolder, "Grime")
	local info = plan.platformInfo
	local platD = room.z1
	local station = plan.station
	local southFace = platD - HALF_WALL

	local counts = {}
	local function nextName(kind: string): string
		counts[kind] = (counts[kind] or 0) + 1
		return string.format("%s_%d", kind, counts[kind])
	end
	for _, p in ipairs(propsOf(room.id)) do
		if p.kind == "bench" then
			bench(furniture, nextName("Bench"), p.x, p.z, p.yaw, true)
		elseif p.kind == "trash" then
			trashBin(furniture, nextName("TrashBin"), p.x, p.z)
		elseif p.kind == "vending" then
			vendingMachine(furniture, nextName("Vending"), p.x, p.zBack, VENDING_ACCENTS[p.accent] or VENDING_ACCENTS[1], p.lit)
		elseif p.kind == "escalator" then
			buildEscalator(furniture, p.s, p.zWall)
		end
	end

	-- 천장 조명 3열: 형광관. 손전등 없이도 길은 보여야 하므로, 같은 줄에서 옆 등끼리나 한 칸의 세 줄이 모두 꺼지지 않게 한다
	local deadInColumn = {}
	for j, lz in ipairs(info.lampRows) do
		local previousDead = false
		for k = 1, 12 do
			local state = lampState()
			if (k + 2 * j) % 5 == 0 then -- 손상도와 상관없이 늘 고장 난 등 (명암 대비)
				state = "dead"
			end
			if state == "dead" and (previousDead or (deadInColumn[k] or 0) >= #info.lampRows - 1) then
				state = "dim"
			end
			previousDead = state == "dead"
			if previousDead then
				deadInColumn[k] = (deadInColumn[k] or 0) + 1
			end
			-- 그림자를 만드는 등은 6개까지
			local shadows = (j == 2 and (k == 2 or k == 5 or k == 8)) or (j == 1 and (k == 4 or k == 7 or k == 10))
			StationDetail.lamp(lamps, string.format("PlatformLamp_%d_%d", j, k), -88 + (k - 1) * 16, lz, H.platform, state, shadows)
		end
	end

	-- 선로 쪽 벽 (Z = -14, 안쪽 면 -12.5): 역명판, 광고, 벽등, 케이블 트레이
	for _, nx in ipairs({ -60, 0, 60 }) do
		local board = box(signs, "StationSign", nx - 9, nx + 9, 6, 11, -12.2, -11.8, Color3.fromRGB(214, 216, 208), MAT_SMOOTH, false, 0)
		StationDetail.stationSign(signs, board, Vector3.new(nx, 8.5, -12), station)
		box(signs, "StationNameStripe", nx - 9, nx + 9, 5.4, 6, -12.2, -11.8, Color3.fromRGB(34, 104, 72), MAT_SMOOTH, false, 0)
	end
	for i, ax in ipairs({ -84, -32, 32, 84 }) do
		lightBox(signs, string.format("TrackAd_%d", i), ax - 6.3, ax + 6.3, 5, 12, -12.2, -11.7, Enum.NormalId.Back, adText(), FADED_PAPER, drng:chance(0.6 - plan.damage * 0.5))
	end
	for i, wx in ipairs({ -75, -45, -15, 15, 45, 75 }) do
		box(lamps, "WallLampHousing", wx - 1.5, wx + 1.5, 15, 16, -12.2, -11.5, COL.darkMetal, Enum.Material.Metal, false, 0)
		local dead = drng:chance(0.2 + plan.damage * 0.5)
		local lens = box(lamps, "WallLamp" .. i, wx - 1.2, wx + 1.2, 15.2, 15.8, -11.5, -11.3, dead and COL.deadLamp or Color3.fromRGB(236, 214, 170), dead and MAT_SMOOTH or Enum.Material.Neon, false, 0)
		lens.Name = "WallLamp"
		if not dead then
			addLight(lens, 0.9, 20, Color3.fromRGB(232, 210, 170))
		end
	end
	box(propsFolder, "TrackCableTray", -98.5, 98.5, 13.3, 13.6, -12.2, -11.2, COL.darkMetal, Enum.Material.Metal, false, 0)
	box(propsFolder, "TrackCables", -98.5, 98.5, 13.6, 14.0, -12.1, -11.4, Color3.fromRGB(22, 22, 24), MAT_RUBBER, false, 0)
	box(propsFolder, "PlatformCableTray", -98.5, 98.5, 20.8, 21.1, 32.4, 33.6, COL.darkMetal, Enum.Material.Metal, false, 0)

	-- 천장에 매달린 승강장 표지 (열차 구역 밖 Z 35.75)
	local hangingSigns = {
		{ x = -42, text = "<  종착역 방면   TERMINUS" },
		{ x = 0, text = "1  승강장   PLATFORM 1" },
		{ x = 42, text = string.format("제%d역 방면  >   TO STATION %02d", station + 1, station + 1) },
	}
	for i, hs in ipairs(hangingSigns) do
		makeSign(signs, string.format("PlatformSign_%d", i), hs.x - 6, hs.x + 6, 11, 13.4, 35.5, 36, { Enum.NormalId.Front, Enum.NormalId.Back }, COL.signNavy, COL.signText, hs.text, 0.7)
		for _, rx in ipairs({ -5, 5 }) do
			box(signs, "SignRod", hs.x + rx - 0.12, hs.x + rx + 0.12, 13.4, H.platform, 35.63, 35.87, COL.darkMetal, Enum.Material.Metal, false, 0)
		end
	end

	-- 남쪽 벽 (안쪽 면 platD - 1.5): 출입구 위 출구 표지, 노선도, 광고
	local routeNames, routeCurrent = routeStations(station)
	for _, entry in ipairs(doorsOf(room)) do
		local d = entry.door
		if d.axis == "X" and math.abs(d.fixed - platD) < 0.01 then
			local text = plan.roomById[entry.other].kind == "concourse" and "출구 · 대합실  EXIT" or "관계자 외 출입금지"
			local color = plan.roomById[entry.other].kind == "concourse" and COL.exitGreen or COL.signNavy
			local half = math.min(7, d.w * 0.5 - 1)
			makeSign(signs, "ExitSign_Platform", d.c - half, d.c + half, 17, 19.2, southFace - 0.7, southFace - 0.3, { Enum.NormalId.Front }, color, COL.signText, text, 1.1)
		end
	end
	local maps, ads = 0, 0
	local candidates = {}
	for x = -90, 90, 6 do
		table.insert(candidates, x)
	end
	drng:shuffle(candidates)
	for _, x in ipairs(candidates) do
		local isMap = maps < 2 and (ads >= 2 or drng:chance(0.5))
		local half = isMap and 5 or 6
		if (maps < 2 or ads < 2) and wallFree("X", platD, x - half, x + half) and spotFree(x - half, x + half, southFace - 1.2, southFace) then
			if isMap then
				maps += 1
				local map = box(signs, "RouteMap", x - half, x + half, 5, 11, southFace - 0.7, southFace - 0.3, Color3.fromRGB(206, 210, 202), MAT_SMOOTH, false, 0)
				attachRouteMap(map, Enum.NormalId.Front, routeNames, routeCurrent)
			elseif ads < 2 then
				ads += 1
				lightBox(signs, "SouthAd", x - half, x + half, 5, 11, southFace - 0.8, southFace - 0.3, Enum.NormalId.Front, adText(), FADED_PAPER, false)
			end
			-- 같은 자리에 겹치지 않게 근처 후보는 건너뛴다
			table.insert(plan.solids, StationLayout.rect(x - half - 1, x + half + 1, southFace - 1.2, southFace))
		end
	end

	-- 양 끝벽 (X = ±100, 안쪽 면 ±98.5): 기계실 문 표지, 광고, 터널 입구 테두리
	for _, s in ipairs({ -1, 1 }) do
		local inner = s * (100 - HALF_WALL)
		local face = s > 0 and Enum.NormalId.Left or Enum.NormalId.Right
		for z0 = 38, platD - 14, 4 do
			if wallFree("Z", s * 100, z0, z0 + 10) and spotFree(inner - s * 1.2, inner, z0, z0 + 10) then
				lightBox(signs, "EndWallAd", inner - s * 0.8, inner - s * 0.3, 5, 11, z0, z0 + 10, face, adText(), FADED_PAPER, false)
				break
			end
		end
		for _, entry in ipairs(doorsOf(room)) do
			local d = entry.door
			if d.axis == "Z" and math.abs(d.fixed - s * 100) < 0.01 and d.h >= DOOR_HEIGHT then
				makeSign(signs, "MachineRoomSign", inner - s * 0.7, inner - s * 0.3, 16.4, 18.4, d.c - 8, d.c + 8, { face }, COL.signNavy, COL.signText, "기계실 · 관계자 외 출입금지", 0.5)
			end
		end

		-- 터널 입구 테두리
		box(signs, "PortalHeader", s * 97.7, s * 98.5, 14, 15.6, -12.5, 33.5, COL.hazard, MAT_SMOOTH, false, 0)
		box(signs, "PortalJamb_S", s * 97.7, s * 98.5, 0, 14, 33.5, 35.3, COL.darkMetal, Enum.Material.Metal, true, 0)
		box(signs, "PortalJamb_N", s * 97.7, s * 98.5, 0, 14, -12.5, -11.6, COL.darkMetal, Enum.Material.Metal, true, 0)
		makeSign(signs, "PortalDanger", s * 97.3, s * 97.7, 15.7, 17.6, -0.5, 11.5, { face }, Color3.fromRGB(150, 28, 24), COL.signText, "위험 · 선로 진입 금지  DANGER", 0.6)
	end

	scatterGrime(decals, 34, -96, 96, 12, platD - 4, true)
end

-- ── 터널 (고정, s = 1 동쪽, -1 서쪽) ───────────────────────────────────
local function buildTunnel(zonesFolder: Instance, room: any)
	local s = room.side
	local tunnel = makeZone(zonesFolder, room.id)
	floorSlab(tunnel, s * 100, s * 175, -14, -PIT_HALF_WIDTH, 5, COL.tunnel, Enum.Material.Concrete)
	floorSlab(tunnel, s * 100, s * 175, PIT_HALF_WIDTH, 35, 5, COL.tunnel, Enum.Material.Concrete)
	box(tunnel, "Ceiling", s * 100, s * 175, H.tunnel, H.tunnel + 1, -14, 35, COL.tunnel, Enum.Material.Concrete, true, 0)
	buildRoomWalls(tunnel, room, ROOM_LOOK.tunnel)
	-- 끝은 검은 공허
	box(tunnel, "TunnelVoid", s * 173.5, s * 176.5, -5, H.tunnel, -15.5, 35, COL.void, MAT_SMOOTH, true, 0)
	for _, f in ipairs({ { x = 145, t = 0.55 }, { x = 160, t = 0.25 } }) do
		local fog = box(tunnel, "TunnelDarkness", s * (f.x - 0.1), s * (f.x + 0.1), -5, H.tunnel, -12.5, 33.5, COL.void, MAT_SMOOTH, false, f.t)
		decor(fog)
	end
	box(tunnel, "TunnelCableTray_N", s * 101.5, s * 173.5, 7.8, 8.1, -12.5, -11.4, COL.darkMetal, Enum.Material.Metal, false, 0)
	box(tunnel, "TunnelCableTray_S", s * 101.5, s * 173.5, 7.8, 8.1, 32.4, 33.5, COL.darkMetal, Enum.Material.Metal, false, 0)
	-- 붉은 신호등
	box(tunnel, "SignalHousing", s * 149, s * 151, 3, 6, -12.5, -11.6, COL.darkMetal, Enum.Material.Metal, false, 0)
	local lens = box(tunnel, "SignalLamp", s * 149.6, s * 150.4, 4.6, 5.4, -11.6, -11.4, COL.signalRed, Enum.Material.Neon, false, 0)
	addLight(lens, 0.8, 12, COL.signalRed)
end

-- ── 공통 소품 (plan.props 종류별) ─────────────────────────────────────
local function buildShelf(props: Instance, p: any)
	local x0, x1 = p.xWall, p.xWall + p.s * 3
	for _, sy in ipairs({ 0.3, 3, 5.7, 8.4 }) do
		box(props, "ShelfBoard", x0, x1, sy - 0.3, sy, p.z0, p.z1, COL.darkMetal, Enum.Material.Metal, sy < 1, 0)
	end
	for _, pz in ipairs({ p.z0, (p.z0 + p.z1) / 2, p.z1 }) do
		box(props, "ShelfPost", x0, x1, 0, 9, pz - 0.2, pz + 0.2, COL.darkMetal, Enum.Material.Metal, true, 0)
	end
	local n = math.floor((p.z1 - p.z0 - 4) / 7)
	for i = 1, n do
		if drng:chance(0.75) then
			local bz = p.z0 + 2 + (i - 1) * 7
			local by = ({ 0.3, 3, 5.7 })[drng:int(1, 3)]
			box(props, "ShelfBox", p.xWall + p.s * 0.3, p.xWall + p.s * 2.7, by, by + 2, bz, bz + 2.6, Color3.fromRGB(120, 100, 70), MAT_CARDBOARD, false, 0)
		end
	end
end

local function buildCrate(props: Instance, p: any)
	local fp = p.fp
	box(props, "Crate", fp.x0, fp.x1, 0, 5, fp.z0, fp.z1, COL.wood, Enum.Material.WoodPlanks, true, 0)
	if p.stacked then
		box(props, "Crate", fp.x0 + 0.8, fp.x1 - 1.2, 5, 8.5, fp.z0 + 0.6, fp.z1 - 0.9, Color3.fromRGB(80, 64, 44), Enum.Material.WoodPlanks, true, 0)
	end
end

local function buildLockers(props: Instance, p: any)
	local zBack, zFront = p.zWall, p.zWall + p.dir * 2.5
	box(props, "Lockers", p.x0, p.x1, 0, 7.5, zFront, zBack, Color3.fromRGB(84, 100, 92), Enum.Material.Metal, true, 0)
	local lo, hi = math.min(p.x0, p.x1), math.max(p.x0, p.x1)
	local x = lo + 5
	while x < hi - 0.5 do
		box(props, "LockerSeam", x - 0.1, x + 0.1, 0.2, 7.3, zFront + p.dir * 0.1, zFront, COL.darkMetal, MAT_SMOOTH, false, 0)
		x += 5
	end
end

local function hazardAtDoors(props: Instance, room: any)
	for _, entry in ipairs(doorsOf(room)) do
		local d = entry.door
		local half = d.w * 0.5
		local face = d.fixed + entry.dir * HALF_WALL
		if d.axis == "X" then
			box(props, "HazardFloor_Door", d.c - half, d.c + half, 0, 0.06, face, face + entry.dir * 2, COL.hazard, MAT_SMOOTH, false, 0)
		else
			box(props, "HazardFloor_Door", face, face + entry.dir * 2, 0, 0.06, d.c - half, d.c + half, COL.hazard, MAT_SMOOTH, false, 0)
		end
	end
end

-- ── 기계실 ────────────────────────────────────────────────────────────
local function buildMaintenance(zonesFolder: Instance, propsFolder: Instance, room: any)
	local s = room.side
	local zone = makeZone(zonesFolder, room.id)
	local props = ensureFolder(propsFolder, "MaintenanceProps_" .. (room.id:gsub("^Maintenance_", "")))
	buildRoomShell(zone, room, ROOM_LOOK.maintenance, 2)
	local inner = StationLayout.interior(room)
	local aIn = math.min(math.abs(inner.x0), math.abs(inner.x1))
	local aOut = math.max(math.abs(inner.x0), math.abs(inner.x1))

	for _, p in ipairs(propsOf(room.id)) do
		if p.kind == "cabinet" then
			box(props, "ElectricalCabinet", p.xFace, p.xWall, 0, 8, p.z - 3.5, p.z + 3.5, Color3.fromRGB(72, 84, 78), Enum.Material.Metal, true, 0)
			box(props, "CabinetWarning", p.xFace - s * 0.2, p.xFace, 5.5, 6.7, p.z - 0.8, p.z + 0.8, COL.hazard, MAT_SMOOTH, false, 0)
			if p.lit and drng:chance(1 - plan.damage) then
				local lamp = box(props, "CabinetStatusLamp", p.xFace - s * 0.3, p.xFace, 7, 7.4, p.z + 2, p.z + 2.4, Color3.fromRGB(60, 200, 90), Enum.Material.Neon, false, 0)
				addLight(lamp, 0.4, 8, Color3.fromRGB(60, 200, 90))
			end
		elseif p.kind == "shelf" then
			buildShelf(props, p)
		elseif p.kind == "workbench" then
			box(props, "Workbench", p.x0, p.x1, 0, 3.2, p.zWall, p.zWall + 3, COL.wood, Enum.Material.Wood, true, 0)
			box(props, "Pegboard", p.x0, p.x1, 5, 9, p.zWall, p.zWall + 0.3, Color3.fromRGB(110, 96, 74), Enum.Material.Wood, false, 0)
		elseif p.kind == "crate" then
			buildCrate(props, p)
		elseif p.kind == "generator" then
			local fp = p.fp
			box(props, "Generator", fp.x0, fp.x1, 0, 6, fp.z0, fp.z1, Color3.fromRGB(56, 74, 60), Enum.Material.Metal, true, 0)
			box(props, "GeneratorStripe", fp.x0 - 0.1, fp.x1 + 0.1, 4.6, 5.2, fp.z0 - 0.1, fp.z1 + 0.1, COL.hazard, MAT_SMOOTH, false, 0)
			local ex = fp.x1 - 3
			local ez = fp.z1 - 4
			local exhaust = makePart(props, "GeneratorExhaust", Vector3.new(room.h - 6, 1.2, 1.2), toWorldCFrame(CFrame.new(ex, 6 + (room.h - 6) * 0.5, ez) * CFrame.Angles(0, 0, math.rad(90))), COL.rust, Enum.Material.CorrodedMetal, true, 0)
			exhaust.Shape = Enum.PartType.Cylinder
		end
	end

	-- 북쪽 벽 배관 + 바깥 벽 배관 (장식, 천장 근처)
	local spanX = aOut - aIn
	for i, pz in ipairs({ inner.z0 + 0.9, inner.z0 + 2.1 }) do
		local pipe = makePart(props, "Pipe_N_" .. i, Vector3.new(spanX, 0.9, 0.9), toWorldCFrame(CFrame.new(s * (aIn + aOut) / 2, 15, pz)), i == 1 and COL.rust or Color3.fromRGB(70, 90, 100), Enum.Material.CorrodedMetal, false, 0)
		pipe.Shape = Enum.PartType.Cylinder
	end
	local spanZ = inner.z1 - inner.z0
	local ePipe = makePart(props, "Pipe_E", Vector3.new(spanZ, 1, 1), toWorldCFrame(CFrame.new(s * (aOut - 0.9), 13, (inner.z0 + inner.z1) / 2) * CFrame.Angles(0, math.rad(90), 0)), COL.rust, Enum.Material.CorrodedMetal, false, 0)
	ePipe.Shape = Enum.PartType.Cylinder

	hazardAtDoors(props, room)
	for i, b in ipairs(room.bulbs or {}) do
		hangingBulb(props, string.format("MaintBulb_%d", i), b.x, b.z, room.h, b.lit)
	end
	scatterGrime(props, 12, inner.x0 + 4, inner.x1 - 4, inner.z0 + 4, inner.z1 - 4)
end

-- ── 관계자 통로 ───────────────────────────────────────────────────────
local function buildCorridor(zonesFolder: Instance, propsFolder: Instance, room: any)
	local s = room.side
	local zone = makeZone(zonesFolder, room.id)
	local props = ensureFolder(propsFolder, "CorridorProps_" .. (s > 0 and "East" or "West"))
	buildRoomShell(zone, room, ROOM_LOOK.corridor, 2)
	local inner = StationLayout.interior(room)
	local zMid = (inner.z0 + inner.z1) / 2
	local aIn = math.min(math.abs(inner.x0), math.abs(inner.x1))
	local aOut = math.max(math.abs(inner.x0), math.abs(inner.x1))

	local i = 0
	local lx = aIn + 12
	while lx <= aOut - 8 do
		i += 1
		ceilingLamp(props, string.format("CorridorLamp_%d", i), s * lx, zMid, room.h, 6, lampState(), 0.8, 26)
		lx += 25
	end
	for k, pz in ipairs({ inner.z0 + 0.7, inner.z0 + 2.1 }) do
		local pipe = makePart(props, "CorridorPipe_" .. k, Vector3.new(aOut - aIn, 1, 1), toWorldCFrame(CFrame.new(s * (aIn + aOut) / 2, 14.6, pz)), k == 1 and Color3.fromRGB(70, 90, 100) or COL.rust, Enum.Material.CorrodedMetal, false, 0)
		pipe.Shape = Enum.PartType.Cylinder
	end
	for _, p in ipairs(propsOf(room.id, "lockers")) do
		buildLockers(props, p)
	end
	for _ = 1, 6 do
		local sxa = drng:range(aIn + 4, aOut - 12)
		if wallFree("X", room.z0, s * sxa, s * (sxa + 8)) then
			makeSign(props, "StaffOnlySign", s * sxa, s * (sxa + 8), 8, 10, inner.z0 + 0.3, inner.z0 + 0.7, { Enum.NormalId.Back }, Color3.fromRGB(150, 30, 26), COL.signText, "관계자 외 출입금지\nSTAFF ONLY", nil)
			break
		end
	end
	scatterGrime(props, 6, inner.x0 + 3, inner.x1 - 3, inner.z0 + 3, inner.z1 - 3)
end

-- ── 옆방 (창고 / 직원 휴게실 / 화장실) ─────────────────────────────────
local SIDE_ROOM_SIGN = {
	Storage = "창고  STORAGE",
	StaffRoom = "직원 휴게실  STAFF ROOM",
	Restroom = "화장실  RESTROOM",
}

local function buildSideRoom(zonesFolder: Instance, propsFolder: Instance, room: any)
	local s = room.side
	local zone = makeZone(zonesFolder, room.id)
	local props = ensureFolder(propsFolder, "SideRoomProps_" .. (s > 0 and "East" or "West"))
	local look = room.variant == "Storage" and ROOM_LOOK.storage or ROOM_LOOK.sideroom
	buildRoomShell(zone, room, look, 2)
	local inner = StationLayout.interior(room)
	local cx, cz = (inner.x0 + inner.x1) / 2, (inner.z0 + inner.z1) / 2

	for _, p in ipairs(propsOf(room.id)) do
		if p.kind == "shelf" then
			buildShelf(props, p)
		elseif p.kind == "crate" then
			buildCrate(props, p)
		elseif p.kind == "lockers" then
			buildLockers(props, p)
		elseif p.kind == "table" then
			local fp = p.fp
			box(props, "Table", fp.x0, fp.x1, 2.6, 3, fp.z0, fp.z1, COL.wood, Enum.Material.Wood, true, 0)
			for _, c in ipairs({ { fp.x0 + 0.4, fp.z0 + 0.4 }, { fp.x1 - 0.4, fp.z0 + 0.4 }, { fp.x0 + 0.4, fp.z1 - 0.4 }, { fp.x1 - 0.4, fp.z1 - 0.4 } }) do
				box(props, "TableLeg", c[1] - 0.2, c[1] + 0.2, 0, 2.6, c[2] - 0.2, c[2] + 0.2, COL.darkMetal, Enum.Material.Metal, true, 0)
			end
		elseif p.kind == "stalls" then
			-- 칸막이: 바깥 벽에서 안쪽으로 6, 5 studs 간격
			local x0, x1 = p.xWall, p.xWall - s * 6
			local z = p.z0
			while z <= p.z1 + 0.01 do
				box(props, "StallPartition", x0, x1, 0.4, 7, z - 0.15, z + 0.15, Color3.fromRGB(150, 160, 156), MAT_SMOOTH, true, 0)
				z += 5
			end
			box(props, "StallFront", x1, x1 + s * 0.2, 0.4, 7, p.z0, p.z1, Color3.fromRGB(150, 160, 156), MAT_SMOOTH, true, 0)
		end
	end

	if room.variant == "Restroom" and wallFree("X", room.z0, inner.x0 + 3, inner.x0 + 11) then
		local mirror = box(props, "Mirror", inner.x0 + 4, inner.x0 + 10, 4, 7, inner.z0, inner.z0 + 0.15, Color3.fromRGB(150, 170, 175), Enum.Material.Glass, false, 0.2)
		mirror.Reflectance = 0.4
	end
	local state = lampState()
	ceilingLamp(props, "SideRoomLamp", cx, cz, room.h, 6, state, 0.7, 22)

	-- 대합실 쪽 문 위 표지 (대합실 벽면)
	for _, entry in ipairs(doorsOf(room)) do
		local d = entry.door
		if plan.roomById[entry.other].kind == "concourse" then
			local face = d.fixed - entry.dir * HALF_WALL
			makeSign(props, "SideRoomSign", face - entry.dir * 0.4, face, 16.1, 17.8, d.c - 6, d.c + 6, { faceX(-entry.dir) }, COL.signNavy, COL.signText, SIDE_ROOM_SIGN[room.variant] or "STAFF", 0.5)
		end
	end
	scatterGrime(props, 4, inner.x0 + 3, inner.x1 - 3, inner.z0 + 3, inner.z1 - 3)
end

-- ── 대합실 ────────────────────────────────────────────────────────────
local function buildOffice(props: Instance, p: any)
	local fp = p.fp
	local face = p.sx > 0 and fp.x0 or fp.x1
	local out = -p.sx
	local zm = (fp.z0 + fp.z1) / 2
	box(props, "StationOffice", fp.x0, fp.x1, 0, 10, fp.z0, fp.z1, Color3.fromRGB(150, 156, 150), MAT_TILE, true, 0)
	local window = box(props, "StationOfficeWindow", face, face + out * 0.2, 3.5, 7.5, zm - 5, zm + 5, Color3.fromRGB(60, 80, 84), Enum.Material.Glass, false, 0.35)
	if drng:chance(1 - plan.damage) then
		addLight(window, 0.45, 12, Color3.fromRGB(240, 220, 180))
	end
	box(props, "StationOfficeCounter", face, face + out * 1, 3.2, 3.5, zm - 5, zm + 5, COL.darkMetal, Enum.Material.Metal, true, 0)
	box(props, "StationOfficeDoor", face, face + out * 0.15, 0, 7, zm + 5.5, zm + 7.5, Color3.fromRGB(70, 76, 80), Enum.Material.Metal, false, 0)
	makeSign(props, "StationOfficeSign", face, face + out * 0.3, 8, 9.6, zm - 5, zm + 5, { faceX(out) }, COL.signNavy, COL.signText, "역무실  STATION OFFICE", 0.6)
end

local function buildKiosk(props: Instance, p: any)
	local fp = p.fp
	local face = p.sx > 0 and fp.x0 or fp.x1
	local out = -p.sx
	box(props, "Kiosk", fp.x0, fp.x1, 0, 9, fp.z0, fp.z1, Color3.fromRGB(120, 112, 100), Enum.Material.Concrete, true, 0)
	box(props, "KioskShutter", face, face + out * 0.2, 0, 6.5, fp.z0 + 1.5, fp.z1 - 1.5, Color3.fromRGB(96, 98, 100), Enum.Material.CorrodedMetal, false, 0)
	makeSign(props, "KioskSign", face + out * 0.2, face + out * 0.4, 7, 8.6, fp.z0 + 1.5, fp.z1 - 1.5, { faceX(out) }, Color3.fromRGB(70, 40, 36), Color3.fromRGB(170, 160, 150), "매점  STORE", nil)
end

local function buildTickets(props: Instance, p: any)
	for _, dx in ipairs({ -6, 0, 6 }) do
		local tx = p.x + dx
		box(props, "TicketMachine", tx - 2, tx + 2, 0, 6.5, p.zBack - 2.5, p.zBack, Color3.fromRGB(78, 84, 92), Enum.Material.Metal, true, 0)
		makeSign(props, "TicketScreen", tx - 1.5, tx + 1.5, 3.4, 5.6, p.zBack - 2.6, p.zBack - 2.5, { Enum.NormalId.Front }, Color3.fromRGB(30, 64, 70), Color3.fromRGB(190, 230, 220), "승차권\nTICKETS", 0.45)
		box(props, "TicketSlot", tx - 1.2, tx + 1.2, 2, 2.5, p.zBack - 2.65, p.zBack - 2.5, Color3.fromRGB(20, 20, 22), MAT_SMOOTH, false, 0)
	end
end

local function buildConcourse(zonesFolder: Instance, propsFolder: Instance, room: any)
	local conc = makeZone(zonesFolder, "Concourse")
	local props = ensureFolder(propsFolder, "ConcourseProps")
	buildRoomShell(conc, room, ROOM_LOOK.concourse, 2)
	local inner = StationLayout.interior(room)
	local cx = (room.x0 + room.x1) / 2

	local pillars = ensureFolder(conc, "Pillars")
	local counts = {}
	for _, p in ipairs(propsOf(room.id)) do
		counts[p.kind] = (counts[p.kind] or 0) + 1
		local n = counts[p.kind]
		if p.kind == "pillar" then
			stationPillar(pillars, string.format("Pillar_%d_%d", p.x, p.z), p.x, p.z, H.concourse)
		elseif p.kind == "office" then
			buildOffice(props, p)
		elseif p.kind == "kiosk" then
			buildKiosk(props, p)
		elseif p.kind == "tickets" then
			buildTickets(props, p)
		elseif p.kind == "bench" then
			bench(props, "ConcourseBench_" .. n, p.x, p.z, p.yaw)
		elseif p.kind == "trash" then
			trashBin(props, "ConcourseBin_" .. n, p.x, p.z)
		end
	end

	-- 문 위치를 따라가는 안내 표지 / 점자 블록
	local mainDoor, gateDoor = nil, nil
	for _, entry in ipairs(doorsOf(room)) do
		local d = entry.door
		local other = plan.roomById[entry.other]
		if other.kind == "platform" and (mainDoor == nil or d.w > mainDoor.w) then
			mainDoor = d
		elseif other.kind == "gate" then
			gateDoor = d
		elseif other.kind == "corridor" then
			-- 관계자 통로 문 위 (인방 Y 16~18, 대합실 벽면: entry.dir = 대합실 안쪽 방향)
			local face = d.fixed + entry.dir * HALF_WALL
			makeSign(props, "StaffPassageSign", face, face + entry.dir * 0.4, 16.1, 17.8, d.c - 8, d.c + 8, { faceX(entry.dir) }, COL.signNavy, COL.signText, "관계자 통로 · 기계실  STAFF", 0.5)
		end
	end
	local signZ0 = room.z0 + 6
	local signZ1 = room.z1 - 6
	local mx = mainDoor and mainDoor.c or cx
	local gx = gateDoor and gateDoor.c or cx
	makeSign(props, "ConcourseSign_Platform", mx - 7, mx + 7, 13, 15.2, signZ0 - 0.25, signZ0 + 0.25, { Enum.NormalId.Front, Enum.NormalId.Back }, COL.signNavy, COL.signText, "1  승강장  PLATFORM", 0.7)
	makeSign(props, "ConcourseSign_Gates", gx - 8, gx + 8, 13, 15.2, signZ1 - 0.25, signZ1 + 0.25, { Enum.NormalId.Front, Enum.NormalId.Back }, COL.exitGreen, COL.signText, "개찰구 · 출구  GATES / EXIT", 1.0)
	for _, sgn in ipairs({ { x = mx, z = signZ0 }, { x = gx, z = signZ1 } }) do
		for _, rx in ipairs({ -5, 5 }) do
			box(props, "SignRod", sgn.x + rx - 0.12, sgn.x + rx + 0.12, 15.2, H.concourse, sgn.z - 0.12, sgn.z + 0.12, COL.darkMetal, Enum.Material.Metal, false, 0)
		end
	end

	-- 점자 블록: 승강장 출입구 -> 개찰구 (ㄱ자)
	local midZ = round((room.z0 + room.z1) / 2)
	local function strip(x0: number, x1: number, z0: number, z1: number)
		local g = box(props, "GuideStrip", x0, x1, 0, 0.1, z0, z1, COL.tactile, Enum.Material.DiamondPlate, false, 0)
		g.CanQuery = false
	end
	strip(mx - 0.75, mx + 0.75, inner.z0 + 0.5, midZ + 0.75)
	if math.abs(gx - mx) > 1.5 then
		strip(math.min(mx, gx) - 0.75, math.max(mx, gx) + 0.75, midZ - 0.75, midZ + 0.75)
	end
	strip(gx - 0.75, gx + 0.75, midZ - 0.75, inner.z1 - 0.5)

	-- 노선도 / 광고 (옆벽, 문 없는 자리)
	local routeNames, routeCurrent = routeStations(plan.station)
	local placedMap = false
	local ads = 0
	for _, s in ipairs(drng:shuffle({ 1, -1 })) do
		local face = s > 0 and inner.x1 or inner.x0
		local wallX = s > 0 and room.x1 or room.x0
		local textFace = faceX(-s)
		local z = inner.z0 + 18
		while z <= inner.z1 - 14 do
			if not placedMap and wallFree("Z", wallX, z, z + 22) and spotFree(face - s * 1, face, z, z + 22) then
				local map = box(props, "RouteMap", face - s * 0.7, face - s * 0.3, 5, 12, z, z + 22, Color3.fromRGB(206, 210, 202), MAT_SMOOTH, false, 0)
				attachRouteMap(map, textFace, routeNames, routeCurrent)
				placedMap = true
				z += 30
			elseif ads < 3 and wallFree("Z", wallX, z, z + 12) and spotFree(face - s * 1, face, z, z + 12) and drng:chance(0.5) then
				lightBox(props, "ConcourseAd", face - s * 0.8, face - s * 0.3, 5, 11, z, z + 12, textFace, adText(), Color3.fromRGB(196, 198, 186), drng:chance(0.6 - plan.damage * 0.5))
				ads += 1
				z += 20
			else
				z += 6
			end
		end
	end

	-- 천장 조명 격자
	local halfW = (room.x1 - room.x0) / 2
	local li = 0
	local lz = room.z0 + 14
	while lz <= room.z1 - 8 do
		li += 1
		local lj = 0
		local lx = cx - math.floor((halfW - 12) / 28) * 28
		while lx <= cx + halfW - 12 do
			lj += 1
			ceilingLamp(props, string.format("ConcourseLamp_%d_%d", li, lj), lx, lz, H.concourse, 6, lampState(), 0.9, 28)
			lx += 28
		end
		lz += 27
	end

	scatterGrime(props, 20, inner.x0 + 4, inner.x1 - 4, inner.z0 + 18, inner.z1 - 6)
end

-- ── 개찰구 ────────────────────────────────────────────────────────────
local function buildGate(zonesFolder: Instance, propsFolder: Instance, room: any)
	local gate = makeZone(zonesFolder, "EntranceGate")
	local props = ensureFolder(propsFolder, "GateProps")
	buildRoomShell(gate, room, ROOM_LOOK.gate, 2)
	local inner = StationLayout.interior(room)
	local info = plan.gateInfo
	local gx, tz = info.x, info.turnstileZ

	-- 개찰구 열: 좌우 뱅크 + 가운데 넓은 직원/휠체어 통로
	local turnstiles = ensureFolder(propsFolder, "GateTurnstiles")
	local stairsFolder = ensureFolder(props, "ExitStairs")
	for _, p in ipairs(propsOf(room.id)) do
		if p.kind == "turnstile" then
			local x = p.x
			box(turnstiles, "Turnstile", x - 0.6, x + 0.6, 0, 3.4, tz - 2.25, tz + 2.25, Color3.fromRGB(68, 76, 86), Enum.Material.Metal, true, 0)
			local status = box(turnstiles, "TurnstileLamp", x - 0.3, x + 0.3, 3.4, 3.5, tz - 1.5, tz - 0.7, p.red and Color3.fromRGB(200, 40, 30) or Color3.fromRGB(60, 200, 90), Enum.Material.Neon, false, 0)
			decor(status)
			if p.arm then
				local arm = box(turnstiles, "TurnstileArm", x + p.s * 0.6, x + p.s * 2.2, 2.6, 2.8, tz - 0.1, tz + 0.1, Color3.fromRGB(170, 174, 178), Enum.Material.Metal, false, 0)
				decor(arm)
			end
		elseif p.kind == "staffpost" then
			box(turnstiles, "StaffGatePost", gx + p.s * 8.4, gx + p.s * 9.6, 0, 4, tz - 0.6, tz + 0.6, Color3.fromRGB(68, 76, 86), Enum.Material.Metal, true, 0)
			local panel = box(turnstiles, "StaffGatePanel", gx + p.s * 8.1, gx + p.s * 8.3, 0.8, 3.6, tz + 0.6, tz + 4.6, Color3.fromRGB(120, 145, 165), Enum.Material.Glass, false, 0.5)
			decor(panel)
		elseif p.kind == "stairs" then
			-- 출구 계단 (장식, 단 높이 1) + 닫힌 셔터
			local z1 = p.zWall
			for i = 1, 7 do
				local z0 = z1 - 12 + (i - 1) * 1.5
				box(stairsFolder, "Step_" .. i, p.x0, p.x1, i - 1, i, z0, z1, Color3.fromRGB(96, 98, 96), Enum.Material.Concrete, true, 0)
				box(stairsFolder, "StepNosing_" .. i, p.x0, p.x1, i - 0.08, i + 0.02, z0, z0 + 0.3, COL.tactile, MAT_SMOOTH, false, 0)
			end
			local railX = p.st > 0 and (p.x0 - 0.25) or (p.x1 + 0.25)
			for _, post in ipairs({ { z = z1 - 11.5, y = 1 }, { z = z1 - 6.5, y = 4 }, { z = z1 - 1.5, y = 7 } }) do
				box(stairsFolder, "RailPost", railX - 0.15, railX + 0.15, 0, post.y + 3.5, post.z - 0.15, post.z + 0.15, COL.metal, Enum.Material.Metal, true, 0)
			end
			local railLen = math.sqrt(10 * 10 + 6 * 6)
			makePart(stairsFolder, "Handrail", Vector3.new(0.3, 0.3, railLen), toWorldCFrame(CFrame.new(railX, 7.5, z1 - 6.5) * CFrame.Angles(-math.atan(6 / 10), 0, 0)), COL.metal, Enum.Material.Metal, true, 0)
			rollShutter(stairsFolder, "ExitShutter_1", p.x0, p.x1, 7, 15.4, z1, -1)
			local mid = (p.x0 + p.x1) / 2
			makeSign(props, "ExitSign_1", mid - 5, mid + 5, 16.7, 17.9, z1 - 0.7, z1 - 0.3, { Enum.NormalId.Front }, COL.exitGreen, COL.signText, "출구 1  EXIT", 1.1)
		elseif p.kind == "shutter" then
			rollShutter(props, "ExitShutter_2", p.x0, p.x1, 0, 12, p.zWall, -1)
			local mid = (p.x0 + p.x1) / 2
			makeSign(props, "ExitSign_2", mid - 8, mid + 8, 14.2, 16, p.zWall - 0.7, p.zWall - 0.3, { Enum.NormalId.Front }, COL.exitGreen, COL.signText, "출구 2  EXIT", 1.1)
		elseif p.kind == "faremachine" then
			box(props, "FareAdjustMachine", p.xWall, p.xWall + p.dir * 2.4, 0, 6, p.z0, p.z1, Color3.fromRGB(78, 84, 92), Enum.Material.Metal, true, 0)
			local sf = p.xWall + p.dir * 2.4
			makeSign(props, "FareAdjustScreen", sf, sf + p.dir * 0.1, 3.4, 5.4, p.z0 + 0.5, p.z1 - 0.5, { faceX(p.dir) }, Color3.fromRGB(30, 64, 70), Color3.fromRGB(190, 230, 220), "정산기", 0.4)
		end
	end
	makeSign(turnstiles, "StaffGateSign", gx - 7, gx + 7, 12, 13.6, tz - 0.25, tz + 0.25, { Enum.NormalId.Front, Enum.NormalId.Back }, COL.signNavy, COL.signText, "넓은 통로 · 직원  WIDE GATE", 0.6)
	for _, rx in ipairs({ -6, 6 }) do
		box(turnstiles, "SignRod", gx + rx - 0.12, gx + rx + 0.12, 13.6, H.gate, tz - 0.12, tz + 0.12, COL.darkMetal, Enum.Material.Metal, false, 0)
	end

	-- 옆벽 광고 (문/소품 없는 자리)
	for _, s in ipairs({ 1, -1 }) do
		local face = s > 0 and inner.x1 or inner.x0
		local wallX = s > 0 and room.x1 or room.x0
		for _ = 1, 4 do
			local z = drng:range(tz + 4, inner.z1 - 16)
			if wallFree("Z", wallX, z, z + 10) and spotFree(face - s * 1, face, z, z + 10) then
				lightBox(props, "GateAd", face - s * 0.8, face - s * 0.3, 5, 11, z, z + 10, faceX(-s), adText(), Color3.fromRGB(196, 196, 184), drng:chance(0.5))
				break
			end
		end
	end

	for i, lz in ipairs({ room.z0 + 7, room.z0 + 32 }) do
		for j, dx in ipairs({ -20, 0, 20 }) do
			ceilingLamp(props, string.format("GateLamp_%d_%d", i, j), gx + dx, lz, H.gate, 6, lampState(), 1.0, 26)
		end
	end

	scatterGrime(props, 10, inner.x0 + 4, inner.x1 - 4, inner.z0 + 4, inner.z1 - 16)
	return gate
end

-- ── 스폰 지점 / 앵커 ──────────────────────────────────────────────────
local function addLootSpawn(lootSpawnsFolder: Instance, name: string, x: number, z: number, pool: string, chance: number)
	local cf = toWorldCFrame(CFrame.new(x, 0.2, z))
	local p = makePart(lootSpawnsFolder, name, Vector3.new(2.5, 0.4, 2.5), cf, Color3.fromRGB(90, 180, 120), Enum.Material.SmoothPlastic, false, 1)
	p:SetAttribute("LootPool", pool)
	p:SetAttribute("SpawnChance", chance)
end

local function addMonsterSpawn(monsterSpawnsFolder: Instance, name: string, x: number, z: number, patrolRadius: number)
	local cf = toWorldCFrame(CFrame.new(x, 0.25, z))
	local p = makePart(monsterSpawnsFolder, name, Vector3.new(3.5, 0.5, 3.5), cf, Color3.fromRGB(200, 60, 60), Enum.Material.SmoothPlastic, false, 1)
	p:SetAttribute("MonsterName", "BlindMonster")
	p:SetAttribute("PatrolRadius", patrolRadius)
end

-- 바닥 유리 조각 더미: 투명한 판정 파트(태그 "GlassTrap") + 눈에 보이는 파편들. 밟기 처리는 GlassTrapManager.
local function addGlassPatch(folder: Instance, name: string, x: number, z: number, yaw: number)
	local size = StationLayout.GLASS_SIZE
	local center = CFrame.new(x, 0, z) * CFrame.Angles(0, math.rad(yaw), 0)
	local patch = makePart(folder, name, Vector3.new(size, 0.1, size), toWorldCFrame(center * CFrame.new(0, 0.05, 0)), Color3.fromRGB(170, 200, 210), Enum.Material.Glass, false, 1) -- 판정용: 조각만 보인다
	patch.CanQuery = false
	patch.CanTouch = false
	patch.CastShadow = false

	local reach = size / 2 - 0.5
	for _ = 1, 14 do
		local length = drng:range(0.5, 1.4)
		local offset = CFrame.new(drng:range(-reach, reach), drng:range(0.14, 0.24), drng:range(-reach, reach))
		-- 쐐기를 옆으로 눕힌다 (얇은 면이 위 = 바닥에 떨어진 파편)
		local tilt = CFrame.Angles(0, math.rad(drng:range(0, 360)), 0)
			* CFrame.Angles(math.rad(drng:range(-18, 18)), 0, math.rad(90))
		local shard = makeWedge(patch, "Shard", Vector3.new(0.1, length, length * drng:range(0.4, 0.8)), toWorldCFrame(center * offset * tilt), Color3.fromRGB(205, 232, 242), Enum.Material.Glass)
		shard.Transparency = 0.2
		shard.Reflectance = 0.35
		shard.CanCollide = false
		shard.CanQuery = false
		shard.CanTouch = false
		shard.CastShadow = false
	end
	CollectionService:AddTag(patch, "GlassTrap")
end

-- 정차 앵커는 처음 한 번만 만들고 계속 같은 파트를 쓴다 (TrainMovementServer/PSDAlignToTrain이 붙잡고 있음).
-- StopCFrame은 값이 바뀔 때만 다시 쓴다 (쓰면 TrainMovementServer가 열차를 다시 세운다).
local function placeTrainStopAnchor(propsFolder: Instance, existing: BasePart?): BasePart
	local stopCFrame = toWorldCFrame(CFrame.new(0, 0, TRACK_Z))
	local stopMarker = existing
	if not stopMarker then
		stopMarker = makePart(propsFolder, "TrainStopAnchor", Vector3.new(2, 0.5, 2), stopCFrame, Color3.fromRGB(70, 190, 255), Enum.Material.Neon, false, 1)
	else
		stopMarker.CFrame = stopCFrame
	end
	local current = stopMarker:GetAttribute("StopCFrame")
	if typeof(current) ~= "CFrame" or (current.Position - stopCFrame.Position).Magnitude > 0.01 then
		stopMarker:SetAttribute("StopCFrame", stopCFrame)
	end
	return stopMarker :: BasePart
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

local building = false
local pendingShiftOrigin: Vector3? = nil

local function shiftStationMapTo(newOrigin: Vector3)
	if building then
		-- 짓는 중에는 옛/새 좌표가 섞이지 않게, 다 지은 뒤 옮긴다
		pendingShiftOrigin = newOrigin
		return
	end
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

-- ── 역 하나 짓기 ──────────────────────────────────────────────────────
local requestedStation = 0
local queuedStation: number? = nil
local anchorHooked: BasePart? = nil

local function hookAnchor(anchor: BasePart)
	if anchorHooked == anchor then
		return
	end
	anchorHooked = anchor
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

local function newSeed(): number
	if FORCED_SEED then
		return FORCED_SEED
	end
	return seedSource:NextInteger(1, 2147483646)
end

-- 새 내용을 부모 없는 폴더에 다 짓는다 (복제/물리 비용 없음, 플레이어에게 반쯤 지은 맵이 보이지 않음)
local function buildContents(staging: Folder, existingAnchor: BasePart?): BasePart
	local zonesFolder = ensureFolder(staging, "Zones")
	ensureFolder(staging, "Connectors")
	local lootSpawnsFolder = ensureFolder(staging, "LootSpawns")
	local monsterSpawnsFolder = ensureFolder(staging, "MonsterSpawns")
	local extractionFolder = ensureFolder(staging, "ExtractionZone")
	local propsFolder = ensureFolder(staging, "LightingProps")
	local _customModules = ServerStorage:FindFirstChild(MODULE_FOLDER_NAME)

	-- 1. 도착 승강장 (선로 중심 = 맵 로컬 원점, 기준: ARRIVAL_ORIGIN + 90도 회전)
	local platformRoom = plan.roomById.ArrivalPlatform
	buildArrivalPlatform(zonesFolder, platformRoom)
	local anchor = placeTrainStopAnchor(propsFolder, existingAnchor)
	if not existingAnchor then
		ensureFolder(propsFolder, "PlatformScreenDoors")
	end
	buildPlatformProps(propsFolder, platformRoom)

	-- 2. 나머지 방 (배치에 있는 것만)
	for _, room in ipairs(plan.rooms) do
		if room.kind == "tunnel" then
			buildTunnel(zonesFolder, room)
		elseif room.kind == "maintenance" then
			buildMaintenance(zonesFolder, propsFolder, room)
		elseif room.kind == "corridor" then
			buildCorridor(zonesFolder, propsFolder, room)
		elseif room.kind == "sideroom" then
			buildSideRoom(zonesFolder, propsFolder, room)
		elseif room.kind == "concourse" then
			buildConcourse(zonesFolder, propsFolder, room)
		elseif room.kind == "gate" then
			buildGate(zonesFolder, propsFolder, room)
		end
	end

	-- 3. 회수 거점
	makePart(
		extractionFolder,
		"Trigger",
		Vector3.new(26, 10, 8),
		toWorldCFrame(CFrame.new(plan.extraction.x, 5, plan.extraction.z)),
		Color3.fromRGB(70, 220, 140),
		Enum.Material.ForceField,
		false,
		0.85
	)

	-- 4. 바닥 유리 조각
	local glassFolder = ensureFolder(staging, "GlassShards")
	for i, g in ipairs(plan.glass) do
		addGlassPatch(glassFolder, string.format("GlassPatch_%02d", i), g.x, g.z, g.yaw)
	end

	-- 5. 아이템 / 괴물 스폰 지점
	for i, entry in ipairs(plan.loot) do
		addLootSpawn(lootSpawnsFolder, string.format("Spawn_%02d", i), entry.x, entry.z, entry.pool, entry.chance)
	end
	for i, m in ipairs(plan.monsterSpawns) do
		addMonsterSpawn(monsterSpawnsFolder, string.format("MonsterSpawn_%02d", i), m.x, m.z, m.patrolRadius)
	end
	return anchor
end

local function buildStation(stationNumber: number, isFirst: boolean)
	building = true
	requestedStation = math.max(requestedStation, stationNumber)

	local stationMap = Workspace:FindFirstChild("StationMap")
	if isFirst then
		if stationMap then
			stationMap:Destroy()
			stationMap = nil
		end
		ARRIVAL_ORIGIN = resolveArrivalAnchorPosition()
		ARRIVAL_BASE_CF = CFrame.new(ARRIVAL_ORIGIN)
		currentPivotCF = CFrame.new(ARRIVAL_ORIGIN) * MAP_ROTATION
	end

	local seed = newSeed()
	local startedAt = os.clock()
	plan = StationLayout.plan(seed, stationNumber)
	drng = StationLayout.newRng(seed, 7919)
	StationDetail.begin(StationLayout.newRng(seed, 104729))
	partCount = 0
	yieldDuringBuild = true

	-- 지금 쓰는 앵커 (다시 지어도 같은 파트)
	local oldProps = stationMap and stationMap:FindFirstChild("LightingProps")
	local existingAnchor = oldProps and oldProps:FindFirstChild("TrainStopAnchor")
	if existingAnchor and not existingAnchor:IsA("BasePart") then
		existingAnchor = nil
	end

	local staging = Instance.new("Folder")
	staging.Name = "StationMap_Staging"
	local ok, result = pcall(buildContents, staging, existingAnchor :: BasePart?)
	yieldDuringBuild = false
	if not ok then
		warn(string.format("[StationMapGenerator] %d역 (시드 %d) 짓기 실패, 이전 맵 유지: %s", stationNumber, seed, tostring(result)))
		staging:Destroy()
		building = false
		return
	end
	local anchor: BasePart = result

	-- ── 교체: 여기서부터 yield 없음 (한 프레임 안에 옛 맵 -> 새 맵) ──
	stationMap = Workspace:FindFirstChild("StationMap")
	if not (stationMap and stationMap:IsA("Folder")) then
		stationMap = Instance.new("Folder")
		stationMap.Name = "StationMap"
	end
	local newProps = staging:FindFirstChild("LightingProps") :: Folder
	oldProps = stationMap:FindFirstChild("LightingProps")
	if oldProps then
		local oldPsd = oldProps:FindFirstChild("PlatformScreenDoors")
		if oldPsd then
			oldPsd.Parent = newProps
		end
	end
	if anchor.Parent ~= newProps then
		anchor.Parent = newProps
	end
	for _, child in ipairs(stationMap:GetChildren()) do
		child:Destroy()
	end
	ensureFolder(newProps, "PlatformScreenDoors")
	for _, child in ipairs(staging:GetChildren()) do
		child.Parent = stationMap
	end
	staging:Destroy()

	stationMap:SetAttribute("Generated", true)
	stationMap:SetAttribute("StationIndex", stationNumber)
	stationMap:SetAttribute("Seed", seed)
	stationMap:SetAttribute("ArrivalPoint", ARRIVAL_ORIGIN)
	stationMap:SetAttribute("YawDeg", MAP_YAW_DEG)
	stationMap:SetAttribute("Damage", plan.damage)
	if stationMap.Parent ~= Workspace then
		stationMap.Parent = Workspace
	end

	local spawn = Workspace:FindFirstChildOfClass("SpawnLocation")
	if not spawn then
		spawn = Instance.new("SpawnLocation")
		spawn.Size = Vector3.new(10, 1, 10)
		spawn.Anchored = true
		spawn.Neutral = true
		spawn.Parent = Workspace
	end
	spawn.CFrame = toWorldCFrame(CFrame.new(plan.spawn.x, 0, plan.spawn.z))
	-- 리스폰 지점일 뿐이므로 보이지도 걸리지도 않게 한다
	spawn.Transparency = 1
	spawn.CanCollide = false
	spawn.CanTouch = false
	spawn.CanQuery = false
	for _, child in ipairs(spawn:GetChildren()) do
		if child:IsA("Decal") then
			child:Destroy()
		end
	end
	-- ── 교체 끝 ──

	hookAnchor(anchor)
	print(string.format("[StationMapGenerator] station %d seed %d built: %d parts", stationNumber, seed, partCount))
	print(string.format("[StationMapGenerator]   방 %d개, 문 %d개, 아이템 후보 %d, 괴물 스폰 %d, 조명 고장 %.2f, %.2fs", #plan.rooms, #plan.doors, #plan.loot, #plan.monsterSpawns, plan.damage, os.clock() - startedAt))

	building = false
	if pendingShiftOrigin then
		local origin = pendingShiftOrigin
		pendingShiftOrigin = nil
		if (origin - ARRIVAL_ORIGIN).Magnitude > 0.5 then
			shiftStationMapTo(origin)
		end
	end
end

-- 짓는 중에 다음 역 요청이 오면 끝난 뒤 가장 최근 역 하나만 짓는다
local workerActive = false
local function requestStation(stationNumber: number)
	if stationNumber <= requestedStation then
		return
	end
	requestedStation = stationNumber
	queuedStation = stationNumber
	if workerActive then
		return
	end
	workerActive = true
	task.spawn(function()
		while queuedStation do
			while building do
				task.wait()
			end
			local target = queuedStation :: number
			queuedStation = nil
			buildStation(target, false)
		end
		workerActive = false
	end)
end

-- ── 열차 상태 감시: 터널 진입(InTunnel) = 다음 역을 짓는다 ──────────────
local function watchTrain()
	local train = require(script.Parent:WaitForChild("WaitForTrain"))()
	local function check()
		local n = tonumber(train:GetAttribute("StationCount")) or 0
		if n <= requestedStation then
			return
		end
		local state = train:GetAttribute("TrainState")
		if state == "InTunnel" then
			requestStation(n)
		elseif state == "Arriving" or state == "Boarding" then
			-- 터널 신호를 놓쳤다: 늦었지만 바로 짓는다 (LootSystem이 옛 맵에 뿌렸을 수 있음)
			warn(string.format("[StationMapGenerator] %d역 터널 진입을 놓쳐 도착 후 다시 짓습니다.", n))
			requestStation(n)
		end
	end
	train:GetAttributeChangedSignal("TrainState"):Connect(check)
	train:GetAttributeChangedSignal("StationCount"):Connect(check)
	while train.Parent do
		task.wait(TRAIN_POLL_SECONDS)
		check()
	end
end

buildStation(1, true)
task.spawn(watchTrain)
