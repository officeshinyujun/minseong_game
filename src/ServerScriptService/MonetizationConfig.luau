-- 현금 상품 설정 (게임패스 3종 + 부활 개발자 제품 1종)
--
-- 아래 ID가 모두 0이면 "미설정" 상태다. 이 경우 손전등 업그레이드는 적용되지 않고(Basic),
-- 부활 버튼은 "(상품 미설정)"으로 비활성화된다. (Studio에서만 STUDIO_FAKE_PURCHASE 테스트 경로 사용 가능)
--
-- [게임패스 만드는 법] create.roblox.com > Creator Dashboard > 해당 경험(Experience)
--   > Monetization > Passes > "Create a Pass" > 이름/아이콘/설명 입력 후 생성
--   > 생성된 패스를 열고 "Sales" 탭에서 가격을 설정하고 On Sale 켜기
--   > 주소창 URL의 숫자(.../passes/<ID>/...)를 아래에 붙여넣기
--
-- [개발자 제품 만드는 법] Creator Dashboard > 해당 경험 > Monetization > Developer Products
--   > "Create a Developer Product" > 이름 "부활", 가격 50 Robux 설정(가격은 코드가 아니라 대시보드에서 정함)
--   > 생성 후 목록에서 Product ID를 복사해 아래 ReviveProduct에 붙여넣기
--   (개발자 제품은 한 번 사고 또 살 수 있는 소모성 상품이므로 죽을 때마다 새로 결제한다.)
--
-- 주의: 경험이 게시(Publish)되어 있어야 결제창이 뜬다. 게임패스/제품은 이 경험(Universe)에 속한 것이어야 한다.

local MonetizationConfig = {}

-- 게임패스 ID (0 = 미설정)
MonetizationConfig.GamePasses = {
	FlashlightInfinite = 0, -- 배터리가 닳지 않는 손전등
	FlashlightCap150 = 0, -- 손전등 최대 배터리 150
	FlashlightCap200 = 0, -- 손전등 최대 배터리 200
}

-- 개발자 제품 ID (0 = 미설정)
MonetizationConfig.Products = {
	ReviveProduct = 0, -- 50 Robux 부활 (가격은 대시보드에서 설정)
}

-- Studio 전용: ReviveProduct == 0일 때 실제 결제 없이 부활을 허용해 흐름을 테스트한다.
-- 서버 코드가 RunService:IsStudio()를 호출 시점마다 다시 확인하므로 라이브 서버에서는 true여도 절대 동작하지 않는다.
MonetizationConfig.STUDIO_FAKE_PURCHASE = true

-- Studio 전용: 손전등 등급 미리보기용 상수. nil이면 사용 안 함.
-- "Basic" | "Cap150" | "Cap200" | "Infinite"
-- (플레이 중 Explorer에서 Players > 내 이름 > Attributes에 DebugFlashlightTier(string)를 넣어도 된다. 상수보다 우선.)
MonetizationConfig.DEBUG_FLASHLIGHT_TIER = nil :: string?

-- 등급 우선순위: 높을수록 좋음 (가장 높은 보유 등급이 적용됨)
MonetizationConfig.TierOrder = { "Basic", "Cap150", "Cap200", "Infinite" }

-- 등급별 손전등 성능
MonetizationConfig.TierStats = {
	Basic = { maxBattery = 100, infinite = false },
	Cap150 = { maxBattery = 150, infinite = false },
	Cap200 = { maxBattery = 200, infinite = false },
	Infinite = { maxBattery = 100, infinite = true },
}

return MonetizationConfig
