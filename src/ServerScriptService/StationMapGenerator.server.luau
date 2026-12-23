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

local WALL_THICKNESS = 3
local DOOR_HEIGHT = 16

-- ── 선로/승강장 계약 좌표 (TrainMovementServer, PSDAlignToTrain 의존: 바꾸지 말 것) ──
-- 맵 로컬 좌표: 선로 중심선 Z = 0, X 방향으로 뻗음. 열차는 X = 0, Z = +4 (선로 위, 승강장 턱 옆)에 정차한다 (TrainMovementServer의 TRAIN_OFFSET_LOCAL).
local TRACK_Z = 0
local TRACK_HALF_LENGTH = 175 -- 승강장(±100) + 양쪽 터널(±175)
local PIT_HALF_WIDTH = 11
local RAIL_OFFSET = 4.5
local SAFETY_LINE_OFFSET = 11.8

-- ── 방 배치 (맵 로컬, 벽 중심선 기준) ──
-- 승강장   X[-100,100] Z[-14, 86]  높이 24 (선로 위 볼트 천장)
-- 대합실   X[ -75, 75] Z[ 86,196]  높이 18
-- 개찰구   X[ -35, 35] Z[196,246]  높이 18
-- 터널     X[±100,±175] Z[-14, 35] 높이 14
-- 기계실   X[±100,±175] Z[ 35,146] 높이 18
-- 통로     X[ ±75,±175] Z[146,180] 높이 16
local PLAT_H = 24
local CONC_H = 18
local GATE_H = 18
local TUNNEL_H = 14
local MAINT_H = 18
local CORR_H = 16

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

type WallStyle = {
	face: Color3?,
	faceMat: Enum.Material?,
	skirt: Color3?,
	band: Color3?,
	bandY: number?,
	upper: Color3?,
	upperY: number?,
}

type Opening = { c: number, w: number, h: number? }

local STYLE_PLATFORM: WallStyle = { skirt = COL.skirt, band = COL.line, bandY = 8, upper = COL.tileUpper, upperY = 15 }
local STYLE_CONCOURSE: WallStyle = { skirt = COL.skirt, band = COL.line, bandY = 7, upper = COL.tileUpper, upperY = 13 }
local STYLE_CORRIDOR: WallStyle = { skirt = COL.skirt, band = COL.lineDark, bandY = 6 }
local STYLE_MAINT: WallStyle = {
	face = COL.concrete,
	faceMat = Enum.Material.Concrete,
	skirt = COL.rust,
	band = COL.hazard,
	bandY = 3,
}

local partCount = 0
local rng = Random.new(20261223)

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
	partCount += 1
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
	partCount += 1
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

local function addTextGui(part: BasePart, face: Enum.NormalId, text: string, textColor: Color3, glow: number?)
	local gui = Instance.new("SurfaceGui")
	gui.Face = face
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = 30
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
	label.TextScaled = true
	label.TextWrapped = true
	label.Font = Enum.Font.GothamBold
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

local function scatterGrime(parent: Instance, count: number, x0: number, x1: number, z0: number, z1: number)
	if x0 > x1 then
		x0, x1 = x1, x0
	end
	if z0 > z1 then
		z0, z1 = z1, z0
	end
	for i = 1, count do
		local w = rng:NextNumber(2, 7)
		local d = rng:NextNumber(1.5, 5)
		local x = rng:NextNumber(x0 + w * 0.5, x1 - w * 0.5)
		local z = rng:NextNumber(z0 + d * 0.5, z1 - d * 0.5)
		local top = 0.03 + (i % 5) * 0.004
		local stain = box(parent, "Grime", x - w * 0.5, x + w * 0.5, 0, top, z - d * 0.5, z + d * 0.5, COL.grime, MAT_SMOOTH, false, rng:NextNumber(0.4, 0.72))
		decor(stain)
		if i % 6 == 0 then
			-- 물 고인 자국
			stain.Color = Color3.fromRGB(18, 22, 24)
			stain.Reflectance = 0.25
			stain.Transparency = 0.35
		end
	end
end

-- ── 벽 ────────────────────────────────────────────────────────────────
-- axis "X": Z = fixed 에서 X 방향으로 [lo, hi] 구간을 차지 (벽 몸체 실제 범위)
-- axis "Z": X = fixed 에서 Z 방향으로 [lo, hi] 구간을 차지
-- posStyle 은 +축 쪽 면(axis X → +Z, axis Z → +X), negStyle 은 반대 면 장식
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
)
	if e - s < 0.05 or y1 - y0 < 0.05 then
		return
	end
	if axis == "X" then
		box(parent, name, s, e, y0, y1, fixed + off - t * 0.5, fixed + off + t * 0.5, color, mat, collide, 0)
	else
		box(parent, name, fixed + off - t * 0.5, fixed + off + t * 0.5, y0, y1, s, e, color, mat, collide, 0)
	end
end

local function applyWallStyle(
	parent: Instance,
	name: string,
	axis: string,
	fixed: number,
	s: number,
	e: number,
	y0: number,
	y1: number,
	isLintel: boolean,
	sign: number,
	style: WallStyle
)
	local half = WALL_THICKNESS * 0.5
	if style.face then
		wallSlab(parent, name .. "_Face", axis, fixed, s, e, y0, y1, sign * (half + 0.05), 0.1, style.face, style.faceMat or Enum.Material.Concrete, false)
	end
	local off = sign * (half + 0.2)
	if not isLintel then
		if style.skirt then
			wallSlab(parent, name .. "_Skirt", axis, fixed, s, e, 0, 1.2, off, 0.2, style.skirt, MAT_SMOOTH, false)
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

local function buildWall(
	parent: Instance,
	name: string,
	axis: string,
	fixed: number,
	lo: number,
	hi: number,
	height: number,
	openings: { Opening }?,
	mainColor: Color3,
	mainMat: Enum.Material,
	posStyle: WallStyle?,
	negStyle: WallStyle?
)
	if lo > hi then
		lo, hi = hi, lo
	end
	local ops = table.clone(openings or {})
	table.sort(ops, function(a: Opening, b: Opening)
		return a.c < b.c
	end)

	local idx = 0
	local function piece(s: number, e: number, y0: number, y1: number, isLintel: boolean)
		if e - s < 0.05 or y1 - y0 < 0.05 then
			return
		end
		idx += 1
		local pname = string.format("%s_%d", name, idx)
		wallSlab(parent, pname, axis, fixed, s, e, y0, y1, 0, WALL_THICKNESS, mainColor, mainMat, true)
		if posStyle then
			applyWallStyle(parent, pname, axis, fixed, s, e, y0, y1, isLintel, 1, posStyle)
		end
		if negStyle then
			applyWallStyle(parent, pname, axis, fixed, s, e, y0, y1, isLintel, -1, negStyle)
		end
	end

	local cursor = lo
	for _, op in ipairs(ops) do
		local s = op.c - op.w * 0.5
		local e = op.c + op.w * 0.5
		piece(cursor, s, 0, height, false)
		local oh = op.h or DOOR_HEIGHT
		if oh < height then
			piece(s, e, oh, height, true)
		end
		cursor = e
	end
	piece(cursor, hi, 0, height, false)
