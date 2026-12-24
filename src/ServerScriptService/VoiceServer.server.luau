-- VoiceServer: 클라이언트(VoiceClient)가 분류해서 보낸 음성 크기 단계를 괴물이 듣는 소리로 바꿔 준다.
--
-- 단계 -> 효과
--   Silent  : 무시
--   Whisper : NoiseEvent(위치, WHISPER_RADIUS≈7)  -> 괴물이 거의 붙어 있을 때만 알아챔
--   Talk    : NoiseEvent(위치, TALK_RADIUS≈18)
--   Shout   : 괴물 모델에 Shout* 속성 설정(ShoutId+1, ShoutPos, ShoutUserId, ShoutRadius≈65)
--             + NoiseEvent(위치, 65)  -> 괴물이 플레이어를 식별하고 추격 (브레인이 처리)
--
-- Player 속성 AudioMode ("Voice" | "Normal"): 설정이 없으면 기본 "Voice"로 만든다.
--   (나중에 로비가 덮어쓴다.) Normal 이면 음성 기반 감지는 전혀 없다.
--
-- 주의: 음량은 클라이언트가 측정하므로 조작 가능하다 (조용한 척/크게 외친 척). 호러 게임 특성상 허용.
--   서버는 단계 문자열 화이트리스트, AudioMode, 생존 여부, 열차 안(InTrain) 여부, 호출 빈도만 검증한다.
--
-- [스튜디오에서 사용자가 켜야 할 것]
--   1) Game Settings -> Communication -> "Enable Microphone"(보이스 채팅) 켜기
--   2) 보이스 채팅은 연령/본인 인증을 마친 플레이어만 가능 (테스트 계정도 마찬가지)
--   3) Explorer 의 VoiceChatService.UseAudioApi = Enabled (Audio API 사용; 이 경우 마이크가
--      Player 아래 AudioDeviceInput 으로 생성된다)
--   4) 스튜디오에서 테스트할 때 OS/스튜디오의 마이크 권한 허용

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

---------------------------------------------------------------------------
-- 튜닝 값
---------------------------------------------------------------------------
local WHISPER_RADIUS = 7
local TALK_RADIUS = 18
local SHOUT_RADIUS = 65

local MONSTER_MODEL_NAME = "BlindMonster"
local MIN_INTERVAL = 0.15 -- 플레이어별 최소 호출 간격 (스팸 방지)
local SHOUT_MIN_INTERVAL = 0.5 -- Shout 속성 갱신 최소 간격 (ShoutId 폭증 방지)

local VALID_LEVELS = {
	Silent = true,
	Whisper = true,
	Talk = true,
	Shout = true,
}

---------------------------------------------------------------------------
-- 리모트 (get-or-create)
---------------------------------------------------------------------------
local remotesFolder = ReplicatedStorage:FindFirstChild("Remotes")
if not remotesFolder then
	remotesFolder = Instance.new("Folder")
	remotesFolder.Name = "Remotes"
	remotesFolder.Parent = ReplicatedStorage
end

local voiceRemote = remotesFolder:FindFirstChild("VoiceLevel") :: RemoteEvent?
if not voiceRemote then
	voiceRemote = Instance.new("RemoteEvent")
	voiceRemote.Name = "VoiceLevel"
	voiceRemote.Parent = remotesFolder
end

local NOISE_EVENT = ReplicatedStorage:WaitForChild("NoiseEvent") :: BindableEvent

---------------------------------------------------------------------------
-- AudioMode 기본값
---------------------------------------------------------------------------
local function ensureAudioMode(player: Player)
	if player:GetAttribute("AudioMode") == nil then
		player:SetAttribute("AudioMode", "Voice")
	end
end

for _, p in ipairs(Players:GetPlayers()) do
	ensureAudioMode(p)
end
Players.PlayerAdded:Connect(ensureAudioMode)

---------------------------------------------------------------------------
-- 처리
---------------------------------------------------------------------------
local lastCall: { [Player]: number } = {}
local lastShout: { [Player]: number } = {}

local function findMonster(): Model?
	local direct = Workspace:FindFirstChild(MONSTER_MODEL_NAME)
	if direct and direct:IsA("Model") then
		return direct
	end
	local nested = Workspace:FindFirstChild(MONSTER_MODEL_NAME, true)
	if nested and nested:IsA("Model") then
		return nested
	end
	return nil
end

voiceRemote.OnServerEvent:Connect(function(player: Player, level: any)
	if typeof(level) ~= "string" or not VALID_LEVELS[level] then
		return
	end
	if level == "Silent" then
		return
	end
	if player:GetAttribute("AudioMode") ~= "Voice" then
		return
	end

	local now = os.clock()
	local prev = lastCall[player]
	if prev and (now - prev) < MIN_INTERVAL then
		return
	end
	lastCall[player] = now

	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if not (character and humanoid and humanoid.Health > 0 and root and root:IsA("BasePart")) then
		return
	end
	if character:GetAttribute("InTrain") == true then
		return -- 열차 안은 안전 (괴물에게 존재하지 않음)
	end

	local pos = root.Position

	if level == "Whisper" then
		NOISE_EVENT:Fire(pos, WHISPER_RADIUS)
	elseif level == "Talk" then
		NOISE_EVENT:Fire(pos, TALK_RADIUS)
	elseif level == "Shout" then
		local lastS = lastShout[player]
		if not lastS or (now - lastS) >= SHOUT_MIN_INTERVAL then
			lastShout[player] = now
			local monster = findMonster()
			if monster then
				monster:SetAttribute("ShoutPos", pos)
				monster:SetAttribute("ShoutUserId", player.UserId)
				monster:SetAttribute("ShoutRadius", SHOUT_RADIUS)
				-- ShoutId 는 마지막에 올려서 브레인이 변화를 감지할 때 다른 속성이 이미 최신이 되게 한다
				monster:SetAttribute("ShoutId", (monster:GetAttribute("ShoutId") or 0) + 1)
			end
		end
		NOISE_EVENT:Fire(pos, SHOUT_RADIUS)
	end
end)

Players.PlayerRemoving:Connect(function(player: Player)
	lastCall[player] = nil
	lastShout[player] = nil
end)
