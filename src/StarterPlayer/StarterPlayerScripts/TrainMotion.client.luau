-- TrainMotion: 열차가 달리는 모습을 각 화면에서 매 프레임 그린다.
--   서버의 열차는 정차 위치에 그대로 있다 (TrainStateMachine). 서버가 PivotTo 로 옮기면 위치가 띄엄띄엄
--   복제되어 끊겨 보이므로, 여기서 열차·탑승자·바닥에 둔 물건을 "원래 위치 + 지금의 이동량"에 놓는다.
--   읽는 값(SubwayTrain 속성): MotionStart, MotionDuration, MotionFrom, MotionTo, MotionAxis, MotionEaseOut.
--   MotionStart 가 사라지면 모두 원래 위치로 돌려놓는다.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

-- 터널 조명은 서버가 옮긴다 (CruiseOffset 을 더해서)
local SERVER_MOVED = "TunnelLights"

type Ride = {
	parts: { BasePart },
	partBases: { CFrame },
	models: { [PVInstance]: CFrame }, -- 탑승 캐릭터, 열차 안에 둔 물건
}

local ride: Ride? = nil

local function capture(train: Model): Ride
	local parts, partBases, models = {}, {}, {}
	local tunnelLights = train:FindFirstChild(SERVER_MOVED)
	for _, desc in train:GetDescendants() do
		if desc:IsA("BasePart") and not (tunnelLights and desc:IsDescendantOf(tunnelLights)) then
			table.insert(parts, desc)
			table.insert(partBases, desc.CFrame)
		end
	end
	for _, player in Players:GetPlayers() do
		local character = player.Character
		if character and character:GetAttribute("Riding") then
			models[character] = character:GetPivot()
		end
	end
	local zone = train:FindFirstChild("CabinZone", true)
	local dropped = Workspace:FindFirstChild("SpawnedEntities")
	if zone and zone:IsA("BasePart") and dropped then
		for _, item in dropped:GetChildren() do
			if item:IsA("PVInstance") then
				local at = zone.CFrame:PointToObjectSpace(item:GetPivot().Position)
				local half = zone.Size / 2
				if math.abs(at.X) <= half.X and math.abs(at.Y) <= half.Y + 1 and math.abs(at.Z) <= half.Z then
					models[item] = item:GetPivot()
				end
			end
		end
	end
	return { parts = parts, partBases = partBases, models = models }
end

local function place(current: Ride, offset: Vector3)
	local cframes = table.create(#current.parts)
	for i, base in current.partBases do
		cframes[i] = base + offset
	end
	Workspace:BulkMoveTo(current.parts, cframes, Enum.BulkMoveMode.FireCFrameChanged)
	for model, base in current.models do
		if model.Parent then
			model:PivotTo(base + offset)
		end
	end
end

-- 카메라가 캐릭터를 따라가기 전에 옮긴다
RunService:BindToRenderStep("TrainMotion", Enum.RenderPriority.Camera.Value - 1, function()
	local train = Workspace:FindFirstChild("SubwayTrain")
	local startedAt = train and train:GetAttribute("MotionStart")
	if not (train and train:IsA("Model") and typeof(startedAt) == "number") then
		if ride then
			place(ride, Vector3.zero)
			ride = nil
		end
		return
	end

	local current = ride or capture(train)
	ride = current

	local duration = tonumber(train:GetAttribute("MotionDuration")) or 1
	local alpha = math.clamp((Workspace:GetServerTimeNow() - startedAt) / duration, 0, 1)
	local direction = if train:GetAttribute("MotionEaseOut") then Enum.EasingDirection.Out else Enum.EasingDirection.In
	local eased = TweenService:GetValue(alpha, Enum.EasingStyle.Sine, direction)
	local from = tonumber(train:GetAttribute("MotionFrom")) or 0
	local to = tonumber(train:GetAttribute("MotionTo")) or 0
	local axis = train:GetAttribute("MotionAxis")
	if typeof(axis) == "Vector3" then
		place(current, axis * (from + (to - from) * eased))
	end
end)
