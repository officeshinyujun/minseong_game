-- StationLayout: 역 하나의 배치(방 사각형, 문, 단단한 소품, 아이템 후보 점, 괴물 스폰 점)를 시드로 정하는 "순수" 모듈.
-- Roblox API 사용 금지 (Random/Vector3/Instance 없음): `luau tests/station_layout_test.luau`로 단독 테스트한다.
-- StationMapGenerator가 이 결과(plan)대로 파트를 짓는다.
--
-- 좌표: 맵 로컬. 선로 중심선 Z = 0 (X 방향으로 뻗음), +Z = 승강장 -> 대합실 -> 개찰구. 바닥 윗면 Y = 0.
-- 방 사각형(x0,x1,z0,z1)은 벽 중심선 기준. 벽 두께 3 = 맞닿은 두 방이 각자 안쪽 절반(1.5)씩 짓는다.
--
-- 고정(다른 스크립트가 의존: 바꾸지 말 것)
--   승강장 X[-100,100] Z[-14, 80|86|92], 선로/구덩이 Z ±11, 터널 X[±100,±175] Z[-14,35],
--   열차 정차 구역 X[-30,30] Z[-2,14] 에는 소품 금지, 승강장 소품은 Z >= 38 (기둥 중심 40 이상).
-- 시드마다 바뀌는 것
--   승강장 깊이/기둥 간격/에스컬레이터/자판기/벤치, 대합실 폭·위치·깊이·기둥 격자·역무실/매점 모서리,
--   양쪽 기계실 1~2칸(크기, 문 위치), 관계자 통로 유무, 옆방(창고/휴게실/화장실) 유무, 개찰구 위치·크기·출구 방향,
--   조명 고장 정도(역 번호가 클수록 어두움), 아이템 후보 점, 괴물 스폰 점.

local StationLayout = {}

local HALF_WALL = 1.5
local DOOR_H = 16
local APRON_DEPTH = 8 -- 문 앞 이만큼은 단단한 소품 금지
local FREE_GAP = 9 -- 벽에서 떨어져 서 있는 소품(상자, 기둥 등)은 벽/다른 소품과 이만큼 띄운다 (통로 폭 >= 6 보장, 테스트 격자 여유 포함)

StationLayout.HALF_WALL = HALF_WALL
StationLayout.DOOR_H = DOOR_H
StationLayout.HEIGHTS = {
	platform = 24,
	concourse = 18,
	gate = 18,
	tunnel = 14,
	maintenance = 18,
	corridor = 16,
	sideroom = 14,
}
StationLayout.PLATFORM_HALF_X = 100
StationLayout.TUNNEL_END_X = 175
StationLayout.TUNNEL_Z1 = 35
StationLayout.TRAIN_STRIP = { x0 = -30, x1 = 30, z0 = -2, z1 = 14 }
StationLayout.TRAIN_CENTER = { x = 0, z = 4 }
StationLayout.PIT_HALF = 11
StationLayout.PLATFORM_PROP_MIN_Z = 37.5
StationLayout.MIN_MONSTER_DIST = 75 -- 괴물 스폰은 열차 중심에서 이만큼 이상 (MonsterSpawnGate는 70 요구)
StationLayout.MAX_LOOT_DIST = 290 -- LootSystem.MAX_TRAIN_DISTANCE(320) 안쪽
StationLayout.GLASS_SIZE = 5 -- 바닥 유리 조각 더미 한 변 (studs)

-- 방 종류별 유리 더미 개수 (터널은 없음)
local GLASS_COUNT = { platform = 3, concourse = 4, gate = 1, maintenance = 1, corridor = 1, sideroom = 1 }

-- ───────── PRNG (xorshift32 + 시드 섞기). Roblox Random 대신: CLI 테스트 가능 ─────────

local TWO32 = 4294967296

local function mul32(a: number, b: number): number
	local aLo, aHi = a % 65536, math.floor(a / 65536)
	local bLo, bHi = b % 65536, math.floor(b / 65536)
	return ((aHi * bLo + aLo * bHi) % 65536 * 65536 + aLo * bLo) % TWO32
end

local function mixSeed(seed: number, salt: number): number
	local h = math.floor(math.abs(seed)) % TWO32
	h = bit32.bxor(h, mul32(math.floor(math.abs(salt)) % TWO32, 0x9E3779B1))
	h = bit32.bxor(h, bit32.rshift(h, 16))
	h = mul32(h, 0x85EBCA6B)
	h = bit32.bxor(h, bit32.rshift(h, 13))
	h = mul32(h, 0xC2B2AE35)
	h = bit32.bxor(h, bit32.rshift(h, 16))
	if h == 0 then
		h = 0x6D2B79F5
	end
	return h
end

local Rng = {}
Rng.__index = Rng

export type Rng = typeof(setmetatable({} :: { s: number }, Rng))

function Rng.next(self: Rng): number
	local x = self.s
	x = bit32.bxor(x, bit32.lshift(x, 13))
	x = bit32.bxor(x, bit32.rshift(x, 17))
	x = bit32.bxor(x, bit32.lshift(x, 5))
	self.s = x
	return x / TWO32
end

function Rng.range(self: Rng, a: number, b: number): number
	return a + (b - a) * self:next()
end

function Rng.int(self: Rng, a: number, b: number): number
	return a + math.floor(self:next() * (b - a + 1))
end

function Rng.chance(self: Rng, p: number): boolean
	return self:next() < p
end

