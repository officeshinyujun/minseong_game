-- FlashbangClient: 서버가 Remotes/FlashbangFlash 를 보내면 전체 화면 흰색 섬광을 보여준다.
--   0.15초 상승 -> 0.55초 유지 -> 0.3초 페이드 (총 약 1초, 거의 완전한 실명)
--   귀 울림 사운드는 EAR_RING_SOUND_ID 가 비어 있으면 재생하지 않는다 (에셋 id 임의 생성 금지).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")

local player = Players.LocalPlayer

---------------------------------------------------------------------------
-- 튜닝 값
---------------------------------------------------------------------------
local RAMP_TIME = 0.15
local HOLD_TIME = 0.55
local FADE_TIME = 0.3
local OVERLAY_DISPLAY_ORDER = 1000
local EAR_RING_SOUND_ID = "" -- 귀 울림 (비워 두면 없음)
local EAR_RING_VOLUME = 0.6

---------------------------------------------------------------------------
-- 오버레이 UI
---------------------------------------------------------------------------
local gui = Instance.new("ScreenGui")
gui.Name = "FlashbangOverlay"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.DisplayOrder = OVERLAY_DISPLAY_ORDER
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling

local frame = Instance.new("Frame")
frame.Name = "White"
frame.Size = UDim2.fromScale(1, 1)
frame.Position = UDim2.fromScale(0, 0)
frame.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
frame.BackgroundTransparency = 1
frame.BorderSizePixel = 0
frame.Active = false
frame.Parent = gui

gui.Parent = player:WaitForChild("PlayerGui")

local ringSound: Sound? = nil
if EAR_RING_SOUND_ID ~= "" then
	local s = Instance.new("Sound")
	s.Name = "FlashbangEarRing"
	s.SoundId = EAR_RING_SOUND_ID
	s.Looped = false
	s.Volume = 0
	s.Parent = SoundService
	ringSound = s
end

---------------------------------------------------------------------------
-- 섬광 재생 (재발동 시 이전 것을 대체)
---------------------------------------------------------------------------
local flashToken = 0
local activeTweens: { Tween } = {}

local function cancelActive()
	for _, t in ipairs(activeTweens) do
		t:Cancel()
	end
	table.clear(activeTweens)
end

local function playFlash(strength: number)
	flashToken += 1
	local myToken = flashToken
	cancelActive()

	-- strength 1 => 완전 불투명, 낮아도 거의 흰색 유지
	local peakTransparency = 1 - math.clamp(strength, 0.6, 1)

	local ramp = TweenService:Create(
		frame,
		TweenInfo.new(RAMP_TIME, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ BackgroundTransparency = peakTransparency }
	)
	table.insert(activeTweens, ramp)
	ramp:Play()

	local snd = ringSound
	if snd then
		snd.Volume = EAR_RING_VOLUME
		snd.TimePosition = 0
		snd:Play()
	end

	task.delay(RAMP_TIME + HOLD_TIME, function()
		if myToken ~= flashToken then
			return
		end
		local fade = TweenService:Create(
			frame,
			TweenInfo.new(FADE_TIME, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
			{ BackgroundTransparency = 1 }
		)
		table.insert(activeTweens, fade)
		fade:Play()
		if snd then
			TweenService:Create(snd, TweenInfo.new(FADE_TIME * 3), { Volume = 0 }):Play()
		end
	end)
end

local remotes = ReplicatedStorage:WaitForChild("Remotes")
local flashRemote = remotes:WaitForChild("FlashbangFlash") :: RemoteEvent

flashRemote.OnClientEvent:Connect(function(strength: any)
	local s = 1
	if typeof(strength) == "number" and strength == strength then
		s = strength
	end
	playFlash(s)
end)
