-- VoiceClient: 내 마이크 음량을 측정해서 Silent / Whisper / Talk / Shout 단계로 분류하고
-- 단계가 바뀔 때(또는 말하는 동안 ≤0.5초마다) Remotes/VoiceLevel 로 서버에 알린다.
--
-- 방식 (Roblox Audio API)
--   * VoiceChatService.UseAudioApi 가 켜져 있으면 로컬 플레이어의 마이크가
--     Player 아래 AudioDeviceInput 인스턴스로 만들어진다.
--   * 이 스크립트가 AudioAnalyzer 를 만들고 Wire(Source = AudioDeviceInput, Target = AudioAnalyzer)로 연결한 뒤
--     0.1초마다 RmsLevel / PeakLevel 을 읽는다. (AudioAnalyzer 는 서버에서는 항상 0 이므로 클라이언트에서만 동작)
--   * 마이크가 없거나 / 보이스가 꺼져 있거나 / 인증이 안 된 경우: 콘솔에 한 번만 알리고 주기적으로 재시도. 에러는 내지 않는다.
--   * AudioDeviceInput.Muted 이면 Silent.
--   * 플레이어 속성 AudioMode ~= "Voice" 이면 아무것도 하지 않는다 (Normal 모드: 음성 감지 없음).
--
-- 주의: 음량 임계값은 추정치다. DEBUG_PRINT = true 로 실제 마이크 값을 보고 조정할 것.
-- 서버 쪽 사전 설정(스튜디오): VoiceServer.server.luau 상단 주석 참고.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local player = Players.LocalPlayer

---------------------------------------------------------------------------
-- 튜닝 값
---------------------------------------------------------------------------
local SAMPLE_INTERVAL = 0.1 -- 음량 읽는 주기
local RETRY_INTERVAL = 5 -- 마이크 못 찾았을 때 재시도 주기

-- 0..1 선형 음량 (스무딩된 값 기준)
local THRESH_WHISPER = 0.015
local THRESH_TALK = 0.05
local THRESH_SHOUT = 0.20

local PEAK_WEIGHT = 0.5 -- 음량 = max(Rms, Peak * PEAK_WEIGHT)
local SMOOTH_ATTACK = 0.6 -- 커질 때 반응 속도 (0..1, 클수록 빠름)
local SMOOTH_RELEASE = 0.25 -- 작아질 때
local LOWER_HOLD = 0.35 -- 단계가 내려가기 전 유지 시간(초) (끊김 방지)
local SHOUT_CONFIRM_SAMPLES = 2 -- 순간 잡음(펑)으로 Shout 되지 않도록 연속 샘플 수
local RESEND_INTERVAL = 0.45 -- Whisper/Talk/Shout 지속 시 재전송 간격 (≤0.5초)

local DEBUG_PRINT = false -- true: 0.5초마다 음량/단계 출력

---------------------------------------------------------------------------
-- 상태
---------------------------------------------------------------------------
local NAMES = { [0] = "Silent", [1] = "Whisper", [2] = "Talk", [3] = "Shout" }

local voiceRemote: RemoteEvent? = nil
local deviceInput: Instance? = nil
local analyzer: Instance? = nil
local wire: Instance? = nil

local smoothed = 0
local currentRank = 0
local lowerSince: number? = nil
local shoutStreak = 0
local lastSentRank = -1
local lastSentAt = 0
local lastDebugAt = 0
local notedMissing = false

local function getRemote(): RemoteEvent?
	if voiceRemote and voiceRemote.Parent then
		return voiceRemote
	end
	local remotes = ReplicatedStorage:FindFirstChild("Remotes")
	local ev = remotes and remotes:FindFirstChild("VoiceLevel")
	if ev and ev:IsA("RemoteEvent") then
		voiceRemote = ev
		return ev
	end
	return nil
end

local function teardown()
	if wire then
		wire:Destroy()
		wire = nil
	end
	if analyzer then
		analyzer:Destroy()
		analyzer = nil
	end
	deviceInput = nil
	smoothed = 0
	currentRank = 0
	lowerSince = nil
	shoutStreak = 0
	lastSentRank = -1
end

