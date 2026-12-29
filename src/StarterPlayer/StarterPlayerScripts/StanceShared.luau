-- 자세(앉기/달리기) 공용 모듈 (클라이언트 전용)
--  * 포즈(StanceAnimator)와 카메라(CrouchController)가 "같은 숫자"를 쓰도록 한 곳에 모아둔다.
--  * 로컬 플레이어의 현재 자세 / 블렌드 가중치 / 머리 흔들림(bob)을 공유한다.
--
-- 좌표 규약: 모든 오프셋은 HumanoidRootPart 로컬 공간 (X=오른쪽, Y=위, -Z=앞).
-- Roblox 기본 카메라는 (HRP 위치 + HRP공간의 (0, 1.5, 0) + Humanoid.CameraOffset) 에 카메라를 둔다.
-- 따라서 "서있는 눈 높이" = HRP 위 1.5 이고, 앉았을 때 머리가 이동한 만큼 CameraOffset 을 주면
-- 1인칭 눈 높이가 앉은 캐릭터의 머리 위치와 일치한다.

local Shared = {}

-- ===== 튜닝 상수 =====
-- 앉기: 몸통(HRP 기준 루트 조인트)이 내려가는 높이. 포즈와 카메라가 이 값을 같이 쓴다.
Shared.CROUCH_DROP = 1.0
Shared.CROUCH_BACK = 0.6 -- 앉을 때 몸통을 뒤로 빼는 거리 (다리가 앞으로 나가는 것 보정)
Shared.CROUCH_LEAN = math.rad(20) -- 앉을 때 상체 숙임 (앞으로 +)

-- 달리기: 거의 내려가지 않고 앞으로 크게 숙임
Shared.SPRINT_DROP = 0.1
Shared.SPRINT_BACK = 0
Shared.SPRINT_LEAN = math.rad(24)

-- 서있을 때 카메라가 놓이는 HRP 기준 높이 (Roblox 기본 카메라 상수)
Shared.EYE_LOCAL_Y = 1.5

-- 가중치(0~1) 보간 속도 (클수록 빠름). 카메라 보간도 이 값을 쓴다.
Shared.BLEND_RATE = 9

-- 달리기로 간주하는 최소 이동 속도 (정지 중 Shift 홀드는 숙이지 않음)
Shared.SPRINT_MIN_SPEED = 3

-- ===== 로컬 플레이어 공유 상태 =====
Shared.localStance = "Stand" -- "Stand" | "Crouch" | "Sprint"  (CrouchController가 갱신)
Shared.localWeights = { crouch = 0, sprint = 0 } -- CrouchController가 매 프레임 갱신
Shared.bobOffset = Vector3.zero -- FirstPersonController가 갱신, CrouchController가 합산

-- 가중치를 목표(자세)로 부드럽게 이동
function Shared.stepWeights(weights: { crouch: number, sprint: number }, stance: string, moving: boolean, dt: number)
	local targetCrouch = (stance == "Crouch") and 1 or 0
	local targetSprint = (stance == "Sprint" and moving) and 1 or 0
	local alpha = 1 - math.exp(-dt * Shared.BLEND_RATE)

	weights.crouch += (targetCrouch - weights.crouch) * alpha
	weights.sprint += (targetSprint - weights.sprint) * alpha

	if math.abs(weights.crouch - targetCrouch) < 0.002 then
		weights.crouch = targetCrouch
	end
	if math.abs(weights.sprint - targetSprint) < 0.002 then
		weights.sprint = targetSprint
	end
end

-- 가중치로 섞은 루트 포즈 값: (몸통 하강, 몸통 후퇴, 상체 숙임 라디안)
function Shared.blend(crouchW: number, sprintW: number): (number, number, number)
	local drop = crouchW * Shared.CROUCH_DROP + sprintW * Shared.SPRINT_DROP
	local back = crouchW * Shared.CROUCH_BACK + sprintW * Shared.SPRINT_BACK
	local lean = crouchW * Shared.CROUCH_LEAN + sprintW * Shared.SPRINT_LEAN
	return drop, back, lean
end

-- 루트 조인트에 적용하는 변환 (HRP 공간): 아래/뒤로 이동 후 원점 기준 앞으로 숙임
function Shared.rootDelta(drop: number, back: number, lean: number): CFrame
	return CFrame.new(0, -drop, back) * CFrame.Angles(-lean, 0, 0)
end

-- 카메라용: "서있을 때 눈 위치" 대비 "자세를 취한 머리 위치"의 이동량 (HRP 공간).
-- rootDelta 와 정확히 같은 식(눈 위치 (0, EYE_LOCAL_Y, 0) 에 rootDelta 적용)이다.
function Shared.eyeOffset(crouchW: number, sprintW: number): Vector3
	local drop, back, lean = Shared.blend(crouchW, sprintW)
	local eyeStanding = Vector3.new(0, Shared.EYE_LOCAL_Y, 0)
	local eyePosed = Shared.rootDelta(drop, back, lean):PointToWorldSpace(eyeStanding)
	return eyePosed - eyeStanding
end

-- 다리 접힘 계산 (앞쪽이 + 인 X축 회전, 라디안).
-- 허리(힙) 높이가 `drop` 만큼 낮아지고 몸통이 `lean` 만큼 숙여져도 발이 지면 근처에 남도록
-- 허벅지(thigh)를 앞으로 든다. R15는 무릎(kneeFlex)과 발목(ankle)도 같이 반환.
--   legLen : 힙 관절에서 지면까지 길이, hipY : 서있을 때 힙 관절의 HRP 기준 Y(보통 음수)
function Shared.solveLeg(legLen: number, hipY: number, drop: number, lean: number): (number, number, number)
	local hipDy = hipY * (math.cos(lean) - 1) - drop -- 서있을 때 대비 힙 높이 변화(음수)
	local cosW = math.clamp(1 + hipDy / legLen, 0.2, 1)
	local worldThigh = math.acos(cosW) -- 월드 기준 허벅지 각도
	-- 몸통이 숙여지면 다리도 같이 뒤로 기울므로 lean 만큼 더 들어준다
	return worldThigh + lean, worldThigh * 2, worldThigh
end

return Shared