end

-- 동쪽(s = 1) 기준으로 정의한 면 스타일을 서쪽(s = -1)에서는 뒤집는다 (axis "Z" 벽 전용)
local function mirroredStyles(s: number, eastPos: WallStyle?, eastNeg: WallStyle?): (WallStyle?, WallStyle?)
	if s > 0 then
		return eastPos, eastNeg
	end
	return eastNeg, eastPos
end

local function floorSlab(parent: Instance, x0: number, x1: number, z0: number, z1: number, depth: number, color: Color3, mat: Enum.Material)
	return box(parent, "Floor", x0, x1, -depth, 0, z0, z1, color, mat, true, 0)
end

local function ceilingSlab(parent: Instance, x0: number, x1: number, z0: number, z1: number, height: number)
	return box(parent, "Ceiling", x0, x1, height, height + 1.5, z0, z1, COL.ceiling, Enum.Material.Concrete, true, 0)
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

local function lampState(i: number, j: number): string
	local k = (i * 7 + j * 13) % 17
	if k == 3 then
		return "dead"
	elseif k == 11 then
		return "dim"
	elseif (i + j) % 2 == 0 then
		return "lit"
	end
	return "glow"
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

local function stationPillar(parent: Instance, name: string, x: number, z: number, height: number)
	local h = 2.1
	box(parent, name, x - h, x + h, 0, height, z - h, z + h, COL.tile, MAT_TILE, true, 0)
	box(parent, name .. "_Skirt", x - h - 0.2, x + h + 0.2, 0, 1.2, z - h - 0.2, z + h + 0.2, COL.skirt, MAT_SMOOTH, false, 0)
	box(parent, name .. "_Band", x - h - 0.15, x + h + 0.15, 8, 9.4, z - h - 0.15, z + h + 0.15, COL.line, MAT_SMOOTH, false, 0)
	box(parent, name .. "_Upper", x - h - 0.1, x + h + 0.1, 14, height, z - h - 0.1, z + h + 0.1, COL.tileUpper, Enum.Material.Concrete, false, 0)
end

-- 벤치: yawDeg 0 이면 앉은 사람이 -Z(선로 쪽)를 본다. 등받이는 로컬 +Z.
local function bench(parent: Instance, name: string, x: number, z: number, yawDeg: number)
	local base = CFrame.new(x, 0, z) * CFrame.Angles(0, math.rad(yawDeg), 0)
	local function piece(pn: string, size: Vector3, offset: Vector3, color: Color3, mat: Enum.Material)
		makePart(parent, pn, size, toWorldCFrame(base * CFrame.new(offset)), color, mat, true, 0)
	end
	piece(name .. "_Seat", Vector3.new(6, 0.4, 1.8), Vector3.new(0, 1.7, -0.1), COL.metal, Enum.Material.Metal)
	piece(name .. "_Back", Vector3.new(6, 1.8, 0.3), Vector3.new(0, 2.8, 0.85), COL.metal, Enum.Material.Metal)
	piece(name .. "_LegL", Vector3.new(0.4, 1.5, 1.6), Vector3.new(-2.4, 0.75, 0), COL.darkMetal, Enum.Material.Metal)
	piece(name .. "_LegR", Vector3.new(0.4, 1.5, 1.6), Vector3.new(2.4, 0.75, 0), COL.darkMetal, Enum.Material.Metal)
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
		label.Size = UDim2.fromScale(0.16, 0.2)
		label.Position = UDim2.fromScale(px, 0.64)
		label.BackgroundTransparency = 1
		label.Text = stationName
		label.TextColor3 = Color3.fromRGB(34, 36, 38)
		label.TextScaled = true
		label.Font = Enum.Font.GothamMedium
		label.Parent = bg
	end
end

local ROUTE_STATIONS = { "제1역", "제2역", "제3역", "제4역", "제5역", "종착" }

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

-- ── 승강장 ────────────────────────────────────────────────────────────
local function buildTrack(platformModel: Model)
	local len = TRACK_HALF_LENGTH * 2
	makePart(
		platformModel,
		"TrackPit",
		Vector3.new(len, 1, PIT_HALF_WIDTH * 2),
		toWorldCFrame(CFrame.new(0, -4.5, TRACK_Z)),
		COL.ballast,
		Enum.Material.Slate,
		true,
		0
	)
	for _, railOff in ipairs({ -RAIL_OFFSET, RAIL_OFFSET }) do
		makePart(
			platformModel,
			"Rail",
			Vector3.new(len, 0.6, 0.8),
			toWorldCFrame(CFrame.new(0, -3.6, TRACK_Z + railOff)),
			COL.rail,
			Enum.Material.Metal,
			true,
			0
		)
	end

	-- 제3궤조 (승강장 반대편) + 덮개
	box(platformModel, "ThirdRail", -TRACK_HALF_LENGTH, TRACK_HALF_LENGTH, -3.9, -3.5, TRACK_Z - 7.8, TRACK_Z - 7.2, Color3.fromRGB(92, 96, 100), Enum.Material.Metal, true, 0)
	box(platformModel, "ThirdRailCover", -TRACK_HALF_LENGTH, TRACK_HALF_LENGTH, -3.45, -3.3, TRACK_Z - 8.3, TRACK_Z - 6.7, Color3.fromRGB(150, 128, 60), MAT_SMOOTH, false, 0)

	local ties = ensureFolder(platformModel, "Sleepers")
	local x = -TRACK_HALF_LENGTH + 2.5
	local i = 0
	while x <= TRACK_HALF_LENGTH - 2.5 do
		i += 1
		box(ties, "Sleeper", x - 0.45, x + 0.45, -4.0, -3.7, TRACK_Z - 5.6, TRACK_Z + 5.6, Color3.fromRGB(58, 54, 50), Enum.Material.Concrete, true, 0)
		x += 5
	end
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
	box(folder, "VaultSpandrel", -98.5, 98.5, 17, PLAT_H, TRACK_Z + 12.5, TRACK_Z + 12.9, COL.vault, Enum.Material.Concrete, false, 0)
end

