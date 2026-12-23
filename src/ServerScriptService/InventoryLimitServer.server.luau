local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")

local MAX_SLOTS = 5

-- 플레이어가 현재 들고 있는 전체 Tool 개수 계산 (Backpack + Character 장착분)
local function getToolCount(player: Player): number
	local count = 0

	local backpack = player:FindFirstChildOfClass("Backpack")
	if backpack then
		for _, child in ipairs(backpack:GetChildren()) do
			if child:IsA("Tool") then
				count += 1
			end
		end
	end

	local character = player.Character
	if character then
		for _, child in ipairs(character:GetChildren()) do
			if child:IsA("Tool") then
				count += 1
			end
		end
	end

	return count
end

-- 인벤토리 가득 참 여부를 Attribute로 동기화 (UI 알림 연동용)
local function updateFullAttribute(player: Player)
	player:SetAttribute("InventoryFull", getToolCount(player) >= MAX_SLOTS)
end

-- 1. 바닥에 떨어진 Tool이 자동으로 Backpack/Character에 들어올 때 초과분 즉시 드랍(차단)
local function enforceLimitOnAdd(player: Player, container: Instance)
	container.ChildAdded:Connect(function(child)
		if not child:IsA("Tool") then
			return
		end

		-- 한 프레임 대기해 EquipTool(장착)으로 이동한 경우 중복 카운트 방지
		task.defer(function()
			if not child.Parent then
				return
			end

			local total = getToolCount(player)
			if total > MAX_SLOTS then
				-- 캐릭터 앞 바닥으로 다시 떨어뜨림
				local character = player.Character
				local rootPart = character and character:FindFirstChild("HumanoidRootPart")
				child.Parent = Workspace

				local handle = child:FindFirstChild("Handle")
				if handle and handle:IsA("BasePart") and rootPart and rootPart:IsA("BasePart") then
					handle.CFrame = rootPart.CFrame * CFrame.new(0, 1, -3)
				end
			end

			updateFullAttribute(player)
		end)
	end)

	container.ChildRemoved:Connect(function(child)
		if child:IsA("Tool") then
			task.defer(function()
				updateFullAttribute(player)
			end)
		end
	end)
	local cooldownUntil = child:GetAttribute("DropCooldownUntil")
	if typeof(cooldownUntil) == "number" and workspace:GetServerTimeNow() < cooldownUntil then
		return
	end
end

-- 2. ProximityPrompt(E 키)로 줍는 아이템에도 5칸 제한 적용
local function hookPickupPrompt(prompt: ProximityPrompt)
	-- 아이템 모델/파트 안에 "PickupToolName" 문자열 Attribute가 있거나
	-- 부모가 Tool일 때만 제한 대상에 포함
	local parent = prompt.Parent
	if not parent then
		return
	end

	local isToolPickup = parent:IsA("Tool")
		or (parent.Parent and parent.Parent:IsA("Tool"))
		or (prompt:GetAttribute("IsItemPickup") == true)

	if not isToolPickup then
		return
	end

	prompt.Triggered:Connect(function(player: Player)
		if getToolCount(player) >= MAX_SLOTS then
			player:SetAttribute("InventoryFull", true)
			-- 필요 시 여기에 "인벤토리가 가득 찼습니다" RemoteEvent 발송 추가
			return
		end

		-- 부모가 Tool이면 직접 줍기 처리
		local tool = parent:IsA("Tool") and parent or (parent.Parent and parent.Parent:IsA("Tool") and parent.Parent or nil)
		local backpack = player:FindFirstChildOfClass("Backpack")
		if tool and backpack and tool.Parent and tool.Parent:IsDescendantOf(Workspace) then
			tool.Parent = backpack
			updateFullAttribute(player)
		end
	end)
end

-- 플레이어 접속 및 리스폰 바인딩
local function onPlayerAdded(player: Player)
	local backpack = player:WaitForChild("Backpack")
	enforceLimitOnAdd(player, backpack)

	player.CharacterAdded:Connect(function(character)
		enforceLimitOnAdd(player, character)
		updateFullAttribute(player)
	end)

	if player.Character then
		enforceLimitOnAdd(player, player.Character)
	end
	updateFullAttribute(player)
end

Players.PlayerAdded:Connect(onPlayerAdded)
for _, player in ipairs(Players:GetPlayers()) do
	task.spawn(onPlayerAdded, player)
end

-- Workspace 내 기존/신규 ProximityPrompt 자동 감지
for _, desc in ipairs(Workspace:GetDescendants()) do
	if desc:IsA("ProximityPrompt") then
		hookPickupPrompt(desc)
	end
end
Workspace.DescendantAdded:Connect(function(desc)
	if desc:IsA("ProximityPrompt") then
		hookPickupPrompt(desc)
	end
end)