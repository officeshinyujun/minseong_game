-- 모든 캐릭터(내 캐릭터 + 다른 플레이어)에 앉기/달리기 포즈를 "절차적으로" 덧씌운다.
--  * 에셋 ID 없음. Motor6D.Transform 을 Animate 스크립트가 만든 포즈 위에 얹는다.
--  * 다른 플레이어는 서버가 복제하는 캐릭터 Attribute "Stance" 로 자세를 알고,
--    내 캐릭터는 CrouchController 가 갱신하는 StanceShared 가중치를 그대로 쓴다(네트워크 지연 없음).
--  * R6 / R15 모두 지원 (조인트 이름으로 판별).

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = require(script.Parent:WaitForChild("StanceShared") :: ModuleScript)

local player = Players.LocalPlayer

local STANCE_ATTR = "Stance"

-- ===== 튜닝 상수 =====
local MAX_DISTANCE = 150 -- 이보다 먼 캐릭터는 처리하지 않음 (비용 절약)
local SPRINT_REF_SPEED = 15 -- 달리기 기준 속도 (스윙 크기 정규화)
local SPEED_SMOOTH = 12 -- 속도 평활화 속도
local STRIDE_RATE = 0.75 -- 위상 증가량 = 속도 * STRIDE_RATE (rad/s)

local ARM_SWING = math.rad(60) -- 달리기 팔 스윙 최대 각
local LEG_SWING = math.rad(48) -- 달리기 다리 스윙 최대 각
local KNEE_KICKBACK = 0.9 -- 다리가 뒤로 갈 때 무릎이 접히는 비율 (R15)
local SPRINT_ELBOW_FLEX = math.rad(85) -- 달리기 팔꿈치 굽힘 (R15)
local CROUCH_ELBOW_FLEX = math.rad(18)
local CROUCH_ARM_FORWARD = math.rad(12)
local ARM_LEAN_COMPENSATION = 0.6 -- 몸이 숙여질 때 팔이 뒤로 처지는 것 보정 비율
local HEAD_LEVEL_FACTOR = 0.65 -- 숙인 만큼 고개를 다시 드는 비율

-- 에니메이션 원본(Animate)의 사지 포즈를 얼마나 남길지 (1 = 전부)
local CROUCH_LIMB_ANIM_LOSS = 0.35
local SPRINT_LIMB_ANIM_LOSS = 0.9

local JOINT_NAMES_R6 = {
	root = "RootJoint",
	neck = "Neck",
	lShoulder = "Left Shoulder",
	rShoulder = "Right Shoulder",
	lHip = "Left Hip",
	rHip = "Right Hip",
}

local JOINT_NAMES_R15 = {
	root = "Root",
	neck = "Neck",
	lShoulder = "LeftShoulder",
	rShoulder = "RightShoulder",
	lElbow = "LeftElbow",
	rElbow = "RightElbow",
	lHip = "LeftHip",
	rHip = "RightHip",
	lKnee = "LeftKnee",
	rKnee = "RightKnee",
	lAnkle = "LeftAnkle",
	rAnkle = "RightAnkle",
}

local REQUIRED_KEYS = { "root", "neck", "lShoulder", "rShoulder", "lHip", "rHip" }

type CharState = {
	model: Model,
	humanoid: Humanoid,
	root: BasePart,
	isR15: boolean,
	joints: { [string]: Motor6D },
	-- 조인트별 캐시: C0 회전부와 그 역행렬
	rc: { [string]: CFrame },
	rcInv: { [string]: CFrame },
	complete: boolean,
	nextRefresh: number,
	legLen: number,
	hipY: number,
	wC: number,
	wS: number,
	speed: number,
	phase: number,
	lastPos: Vector3?,
	-- 내가 마지막으로 쓴 값 / 그때의 Animate 원본 값 (누적 방지용)
	lastWritten: { [Motor6D]: CFrame },
	lastBase: { [Motor6D]: CFrame },
}

local states: { [Model]: CharState } = {}