local function buildEscalator(parent: Instance, s: number)
	-- 장식용 정지 에스컬레이터 (울타리로 막혀 있음). s = 1 동쪽, -1 서쪽
	local folder = ensureFolder(parent, s > 0 and "Escalator_East" or "Escalator_West")
	local xLow, xTop = 46, 68
	local rise = 11
	local run = xTop - xLow
	local midX = s * (xLow + xTop) * 0.5
	local yaw = CFrame.Angles(0, s * math.rad(90), 0)

	for i, zc in ipairs({ 76.4, 81.2 }) do
		makeWedge(folder, "EscalatorSteps_" .. i, Vector3.new(3.6, rise, run), toWorldCFrame(CFrame.new(midX, rise * 0.5, zc) * yaw), Color3.fromRGB(70, 72, 76), Enum.Material.DiamondPlate)
	end

	local angle = math.atan(rise / run)
	local slopeLen = math.sqrt(rise * rise + run * run)
	for i, zc in ipairs({ 74.3, 78.8, 83.6 }) do
		local cf = CFrame.new(midX, rise * 0.5 + 1.0, zc) * CFrame.Angles(0, 0, s * angle)
		makePart(folder, "Balustrade_" .. i, Vector3.new(slopeLen, 3.2, 0.6), toWorldCFrame(cf), Color3.fromRGB(140, 146, 150), Enum.Material.Metal, true, 0)
		makePart(folder, "Handrail_" .. i, Vector3.new(slopeLen, 0.3, 0.7), toWorldCFrame(cf * CFrame.new(0, 1.75, 0)), Color3.fromRGB(20, 20, 22), MAT_RUBBER, false, 0)
	end

	-- 위쪽 끝을 감싸는 하우징 + 어둠 속으로 사라지는 입구
	box(folder, "EscalatorHousing", s * xTop, s * 76, 0, PLAT_H, 74, 84.2, COL.tile, MAT_TILE, true, 0)
	box(folder, "EscalatorHousingBand", s * (xTop - 0.15), s * 76, 8, 9.4, 73.85, 84.2, COL.line, MAT_SMOOTH, false, 0)
	box(folder, "EscalatorVoid", s * (xTop - 0.1), s * xTop, 7, 16, 74.6, 83.4, COL.void, MAT_SMOOTH, false, 0)

	-- 아래쪽 출입 차단 게이트 (점검중)
	local gate = box(folder, "OutOfServiceGate", s * (xLow - 0.4), s * (xLow - 0.1), 0, 3.6, 74, 84.2, Color3.fromRGB(150, 124, 40), Enum.Material.Metal, true, 0)
	addTextGui(gate, s > 0 and Enum.NormalId.Left or Enum.NormalId.Right, "점검중\nOUT OF SERVICE", Color3.fromRGB(20, 20, 20), nil)

	makeSign(
		folder,
		"EscalatorSign",
		s * (xLow + 1),
		s * (xLow + 11),
		12.5,
		14.5,
		73.4,
		73.8,
		{ Enum.NormalId.Front },
		COL.signNavy,
		COL.signText,
		"대합실 · 출구  CONCOURSE",
		0.6
	)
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

local function buildArrivalPlatform(zonesFolder: Instance, propsFolder: Instance): Model
	local platformModel = makeZone(zonesFolder, "ArrivalPlatform")

	local staleTrain = propsFolder:FindFirstChild("SubwayTrain")
	if staleTrain then
		staleTrain:Destroy()
	end

	-- 바닥: 선로 북쪽 턱 + 승강장 (윗면 Y = 0, 선로 구덩이 Z[-11, 11] 는 비움)
	floorSlab(platformModel, -100, 100, -14, -PIT_HALF_WIDTH, 5, COL.floorPlat, Enum.Material.Concrete)
	floorSlab(platformModel, -100, 100, PIT_HALF_WIDTH, 86, 5, COL.floorPlat, MAT_TILE)
	ceilingSlab(platformModel, -100, 100, -14, 86, PLAT_H)

	buildTrack(platformModel)
	buildVault(platformModel)

	makePart(
		platformModel,
		"PlatformSafetyLine",
		Vector3.new(200, 0.15, 1.5),
		toWorldCFrame(CFrame.new(0, 0.08, TRACK_Z + SAFETY_LINE_OFFSET)),
		COL.safety,
		Enum.Material.SmoothPlastic,
		false,
		0
	)
	local tactile = box(platformModel, "TactilePaving", -100, 100, 0, 0.12, TRACK_Z + 13.0, TRACK_Z + 14.2, COL.tactile, Enum.Material.DiamondPlate, false, 0)
	tactile.CanQuery = false

	-- 벽
	buildWall(platformModel, "Wall_N", "X", -14, -98.5, 98.5, PLAT_H, nil, COL.tile, MAT_TILE, STYLE_PLATFORM, nil)
	buildWall(platformModel, "Wall_S", "X", 86, -98.5, 98.5, PLAT_H, { { c = 0, w = 28 } }, COL.tile, MAT_TILE, STYLE_CONCOURSE, STYLE_PLATFORM)
	for _, s in ipairs({ 1, -1 }) do
		-- 터널 입구 Z[-12.5, 33.5] (높이 14) + 기계실 문 Z[52, 72]
		local pos, neg = mirroredStyles(s, STYLE_MAINT, STYLE_PLATFORM)
		buildWall(
			platformModel,
			s > 0 and "Wall_E" or "Wall_W",
			"Z",
			s * 100,
			-15.5,
			144.5,
			PLAT_H,
			{ { c = 10.5, w = 46, h = TUNNEL_H }, { c = 62, w = 20 } },
			COL.tile,
			MAT_TILE,
			pos,
			neg
		)
	end

	-- 기둥 2열 (열차 구역 Z[12.5, 31] 밖)
	local pillars = ensureFolder(platformModel, "Pillars")
	local pillarXs = { -84, -56, -28, 0, 28, 56, 84 }
	for _, px in ipairs(pillarXs) do
		stationPillar(pillars, string.format("Pillar_A_%d", px), px, 40, PLAT_H)
		stationPillar(pillars, string.format("Pillar_B_%d", px), px, 62, PLAT_H)
	end
	for _, px in ipairs({ -28, 28 }) do
		-- 소화기함
		box(pillars, "FireCabinet", px - 0.9, px + 0.9, 3.5, 6, 59.3, 59.9, Color3.fromRGB(150, 32, 28), MAT_SMOOTH, false, 0)
	end

	return platformModel
end

