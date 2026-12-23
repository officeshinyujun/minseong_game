-- Lethal Company 풍 시각 분위기: 어둡고, 채도 낮고, 안개 낀 베이스라인을 서버 시작 시 한 번만 설정한다.
-- 다른 스크립트(TrainLightingServer 등)는 Lighting 서비스를 건드리지 않으므로 충돌 없음.
-- 런타임에 Lighting 값을 바꾸는 스크립트를 추가한다면 이 파일의 값은 "초기값"일 뿐이다.

local Lighting = game:GetService("Lighting")

-- ===== 튜닝 상수 =====
local BASE = {
	Brightness = 0.35,
	ClockTime = 0, -- 한밤: 태양/달 직사광 최소화
	Ambient = Color3.fromRGB(22, 25, 31),
	OutdoorAmbient = Color3.fromRGB(26, 30, 38),
	ColorShift_Top = Color3.fromRGB(0, 0, 0),
	ColorShift_Bottom = Color3.fromRGB(0, 0, 0),
	EnvironmentDiffuseScale = 0.15,
	EnvironmentSpecularScale = 0.15,
	ExposureCompensation = -0.35,
	GlobalShadows = true,
	FogColor = Color3.fromRGB(14, 16, 20),
	FogStart = 15,
	FogEnd = 180,
}

local ATMOSPHERE = {
	Density = 0.42,
	Offset = 0,
	Color = Color3.fromRGB(58, 64, 74),
	Decay = Color3.fromRGB(10, 12, 16),
	Glare = 0,
	Haze = 2.2,
}

local COLOR_CORRECTION = {
	Saturation = -0.38, -- 채도 낮춤
	Contrast = 0.14, -- 살짝 대비 강조
	Brightness = -0.04,
	TintColor = Color3.fromRGB(205, 220, 235), -- 차가운 푸른 회색 톤
}

local BLOOM = {
	Intensity = 0.15, -- 아주 약하게
	Size = 16,
	Threshold = 1.9,
}

-- ===== 헬퍼 =====
local function applyProperties(instance: Instance, props: { [string]: any })
	for name, value in pairs(props) do
		local ok, err = pcall(function()
			(instance :: any)[name] = value
		end)
		if not ok then
			warn(("[LightingMood] %s.%s 설정 실패: %s"):format(instance.ClassName, name, tostring(err)))
		end
	end
end

local function getOrCreate(className: string, name: string): Instance
	local existing = Lighting:FindFirstChild(name)
	if existing and existing.ClassName == className then
		return existing
	end
	local created = Instance.new(className)
	created.Name = name
	created.Parent = Lighting
	return created
end

-- ===== 적용 =====
applyProperties(Lighting, BASE)

-- Atmosphere는 하나만 유효하므로, 이미 존재하는 것이 있으면 그것을 재사용한다.
local atmosphere = Lighting:FindFirstChildOfClass("Atmosphere") or getOrCreate("Atmosphere", "MoodAtmosphere")
applyProperties(atmosphere, ATMOSPHERE)

applyProperties(getOrCreate("ColorCorrectionEffect", "MoodColorCorrection"), COLOR_CORRECTION)
applyProperties(getOrCreate("BloomEffect", "MoodBloom"), BLOOM)
