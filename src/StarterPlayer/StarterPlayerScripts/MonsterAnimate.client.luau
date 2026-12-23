-- MonsterAnimate: procedural walk animation for the BlindMonster's Blender mesh (client side only).
--
-- The mesh is one rigid piece, so there are no limbs to swing. Instead the whole body is animated:
-- a stepping bob and side-to-side rock that follow the real walking speed, a forward lean that grows
-- when it is chasing, and a slow breathing sway when it stands still. It works through the
-- Motor6D "SkinMotor" joints created by MonsterSkin (server): Motor6D.Transform is local to each
-- client and never replicated, so this costs the server nothing. The body pivots around the monster's
-- feet (Skin attribute FootOffset), not its centre.
-- Real limb animation needs a rigged mesh (armature + uploaded Animation); this is the stand-in.

local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local MONSTER_NAME = "BlindMonster"
local STRIDE_PER_STUD = 0.5 -- gait phase advance per stud walked
local MAX_SPEED_REF = 16 -- speed that counts as "full" movement
local BOB = 0.45 -- studs of vertical bounce at full movement
local ROCK = math.rad(7) -- roll at full movement
local LEAN_WALK = math.rad(8)
local LEAN_CHASE = math.rad(22)
local IDLE_SWAY = math.rad(1.8)
local IDLE_BREATH = 0.06
local SMOOTH = 8

local phase = 0
local clock = 0
local moveAmt = 0
local leanAmt = 0

RunService.RenderStepped:Connect(function(dt: number)
	clock += dt
	local monster = Workspace:FindFirstChild(MONSTER_NAME)
	local skin = monster and monster:FindFirstChild("Skin")
	local root = monster and monster:FindFirstChild("HumanoidRootPart")
	if not (monster and skin and root and root:IsA("BasePart")) then
		return
	end

	local velocity = root.AssemblyLinearVelocity
	local speed = Vector3.new(velocity.X, 0, velocity.Z).Magnitude
	local targetMove = math.clamp(speed / MAX_SPEED_REF, 0, 1)
	if speed < 0.5 then
		targetMove = 0
	end
	moveAmt += (targetMove - moveAmt) * math.min(1, dt * SMOOTH)

	local chasing = monster:GetAttribute("BrainState") == "CHASE"
	local targetLean = if moveAmt > 0.05 then (if chasing then LEAN_CHASE else LEAN_WALK) else 0
	leanAmt += (targetLean - leanAmt) * math.min(1, dt * 5)

	phase += dt * speed * STRIDE_PER_STUD

	local bob = math.abs(math.sin(phase)) * BOB * moveAmt
	local roll = math.sin(phase) * ROCK * moveAmt
	local idle = 1 - moveAmt
	bob += math.sin(clock * 1.6) * IDLE_BREATH * idle
	roll += math.sin(clock * 0.7) * IDLE_SWAY * idle
	-- the monster faces -Z; a negative X rotation tips the head toward -Z (forward)
	local pitch = -leanAmt + math.sin(clock * 1.1) * IDLE_SWAY * 0.5 * idle

	local foot = skin:GetAttribute("FootOffset")
	local pivot = CFrame.new(0, -(typeof(foot) == "number" and foot or 0), 0) -- feet, in root space
	local motion = pivot * CFrame.new(0, bob, 0) * CFrame.Angles(pitch, 0, roll) * pivot:Inverse()

	for _, desc in skin:GetDescendants() do
		if desc:IsA("Motor6D") and desc.Name == "SkinMotor" then
			-- part CFrame in root space = motion * C0  =>  Transform = C0^-1 * motion * C0
			desc.Transform = desc.C0:Inverse() * motion * desc.C0
		end
	end
end)
