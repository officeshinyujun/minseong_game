-- 로비의 방 상태 (Roblox API 없음, tests/lobby_state_test.luau 로 검증).
--   * 한 사람은 방 하나에만 들어간다. 방 인원 2~8.
--   * 시작은 방장만: start 를 누르면 duration 초 카운트다운, cancel 로 멈춘다.
--   * 카운트다운이 끝나면 방장과 준비한 사람만 떠난다. 나머지는 방에 남는다.
--   * 카운트다운 중인 방에는 들어갈 수 없다. 방장이 나가면 다음 사람이 방장이 되고 카운트다운은 멈춘다.
--   * 떠난 사람은 방에서 빠진다. 이동에 실패하면 restore 로 같은 방(번호/코드)에 다시 넣는다.

local LobbyState = {}

LobbyState.MIN_PLAYERS = 2
LobbyState.MAX_PLAYERS = 8

export type Room = {
	id: number,
	code: string,
	max: number,
	public: boolean,
	host: any,
	members: { any }, -- 들어온 순서
	ready: { [any]: boolean },
	deadline: number?, -- 카운트다운이 끝나는 시각 (nil = 카운트다운 아님)
}

export type State = {
	duration: number,
	rooms: { [number]: Room },
	roomOf: { [any]: number },
	lastId: number,
}

function LobbyState.new(duration: number): State
	return { duration = duration, rooms = {}, roomOf = {}, lastId = 0 }
end

function LobbyState.roomFor(state: State, id: any): Room?
	local roomId = state.roomOf[id]
	return if roomId then state.rooms[roomId] else nil
end

function LobbyState.findCode(state: State, code: string): Room?
	for _, room in state.rooms do
		if room.code == code then
			return room
		end
	end
	return nil
end

local function add(state: State, room: Room, id: any)
	table.insert(room.members, id)
	room.ready[id] = false
	state.roomOf[id] = room.id
end

-- newCode 는 코드 후보를 돌려준다. 이미 쓰는 코드면 다시 부른다.
function LobbyState.create(state: State, id: any, max: number, public: boolean, newCode: () -> string): Room?
	if state.roomOf[id] then
		return nil
	end
	local code = newCode()
	while LobbyState.findCode(state, code) do
		code = newCode()
	end
	state.lastId += 1
	local room: Room = {
		id = state.lastId,
		code = code,
		max = math.clamp(math.floor(max), LobbyState.MIN_PLAYERS, LobbyState.MAX_PLAYERS),
		public = public,
		host = id,
		members = {},
		ready = {},
		deadline = nil,
	}
	state.rooms[room.id] = room
	add(state, room, id)
	return room
end

-- 돌려주는 값: 들어갔는지, 못 들어간 이유 ("gone" | "starting" | "full" | "inroom")
function LobbyState.join(state: State, id: any, roomId: number): (boolean, string?)
	if state.roomOf[id] then
		return false, "inroom"
	end
	local room = state.rooms[roomId]
	if not room then
		return false, "gone"
	elseif room.deadline then
		return false, "starting"
	elseif #room.members >= room.max then
		return false, "full"
	end
	add(state, room, id)
	return true, nil
end

function LobbyState.leave(state: State, id: any)
	local room = LobbyState.roomFor(state, id)
	if not room then
		return
	end
	state.roomOf[id] = nil
	room.ready[id] = nil
	table.remove(room.members, table.find(room.members, id) :: number)
	if #room.members == 0 then
		state.rooms[room.id] = nil
	elseif room.host == id then
		room.host = room.members[1]
		room.ready[room.host] = false
		room.deadline = nil
	end
end

function LobbyState.setReady(state: State, id: any, ready: boolean)
	local room = LobbyState.roomFor(state, id)
	if room and room.host ~= id then
		room.ready[id] = ready
	end
end

function LobbyState.start(state: State, id: any, now: number)
	local room = LobbyState.roomFor(state, id)
	if room and room.host == id then
		room.deadline = room.deadline or now + state.duration
	end
end

function LobbyState.cancel(state: State, id: any)
	local room = LobbyState.roomFor(state, id)
	if room and room.host == id then
		room.deadline = nil
	end
end

export type Departure = { room: Room, group: { any } } -- room = 떠나기 전 방 설정 (restore 용)

function LobbyState.tick(state: State, now: number): { Departure }
	local departures: { Departure } = {}
	local due: { Room } = {}
	for _, room in state.rooms do
		if room.deadline and now >= room.deadline then
			table.insert(due, room)
		end
	end
	for _, room in due do
		local group = {}
		for _, member in room.members do
			if member == room.host or room.ready[member] then
				table.insert(group, member)
			end
		end
		local snapshot = table.clone(room)
		room.deadline = nil
		for _, member in group do
			LobbyState.leave(state, member)
		end
		table.insert(departures, { room = snapshot, group = group })
	end
	return departures
end

-- 이동 실패: 있던 방으로 되돌린다. 방이 없어졌으면 같은 번호/코드로 다시 만든다.
function LobbyState.restore(state: State, id: any, old: Room)
	if state.roomOf[id] then
		return
	end
	local room = state.rooms[old.id]
	if not room then
		if LobbyState.findCode(state, old.code) then
			return
		end
		room = {
			id = old.id,
			code = old.code,
			max = old.max,
			public = old.public,
			host = id,
			members = {},
			ready = {},
			deadline = nil,
		}
		state.rooms[room.id] = room
	end
	if #room.members < room.max then
		add(state, room, id)
	end
end

return LobbyState
