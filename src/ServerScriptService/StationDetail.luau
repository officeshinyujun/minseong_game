-- StationDetail: 승강장을 "낡은 1990년대 역"으로 보이게 하는 장식과 형광등 (StationMapGenerator 전용).
--
-- 여기서 만드는 파트는 전부 눈에만 보인다: Anchored, CanCollide/CanQuery/CanTouch = false.
-- 충돌 형태(바닥, 벽, 기둥, 벤치, 선로)는 StationMapGenerator 가 만든 그대로다.
-- 좌표는 생성기의 맵 로컬 좌표 (선로 중심 Z = 0, 승강장 바닥 윗면 Y = 0, 승강장 X -100..100).

local StationDetail = {}

local M = Enum.Material
local rgb = Color3.fromRGB

local SIGN_FONT_ID = 12187361718 -- Nanum Gothic (한글을 자체 글리프로 그리는 글꼴)

local PAL = {
	grout = rgb(92, 92, 84),
	grime = rgb(20, 18, 14),
	leak = rgb(40, 28, 14),
	line = rgb(34, 104, 72),
	steel = rgb(150, 154, 156),
	steelDark = rgb(70, 74, 78),
	trim = rgb(130, 134, 136),
	joint = rgb(46, 46, 44),
	kerb = rgb(150, 148, 138),
	yellow = rgb(178, 142, 40),
	ballast = rgb(52, 47, 42),
	sleeper = rgb(86, 82, 74),
	railSide = rgb(78, 58, 46),
	railTop = rgb(176, 180, 184),
	concrete = rgb(96, 94, 88),
	pitWall = rgb(56, 56, 52),
	cable = rgb(20, 20, 22),
	pipe = rgb(94, 100, 96),
	rust = rgb(92, 58, 40),
	wood = rgb(92, 66, 44),
}

local TILE_W, TILE_H, GROUT = 2.4, 1.2, 0.07

local toWorld: (CFrame) -> CFrame
local countPart: () -> ()
local rng: any -- StationLayout.newRng (역마다 새로: 같은 시드면 같은 장식)

function StationDetail.init(toWorldCFrame: (CFrame) -> CFrame, count: () -> ())
	toWorld = toWorldCFrame
	countPart = count
end

function StationDetail.begin(stationRng: any)
	rng = stationRng
end

-- ── 기본 도형 ──────────────────────────────────────────────────────────
type Options = { shadow: boolean?, t: number?, r: number? }

local function part(parent: Instance, name: string, size: Vector3, localCF: CFrame, color: Color3, material: Enum.Material?, options: Options?): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Size = size
	p.CFrame = toWorld(localCF)
	p.Color = color
	p.Material = material or M.SmoothPlastic
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = options ~= nil and options.shadow == true
	p.Transparency = options and options.t or 0
	p.Reflectance = options and options.r or 0
	p.Parent = parent
	countPart()
	return p
end

local function box(parent: Instance, name: string, x0: number, x1: number, y0: number, y1: number, z0: number, z1: number, color: Color3, material: Enum.Material?, options: Options?): Part
	local size = Vector3.new(math.abs(x1 - x0), math.abs(y1 - y0), math.abs(z1 - z0))
	return part(parent, name, size, CFrame.new((x0 + x1) / 2, (y0 + y1) / 2, (z0 + z1) / 2), color, material, options)
end

local function cylinder(parent: Instance, name: string, localCF: CFrame, length: number, diameter: number, color: Color3, material: Enum.Material?, options: Options?): Part
	local p = part(parent, name, Vector3.new(length, diameter, diameter), localCF, color, material, options)
	p.Shape = Enum.PartType.Cylinder
	return p
end

local function folderIn(parent: Instance): Instance
	local folder = parent:FindFirstChild("Detail")
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = "Detail"
		folder.Parent = parent
	end
	return folder
end

