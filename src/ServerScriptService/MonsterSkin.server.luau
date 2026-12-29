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
--
-- Split model (new FBX): the mesh comes in as separate MeshParts named Body, Head, ArmL, ArmR (shoulder to
-- elbow), ForearmL, ForearmR (elbow to fingertips), LegL, LegR (hip to knee) and ShinL, ShinR (knee to toes).
-- Every one of those except Body gets its own Motor6D (named after the piece, "HeadMotor" for the head) with a
-- "Joint" attribute = the joint position in root space (taken from the part's pivot, which the Blender export
-- puts on the shoulder / elbow / neck / hip / knee), so MonsterAnimate can swing the limbs and bow the head.
-- Shin motors also get a "Tip" attribute = where the toes touch the floor (root space); MonsterAnimate plants
-- the feet there. A split model without legs (previous export) still works, the legs just stay rigid.
-- Old single-mesh import (none of those names found):
-- everything stays one rigid body with "SkinMotor" and MonsterAnimate animates the whole body instead.
-- The log line "[MonsterSkin] mode: ..." says which one is active.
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

-- pieces that move on their own joint -> motor name
local LIMB_MOTORS = {
	Head = "HeadMotor",
	ArmL = "ArmL",
	ArmR = "ArmR",
	ForearmL = "ForearmL",
	ForearmR = "ForearmR",
	LegL = "LegL",
	LegR = "LegR",
	ShinL = "ShinL",
	ShinR = "ShinR",
}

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

-- Joint position (world space) of a limb piece. The Blender export puts each piece's origin on its joint and
-- Roblox keeps that as the part pivot. If the pivot did not survive the import (it sits dead centre of a big
-- part), estimate the joint from the bounding box instead.
local function jointWorldPos(desc: BasePart, root: BasePart): (Vector3, boolean)
	local pivot = desc:GetPivot().Position
	local localP = desc.CFrame:PointToObjectSpace(pivot)
	local half = desc.Size / 2
	local inside = math.abs(localP.X) <= half.X + 0.3 and math.abs(localP.Y) <= half.Y + 0.3 and math.abs(localP.Z) <= half.Z + 0.3
	local centred = localP.Magnitude < 0.05 and desc.Size.Y > 1.5
	if inside and not centred then
		return pivot, true
	end
	local c = desc.Position
	local top = desc.Size.Y / 2
	local rot = root.CFrame.Rotation
	if desc.Name == "Head" then
		return c + rot * Vector3.new(0, -top + 0.62, 0.28), false -- 0.28 toward the body (+Z in root space)
	elseif desc.Name:sub(1, 7) == "Forearm" or desc.Name:sub(1, 4) == "Shin" then
		return c + rot * Vector3.new(0, top - 0.25, 0), false
	elseif desc.Name:sub(1, 3) == "Leg" then
		return c + rot * Vector3.new(0, top - 0.33, desc.Size.Z / 2 - 0.33), false -- hip: top back of the thigh
	end
	return c + rot * Vector3.new(0, top - 0.6, 0), false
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

	-- is this the split model? (any piece named Head / ArmL / ... present)
	local split = false
	for _, desc in ipairs(skin:GetDescendants()) do
		if desc:IsA("BasePart") and LIMB_MOTORS[desc.Name] then
			split = true
			break
		end
	end

	-- the skin is cosmetic: no collision, no touch, invisible to raycasts, weighs nothing
	local found = {}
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
			local limbMotor = split and LIMB_MOTORS[desc.Name]
			local motor = Instance.new("Motor6D")
			motor.Name = limbMotor or "SkinMotor"
			motor.Part0 = root
			motor.Part1 = desc
			motor.C0 = root.CFrame:ToObjectSpace(desc.CFrame)
			motor.C1 = CFrame.identity
			if limbMotor then
				local jointPos, fromPivot = jointWorldPos(desc, root)
				local joint = root.CFrame:PointToObjectSpace(jointPos)
				motor:SetAttribute("Joint", joint)
				if desc.Name:sub(1, 4) == "Shin" then
					-- toe contact point: the bottom of the shin piece, a bit ahead of (-Z) and inward of the knee
					local bottom = root.CFrame:PointToObjectSpace(desc.Position).Y - desc.Size.Y / 2
					local side = if joint.X >= 0 then 1 else -1
					motor:SetAttribute("Tip", Vector3.new(joint.X - side * 0.09, bottom, joint.Z - 0.32))
				end
				table.insert(found, desc.Name .. (if fromPivot then "" else "(estimated joint)"))
				if not fromPivot then
					warn("[MonsterSkin] " .. desc.Name .. ": pivot not preserved by the import, joint position estimated.")
				end
			end
			motor.Parent = desc
		end
	end
	if split then
		table.sort(found)
		print("[MonsterSkin] mode: SPLIT model, animated pieces: " .. table.concat(found, ", "))
	else
		print("[MonsterSkin] mode: SINGLE body (old import, whole-body animation only). Re-import the new Monster_Painted.fbx for arm/leg/head animation.")
	end
	skin:SetAttribute("SkinMode", if split then "Split" else "Single")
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
