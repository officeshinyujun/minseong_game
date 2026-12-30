local Workspace = game:GetService("Workspace")

-- 기존 열차가 있다면 제거 후 재생성
local existing = Workspace:FindFirstChild("SubwayTrain")
if existing then
	existing:Destroy()
end

local trainModel = Instance.new("Model")
trainModel.Name = "SubwayTrain"
trainModel:SetAttribute("Fuel", 30)
trainModel:SetAttribute("StationCount", 0)
trainModel:SetAttribute("TrainState", "Boarding")
trainModel.ModelStreamingMode = Enum.ModelStreamingMode.Persistent -- TrainMotion 이 모든 파트를 함께 옮긴다
trainModel.Parent = Workspace

-- 확대된 규격 설정 (13 studs 폭 x 9.5 studs 높이 x 52 studs 길이)
local LENGTH = 52
local WIDTH = 13
local HEIGHT = 9.5
local WALL_THICK = 0.6
local floorY = 0.5
local midY = floorY + HEIGHT * 0.5
local roofY = floorY + HEIGHT

local function createPart(
	parent: Instance,
	name: string,
	size: Vector3,
	cframe: CFrame,
	color: Color3,
	material: Enum.Material,
	transparency: number?,
	canCollide: boolean?
): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Size = size
	part.CFrame = cframe
	part.Color = color
	part.Material = material
	part.Transparency = transparency or 0
	part.Anchored = true
	part.CanCollide = (canCollide == nil) and true or canCollide
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.Parent = parent
	return part
end

-- 1. 기본 바닥 및 사운드 (PrimaryPart)
local trainBody = createPart(
	trainModel,
	"TrainBody",
	Vector3.new(WIDTH, 0.8, LENGTH),
	CFrame.new(0, floorY, 0),
	Color3.fromRGB(34, 35, 38),
	Enum.Material.Metal
)
trainModel.PrimaryPart = trainBody

local tunnelSound = Instance.new("Sound")
tunnelSound.Name = "TunnelRunSound"
tunnelSound.Looped = true
tunnelSound.Volume = 0
tunnelSound.RollOffMode = Enum.RollOffMode.Linear
tunnelSound.RollOffMinDistance = 12
tunnelSound.RollOffMaxDistance = 95
tunnelSound.Parent = trainBody

local announceSound = Instance.new("Sound")
announceSound.Name = "AnnounceSound"
announceSound.Volume = 0.8
announceSound.RollOffMode = Enum.RollOffMode.Linear
announceSound.RollOffMinDistance = 8
announceSound.RollOffMaxDistance = 75
announceSound.Parent = trainModel

-- 2. 핵심 판정 및 기능 파트 [Part]
createPart(
	trainModel,
	"CabinZone",
	Vector3.new(WIDTH - 1.2, HEIGHT - 1.2, LENGTH - 1.8),
	CFrame.new(0, midY, 0),
	Color3.fromRGB(0, 160, 255),
	Enum.Material.SmoothPlastic,
	1,
	false
)

createPart(
	trainModel,
	"TrainSpawn",
	Vector3.new(3.5, 0.2, 3.5),
	CFrame.new(0, floorY + 0.6, -4),
	Color3.fromRGB(0, 255, 120),
	Enum.Material.SmoothPlastic,
	1,
	false
)

-- FuelPort [Part] (지하철 앞자리 우측 벽면으로 이동)
local fuelPort = createPart(
	trainModel,
	"FuelPort",
	Vector3.new(1.0, 2.4, 2.2),
	CFrame.new(WIDTH * 0.5 - 0.85, floorY + 2.4, LENGTH * 0.5 - 3.2),
	Color3.fromRGB(165, 95, 40),
	Enum.Material.DiamondPlate
)
local prompt = Instance.new("ProximityPrompt")
prompt.Name = "FuelPrompt"
prompt.ActionText = "연료 주입"
prompt.ObjectText = "연료 30/100"
prompt.HoldDuration = 0.6
prompt.MaxActivationDistance = 9
prompt.RequiresLineOfSight = false
prompt.Parent = fuelPort