local function buildPlatformProps(propsFolder: Instance)
	local furniture = ensureFolder(propsFolder, "PlatformFurniture")
	local lamps = ensureFolder(propsFolder, "PlatformLamps")
	local signs = ensureFolder(propsFolder, "PlatformSigns")
	local decals = ensureFolder(propsFolder, "Grime")

	for i, bx in ipairs({ -70, -42, -14, 14, 42, 70 }) do
		bench(furniture, string.format("Bench_%d", i), bx, 40, 0)
	end
	for i, bx in ipairs({ -84, -28, 28, 84 }) do
		trashBin(furniture, string.format("TrashBin_%d", i), bx, 43.6)
	end
	vendingMachine(furniture, "Vending_1", -28, 84.2, Color3.fromRGB(120, 34, 34), true)
	vendingMachine(furniture, "Vending_2", -22, 84.2, Color3.fromRGB(34, 66, 118), false)
	vendingMachine(furniture, "Vending_3", 22, 84.2, Color3.fromRGB(34, 96, 60), false)
	vendingMachine(furniture, "Vending_4", 28, 84.2, Color3.fromRGB(120, 34, 34), true)
	buildEscalator(furniture, 1)
	buildEscalator(furniture, -1)

	-- 천장 조명 3열
	for j, lz in ipairs({ 22, 50, 72 }) do
		for k = 0, 11 do
			local lx = -88 + k * 16
			ceilingLamp(lamps, string.format("PlatformLamp_%d_%d", j, k + 1), lx, lz, PLAT_H, 8, lampState(k, j), 0.9, 30)
		end
	end

	-- 선로 쪽 벽 (Z = -14, 안쪽 면 -12.5): 역명판, 광고, 벽등, 케이블 트레이
	for _, nx in ipairs({ -60, 0, 60 }) do
		local board = makeSign(signs, "StationNameBoard", nx - 9, nx + 9, 6, 11, -12.2, -11.8, { Enum.NormalId.Back }, Color3.fromRGB(226, 230, 224), Color3.fromRGB(28, 30, 32), "제1역\nSTATION 01", nil)
		board.Name = "StationSign"
		box(signs, "StationNameStripe", nx - 9, nx + 9, 5.4, 6, -12.2, -11.8, COL.line, MAT_SMOOTH, false, 0)
	end
	local adTexts = {
		"분실물 센터\nLOST & FOUND",
		"막차 이후 승강장에 머무르지 마십시오",
		"돌아오지 않은 승객을 찾습니다",
		"밝은 내일, 메트로",
	}
	for i, ax in ipairs({ -84, -32, 32, 84 }) do
		lightBox(signs, string.format("TrackAd_%d", i), ax - 6.3, ax + 6.3, 5, 12, -12.2, -11.7, Enum.NormalId.Back, adTexts[i], Color3.fromRGB(196, 200, 188), i % 2 == 1)
	end
	for i, wx in ipairs({ -75, -45, -15, 15, 45, 75 }) do
		box(lamps, "WallLampHousing", wx - 1.5, wx + 1.5, 15, 16, -12.2, -11.5, COL.darkMetal, Enum.Material.Metal, false, 0)
		local dead = (i == 3 or i == 6)
		local lens = box(lamps, "WallLamp", wx - 1.2, wx + 1.2, 15.2, 15.8, -11.5, -11.3, dead and COL.deadLamp or Color3.fromRGB(236, 214, 170), dead and MAT_SMOOTH or Enum.Material.Neon, false, 0)
		if not dead then
			addLight(lens, 0.6, 18, Color3.fromRGB(230, 210, 170))
		end
	end
	box(propsFolder, "TrackCableTray", -98.5, 98.5, 13.3, 13.6, -12.2, -11.2, COL.darkMetal, Enum.Material.Metal, false, 0)
	box(propsFolder, "TrackCables", -98.5, 98.5, 13.6, 14.0, -12.1, -11.4, Color3.fromRGB(22, 22, 24), MAT_RUBBER, false, 0)
	box(propsFolder, "PlatformCableTray", -98.5, 98.5, 20.8, 21.1, 32.4, 33.6, COL.darkMetal, Enum.Material.Metal, false, 0)

	-- 천장에 매달린 승강장 표지 (열차 구역 밖 Z 35.75)
	local hangingSigns = {
		{ x = -42, text = "<  종착역 방면   TERMINUS" },
		{ x = 0, text = "1  승강장   PLATFORM 1" },
		{ x = 42, text = "제2역 방면  >   TO STATION 02" },
	}
	for i, hs in ipairs(hangingSigns) do
		makeSign(signs, string.format("PlatformSign_%d", i), hs.x - 6, hs.x + 6, 11, 13.4, 35.5, 36, { Enum.NormalId.Front, Enum.NormalId.Back }, COL.signNavy, COL.signText, hs.text, 0.7)
		for _, rx in ipairs({ -5, 5 }) do
			box(signs, "SignRod", hs.x + rx - 0.12, hs.x + rx + 0.12, 13.4, PLAT_H, 35.63, 35.87, COL.darkMetal, Enum.Material.Metal, false, 0)
		end
	end

	-- 남쪽 벽 (안쪽 면 84.5): 출구 표지, 노선도, 광고
	makeSign(signs, "ExitSign_Platform", -7, 7, 17, 19.2, 83.8, 84.2, { Enum.NormalId.Front }, COL.exitGreen, COL.signText, "출구 · 대합실  EXIT", 1.1)
	for _, s in ipairs({ -1, 1 }) do
		local map = box(signs, "RouteMap", s * 33, s * 43, 5, 11, 83.8, 84.2, Color3.fromRGB(206, 210, 202), MAT_SMOOTH, false, 0)
		attachRouteMap(map, Enum.NormalId.Front, ROUTE_STATIONS, 1)
		lightBox(signs, "SouthAd", s * 84, s * 96, 5, 11, 83.7, 84.2, Enum.NormalId.Front, "지하철 안전 수칙\n선로에 내려가지 마십시오", Color3.fromRGB(190, 192, 180), false)
		lightBox(signs, "EndWallAd", s * 97.7, s * 98.2, 5, 11, 39, 49, s > 0 and Enum.NormalId.Left or Enum.NormalId.Right, "야간 점검 구간\nNIGHT MAINTENANCE", Color3.fromRGB(186, 190, 180), false)
		makeSign(signs, "MachineRoomSign", s * 97.8, s * 98.2, 16.4, 18.4, 54, 70, { s > 0 and Enum.NormalId.Left or Enum.NormalId.Right }, COL.signNavy, COL.signText, "기계실 · 관계자 외 출입금지", 0.5)

		-- 터널 입구 테두리 (안쪽 면 X = ±98.5)
		box(signs, "PortalHeader", s * 97.7, s * 98.5, 14, 15.6, -12.5, 33.5, COL.hazard, MAT_SMOOTH, false, 0)
		box(signs, "PortalJamb_S", s * 97.7, s * 98.5, 0, 14, 33.5, 35.3, COL.darkMetal, Enum.Material.Metal, true, 0)
		box(signs, "PortalJamb_N", s * 97.7, s * 98.5, 0, 14, -12.5, -11.6, COL.darkMetal, Enum.Material.Metal, true, 0)
		makeSign(signs, "PortalDanger", s * 97.8, s * 98.2, 16, 18, 4, 17, { s > 0 and Enum.NormalId.Left or Enum.NormalId.Right }, Color3.fromRGB(150, 28, 24), COL.signText, "위험 · 선로 진입 금지  DANGER", 0.6)
	end

	scatterGrime(decals, 34, -96, 96, 12, 82)
end

