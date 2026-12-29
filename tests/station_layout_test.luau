-- 실행: luau tests/station_layout_test.luau   (프로젝트 루트에서. 빠르게: luau --codegen tests/station_layout_test.luau)
-- StationLayout(순수 모듈)의 계약을 수천 개의 시드 x 역 1..30 으로 검증한다.
--   * 모든 방/문/회수 지점/아이템 후보/괴물 스폰이 승강장에서 폭 6 studs 이상 통로로 이어진다 (2 studs 격자 flood fill)
--   * 열차 정차 구역(X[-30,30] Z[-2,14])에 단단한 소품/아이템/스폰 없음, 승강장 소품은 Z >= 37.5
--   * 방끼리 겹치지 않음, 문은 두 방이 맞닿은 벽 위에 있음
--   * 아이템 후보 중 서로 12 studs 이상 떨어진 점을 >= 15개 고를 수 있음 (최대 배치 11개: 연료 3 + 배터리 3 + 동전 4 + 섬광탄 1, 여유 포함)
--   * 바닥 유리 더미 >= 8개, 소품/열차 문 앞/시작 지점과 겹치지 않고 방 안
--   * 괴물 스폰 >= 2개, 열차 중심에서 >= 70 studs
--   * 같은 시드면 같은 배치, 시드가 다르면 (거의) 다른 배치

local StationLayout = require("../src/ServerScriptService/StationLayout")

local SEEDS = tonumber((...)) or 1000
local STATIONS = 30
local MIN_SPACED_LOOT = 15
local GRID = 2
local GX0, GX1, GZ0, GZ1 = -180, 180, -20, 300
local NX = (GX1 - GX0) // GRID
local NZ = (GZ1 - GZ0) // GRID
local HALF = StationLayout.HALF_WALL

local failures = 0
local function check(cond: boolean, msg: string)
	if not cond then
		failures += 1
		if failures <= 25 then
			print("FAIL: " .. msg)
		end
	end
end

local function cellCenter(i: number, j: number): (number, number)
	return GX0 + (i - 0.5) * GRID, GZ0 + (j - 0.5) * GRID
end

local function cellOf(x: number, z: number): (number, number)
	return math.floor((x - GX0) / GRID) + 1, math.floor((z - GZ0) / GRID) + 1
end

-- 사각형 안에 중심이 들어가는 격자 칸에 value 를 쓴다
local function fill(grid: { number }, x0: number, x1: number, z0: number, z1: number, value: number)
	local i0 = math.max(1, math.ceil((x0 - GX0) / GRID + 0.5))
	local i1 = math.min(NX, math.floor((x1 - GX0) / GRID + 0.5))
	local j0 = math.max(1, math.ceil((z0 - GZ0) / GRID + 0.5))
	local j1 = math.min(NZ, math.floor((z1 - GZ0) / GRID + 0.5))
	for j = j0, j1 do
		local base = (j - 1) * NX
		for i = i0, i1 do
			grid[base + i] = value
		end
	end
end

local walk = table.create(NX * NZ, 0)
local ok6 = table.create(NX * NZ, 0)
local seen = table.create(NX * NZ, 0)
local queue = table.create(NX * NZ, 0)
local stamp = 0

local function reachedNear(x: number, z: number, radius: number): boolean
	local ci, cj = cellOf(x, z)
	local r = math.ceil(radius / GRID)
	for j = math.max(1, cj - r), math.min(NZ, cj + r) do
		for i = math.max(1, ci - r), math.min(NX, ci + r) do
			if seen[(j - 1) * NX + i] == stamp then
				local px, pz = cellCenter(i, j)
				if (px - x) ^ 2 + (pz - z) ^ 2 <= radius * radius then
					return true
				end
			end
		end
	end
	return false
end