-- 출발 레버: 앞쪽 벽 가운데 바닥에 선 레버 (처리와 젖히는 움직임: TrainStateMachine)
local leverZ = LENGTH * 0.5 - 2.4
local LEVER_LENGTH = 2.6
local departPanel = createPart( -- 레버 받침대
	trainModel,
	"DepartPanel",
	Vector3.new(2.0, 1.2, 1.8),
	CFrame.new(0, floorY + 1.0, leverZ),
	Color3.fromRGB(54, 58, 64),
	Enum.Material.Metal
)
for _, side in { -0.45, 0.45 } do
	createPart( -- 레버가 지나가는 노란 가이드
		trainModel,
		"DepartGate",
		Vector3.new(0.16, 0.9, 1.7),
		CFrame.new(side, floorY + 2.05, leverZ),
		Color3.fromRGB(226, 176, 36),
		Enum.Material.Metal,
		0,
		false
	)
end
-- 쉬는 자세: 벽 쪽으로 28도 기울어 있다 (당기면 반대쪽)
local leverPivot = departPanel.CFrame * CFrame.new(0, departPanel.Size.Y / 2, 0) * CFrame.Angles(math.rad(28), 0, 0)
local departLever = createPart(
	trainModel,
	"DepartLever",
	Vector3.new(LEVER_LENGTH, 0.3, 0.3),
	leverPivot * CFrame.new(0, LEVER_LENGTH / 2, 0) * CFrame.Angles(0, 0, math.rad(90)),
	Color3.fromRGB(176, 180, 186),
	Enum.Material.Metal,
	0,
	false
)
departLever.Shape = Enum.PartType.Cylinder
local departKnob = createPart(
	trainModel,
	"DepartKnob",
	Vector3.new(0.7, 0.7, 0.7),
	leverPivot * CFrame.new(0, LEVER_LENGTH, 0),
	Color3.fromRGB(215, 48, 40),
	Enum.Material.SmoothPlastic,
	0,
	false
)
departKnob.Shape = Enum.PartType.Ball
local leverSign = Instance.new("SurfaceGui")
leverSign.Face = Enum.NormalId.Front -- 객실 쪽
leverSign.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
leverSign.PixelsPerStud = 50
leverSign.Parent = departPanel
local leverLabel = Instance.new("TextLabel")
leverLabel.Size = UDim2.fromScale(1, 1)
leverLabel.BackgroundTransparency = 1
leverLabel.Font = Enum.Font.GothamBold
leverLabel.TextColor3 = Color3.fromRGB(226, 176, 36)
leverLabel.TextSize = 24
leverLabel.Text = "출발 레버"
leverLabel.Parent = leverSign

local promptPoint = Instance.new("Attachment")
promptPoint.Name = "PromptPoint"
promptPoint.Position = Vector3.new(0, 2.2, 0) -- 손잡이 높이
promptPoint.Parent = departPanel
local departPrompt = Instance.new("ProximityPrompt")
departPrompt.Name = "DepartPrompt"
departPrompt.ActionText = "레버 당기기"
departPrompt.ObjectText = "출발 레버"
departPrompt.HoldDuration = 1.5
departPrompt.MaxActivationDistance = 8
departPrompt.RequiresLineOfSight = false
departPrompt.Enabled = false -- 정차 중에만 켠다
departPrompt.Parent = promptPoint

createPart(
	trainModel,
	"WarningLamp",
	Vector3.new(3.2, 0.7, 0.5),
	CFrame.new(0, roofY - 0.4, LENGTH * 0.5 - 0.5),
	Color3.fromRGB(255, 55, 45),
	Enum.Material.Neon,
	0.1,
	false
)

