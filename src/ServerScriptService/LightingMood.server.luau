-- Lethal Company 풍 시각 분위기: 어둡고, 채도 낮고, 안개 낀 베이스라인을 서버 시작 시 한 번만 설정한다.
-- 다른 스크립트(TrainLightingServer 등)는 Lighting 서비스를 건드리지 않으므로 충돌 없음.
-- 런타임에 Lighting 값을 바꾸는 스크립트를 추가한다면 이 파일의 값은 "초기값"일 뿐이다.

local Lighting = game:GetService("Lighting")

-- ===== 튜닝 상수 =====
-- LightingStyle = Realistic, PrioritizeLightingQuality = true 는 게임 스크립트가 쓸 수 없다(PluginOrOpenCloud 권한).
-- Studio 의 Lighting 속성에서 직접 설정해 장소에 저장한다. 아래 값은 Realistic 을 기준으로 맞췄다.
local BASE = {
	Brightness = 0.35,
	ClockTime = 0, -- 한밤: 태양/달 직사광 최소화
	Ambient = Color3.fromRGB(26, 29, 32),
	OutdoorAmbient = Color3.fromRGB(26, 29, 32),
	ColorShift_Top = Color3.fromRGB(0, 0, 0),
	ColorShift_Bottom = Color3.fromRGB(0, 0, 0),
	EnvironmentDiffuseScale = 0.2,
	EnvironmentSpecularScale = 0.6,
	ExposureCompensation = -0.1,
	ShadowSoftness = 0.25,
	GlobalShadows = true,
	FogColor = Color3.fromRGB(14, 16, 20),
	FogStart = 15,
	FogEnd = 180,
}

local ATMOSPHERE = {
	Density = 0.34,
	Offset = 0,
	Color = Color3.fromRGB(70, 80, 82),
	Decay = Color3.fromRGB(14, 18, 20),
	Glare = 0,
	Haze = 1.6,
}

local COLOR_CORRECTION = {
	Saturation = -0.2, -- 채도 낮춤
	Contrast = 0.08, -- 살짝 대비 강조
	Brightness = -0.01,
	TintColor = Color3.fromRGB(228, 232, 232), -- 살짝 차가운 톤
}

local BLOOM = {
	Intensity = 0.35, -- 형광관 주변만 번지게
	Size = 18,
	Threshold = 1.4,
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
