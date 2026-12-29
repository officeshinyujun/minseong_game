-- DeathExecution: 괴물에게 잡혔을 때 죽는 사람이 보는 처형 연출 (카메라, 화면 효과, 소리).
-- MonsterCatchServer가 JumpscareEvent(monster, seconds)를 보낸다. 시간표는 ExecutionTimeline.
--   끌려 올라가 얼굴을 마주봄 -> 괴물이 머리를 젖힘 -> 덮침 -> 암전 -> 사망(게임오버 화면)

local Debris = game:GetService("Debris")
local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local Timeline = require(script.Parent:WaitForChild("ExecutionTimeline") :: ModuleScript)

local player = Players.LocalPlayer
local jumpscare = ReplicatedStorage:WaitForChild("JumpscareEvent") :: RemoteEvent

local BIND_NAME = "DeathExecution"
local HOLD_DISTANCE = 3.4 -- 얼굴 앞 거리 (머리 크기 절반은 따로 더한다)
local REAR_DISTANCE = 4.4
local BITE_DISTANCE = 0.5
local NORMAL_FOV = 70

-- Roblox 공식 오디오
local ROAR_SOUND = "rbxassetid://9120031442"
local SNAP_SOUND = "rbxassetid://12222140"
local SPLAT_SOUND = "rbxassetid://12222152"

local active: (() -> ())? = nil

local function playSound(id: string, volume: number, speed: number)
	local sound = Instance.new("Sound")
	sound.SoundId = id
	sound.Volume = volume
	sound.PlaybackSpeed = speed
	sound.Parent = SoundService
	sound:Play()
	Debris:AddItem(sound, 8)
end

-- 괴물 얼굴: 스킨의 Head, 없으면 스킨 윗부분, 그것도 없으면 루트 위
local function headInfo(monster: Model, root: BasePart): (Vector3, number)
	local skin = monster:FindFirstChild("Skin")
	local head = (skin and skin:FindFirstChild("Head", true)) or monster:FindFirstChild("Head")
	if head and head:IsA("BasePart") then
		return head.Position, head.Size.Z / 2
	end
	if skin and skin:IsA("Model") then
		local cf, size = skin:GetBoundingBox()
		return cf.Position + Vector3.new(0, size.Y * 0.35, 0), size.Z / 2
	end
	return root.Position + Vector3.new(0, 2, 0), 0.6
end

