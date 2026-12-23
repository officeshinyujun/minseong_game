-- TrainSafeZone: players inside the train cabin cannot be hurt.
--
-- Every CHECK_INTERVAL it tests each living character against the train's CabinZone box and
--   * sets the character attribute "InTrain" (MonsterCatchServer and MonsterBrain read it:
--     the monster neither kills nor hears/sees/chases someone who is inside), and
--   * adds an invisible ForceField (stops Humanoid:TakeDamage from other scripts).
-- Nothing here touches the train itself, so the cabin doubles as a spawn-kill-proof refuge.

local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")

local CHECK_INTERVAL = 0.1
local SHIELD_NAME = "TrainSafeShield"
-- extra room around CabinZone (studs): the doorway still counts as inside, a step outside does not
local MARGIN = Vector3.new(0.6, 2.5, 0.6)

local function cabinZone(): BasePart?
	local train = Workspace:FindFirstChild("SubwayTrain")
	local zone = train and train:FindFirstChild("CabinZone", true)
	if zone and zone:IsA("BasePart") then
		return zone
	end
	return nil
end

local function isInside(zone: BasePart, position: Vector3): boolean
	local localPos = zone.CFrame:PointToObjectSpace(position)
	local half = zone.Size * 0.5 + MARGIN
	return math.abs(localPos.X) <= half.X and math.abs(localPos.Y) <= half.Y and math.abs(localPos.Z) <= half.Z
end

local function setSafe(character: Model, safe: boolean)
	local shield = character:FindFirstChild(SHIELD_NAME)
	if safe then
		if character:GetAttribute("InTrain") ~= true then
			character:SetAttribute("InTrain", true)
		end
		if not shield then
			local ff = Instance.new("ForceField")
			ff.Name = SHIELD_NAME
			ff.Visible = false
			ff.Parent = character
		end
	else
		if character:GetAttribute("InTrain") ~= false then
			character:SetAttribute("InTrain", false)
		end
		if shield then
			shield:Destroy()
		end
	end
end

while true do
	task.wait(CHECK_INTERVAL)
	local zone = cabinZone()
	for _, player in Players:GetPlayers() do
		local character = player.Character
		local root = character and character:FindFirstChild("HumanoidRootPart")
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		if character and root and root:IsA("BasePart") and humanoid and humanoid.Health > 0 then
			setSafe(character, zone ~= nil and isInside(zone, root.Position))
		end
	end
end
