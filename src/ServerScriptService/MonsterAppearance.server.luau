-- MonsterAppearance: dark look + drifting black ash for the monster ("BlindMonster" or "Monster").
--
-- * Untextured parts (the current blocky placeholder) become pure black: Color 0,0,0,
--   SmoothPlastic, decals/clothing hidden.
-- * Textured parts (MeshPart with a TextureID or a SurfaceAppearance, or a SpecialMesh with a
--   TextureId) keep their colour/material/texture untouched; they only get the ash emitters.
-- * Works on whatever parts exist, so a custom MeshPart monster needs no code change.
-- * Idempotent: emitters are found by name and updated, never duplicated. Re-applies when parts
--   are added to the model later.

local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")

local MONSTER_NAMES = { BlindMonster = true, Monster = true }
local BODY_COLOR = Color3.new(0, 0, 0)
local BODY_MATERIAL = Enum.Material.SmoothPlastic
local PARTICLE_TEXTURE = "rbxasset://textures/particles/smoke_main.dds"
local REAPPLY_DELAY = 0.2

-- Main ash: spread over every body part, rate shared by part volume.
local ASH_NAME = "MonsterAsh"
local ASH_TOTAL_RATE = 32
local ASH_MIN_PART_VOLUME = 0.3
local ASH_MAX_TRANSPARENCY = 0.9 -- parts at least this transparent (e.g. HumanoidRootPart) get no ash
local ASH_LIFETIME = NumberRange.new(2, 3)
local ASH_SPEED = NumberRange.new(0.2, 0.8)
local ASH_RISE = 0.6 -- upward acceleration: slow drift
local ASH_SIZE = NumberSequence.new(0.4, 1.2)
local ASH_TRANSPARENCY = NumberSequence.new(0.3, 1)

-- Sparser, finer motes near head and hands (R15 and R6 names).
local DETAIL_NAME = "MonsterAshDetail"
local DETAIL_PARTS = { "Head", "LeftHand", "RightHand", "Left Arm", "Right Arm" }
local DETAIL_RATE = 6
local DETAIL_LIFETIME = NumberRange.new(1.5, 2.5)
local DETAIL_SIZE = NumberSequence.new(0.2, 0.6)

local hooked: { [Model]: { RBXScriptConnection } } = {}

local function isTextured(part: BasePart): boolean
	if part:FindFirstChildOfClass("SurfaceAppearance") then
		return true
	end
	if part:IsA("MeshPart") and part.TextureID ~= "" then
		return true
	end
	local mesh = part:FindFirstChildOfClass("SpecialMesh")
	return mesh ~= nil and mesh.TextureId ~= ""
end

local function darken(inst: Instance)
	if inst:IsA("BasePart") then
		if not isTextured(inst) then
			inst.Color = BODY_COLOR
			inst.Material = BODY_MATERIAL
			inst.Reflectance = 0
		end
	elseif inst:IsA("Decal") then -- also covers Texture; e.g. the placeholder's face
		local parent = inst.Parent
		if parent and parent:IsA("BasePart") and not isTextured(parent) then
			inst.Transparency = 1
		end
	elseif inst:IsA("Clothing") or inst:IsA("ShirtGraphic") then
		inst:Destroy()
	elseif inst:IsA("BodyColors") then
		inst.HeadColor3, inst.TorsoColor3 = BODY_COLOR, BODY_COLOR
		inst.LeftArmColor3, inst.RightArmColor3 = BODY_COLOR, BODY_COLOR
		inst.LeftLegColor3, inst.RightLegColor3 = BODY_COLOR, BODY_COLOR
	elseif inst:IsA("Humanoid") then
		inst.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
		inst.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOff
	end
end

local function ensureEmitter(part: BasePart, name: string): ParticleEmitter
	local emitter = part:FindFirstChild(name)
	if not (emitter and emitter:IsA("ParticleEmitter")) then
		emitter = Instance.new("ParticleEmitter")
		emitter.Name = name
		emitter.Parent = part
	end
	emitter.Texture = PARTICLE_TEXTURE
	emitter.Color = ColorSequence.new(BODY_COLOR)
	emitter.LightEmission = 0
	emitter.LightInfluence = 0
	emitter.Shape = Enum.ParticleEmitterShape.Box
	emitter.ShapeStyle = Enum.ParticleEmitterShapeStyle.Volume
	emitter.ShapeInOut = Enum.ParticleEmitterShapeInOut.Outward
	emitter.SpreadAngle = Vector2.new(180, 180)
	emitter.Speed = ASH_SPEED
	emitter.Acceleration = Vector3.new(0, ASH_RISE, 0)
	emitter.Drag = 0.5
	emitter.Rotation = NumberRange.new(0, 360)
	emitter.RotSpeed = NumberRange.new(-30, 30)
	emitter.Transparency = ASH_TRANSPARENCY
	emitter.LockedToPart = false
	emitter.Enabled = true
	return emitter
end

local function apply(model: Model)
	local bodyParts, totalVolume = {}, 0
	for _, inst in model:GetDescendants() do
		darken(inst)
		if inst:IsA("BasePart") and inst.Transparency < ASH_MAX_TRANSPARENCY then
			local volume = inst.Size.X * inst.Size.Y * inst.Size.Z
			if volume >= ASH_MIN_PART_VOLUME then
				table.insert(bodyParts, { part = inst, volume = volume })
				totalVolume += volume
			end
		end
	end
	for _, entry in bodyParts do
		local emitter = ensureEmitter(entry.part, ASH_NAME)
		emitter.Rate = math.max(1, ASH_TOTAL_RATE * entry.volume / totalVolume)
		emitter.Lifetime = ASH_LIFETIME
		emitter.Size = ASH_SIZE
	end
	for _, name in DETAIL_PARTS do
		local part = model:FindFirstChild(name, true)
		if part and part:IsA("BasePart") and part.Transparency < ASH_MAX_TRANSPARENCY then
			local emitter = ensureEmitter(part, DETAIL_NAME)
			emitter.Rate = DETAIL_RATE
			emitter.Lifetime = DETAIL_LIFETIME
			emitter.Size = DETAIL_SIZE
		end
	end
end

local function unhook(model: Model)
	local conns = hooked[model]
	if conns then
		for _, conn in conns do
			conn:Disconnect()
		end
		hooked[model] = nil
	end
end

local function hook(inst: Instance)
	if not (inst:IsA("Model") and MONSTER_NAMES[inst.Name]) or hooked[inst] then
		return
	end
	if Players:GetPlayerFromCharacter(inst) then
		return -- a player whose name happens to be "Monster"
	end
	local model = inst :: Model
	local pending = false
	local function schedule()
		if pending then
			return
		end
		pending = true
		task.delay(REAPPLY_DELAY, function()
			pending = false
			if hooked[model] then
				apply(model)
			end
		end)
	end
	hooked[model] = {
		model.DescendantAdded:Connect(function(desc)
			if not desc:IsA("ParticleEmitter") then -- our own emitters must not retrigger
				schedule()
			end
		end),
		model.AncestryChanged:Connect(function()
			if not model:IsDescendantOf(Workspace) then
				unhook(model)
			end
		end),
	}
	schedule()
end

for _, inst in Workspace:GetDescendants() do
	hook(inst)
end
Workspace.DescendantAdded:Connect(function(inst)
	if inst:IsA("Model") and MONSTER_NAMES[inst.Name] then
		task.defer(hook, inst)
	end
end)