-- 격자를 만들고 승강장에서 flood fill. 반환: 실패 메시지 목록
local function connectivity(plan): { string }
	local errs = {}
	stamp += 1
	table.clear(walk)
	for k = 1, NX * NZ do
		walk[k] = 0
		ok6[k] = 0
	end

	-- 1) 방 안쪽 (벽 절반 + 칸 절반만큼 보수적으로)
	for _, room in ipairs(plan.rooms) do
		local m = HALF + 1
		fill(walk, room.x0 + m, room.x1 - m, room.z0 + m, room.z1 - m, 1)
	end
	-- 2) 문 (사람 키 이상인 것만)
	for _, d in ipairs(plan.doors) do
		if d.h >= 7 then
			local half = d.w * 0.5 - 1
			if d.axis == "X" then
				fill(walk, d.c - half, d.c + half, d.fixed - HALF - 2, d.fixed + HALF + 2, 1)
			else
				fill(walk, d.fixed - HALF - 2, d.fixed + HALF + 2, d.c - half, d.c + half, 1)
			end
		end
	end
	-- 구덩이는 문을 칠한 뒤 다시 막는다 (터널 문이 구덩이를 가로지름)
	fill(walk, -180, 180, -StationLayout.PIT_HALF - 1, StationLayout.PIT_HALF + 1, 0)
	-- 3) 단단한 소품
	for _, s in ipairs(plan.solids) do
		fill(walk, s.x0 - 1, s.x1 + 1, s.z0 - 1, s.z1 + 1, 0)
	end
	-- 4) 폭 6 (3x3 칸) 이 서 있을 수 있는 칸
	for j = 2, NZ - 1 do
		for i = 2, NX - 1 do
			local k = (j - 1) * NX + i
			if walk[k] == 1 then
				local good = true
				for dj = -1, 1 do
					local b = k + dj * NX
					if walk[b - 1] ~= 1 or walk[b] ~= 1 or walk[b + 1] ~= 1 then
						good = false
						break
					end
				end
				if good then
					ok6[k] = 1
				end
			end
		end
	end
	-- 5) flood fill (승강장 가운데, 열차 구역 뒤)
	local si, sj = cellOf(1, 27)
	local start = (sj - 1) * NX + si
	if ok6[start] ~= 1 then
		table.insert(errs, "start cell blocked")
		return errs
	end
	local head, tail = 1, 1
	queue[1] = start
	seen[start] = stamp
	while head <= tail do
		local k = queue[head]
		head += 1
		for _, n in ipairs({ k - 1, k + 1, k - NX, k + NX }) do
			if n >= 1 and n <= NX * NZ and ok6[n] == 1 and seen[n] ~= stamp then
				seen[n] = stamp
				tail += 1
				queue[tail] = n
			end
		end
	end

	-- 6) 검사
	for _, room in ipairs(plan.rooms) do
		local inner = StationLayout.interior(room)
		local found = false
		local i0, j0 = cellOf(inner.x0, inner.z0)
		local i1, j1 = cellOf(inner.x1, inner.z1)
		for j = math.max(1, j0), math.min(NZ, j1) do
			for i = math.max(1, i0), math.min(NX, i1) do
				if seen[(j - 1) * NX + i] == stamp then
					found = true
					break
				end
			end
			if found then
				break
			end
		end
		if not found then
			table.insert(errs, "room unreachable: " .. room.id)
		end
	end
	for _, d in ipairs(plan.doors) do
		local x, z
		if d.axis == "X" then
			x, z = d.c, d.fixed
		else
			-- 터널 입구처럼 구덩이를 가로지르는 문은 승강장 쪽 부분의 가운데를 본다
			local lo, hi = d.c - d.w / 2, d.c + d.w / 2
			if lo < StationLayout.PIT_HALF + 1 and hi > -StationLayout.PIT_HALF - 1 then
				lo = math.max(lo, StationLayout.PIT_HALF + 1)
			end
			x, z = d.fixed, (lo + hi) / 2
		end
		if d.h >= 7 and not reachedNear(x, z, 3) then
			table.insert(errs, string.format("door unreachable: %s-%s at %g,%g", d.a, d.b, x, z))
		end
	end
	if not reachedNear(plan.extraction.x, plan.extraction.z, 3) then
		table.insert(errs, "extraction unreachable")
	end
	for _, l in ipairs(plan.loot) do
		l.reachable = reachedNear(l.x, l.z, 4)
	end
	for _, m in ipairs(plan.monsterSpawns) do
		if not reachedNear(m.x, m.z, 4) then
			table.insert(errs, "monster spawn unreachable in " .. m.room)
		end
	end
	return errs