-- ── 벽: 타일 줄눈, 바닥 때, 누수 자국, 몰딩 ─────────────────────────────
-- 벽 조각 하나(중심 center, 반두께 half)의 inward 쪽 면. axis "X" 면 X 방향 [s, e], "Z" 면 Z 방향.
function StationDetail.wallPiece(zone: Instance, axis: string, center: number, half: number, s: number, e: number, y0: number, y1: number, inward: number)
	local folder = folderIn(zone)
	local face = center + inward * half
	-- from..to 는 벽면에서 방 안쪽으로 튀어나온 거리
	local function strip(name: string, u0: number, u1: number, v0: number, v1: number, from: number, to: number, color: Color3, material: Enum.Material?, t: number?)
		local d0, d1 = face + inward * from, face + inward * to
		if axis == "X" then
			box(folder, name, u0, u1, v0, v1, d0, d1, color, material, { t = t })
		else
			box(folder, name, d0, d1, v0, v1, u0, u1, color, material, { t = t })
		end
	end

	local bottom = math.max(y0, 1.2)
	local top = math.min(y1, 15)
	if top - bottom > 0.3 then
		local y = bottom + TILE_H
		while y < top - 0.1 do
			strip("Grout", s, e, y - GROUT / 2, y + GROUT / 2, 0, 0.03, PAL.grout)
			y += TILE_H
		end
		local u = s + TILE_W
		while u < e - 0.2 do
			strip("Grout", u - GROUT / 2, u + GROUT / 2, bottom, top, 0, 0.028, PAL.grout)
			u += TILE_W
		end
	end

	if y0 < 1 then
		strip("Grime", s, e, 1.2, 2.0, 0, 0.05, PAL.grime, M.SmoothPlastic, 0.55)
		strip("Grime", s, e, 2.0, 3.4, 0, 0.045, PAL.grime, M.SmoothPlastic, 0.82)
	end

	if axis == "X" and y0 < 1 and y1 > 15.5 then
		strip("Molding", s, e, 15, 15.45, 0, 0.6, PAL.steelDark, M.Metal)
		-- 위에서 아래로 흘러내린 누수 자국 (문이 없는 온전한 벽에만)
		if e - s > 4 then
			for _ = 1, math.floor((e - s) / 20 + rng:next()) do
				local u = rng:range(s + 0.8, e - 0.8)
				local w = rng:range(0.25, 1.4)
				local length = rng:range(4, 12)
				for k, layer in { { 1.0, 0.45, 0.72 }, { 0.55, 1.0, 0.84 } } do
					local half_ = w * layer[1] / 2
					strip("Leak", u - half_, u + half_, 15 - length * layer[2], 15, 0.33 + k * 0.004, 0.34 + k * 0.004, PAL.leak, M.SmoothPlastic, layer[3])
				end
			end
		end
	end
end

-- ── 승강장 끝: 경계석, 점자블록, 발빠짐 주의, 바닥 줄눈 ─────────────────────
function StationDetail.platformFloor(zone: Instance, platD: number)
	local folder = folderIn(zone)

	box(folder, "Kerb", -100, 100, -0.45, 0.03, 10.98, 11.45, PAL.kerb, M.Granite, { shadow = true })
	box(folder, "KerbLip", -100, 100, -0.62, -0.45, 10.99, 11.2, PAL.steelDark, M.Metal)

	box(folder, "Tactile", -100, 100, 0, 0.05, 13.0, 14.6, PAL.yellow, M.Concrete)
	for k = 0, 3 do
		cylinder(folder, "TactileRidge", CFrame.new(0, 0.05, 13.25 + k * 0.37), 200, 0.14, rgb(196, 158, 48), M.Concrete)
	end
	for x = -96, 96, 3.2 do
		box(folder, "TactileJoint", x - 0.035, x + 0.035, 0, 0.13, 13.0, 14.6, rgb(70, 58, 26))
	end

	for _, x in { -64, -32, 0, 32, 64 } do
		local plate = part(folder, "GapWarning", Vector3.new(1.8, 0.06, 8), CFrame.new(x, 0.03, 16.2) * CFrame.Angles(0, math.rad(-90), 0), rgb(52, 52, 48), M.Metal)
		local gui = Instance.new("SurfaceGui")
		gui.Face = Enum.NormalId.Top
		gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
		gui.PixelsPerStud = 40
		gui.LightInfluence = 1
		gui.Parent = plate
		local label = Instance.new("TextLabel")
		label.BackgroundTransparency = 1
		label.Size = UDim2.fromScale(1, 1)
		label.TextColor3 = rgb(206, 170, 60)
		label.FontFace = Font.fromId(SIGN_FONT_ID, Enum.FontWeight.ExtraBold)
		label.TextSize = 52
		label.Text = "발빠짐 주의"
		label.Parent = gui
	end

	for x = -96, 96, 4 do
		box(folder, "FloorJoint", x - 0.04, x + 0.04, 0, 0.012, 15.2, platD - 1.6, PAL.joint)
	end
	for z = 18, platD - 4, 4 do
		box(folder, "FloorJoint", -98.5, 98.5, 0, 0.012, z - 0.04, z + 0.04, PAL.joint)
	end