-- 3. ExteriorShell [Model] (외관 차체)
local exterior = Instance.new("Model")
exterior.Name = "ExteriorShell"
exterior.Parent = trainModel

createPart(exterior, "Roof", Vector3.new(WIDTH + 0.4, 0.8, LENGTH + 0.4), CFrame.new(0, roofY, 0), Color3.fromRGB(45, 48, 54), Enum.Material.CorrodedMetal)
createPart(exterior, "FrontWall", Vector3.new(WIDTH, HEIGHT, 0.8), CFrame.new(0, midY, LENGTH * 0.5 - 0.4), Color3.fromRGB(40, 42, 46), Enum.Material.CorrodedMetal)
createPart(exterior, "FrontWindowFrame", Vector3.new(WIDTH - 2.2, 2.8, 0.9), CFrame.new(0, midY + 1.4, LENGTH * 0.5 - 0.35), Color3.fromRGB(22, 23, 26), Enum.Material.Metal)
createPart(exterior, "FrontGlass", Vector3.new(WIDTH - 2.6, 2.4, 0.1), CFrame.new(0, midY + 1.4, LENGTH * 0.5 + 0.15), Color3.fromRGB(60, 65, 70), Enum.Material.Glass, 0.5, false)
createPart(exterior, "RearWall", Vector3.new(WIDTH, HEIGHT, 0.8), CFrame.new(0, midY, -(LENGTH * 0.5 - 0.4)), Color3.fromRGB(30, 32, 35), Enum.Material.CorrodedMetal)

for _, side in ipairs({ -1, 1 }) do
	local lightPart = createPart(
		exterior,
		"Headlight",
		Vector3.new(0.7, 0.7, 0.3),
		-- 반 바퀴 돌려 바깥을 비춘다 (안 돌리면 SpotLight 가 벽을 뚫고 객실 전체를 밝힌다)
		CFrame.new(side * 3.2, floorY + 2.0, LENGTH * 0.5 + 0.05) * CFrame.Angles(0, math.pi, 0),
		Color3.fromRGB(255, 245, 200),
		Enum.Material.Neon
	)
	local spot = Instance.new("SpotLight")
	spot.Range = 50
	spot.Angle = 60
	spot.Brightness = 2.5
	spot.Color = Color3.fromRGB(255, 245, 210)
	spot.Parent = lightPart
end

-- 출입문 규격 단일 기준 (양쪽 벽 모두 각 출입구마다 2짝씩 배치)
local DOOR_OPENING_WIDTH = 8.4
local DOOR_HEIGHT = HEIGHT - 0.8
local DOOR_LEAF_Z = (DOOR_OPENING_WIDTH * 0.5) - 0.12
local DOOR_LEAF_OFFSET_Z = DOOR_LEAF_Z * 0.5 + 0.06
local doorZPositions = { -6.0, 14.0 }

local function addWallSpan(zStart: number, zEnd: number, index: number)
	local spanLen = zEnd - zStart
	if spanLen <= 0.5 then
		return
	end
	local centerZ = (zStart + zEnd) * 0.5
	createPart(exterior, "LeftWall_" .. index, Vector3.new(WALL_THICK, HEIGHT, spanLen), CFrame.new(-WIDTH * 0.5 + WALL_THICK * 0.5, midY, centerZ), Color3.fromRGB(42, 45, 51), Enum.Material.CorrodedMetal)
	createPart(exterior, "RightWall_" .. index, Vector3.new(WALL_THICK, HEIGHT, spanLen), CFrame.new(WIDTH * 0.5 - WALL_THICK * 0.5, midY, centerZ), Color3.fromRGB(42, 45, 51), Enum.Material.CorrodedMetal)
end

local halfLen = LENGTH * 0.5 - 0.8
local halfOpen = DOOR_OPENING_WIDTH * 0.5
addWallSpan(-halfLen, doorZPositions[1] - halfOpen, 1)
addWallSpan(doorZPositions[1] + halfOpen, doorZPositions[2] - halfOpen, 2)
addWallSpan(doorZPositions[2] + halfOpen, halfLen, 3)