end

local function spacedCount(points, spacing: number): number
	local chosen = {}
	for _, p in ipairs(points) do
		local okp = true
		for _, c in ipairs(chosen) do
			if (c.x - p.x) ^ 2 + (c.z - p.z) ^ 2 < spacing * spacing then
				okp = false
				break
			end
		end
		if okp then
			table.insert(chosen, p)
		end
	end
	return #chosen
end

local strip = StationLayout.TRAIN_STRIP
local tc = StationLayout.TRAIN_CENTER

local stats = {
	plans = 0,
	rooms = 0,
	doors = 0,
	props = 0,
	loot = 0,
	minSpaced = math.huge,
	minGlass = math.huge,
	minMonsterDist = math.huge,
	maxLootDist = 0,
	sideRooms = 0,
	corridors = 0,
	twoRoomWings = 0,
	maxDepth = 0,
	minDamage = math.huge,
	maxDamage = 0,
}
local kindCount: { [string]: number } = {}
local signaturesByStation: { [number]: { [string]: boolean } } = {}
local uniqueByStation: { [number]: number } = {}

local t0 = os.clock()
for station = 1, STATIONS do
	signaturesByStation[station] = {}
	uniqueByStation[station] = 0
end

for seed = 1, SEEDS do
	local realSeed = (seed * 7919 + 12345) % 2147483647
	for station = 1, STATIONS do
		local plan = StationLayout.plan(realSeed, station)
		local tag = string.format("seed %d st %d", realSeed, station)
		stats.plans += 1
		stats.rooms += #plan.rooms
		stats.doors += #plan.doors
		stats.props += #plan.props
		stats.loot += #plan.loot
		stats.minDamage = math.min(stats.minDamage, plan.damage)
		stats.maxDamage = math.max(stats.maxDamage, plan.damage)

		-- 결정성 (일부만: 비용)
		if seed % 50 == 0 then
			local again = StationLayout.plan(realSeed, station)
			check(again.signature == plan.signature, tag .. ": not deterministic")
		end
		local sigs = signaturesByStation[station]
		if not sigs[plan.signature] then
			sigs[plan.signature] = true
			uniqueByStation[station] += 1
		end

		-- 방: 겹침 없음, 고정 구역
		local maxZ = 0
		for i, a in ipairs(plan.rooms) do
			kindCount[a.kind] = (kindCount[a.kind] or 0) + 1
			maxZ = math.max(maxZ, a.z1)
			check(a.x1 - a.x0 >= 20 and a.z1 - a.z0 >= 20, tag .. ": room too small " .. a.id)
			for k = i + 1, #plan.rooms do
				local b = plan.rooms[k]
				check(not StationLayout.overlaps(a, b), tag .. ": rooms overlap " .. a.id .. " / " .. b.id)
			end
			if a.kind ~= "platform" and a.kind ~= "tunnel" then
				check(not StationLayout.overlaps(a, strip, 0), tag .. ": room over train strip " .. a.id)
			end
			if a.kind == "sideroom" then
				stats.sideRooms += 1
			elseif a.kind == "corridor" then
				stats.corridors += 1
			elseif a.id:find("_2$") then
				stats.twoRoomWings += 1
			end
		end
		stats.maxDepth = math.max(stats.maxDepth, maxZ)
		local platform = plan.roomById.ArrivalPlatform
		check(platform.x0 == -100 and platform.x1 == 100 and platform.z0 == -14, tag .. ": platform moved")
		check(plan.roomById.Tunnel_East.x0 == 100 and plan.roomById.Tunnel_West.x1 == -100, tag .. ": tunnel moved")

		-- 문: 두 방이 맞닿은 벽 위, 양 끝 기둥 공간 남김
		for _, d in ipairs(plan.doors) do
			local a, b = plan.roomById[d.a], plan.roomById[d.b]
			local fixed, lo, hi = StationLayout.sharedSpan(a, b, d.axis)
			check(fixed ~= nil and math.abs((fixed :: number) - d.fixed) < 0.01, tag .. ": door not on shared wall " .. d.a .. "-" .. d.b)
			check(d.c - d.w / 2 >= lo + HALF - 0.01 and d.c + d.w / 2 <= hi - HALF + 0.01, tag .. ": door overruns wall " .. d.a .. "-" .. d.b)
			check(d.w >= 10, tag .. ": door narrower than 10")
		end
		-- 같은 벽의 문끼리 겹치지 않음
		for i, d1 in ipairs(plan.doors) do
			for k = i + 1, #plan.doors do
				local d2 = plan.doors[k]
				if d1.axis == d2.axis and math.abs(d1.fixed - d2.fixed) < 0.01 then
					check(math.abs(d1.c - d2.c) >= (d1.w + d2.w) / 2 + 2, tag .. ": doors overlap on one wall")
				end
			end
		end

		-- 소품: 정차 구역 비움, 승강장 Z >= 37.5, 방 안
		for _, p in ipairs(plan.props) do
			if p.fp then
				check(not StationLayout.overlaps(p.fp, strip), tag .. ": prop in train strip " .. p.kind)
				local room = plan.roomById[p.room]
				check(StationLayout.inside(p.fp, StationLayout.interior(room)), tag .. ": prop outside room " .. p.kind .. " in " .. p.room)
				if room.kind == "platform" then
					check(p.fp.z0 >= 37.5, tag .. ": platform prop too close to track " .. p.kind)
				end
			end
		end

		-- 연결성
		local errs = connectivity(plan)
		for _, e in ipairs(errs) do
			check(false, tag .. ": " .. e)
		end

		-- 아이템 후보
		local reachable = {}
		for _, l in ipairs(plan.loot) do
			check(not StationLayout.pointIn(l.x, l.z, strip, 2), tag .. ": loot in train strip")
			check(type(l.pool) == "string" and l.chance > 0 and l.chance <= 1, tag .. ": bad loot attrs")
			local dist = math.sqrt((l.x - tc.x) ^ 2 + (l.z - tc.z) ^ 2)
			stats.maxLootDist = math.max(stats.maxLootDist, dist)
			check(dist <= 300, tag .. ": loot too far from train")
			if l.reachable then
				table.insert(reachable, l)
			end
		end
		local spaced = spacedCount(reachable, 12)
		stats.minSpaced = math.min(stats.minSpaced, spaced)
		check(spaced >= MIN_SPACED_LOOT, string.format("%s: only %d spaced reachable loot points (%d total)", tag, spaced, #plan.loot))

		-- 바닥 유리 더미
		check(#plan.glass >= 8, string.format("%s: only %d glass patches", tag, #plan.glass))
		stats.minGlass = math.min(stats.minGlass, #plan.glass)
		local half = StationLayout.GLASS_SIZE / 2
		for _, g in ipairs(plan.glass) do
			local fp = StationLayout.rect(g.x - half, g.x + half, g.z - half, g.z + half)
			check(StationLayout.inside(fp, StationLayout.interior(plan.roomById[g.room])), tag .. ": glass outside room " .. g.room)
			check(not StationLayout.overlaps(fp, strip), tag .. ": glass in train strip")
			check((g.x - plan.spawn.x) ^ 2 + (g.z - plan.spawn.z) ^ 2 >= 144, tag .. ": glass on spawn")
			for _, s in ipairs(plan.solids) do
				check(not StationLayout.overlaps(fp, s), tag .. ": glass inside solid prop in " .. g.room)
			end
		end

		-- 괴물 스폰
		check(#plan.monsterSpawns >= 2, tag .. ": fewer than 2 monster spawns")
		for _, m in ipairs(plan.monsterSpawns) do
			local dist = math.sqrt((m.x - tc.x) ^ 2 + (m.z - tc.z) ^ 2)
			stats.minMonsterDist = math.min(stats.minMonsterDist, dist)
			check(dist >= 70, tag .. ": monster spawn too close to train")
			check(m.patrolRadius > 0, tag .. ": bad patrol radius")
		end

		-- 회수 지점 / 스폰 위치는 개찰구 안
		local gate = plan.roomById.EntranceGate
		check(StationLayout.pointIn(plan.extraction.x, plan.extraction.z, StationLayout.interior(gate)), tag .. ": extraction outside gate")
		check(StationLayout.pointIn(plan.spawn.x, plan.spawn.z, StationLayout.interior(gate)), tag .. ": spawn outside gate")
	end
end
local elapsed = os.clock() - t0

-- 시드가 다르면 다른 배치
local minUnique = math.huge
for station = 1, STATIONS do
	minUnique = math.min(minUnique, uniqueByStation[station])
end
local uniqueRatio = minUnique / SEEDS
check(uniqueRatio >= 0.95, string.format("only %.1f%% unique layouts per station", uniqueRatio * 100))

-- 역 번호가 커질수록 조명 고장이 늘어난다 (평균)
local function avgDamage(station: number): number
	local sum = 0
	for seed = 1, 200 do
		sum += StationLayout.plan(seed, station).damage
	end
	return sum / 200
end
local d1, d30 = avgDamage(1), avgDamage(30)
check(d30 > d1 + 0.3, string.format("damage does not grow with station (%.2f -> %.2f)", d1, d30))

-- PRNG 기본 성질
do
	local r = StationLayout.newRng(42)
	local lo, hi, sum = 1, 0, 0
	for _ = 1, 100000 do
		local v = r:next()
		lo = math.min(lo, v)
		hi = math.max(hi, v)
		sum += v
	end
	check(lo >= 0 and hi < 1, "rng out of [0,1)")
	check(math.abs(sum / 100000 - 0.5) < 0.01, "rng mean off")
end

print(string.format("min glass patches %d", stats.minGlass))
print(string.format("plans: %d (%d seeds x %d stations) in %.1fs", stats.plans, SEEDS, STATIONS, elapsed))
print(string.format("avg rooms %.1f, doors %.1f, solid/decor props %.1f, loot candidates %.1f", stats.rooms / stats.plans, stats.doors / stats.plans, stats.props / stats.plans, stats.loot / stats.plans))
print(string.format("rooms by kind (avg per plan): platform %.2f, tunnel %.2f, concourse %.2f, gate %.2f, maintenance %.2f, corridor %.2f, sideroom %.2f",
	(kindCount.platform or 0) / stats.plans, (kindCount.tunnel or 0) / stats.plans, (kindCount.concourse or 0) / stats.plans, (kindCount.gate or 0) / stats.plans,
	(kindCount.maintenance or 0) / stats.plans, (kindCount.corridor or 0) / stats.plans, (kindCount.sideroom or 0) / stats.plans))
print(string.format("min spaced reachable loot %d (need %d), max loot dist %.0f, min monster dist %.0f, deepest room Z %.0f", stats.minSpaced, MIN_SPACED_LOOT, stats.maxLootDist, stats.minMonsterDist, stats.maxDepth))
print(string.format("unique layouts per station: min %d / %d (%.1f%%)", minUnique, SEEDS, uniqueRatio * 100))
print(string.format("lighting damage: station 1 avg %.2f, station 30 avg %.2f (range %.2f..%.2f)", d1, d30, stats.minDamage, stats.maxDamage))

if failures > 0 then
	print(string.format("FAILED: %d checks", failures))
	error("station_layout_test failed")
end
print("PASS: station_layout_test")
