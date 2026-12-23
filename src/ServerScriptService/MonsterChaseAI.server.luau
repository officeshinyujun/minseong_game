local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local MONSTER_MODEL_NAME = "Monster"

-- 이동·추격·조사 설정
local PATROL_SPEED = 10
local INVESTIGATE_SPEED = 14
local CHASE_SPEED = 19
local MOVE_REPATH_INTERVAL = 0.25
local NOISE_REPATH_INTERVAL = 0.35
local NOISE_ARRIVAL_RADIUS = 3.5
local PATROL_RADIUS = 20
local PATROL_MOVE_INTERVAL = 3.5
local PATROL_WAIT_MIN = 0.8
local PATROL_WAIT_MAX = 2.0

-- 코인 도착 후 좌우 시선 조사 연출 설정
local INVESTIGATE_SCAN_ANGLE = math.rad(55) -- 좌우 최대 회전각
local INVESTIGATE_SCAN_SPEED = 2.2 -- 좌우 왕복 속도

-- 끼임 탈출 설정
local STUCK_CHECK_INTERVAL = 1.6
local STUCK_MIN_DIST = 1.5

-- 공격/접촉 설정
local ATTACK_DISTANCE = 4.2
local ATTACK_DAMAGE = 25
local ATTACK_COOLDOWN = 1.2

local function setNetworkOwnerServer(model: Model)
	for _, desc in ipairs(model:GetDescendants()) do
		if desc:IsA("BasePart") and not desc.Anchored then
			pcall(function()
				desc:SetNetworkOwner(nil)
			end)
		end
	end
end

local function getMonsterParts(model: Model): (Humanoid?, BasePart?)
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	local root: BasePart? = nil

	if model.PrimaryPart and model.PrimaryPart:IsA("BasePart") then
		root = model.PrimaryPart
	else
		local hrp = model:FindFirstChild("HumanoidRootPart")
		if hrp and hrp:IsA("BasePart") then
			root = hrp
		end
	end

	return humanoid, root
end

local function setAutoRotateSafe(humanoid: Humanoid, enabled: boolean)
	if humanoid.AutoRotate ~= enabled then
		humanoid.AutoRotate = enabled
	end
end

local function getTargetRoot(targetUserId: number): (Humanoid?, BasePart?)
	if typeof(targetUserId) ~= "number" or targetUserId <= 0 then
		return nil, nil
	end

	local player = Players:GetPlayerByUserId(targetUserId)
	local character = player and player.Character
	if not character then
		return nil, nil
	end

	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local root = character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not (humanoid and root and humanoid.Health > 0) then
		return nil, nil
	end

	return humanoid, root
end

local function pickPatrolPosition(origin: Vector3, currentPos: Vector3): Vector3
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude

	for _ = 1, 8 do
		local angle = math.random() * math.pi * 2
		local dist = math.random(6, PATROL_RADIUS)
		local anchor = (math.random() < 0.65) and origin or currentPos
		local candidate = anchor + Vector3.new(math.cos(angle) * dist, 0, math.sin(angle) * dist)

		local ray = Workspace:Raycast(candidate + Vector3.new(0, 10, 0), Vector3.new(0, -25, 0), params)
		if ray then
			return Vector3.new(candidate.X, ray.Position.Y + 2, candidate.Z)
		end
	end

	local fallbackAngle = math.random() * math.pi * 2
	return currentPos + Vector3.new(math.cos(fallbackAngle) * 8, 0, math.sin(fallbackAngle) * 8)
end