-- ── 터널 / 기계실 / 통로 (s = 1 동쪽, -1 서쪽) ─────────────────────────
local function buildTunnel(zonesFolder: Instance, s: number)
	local tunnel = makeZone(zonesFolder, s > 0 and "Tunnel_East" or "Tunnel_West")
	floorSlab(tunnel, s * 100, s * 175, -14, -PIT_HALF_WIDTH, 5, COL.tunnel, Enum.Material.Concrete)
	floorSlab(tunnel, s * 100, s * 175, PIT_HALF_WIDTH, 35, 5, COL.tunnel, Enum.Material.Concrete)
	box(tunnel, "Ceiling", s * 101.5, s * 175, TUNNEL_H, TUNNEL_H + 1, -14, 33.5, COL.tunnel, Enum.Material.Concrete, true, 0)
	buildWall(tunnel, "TunnelWall_N", "X", -14, s * 101.5, s * 173.5, TUNNEL_H, nil, COL.tunnel, Enum.Material.Concrete, nil, nil)
	-- 끝은 검은 공허
	box(tunnel, "TunnelVoid", s * 173.5, s * 176.5, -5, TUNNEL_H, -15.5, 33.5, COL.void, MAT_SMOOTH, true, 0)
	for _, f in ipairs({ { x = 145, t = 0.55 }, { x = 160, t = 0.25 } }) do
		local fog = box(tunnel, "TunnelDarkness", s * (f.x - 0.1), s * (f.x + 0.1), -5, TUNNEL_H, -12.5, 33.5, COL.void, MAT_SMOOTH, false, f.t)
		decor(fog)
	end
	box(tunnel, "TunnelCableTray_N", s * 101.5, s * 173.5, 7.8, 8.1, -12.5, -11.4, COL.darkMetal, Enum.Material.Metal, false, 0)
	box(tunnel, "TunnelCableTray_S", s * 101.5, s * 173.5, 7.8, 8.1, 32.4, 33.5, COL.darkMetal, Enum.Material.Metal, false, 0)
	-- 붉은 신호등
	box(tunnel, "SignalHousing", s * 149, s * 151, 3, 6, -12.5, -11.6, COL.darkMetal, Enum.Material.Metal, false, 0)
	local lens = box(tunnel, "SignalLamp", s * 149.6, s * 150.4, 4.6, 5.4, -11.6, -11.4, COL.signalRed, Enum.Material.Neon, false, 0)
	addLight(lens, 0.8, 12, COL.signalRed)
end

local function buildMaintenanceWing(zonesFolder: Instance, propsFolder: Instance, s: number)
	local suffix = s > 0 and "East" or "West"
	local maint = makeZone(zonesFolder, "Maintenance_" .. suffix)
	local corridor = makeZone(zonesFolder, "Corridor_" .. suffix)
	local props = ensureFolder(propsFolder, "MaintenanceProps_" .. suffix)

	-- 기계실 X[100,175] Z[35,146]
	floorSlab(maint, s * 100, s * 175, 35, 146, 2, COL.floorMaint, Enum.Material.Concrete)
	box(maint, "Ceiling", s * 101.5, s * 175, MAINT_H, MAINT_H + 1.5, 36.5, 146, COL.ceiling, Enum.Material.Concrete, true, 0)
	-- 북쪽 벽 = 터널 남쪽 벽 (Z 35)
	buildWall(maint, "Wall_N", "X", 35, s * 101.5, s * 176.5, MAINT_H, nil, COL.tunnel, Enum.Material.Concrete, STYLE_MAINT, nil)
	local ePos, eNeg = mirroredStyles(s, nil, STYLE_MAINT)
	buildWall(maint, "Wall_Outer", "Z", s * 175, 36.5, 181.5, MAINT_H, nil, COL.concrete, Enum.Material.Concrete, ePos, eNeg)
	-- 남쪽 벽 = 통로 북쪽 벽 (Z 146), 문 X[128,148]
	buildWall(maint, "Wall_S", "X", 146, s * 76.5, s * 173.5, MAINT_H, { { c = s * 138, w = 20 } }, COL.tile, MAT_TILE, STYLE_CORRIDOR, STYLE_MAINT)

	-- 통로 X[75,175] Z[146,180]
	floorSlab(corridor, s * 75, s * 175, 146, 180, 2, COL.floorCorr, Enum.Material.Concrete)
	box(corridor, "Ceiling", s * 76.5, s * 173.5, CORR_H, CORR_H + 1.5, 147.5, 180, COL.ceiling, Enum.Material.Concrete, true, 0)
	buildWall(corridor, "Wall_S", "X", 180, s * 76.5, s * 173.5, CORR_H, nil, COL.tile, MAT_TILE, nil, STYLE_CORRIDOR)

	-- 기계실 소품 (안쪽 X[101.5,173.5] Z[36.5,144.5])
	for i, cz in ipairs({ 48, 58, 98, 108 }) do
		box(props, "ElectricalCabinet", s * 170.5, s * 173.2, 0, 8, cz - 3.5, cz + 3.5, Color3.fromRGB(72, 84, 78), Enum.Material.Metal, true, 0)
		box(props, "CabinetWarning", s * 170.3, s * 170.5, 5.5, 6.7, cz - 0.8, cz + 0.8, COL.hazard, MAT_SMOOTH, false, 0)
		if i == 2 then
			local lamp = box(props, "CabinetStatusLamp", s * 170.2, s * 170.5, 7, 7.4, cz + 2, cz + 2.4, Color3.fromRGB(60, 200, 90), Enum.Material.Neon, false, 0)
			addLight(lamp, 0.4, 8, Color3.fromRGB(60, 200, 90))
		end
	end
	box(props, "Crate", s * 122, s * 128, 0, 5, 47, 53, COL.wood, Enum.Material.WoodPlanks, true, 0)
	box(props, "Crate", s * 122.5, s * 127, 5, 9, 47.5, 52, COL.wood, Enum.Material.WoodPlanks, true, 0)
	box(props, "Crate", s * 146, s * 154, 0, 5, 92, 98, COL.wood, Enum.Material.WoodPlanks, true, 0)
	box(props, "Crate", s * 149, s * 153, 5, 8, 93, 97, Color3.fromRGB(80, 64, 44), Enum.Material.WoodPlanks, true, 0)
	box(props, "Crate", s * 117, s * 123, 0, 6, 112, 118, COL.wood, Enum.Material.WoodPlanks, true, 0)
	box(props, "Generator", s * 145, s * 155, 0, 6, 121, 129, Color3.fromRGB(56, 74, 60), Enum.Material.Metal, true, 0)
	box(props, "GeneratorStripe", s * 144.9, s * 155.1, 4.6, 5.2, 120.9, 129.1, COL.hazard, MAT_SMOOTH, false, 0)
	local exhaust = makePart(props, "GeneratorExhaust", Vector3.new(MAINT_H - 6, 1.2, 1.2), toWorldCFrame(CFrame.new(s * 152, 6 + (MAINT_H - 6) * 0.5, 125) * CFrame.Angles(0, 0, math.rad(90))), COL.rust, Enum.Material.CorrodedMetal, true, 0)
	exhaust.Shape = Enum.PartType.Cylinder

	-- 선반 (서쪽/동쪽 안쪽 벽면 X = ±101.5)
	for _, sy in ipairs({ 0.3, 3, 5.7, 8.4 }) do
		box(props, "ShelfBoard", s * 101.5, s * 104.5, sy - 0.3, sy, 85, 135, COL.darkMetal, Enum.Material.Metal, sy < 1, 0)
	end
	for _, pz in ipairs({ 85, 110, 135 }) do
		box(props, "ShelfPost", s * 101.5, s * 104.5, 0, 9, pz - 0.2, pz + 0.2, COL.darkMetal, Enum.Material.Metal, true, 0)
	end
	for i = 1, 6 do
		local bz = 88 + i * 7
		local by = ({ 0.3, 3, 5.7 })[(i % 3) + 1]
		box(props, "ShelfBox", s * 101.8, s * 104.2, by, by + 2, bz, bz + 2.6, Color3.fromRGB(120, 100, 70), MAT_CARDBOARD, false, 0)
	end

	box(props, "Workbench", s * 140, s * 150, 0, 3.2, 36.5, 39.5, COL.wood, Enum.Material.Wood, true, 0)
	box(props, "Pegboard", s * 140, s * 150, 5, 9, 36.5, 36.8, Color3.fromRGB(110, 96, 74), Enum.Material.Wood, false, 0)

	for i, pz in ipairs({ 37.4, 38.6 }) do
		local pipe = makePart(props, "Pipe_N_" .. i, Vector3.new(72, 0.9, 0.9), toWorldCFrame(CFrame.new(s * 137.5, 15, pz)), i == 1 and COL.rust or Color3.fromRGB(70, 90, 100), Enum.Material.CorrodedMetal, false, 0)
		pipe.Shape = Enum.PartType.Cylinder
	end
	local ePipe = makePart(props, "Pipe_E", Vector3.new(108, 1, 1), toWorldCFrame(CFrame.new(s * 172.6, 13, 90.5) * CFrame.Angles(0, math.rad(90), 0)), COL.rust, Enum.Material.CorrodedMetal, false, 0)
	ePipe.Shape = Enum.PartType.Cylinder

	box(props, "HazardFloor_Door", s * 101.5, s * 103.5, 0, 0.06, 52, 72, COL.hazard, MAT_SMOOTH, false, 0)
	box(props, "HazardFloor_South", s * 128, s * 148, 0, 0.06, 142.5, 144.5, COL.hazard, MAT_SMOOTH, false, 0)

	hangingBulb(props, "MaintBulb_1", s * 125, 65, MAINT_H, true)
	hangingBulb(props, "MaintBulb_2", s * 155, 70, MAINT_H, s > 0)
	hangingBulb(props, "MaintBulb_3", s * 130, 102, MAINT_H, true)
	hangingBulb(props, "MaintBulb_4", s * 140, 135, MAINT_H, s < 0)

	scatterGrime(props, 14, s * 106, s * 168, 42, 140)

	-- 통로 소품 (안쪽 X[76.5,173.5] Z[147.5,178.5])
	for i, lx in ipairs({ 90, 115, 140, 165 }) do
		local state = (i == 4) and "dead" or ((i == 2) and "dim" or "lit")
		ceilingLamp(props, string.format("CorridorLamp_%d", i), s * lx, 163, CORR_H, 6, state, 0.8, 26)
	end
	for i, pz in ipairs({ 149.2, 150.6 }) do
		local pipe = makePart(props, "CorridorPipe_" .. i, Vector3.new(97, 1, 1), toWorldCFrame(CFrame.new(s * 125, 14.6, pz)), i == 1 and Color3.fromRGB(70, 90, 100) or COL.rust, Enum.Material.CorrodedMetal, false, 0)
		pipe.Shape = Enum.PartType.Cylinder
	end
	box(props, "Lockers", s * 145, s * 170, 0, 7.5, 176, 178.5, Color3.fromRGB(84, 100, 92), Enum.Material.Metal, true, 0)
	for k = 0, 4 do
		local lx = 145 + k * 5
		box(props, "LockerSeam", s * (lx - 0.1), s * (lx + 0.1), 0.2, 7.3, 175.9, 176, COL.darkMetal, MAT_SMOOTH, false, 0)
	end
	makeSign(props, "StaffOnlySign", s * 150, s * 158, 8, 10, 147.8, 148.2, { Enum.NormalId.Back }, Color3.fromRGB(150, 30, 26), COL.signText, "관계자 외 출입금지\nSTAFF ONLY", nil)
	scatterGrime(props, 6, s * 80, s * 170, 150, 176)
