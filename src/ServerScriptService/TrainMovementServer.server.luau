local Workspace = game:GetService("Workspace")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

-- 열차 길이(로컬 Z)를 선로 방향(맵 X축)에 맞추는 회전. 선로 뒤(노란 안전선 안쪽)에 정차하도록 +90도
local TRAIN_YAW_DEG = 90
-- 정차 기준점(선로 중심, 맵 좌표계)에서 열차를 옮기는 값. +Z = 승강장 쪽, Y = 위.
-- Z = 4: 열차(폭 13)가 선로 구덩이(Z -11..11) 위에 올라서고 승강장 쪽 벽이 Z 10.5로 승강장 턱(11)에 거의 붙는다.
--   (예전 23.6 / 19.5는 승강장 바닥 위에 올라탄 위치였다.)
-- Y = -0.4: 열차 바닥 윗면이 승강장 바닥과 같은 높이가 된다 (TrainBody 중심이 정차 기준 Y, 두께 0.8).
-- 선로 쪽/승강장 쪽으로 더 붙이려면 Z만 바꾼다. 안전선(노란 줄)은 Z 11.8.
local TRAIN_OFFSET_LOCAL = Vector3.new(0, -0.4, 4.0)
local DOOR_OFFSETS_CSV = "-6,14" -- BuildSubwayTrain의 출입문 위치(열차 로컬 Z)

local APPROACH_DISTANCE = 140
local DECEL_DURATION = 5.5
local RESTORE_INTERVAL = 0.5
local POSITION_TOLERANCE = 0.25
local YAW_TOLERANCE = math.rad(2)

local TRAIN_SEARCH_NAMES = {
	"MovingTrain",
	"SubwayTrain_Moving",
	"Train",
	"Metro",
	"MetroTrain",
	"Subway",
}

local function findTrain(): Instance?
	for _, name in ipairs(TRAIN_SEARCH_NAMES) do
		local found = Workspace:FindFirstChild(name, true)
		if found and (found:IsA("Model") or found:IsA("BasePart")) then
			return found
		end
	end
	for _, desc in ipairs(Workspace:GetDescendants()) do
		if desc:IsA("Model") then
			local lower = string.lower(desc.Name)
			if (string.find(lower, "train") or string.find(lower, "subway") or string.find(lower, "metro"))
				and desc:FindFirstChildWhichIsA("BasePart", true) ~= nil
			then
				return desc
			end
		end
	end
	return nil
end

local function waitForStopAnchor(): BasePart?
	local deadline = os.clock() + 15
	while os.clock() < deadline do
		local stationMap = Workspace:FindFirstChild("StationMap")
		local props = stationMap and stationMap:FindFirstChild("LightingProps")
		local anchor = props and props:FindFirstChild("TrainStopAnchor")
		if anchor and anchor:IsA("BasePart") then
			return anchor
		end
		task.wait(0.2)
	end
	return nil
end

local function resolveTargetStopCFrame(anchor: BasePart): CFrame
	local baseStop = anchor:GetAttribute("StopCFrame")
	if typeof(baseStop) ~= "CFrame" then
		baseStop = anchor.CFrame
	end
	local offsetCF = CFrame.new(TRAIN_OFFSET_LOCAL)
	local yawCF = CFrame.Angles(0, math.rad(TRAIN_YAW_DEG), 0)
	return baseStop * offsetCF * yawCF
end

-- StationMapGenerator는 AppliedStopCFrame으로 맵 위치를 맞추므로, 열차 오프셋이 빠진 기준 좌표를 기록한다.
local function getBaseStopCFrame(anchor: BasePart): CFrame
	local baseStop = anchor:GetAttribute("StopCFrame")
	if typeof(baseStop) ~= "CFrame" then
		baseStop = anchor.CFrame
	end
	return baseStop
end

local function ensurePrimaryPart(train: Model): BasePart?
	if train.PrimaryPart then
		return train.PrimaryPart
	end
	local body = train:FindFirstChild("TrainBody") or train:FindFirstChildWhichIsA("BasePart", true)
	if body and body:IsA("BasePart") then
		train.PrimaryPart = body
		return body
	end
	return nil
end

local function anchorAndZeroVelocity(train: Instance)
	local function zeroPart(part: BasePart)
		part.Anchored = true
		part.AssemblyLinearVelocity = Vector3.zero
		part.AssemblyAngularVelocity = Vector3.zero
	end
	if train:IsA("BasePart") then
		zeroPart(train)
	end
	for _, desc in ipairs(train:GetDescendants()) do
		if desc:IsA("BasePart") then
			zeroPart(desc)
		end
	end
end

local function setTrainPivot(train: Instance, cf: CFrame)
	if train:IsA("Model") then
		train:PivotTo(cf)
	elseif train:IsA("BasePart") then
		train.CFrame = cf
	end
