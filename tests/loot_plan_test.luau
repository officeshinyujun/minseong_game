-- 실행: luau tests/loot_plan_test.luau   (프로젝트 루트에서)
-- LootPlan(순수 모듈)의 계약을 수천 번의 시드 x 역 1..30 으로 검증한다.

local LootPlan = require("../src/ServerScriptService/LootPlan")

local SEEDS = 3000
local STATIONS = 30

local failures = 0
local function check(cond: boolean, msg: string)
	if not cond then
		failures += 1
		if failures <= 20 then
			print("FAIL: " .. msg)
		end
	end
end

local zeroSeen = { Battery = 0, Coin = 0, Flashbang = 0 }
local totals: { [string]: number } = {}
local fuelHistogram = { 0, 0, 0 }
local rolls = 0

for seed = 1, SEEDS do
	-- 순수 Luau용 LCG (Roblox의 Random 클래스는 CLI에 없다). 시드마다 다른 수열.
	local state = (seed * 2654435761) % 4294967296
	local function rand(): number
		state = (state * 1664525 + 1013904223) % 4294967296
		return state / 4294967296
	end
	for station = 1, STATIONS do
		local counts = LootPlan.roll(station, rand)
		rolls += 1

		-- 범위 검증
		for itemType, range in pairs(LootPlan.RANGES) do
			local n = counts[itemType]
			check(type(n) == "number", ("seed %d station %d: %s count missing"):format(seed, station, itemType))
			if type(n) == "number" then
				check(
					n >= range[1] and n <= range[2] and n == math.floor(n),
					("seed %d station %d: %s=%s outside [%d,%d]"):format(seed, station, itemType, tostring(n), range[1], range[2])
				)
				totals[itemType] = (totals[itemType] or 0) + n
			end
		end

		-- 연료 계약: 1~3개, 개당 20 이상 (그리고 연료통 1개면 출발 가능해야 함)
		local fuel = counts.FuelCan
		check(fuel >= 1 and fuel <= 3, ("seed %d station %d: fuel count %d not in [1,3]"):format(seed, station, fuel))
		fuelHistogram[math.clamp(fuel, 1, 3)] += 1
		local amount = LootPlan.fuelAmountFor(station)
		check(amount >= 20, ("station %d: fuel amount %d < 20"):format(station, amount))
		check(amount >= LootPlan.DEPART_FUEL_MIN, "fuel amount below departure threshold")

		-- 0개가 나오는 항목 기록
		for itemType in pairs(zeroSeen) do
			if counts[itemType] == 0 then
				zeroSeen[itemType] += 1
			end
		end
	end
end

-- Battery / Coin 은 가끔 0이어야 한다 (대략 20%)
for _, itemType in ipairs({ "Battery", "Coin" }) do
	local freq = zeroSeen[itemType] / rolls
	check(zeroSeen[itemType] > 0, itemType .. " never rolled zero")
	check(freq > 0.1 and freq < 0.3, ("%s zero frequency %.3f outside (0.1, 0.3)"):format(itemType, freq))
end
-- 기본 rng(math.random)로도 동작해야 한다
local viaDefault = LootPlan.roll(1)
check(viaDefault.FuelCan >= 1 and viaDefault.FuelCan <= 3, "default rng fuel out of range")

print(("rolls=%d (seeds=%d x stations=%d)"):format(rolls, SEEDS, STATIONS))
print(("fuel count distribution: 1=%.1f%% 2=%.1f%% 3=%.1f%%"):format(
	fuelHistogram[1] / rolls * 100,
	fuelHistogram[2] / rolls * 100,
	fuelHistogram[3] / rolls * 100
))
print(("zero freq: Battery=%.1f%% Coin=%.1f%% Flashbang=%.1f%%"):format(
	zeroSeen.Battery / rolls * 100,
	zeroSeen.Coin / rolls * 100,
	zeroSeen.Flashbang / rolls * 100
))
for _, itemType in ipairs(LootPlan.TYPES) do
	print(("avg %-10s %.2f per station"):format(itemType, (totals[itemType] or 0) / rolls))
end

if failures > 0 then
	print(("FAILED: %d violations"):format(failures))
	error("loot_plan_test failed")
end
print("PASS: loot_plan_test")