local function nearlyEqual(a: CFrame, b: CFrame): boolean
	if (a.Position - b.Position).Magnitude > 1e-4 then
		return false
	end
	return a.XVector:Dot(b.XVector) > 0.99999 and a.YVector:Dot(b.YVector) > 0.99999
end

-- 조인트 검색 (rig 판별 후 이름 매핑). 일부 파츠가 스트리밍으로 아직 없으면 complete=false 로 두고 재시도.
local function refreshJoints(st: CharState)
	st.nextRefresh = os.clock() + 1

	local nameMap = st.isR15 and JOINT_NAMES_R15 or JOINT_NAMES_R6
	local byName: { [string]: Motor6D } = {}
	for _, desc in ipairs(st.model:GetDescendants()) do
		if desc:IsA("Motor6D") then
			byName[desc.Name] = desc
		end
	end

	for key, jointName in pairs(nameMap) do
		local joint = byName[jointName]
		if joint and joint.Part0 and joint.Part1 then
			st.joints[key] = joint
			local c0 = joint.C0
			local rot = c0 - c0.Position
			st.rc[key] = rot
			st.rcInv[key] = rot:Inverse()
		end
	end

	local complete = true
	for _, key in ipairs(REQUIRED_KEYS) do
		if not st.joints[key] then
			complete = false
			break
		end
	end
	st.complete = complete
	if not complete then
		return
	end

	-- 힙 관절 위치(HRP 공간)와 다리 길이 계산 (서있는 기본 자세 기준: C0/C1 만 사용)
	local rootJoint = st.joints.root
	local lHip = st.joints.lHip
	local part1AtRest = rootJoint.C0 * rootJoint.C1:Inverse() -- 루트 조인트 Part1 의 HRP 기준 위치
	local hipPos = (part1AtRest * lHip.C0).Position
	st.hipY = hipPos.Y

	local legLen
	if st.isR15 then
		legLen = st.humanoid.HipHeight + st.root.Size.Y / 2 + st.hipY
	else
		local legPart = lHip.Part1
		legLen = legPart and legPart.Size.Y or 2
	end
	st.legLen = math.clamp(legLen, 1, 6)
end

local function newState(model: Model): CharState?
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	local root = model:FindFirstChild("HumanoidRootPart")
	if not (humanoid and root and root:IsA("BasePart")) then
		return nil
	end
	local st: CharState = {
		model = model,
		humanoid = humanoid,
		root = root,
		isR15 = humanoid.RigType == Enum.HumanoidRigType.R15,
		joints = {},
		rc = {},
		rcInv = {},
		complete = false,
		nextRefresh = 0,
		legLen = 2,
		hipY = -1,
		wC = 0,
		wS = 0,
		speed = 0,
		phase = 0,
		lastPos = nil,
		lastWritten = {},
		lastBase = {},
	}
	refreshJoints(st)
	return st
end

-- 내가 덧씌운 값을 되돌린다 (Animate 가 계속 쓰는 조인트는 어차피 덮어써지고, 안 쓰는 조인트를 정리)
local function restore(st: CharState)
	for joint, written in pairs(st.lastWritten) do
		if joint.Parent and nearlyEqual(joint.Transform, written) then
			joint.Transform = st.lastBase[joint]
		end
	end
	table.clear(st.lastWritten)
	table.clear(st.lastBase)
end

