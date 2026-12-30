local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local TRAIN_MODEL = require(script.Parent:WaitForChild("WaitForTrain"))() :: Model
local TRAIN_PRIMARY = (TRAIN_MODEL.PrimaryPart or TRAIN_MODEL:WaitForChild("TrainBody")) :: BasePart

-- 볼륨 및 페이드 시간 설정
local TUNNEL_VOLUME = 0.85        -- InTunnel 주행 중 목표 볼륨
local CLOSING_VOLUME = 0.25       -- 출발 직전·진입 시 중간 볼륨
local BOARDING_VOLUME = 0.0       -- 정차 중 잔여 볼륨 (완전 무음 원하면 0)

local FADE_IN_TIME = 1.6          -- 터널 진입 시 페이드인 시간(초)
local FADE_OUT_TIME = 2.2         -- 정차 전환 시 페이드아웃 시간(초)

local activeTween: Tween? = nil

local function findTunnelSound(): Sound?
	local direct = TRAIN_PRIMARY:FindFirstChild("TunnelRunSound")
	if direct and direct:IsA("Sound") then
		return direct
	end

	local inModel = TRAIN_MODEL:FindFirstChild("TunnelRunSound", true)
	if inModel and inModel:IsA("Sound") then
		return inModel
	end

	return nil
end

local function ensureLoopedSound(sound: Sound)
	sound.Looped = true
	if sound.SoundId ~= "" and sound.SoundId ~= "rbxassetid://0" and not sound.IsPlaying then
		sound:Play()
	end
end

local function getTargetVolume(stateName: string): number
	if stateName == "InTunnel" then
		return TUNNEL_VOLUME
	elseif stateName == "Closing" or stateName == "Arriving" then
		return CLOSING_VOLUME
	end
	return BOARDING_VOLUME
end

local function applySoundForState()
	local sound = findTunnelSound()
	if not sound then
		return
	end

	local rawState = TRAIN_MODEL:GetAttribute("TrainState")
	local stateName = (typeof(rawState) == "string" and rawState ~= "") and rawState or "Boarding"
	if TRAIN_MODEL:GetAttribute("MotionStart") then
		stateName = "InTunnel" -- 달리는 동안은 주행음
	end
	local targetVolume = getTargetVolume(stateName)
	local fadeDuration = (stateName == "InTunnel") and FADE_IN_TIME or FADE_OUT_TIME

	if activeTween then
		activeTween:Cancel()
		activeTween = nil
	end

	if targetVolume > 0 then
		ensureLoopedSound(sound)
	end

	local info = TweenInfo.new(fadeDuration, Enum.EasingStyle.Quad, Enum.EasingDirection.InOut)
	activeTween = TweenService:Create(sound, info, { Volume = targetVolume })
	activeTween:Play()

	if targetVolume == 0 then
		local tweenRef = activeTween
		tweenRef.Completed:Connect(function(playbackState: Enum.PlaybackState)
			if playbackState == Enum.PlaybackState.Completed and sound.Volume <= 0.01 then
				sound:Pause()
			end
		end)
	end
end

-- 초기 상태 반영
local initialSound = findTunnelSound()
if initialSound then
	initialSound.Volume = 0
	initialSound.Looped = true
end
applySoundForState()

-- TrainState Attribute 변경 감지
TRAIN_MODEL:GetAttributeChangedSignal("TrainState"):Connect(applySoundForState)
TRAIN_MODEL:GetAttributeChangedSignal("MotionStart"):Connect(applySoundForState)

-- Sound [Sound]가 늦게 생성되거나 재배치되는 경우 대비
TRAIN_MODEL.DescendantAdded:Connect(function(desc: Instance)
	if desc.Name == "TunnelRunSound" and desc:IsA("Sound") then
		task.defer(applySoundForState)
	end
end)