function Rng.pick<T>(self: Rng, list: { T }): T
	return list[self:int(1, #list)]
end

function Rng.shuffle<T>(self: Rng, list: { T }): { T }
	for i = #list, 2, -1 do
		local j = self:int(1, i)
		list[i], list[j] = list[j], list[i]
	end
	return list
end

-- seed: 아무 정수, salt: 같은 시드에서 다른 수열이 필요할 때 (역 번호, 장식용 등)
function StationLayout.newRng(seed: number, salt: number?): Rng
	local self = setmetatable({ s = mixSeed(seed, salt or 0) }, Rng)
	return self
end

-- ───────── 사각형 보조 ─────────

export type Rect = { x0: number, x1: number, z0: number, z1: number }

local function rect(x0: number, x1: number, z0: number, z1: number): Rect
	if x0 > x1 then
		x0, x1 = x1, x0
	end
	if z0 > z1 then
		z0, z1 = z1, z0
	end
	return { x0 = x0, x1 = x1, z0 = z0, z1 = z1 }
end

local function overlaps(a: Rect, b: Rect, pad: number?): boolean
	local p = pad or 0
	return a.x0 < b.x1 + p and b.x0 < a.x1 + p and a.z0 < b.z1 + p and b.z0 < a.z1 + p
end

local function inside(inner: Rect, outer: Rect): boolean
	return inner.x0 >= outer.x0 and inner.x1 <= outer.x1 and inner.z0 >= outer.z0 and inner.z1 <= outer.z1
end

local function interior(room: Rect, extra: number?): Rect
	local m = HALF_WALL + (extra or 0)
	return { x0 = room.x0 + m, x1 = room.x1 - m, z0 = room.z0 + m, z1 = room.z1 - m }
end

local function pointIn(x: number, z: number, r: Rect, pad: number?): boolean
	local p = pad or 0
	return x >= r.x0 - p and x <= r.x1 + p and z >= r.z0 - p and z <= r.z1 + p
end

local function round(v: number): number
	return math.floor(v + 0.5)
end

StationLayout.rect = rect
StationLayout.overlaps = overlaps
StationLayout.inside = inside
StationLayout.interior = interior
StationLayout.pointIn = pointIn

-- ───────── 방 / 문 ─────────

local function addRoom(plan, id: string, kind: string, x0: number, x1: number, z0: number, z1: number, side: number?)
	local r: any = rect(x0, x1, z0, z1)
	r.id = id
	r.kind = kind
	r.side = side or 0
	r.h = StationLayout.HEIGHTS[kind]
	table.insert(plan.rooms, r)
	plan.roomById[id] = r
	return r
end

-- 두 방이 맞닿은 경계. axis "X": 벽이 X 방향으로 뻗고 z = fixed / "Z": 벽이 Z 방향, x = fixed. 반환 fixed, lo, hi (없으면 nil)
function StationLayout.sharedSpan(a: Rect, b: Rect, axis: string): (number?, number, number)
	local fixed: number? = nil
	if axis == "X" then
		if math.abs(a.z1 - b.z0) < 0.01 then
			fixed = a.z1
		elseif math.abs(b.z1 - a.z0) < 0.01 then
			fixed = a.z0
		end
		if fixed == nil then
			return nil, 0, 0
		end
		local lo, hi = math.max(a.x0, b.x0), math.min(a.x1, b.x1)
		if hi - lo <= 0 then
			return nil, 0, 0
		end
		return fixed, lo, hi
	end
	if math.abs(a.x1 - b.x0) < 0.01 then
		fixed = a.x1
	elseif math.abs(b.x1 - a.x0) < 0.01 then
		fixed = a.x0
	end
	if fixed == nil then
		return nil, 0, 0
	end
	local lo, hi = math.max(a.z0, b.z0), math.min(a.z1, b.z1)
	if hi - lo <= 0 then
		return nil, 0, 0
	end
	return fixed, lo, hi
end

local function addDoor(plan, a, b, axis: string, c: number, w: number, h: number?)
	local fixed = StationLayout.sharedSpan(a, b, axis)
	assert(fixed ~= nil, "door between non-adjacent rooms " .. a.id .. " / " .. b.id)
	local d = { a = a.id, b = b.id, axis = axis, fixed = fixed, c = c, w = w, h = h or DOOR_H }
	table.insert(plan.doors, d)
	return d
end

-- [lo, hi] 경계에 폭 w 문을 끝에서 margin 이상 띄워 놓을 중심. 자리가 없으면 nil
local function doorCenter(rng: Rng, lo: number, hi: number, w: number, margin: number?, prefer: number?, jitter: number?): number?
	local m = margin or 3
	local a, b = lo + m + w * 0.5, hi - m - w * 0.5
	if b < a then
		return nil
	end
	local v
	if prefer then
		v = prefer + rng:range(-(jitter or 0), jitter or 0)
	else
		v = rng:range(a, b)
	end
	v = math.clamp(round(v), math.ceil(a), math.floor(b))
	if v < a or v > b then
		v = (a + b) * 0.5
	end
	return v
end

local function doorApron(d, depth: number): Rect
	local half = d.w * 0.5
	if d.axis == "X" then
		return rect(d.c - half, d.c + half, d.fixed - HALF_WALL - depth, d.fixed + HALF_WALL + depth)
	end
	return rect(d.fixed - HALF_WALL - depth, d.fixed + HALF_WALL + depth, d.c - half, d.c + half)
end
StationLayout.doorApron = doorApron

-- 방의 네 벽 (각 방이 안쪽 절반만 짓는다). inward: 방 안쪽 방향 부호. openings: 이 벽에 난 문들.
-- 터널은 승강장 쪽/끝(공허) 벽을 짓지 않는다 (skip = true).
function StationLayout.roomWalls(plan, room)
	local walls = {
		{ side = "N", axis = "X", fixed = room.z0, inward = 1, lo = room.x0, hi = room.x1 },
		{ side = "S", axis = "X", fixed = room.z1, inward = -1, lo = room.x0, hi = room.x1 },
		{ side = "W", axis = "Z", fixed = room.x0, inward = 1, lo = room.z0 + HALF_WALL, hi = room.z1 - HALF_WALL },
		{ side = "E", axis = "Z", fixed = room.x1, inward = -1, lo = room.z0 + HALF_WALL, hi = room.z1 - HALF_WALL },
	}
	for _, wall in ipairs(walls) do
		wall.openings = {}
		for _, d in ipairs(plan.doors) do
			if (d.a == room.id or d.b == room.id) and d.axis == wall.axis and math.abs(d.fixed - wall.fixed) < 0.01 then
				table.insert(wall.openings, { c = d.c, w = d.w, h = d.h })
			end
		end
		if room.kind == "tunnel" and wall.axis == "Z" then
			wall.skip = true
		end
	end
	return walls
end

-- 벽 선(axis, fixed)의 [lo, hi] 구간에 문이 없으면 true (벽에 붙는 장식 배치용)
function StationLayout.wallSpanFree(plan, axis: string, fixed: number, lo: number, hi: number, margin: number?): boolean
	local m = margin or 1
	if lo > hi then
		lo, hi = hi, lo
	end
	for _, d in ipairs(plan.doors) do
		if d.axis == axis and math.abs(d.fixed - fixed) < 2 then
			if lo < d.c + d.w * 0.5 + m and d.c - d.w * 0.5 - m < hi then
				return false
			end
		end
	end
	return true
end

-- 사각형이 단단한 소품과 겹치지 않으면 true (장식이 소품을 뚫지 않게)
function StationLayout.clearOfSolids(plan, r: Rect, pad: number?): boolean
	for _, s in ipairs(plan.solids) do
		if overlaps(r, s, pad or 0) then
			return false
		end
	end
	return true
end

-- ───────── 소품 배치 보조 ─────────

local function canPlace(plan, room, fp: Rect, pad: number?, freeStanding: boolean?): boolean
	if not inside(fp, interior(room, freeStanding and FREE_GAP or 0)) then
		return false
	end
	if room.kind == "platform" and fp.z0 < StationLayout.PLATFORM_PROP_MIN_Z then
		return false
	end
	if overlaps(fp, StationLayout.TRAIN_STRIP, 2) then
		return false
	end
	for _, ap in ipairs(plan.aprons) do
		if overlaps(fp, ap) then
			return false
		end
	end
	local p = pad or 1
	if freeStanding then
		p = math.max(p, FREE_GAP)
	end
	for _, s in ipairs(plan.solids) do
		if overlaps(fp, s, p) then
			return false
		end
	end
	return true
end

local function addProp(plan, room, prop, fp: Rect?)
	prop.room = room.id
	prop.fp = fp
	table.insert(plan.props, prop)
	if fp then
		table.insert(plan.solids, fp)
	end
	return prop
end

-- 날개(side s) 좌표: abs 값 a 를 부호 있는 X 로
local function sx(s: number, a: number): number
	return s * a
end

-- ───────── 방별 소품 ─────────

local function planPlatform(plan, rng: Rng, platform)
	local platD = platform.z1
	local zA = 40 + rng:pick({ 0, 2 })
	local zB = math.floor((zA + platD - 2) / 2)
	local spacing = rng:pick({ 24, 28, 32 })
	local offset = rng:chance(0.5) and 0 or spacing / 2
	local xs = {}
	do
		local x = offset
		while x <= 86 do
			table.insert(xs, x)
			if x ~= 0 then
				table.insert(xs, -x)
			end
			x += spacing
		end
		table.sort(xs)
	end
	plan.platformInfo = {
		depth = platD,
		rowA = zA,
		rowB = zB,
		pillarSpacing = spacing,
		pillarXs = xs,
		lampRows = { 22, round((zA + zB) / 2) + 1, platD - 13 },
	}
	for _, x in ipairs(xs) do
		for _, z in ipairs({ zA, zB }) do
			addProp(plan, platform, { kind = "pillar", x = x, z = z, h = platform.h }, rect(x - 2.3, x + 2.3, z - 2.3, z + 2.3))
		end
	end

	-- 장식 정지 에스컬레이터 (남쪽 벽에 붙음)
	for _, s in ipairs({ 1, -1 }) do
		if rng:chance(0.75) then
			local fp = rect(sx(s, 45.6), sx(s, 76), platD - 12.6, platD - 1.5)
			if canPlace(plan, platform, fp, 4) then
				addProp(plan, platform, { kind = "escalator", s = s, zWall = platD }, fp)
			end
		end
	end

	-- 자판기 (남쪽 벽, 2대씩 묶음)
	local wanted = rng:int(2, 4)
	local placed = 0
	for _ = 1, 24 do
		if placed >= wanted then
			break
		end
		local x = rng:int(-15, 14) * 6
		local dir = rng:chance(0.5) and 1 or -1
		for k = 0, 1 do
			if placed < wanted then
				local cx = x + dir * k * 6
				local fp = rect(cx - 2.5, cx + 2.5, platD - 4.8, platD - 1.5)
				if canPlace(plan, platform, fp, 0.5) then
					placed += 1
					addProp(plan, platform, { kind = "vending", x = cx, zBack = platD - 1.8, accent = rng:int(1, 4), lit = rng:chance(0.5) }, fp)
				end
			end
		end
	end

	-- 벤치: 앞줄 기둥 사이, 선로를 바라본다
	for i = 1, #xs - 1 do
		local m = (xs[i] + xs[i + 1]) / 2
		if rng:chance(0.75) then
			local fp = rect(m - 3.1, m + 3.1, zA - 1.2, zA + 1.2)
			if canPlace(plan, platform, fp, 1) then
				addProp(plan, platform, { kind = "bench", x = m, z = zA, yaw = 0 }, fp)
			end
		end
	end
	-- 쓰레기통: 앞줄 기둥 뒤
	for _, x in ipairs(xs) do
		if rng:chance(0.3) then
			local z = zA + 3.8
			local fp = rect(x - 1.4, x + 1.4, z - 1.4, z + 1.4)
			if canPlace(plan, platform, fp, 0) then
				addProp(plan, platform, { kind = "trash", x = x, z = z }, fp)
			end
		end
	end
	-- 소화기함 (장식): 뒷줄 기둥 두 개
	local picks = rng:shuffle(table.clone(xs))
	for i = 1, math.min(2, #picks) do
		addProp(plan, platform, { kind = "firecab", x = picks[i], z = zB }, nil)
	end
end

local function planConcourse(plan, rng: Rng, conc)
	local inner = interior(conc)

	-- 역무실 / 매점: 비어 있는 모서리
	local corners = rng:shuffle({
		{ sx = 1, sz = -1 },
		{ sx = -1, sz = -1 },
		{ sx = 1, sz = 1 },
		{ sx = -1, sz = 1 },
	})
	local used = {}
	for _, spec in ipairs({ { kind = "office", w = 19.5, d = 16.5 }, { kind = "kiosk", w = 19.5, d = 14.5 } }) do
		for ci, corner in ipairs(corners) do
			if not used[ci] then
				local x0 = corner.sx > 0 and inner.x1 - spec.w or inner.x0
				local z0 = corner.sz < 0 and inner.z0 or inner.z1 - spec.d
				local fp = rect(x0, x0 + spec.w, z0, z0 + spec.d)
				if canPlace(plan, conc, fp, 2) then
					used[ci] = true
					addProp(plan, conc, { kind = spec.kind, sx = corner.sx, sz = corner.sz }, fp)
					break
				end
			end
		end
	end

	-- 기둥 격자
	local colSp = rng:pick({ 24, 28, 32 })
	local rowSp = rng:pick({ 22, 25, 28 })
	local halfW = (conc.x1 - conc.x0) / 2
	local cx = (conc.x0 + conc.x1) / 2
	local dxs = {}
	local start = rng:chance(0.5) and 0 or colSp / 2
	local dx = start
	while dx <= halfW - 14 do
		table.insert(dxs, dx)
		if dx ~= 0 then
			table.insert(dxs, -dx)
		end
		dx += colSp
	end
	local zs = {}
	local z = conc.z0 + 26 + rng:int(0, 3) * 2
	while z <= conc.z1 - 22 do
		table.insert(zs, z)
		z += rowSp
	end
	plan.concourseInfo = { colSpacing = colSp, rowSpacing = rowSp, pillarRows = #zs, pillarCols = #dxs }
	local pillars = {}
	for _, pz in ipairs(zs) do
		for _, d in ipairs(dxs) do
			local px = cx + d
			local fp = rect(px - 2.3, px + 2.3, pz - 2.3, pz + 2.3)
			if canPlace(plan, conc, fp, 0, true) then
				table.insert(pillars, addProp(plan, conc, { kind = "pillar", x = px, z = pz, h = conc.h }, fp))
			end
		end
	end

	-- 승차권 발매기 (남쪽 벽, 3대 한 묶음)
	local banks = 0
	local wantBanks = rng:int(1, 2)
	for _ = 1, 14 do
		if banks >= wantBanks then
			break
		end
		local bc = round(rng:range(inner.x0 + 9, inner.x1 - 9))
		local fp = rect(bc - 8, bc + 8, inner.z1 - 3.1, inner.z1)
		if canPlace(plan, conc, fp, 4) then
			banks += 1
			addProp(plan, conc, { kind = "tickets", x = bc, zBack = inner.z1 - 0.3 }, fp)
		end
	end

	-- 옆벽 벤치
	for _, s in ipairs({ 1, -1 }) do
		local edge = s > 0 and inner.x1 or inner.x0
		for _ = 1, 3 do
			local bz = round(rng:range(inner.z0 + 24, inner.z1 - 10))
			local fp = rect(edge - s * 2.4, edge, bz - 3.2, bz + 3.2)
			if canPlace(plan, conc, fp, 2) then
				addProp(plan, conc, { kind = "bench", x = edge - s * 1.3, z = bz, yaw = s * 90 }, fp)
				break
			end
		end
	end

	-- 쓰레기통: 기둥 옆
	rng:shuffle(pillars)
	for i = 1, math.min(2, #pillars) do
		local p = pillars[i]
		local bx, bz = p.x + 3.8, p.z
		local fp = rect(bx - 1.4, bx + 1.4, bz - 1.4, bz + 1.4)
		if canPlace(plan, conc, fp, 0) then
			addProp(plan, conc, { kind = "trash", x = bx, z = bz }, fp)
		end
	end
end

local function planMaintenance(plan, rng: Rng, room)
	local s = room.side
	local inner = interior(room)
	local a0 = math.min(math.abs(inner.x0), math.abs(inner.x1)) -- 안쪽(승강장 쪽) 벽면
	local a1 = math.max(math.abs(inner.x0), math.abs(inner.x1)) -- 바깥 벽면

	-- 바깥 벽 배전반
	local cabinetZs = {}
	local zc = inner.z0 + 7
	while zc <= inner.z1 - 7 do
		table.insert(cabinetZs, zc)
		zc += 10
	end
	rng:shuffle(cabinetZs)
	local cabinets = 0
	local wantCabinets = rng:int(2, 4)
	for _, cz in ipairs(cabinetZs) do
		if cabinets >= wantCabinets then
			break
		end
		local fp = rect(sx(s, a1 - 2.7), sx(s, a1), cz - 3.5, cz + 3.5)
		if canPlace(plan, room, fp, 1) then
			cabinets += 1
			addProp(plan, room, { kind = "cabinet", s = s, xFace = sx(s, a1 - 2.7), xWall = sx(s, a1), z = cz, lit = cabinets == 2 }, fp)
		end
	end

	-- 안쪽 벽 선반
	for _ = 1, 8 do
		local len = rng:pick({ 30, 40, 50 })
		if inner.z1 - inner.z0 > len + 4 then
			local z0 = round(rng:range(inner.z0, inner.z1 - len))
			local fp = rect(sx(s, a0), sx(s, a0 + 3), z0, z0 + len)
			if canPlace(plan, room, fp, 1) then
				addProp(plan, room, { kind = "shelf", s = s, xWall = sx(s, a0), z0 = z0, z1 = z0 + len }, fp)
				break
			end
		end
	end

	-- 북쪽 벽 작업대
	for _ = 1, 8 do
		local xa = round(rng:range(a0 + 4, a1 - 14))
		local fp = rect(sx(s, xa), sx(s, xa + 10), inner.z0, inner.z0 + 3)
		if canPlace(plan, room, fp, 1) then
			addProp(plan, room, { kind = "workbench", x0 = sx(s, xa), x1 = sx(s, xa + 10), zWall = inner.z0 }, fp)
			break
		end
	end

	-- 상자 / 발전기 (떠 있는 소품)
	local function freeSpot(w: number, d: number): Rect?
		local free = interior(room, FREE_GAP)
		if free.x1 - free.x0 < w or free.z1 - free.z0 < d then
			return nil
		end
		for _ = 1, 16 do
			local x = round(rng:range(free.x0, free.x1 - w))
			local z = round(rng:range(free.z0, free.z1 - d))
			local fp = rect(x, x + w, z, z + d)
			if canPlace(plan, room, fp, 0, true) then
				return fp
			end
		end
		return nil
	end
	if rng:chance(0.8) then
		local fp = freeSpot(10, 8)
		if fp then
			addProp(plan, room, { kind = "generator", s = s }, fp)
		end
	end
	for _ = 1, rng:int(2, 4) do
		local size = rng:pick({ 5, 6, 8 })
		local fp = freeSpot(size, size)
		if fp then
			addProp(plan, room, { kind = "crate", stacked = rng:chance(0.5) }, fp)
		end
	end

	-- 매달린 전구 (장식)
	local bulbs = {}
	for i = 1, rng:int(2, 4) do
		table.insert(bulbs, {
			x = round(rng:range(inner.x0 + 6, inner.x1 - 6)),
			z = round(rng:range(inner.z0 + 6, inner.z1 - 6)),
			lit = i == 1 or not rng:chance(plan.damage + 0.25),
		})
	end
	room.bulbs = bulbs
end

local function planCorridor(plan, rng: Rng, room)
	local s = room.side
	local inner = interior(room)
	local a0 = math.min(math.abs(inner.x0), math.abs(inner.x1))
	local a1 = math.max(math.abs(inner.x0), math.abs(inner.x1))
	for _ = 1, 8 do
		local len = rng:pick({ 15, 20, 25 })
		if a1 - a0 > len + 8 then
			local xa = round(rng:range(a0 + 4, a1 - len - 4))
			local fp = rect(sx(s, xa), sx(s, xa + len), inner.z1 - 2.5, inner.z1)
			if canPlace(plan, room, fp, 1) then
				addProp(plan, room, { kind = "lockers", x0 = sx(s, xa), x1 = sx(s, xa + len), zWall = inner.z1, dir = -1 }, fp)
				break
			end
		end
	end
end

local function planSideRoom(plan, rng: Rng, room)
	local s = room.side
	local inner = interior(room)
	local a0 = math.min(math.abs(inner.x0), math.abs(inner.x1))
	local a1 = math.max(math.abs(inner.x0), math.abs(inner.x1))
	local variant = room.variant
	if variant == "Storage" then
		for _ = 1, 6 do
			local len = math.min(20, inner.z1 - inner.z0 - 4)
			local z0 = round(rng:range(inner.z0, inner.z1 - len))
			local fp = rect(sx(s, a1 - 3), sx(s, a1), z0, z0 + len)
			if canPlace(plan, room, fp, 1) then
				addProp(plan, room, { kind = "shelf", s = -s, xWall = sx(s, a1), z0 = z0, z1 = z0 + len }, fp)
				break
			end
		end
		for _ = 1, 2 do
			local free = interior(room, FREE_GAP)
			if free.x1 - free.x0 >= 5 and free.z1 - free.z0 >= 5 then
				local x = round(rng:range(free.x0, free.x1 - 5))
				local z = round(rng:range(free.z0, free.z1 - 5))
				local fp = rect(x, x + 5, z, z + 5)
				if canPlace(plan, room, fp, 0, true) then
					addProp(plan, room, { kind = "crate", stacked = rng:chance(0.4) }, fp)
				end
			end
		end
	elseif variant == "StaffRoom" then
		local len = math.min(20, a1 - a0 - 6)
		if len >= 8 then
			local xa = round(rng:range(a0 + 3, a1 - len - 3))
			local fp = rect(sx(s, xa), sx(s, xa + len), inner.z1 - 2.5, inner.z1)
			if canPlace(plan, room, fp, 1) then
				addProp(plan, room, { kind = "lockers", x0 = sx(s, xa), x1 = sx(s, xa + len), zWall = inner.z1, dir = -1 }, fp)
			end
		end
		local cxr, czr = (inner.x0 + inner.x1) / 2, (inner.z0 + inner.z1) / 2 - 2
		local fp = rect(cxr - 4, cxr + 4, czr - 2, czr + 2)
		if canPlace(plan, room, fp, 0, true) then
			addProp(plan, room, { kind = "table", x = cxr, z = czr }, fp)
		end
	else -- Restroom: 바깥 벽에 칸막이 칸
		local len = math.min(15, inner.z1 - inner.z0 - 10)
		if len >= 10 then
			for _ = 1, 6 do
				local z0 = round(rng:range(inner.z0 + 2, inner.z1 - len - 2))
				local fp = rect(sx(s, a1 - 6), sx(s, a1), z0, z0 + len)
				if canPlace(plan, room, fp, 1) then
					addProp(plan, room, { kind = "stalls", s = s, xWall = sx(s, a1), z0 = z0, z1 = z0 + len }, fp)
					break
				end
			end
		end
	end
end

local function planGate(plan, rng: Rng, gate)
	local inner = interior(gate)
	local gx = (gate.x0 + gate.x1) / 2
	local halfIn = (inner.x1 - inner.x0) / 2
	local tz = gate.z0 + 14
	local turnstileAx = {}
	for _, ax in ipairs({ 12, 16, 20, 24 }) do
		if ax + 0.6 <= halfIn - 2.5 then
			table.insert(turnstileAx, ax)
		end
	end
	for _, s in ipairs({ 1, -1 }) do
		for i, ax in ipairs(turnstileAx) do
			local x = gx + s * ax
			addProp(plan, gate, { kind = "turnstile", x = x, z = tz, s = s, arm = i < #turnstileAx, red = ax == 20 }, rect(x - 0.6, x + 0.6, tz - 2.25, tz + 2.25))
		end
		addProp(plan, gate, { kind = "staffpost", x = gx + s * 9, z = tz, s = s }, rect(gx + s * 8.4, gx + s * 9.6, tz - 0.6, tz + 0.6))
	end
	plan.gateInfo = { x = gx, turnstileZ = tz, halfInner = halfIn }

	-- 출구 계단 + 셔터 (안쪽 벽면 기준)
	local st = rng:chance(0.5) and 1 or -1
	local sx0, sx1 = gx + st * (halfIn - 17.5), gx + st * (halfIn - 1.5)
	addProp(plan, gate, { kind = "stairs", st = st, x0 = math.min(sx0, sx1), x1 = math.max(sx0, sx1), zWall = inner.z1 }, rect(sx0, sx1, inner.z1 - 12, inner.z1))
	local c2 = gx - st * (halfIn - 13)
	addProp(plan, gate, { kind = "shutter", x0 = c2 - 10, x1 = c2 + 10, zWall = inner.z1 }, nil)
	plan.gateInfo.stairsSide = st

	-- 정산기 (계단 반대쪽 옆벽)
	local wallX = gx - st * halfIn
	local fp = rect(wallX, wallX + st * 2.4, gate.z0 + 26, gate.z0 + 30)
	if canPlace(plan, gate, fp, 1) then
		addProp(plan, gate, { kind = "faremachine", xWall = wallX, dir = st, z0 = gate.z0 + 26, z1 = gate.z0 + 30 }, fp)
	end

	plan.extraction = { x = gx, z = gate.z1 - 13 }
	plan.spawn = { x = gx, z = gate.z1 - 11 }
end

-- ───────── 아이템 후보 / 괴물 스폰 ─────────

local LOOT_RULES = {
	platform = { n = 6, pools = { "Coin", "Battery", "Common", "Rare", "Common", "Coin" } },
	concourse = { n = 6, pools = { "Coin", "Battery", "Common", "Rare", "Common", "Battery" } },
	gate = { n = 3, pools = { "Battery", "Common", "Coin" } },
	maintenance = { n = 2, pools = { "Rare", "Battery", "Rare", "Common" } },
	corridor = { n = 2, pools = { "Common", "Coin" } },
	sideroom = { n = 2, pools = { "Rare", "Battery", "Coin" } },
}

local function freeOfSolids(plan, x: number, z: number, pad: number): boolean
	for _, s in ipairs(plan.solids) do
		if pointIn(x, z, s, pad) then
			return false
		end
	end
	return true
end

local function planLoot(plan, rng: Rng)
	local tc = StationLayout.TRAIN_CENTER
	for _, room in ipairs(plan.rooms) do
		local rule = LOOT_RULES[room.kind]
		if rule then
			local n = rule.n
			if room.kind == "maintenance" and (room.x1 - room.x0) * (room.z1 - room.z0) > 6000 then
				n += 1
			end
			local area = interior(room, 3)
			if room.kind == "platform" then
				area.z0 = math.max(area.z0, 20)
			end
			local got = 0
			for _ = 1, 60 do
				if got >= n then
					break
				end
				local x = rng:range(area.x0, area.x1)
				local z = rng:range(area.z0, area.z1)
				local ok = freeOfSolids(plan, x, z, 3.5)
					and not pointIn(x, z, StationLayout.TRAIN_STRIP, 4)
					and math.sqrt((x - tc.x) ^ 2 + (z - tc.z) ^ 2) <= StationLayout.MAX_LOOT_DIST
				if ok then
					for _, other in ipairs(plan.loot) do
						if (other.x - x) ^ 2 + (other.z - z) ^ 2 < 100 then
							ok = false
							break
						end
					end
				end
				if ok then
					got += 1
					table.insert(plan.loot, {
						x = round(x * 2) / 2,
						z = round(z * 2) / 2,
						pool = rule.pools[((got - 1) % #rule.pools) + 1],
						chance = round((0.8 + rng:next() * 0.15) * 100) / 100,
						room = room.id,
					})
				end
			end
		end
	end
end

local function planMonsterSpawns(plan, rng: Rng)
	local tc = StationLayout.TRAIN_CENTER
	local candidates = {}
	for _, room in ipairs(plan.rooms) do
		local k = room.kind
		if k == "maintenance" or k == "corridor" or k == "sideroom" or k == "gate" or k == "concourse" then
			local area = interior(room, 6)
			if k == "concourse" then
				area.z0 = math.max(area.z0, (room.z0 + room.z1) / 2)
			end
			if area.x1 > area.x0 and area.z1 > area.z0 then
				for _ = 1, 20 do
					local x = round(rng:range(area.x0, area.x1))
					local z = round(rng:range(area.z0, area.z1))
					if freeOfSolids(plan, x, z, 5) and math.sqrt((x - tc.x) ^ 2 + (z - tc.z) ^ 2) >= StationLayout.MIN_MONSTER_DIST then
						local radius = math.clamp(round(math.max(room.x1 - room.x0, room.z1 - room.z0) * 0.6 + 30), 50, 110)
						table.insert(candidates, { x = x, z = z, patrolRadius = radius, room = room.id, prio = (k == "maintenance") and 0 or 1 })
						break
					end
				end
			end
		end
	end
	rng:shuffle(candidates)
	-- 기계실을 먼저, 같은 방은 한 번만
	table.sort(candidates, function(a, b)
		return a.prio < b.prio
	end)
	local want = rng:int(2, 3)
	for _, c in ipairs(candidates) do
		if #plan.monsterSpawns >= want then
			break
		end
		table.insert(plan.monsterSpawns, { x = c.x, z = c.z, patrolRadius = c.patrolRadius, room = c.room })
	end
end

-- 바닥에 깔리는 유리 조각 더미 (밟으면 소리 + 둔화: GlassTrapManager). 단단한 소품, 열차 문 앞, 시작 지점은 피한다.
local function planGlass(plan, rng: Rng)
	local half = StationLayout.GLASS_SIZE / 2
	for _, room in ipairs(plan.rooms) do
		local n = GLASS_COUNT[room.kind]
		if n then
			local area = interior(room, half + 1)
			if room.kind == "platform" then
				area.z0 = math.max(area.z0, 20)
			end
			local got = 0
			for _ = 1, 60 do
				if got >= n then
					break
				end
				local x = round(rng:range(area.x0, area.x1) * 2) / 2
				local z = round(rng:range(area.z0, area.z1) * 2) / 2
				local ok = freeOfSolids(plan, x, z, half + 0.5)
					and not pointIn(x, z, StationLayout.TRAIN_STRIP, 6)
					and (x - plan.spawn.x) ^ 2 + (z - plan.spawn.z) ^ 2 >= 144
				if ok then
					for _, other in ipairs(plan.glass) do
						if (other.x - x) ^ 2 + (other.z - z) ^ 2 < 196 then
							ok = false
							break
						end
					end
				end
				if ok then
					got += 1
					table.insert(plan.glass, { x = x, z = z, yaw = rng:range(0, 360), room = room.id })
				end
			end
		end
	end
end

-- ───────── 전체 배치 ─────────

function StationLayout.plan(seed: number, stationNumber: number?)
	local station = math.max(1, math.floor(stationNumber or 1))
	local rng = StationLayout.newRng(seed, station)
	local plan: any = {
		seed = seed,
		station = station,
		rooms = {},
		roomById = {},
		doors = {},
		props = {},
		solids = {},
		aprons = {},
		loot = {},
		monsterSpawns = {},
		glass = {},
	}
	-- 조명 고장 정도 0..0.6: 뒤 역일수록 어둡다
	plan.damage = math.clamp(0.06 + (station - 1) * 0.022 + rng:range(-0.03, 0.06), 0, 0.6)

	-- 1. 승강장 + 양쪽 터널 (고정)
	local platD = rng:pick({ 80, 86, 92 })
	local platform = addRoom(plan, "ArrivalPlatform", "platform", -100, 100, -14, platD, 0)
	local tunnels = {}
	for _, s in ipairs({ 1, -1 }) do
		local t = addRoom(plan, s > 0 and "Tunnel_East" or "Tunnel_West", "tunnel", sx(s, 100), sx(s, 175), -14, 35, s)
		tunnels[s] = t
		addDoor(plan, platform, t, "Z", 10.5, 46, StationLayout.HEIGHTS.tunnel)
	end

	-- 2. 대합실 폭/위치 (깊이는 통로가 들어가게 나중에)
	local W = rng:pick({ 54, 60, 66, 72 })
	local cxChoices = {}
	for _, v in ipairs({ -18, -12, -6, 0, 6, 12, 18 }) do
		if math.abs(v) + W <= 88 then
			table.insert(cxChoices, v)
		end
	end
	local cx = rng:pick(cxChoices)

	-- 3. 기계실 날개: 한쪽에 1~2칸, 첫 칸은 승강장 끝벽 문으로 연결
	local wings = {}
	for _, s in ipairs({ 1, -1 }) do
		local suffix = s > 0 and "East" or "West"
		local wing: any = { s = s, rooms = {} }
		if rng:chance(0.55) then
			local mw1 = rng:pick({ 60, 66, 75 })
			local h1 = rng:int(24, 32) * 2
			local mw2 = rng:pick({ 50, 60, 66, 75 })
			local h2 = rng:int(20, 30) * 2
			local r1 = addRoom(plan, "Maintenance_" .. suffix .. "_1", "maintenance", sx(s, 100), sx(s, 100 + mw1), 35, 35 + h1, s)
			local r2 = addRoom(plan, "Maintenance_" .. suffix .. "_2", "maintenance", sx(s, 100), sx(s, 100 + mw2), 35 + h1, 35 + h1 + h2, s)
			table.insert(wing.rooms, r1)
			table.insert(wing.rooms, r2)
			local w = rng:pick({ 14, 16, 20 })
			local c = doorCenter(rng, 100, 100 + math.min(mw1, mw2), w) :: number
			addDoor(plan, r1, r2, "X", sx(s, c), w)
		else
			local mw = rng:pick({ 60, 66, 75 })
			local h = rng:int(36, 55) * 2
			table.insert(wing.rooms, addRoom(plan, "Maintenance_" .. suffix .. "_1", "maintenance", sx(s, 100), sx(s, 100 + mw), 35, 35 + h, s))
		end
		local first = wing.rooms[1]
		local w = rng:pick({ 16, 20 })
		local c = doorCenter(rng, 35, math.min(platD, first.z1), w) :: number
		addDoor(plan, platform, first, "Z", c, w)
		wing.endRoom = wing.rooms[#wing.rooms]
		wing.mEnd = wing.endRoom.z1
		wing.endW = math.abs(wing.endRoom.x1 - wing.endRoom.x0)
		wing.corridorDepth = rng:int(13, 17) * 2
		wing.wantCorridor = rng:chance(0.8)
		wings[s] = wing
	end

	-- 4. 대합실 깊이: 원하는 통로가 옆벽에 붙을 만큼
	local baseD = rng:int(48, 62) * 2
	local D = baseD
	for _, s in ipairs({ 1, -1 }) do
		local wing = wings[s]
		if wing.wantCorridor then
			local need = wing.mEnd + wing.corridorDepth + 8 - platD
			if need > 140 then
				wing.wantCorridor = false
			else
				D = math.max(D, need)
			end
		end
	end
	D = math.ceil(D / 2) * 2
	local concourse = addRoom(plan, "Concourse", "concourse", cx - W, cx + W, platD, platD + D, 0)

	-- 승강장 -> 대합실 계단 출입구 (1~2개)
	do
		local w = rng:pick({ 24, 28 })
		local prefer = cx + rng:pick({ 0, 0, -W * 0.45, W * 0.45 })
		local c = doorCenter(rng, concourse.x0, concourse.x1, w, 4, prefer, 4) :: number
		addDoor(plan, platform, concourse, "X", c, w)
		if rng:chance(0.35) then
			local w2 = rng:pick({ 16, 20 })
			for _ = 1, 8 do
				local c2 = doorCenter(rng, concourse.x0, concourse.x1, w2, 4)
				if c2 and math.abs(c2 - c) >= (w + w2) / 2 + 12 then
					addDoor(plan, platform, concourse, "X", c2, w2)
					break
				end
			end
		end
	end

	-- 5. 관계자 통로: 기계실 끝방 -> 대합실 옆벽
	for _, s in ipairs({ 1, -1 }) do
		local wing = wings[s]
		if wing.wantCorridor then
			local suffix = s > 0 and "East" or "West"
			local conEdge = s > 0 and concourse.x1 or concourse.x0
			local outer = sx(s, 100 + wing.endW)
			local corr = addRoom(plan, "Corridor_" .. suffix, "corridor", conEdge, outer, wing.mEnd, wing.mEnd + wing.corridorDepth, s)
			wing.corridor = corr
			local w1 = math.min(rng:pick({ 16, 20 }), wing.corridorDepth - 8)
			local c1 = doorCenter(rng, corr.z0, corr.z1, w1) :: number
			addDoor(plan, corr, concourse, "Z", c1, w1)
			local w2 = rng:pick({ 16, 20 })
			local c2 = doorCenter(rng, 100, 100 + wing.endW, w2) :: number
			addDoor(plan, corr, wing.endRoom, "X", sx(s, c2), w2)
		end
	end

	-- 6. 옆방: 대합실 옆벽과 기계실 사이 빈 공간
	local variants = { "Storage", "StaffRoom", "Restroom" }
	for _, s in ipairs({ 1, -1 }) do
		local wing = wings[s]
		local conEdge = s > 0 and concourse.x1 or concourse.x0
		local width = 100 - math.abs(conEdge)
		local zLo = platD
		local zHi = wing.corridor and wing.mEnd or concourse.z1
		local depth = rng:int(12, 20) * 2
		if width >= 22 and zHi - zLo >= depth and rng:chance(0.5) then
			local slack = math.floor((zHi - zLo - depth) / 2)
			local z0 = zLo + rng:int(0, slack) * 2
			if rng:chance(0.4) then
				z0 = zLo -- 승강장에 붙여서 승강장 쪽 문도 낼 수 있게
			end
			local suffix = s > 0 and "East" or "West"
			local room = addRoom(plan, "SideRoom_" .. suffix, "sideroom", conEdge, sx(s, 100), z0, z0 + depth, s)
			room.variant = rng:pick(variants)
			local w = math.min(rng:pick({ 12, 14 }), depth - 8)
			addDoor(plan, room, concourse, "Z", doorCenter(rng, room.z0, room.z1, w) :: number, w)
			if room.z0 == platD and rng:chance(0.5) then
				local wp = 12
				local cp = doorCenter(rng, math.abs(conEdge), 100, wp)
				if cp then
					addDoor(plan, room, platform, "X", sx(s, cp), wp)
				end
			end
			if rng:chance(0.6) then
				for _, m in ipairs(wing.rooms) do
					local fixed, lo, hi = StationLayout.sharedSpan(room, m, "Z")
					if fixed then
						local wm = 12
						local cm = doorCenter(rng, lo, hi, wm)
						if cm then
							addDoor(plan, room, m, "Z", cm, wm)
							break
						end
					end
				end
			end
		end
	end

	-- 7. 개찰구 (회수 거점)
	do
		local GW = rng:pick({ 28, 32, 35 })
		local GD = rng:pick({ 46, 50, 54 })
		local gx = cx + round(rng:pick({ 0, 0, -0.4, 0.4 }) * W)
		gx = math.clamp(gx, -(92 - GW), 92 - GW)
		local gate = addRoom(plan, "EntranceGate", "gate", gx - GW, gx + GW, concourse.z1, concourse.z1 + GD, 0)
		local _, lo, hi = StationLayout.sharedSpan(concourse, gate, "X")
		local w = 24
		local c = doorCenter(rng, lo, hi, w, 3, gx, 3) :: number
		addDoor(plan, concourse, gate, "X", c, w)
	end

	-- 8. 소품 (문 앞 공간은 비운다)
	for _, d in ipairs(plan.doors) do
		table.insert(plan.aprons, doorApron(d, APRON_DEPTH))
	end
	planPlatform(plan, rng, platform)
	planConcourse(plan, rng, concourse)
	for _, room in ipairs(plan.rooms) do
		if room.kind == "maintenance" then
			planMaintenance(plan, rng, room)
		elseif room.kind == "corridor" then
			planCorridor(plan, rng, room)
		elseif room.kind == "sideroom" then
			planSideRoom(plan, rng, room)
		end
	end
	planGate(plan, rng, plan.roomById.EntranceGate)

	-- 9. 아이템 후보 / 괴물 스폰 / 유리 조각
	planLoot(plan, rng)
	planMonsterSpawns(plan, rng)
	planGlass(plan, rng)

	-- 서로 다른 배치인지 비교하기 위한 요약
	local parts = {}
	for _, r in ipairs(plan.rooms) do
		table.insert(parts, string.format("%s:%g,%g,%g,%g", r.id, r.x0, r.x1, r.z0, r.z1))
	end
	for _, d in ipairs(plan.doors) do
		table.insert(parts, string.format("d%s%g@%g/%g", d.axis, d.fixed, d.c, d.w))
	end
	table.insert(parts, string.format("p%d/%g/%g", #plan.props, plan.platformInfo.pillarSpacing, plan.platformInfo.rowA))
	plan.signature = table.concat(parts, "|")
	return plan
end

return StationLayout