-- 조인트에 "Part0 공간의 X축 회전(rx)"을 Animate 포즈 위에 얹는다.
-- Part1 = Part0 * C0 * Transform * C1^-1 이므로, Part0 공간의 변환 D 를 원하면
-- Transform = C0^-1 * D * C0 * (Animate 원본 Transform).
-- keep: Animate 원본 포즈를 남기는 비율 (사지에서 줄여 스윙 겹침 방지)
local function writeJoint(st: CharState, key: string, rx: number, keep: number, fullDelta: CFrame?)
	local joint = st.joints[key]
	if not joint then
		return
	end

	-- 이번 프레임의 Animate 원본 값 찾기. 내가 쓴 값 그대로면 Animate 가 안 건드린 것 → 캐시된 원본 사용.
	local current = joint.Transform
	local lastWritten = st.lastWritten[joint]
	local base: CFrame
	if lastWritten and nearlyEqual(current, lastWritten) then
		base = st.lastBase[joint]
	else
		base = current
	end
	st.lastBase[joint] = base

	local usedBase = base
	if keep < 1 then
		usedBase = CFrame.identity:Lerp(base, math.max(keep, 0))
	end

	local delta: CFrame
	if fullDelta then
		-- 루트 조인트: HRP 공간 변환 전체를 사용 (C0 전체 필요)
		local c0 = joint.C0
		delta = c0:Inverse() * fullDelta * c0
	else
		-- 일반 조인트: 조인트 원점 기준 X축 회전
		delta = st.rcInv[key] * CFrame.Angles(rx, 0, 0) * st.rc[key]
	end

	local final = delta * usedBase
	joint.Transform = final
	st.lastWritten[joint] = final
end

local function applyPose(st: CharState)
	local wC, wS = st.wC, st.wS
	local drop, back, lean = Shared.blend(wC, wS)

	-- 다리 접힘 (앉기/달리기 가중치로 섞인 루트 포즈에 맞춰 풂)
	local thigh, kneeFlex, ankle = Shared.solveLeg(st.legLen, st.hipY, drop, lean)

	-- 달리기 팔다리 펌핑: 속도에 비례, 팔과 반대쪽 다리가 같이 나감
	local speedScale = math.clamp(st.speed / SPRINT_REF_SPEED, 0, 1.2)
	local s = math.sin(st.phase) * speedScale * wS
	local armSwing = ARM_SWING * s
	local legSwing = LEG_SWING * s

	local limbKeep = 1 - CROUCH_LIMB_ANIM_LOSS * wC - SPRINT_LIMB_ANIM_LOSS * wS

	-- 몸통 (루트): 하강 + 후퇴 + 숙임
	writeJoint(st, "root", 0, 1, Shared.rootDelta(drop, back, lean))

	-- 머리: 숙인 만큼 고개를 다시 든다 (앞을 보게)
	writeJoint(st, "neck", lean * HEAD_LEVEL_FACTOR, 1)

	-- 팔: 몸통 숙임 보정 + 앉기 때 약간 앞 + 달리기 펌핑 (오른팔 +, 왼팔 -)
	local armBase = lean * ARM_LEAN_COMPENSATION + CROUCH_ARM_FORWARD * wC
	writeJoint(st, "rShoulder", armBase + armSwing, limbKeep)
	writeJoint(st, "lShoulder", armBase - armSwing, limbKeep)

	-- 다리: 허벅지를 앞으로 + 달리기 펌핑 (오른다리는 오른팔과 반대)
	writeJoint(st, "rHip", thigh - legSwing, limbKeep)
	writeJoint(st, "lHip", thigh + legSwing, limbKeep)

	if st.isR15 then
		local elbow = SPRINT_ELBOW_FLEX * wS + CROUCH_ELBOW_FLEX * wC
		writeJoint(st, "rElbow", elbow, limbKeep)
		writeJoint(st, "lElbow", elbow, limbKeep)

		-- 무릎: 접힘(뒤로 꺾임 = -) + 다리가 뒤로 갈 때 추가로 접힘
		local rBack = math.max(0, legSwing) * KNEE_KICKBACK -- 오른다리는 legSwing 이 + 일 때 뒤로
		local lBack = math.max(0, -legSwing) * KNEE_KICKBACK
		writeJoint(st, "rKnee", -(kneeFlex + rBack), limbKeep)
		writeJoint(st, "lKnee", -(kneeFlex + lBack), limbKeep)
		writeJoint(st, "rAnkle", ankle, limbKeep)
		writeJoint(st, "lAnkle", ankle, limbKeep)
	end
end

