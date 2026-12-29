-- 대기실 준비/카운트다운 상태 (Roblox API 없음, tests/lobby_state_test.luau 로 검증).
--   * 대기실의 모두가 준비하면 duration 초 카운트다운.
--   * 누가 준비를 풀거나 새 사람이 들어오면 카운트다운 취소 (다시 모두 준비하면 처음부터).
--   * 누가 나가면 남은 사람이 모두 준비인 한 카운트다운은 그대로 이어진다.
--   * departNow: 준비한 사람이 누르면 준비한 사람만 바로 떠난다.
-- 떠나는 사람은 members 에서 빠진다. 이동에 실패하면 join 으로 다시 넣는다(준비 안 함).

local LobbyState = {}

export type State = {
	members: { [any]: boolean }, -- id -> 준비 여부
	duration: number,
	deadline: number?, -- 카운트다운이 끝나는 시각 (nil = 카운트다운 아님)
}

function LobbyState.new(duration: number): State
	return { members = {}, duration = duration, deadline = nil }
end

local function refresh(state: State, now: number)
	local count, allReady = 0, true
	for _, ready in state.members do
		count += 1
		allReady = allReady and ready
	end
	if count > 0 and allReady then
		state.deadline = state.deadline or now + state.duration
	else
		state.deadline = nil
	end
end

function LobbyState.join(state: State, id: any, now: number)
	if state.members[id] == nil then
		state.members[id] = false
		refresh(state, now)
	end
end

function LobbyState.leave(state: State, id: any, now: number)
	if state.members[id] ~= nil then
		state.members[id] = nil
		refresh(state, now)
	end
end

function LobbyState.setReady(state: State, id: any, ready: boolean, now: number)
	if state.members[id] ~= nil then
		state.members[id] = ready
		refresh(state, now)
	end
end

local function takeReady(state: State): { any }
	local group = {}
	for id, ready in state.members do
		if ready then
			table.insert(group, id)
		end
	end
	for _, id in group do
		state.members[id] = nil
	end
	state.deadline = nil -- 남은 사람은 모두 준비 안 한 상태
	return group
end

function LobbyState.departNow(state: State, id: any): { any }?
	if state.members[id] ~= true then
		return nil
	end
	return takeReady(state)
end

function LobbyState.tick(state: State, now: number): { any }?
	if not state.deadline or now < state.deadline then
		return nil
	end
	return takeReady(state)
end

return LobbyState