local function setup(): boolean
	local di = player:FindFirstChildWhichIsA("AudioDeviceInput")
	if not di then
		return false
	end

	local ok = pcall(function()
		local a = Instance.new("AudioAnalyzer")
		a.Name = "VoiceLevelAnalyzer"
		a.Parent = script

		local w = Instance.new("Wire")
		w.Name = "VoiceLevelWire"
		w.SourceInstance = di
		w.TargetInstance = a
		w.Parent = script

		analyzer = a
		wire = w
	end)
	if not ok or not analyzer then
		teardown()
		return false
	end

	deviceInput = di
	return true
end

local function readMeasure(): number?
	local a = analyzer
	if not a then
		return nil
	end
	local ok, rms, peak = pcall(function()
		return (a :: any).RmsLevel, (a :: any).PeakLevel
	end)
	if not ok or typeof(rms) ~= "number" or typeof(peak) ~= "number" then
		return nil
	end
	return math.max(rms, peak * PEAK_WEIGHT)
end

local function isMuted(): boolean
	local di = deviceInput
	if not di then
		return true
	end
	local ok, muted = pcall(function()
		return (di :: any).Muted
	end)
	return ok and muted == true
end

local function rawRankFor(level: number): number
	if level >= THRESH_SHOUT then
		return 3
	elseif level >= THRESH_TALK then
		return 2
	elseif level >= THRESH_WHISPER then
		return 1
	end
	return 0
end

local function send(rank: number, now: number)
	local remote = getRemote()
	if not remote then
		return
	end
	lastSentRank = rank
	lastSentAt = now
	remote:FireServer(NAMES[rank])
end

local function step(now: number)
	local measure = readMeasure()
	if measure == nil then
		return
	end

	if isMuted() then
		measure = 0
	end

	-- 지수 평활: 커질 땐 빠르게, 작아질 땐 천천히
	local alpha = if measure > smoothed then SMOOTH_ATTACK else SMOOTH_RELEASE
	smoothed += (measure - smoothed) * alpha

	local target = rawRankFor(smoothed)

	-- Shout 은 연속 샘플이 필요 (순간 잡음 방지)
	if target >= 3 then
		shoutStreak += 1
		if shoutStreak < SHOUT_CONFIRM_SAMPLES then
			target = 2
		end
	else
		shoutStreak = 0
	end

	if target > currentRank then
		currentRank = target
		lowerSince = nil
	elseif target < currentRank then
		if not lowerSince then
			lowerSince = now
		elseif (now - lowerSince) >= LOWER_HOLD then
			currentRank = target
			lowerSince = nil
		end
	else
		lowerSince = nil
	end

	if DEBUG_PRINT and (now - lastDebugAt) >= 0.5 then
		lastDebugAt = now
		print(string.format("[VoiceClient] level=%.4f smoothed=%.4f -> %s", measure, smoothed, NAMES[currentRank]))
	end

	-- 전송: 단계가 바뀔 때, 또는 말하는 중이면 RESEND_INTERVAL 마다
	if currentRank ~= lastSentRank then
		send(currentRank, now)
	elseif currentRank > 0 and (now - lastSentAt) >= RESEND_INTERVAL then
		send(currentRank, now)
	end
end

---------------------------------------------------------------------------
-- 메인 루프 (에러가 나도 죽지 않게 pcall)
---------------------------------------------------------------------------
local nextRetryAt = 0

local function tick()
	local now = os.clock()

	if player:GetAttribute("AudioMode") ~= "Voice" then
		if analyzer or deviceInput then
			teardown()
		end
		return
	end

	-- 장치가 사라졌으면 정리 후 다시 찾기
	if deviceInput and not deviceInput:IsDescendantOf(game) then
		teardown()
	end

	if not analyzer then
		if now < nextRetryAt then
			return
		end
		if not setup() then
			nextRetryAt = now + RETRY_INTERVAL
			if not notedMissing then
				notedMissing = true
				print(
					"[VoiceClient] 마이크 입력(AudioDeviceInput)을 찾지 못했습니다. "
						.. "보이스 채팅 비활성/미인증/마이크 없음일 수 있음. 주기적으로 재시도합니다."
				)
			end
			return
		end
		notedMissing = false
	end

	step(now)
end

task.spawn(function()
	while true do
		local ok, err = pcall(tick)
		if not ok and DEBUG_PRINT then
			warn("[VoiceClient] tick error: " .. tostring(err))
		end
		task.wait(SAMPLE_INTERVAL)
	end
end)