end

-- ── 대합실 ────────────────────────────────────────────────────────────
local function buildConcourse(zonesFolder: Instance, propsFolder: Instance)
	local conc = makeZone(zonesFolder, "Concourse")
	local props = ensureFolder(propsFolder, "ConcourseProps")

	floorSlab(conc, -75, 75, 86, 196, 2, COL.floorConc, MAT_TILE)
	ceilingSlab(conc, -75, 75, 87.5, 196, CONC_H)
	for _, s in ipairs({ 1, -1 }) do
		local pos, neg = mirroredStyles(s, STYLE_CORRIDOR, STYLE_CONCOURSE)
		buildWall(conc, s > 0 and "Wall_E" or "Wall_W", "Z", s * 75, 87.5, 197.5, CONC_H, { { c = 163, w = 20 } }, COL.tile, MAT_TILE, pos, neg)
	end
	buildWall(conc, "Wall_S", "X", 196, -73.5, 73.5, CONC_H, { { c = 0, w = 24 } }, COL.tile, MAT_TILE, STYLE_CONCOURSE, STYLE_CONCOURSE)

	local pillars = ensureFolder(conc, "Pillars")
	for _, pz in ipairs({ 116, 141, 166 }) do
		for _, px in ipairs({ -42, -14, 14, 42 }) do
			stationPillar(pillars, string.format("Pillar_%d_%d", px, pz), px, pz, CONC_H)
		end
	end

	-- 역무실 (북동쪽 모서리)
	box(props, "StationOffice", 54, 73.5, 0, 10, 87.5, 104, Color3.fromRGB(150, 156, 150), MAT_TILE, true, 0)
	local window = box(props, "StationOfficeWindow", 53.8, 54, 3.5, 7.5, 91, 101, Color3.fromRGB(60, 80, 84), Enum.Material.Glass, false, 0.35)
	addLight(window, 0.45, 12, Color3.fromRGB(240, 220, 180))
	box(props, "StationOfficeCounter", 53, 54, 3.2, 3.5, 91, 101, COL.darkMetal, Enum.Material.Metal, true, 0)
	box(props, "StationOfficeDoor", 53.85, 54, 0, 7, 101.5, 103.5, Color3.fromRGB(70, 76, 80), Enum.Material.Metal, false, 0)
	makeSign(props, "StationOfficeSign", 53.7, 54, 8, 9.6, 91, 101, { Enum.NormalId.Left }, COL.signNavy, COL.signText, "역무실  STATION OFFICE", 0.6)

	-- 닫힌 매점 (북서쪽 모서리)
	box(props, "Kiosk", -73.5, -54, 0, 9, 87.5, 102, Color3.fromRGB(120, 112, 100), Enum.Material.Concrete, true, 0)
	box(props, "KioskShutter", -54, -53.8, 0, 6.5, 89, 100, Color3.fromRGB(96, 98, 100), Enum.Material.CorrodedMetal, false, 0)
	makeSign(props, "KioskSign", -53.8, -53.6, 7, 8.6, 89, 100, { Enum.NormalId.Right }, Color3.fromRGB(70, 40, 36), Color3.fromRGB(170, 160, 150), "매점  STORE", nil)

	-- 승차권 발매기 (남쪽 벽, 안쪽 면 194.5 → 장식 띠 194.2)
	for _, tx in ipairs({ -38, -32, -26, 26, 32, 38 }) do
		box(props, "TicketMachine", tx - 2, tx + 2, 0, 6.5, 191.7, 194.2, Color3.fromRGB(78, 84, 92), Enum.Material.Metal, true, 0)
		makeSign(props, "TicketScreen", tx - 1.5, tx + 1.5, 3.4, 5.6, 191.6, 191.7, { Enum.NormalId.Front }, Color3.fromRGB(30, 64, 70), Color3.fromRGB(190, 230, 220), "승차권\nTICKETS", 0.45)
		box(props, "TicketSlot", tx - 1.2, tx + 1.2, 2, 2.5, 191.55, 191.7, Color3.fromRGB(20, 20, 22), MAT_SMOOTH, false, 0)
	end

	-- 노선도 / 광고 (서쪽 벽 안쪽 면 -73.5 → -73.2)
	local map = box(props, "RouteMap", -73.2, -72.8, 5, 12, 118, 140, Color3.fromRGB(206, 210, 202), MAT_SMOOTH, false, 0)
	attachRouteMap(map, Enum.NormalId.Right, ROUTE_STATIONS, 1)
	lightBox(props, "ConcourseAd_E1", 72.7, 73.2, 5, 11, 114, 126, Enum.NormalId.Left, "24시간 운행 중단 안내\n자세한 사항은 역무실로", Color3.fromRGB(196, 198, 186), true)
	lightBox(props, "ConcourseAd_E2", 72.7, 73.2, 5, 11, 180, 190, Enum.NormalId.Left, "메트로 정기권", Color3.fromRGB(180, 186, 176), false)
	lightBox(props, "ConcourseAd_W1", -73.2, -72.7, 5, 11, 180, 190, Enum.NormalId.Right, "실종자를 찾습니다\n마지막 목격: 제1역", Color3.fromRGB(200, 196, 180), true)

	bench(props, "ConcourseBench_E", 72.2, 140, 90)
	bench(props, "ConcourseBench_W", -72.2, 140, -90)
	trashBin(props, "ConcourseBin_1", 14, 119.2)
	trashBin(props, "ConcourseBin_2", -14, 163)

	-- 안내 표지
	makeSign(props, "ConcourseSign_Platform", -7, 7, 13, 15.2, 91.75, 92.25, { Enum.NormalId.Front, Enum.NormalId.Back }, COL.signNavy, COL.signText, "1  승강장  PLATFORM", 0.7)
	makeSign(props, "ConcourseSign_Gates", -8, 8, 13, 15.2, 189.75, 190.25, { Enum.NormalId.Front, Enum.NormalId.Back }, COL.exitGreen, COL.signText, "개찰구 · 출구  GATES / EXIT", 1.0)
	for _, zc in ipairs({ 92, 190 }) do
		for _, rx in ipairs({ -5, 5 }) do
			box(props, "SignRod", rx - 0.12, rx + 0.12, 15.2, CONC_H, zc - 0.12, zc + 0.12, COL.darkMetal, Enum.Material.Metal, false, 0)
		end
	end
	-- 관계자 통로 문 위 (인방 Y 16~18, 장식 띠 바깥 X ±73.2)
	for _, s in ipairs({ 1, -1 }) do
		makeSign(
			props,
			"StaffPassageSign",
			s * 72.8,
			s * 73.2,
			16.1,
			17.8,
			155,
			171,
			{ s > 0 and Enum.NormalId.Left or Enum.NormalId.Right },
			COL.signNavy,
			COL.signText,
			"관계자 통로 · 기계실  STAFF",
			0.5
		)
	end

	local guide = box(props, "GuideStrip", -0.75, 0.75, 0, 0.1, 88, 190, COL.tactile, Enum.Material.DiamondPlate, false, 0)
	guide.CanQuery = false

	for i, lz in ipairs({ 100, 128, 154, 182 }) do
		for j, lx in ipairs({ -56, -28, 0, 28, 56 }) do
			ceilingLamp(props, string.format("ConcourseLamp_%d_%d", i, j), lx, lz, CONC_H, 6, lampState(j + 3, i), 0.9, 28)
		end
	end

	scatterGrime(props, 22, -70, 70, 106, 188)
