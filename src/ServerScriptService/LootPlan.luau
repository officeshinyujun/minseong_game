-- LootPlan: 역마다 어떤 아이템을 몇 개 뿌릴지 정하는 "순수" 모듈 (Roblox API 사용 금지: `luau tests/loot_plan_test.luau`로 단독 테스트)
--
-- 규칙(게임 계약)
--   * FuelCan은 역마다 반드시 1~3개. 개당 FuelAmount >= 25 (출발 최소 연료 20, 출발 비용 20 -> 연료통 1개면 항상 다음 출발 가능)
--   * Battery / Coin은 0개일 수 있다 (둘 다 약 20%).
--   * GlassShard 1~4개, Flashbang 0~1개(희귀).
-- 숫자는 모두 아래 표에서 조절한다. 각 항목은 { 개수, 가중치 }.

local LootPlan = {}

LootPlan.DEPART_FUEL_MIN = 20 -- 출발 최소 연료 (TrainStateMachine.FUEL_REQUIRED_TO_DEPART와 같아야 함)
LootPlan.FUEL_AMOUNT = 25 -- 연료통 하나가 채우는 양 (반드시 DEPART_FUEL_MIN 이상)

-- 아이템 종류 (ItemFactory와 같은 이름)
LootPlan.TYPES = { "FuelCan", "Battery", "Coin", "GlassShard", "Flashbang" }

LootPlan.WEIGHTS = {
	FuelCan = { { 1, 30 }, { 2, 45 }, { 3, 25 } },
	Battery = { { 0, 20 }, { 1, 30 }, { 2, 30 }, { 3, 20 } },
	Coin = { { 0, 20 }, { 1, 30 }, { 2, 25 }, { 3, 15 }, { 4, 10 } },
	GlassShard = { { 1, 30 }, { 2, 35 }, { 3, 25 }, { 4, 10 } },
	Flashbang = { { 0, 65 }, { 1, 35 } },
}

-- 후반 역은 연료통이 조금 더 귀해진다 (그래도 1~3개 보장). fromStation 이상이면 이 표가 기본 표를 대체한다.
LootPlan.LATE_FUEL_FROM_STATION = 6
LootPlan.LATE_FUEL_WEIGHTS = { { 1, 40 }, { 2, 45 }, { 3, 15 } }

-- 허용 범위 (테스트가 검증하는 계약)
LootPlan.RANGES = {
	FuelCan = { 1, 3 },
	Battery = { 0, 3 },
	Coin = { 0, 4 },
	GlassShard = { 1, 4 },
	Flashbang = { 0, 1 },
}

local function pickWeighted(weights: { { number } }, rng: () -> number): number
	local total = 0
	for _, entry in ipairs(weights) do
		total += entry[2]
	end
	local roll = rng() * total
	local acc = 0
	for _, entry in ipairs(weights) do
		acc += entry[2]
		if roll < acc then
			return entry[1]
		end
	end
	return weights[#weights][1]
end

-- station: 역 번호(1~). rng: () -> [0, 1) 난수 함수 (math.random 또는 Random:NextNumber).
-- 반환: { FuelCan = n, Battery = n, Coin = n, GlassShard = n, Flashbang = n }
function LootPlan.roll(station: number, rng: (() -> number)?): { [string]: number }
	local random = rng or math.random
	local counts: { [string]: number } = {}
	for _, itemType in ipairs(LootPlan.TYPES) do
		local weights = LootPlan.WEIGHTS[itemType]
		if itemType == "FuelCan" and station >= LootPlan.LATE_FUEL_FROM_STATION then
			weights = LootPlan.LATE_FUEL_WEIGHTS
		end
		counts[itemType] = pickWeighted(weights, random)
	end

	-- 안전장치: 표를 잘못 고쳐도 연료통은 1~3개를 벗어나지 않는다
	counts.FuelCan = math.clamp(counts.FuelCan, 1, 3)
	return counts
end

-- 연료통 한 개가 주는 연료량 (항상 DEPART_FUEL_MIN 이상)
function LootPlan.fuelAmountFor(_station: number): number
	return math.max(LootPlan.FUEL_AMOUNT, LootPlan.DEPART_FUEL_MIN)
end

return LootPlan