end

-- ── 선로: I형 레일, 침목, 배수로, 자갈, 승강장 아래 배관 ─────────────────────
-- bedTop: 눈에 보이는 선로 바닥의 높이. 구덩이 바닥은 -4 지만, 다른 파트(Baseplate)가 구덩이를 덮고 있으면
-- 그 윗면에 깔아야 선로가 보이고 플레이어 발도 자갈 위에 놓인다.
function StationDetail.track(zone: Instance, railOffset: number, bedTop: number)
	local folder = folderIn(zone)
	local lift = bedTop + 4

	if lift > 0 then -- 덮고 있는 면의 무늬를 자갈 바닥으로 가린다
		box(folder, "TrackBed", -175, 175, bedTop, bedTop + 0.02, -11, 11, PAL.ballast, M.Pebble)
	end

	for _, rz in { -railOffset, railOffset } do
		box(folder, "RailFoot", -175, 175, lift - 3.82, lift - 3.70, rz - 0.55, rz + 0.55, PAL.railSide, M.CorrodedMetal, { shadow = true })
		box(folder, "RailWeb", -175, 175, lift - 3.70, lift - 3.42, rz - 0.13, rz + 0.13, PAL.railSide, M.CorrodedMetal)
		box(folder, "RailHead", -175, 175, lift - 3.42, lift - 3.16, rz - 0.30, rz + 0.30, PAL.railSide, M.CorrodedMetal, { shadow = true })
		box(folder, "RailShine", -175, 175, lift - 3.16, lift - 3.12, rz - 0.24, rz + 0.24, PAL.railTop, M.Metal, { r = 0.25 })
	end

	for x = -119.6, 120, 2.6 do
		local color = PAL.sleeper:Lerp(PAL.grime, rng:range(0, 0.45))
		box(folder, "Tie", x - 0.55, x + 0.55, bedTop, bedTop + 0.18, -6.2, 6.2, color, M.Concrete, { shadow = true })
		if math.abs(x) <= 50 then
			for _, rz in { -railOffset, railOffset } do
				box(folder, "TiePlate", x - 0.35, x + 0.35, bedTop + 0.18, bedTop + 0.26, rz - 0.9, rz + 0.9, PAL.rust, M.CorrodedMetal)
			end
		end
	end

	box(folder, "Drain", -130, 130, bedTop - 0.01, bedTop + 0.03, -0.9, 0.9, rgb(16, 18, 18), M.SmoothPlastic, { r = 0.12 })

	for _ = 1, 120 do
		local x, z = rng:range(-80, 80), rng:range(-10.4, 10.4)
		local size = rng:range(0.3, 0.75)
		local tilt = CFrame.Angles(rng:range(-0.4, 0.4), rng:range(0, 6.28), rng:range(-0.4, 0.4))
		local color = PAL.ballast:Lerp(rgb(110, 100, 88), rng:range(0, 0.6))
		part(folder, "Stone", Vector3.new(size, size * 0.55, size * rng:range(0.6, 1.3)), CFrame.new(x, bedTop + 0.02 + size * 0.2, z) * tilt, color, M.Slate)
	end

	box(folder, "PitWall", -100, 100, bedTop, -0.62, 10.99, 11.02, PAL.pitWall, M.Concrete)
	-- 벽이 얕으면 배관은 한 줄만
	local deep = -0.62 - bedTop > 2.5
	local upper = deep and -2.0 or (bedTop - 0.62) / 2
	cylinder(folder, "PitPipe", CFrame.new(0, upper, 10.8), 200, 0.35, PAL.pipe, M.Metal)
	if deep then
		cylinder(folder, "PitPipe", CFrame.new(0, -2.6, 10.82), 200, 0.28, PAL.rust, M.CorrodedMetal)
	end
	local bracketLow = math.max(bedTop + 0.1, upper - 0.9)
	for x = -96, 96, 8 do
		box(folder, "PitBracket", x - 0.15, x + 0.15, bracketLow, upper + 0.4, 10.6, 11.0, PAL.steelDark, M.Metal)
	end
end

