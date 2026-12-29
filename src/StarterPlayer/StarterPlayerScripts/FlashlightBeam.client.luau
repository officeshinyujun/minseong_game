-- FlashlightBeam: 내 화면의 손전등 빛을 손이 아니라 카메라에 붙인다 (손 애니메이션을 따라 흔들리지 않게).
-- 손에 든 조명의 밝기만 내 화면에서 0으로 만들고, 같은 설정의 빛을 카메라에서 낸다.
-- 다른 플레이어에게는 지금처럼 손에서 빛이 나간다. 켜기/끄기·배터리는 기존 스크립트가 그대로 담당한다.
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local player = Players.LocalPlayer

-- 눈에서 살짝 오른쪽 아래, 머리 앞 (그림자가 너무 평평해지지 않고 내 몸에 가리지 않게)
local BEAM_OFFSET = CFrame.new(0.5, -0.4, -0.8)

local emitter = Instance.new("Part")
emitter.Name = "FlashlightBeam"
emitter.Size = Vector3.new(0.05, 0.05, 0.05)
emitter.Transparency = 1
emitter.Anchored = true
emitter.CanCollide = false
emitter.CanQuery = false
emitter.CanTouch = false
emitter.CastShadow = false

local beam = Instance.new("SpotLight")
beam.Face = Enum.NormalId.Front
beam.Enabled = false
beam.Shadows = true
beam.Parent = emitter

-- 손 조명의 원래 밝기 (내 화면에서는 0으로 덮어쓴다)
local brightnessOf: { [SpotLight]: number } = setmetatable({}, { __mode = "k" }) :: any

local function heldLight(): SpotLight?
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not (character and humanoid and humanoid.Health > 0) then
		return nil
	end
	local tool = character:FindFirstChildOfClass("Tool")
	local handle = tool and tool:FindFirstChild("Handle")
	return handle and handle:FindFirstChildOfClass("SpotLight") or nil
end

-- 카메라가 정해진 뒤(Camera + 2)에 옮겨야 한 프레임 늦지 않는다
RunService:BindToRenderStep("FlashlightBeam", Enum.RenderPriority.Camera.Value + 2, function()
	local camera = Workspace.CurrentCamera
	local source = heldLight()
	if not (camera and source) then
		beam.Enabled = false
		return
	end

	-- 0이 아니면 새로 지급됐거나 서버가 밝기를 바꾼 것이다
	if source.Brightness > 0 then
		brightnessOf[source] = source.Brightness
		source.Brightness = 0
	end

	emitter.CFrame = camera.CFrame * BEAM_OFFSET
	if emitter.Parent ~= camera then
		emitter.Parent = camera
	end
	beam.Angle = source.Angle
	beam.Range = source.Range
	beam.Color = source.Color
	beam.Brightness = brightnessOf[source] or 3
	beam.Enabled = source.Enabled
end)
