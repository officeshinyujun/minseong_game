-- MonsterCatchServer: touching the monster kills instantly.
--
-- Two triggers: Touched on every real (non-Skin) part of the monster, and a 0.1 s proximity check
-- (Touched is unreliable on a Humanoid-driven body). Humanoid.Health is set to 0 directly, which a
-- ForceField does not stop, so the exceptions are explicit:
--   * players inside the train (character attribute "InTrain", set by TrainSafeZone) are safe
--   * a monster that is parked/not yet released (model attribute "Dormant") kills nobody
--   * a stunned monster (model attribute "StunnedUntil" > Workspace server time) kills nobody

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local MONSTER_NAME = "BlindMonster"
local KILL_RADIUS = 3.8 -- flat distance, root to root
local KILL_HEIGHT = 6 -- max vertical gap
local CHECK_INTERVAL = 0.1

local jumpscare = ReplicatedStorage:FindFirstChild("JumpscareEvent") -- optional; no client script listens today

local function kill(character: Model)
	if character:GetAttribute("InTrain") == true then
		return
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if humanoid and humanoid.Health > 0 then
		local player = Players:GetPlayerFromCharacter(character)
		if player and jumpscare and jumpscare:IsA("RemoteEvent") then
			jumpscare:FireClient(player, 0)
		end
		humanoid.Health = 0
	end
end

local function monsterActive(monster: Model): boolean
	if monster:GetAttribute("Dormant") == true then
		return false
	end
	local stunnedUntil = monster:GetAttribute("StunnedUntil")
	return not (typeof(stunnedUntil) == "number" and Workspace:GetServerTimeNow() < stunnedUntil)
end

local touchConnected: { [BasePart]: boolean } = setmetatable({}, { __mode = "k" })

local function hookTouch(monster: Model, part: BasePart)
	if touchConnected[part] or part:FindFirstAncestor("Skin") then
		return
	end
	touchConnected[part] = true
	part.Touched:Connect(function(hit: BasePart)
		if not monsterActive(monster) then
			return
		end
		local character = hit.Parent
		if character and Players:GetPlayerFromCharacter(character) then
			kill(character)
		end
	end)
end

local function hookMonster(monster: Model)
	for _, desc in monster:GetDescendants() do
		if desc:IsA("BasePart") then
			hookTouch(monster, desc)
		end
	end
end

task.spawn(function()
	while true do
		task.wait(CHECK_INTERVAL)
		local monster = Workspace:FindFirstChild(MONSTER_NAME)
		local root = monster and (monster:FindFirstChild("HumanoidRootPart") or (monster :: Model).PrimaryPart)
		if monster and monster:IsA("Model") and root and root:IsA("BasePart") and monsterActive(monster) then
			hookMonster(monster)
			for _, player in Players:GetPlayers() do
				local character = player.Character
				local playerRoot = character and character:FindFirstChild("HumanoidRootPart")
				if character and playerRoot and playerRoot:IsA("BasePart") then
					local delta = playerRoot.Position - root.Position
					if Vector3.new(delta.X, 0, delta.Z).Magnitude <= KILL_RADIUS and math.abs(delta.Y) <= KILL_HEIGHT then
						kill(character)
					end
				end
			end
		end
	end
end)