-- ── 선로 벽 설비: 처진 케이블, 배관, 분전함 (벽 안쪽 면 Z = -12.5) ──────────────
function StationDetail.trackWall(zone: Instance)
	local folder = folderIn(zone)
	local cables = {
		{ y = 4.2, sag = 0.55, d = 0.16, z = -11.85 },
		{ y = 3.3, sag = 0.8, d = 0.22, z = -12.0 },
		{ y = 2.5, sag = 0.4, d = 0.13, z = -11.9 },
	}

	-- 받침 간격, 걸린 높이, 처짐이 제각각이고 끊긴 구간이 있어야 울타리처럼 보이지 않는다
	local anchors = {}
	local x = -96
	while x <= 96 do
		local heights = {}
		for i, c in cables do
			heights[i] = c.y + rng:range(-0.3, 0.3)
		end
		table.insert(anchors, { x = x, y = heights })
		box(folder, "CableBracket", x - 0.07, x + 0.07, 2.3, 4.4, -12.5, -11.95, PAL.steelDark, M.Metal)
		x += rng:range(6.5, 15)
	end

	for i = 1, #anchors - 1 do
		local a, b = anchors[i], anchors[i + 1]
		if rng:chance(0.2) then
			continue -- 케이블을 걷어 낸 구간
		end
		for k, c in cables do
			if rng:chance(0.2) then
				continue
			end
			local sag = c.sag * rng:range(0.2, 2.0)
			local previous: Vector3? = nil
			for step = 0, 3 do
				local u = step / 3
				local point = Vector3.new(a.x + (b.x - a.x) * u, a.y[k] + (b.y[k] - a.y[k]) * u - sag * 4 * u * (1 - u), c.z)
				if previous then
					local mid = (previous + point) / 2
					local cf = CFrame.lookAt(mid, point) * CFrame.Angles(0, math.rad(90), 0)
					cylinder(folder, "Cable", cf, (point - previous).Magnitude + 0.05, c.d, PAL.cable, M.SmoothPlastic)
				end
				previous = point
			end
		end
	end

	cylinder(folder, "WallPipe", CFrame.new(0, 16.1, -11.9), 197, 0.55, PAL.pipe, M.Metal, { shadow = true })
	cylinder(folder, "WallPipe", CFrame.new(0, 16.9, -12.0), 197, 0.35, PAL.rust, M.CorrodedMetal)
	for fx = -90, 90, 15 do
		cylinder(folder, "PipeFlange", CFrame.new(fx, 16.1, -11.9), 0.35, 0.78, PAL.steelDark, M.Metal)
	end
	for _, jx in { -71, -20, 46, 74 } do
		box(folder, "Junction", jx - 1, jx + 1, 1.4, 4.2, -12.5, -11.7, rgb(86, 92, 88), M.Metal)
		box(folder, "JunctionLabel", jx - 0.7, jx + 0.7, 3.3, 3.8, -11.7, -11.66, PAL.yellow)
		cylinder(folder, "Conduit", CFrame.new(jx, 9.2, -12.25) * CFrame.Angles(0, 0, math.rad(90)), 10, 0.22, PAL.steelDark, M.Metal)
	end
end

-- ── 기둥 마감과 천장 ───────────────────────────────────────────────────
-- spots: 기둥 중심 { {x, z}, ... }, h: 기둥 반폭
function StationDetail.pillars(zone: Instance, spots: { any }, h: number)
	local folder = folderIn(zone)
	for _, s in spots do
		local y = 2.4
		while y < 14 do
			if y < 7.6 or y > 9.8 then
				box(folder, "PillarGrout", s.x - h - 0.02, s.x + h + 0.02, y - 0.035, y + 0.035, s.z - h - 0.02, s.z + h + 0.02, PAL.grout)
			end
			y += TILE_H
		end
		for _, off in { -0.7, 0.7 } do
			box(folder, "PillarGrout", s.x + off - 0.035, s.x + off + 0.035, 1.2, 14, s.z - h - 0.018, s.z + h + 0.018, PAL.grout)
			box(folder, "PillarGrout", s.x - h - 0.018, s.x + h + 0.018, 1.2, 14, s.z + off - 0.035, s.z + off + 0.035, PAL.grout)
		end
		for _, sx in { -1, 1 } do
			for _, sz in { -1, 1 } do
				part(folder, "CornerGuard", Vector3.new(0.2, 5.4, 0.2), CFrame.new(s.x + sx * h, 3.9, s.z + sz * h), PAL.steel, M.Metal, { r = 0.1 })
			end
		end
		box(folder, "PillarScuff", s.x - h - 0.03, s.x + h + 0.03, 1.2, 2.5, s.z - h - 0.03, s.z + h + 0.03, PAL.grime, M.SmoothPlastic, { t = 0.7 })
		box(folder, "Capital", s.x - h - 0.35, s.x + h + 0.35, 14, 14.5, s.z - h - 0.35, s.z + h + 0.35, PAL.steelDark, M.Metal)
		box(folder, "Capital", s.x - h - 0.5, s.x + h + 0.5, 21.2, 22.2, s.z - h - 0.5, s.z + h + 0.5, PAL.concrete, M.Concrete, { shadow = true })
	end