local function runMonsterAI(model: Model)
	if model:GetAttribute("ChaseAILoaded") == true then
		return
	end
	model:SetAttribute("ChaseAILoaded", true)

	local humanoid, root = getMonsterParts(model)
	if not (humanoid and root) then
		return
	end

	setNetworkOwnerServer(model)

	local spawnPos = root.Position
	local patrolTarget = pickPatrolPosition(spawnPos, root.Position)
	local nextPatrolMoveAt = os.clock()
	local lastRepathAt = 0
	local lastAttackAt = 0
	local lastStuckCheckAt = os.clock()
	local lastStuckPos = root.Position
	local lastNoiseId: any = nil
	local wasAlerted = false
	local wasInvestigating = false
	local scanBaseCFrame: CFrame? = nil
	local scanElapsed = 0

	while model.Parent and humanoid.Health > 0 do
		local dt = RunService.Heartbeat:Wait()
		humanoid, root = getMonsterParts(model)
		if not (humanoid and root) then
			break
		end

		local alerted = model:GetAttribute("Alerted") == true
		local targetUserId = model:GetAttribute("TargetUserId")
		local now = os.clock()

		-- 1순위: 플레이어 감지 시 추격
		if alerted then
			scanBaseCFrame = nil
			scanElapsed = 0
			setAutoRotateSafe(humanoid, true)

			local targetHumanoid, targetRoot = getTargetRoot(targetUserId)
			if targetHumanoid and targetRoot then
				if not wasAlerted then
					wasAlerted = true
					wasInvestigating = false
					humanoid.WalkSpeed = CHASE_SPEED
					lastRepathAt = 0
				end

				local dist = (targetRoot.Position - root.Position).Magnitude
				if dist <= ATTACK_DISTANCE then
					humanoid:MoveTo(root.Position)
					if ATTACK_DAMAGE > 0 and (now - lastAttackAt) >= ATTACK_COOLDOWN then
						lastAttackAt = now
						targetHumanoid:TakeDamage(ATTACK_DAMAGE)
					end
				elseif (now - lastRepathAt) >= MOVE_REPATH_INTERVAL then
					lastRepathAt = now
					humanoid:MoveTo(targetRoot.Position)
				end
				continue
			end
		end

		-- 2순위: 코인 낙하 위치(NoisePos) 조사
		local noisePos = model:GetAttribute("NoisePos")
		local noiseExpireAt = model:GetAttribute("NoiseExpireAt")
		local noiseId = model:GetAttribute("NoiseId")

		if typeof(noisePos) == "Vector3" and typeof(noiseExpireAt) == "number" and Workspace:GetServerTimeNow() < noiseExpireAt then
			local noiseChanged = (noiseId ~= nil and noiseId ~= lastNoiseId)
			if noiseChanged then
				lastNoiseId = noiseId
				lastRepathAt = 0
				lastStuckCheckAt = now
				lastStuckPos = root.Position
				scanBaseCFrame = nil
				scanElapsed = 0
				setAutoRotateSafe(humanoid, true)
			end

			if wasAlerted or not wasInvestigating or noiseChanged then
				wasAlerted = false
				wasInvestigating = true
				humanoid.WalkSpeed = INVESTIGATE_SPEED
			end

			local flatGoal = Vector3.new(noisePos.X, root.Position.Y, noisePos.Z)
			local distToNoise = (flatGoal - root.Position).Magnitude

			if distToNoise <= NOISE_ARRIVAL_RADIUS then
				setAutoRotateSafe(humanoid, false)
				humanoid:MoveTo(root.Position)

				if not scanBaseCFrame then
					local lookDir = flatGoal - root.Position
					if lookDir.Magnitude > 0.2 then
						local flatLook = Vector3.new(lookDir.X, 0, lookDir.Z).Unit
						scanBaseCFrame = CFrame.lookAt(root.Position, root.Position + flatLook)
					else
						local _, yaw, _ = root.CFrame:ToEulerAnglesYXZ()
						scanBaseCFrame = CFrame.new(root.Position) * CFrame.Angles(0, yaw, 0)
					end
				end

				scanElapsed += dt
				local yawOffset = math.sin(scanElapsed * INVESTIGATE_SCAN_SPEED) * INVESTIGATE_SCAN_ANGLE
				local basePos = root.Position
				local _, baseYaw, _ = scanBaseCFrame:ToEulerAnglesYXZ()
				root.CFrame = CFrame.new(basePos) * CFrame.Angles(0, baseYaw + yawOffset, 0)
			else
				scanBaseCFrame = nil
				scanElapsed = 0
				setAutoRotateSafe(humanoid, true)

				if lastRepathAt == 0 or (now - lastRepathAt) >= NOISE_REPATH_INTERVAL then
					lastRepathAt = now
					humanoid:MoveTo(flatGoal)
				end
			end
			continue
		elseif noisePos ~= nil or noiseExpireAt ~= nil then
			model:SetAttribute("NoisePos", nil)
			model:SetAttribute("NoiseExpireAt", nil)
			lastNoiseId = nil
			scanBaseCFrame = nil
			scanElapsed = 0
			setAutoRotateSafe(humanoid, true)
		end

		-- 3순위: 비경계 상태 주기적 순찰
		if wasAlerted or wasInvestigating then
			wasAlerted = false
			wasInvestigating = false
			lastNoiseId = nil
			scanBaseCFrame = nil
			scanElapsed = 0
			setAutoRotateSafe(humanoid, true)
			humanoid.WalkSpeed = PATROL_SPEED
			patrolTarget = pickPatrolPosition(spawnPos, root.Position)
			nextPatrolMoveAt = now + PATROL_MOVE_INTERVAL
			lastStuckCheckAt = now
			lastStuckPos = root.Position
			humanoid:MoveTo(patrolTarget)
		else
			setAutoRotateSafe(humanoid, true)
			humanoid.WalkSpeed = PATROL_SPEED
		end

		-- 끼임 감지: 일정 시간 동안 거의 못 움직이면 새 목적지 부여
		if (now - lastStuckCheckAt) >= STUCK_CHECK_INTERVAL then
			local movedDist = Vector3.new(root.Position.X - lastStuckPos.X, 0, root.Position.Z - lastStuckPos.Z).Magnitude
			if movedDist < STUCK_MIN_DIST then
				patrolTarget = pickPatrolPosition(spawnPos, root.Position)
				nextPatrolMoveAt = now + PATROL_MOVE_INTERVAL
				humanoid:MoveTo(patrolTarget)
			end
			lastStuckCheckAt = now
			lastStuckPos = root.Position
		end

		local horizDist = Vector3.new(patrolTarget.X - root.Position.X, 0, patrolTarget.Z - root.Position.Z).Magnitude
		if horizDist <= 3.5 or now >= nextPatrolMoveAt then
			patrolTarget = pickPatrolPosition(spawnPos, root.Position)
			local waitTime = PATROL_WAIT_MIN + math.random() * (PATROL_WAIT_MAX - PATROL_WAIT_MIN)
			nextPatrolMoveAt = now + math.max(PATROL_MOVE_INTERVAL, waitTime)
			humanoid:MoveTo(patrolTarget)
			lastRepathAt = now
		elseif (now - lastRepathAt) >= 0.75 then
			lastRepathAt = now
			humanoid:MoveTo(patrolTarget)
		end

		if dt < 0 then
			break
		end
	end
end

for _, desc in ipairs(Workspace:GetDescendants()) do
	if desc:IsA("Model") and desc.Name == MONSTER_MODEL_NAME then
		task.spawn(runMonsterAI, desc)
	end
end

Workspace.DescendantAdded:Connect(function(desc)
	if desc:IsA("Model") and desc.Name == MONSTER_MODEL_NAME then
		task.defer(function()
			runMonsterAI(desc)
		end)
	end
end)