local function start(monster: Model, seconds: number)
	local camera = Workspace.CurrentCamera
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local myRoot = character and character:FindFirstChild("HumanoidRootPart")
	local root = monster:FindFirstChild("HumanoidRootPart") or monster.PrimaryPart
	if not (camera and character and humanoid and myRoot and myRoot:IsA("BasePart") and root and root:IsA("BasePart")) then
		return
	end
	if active then
		active()
	end

	local startCF = camera.CFrame
	local toMe = Vector3.new(myRoot.Position.X - root.Position.X, 0, myRoot.Position.Z - root.Position.Z)
	local forward = if toMe.Magnitude > 0.1 then toMe.Unit else root.CFrame.LookVector
	local headPos, headDepth = headInfo(monster, root)

	local gui = Instance.new("ScreenGui")
	gui.Name = "DeathExecutionGui"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = 1000 -- 게임오버(999) 위
	local overlay = Instance.new("Frame")
	overlay.Size = UDim2.fromScale(1, 1)
	overlay.BorderSizePixel = 0
	overlay.BackgroundColor3 = Color3.fromRGB(120, 0, 0)
	overlay.BackgroundTransparency = 1
	overlay.Parent = gui
	gui.Parent = player:WaitForChild("PlayerGui")

	local tint = Instance.new("ColorCorrectionEffect")
	tint.Name = "DeathExecutionTint"
	tint.Parent = Lighting

	-- 어두워도 얼굴이 보이게 카메라 옆에 깜빡이는 빛
	local lamp = Instance.new("Part")
	lamp.Name = "DeathExecutionLamp"
	lamp.Size = Vector3.new(0.2, 0.2, 0.2)
	lamp.Transparency = 1
	lamp.Anchored = true
	lamp.CanCollide = false
	lamp.CanQuery = false
	lamp.CanTouch = false
	local light = Instance.new("PointLight")
	light.Color = Color3.fromRGB(255, 190, 170)
	light.Range = 12
	light.Parent = lamp
	lamp.Parent = camera

	local rayParams = RaycastParams.new()
	rayParams.FilterType = Enum.RaycastFilterType.Exclude
	rayParams.FilterDescendantsInstances = { monster, character }

	playSound(ROAR_SOUND, 1.6, 1.15)

	local t = 0
	local bitten = false
	local diedConnection: RBXScriptConnection? = nil

	local function finish()
		active = nil
		RunService:UnbindFromRenderStep(BIND_NAME)
		if diedConnection then
			diedConnection:Disconnect()
		end
		tint:Destroy()
		lamp:Destroy()
		camera.FieldOfView = NORMAL_FOV
		camera.CameraType = Enum.CameraType.Custom
		local fade = TweenService:Create(overlay, TweenInfo.new(1.2, Enum.EasingStyle.Quad, Enum.EasingDirection.In), { BackgroundTransparency = 1 })
		fade.Completed:Connect(function()
			gui:Destroy()
		end)
		fade:Play()
	end
	active = finish
	diedConnection = humanoid.Died:Connect(finish)

	RunService:BindToRenderStep(BIND_NAME, Enum.RenderPriority.Camera.Value + 1, function(dt: number)
		t += dt
		if t > seconds + 1.5 or not monster.Parent or not character.Parent then
			finish()
			return
		end

		if t >= Timeline.BLACK then
			-- 암전 중에 원래 시점으로 돌려 둔다 (게임오버의 고정 관전 시점이 괴물 입 안이 되지 않게)
			overlay.BackgroundColor3 = Color3.new(0, 0, 0)
			overlay.BackgroundTransparency = 0
			camera.CameraType = Enum.CameraType.Scriptable
			camera.CFrame = startCF
			camera.FieldOfView = NORMAL_FOV
			return
		end

		for _, part in character:GetDescendants() do
			if part:IsA("BasePart") then
				part.LocalTransparencyModifier = 1
			end
		end

		local livePos = headInfo(monster, root)
		headPos = headPos:Lerp(livePos, math.min(1, dt * 10))

		local rear = Timeline.ramp(t, Timeline.REAR, Timeline.BITE)
		local lunge = Timeline.ramp(t, Timeline.BITE, Timeline.BLACK) ^ 2
		local creep = Timeline.ramp(t, Timeline.GRAB, Timeline.REAR)
		local distance = HOLD_DISTANCE - 0.8 * creep
		distance += (REAR_DISTANCE - distance) * rear
		distance += (BITE_DISTANCE - distance) * lunge
		distance += headDepth

		local position = headPos + forward * distance + Vector3.new(0, -0.5 * (1 - lunge), 0)
		local hit = Workspace:Raycast(headPos, position - headPos, rayParams)
		if hit and hit.Instance.CanCollide then
			position = hit.Position:Lerp(headPos, 0.1)
		end

		local shake = 0.03 + 0.05 * creep + 0.25 * lunge
		local jitter = Vector3.new(math.random() - 0.5, math.random() - 0.5, math.random() - 0.5) * shake
		local target = CFrame.lookAt(position + jitter, headPos) * CFrame.Angles(0, 0, math.rad(6) * math.sin(t * 9) * creep)

		local grab = Timeline.ramp(t, 0, Timeline.GRAB)
		grab = 1 - (1 - grab) ^ 3
		camera.CameraType = Enum.CameraType.Scriptable
		camera.CFrame = startCF:Lerp(target, grab)
		camera.FieldOfView = NORMAL_FOV - 12 * creep + (95 - (NORMAL_FOV - 12 * creep)) * lunge

		lamp.CFrame = camera.CFrame * CFrame.new(1, -0.8, 0)
		light.Brightness = 1.4 + math.noise(t * 14, 0) * 1.2

		tint.Saturation = -0.6 * grab
		tint.Contrast = 0.25 * grab
		tint.TintColor = Color3.new(1, 1, 1):Lerp(Color3.fromRGB(255, 150, 150), creep * 0.7)

		if t >= Timeline.BITE then
			if not bitten then
				bitten = true
				playSound(SNAP_SOUND, 2, 0.6)
				playSound(SPLAT_SOUND, 2, 0.8)
			end
			overlay.BackgroundTransparency = 1 - lunge
		end
	end)
end

jumpscare.OnClientEvent:Connect(function(monster: any, seconds: any)
	if typeof(monster) == "Instance" and monster:IsA("Model") and typeof(seconds) == "number" then
		start(monster, seconds)
	end
end)

player.CharacterAdded:Connect(function()
	if active then
		active()
	end
end)
