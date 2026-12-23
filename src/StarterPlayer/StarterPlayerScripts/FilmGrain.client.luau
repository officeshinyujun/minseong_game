-- 전체 화면 필름 그레인(움직이는 노이즈) + 비네트 오버레이.
-- 외부 에셋 없이 순수 UI(Frame)만 사용한다. 인스턴스 수는 약 550개로 고정(생성 후 추가 생성 없음).
-- 원리: 무작위로 흩뿌린 점 레이어 3장을 화면보다 크게 만들고, 레이어마다 번갈아 가며 위치를 무작위로 흔들어
--       매 프레임 다른 노이즈처럼 보이게 한다. 갱신 시 속성 변경은 틱당 레이어 위치 3개 + 깜빡임 1개 수준이라 매우 가볍다.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

-- ===== 튜닝 상수 =====
local DISPLAY_ORDER = 10 -- 십자선(50), 인벤토리(60), 게임오버(999)보다 아래
local GRAIN_FPS = 20 -- 그레인 갱신 속도 (12~24 권장)
local LAYER_COUNT = 3
local DOTS_PER_LAYER = 170
local DOT_MIN_SIZE = 2 -- px
local DOT_MAX_SIZE = 4 -- px
local STREAK_CHANCE = 0.06 -- 가로로 긴 필름 스크래치 점 비율
local DOT_TRANSPARENCY_MIN = 0.78 -- 점 하나의 투명도 범위 (클수록 더 은은함)
local DOT_TRANSPARENCY_MAX = 0.94
local LAYER_OVERSCAN = 0.06 -- 레이어가 화면 밖으로 삐져나오는 비율(흔들림 여유)
local JITTER_RANGE = 0.05 -- 갱신마다 레이어가 이동하는 최대 비율(화면 대비)

local FLICKER_BASE = 0.94 -- 전체 화면 어두운 막의 기본 투명도
local FLICKER_AMPLITUDE = 0.03 -- 투명도 깜빡임 폭(밝기 미세 깜빡임)

local VIGNETTE_STRENGTH = 0.3 -- 가장자리 투명도(0=완전 검정, 1=없음). 작을수록 진함
local VIGNETTE_SIZE = 0.24 -- 가장자리 띠 두께(화면 비율)

local rng = Random.new()

-- 이전에 만든 오버레이가 있으면 정리(스크립트 재실행 대비)
local old = playerGui:FindFirstChild("FilmGrainGui")
if old then
	old:Destroy()
end

local screenGui = Instance.new("ScreenGui")
screenGui.Name = "FilmGrainGui"
screenGui.ResetOnSpawn = false
screenGui.IgnoreGuiInset = true
screenGui.DisplayOrder = DISPLAY_ORDER
screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
screenGui.Parent = playerGui

-- 클릭을 막지 않도록 모든 오버레이 객체에 공통 적용
local function makeNonBlocking(obj: GuiObject)
	obj.Active = false
	obj.BorderSizePixel = 0
	pcall(function()
		(obj :: any).Interactable = false
	end)
end

local root = Instance.new("Frame")
root.Name = "Root"
root.Size = UDim2.fromScale(1, 1)
root.BackgroundTransparency = 1
makeNonBlocking(root)
root.Parent = screenGui

-- ===== 전체 화면 어두운 막(밝기 깜빡임) =====
local flicker = Instance.new("Frame")
flicker.Name = "Flicker"
flicker.Size = UDim2.fromScale(1, 1)
flicker.BackgroundColor3 = Color3.new(0, 0, 0)
flicker.BackgroundTransparency = FLICKER_BASE
flicker.ZIndex = 1
makeNonBlocking(flicker)
flicker.Parent = root

-- ===== 그레인 점 레이어 =====
local layers: { Frame } = {}
local layerSpan = 1 + LAYER_OVERSCAN * 2

