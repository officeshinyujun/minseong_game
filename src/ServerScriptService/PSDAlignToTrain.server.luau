local Workspace = game:GetService("Workspace")

-- false면 승강장 안전문(유리/문틀)을 만들지 않는다 (바닥에 반쯤 묻혀 떠 보이던 문제)
local PSD_ENABLED = false
local PSD_CLEARANCE_Z = 0.8
local DOOR_OPENING_WIDTH = 5.4

local function findTrainModel(): Model?
	for _, name in ipairs({ "MovingTrain", "SubwayTrain_Moving", "Train", "MetroTrain", "Subway", "SubwayTrain" }) do
		local found = Workspace:FindFirstChild(name, true)
		if found and found:IsA("Model") then
			return found
		end
	end
	local stationMap = Workspace:FindFirstChild("StationMap")
	local props = stationMap and stationMap:FindFirstChild("LightingProps")
	return props and props:FindFirstChild("SubwayTrain") :: Model?
end

local function parseDoorOffsets(train: Model): { number }
	local csv = train:GetAttribute("DoorOffsetsCsv")
	local result = {}
	if typeof(csv) == "string" then
		for token in string.gmatch(csv, "[^,]+") do
			local num = tonumber(string.match(token, "^%s*(.-)%s*$"))
			if num then
				table.insert(result, num)
			end
		end
	end
	if #result == 0 then
		return { -20, 0, 20 }
	end
	return result
end

local function alignPSDToTrain()
	local stationMap = Workspace:FindFirstChild("StationMap")
	local props = stationMap and stationMap:FindFirstChild("LightingProps")
	local psdFolder = props and props:FindFirstChild("PlatformScreenDoors")
	local anchor = props and props:FindFirstChild("TrainStopAnchor")
	if not (psdFolder and anchor and anchor:IsA("BasePart")) then
		return
	end

	if not PSD_ENABLED then
		psdFolder:ClearAllChildren()
		return
	end

	local train = findTrainModel()
	if not train then
		return
	end

	local _, trainSize = train:GetBoundingBox()
	local stopCF = anchor:GetAttribute("AppliedStopCFrame")
	local trainCF = (typeof(stopCF) == "CFrame") and stopCF or train:GetPivot()

	-- 열차는 선로와 나란히(길이=로컬 Z) 서 있고, 승강장은 열차 로컬 -X 쪽이다.
	-- PSD 로컬 X축이 열차 길이 방향(+Z)을 따르도록 회전한다.
	local halfWidth = trainSize.X * 0.5
	local psdCF = trainCF * CFrame.new(-(halfWidth + PSD_CLEARANCE_Z), 0, 0) * CFrame.Angles(0, -math.pi / 2, 0)

	psdFolder:ClearAllChildren()

	local doorOffsets = parseDoorOffsets(train)
	local span = math.max(trainSize.Z, 40)
	local segCount = 7
	local segWidth = span / segCount

	for i = 0, segCount - 1 do
		local lx = -span * 0.5 + (i + 0.5) * segWidth
		local isDoorBay = false
		for _, dx in ipairs(doorOffsets) do
			if math.abs(lx - dx) <= DOOR_OPENING_WIDTH * 0.65 then
				isDoorBay = true
				break
			end
		end

		local header = Instance.new("Part")
		header.Name = "PSD_Header"
		header.Size = Vector3.new(segWidth - 0.3, 1.2, 0.8)
		header.CFrame = psdCF * CFrame.new(lx, 4.2, 0)
		header.Color = Color3.fromRGB(58, 66, 78)
		header.Material = Enum.Material.Metal
		header.Anchored = true
		header.CanCollide = false
		header.Parent = psdFolder

		if not isDoorBay then
			local glass = Instance.new("Part")
			glass.Name = "PSD_Panel"
			glass.Size = Vector3.new(segWidth - 0.8, 7.2, 0.4)
			glass.CFrame = psdCF * CFrame.new(lx, 0.2, 0)
			glass.Color = Color3.fromRGB(120, 145, 165)
			glass.Material = Enum.Material.Glass
			glass.Transparency = 0.55
			glass.Anchored = true
			glass.CanCollide = true
			glass.Parent = psdFolder
		end
	end
end

task.spawn(function()
	local stationMap = Workspace:WaitForChild("StationMap", 15)
	local props = stationMap and stationMap:WaitForChild("LightingProps", 10)
	local anchor = props and props:WaitForChild("TrainStopAnchor", 10)
	if anchor then
		anchor:GetAttributeChangedSignal("AppliedStopCFrame"):Connect(alignPSDToTrain)
	end
	task.wait(2)
	alignPSDToTrain()
end)