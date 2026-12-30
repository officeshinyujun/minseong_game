local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local TRAIN_MODEL = require(script.Parent:WaitForChild("WaitForTrain"))() :: Model
local TRAIN_PRIMARY = (TRAIN_MODEL.PrimaryPart or TRAIN_MODEL:WaitForChild("TrainBody")) :: BasePart
local TRAIN_STATUS_EVENT = ReplicatedStorage:FindFirstChild("TrainStatusEvent") :: RemoteEvent?

-- 연출 파라미터
local LIGHT_COUNT = 8                 -- 동시에 스쳐 지나가는 조명 파트 [Part] 개수
local SWEEP_SPEED = 115               -- 열차 기준 상대 이동 속도(studs/초)
local SIDE_OFFSET = 7.5               -- 열차 좌·우 외벽 바깥 거리(studs)
local HEIGHT_OFFSET = 2.2             -- 창문 높이 오프셋(studs)
local LENGTH_SPAN = 96                -- 앞뒤 스윕 구간 길이(studs)
local LIGHT_SIZE = Vector3.new(0.45, 0.9, 3.2)

local LIGHT_COLORS = {
	Color3.fromRGB(255, 225, 165),
	Color3.fromRGB(210, 225, 245),
	Color3.fromRGB(255, 150, 90),
}

local isInTunnel = false
local sweepFolder: Folder? = nil

type LightEntry = {
	part: BasePart,
	light: PointLight,
	side: number,
	progress: number,
}

local entries: { LightEntry } = {}

local function ensureFolder(): Folder
	local existing = TRAIN_MODEL:FindFirstChild("TunnelLights")
	if existing and existing:IsA("Folder") then
		return existing
	end
	local folder = Instance.new("Folder")
	folder.Name = "TunnelLights"
	folder.Parent = TRAIN_MODEL
	return folder
end

local function buildLightPool()
	sweepFolder = ensureFolder()

	for i = 1, LIGHT_COUNT do
		local part = Instance.new("Part")
		part.Name = ("TunnelLamp_%d"):format(i)
		part.Size = LIGHT_SIZE
		part.Material = Enum.Material.Neon
		part.Anchored = true
		part.CanCollide = false
		part.CanQuery = false
		part.CanTouch = false
		part.CastShadow = false
		part.Transparency = 1
		part.Color = LIGHT_COLORS[((i - 1) % #LIGHT_COLORS) + 1]
		part.Parent = sweepFolder

		local pointLight = Instance.new("PointLight")
		pointLight.Color = part.Color
		pointLight.Brightness = 0
		pointLight.Range = 22
		pointLight.Shadows = false
		pointLight.Parent = part

		table.insert(entries, {
			part = part,
			light = pointLight,
			side = (i % 2 == 0) and 1 or -1,
			progress = (i - 1) / LIGHT_COUNT,
		})
	end
end

local function setPoolVisible(visible: boolean)
	for _, entry in ipairs(entries) do
		entry.part.Transparency = visible and 0.15 or 1
		entry.light.Brightness = visible and 2.6 or 0
	end
end

local function syncTunnelState()
	local stateAttr = TRAIN_MODEL:GetAttribute("TrainState")
	if typeof(stateAttr) == "string" and stateAttr ~= "" then
		local nextTunnel = (stateAttr == "InTunnel")
		if nextTunnel ~= isInTunnel then
			isInTunnel = nextTunnel
			setPoolVisible(isInTunnel)
		end
	end
end

-- TrainStateMachine [Script]에서 TrainState Attribute를 갱신할 때 동기화
buildLightPool()
setPoolVisible(false)
syncTunnelState()

TRAIN_MODEL:GetAttributeChangedSignal("TrainState"):Connect(syncTunnelState)

-- 클라이언트가 서버로 상태 이벤트를 보내지 않으므로, Attribute 미사용 환경 대비 폴백 훅만 유지
if TRAIN_STATUS_EVENT then
	TRAIN_STATUS_EVENT.OnServerEvent:Connect(function()
		-- 의도치 않은 클라이언트 호출 무시
	end)
end

-- 매 프레임 열차 로컬 좌표 기준으로 터널 조명 파트 [Part] 스윕
RunService.Heartbeat:Connect(function(dt: number)
	if not isInTunnel then
		return
	end

	-- 터널에서는 클라이언트가 열차를 CruiseOffset 만큼 옮겨 그린다 (TrainMotion)
	local cruise = TRAIN_MODEL:GetAttribute("CruiseOffset")
	local baseCF = TRAIN_PRIMARY.CFrame + (if typeof(cruise) == "Vector3" then cruise else Vector3.zero)
	local halfSpan = LENGTH_SPAN * 0.5
	local step = (SWEEP_SPEED * dt) / LENGTH_SPAN

	for _, entry in ipairs(entries) do
		entry.progress = (entry.progress + step) % 1

		-- 뒤(-Z)에서 앞(+Z)으로 스쳐 지나가는 위치 계산
		local zLocal = -halfSpan + (entry.progress * LENGTH_SPAN)
		local targetCF = baseCF * CFrame.new(entry.side * SIDE_OFFSET, HEIGHT_OFFSET, zLocal)

		entry.part.CFrame = targetCF
		entry.part.Transparency = 0.1 + math.abs(entry.progress - 0.5) * 0.4
		entry.light.Brightness = 2.2 + (1 - math.abs(entry.progress - 0.5) * 2) * 1.4
	end
end)