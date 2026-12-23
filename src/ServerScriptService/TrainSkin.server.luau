-- TrainSkin: puts the Blender-made train exterior/interior ("SubwayTrain_Painted") on top of the
-- part-built SubwayTrain, the same way MonsterSkin does for the monster.
--
-- Setup (once, in Studio): import assets/export/SubwayTrain_Painted.fbx with Scale Unit = Stud and put the
-- imported model in ServerStorage (NOT ReplicatedStorage: Rojo would delete it there), named
-- "SubwayTrain_Painted". If it is left in Workspace this script moves it into ServerStorage.
--
-- What it does: the old box shell, the old seats/poles and the old floor are made invisible but keep their
-- collision, so walking, the doors, CabinZone, TrainSpawn, FuelPort, lights and TrainSafeZone work exactly
-- as before. The mesh pieces Body, Interior, Glass, Undercarriage, Stripe and Lights are added as anchored,
-- non-colliding parts inside the train model, so every PivotTo of the train carries them along.
-- The mesh "Doors" piece is skipped on purpose: the old sliding door parts stay visible and keep working.
-- The mesh's door openings (Z = -6 and 14, both sides) line up with them. If the import came in turned
-- around, the script detects it from where the Doors piece sits and flips the mesh by 180 degrees.

local Workspace = game:GetService("Workspace")
local ServerStorage = game:GetService("ServerStorage")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local SKIN_NAME = "SubwayTrain_Painted"
local TRAIN_NAME = "SubwayTrain"
local FLOOR_BOTTOM_OFFSET = -0.4 -- TrainBody is 0.8 thick and centred on the primary part: its underside is 0.4 below
-- glass: the first export (SubwayTrain_LowPoly / early Painted) had the door windows as one fixed piece, which stayed
-- in the opening while the real doors slid away, so the doors looked stuck. Re-exported files only hold the cab
-- windows; set glass = nil below once you have re-imported SubwayTrain_Painted.fbx.
local SKIP_PIECES = { doors = true, glass = true }
-- Body, Interior and Undercarriage share one painted atlas (assets/export/SubwayTrain_Painted_Texture.png).
-- The FBX import often drops the embedded image, which leaves them flat grey. Upload the PNG as an Image
-- (Asset Manager > Bulk Import), copy its asset id and paste it here, e.g. "rbxassetid://1234567890".
-- Used only for those pieces when they came in with no texture of their own.
local TEXTURE_ID = ""
local TEXTURED = { body = true, interior = true, undercarriage = true }

-- Plain one-material meshes get their look here (pieces are matched by name, case-insensitive).
local LOOKS = {
	body = { Color3.fromRGB(70, 74, 80), Enum.Material.CorrodedMetal, 0 },
	interior = { Color3.fromRGB(70, 56, 50), Enum.Material.Fabric, 0 },
	glass = { Color3.fromRGB(80, 100, 112), Enum.Material.Glass, 0.45 },
	undercarriage = { Color3.fromRGB(26, 27, 30), Enum.Material.Metal, 0 },
	stripe = { Color3.fromRGB(150, 36, 36), Enum.Material.Metal, 0 },
	lights = { Color3.fromRGB(232, 240, 228), Enum.Material.Neon, 0 },
}

local function findTemplate(): Instance?
	for _, container in ipairs({ ServerStorage, ReplicatedStorage, Workspace }) do
		for _, inst in ipairs(container:GetDescendants()) do
			if
				inst.Name == SKIN_NAME
				and (inst:IsA("Model") or inst:IsA("Folder") or inst:IsA("MeshPart"))
				and not inst:FindFirstAncestor(TRAIN_NAME)
			then
				return inst
			end
		end
	end
	return nil
end

local function pieceKey(part: BasePart): string?
	local lower = string.lower(part.Name)
	for key in pairs(LOOKS) do
		if string.find(lower, key, 1, true) then
			return key
		end
	end
	if string.find(lower, "door", 1, true) then
		return "doors"
	end
	return nil
end

