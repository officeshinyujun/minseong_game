-- MonsterCatchServer: touching the monster starts an execution: the victim is held and lifted for EXECUTE_SECONDS,
-- then dies. MonsterBrain stands still and faces the victim meanwhile; clients play DeathExecution / MonsterAnimate.
--
-- Two triggers: Touched on every real (non-Skin) part of the monster, and a 0.1 s proximity check
-- (Touched is unreliable on a Humanoid-driven body). Humanoid.Health is set to 0 directly, which a
-- ForceField does not stop, so the exceptions are explicit:
--   * players inside the train (character attribute "InTrain", set by TrainSafeZone) are safe
--   * a monster that is parked/not yet released (model attribute "Dormant") kills nobody
--   * a stunned monster (model attribute "StunnedUntil" > Workspace server time) kills nobody
--   * a monster busy with an execution (model attribute "ExecutingUntil") catches nobody else

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local MONSTER_NAME = "BlindMonster"
local KILL_RADIUS = 3.8 -- flat distance, root to root
local KILL_HEIGHT = 6 -- max vertical gap
local CHECK_INTERVAL = 0.1

local EXECUTE_SECONDS = 3.0 -- client timeline: StarterPlayerScripts/ExecutionTimeline
local LIFT_HEIGHT = 1.6
local LIFT_SECONDS = 0.45

local jumpscare = ReplicatedStorage:WaitForChild("JumpscareEvent") :: RemoteEvent

local function kill(monster: Model, character: Model)
	if character:GetAttribute("InTrain") == true or character:GetAttribute("BeingExecuted") == true then
		return
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not (humanoid and humanoid.Health > 0) then
		return
	end
	local player = Players:GetPlayerFromCharacter(character)
	local root = character:FindFirstChild("HumanoidRootPart")
	local monsterRoot = monster:FindFirstChild("HumanoidRootPart") or monster.PrimaryPart
	if not (player and root and root:IsA("BasePart") and monsterRoot and monsterRoot:IsA("BasePart")) then
		humanoid.Health = 0
		return
	end

	character:SetAttribute("BeingExecuted", true)
	humanoid:UnequipTools()
	root.Anchored = true
	monster:SetAttribute("ExecutePos", root.Position)
	monster:SetAttribute("ExecuteSeconds", EXECUTE_SECONDS)
	monster:SetAttribute("ExecutingUntil", Workspace:GetServerTimeNow() + EXECUTE_SECONDS)
	jumpscare:FireClient(player, monster, EXECUTE_SECONDS)

	-- lifted toward the monster (what the other players see)
	local lifted = root.Position + Vector3.new(0, LIFT_HEIGHT, 0)
	local faceAt = Vector3.new(monsterRoot.Position.X, lifted.Y, monsterRoot.Position.Z)
	if (faceAt - lifted).Magnitude > 0.1 then
		TweenService:Create(root, TweenInfo.new(LIFT_SECONDS, Enum.EasingStyle.Back), { CFrame = CFrame.lookAt(lifted, faceAt) }):Play()
	end

	task.delay(EXECUTE_SECONDS, function()
		if root.Parent then
			root.Anchored = false
		end
		if humanoid.Parent then
			humanoid.Health = 0
		end
	end)
end

local function monsterActive(monster: Model): boolean
	if monster:GetAttribute("Dormant") == true then
		return false
	end
	local executingUntil = monster:GetAttribute("ExecutingUntil")
	if typeof(executingUntil) == "number" and Workspace:GetServerTimeNow() < executingUntil then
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
			kill(monster, character)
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
						kill(monster :: Model, character)
					end
				end
			end
		end
	end
end)

-- Studio 전용: T 키(DebugCatchButton.client)로 처형 연출을 바로 확인한다. 게시된 게임에서는 리모트 자체가 없다.
if game:GetService("RunService"):IsStudio() then
	local debugCatch = Instance.new("RemoteEvent")
	debugCatch.Name = "DebugCatchEvent"
	debugCatch.Parent = ReplicatedStorage

	debugCatch.OnServerEvent:Connect(function(player: Player)
		local character = player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		local root = character and character:FindFirstChild("HumanoidRootPart")
		local monster = Workspace:FindFirstChild(MONSTER_NAME)
		local monsterHumanoid = monster and monster:FindFirstChildOfClass("Humanoid")
		local monsterRoot = monster and monster:FindFirstChild("HumanoidRootPart")
		if not (character and humanoid and humanoid.Health > 0 and root and root:IsA("BasePart")) then
			return
		end
		if not (monster and monster:IsA("Model") and monsterHumanoid and monsterRoot and monsterRoot:IsA("BasePart")) then
			warn("[DebugCatch] " .. MONSTER_NAME .. " 모델이 없습니다")
			return
		end
		if character:GetAttribute("BeingExecuted") == true then
			return
		end

		-- 괴물을 눈앞에 데려와 잡게 하고, 연출이 끝나면 원래 자리로 돌려놓는다
		local homeCF, homeAnchored = monster:GetPivot(), monsterRoot.Anchored
		local look = root.CFrame.LookVector * Vector3.new(1, 0, 1)
		look = if look.Magnitude > 0.1 then look.Unit else Vector3.new(0, 0, -1)
		local ahead = root.Position + look * 3.5
		local y = root.Position.Y
			- (humanoid.HipHeight + root.Size.Y / 2)
			+ (monsterHumanoid.HipHeight + monsterRoot.Size.Y / 2)
		monsterRoot.Anchored = true
		monster:PivotTo(CFrame.lookAt(Vector3.new(ahead.X, y, ahead.Z), Vector3.new(root.Position.X, y, root.Position.Z)))

		character:SetAttribute("InTrain", false) -- 열차 안에서도 테스트할 수 있게
		kill(monster, character)

		task.delay(EXECUTE_SECONDS + 0.5, function()
			monster:PivotTo(homeCF)
			monsterRoot.Anchored = homeAnchored
		end)
	end)
end