createPart(exterior, "LeftStripe", Vector3.new(0.1, 0.7, LENGTH - 1), CFrame.new(-WIDTH * 0.5 - 0.05, floorY + 2.8, 0), Color3.fromRGB(160, 40, 40), Enum.Material.Metal)
createPart(exterior, "RightStripe", Vector3.new(0.1, 0.7, LENGTH - 1), CFrame.new(WIDTH * 0.5 + 0.05, floorY + 2.8, 0), Color3.fromRGB(160, 40, 40), Enum.Material.Metal)

-- 4. Doors [Folder] (좌·우 양측 벽 모두 출입구마다 2짝 슬라이딩 도어 생성)
local doorsFolder = Instance.new("Folder")
doorsFolder.Name = "Doors"
doorsFolder.Parent = trainModel

local doorY = floorY + 0.4 + DOOR_HEIGHT * 0.5
local leftX = -WIDTH * 0.5 + 0.25
local rightX = WIDTH * 0.5 - 0.25

for i, zPos in ipairs(doorZPositions) do
	createPart(doorsFolder, "LeftDoor_" .. i .. "A", Vector3.new(0.45, DOOR_HEIGHT, DOOR_LEAF_Z), CFrame.new(leftX, doorY, zPos - DOOR_LEAF_OFFSET_Z), Color3.fromRGB(65, 70, 78), Enum.Material.Metal)
	createPart(doorsFolder, "LeftDoor_" .. i .. "B", Vector3.new(0.45, DOOR_HEIGHT, DOOR_LEAF_Z), CFrame.new(leftX, doorY, zPos + DOOR_LEAF_OFFSET_Z), Color3.fromRGB(65, 70, 78), Enum.Material.Metal)

	createPart(doorsFolder, "RightDoor_" .. i .. "A", Vector3.new(0.45, DOOR_HEIGHT, DOOR_LEAF_Z), CFrame.new(rightX, doorY, zPos - DOOR_LEAF_OFFSET_Z), Color3.fromRGB(65, 70, 78), Enum.Material.Metal)
	createPart(doorsFolder, "RightDoor_" .. i .. "B", Vector3.new(0.45, DOOR_HEIGHT, DOOR_LEAF_Z), CFrame.new(rightX, doorY, zPos + DOOR_LEAF_OFFSET_Z), Color3.fromRGB(65, 70, 78), Enum.Material.Metal)
end

-- 5. InteriorProps [Model] (좌석 및 손잡이 봉)
local props = Instance.new("Model")
props.Name = "InteriorProps"
props.Parent = trainModel

local seatSpans = {
	{ zStart = -halfLen + 1.0, zEnd = doorZPositions[1] - halfOpen - 0.6 },
	{ zStart = doorZPositions[1] + halfOpen + 0.6, zEnd = doorZPositions[2] - halfOpen - 0.6 },
	{ zStart = doorZPositions[2] + halfOpen + 0.6, zEnd = halfLen - 1.0 },
}
for i, span in ipairs(seatSpans) do
	local len = span.zEnd - span.zStart
	if len > 2 then
		local centerZ = (span.zStart + span.zEnd) * 0.5
		createPart(props, "SeatLeft_" .. i, Vector3.new(2.0, 1.4, len), CFrame.new(-WIDTH * 0.5 + 1.4, floorY + 0.7, centerZ), Color3.fromRGB(42, 45, 52), Enum.Material.Fabric)
		createPart(props, "SeatRight_" .. i, Vector3.new(2.0, 1.4, len), CFrame.new(WIDTH * 0.5 - 1.4, floorY + 0.7, centerZ), Color3.fromRGB(42, 45, 52), Enum.Material.Fabric)
		createPart(props, "PoleLeft_" .. i, Vector3.new(0.22, HEIGHT - 0.8, 0.22), CFrame.new(-WIDTH * 0.5 + 2.6, midY, centerZ), Color3.fromRGB(140, 145, 150), Enum.Material.Metal, 0, false)
		createPart(props, "PoleRight_" .. i, Vector3.new(0.22, HEIGHT - 0.8, 0.22), CFrame.new(WIDTH * 0.5 - 2.6, midY, centerZ), Color3.fromRGB(140, 145, 150), Enum.Material.Metal, 0, false)
	end
