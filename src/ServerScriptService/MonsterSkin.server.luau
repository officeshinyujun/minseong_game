-- MonsterSkin: puts the Blender-made mesh ("Monster_Painted") on the "BlindMonster" model.
--
-- Setup (once, in Studio): import assets/export/Monster_Painted.fbx and place the imported model in
-- ServerStorage (NOT ReplicatedStorage: Rojo would delete it there). If it is left in Workspace this
-- script moves it into ServerStorage when the game starts. The model must be named "Monster_Painted".
--
-- What it does for every BlindMonster: hides the old parts (they keep their collision and the
-- Humanoid), clones the mesh, stands it on the floor under the root part, and welds it to the root so
-- MonsterBrain keeps moving/turning the monster as before. The parts are joined with Motor6Ds (named
-- "SkinMotor") so the client script MonsterAnimate can bob/sway/lean the body while it walks.
-- Roblox faces -Z. With YAW_OFFSET = math.pi the imported mesh walked backwards, so it is 0 now
-- (set it back to math.pi if a re-exported mesh ever faces the other way).

local Workspace = game:GetService("Workspace")
local ServerStorage = game:GetService("ServerStorage")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local SKIN_NAME = "Monster_Painted"
local MONSTER_NAME = "BlindMonster"
local YAW_OFFSET = 0
-- Texture fallback. The FBX import often drops the embedded texture (the monster then shows up plain black).
-- Upload assets/export/Monster_Painted_Texture.png as an Image (Asset Manager > Bulk Import), copy its asset id
-- and paste it here, e.g. "rbxassetid://1234567890". Used only for mesh parts that came in with no texture.
local TEXTURE_ID = ""
local WAIT_FOR_PARTS = 15
local FLOOR_RAY_LENGTH = 60

local warnedMissing = false

local function findTemplate(): Instance?
	for _, container in ipairs({ ServerStorage, ReplicatedStorage, Workspace }) do
		for _, inst in ipairs(container:GetDescendants()) do
			if inst.Name == SKIN_NAME
				and (inst:IsA("Model") or inst:IsA("MeshPart"))
				and not inst:FindFirstAncestor(MONSTER_NAME)
			then
				return inst
			end
		end
	end
	return nil
end

local function waitForRig(model: Model): (Humanoid?, BasePart?)
	local deadline = os.clock() + WAIT_FOR_PARTS
	while model.Parent and os.clock() < deadline do
		local humanoid = model:FindFirstChildOfClass("Humanoid")
		local root = model.PrimaryPart or model:FindFirstChild("HumanoidRootPart")
		if humanoid and root and root:IsA("BasePart") then
			return humanoid, root
		end
		task.wait(0.25)
	end
	return nil, nil
end

local function floorYUnder(root: BasePart, humanoid: Humanoid, ignore: { Instance }): number
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = ignore
	params.IgnoreWater = true
	local hit = Workspace:Raycast(root.Position, Vector3.new(0, -FLOOR_RAY_LENGTH, 0), params)
	if hit then
		return hit.Position.Y
	end
	return root.Position.Y - root.Size.Y / 2 - humanoid.HipHeight
end

local function applySkin(model: Model)
	if model:GetAttribute("SkinApplied") then
		return
	end
	local humanoid, root = waitForRig(model)
	if not (humanoid and root) then
		warn("[MonsterSkin] " .. model.Name .. " has no Humanoid/root part; skin not applied.")
		return
	end

	local template = findTemplate()
	if not template then
		if not warnedMissing then
			warnedMissing = true
			warn("[MonsterSkin] no model named '" .. SKIN_NAME .. "' in ServerStorage; the old monster look is kept.")
		end
		return
	end
	if template:IsDescendantOf(Workspace) then
		template.Parent = ServerStorage
	end

	local skin: Model
	if template:IsA("Model") then
		skin = template:Clone()
	else
		skin = Instance.new("Model")
		template:Clone().Parent = skin
	end
	skin.Name = "Skin"
	skin.Parent = nil

	-- stand the mesh on the floor under the root, facing the way the root faces
	skin:PivotTo(root.CFrame)
	local boxCF, boxSize = skin:GetBoundingBox()
	local bottomInPivot = skin:GetPivot():ToObjectSpace(boxCF * CFrame.new(0, -boxSize.Y / 2, 0))
	local floorY = floorYUnder(root, humanoid, { model })
	local target = CFrame.new(root.Position.X, floorY, root.Position.Z)
		* root.CFrame.Rotation
		* CFrame.Angles(0, YAW_OFFSET, 0)
	skin:PivotTo(target * bottomInPivot:Inverse())

	-- hide the old visuals (collision and Humanoid stay)
	for _, desc in ipairs(model:GetDescendants()) do
		if desc:IsA("BasePart") then
			desc.Transparency = 1
		elseif desc:IsA("Decal") or desc:IsA("Texture") then
			desc.Transparency = 1
		end
	end

	-- the skin is cosmetic: no collision, no touch, invisible to raycasts, weighs nothing
	for _, desc in ipairs(skin:GetDescendants()) do
		if desc:IsA("MeshPart") and TEXTURE_ID ~= "" and desc.TextureID == "" and not desc:FindFirstChildOfClass("SurfaceAppearance") then
			desc.TextureID = TEXTURE_ID
		end
		if desc:IsA("BasePart") then
			desc.Anchored = false
			desc.CanCollide = false
			desc.CanTouch = false
			desc.CanQuery = false
			desc.Massless = true
			local motor = Instance.new("Motor6D")
			motor.Name = "SkinMotor"
			motor.Part0 = root
			motor.Part1 = desc
			motor.C0 = root.CFrame:ToObjectSpace(desc.CFrame)
			motor.C1 = CFrame.identity
			motor.Parent = desc
		end
	end
	skin:SetAttribute("FootOffset", root.Position.Y - floorY) -- root-to-floor distance, the pivot MonsterAnimate leans around
	skin.Parent = model
	model:SetAttribute("SkinApplied", true)
end

local function hook(inst: Instance)
	if inst:IsA("Model") and inst.Name == MONSTER_NAME then
		task.spawn(applySkin, inst)
	end
end

for _, inst in ipairs(Workspace:GetDescendants()) do
	hook(inst)
end
Workspace.DescendantAdded:Connect(hook)
