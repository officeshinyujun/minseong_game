-- InventoryLimitServer: 5칸 제한의 "안전망".
-- 줍기 자체(E 프롬프트, 스택, 가득 참 거부)는 PickupPromptServer + ItemFactory.giveTool 한 곳에서만 처리한다.
-- 여기서는 (1) 다른 경로로 Backpack/Character에 들어온 Tool이 5칸을 넘으면 바닥으로 되돌리고,
-- (2) 플레이어 Attribute InventoryFull 을 최신 상태로 유지한다. 프롬프트는 더 이상 건드리지 않는다(이중 바인딩 방지).

local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")

local ItemFactory = require(script.Parent:WaitForChild("ItemFactory"))

local MAX_SLOTS = ItemFactory.MAX_SLOTS

local function updateFullAttribute(player: Player)
	player:SetAttribute("InventoryFull", ItemFactory.getToolCount(player) >= MAX_SLOTS)
end

local function enforceLimitOnAdd(player: Player, container: Instance)
	container.ChildAdded:Connect(function(child)
		if not child:IsA("Tool") then
			return
		end

		-- 한 프레임 대기: Backpack <-> Character 장착 이동은 총량이 변하지 않는다
		task.defer(function()
			if not child.Parent then
				return
			end

			if ItemFactory.getToolCount(player) > MAX_SLOTS then
				-- 초과분: 캐릭터 앞 바닥으로 다시 떨어뜨린다 (PickupPromptServer가 다시 프롬프트를 붙인다)
				local character = player.Character
				local rootPart = character and character:FindFirstChild("HumanoidRootPart")
				local tool = child :: Tool
				tool:SetAttribute("DropCooldownUntil", Workspace:GetServerTimeNow() + 1.2)

				local handle = tool:FindFirstChild("Handle")
				if handle and handle:IsA("BasePart") and rootPart and rootPart:IsA("BasePart") then
					-- 월드 상태(CanTouch=false, 고정 해제, Handle 충돌)로 만든 뒤 놓는다
					ItemFactory.placeInWorld(tool, rootPart.CFrame * CFrame.new(0, 1, -3), false)
				else
					ItemFactory.setGroundState(tool, false)
				end
				tool.Parent = Workspace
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
end

local function onPlayerAdded(player: Player)
	local backpack = player:WaitForChild("Backpack")
	local hookedBackpack: Instance = backpack
	enforceLimitOnAdd(player, backpack)

	player.CharacterAdded:Connect(function(character)
		-- 리스폰하면 Backpack이 새로 만들어진다
		local currentBackpack = player:FindFirstChildOfClass("Backpack")
		if currentBackpack and currentBackpack ~= hookedBackpack then
			hookedBackpack = currentBackpack
			enforceLimitOnAdd(player, currentBackpack)
		end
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