end

function StationDetail.ceiling(zone: Instance, spots: { any }, platD: number)
	local folder = folderIn(zone)
	local xs, zs = {}, {}
	for _, s in spots do
		if not table.find(xs, s.x) then
			table.insert(xs, s.x)
		end
		if not table.find(zs, s.z) then
			table.insert(zs, s.z)
		end
	end
	for _, x in xs do
		box(folder, "Beam", x - 1.1, x + 1.1, 22.2, 24, 34, platD - 1.5, PAL.concrete:Lerp(PAL.grime, 0.3), M.Concrete, { shadow = true })
	end
	for _, z in zs do
		box(folder, "Beam", -98.5, 98.5, 22.4, 24, z - 0.8, z + 0.8, PAL.concrete:Lerp(PAL.grime, 0.35), M.Concrete, { shadow = true })
	end
	for z = 16, platD - 3, 2.6 do
		box(folder, "Louver", -98.5, 98.5, 23.62, 24, z - 0.4, z + 0.4, rgb(56, 60, 60), M.Metal)
	end
end

-- ── 형광등: 형광관 2개 + 아래를 비추는 SurfaceLight ───────────────────────
-- state: "lit" | "glow" (은은) | "dim" (흐림) | "dead" (꺼짐)
local LAMP_BRIGHTNESS = { lit = 1.43, glow = 0.72, dim = 0.33 }
local LAMP_LIGHT_COLOR = rgb(208, 228, 222)

function StationDetail.lamp(parent: Instance, name: string, x: number, z: number, ceilingY: number, state: string, shadows: boolean)
	box(parent, name .. "_Housing", x - 4.3, x + 4.3, ceilingY - 0.5, ceilingY, z - 0.9, z + 0.9, rgb(62, 66, 68), M.Metal)

	local dead = state == "dead"
	local color = dead and rgb(88, 94, 90) or (state == "dim" and rgb(150, 166, 156) or rgb(214, 236, 226))
	local material = dead and M.SmoothPlastic or M.Neon
	local tube = part(parent, name, Vector3.new(8, 0.22, 0.28), CFrame.new(x, ceilingY - 0.65, z - 0.42), color, material)
	part(parent, name .. "_Tube2", tube.Size, CFrame.new(x, ceilingY - 0.65, z + 0.42), color, material)
	if dead then
		return
	end

	local host = part(parent, name .. "_Light", Vector3.new(8, 0.1, 1.2), CFrame.new(x, ceilingY - 0.9, z), rgb(0, 0, 0), M.SmoothPlastic, { t = 1 })
	local light = Instance.new("SurfaceLight")
	light.Face = Enum.NormalId.Bottom
	light.Angle = 165
	light.Range = 40
	light.Color = LAMP_LIGHT_COLOR
	light.Brightness = LAMP_BRIGHTNESS[state]
	light.Shadows = shadows
	light.Parent = host

	if state == "lit" then -- 천장 쪽 약한 번짐
		local glow = Instance.new("PointLight")
		glow.Brightness = 0.35
		glow.Range = 12
		glow.Color = LAMP_LIGHT_COLOR
		glow.Shadows = false
		glow.Parent = tube
	end
end