for i = 1, LAYER_COUNT do
	local layer = Instance.new("Frame")
	layer.Name = "GrainLayer" .. i
	layer.AnchorPoint = Vector2.new(0.5, 0.5)
	layer.Position = UDim2.fromScale(0.5, 0.5)
	layer.Size = UDim2.fromScale(layerSpan, layerSpan)
	layer.BackgroundTransparency = 1
	layer.ZIndex = 2
	makeNonBlocking(layer)
	layer.Parent = root

	for _ = 1, DOTS_PER_LAYER do
		local dot = Instance.new("Frame")
		local w = rng:NextInteger(DOT_MIN_SIZE, DOT_MAX_SIZE)
		local h = w
		if rng:NextNumber() < STREAK_CHANCE then
			w = rng:NextInteger(10, 26)
			h = 1
		end
		dot.Size = UDim2.fromOffset(w, h)
		dot.Position = UDim2.fromScale(rng:NextNumber(), rng:NextNumber())
		-- 밝은 점과 어두운 점을 섞어 필름 입자 느낌을 낸다
		local bright = rng:NextNumber() < 0.55
		local tone = bright and rng:NextInteger(190, 255) or rng:NextInteger(0, 40)
		dot.BackgroundColor3 = Color3.fromRGB(tone, tone, tone)
		dot.BackgroundTransparency = rng:NextNumber(DOT_TRANSPARENCY_MIN, DOT_TRANSPARENCY_MAX)
		makeNonBlocking(dot)
		dot.Parent = layer
	end

	table.insert(layers, layer)
end

-- ===== 비네트(가장자리 어둡게) =====
local function makeVignetteEdge(name: string, position: UDim2, size: UDim2, anchor: Vector2, rotation: number)
	local edge = Instance.new("Frame")
	edge.Name = name
	edge.AnchorPoint = anchor
	edge.Position = position
	edge.Size = size
	edge.BackgroundColor3 = Color3.new(0, 0, 0)
	edge.BackgroundTransparency = 0
	edge.ZIndex = 3
	makeNonBlocking(edge)

	local gradient = Instance.new("UIGradient")
	gradient.Rotation = rotation
	gradient.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, VIGNETTE_STRENGTH),
		NumberSequenceKeypoint.new(0.5, 0.82),
		NumberSequenceKeypoint.new(1, 1),
	})
	gradient.Parent = edge

	edge.Parent = root
end

-- 그라디언트는 Rotation=0일 때 왼쪽(0) -> 오른쪽(1) 방향이므로, 화면 바깥쪽이 key 0이 되도록 회전한다.
makeVignetteEdge("VignetteTop", UDim2.fromScale(0, 0), UDim2.fromScale(1, VIGNETTE_SIZE), Vector2.new(0, 0), 90)
makeVignetteEdge("VignetteBottom", UDim2.fromScale(0, 1), UDim2.fromScale(1, VIGNETTE_SIZE), Vector2.new(0, 1), 270)
makeVignetteEdge("VignetteLeft", UDim2.fromScale(0, 0), UDim2.fromScale(VIGNETTE_SIZE * 0.75, 1), Vector2.new(0, 0), 0)
makeVignetteEdge("VignetteRight", UDim2.fromScale(1, 0), UDim2.fromScale(VIGNETTE_SIZE * 0.75, 1), Vector2.new(1, 0), 180)

-- ===== 애니메이션 =====
local STEP = 1 / math.max(GRAIN_FPS, 1)
local accumulator = 0
local nextLayer = 1

local function stepGrain()
	-- 레이어를 번갈아 가며 하나씩 무작위 위치로 이동(틱마다 다른 노이즈 패턴)
	local layer = layers[nextLayer]
	nextLayer = (nextLayer % LAYER_COUNT) + 1
	if layer then
		layer.Position = UDim2.fromScale(
			0.5 + rng:NextNumber(-JITTER_RANGE, JITTER_RANGE),
			0.5 + rng:NextNumber(-JITTER_RANGE, JITTER_RANGE)
		)
	end
	flicker.BackgroundTransparency = math.clamp(
		FLICKER_BASE + rng:NextNumber(-FLICKER_AMPLITUDE, FLICKER_AMPLITUDE),
		0,
		1
	)
end

RunService.RenderStepped:Connect(function(dt: number)
	accumulator += dt
	if accumulator < STEP then
		return
	end
	-- 프레임 드랍 시 몰아서 갱신하지 않고 한 번만 갱신
	accumulator = accumulator % STEP
	-- 레이어 수만큼 한 번에 돌려 3장이 모두 매 틱 새 패턴이 되게 한다
	for _ = 1, LAYER_COUNT do
		stepGrain()
	end
end)