local function updateCharacter(st: CharState, isLocal: boolean, dt: number)
	-- 이동 속도: 위치 변화량 기반 (원격 캐릭터도 동일하게 동작)
	local pos = st.root.Position
	if st.lastPos and dt > 0 then
		local delta = pos - st.lastPos
		local inst = Vector3.new(delta.X, 0, delta.Z).Magnitude / dt
		st.speed += (math.min(inst, 40) - st.speed) * (1 - math.exp(-dt * SPEED_SMOOTH))
	end
	st.lastPos = pos

	-- 가중치: 로컬은 CrouchController 값 그대로, 원격은 Stance Attribute 로 보간
	if isLocal then
		st.wC = Shared.localWeights.crouch
		st.wS = Shared.localWeights.sprint
	else
		local stance = st.model:GetAttribute(STANCE_ATTR)
		local targetC = (stance == "Crouch") and 1 or 0
		local targetS = (stance == "Sprint" and st.speed > Shared.SPRINT_MIN_SPEED) and 1 or 0
		local alpha = 1 - math.exp(-dt * Shared.BLEND_RATE)
		st.wC += (targetC - st.wC) * alpha
		st.wS += (targetS - st.wS) * alpha
		if math.abs(st.wC - targetC) < 0.002 then
			st.wC = targetC
		end
		if math.abs(st.wS - targetS) < 0.002 then
			st.wS = targetS
		end
	end

	st.phase += dt * st.speed * STRIDE_RATE

	if st.wC < 0.002 and st.wS < 0.002 then
		-- 서있는 자세: 덧씌운 게 있으면 정리하고 아무것도 쓰지 않는다
		if next(st.lastWritten) ~= nil then
			restore(st)
		end
		return
	end

	if not st.complete then
		if os.clock() >= st.nextRefresh then
			refreshJoints(st)
		end
		if not st.complete then
			return
		end
	end

	applyPose(st)
end

-- 실행 순서 (왜 RenderPriority.Last 인가):
--  Animator 는 프레임마다 물리/Stepped 이후의 애니메이션 단계에서 Motor6D.Transform 을 계산하고,
--  그 결과가 RenderStepped(PreRender) 시점에는 이미 들어있다. 여기서 Transform 을 한 번 더 쓰면
--  그 프레임의 렌더링에 그대로 반영되고, 다음 프레임의 애니메이션 단계가 다시 원본으로 덮어쓴다.
--  Animate 가 건드리지 않는 조인트(루트/목 등)는 값이 남아 누적될 수 있으므로,
--  "현재 Transform == 내가 쓴 값" 이면 캐시한 원본을 쓰는 방식으로 누적을 막는다.
--  Last(2000)는 카메라(200) 이후라 카메라 갱신에는 영향을 주지 않고, 다른 렌더 스텝의 읽기 이후에 쓴다.
RunService:BindToRenderStep("StanceAnimator", Enum.RenderPriority.Last.Value, function(dt: number)
	local camera = Workspace.CurrentCamera
	local camPos = camera and camera.CFrame.Position

	-- 사라진 캐릭터 정리
	for model, st in pairs(states) do
		if not model.Parent then
			states[model] = nil
		end
	end

	for _, plr in ipairs(Players:GetPlayers()) do
		local character = plr.Character
		if character and character.Parent then
			local isLocal = plr == player
			local st = states[character]
			if not st then
				st = newState(character)
				if st then
					states[character] = st
				end
			end

			if st then
				local humanoid = st.humanoid
				if humanoid.Health <= 0 or not st.root.Parent then
					-- 죽은 캐릭터는 원래 포즈로 (Died 이후 Transform 정리)
					if next(st.lastWritten) ~= nil then
						restore(st)
					end
					st.wC, st.wS = 0, 0
				elseif not isLocal and camPos and (st.root.Position - camPos).Magnitude > MAX_DISTANCE then
					-- 멀리 있는 캐릭터: 처리 생략 (남아있는 덧씌움은 정리)
					if next(st.lastWritten) ~= nil then
						restore(st)
					end
					st.lastPos = nil
					st.wC, st.wS = 0, 0
				else
					updateCharacter(st, isLocal, dt)
				end
			end
		end
	end
end)