end

-- ── 개찰구 ────────────────────────────────────────────────────────────
local function buildGate(zonesFolder: Instance, propsFolder: Instance, gateLocal: Vector3)
	local gate = makeZone(zonesFolder, "EntranceGate")
	local props = ensureFolder(propsFolder, "GateProps")

	floorSlab(gate, -35, 35, 196, 246, 2, COL.floorConc, MAT_TILE)
	ceilingSlab(gate, -35, 35, 197.5, 246, GATE_H)
	for _, s in ipairs({ 1, -1 }) do
		local pos, neg = mirroredStyles(s, nil, STYLE_CONCOURSE)
		buildWall(gate, s > 0 and "Wall_E" or "Wall_W", "Z", s * 35, 197.5, 247.5, GATE_H, nil, COL.tile, MAT_TILE, pos, neg)
	end
	buildWall(gate, "Wall_S", "X", 246, -33.5, 33.5, GATE_H, nil, COL.tile, MAT_TILE, nil, STYLE_CONCOURSE)

	-- 개찰구 열 (Z 210): 좌우 뱅크 + 가운데 넓은 직원/휠체어 통로 X[-8.1, 8.1], 양옆 벽 쪽 통로 8.9
	local turnstiles = ensureFolder(propsFolder, "GateTurnstiles")
	local tz = gateLocal.Z - 11
	for _, s in ipairs({ 1, -1 }) do
		for _, ax in ipairs({ 12, 16, 20, 24 }) do
			local x = s * ax
			box(turnstiles, "Turnstile", x - 0.6, x + 0.6, 0, 3.4, tz - 2.25, tz + 2.25, Color3.fromRGB(68, 76, 86), Enum.Material.Metal, true, 0)
			local status = box(turnstiles, "TurnstileLamp", x - 0.3, x + 0.3, 3.4, 3.5, tz - 1.5, tz - 0.7, ax == 20 and Color3.fromRGB(200, 40, 30) or Color3.fromRGB(60, 200, 90), Enum.Material.Neon, false, 0)
			decor(status)
			if ax < 24 then
				local arm = box(turnstiles, "TurnstileArm", s * (ax + 0.6), s * (ax + 2.2), 2.6, 2.8, tz - 0.1, tz + 0.1, Color3.fromRGB(170, 174, 178), Enum.Material.Metal, false, 0)
				decor(arm)
			end
		end
		box(turnstiles, "StaffGatePost", s * 8.4, s * 9.6, 0, 4, tz - 0.6, tz + 0.6, Color3.fromRGB(68, 76, 86), Enum.Material.Metal, true, 0)
		local panel = box(turnstiles, "StaffGatePanel", s * 8.1, s * 8.3, 0.8, 3.6, tz + 0.6, tz + 4.6, Color3.fromRGB(120, 145, 165), Enum.Material.Glass, false, 0.5)
		decor(panel)
	end
	makeSign(turnstiles, "StaffGateSign", -7, 7, 12, 13.6, tz - 0.25, tz + 0.25, { Enum.NormalId.Front, Enum.NormalId.Back }, COL.signNavy, COL.signText, "넓은 통로 · 직원  WIDE GATE", 0.6)
	for _, rx in ipairs({ -6, 6 }) do
		box(turnstiles, "SignRod", rx - 0.12, rx + 0.12, 13.6, GATE_H, tz - 0.12, tz + 0.12, COL.darkMetal, Enum.Material.Metal, false, 0)
	end

	-- 출구 계단 (장식, 단 높이 1) X[16,32] Z[232.5,244.5] + 닫힌 셔터
	local stairs = ensureFolder(props, "ExitStairs")
	for i = 1, 7 do
		local z0 = 232.5 + (i - 1) * 1.5
		box(stairs, "Step_" .. i, 16, 32, i - 1, i, z0, 244.5, Color3.fromRGB(96, 98, 96), Enum.Material.Concrete, true, 0)
		box(stairs, "StepNosing_" .. i, 16, 32, i - 0.08, i + 0.02, z0, z0 + 0.3, COL.tactile, MAT_SMOOTH, false, 0)
	end
	for _, post in ipairs({ { z = 233, y = 1 }, { z = 238, y = 4 }, { z = 243, y = 7 } }) do
		box(stairs, "RailPost", 15.6, 15.9, 0, post.y + 3.5, post.z - 0.15, post.z + 0.15, COL.metal, Enum.Material.Metal, true, 0)
	end
	local railLen = math.sqrt(10 * 10 + 6 * 6)
	makePart(stairs, "Handrail", Vector3.new(0.3, 0.3, railLen), toWorldCFrame(CFrame.new(15.75, 7.5, 238) * CFrame.Angles(-math.atan(6 / 10), 0, 0)), COL.metal, Enum.Material.Metal, true, 0)
	rollShutter(stairs, "ExitShutter_1", 16, 32, 7, 15.4, 244.5, -1)
	makeSign(props, "ExitSign_1", 19, 29, 16.7, 17.9, 243.8, 244.2, { Enum.NormalId.Front }, COL.exitGreen, COL.signText, "출구 1  EXIT", 1.1)

	rollShutter(props, "ExitShutter_2", -12, 12, 0, 12, 244.5, -1)
	makeSign(props, "ExitSign_2", -8, 8, 14.2, 16, 243.8, 244.2, { Enum.NormalId.Front }, COL.exitGreen, COL.signText, "출구 2  EXIT", 1.1)

	box(props, "FareAdjustMachine", -33.2, -30.8, 0, 6, 222, 226, Color3.fromRGB(78, 84, 92), Enum.Material.Metal, true, 0)
	makeSign(props, "FareAdjustScreen", -30.8, -30.7, 3.4, 5.4, 222.5, 225.5, { Enum.NormalId.Right }, Color3.fromRGB(30, 64, 70), Color3.fromRGB(190, 230, 220), "정산기", 0.4)
	lightBox(props, "GateAd_E", 32.7, 33.2, 5, 11, 218, 228, Enum.NormalId.Left, "다음 열차는 오지 않습니다", Color3.fromRGB(196, 196, 184), true)
	lightBox(props, "GateAd_W", -33.2, -32.7, 5, 11, 232, 242, Enum.NormalId.Right, "메트로 고객센터\n1234-5678", Color3.fromRGB(186, 190, 180), false)

	for i, lz in ipairs({ 203, 228 }) do
		for j, lx in ipairs({ -20, 0, 20 }) do
			local state = (i == 2 and j == 3) and "dim" or ((i + j) % 2 == 0 and "lit" or "glow")
			ceilingLamp(props, string.format("GateLamp_%d_%d", i, j), lx, lz, GATE_H, 6, state, 1.0, 26)
		end
	end

	scatterGrime(props, 10, -30, 30, 200, 230)
	return gate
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

