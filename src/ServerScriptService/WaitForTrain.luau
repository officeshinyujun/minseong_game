-- WaitForTrain: returns the SubwayTrain that BuildSubwayTrain has finished building.
--
-- The place file also stores an old SubwayTrain; BuildSubwayTrain destroys it and builds a new one at
-- start-up. A script that did Workspace:WaitForChild("SubwayTrain") could win that race and keep a handle
-- to the destroyed train (doors that never move, lights that never switch). The new train carries the
-- attribute BuildComplete = true, set as the last step of BuildSubwayTrain. If that never appears
-- (BuildSubwayTrain disabled) the first train found is used after TIMEOUT seconds.

local Workspace = game:GetService("Workspace")

local TIMEOUT = 8

return function(): Model
	local deadline = os.clock() + TIMEOUT
	while true do
		local train = Workspace:FindFirstChild("SubwayTrain")
		if train and train:IsA("Model") then
			if train:GetAttribute("BuildComplete") == true or os.clock() > deadline then
				return train
			end
		end
		task.wait(0.1)
	end
end
