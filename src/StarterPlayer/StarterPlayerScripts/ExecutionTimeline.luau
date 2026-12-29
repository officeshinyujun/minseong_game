-- ExecutionTimeline: 처형 연출의 시간표(초). 희생자 카메라(DeathExecution)와 괴물 동작(MonsterAnimate)이 같이 쓴다.
-- 전체 길이는 서버(MonsterCatchServer.EXECUTE_SECONDS)가 정한다.

local Workspace = game:GetService("Workspace")

local Timeline = {}

Timeline.GRAB = 0.45 -- 카메라가 괴물 얼굴까지 끌려 올라가는 시간
Timeline.REAR = 1.8 -- 괴물이 머리를 젖히기 시작
Timeline.BITE = 2.25 -- 덮침
Timeline.BLACK = 2.45 -- 화면 암전

-- from..to 구간을 0..1 로
function Timeline.ramp(t: number, from: number, to: number): number
	return math.clamp((t - from) / (to - from), 0, 1)
end

-- 괴물이 처형 중이면 시작 후 지난 시간, 아니면 nil
function Timeline.elapsed(monster: Instance): number?
	local untilT = monster:GetAttribute("ExecutingUntil")
	local seconds = monster:GetAttribute("ExecuteSeconds")
	if typeof(untilT) ~= "number" or typeof(seconds) ~= "number" then
		return nil
	end
	local left = untilT - Workspace:GetServerTimeNow()
	if left <= 0 then
		return nil
	end
	return seconds - left
end

return Timeline