local function placeTrainStopAnchor(propsFolder: Instance): BasePart
	ensureFolder(propsFolder, "PlatformScreenDoors")

	local stopCFrame = toWorldCFrame(CFrame.new(0, 0, TRACK_Z))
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
	partCount = 0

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

	-- 1. 도착 승강장 (선로 중심 = 맵 로컬 원점, 기준: ARRIVAL_ORIGIN + 90도 회전)
	buildArrivalPlatform(zonesFolder, propsFolder)
	local anchor = placeTrainStopAnchor(propsFolder)
	buildPlatformProps(propsFolder)

	-- 2. 양쪽 터널 + 기계실 + 관계자 통로
	for _, s in ipairs({ 1, -1 }) do
		buildTunnel(zonesFolder, s)
		buildMaintenanceWing(zonesFolder, propsFolder, s)
	end

	-- 3. 대합실
	buildConcourse(zonesFolder, propsFolder)

	-- 4. 개찰구 / 회수 거점
	local gateLocal = Vector3.new(0, 0, 221)
	buildGate(zonesFolder, propsFolder, gateLocal)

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

	local lootCoords = {
		{ Vector3.new(-42, 0, 50), "Coin", 0.9 },
		{ Vector3.new(42, 0, 50), "Battery", 0.9 },
		{ Vector3.new(0, 0, 72), "Rare", 0.9 },
		{ Vector3.new(-90, 0, 74), "Common", 0.8 },
		{ Vector3.new(90, 0, 50), "Common", 0.8 },
		{ Vector3.new(-28, 0, 128), "Coin", 0.85 },
		{ Vector3.new(28, 0, 128), "Battery", 0.85 },
		{ Vector3.new(0, 0, 178), "Rare", 0.85 },
		{ Vector3.new(63, 0, 112), "Common", 0.8 },
		{ Vector3.new(-63, 0, 112), "Coin", 0.8 },
		{ Vector3.new(115, 0, 60), "Rare", 0.95 },
		{ Vector3.new(160, 0, 100), "Battery", 0.85 },
		{ Vector3.new(-115, 0, 60), "Rare", 0.95 },
		{ Vector3.new(-160, 0, 100), "Coin", 0.85 },
		{ Vector3.new(130, 0, 163), "Common", 0.8 },
		{ Vector3.new(-130, 0, 163), "Common", 0.8 },
		{ Vector3.new(-24, 0, 228), "Battery", 0.8 },
	}
	for i, entry in ipairs(lootCoords) do
		addLootSpawn(lootSpawnsFolder, string.format("Spawn_%02d", i), entry[1], entry[2], entry[3])
	end

	addMonsterSpawn(monsterSpawnsFolder, "MonsterSpawn_01", Vector3.new(0, 0, 50), 110)
	addMonsterSpawn(monsterSpawnsFolder, "MonsterSpawn_02", Vector3.new(138, 0, 80), 70)

	local spawn = Workspace:FindFirstChildOfClass("SpawnLocation")
	if not spawn then
		spawn = Instance.new("SpawnLocation")
		spawn.Size = Vector3.new(10, 1, 10)
		spawn.Anchored = true
		spawn.Neutral = true
		spawn.Parent = Workspace
	end
	spawn.CFrame = toWorldCFrame(CFrame.new(gateLocal.X, 0, gateLocal.Z + 14))

	print(string.format("[StationMapGenerator] station 1 built: %d parts", partCount))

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