-- ── 벤치: 널판 좌석 + 금속 다리·팔걸이 (충돌용 원래 벤치는 생성기가 숨긴다) ─────────
function StationDetail.bench(parent: Instance, base: CFrame)
	local function piece(size: Vector3, offset: CFrame, color: Color3, material: Enum.Material)
		part(parent, "BenchDetail", size, base * offset, color, material)
	end
	for i = 0, 3 do
		piece(Vector3.new(6, 0.18, 0.36), CFrame.new(0, 1.75, -0.8 + i * 0.45), PAL.wood, M.WoodPlanks)
	end
	for i = 0, 2 do
		piece(Vector3.new(6, 0.34, 0.14), CFrame.new(0, 2.35 + i * 0.46, 0.82 + i * 0.08) * CFrame.Angles(math.rad(10), 0, 0), PAL.wood, M.WoodPlanks)
	end
	for _, ox in { -2.9, 0, 2.9 } do
		piece(Vector3.new(0.16, 1.66, 0.16), CFrame.new(ox, 0.83, -0.65), rgb(120, 126, 130), M.Metal)
		piece(Vector3.new(0.16, 3.4, 0.16), CFrame.new(ox, 1.7, 0.95) * CFrame.Angles(math.rad(7), 0, 0), rgb(120, 126, 130), M.Metal)
		piece(Vector3.new(0.16, 0.16, 1.9), CFrame.new(ox, 1.6, 0.05), rgb(120, 126, 130), M.Metal)
		piece(Vector3.new(0.2, 0.14, 1.5), CFrame.new(ox, 2.55, -0.05), PAL.steel, M.Metal)
	end
end

-- ── 역명판 (18 x 5 studs, 글자 면은 +Z) ──────────────────────────────────
-- center: 판 중심의 맵 로컬 좌표
function StationDetail.stationSign(parent: Instance, board: BasePart, center: Vector3, station: number)
	board.Color = rgb(214, 216, 208)
	board.Reflectance = 0.05

	local gui = Instance.new("SurfaceGui")
	gui.Face = Enum.NormalId.Back
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = 50
	gui.LightInfluence = 1
	gui.Parent = board

	local function rect(x: number, y: number, w: number, h: number, color: Color3, round: boolean?)
		local frame = Instance.new("Frame")
		frame.BorderSizePixel = 0
		frame.BackgroundColor3 = color
		frame.Position = UDim2.fromOffset(x, y)
		frame.Size = UDim2.fromOffset(w, h)
		frame.Parent = gui
		if round then
			local corner = Instance.new("UICorner")
			corner.CornerRadius = UDim.new(1, 0)
			corner.Parent = frame
		end
	end
	local function text(value: string, x: number, y: number, w: number, h: number, size: number, color: Color3, weight: Enum.FontWeight, align: Enum.TextXAlignment?)
		local label = Instance.new("TextLabel")
		label.BackgroundTransparency = 1
		label.Position = UDim2.fromOffset(x, y)
		label.Size = UDim2.fromOffset(w, h)
		label.Text = value
		label.TextSize = size
		label.TextColor3 = color
		label.FontFace = Font.fromId(SIGN_FONT_ID, weight)
		label.TextXAlignment = align or Enum.TextXAlignment.Center
		label.Parent = gui
	end

	rect(0, 150, 900, 34, PAL.line)
	rect(392, 109, 116, 116, PAL.line, true)
	rect(402, 119, 96, 96, rgb(232, 234, 226), true)
	text(tostring(100 + station), 402, 119, 96, 96, 44, rgb(20, 24, 22), Enum.FontWeight.ExtraBold)
	text(string.format("제%d역", station), 0, 8, 900, 92, 80, rgb(22, 26, 28), Enum.FontWeight.ExtraBold)
	local previous = station > 1 and string.format("제%d역", station - 1) or "종착역"
	text("‹ " .. previous, 26, 192, 300, 48, 32, rgb(48, 52, 52), Enum.FontWeight.Bold, Enum.TextXAlignment.Left)
	text(string.format("제%d역 ›", station + 1), 574, 192, 300, 48, 32, rgb(48, 52, 52), Enum.FontWeight.Bold, Enum.TextXAlignment.Right)

	-- 스테인리스 테
	for _, dy in { 2.56, -3.16 } do
		part(parent, "SignTrim", Vector3.new(18.3, 0.14, 0.5), CFrame.new(center + Vector3.new(0, dy, 0)), PAL.trim, M.Metal)
	end
	for _, dx in { -9.08, 9.08 } do
		part(parent, "SignTrim", Vector3.new(0.14, 5.7, 0.5), CFrame.new(center + Vector3.new(dx, -0.3, 0)), PAL.trim, M.Metal)
	end
end

return StationDetail