end

local function getTrainPivot(train: Instance): CFrame?
	if train:IsA("Model") then
		return train:GetPivot()
	elseif train:IsA("BasePart") then
		return train.CFrame
	end
	return nil
end

local function shortestYawDiff(a: number, b: number): number
	return math.abs(math.atan2(math.sin(a - b), math.cos(a - b)))
end

local function decelerateToStop(train: Instance, anchor: BasePart, targetCF: CFrame)
	anchorAndZeroVelocity(train)
	train:SetAttribute("Arrived", false)
	train:SetAttribute("StopCFrame", targetCF)
	train:SetAttribute("DoorOffsetsCsv", DOOR_OFFSETS_CSV)

	local startCF = targetCF * CFrame.new(0, 0, -APPROACH_DISTANCE)
	setTrainPivot(train, startCF)

	local rootPart: BasePart? = nil
	local relativeOffsets: { [BasePart]: CFrame } = {}

	if train:IsA("BasePart") then
		rootPart = train
	elseif train:IsA("Model") then
		rootPart = ensurePrimaryPart(train)
		if rootPart then
			local rootInv = rootPart.CFrame:Inverse()
			for _, desc in ipairs(train:GetDescendants()) do
				if desc:IsA("BasePart") and desc ~= rootPart then
					relativeOffsets[desc] = rootInv * desc.CFrame
				end
			end
		end
	end

	if not rootPart then
		setTrainPivot(train, targetCF)
		train:SetAttribute("Arrived", true)
		anchor:SetAttribute("AppliedStopCFrame", getBaseStopCFrame(anchor))
		return
	end

	local tween = TweenService:Create(
		rootPart,
		TweenInfo.new(DECEL_DURATION, Enum.EasingStyle.Quint, Enum.EasingDirection.Out),
		{ CFrame = targetCF }
	)

	local followConn: RBXScriptConnection? = nil
	if next(relativeOffsets) ~= nil then
		followConn = RunService.Heartbeat:Connect(function()
			local rootCF = rootPart.CFrame
			for part, rel in pairs(relativeOffsets) do
				if part.Parent then
					part.CFrame = rootCF * rel
				end
			end
		end)
	end

	tween:Play()
	tween.Completed:Wait()

	if followConn then
		followConn:Disconnect()
	end

	setTrainPivot(train, targetCF)
	anchorAndZeroVelocity(train)
	train:SetAttribute("Arrived", true)
	anchor:SetAttribute("AppliedStopCFrame", getBaseStopCFrame(anchor))
end

local function startStopGuard(train: Instance, targetCF: CFrame)
	task.spawn(function()
		while train.Parent do
			task.wait(RESTORE_INTERVAL)
			if train:GetAttribute("Arrived") ~= true then
				continue
			end
			local currentCF = getTrainPivot(train)
			if currentCF then
				local posDiff = (currentCF.Position - targetCF.Position).Magnitude
				local _, curYaw, _ = currentCF:ToEulerAnglesYXZ()
				local _, targetYaw, _ = targetCF:ToEulerAnglesYXZ()
				if posDiff > POSITION_TOLERANCE or shortestYawDiff(curYaw, targetYaw) > YAW_TOLERANCE then
					setTrainPivot(train, targetCF)
					anchorAndZeroVelocity(train)
				end
			end
		end
	end)
end

local function main()
	local anchor = waitForStopAnchor()
	if not anchor then
		warn("[TrainMovementServer] TrainStopAnchor를 찾지 못했습니다.")
		return
	end

	local train = findTrain()
	if not train then
		warn("[TrainMovementServer] 이동 열차 모델을 찾지 못했습니다.")
		return
	end

	local targetStopCF = resolveTargetStopCFrame(anchor)
	print(("[TrainMovementServer] 정차 오프셋(선로 기준, 맵 로컬) = %s"):format(tostring(TRAIN_OFFSET_LOCAL)))
	decelerateToStop(train, anchor, targetStopCF)
	startStopGuard(train, targetStopCF)
	local pivot = getTrainPivot(train)
	if pivot then
		print(("[TrainMovementServer] 정차 완료, 선로 중심 기준 위치 = %s"):format(tostring(getBaseStopCFrame(anchor):ToObjectSpace(pivot).Position)))
	end

	anchor:GetAttributeChangedSignal("StopCFrame"):Connect(function()
		local updatedCF = resolveTargetStopCFrame(anchor)
		setTrainPivot(train, updatedCF)
		anchorAndZeroVelocity(train)
		train:SetAttribute("StopCFrame", updatedCF)
		train:SetAttribute("Arrived", true)
		anchor:SetAttribute("AppliedStopCFrame", getBaseStopCFrame(anchor))
	end)
end

main()