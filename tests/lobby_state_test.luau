-- 실행: luau tests/lobby_state_test.luau   (프로젝트 루트에서)
local LobbyState = require("../src/ServerScriptService/LobbyState")

local function count(list)
	return if list then #list else 0
end

local s = LobbyState.new(10)
LobbyState.join(s, "a", 0)
LobbyState.join(s, "b", 0)
assert(s.deadline == nil)

LobbyState.setReady(s, "a", true, 1)
assert(s.deadline == nil, "한 명만 준비")
LobbyState.setReady(s, "b", true, 2)
assert(s.deadline == 12, "모두 준비 -> 10초")
LobbyState.setReady(s, "b", true, 5)
assert(s.deadline == 12, "다시 눌러도 그대로")
assert(LobbyState.tick(s, 11.9) == nil)

LobbyState.setReady(s, "b", false, 6)
assert(s.deadline == nil, "취소하면 멈춤")
LobbyState.setReady(s, "b", true, 7)
assert(s.deadline == 17, "처음부터 다시")

LobbyState.join(s, "c", 8)
assert(s.deadline == nil, "새 사람이 오면 멈춤")
LobbyState.leave(s, "c", 9)
assert(s.deadline == 19, "안 준비한 사람이 나가면 시작")
LobbyState.leave(s, "b", 10)
assert(s.deadline == 19, "준비한 사람이 나가도 남은 모두 준비면 유지")
assert(count(LobbyState.tick(s, 19)) == 1)
assert(next(s.members) == nil and s.deadline == nil)
assert(LobbyState.tick(s, 100) == nil)

LobbyState.join(s, "a", 0)
LobbyState.join(s, "b", 0)
LobbyState.join(s, "c", 0)
assert(LobbyState.departNow(s, "a") == nil, "준비 전에는 지금 출발 불가")
assert(LobbyState.departNow(s, "zzz") == nil)
LobbyState.setReady(s, "a", true, 0)
LobbyState.setReady(s, "b", true, 0)
assert(count(LobbyState.departNow(s, "a")) == 2, "준비한 사람만")
assert(s.members.c == false and s.members.a == nil and s.deadline == nil)

LobbyState.join(s, "a", 30) -- 이동 실패로 복귀
assert(s.members.a == false and s.deadline == nil)
LobbyState.setReady(s, "zzz", true, 30)
assert(s.members.zzz == nil, "대기실에 없는 사람은 무시")
LobbyState.leave(s, "a", 31)
LobbyState.leave(s, "c", 31)
assert(s.deadline == nil, "빈 대기실")

print("lobby_state_test OK")