end

-- 6. CeilingLights [Folder] (천장 조명)
local lightsFolder = Instance.new("Folder")
lightsFolder.Name = "CeilingLights"
lightsFolder.Parent = trainModel

for i, zPos in ipairs({ -16, 0, 16 }) do
	local fixture = createPart(
		lightsFolder,
		"LightFixture_" .. i,
		Vector3.new(2.0, 0.3, 6.8),
		CFrame.new(0, roofY - 0.15, zPos),
		Color3.fromRGB(220, 235, 245),
		Enum.Material.Neon,
		0.1,
		false
	)
	local pointLight = Instance.new("PointLight")
	pointLight.Color = Color3.fromRGB(220, 235, 245)
	pointLight.Brightness = 0.7 -- 이후 값·색은 TrainLightingServer 가 상태에 따라 정한다
	pointLight.Range = 15
	pointLight.Shadows = false -- 등이 지붕 파트 안에 있어 켜면 객실이 새까매진다
	pointLight.Parent = fixture
end

-- 7. TunnelLights [Folder] (터널 조명 스윕용)
local tunnelLights = Instance.new("Folder")
tunnelLights.Name = "TunnelLights"
tunnelLights.Parent = trainModel

local RunService = game:GetService("RunService")

local function lockTrainAtStop(train: Model, stopCFrame: CFrame)
	if not train.PrimaryPart then
		local body = train:FindFirstChild("TrainBody")
		if body and body:IsA("BasePart") then
			train.PrimaryPart = body
		end
	end

	for _, desc in ipairs(train:GetDescendants()) do
		if desc:IsA("BasePart") then
			desc.Anchored = true
			if desc.Name == "TrainBody" then
				desc.CanCollide = true
			elseif desc.Name == "Stripe" or desc.Name == "Headlight" or desc.Name == "DoorFrame" then
				desc.CanCollide = false
			end
		end
	end

	train:PivotTo(stopCFrame)
	train:SetAttribute("StopCFrame", stopCFrame)
	train:SetAttribute("Arrived", true)

	-- 외부 이동/트윈 간섭으로 StopCFrame에서 벗어나면 즉시 원위치 복구
	task.spawn(function()
		while train.Parent do
			task.wait(0.5)
			if train:GetAttribute("Arrived") == true and train.PrimaryPart then
				local current = train.PrimaryPart.CFrame
				if (current.Position - stopCFrame.Position).Magnitude > 0.25 then
					train:PivotTo(stopCFrame)
				end
			end
		end
	end)
end

-- 위에서는 열차를 원점 기준으로 조립했다. 완성된 열차를 선로 위 정차 위치로 옮긴다.
-- X -19: 선로 중심(-23, StationMapGenerator의 ARRIVAL_ORIGIN)에서 승강장 쪽으로 4 -> 승강장 턱에 거의 붙는다.
-- Y +1.1: 열차 바닥 윗면이 승강장 바닥(2)과 같은 높이가 된다.
trainModel:PivotTo(trainModel:GetPivot() + Vector3.new(-19, 1.1, 0))

-- 다른 스크립트(WaitForTrain)가 이 열차가 완성된 새 열차임을 알아보는 표시
trainModel:SetAttribute("BuildComplete", true)
print("[SubwayTrain] FuelPort를 앞자리 우측 벽면으로 이동 완료.")