local function applySkin(train: Model)
	if train:GetAttribute("SkinApplied") then
		return
	end
	local primary = train.PrimaryPart or train:FindFirstChild("TrainBody")
	if not (primary and primary:IsA("BasePart")) then
		warn("[TrainSkin] no PrimaryPart/TrainBody; skin not applied.")
		return
	end
	local template = findTemplate()
	if not template then
		warn("[TrainSkin] no '" .. SKIN_NAME .. "' in ServerStorage; the part-built train look is kept.")
		return
	end
	if template:IsDescendantOf(Workspace) then
		template.Parent = ServerStorage
	end

	local pieces: { [string]: BasePart } = {}
	local others: { BasePart } = {}
	local source = if template:IsA("MeshPart") then { template } else template:GetDescendants()
	for _, inst in ipairs(source) do
		if inst:IsA("BasePart") then
			local key = pieceKey(inst)
			if key then
				pieces[key] = inst
			else
				table.insert(others, inst)
			end
		end
	end
	local body = pieces.body
	if not body then
		warn("[TrainSkin] '" .. SKIN_NAME .. "' has no piece named Body; skin not applied.")
		return
	end

	-- every piece is placed relative to the Body piece; only translation of the import is used
	local bodyBase = CFrame.new(body.Position)
	local doors = pieces.doors
	local yaw = 0
	if doors then
		-- designed layout: the Doors piece sits +4 studs towards the front (+Z) of the Body centre
		local dz = bodyBase:ToObjectSpace(doors.CFrame).Position.Z
		if dz < 0 then
			yaw = math.pi
		end
	end
	local target = primary.CFrame * CFrame.new(0, FLOOR_BOTTOM_OFFSET + body.Size.Y / 2, 0) * CFrame.Angles(0, yaw, 0)

	-- hide the old visuals; collision and lights stay
	for _, desc in ipairs(train:GetDescendants()) do
		if desc:IsA("BasePart") and desc.Name ~= "CabinZone" and desc.Name ~= "TrainSpawn" then
			local inShell = desc:FindFirstAncestor("ExteriorShell") ~= nil or desc:FindFirstAncestor("InteriorProps") ~= nil
			if inShell or desc.Name == "TrainBody" then
				desc.Transparency = 1
			end
		end
	end

	local skin = Instance.new("Model")
	skin.Name = "Skin"
	local count = 0
	local function add(part: BasePart, key: string?)
		local clone = part:Clone()
		clone.Anchored = true
		clone.CanCollide = false
		clone.CanTouch = false
		clone.CanQuery = false
		clone.CastShadow = true
		clone.CFrame = target * bodyBase:ToObjectSpace(part.CFrame)
		local look = key and LOOKS[key]
		if key and TEXTURED[key] and clone:IsA("MeshPart") then
			if TEXTURE_ID ~= "" and clone.TextureID == "" and not clone:FindFirstChildOfClass("SurfaceAppearance") then
				clone.TextureID = TEXTURE_ID
			end
			if clone.TextureID ~= "" or clone:FindFirstChildOfClass("SurfaceAppearance") then
				look = nil -- painted: keep the image's colours (Color would tint them)
				clone.Color, clone.Material = Color3.new(1, 1, 1), Enum.Material.Plastic
			end
		end
		if look then
			clone.Color, clone.Material, clone.Transparency = look[1], look[2], look[3]
			if clone:IsA("MeshPart") then
				clone.TextureID = ""
			end
		end
		clone.Parent = skin
		count += 1
	end
	for key, part in pairs(pieces) do
		if not SKIP_PIECES[key] then
			add(part, key)
		end
	end
	for _, part in ipairs(others) do
		add(part, nil)
	end

	skin.Parent = train
	train:SetAttribute("SkinApplied", true)
	print(("[TrainSkin] %d mesh pieces applied (yaw %d deg)"):format(count, math.deg(yaw)))
end

-- BuildSubwayTrain destroys and rebuilds the train at start-up (it parents the empty model first), so wait
-- until the parts exist and apply again to any train that appears later.
local function whenBuilt(train: Model)
	local deadline = os.clock() + 10
	while
		train.Parent
		and os.clock() < deadline
		and not (train:FindFirstChild("ExteriorShell") and train:FindFirstChild("InteriorProps") and train:FindFirstChild("Doors"))
	do
		task.wait(0.1)
	end
	if train.Parent then
		applySkin(train)
	end
end

Workspace.ChildAdded:Connect(function(child: Instance)
	if child.Name == TRAIN_NAME and child:IsA("Model") then
		task.spawn(whenBuilt, child)
	end
end)

local existing = Workspace:FindFirstChild(TRAIN_NAME)
if existing and existing:IsA("Model") then
	task.spawn(whenBuilt, existing)
end
