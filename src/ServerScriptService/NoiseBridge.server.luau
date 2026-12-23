local ReplicatedStorage = game:GetService("ReplicatedStorage")

local REPORT_NOISE = ReplicatedStorage:WaitForChild("ReportNoise") :: RemoteEvent
local NOISE_EVENT = ReplicatedStorage:WaitForChild("NoiseEvent") :: BindableEvent

-- 서버에서 허용하는 행동별 최대 소음 반경 (보안용 화이트리스트)
local VALID_RADIUS = {
	Walk = 18,
	Run = 42,
	Jump = 50,
	Land = 50,
}

-- 스팸 방지용 쿨다운 (플레이어별)
local lastReportTime: { [Player]: number } = {}
local MIN_INTERVAL = 0.2

REPORT_NOISE.OnServerEvent:Connect(function(player: Player, noiseType: string)
	local radius = VALID_RADIUS[noiseType]
	if not radius then
		return
	end

	local now = os.clock()
	if lastReportTime[player] and (now - lastReportTime[player]) < MIN_INTERVAL then
		return
	end
	lastReportTime[player] = now

	local character = player.Character
	if not character then
		return
	end

	local rootPart = character:FindFirstChild("HumanoidRootPart")
	if rootPart and rootPart:IsA("BasePart") then
		-- 괴물 AI [Script]가 듣는 BindableEvent로 (위치, 반경) 전달
		NOISE_EVENT:Fire(rootPart.Position, radius)
	end
end)

game:GetService("Players").PlayerRemoving:Connect(function(player: Player)
	lastReportTime[player] = nil
end)