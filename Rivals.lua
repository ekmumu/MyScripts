-- MUMU PRO V64 - 穩定性加強版（以已成功顯示 UI 的 V63 診斷版為基礎）
-- 強化：安全 Drawing 建立、RenderStepped 錯誤隔離、FireWeapon 解鎖保護、卸載清理。
-- 不安裝全域 Hook；Silent Aim / 靜默命中點重導向維持停用。
-- 注意：Silent Aim 與依賴靜默目標的 Rage Auto Click 在本診斷版停用。
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UIS = game:GetService("UserInputService")
local VIM = game:GetService("VirtualInputManager")
local TweenService = game:GetService("TweenService")
local Camera = workspace.CurrentCamera
local LocalPlayer = Players.LocalPlayer

-- 診斷版：不安裝 __namecall / __index 全域 Hook。
-- 請先完全關閉 Roblox 與執行器，再重新開啟後測試。

local v2new, v3new = Vector2.new, Vector3.new
local math_clamp, math_abs, math_huge = math.clamp, math.abs, math.huge
local CFrame_new = CFrame.new

-- 清理舊連線與繪圖
local function safeDisconnect(conn)
	if conn then
		pcall(function() conn:Disconnect() end)
	end
end

local function disconnectList(list)
	if type(list) ~= "table" then return end
	for _, conn in ipairs(list) do
		safeDisconnect(conn)
	end
end

-- 清除先前版本留下的全域事件連線，避免重複監聽。
disconnectList(_G.MUMU_CONNECTIONS)
_G.MUMU_CONNECTIONS = {}

local function trackConnection(signal, callback)
	local conn = signal:Connect(callback)
	table.insert(_G.MUMU_CONNECTIONS, conn)
	return conn
end

safeDisconnect(_G.MUMU_CONN)
safeDisconnect(_G.MUMU_DT_CONN)
safeDisconnect(_G.MUMU_NOCLIP)
safeDisconnect(_G.MUMU_NOCLIP_ADDED)
safeDisconnect(_G.MUMU_NOCLIP_CHAR)

-- 僅還原本改進版曾記錄過的碰撞狀態，不再一律強制設為 true。
if type(_G.MUMU_NOCLIP_ORIGINAL) == "table" then
	for part, originalValue in pairs(_G.MUMU_NOCLIP_ORIGINAL) do
		if part and part.Parent then
			pcall(function() part.CanCollide = originalValue end)
		end
	end
end
_G.MUMU_NOCLIP_ORIGINAL = setmetatable({}, { __mode = "k" })

trackConnection(workspace:GetPropertyChangedSignal("CurrentCamera"), function()
	Camera = workspace.CurrentCamera or Camera
end)

local function safeRemoveDrawing(object)
	if object then
		pcall(function() object:Remove() end)
	end
end

local function removePlayerDrawing(d)
	if not d then return end
	safeRemoveDrawing(d.Box)
	safeRemoveDrawing(d.HealthBg)
	safeRemoveDrawing(d.HealthBar)
	safeRemoveDrawing(d.NameTag)
end

if _G.MUMU_DRAWINGS then
	for _, d in pairs(_G.MUMU_DRAWINGS) do
		removePlayerDrawing(d)
	end
end
safeRemoveDrawing(_G.MUMU_FOV_CIRCLE)

_G.MUMU_DRAWINGS = {}
_G.CurrentDT = 1 / 60
_G.MUMU_DT_CONN = trackConnection(RunService.RenderStepped, function(dt)
	_G.CurrentDT = math_clamp(dt or (1 / 60), 1 / 240, 0.1)
end)

local DrawingOK = (typeof(Drawing) == "table" or typeof(Drawing) == "userdata") and (Drawing.new ~= nil)
local function safeDrawingNew(kind)
	if not DrawingOK then return nil end
	local ok, object = pcall(function() return Drawing.new(kind) end)
	if ok then return object end
	return nil
end

local function createPlayerDrawing()
	local box = safeDrawingNew("Square")
	local healthBg = safeDrawingNew("Line")
	local healthBar = safeDrawingNew("Line")
	if not box or not healthBg or not healthBar then
		safeRemoveDrawing(box)
		safeRemoveDrawing(healthBg)
		safeRemoveDrawing(healthBar)
		return nil
	end
	local nameTag = safeDrawingNew("Text")
	pcall(function() box.Thickness = 1.5; box.Filled = false end)
	pcall(function() healthBg.Color = Color3.fromRGB(0, 0, 0); healthBg.Thickness = 4 end)
	pcall(function() healthBar.Thickness = 2 end)
	if nameTag then
		pcall(function() nameTag.Size = 13; nameTag.Center = true; nameTag.Outline = true end)
	end
	return { Box = box, HealthBg = healthBg, HealthBar = healthBar, NameTag = nameTag }
end

if DrawingOK then
	_G.MUMU_FOV_CIRCLE = safeDrawingNew("Circle")
	if _G.MUMU_FOV_CIRCLE then
		pcall(function()
			_G.MUMU_FOV_CIRCLE.Color = Color3.fromRGB(108, 152, 255)
			_G.MUMU_FOV_CIRCLE.Thickness = 1.4
			_G.MUMU_FOV_CIRCLE.Filled = false
			_G.MUMU_FOV_CIRCLE.Transparency = 0.65
			_G.MUMU_FOV_CIRCLE.Visible = false
		end)
	end
end
local DrawingFailedPlayers = {}

local Whitelisted = {}
local Settings = {
	-- 開場只啟用 ESP 及其顯示子選項；隊友 ESP 也預設顯示。
	ESP = true, TeamESP = true, ConstantBox = false, HealthBar = true, NameESP = true,
	-- 其他功能開場全部關閉。
	Aimbot = false, WallCheck = false, TriggerBot = false, TriggerDelay = 0.04,
	AimbotSens = 1.0, FOV = 220, StickyAim = false, ShowFOV = false,
	SilentAim = false, SilentStickTime = 0.09, SilentHitPart = "Head",
	RageAutoClick = false, UseDynamicPred = false, BulletSpeed = 3500,
	RageSnap = false, HoldSnap = false, SnapStrength = 0.85, SnapFOV = 350,
	TeamCheck = true, TeamMode = "Auto",
	Fly = false, FlySpeed = 100, Noclip = false, InfJump = false, SpeedHack = false, WalkSpeed = 100,
	PingComp = 0.05, StaticPred = 0.12, MaxDistance = 600
}
local IntegerKeys = { FOV = true, BulletSpeed = true, FlySpeed = true, WalkSpeed = true, SnapFOV = true }

local CurrentStickyTarget = nil
local CurrentStickyPlayer = nil
local StickyGraceUntil = 0

local LockedSilentTarget = nil
local LockedSilentPlayer = nil
local SilentLockUntil = 0

_G.SilentTarget = nil
_G.SilentTargetPos = nil

local MUMU_RaycastParams = RaycastParams.new()
MUMU_RaycastParams.FilterType = Enum.RaycastFilterType.Exclude
MUMU_RaycastParams.IgnoreWater = true

local VelocityCache = {}
local VisCache = {}
local function isNaN(n)
	return n ~= n
end

local function GetSmoothedVelocity(player, hrp)
	local now = os.clock()
	local pos = hrp.Position
	local prev = VelocityCache[player]
	VelocityCache[player] = { pos = pos, t = now }
	if not prev then return hrp.AssemblyLinearVelocity or hrp.Velocity or v3new() end
	local dt = now - prev.t
	if dt <= 1e-4 or dt > 0.25 then return hrp.AssemblyLinearVelocity or hrp.Velocity or v3new() end
	local calcVel = (pos - prev.pos) / dt
	if calcVel.Magnitude > 500 then return hrp.AssemblyLinearVelocity or hrp.Velocity or v3new() end
	return calcVel
end

local function rememberAndDisableCollision(part)
	if not part:IsA("BasePart") then return end
	local saved = _G.MUMU_NOCLIP_ORIGINAL
	if saved[part] == nil then
		saved[part] = part.CanCollide
	end
	part.CanCollide = false
end

local function restoreNoclipCollision()
	for part, originalValue in pairs(_G.MUMU_NOCLIP_ORIGINAL) do
		if part and part.Parent then
			pcall(function() part.CanCollide = originalValue end)
		end
		_G.MUMU_NOCLIP_ORIGINAL[part] = nil
	end
end

local function ToggleNoclip(state)
	safeDisconnect(_G.MUMU_NOCLIP)
	safeDisconnect(_G.MUMU_NOCLIP_ADDED)
	safeDisconnect(_G.MUMU_NOCLIP_CHAR)
	_G.MUMU_NOCLIP = nil
	_G.MUMU_NOCLIP_ADDED = nil
	_G.MUMU_NOCLIP_CHAR = nil

	if not state then
		restoreNoclipCollision()
		return
	end

	local function attachToCharacter(char)
		if not char or not Settings.Noclip then return end
		for _, part in ipairs(char:GetDescendants()) do
			rememberAndDisableCollision(part)
		end
		safeDisconnect(_G.MUMU_NOCLIP_ADDED)
		_G.MUMU_NOCLIP_ADDED = char.DescendantAdded:Connect(rememberAndDisableCollision)
	end

	attachToCharacter(LocalPlayer.Character)
	_G.MUMU_NOCLIP_CHAR = LocalPlayer.CharacterAdded:Connect(function(char)
		task.defer(function()
			if Settings.Noclip and LocalPlayer.Character == char then
				attachToCharacter(char)
			end
		end)
	end)
end

local function GetPlayerTeamTag(p)
	local mode = Settings.TeamMode
	if (mode == "Auto" or mode == "Team") and p.Team then
		return "T:" .. tostring(p.Team.Name)
	end
	if (mode == "Auto" or mode == "Color") and not p.Neutral and p.TeamColor then
		return "C:" .. tostring(p.TeamColor.Name)
	end
	if mode == "Auto" or mode == "Attr" then
		local attr = p:GetAttribute("Team") or p:GetAttribute("TeamId") or p:GetAttribute("Faction")
		if attr ~= nil then return "A:" .. tostring(attr) end
		local lpData = p:FindFirstChild("ClientData")
		local teamVal = lpData and lpData:FindFirstChild("Team")
		if teamVal and teamVal:IsA("ValueBase") then return "D:" .. tostring(teamVal.Value) end
	end
	return nil
end

local function IsTeammate(p)
	if p == LocalPlayer or Whitelisted[p.UserId] then return true end
	if not Settings.TeamCheck then return false end
	if LocalPlayer.Team and p.Team then return LocalPlayer.Team == p.Team end
	if not LocalPlayer.Neutral and not p.Neutral and LocalPlayer.TeamColor and p.TeamColor then
		if LocalPlayer.TeamColor == p.TeamColor then return true end
	end
	local lpTag = GetPlayerTeamTag(LocalPlayer)
	local pTag = GetPlayerTeamTag(p)
	if lpTag and pTag and lpTag == pTag then return true end
	return false
end

local function GetHealth(c)
	if not c then return 0, 100 end
	local hp, mx = 0, 100
	local hum = c:FindFirstChildOfClass("Humanoid") or c:FindFirstChild("Humanoid")
	if hum then hp = tonumber(hum.Health) or 0; mx = tonumber(hum.MaxHealth) or 100 end
	local chp = c:FindFirstChild("Health") or c:FindFirstChild("HP")
	if chp and (chp:IsA("NumberValue") or chp:IsA("IntValue")) then hp = tonumber(chp.Value) or hp end
	local cmx = c:FindFirstChild("MaxHealth") or c:FindFirstChild("MaxHP")
	if cmx and (cmx:IsA("NumberValue") or cmx:IsA("IntValue")) then mx = tonumber(cmx.Value) or mx end
	if mx <= 0 or isNaN(mx) then mx = 100 end
	if isNaN(hp) or hp < 0 then hp = 0 end
	return math_clamp(hp, 0, mx), mx
end

local function GetAimPart(char)
	if not char then return nil end
	return char:FindFirstChild(Settings.SilentHitPart) or char:FindFirstChild("Head") or char:FindFirstChild("HumanoidRootPart")
end

local function GetPred(player, tChar)
	if not tChar then return nil end
	local aimPart = GetAimPart(tChar)
	local hrp = tChar:FindFirstChild("HumanoidRootPart")
	if not aimPart or not hrp then return nil end

	local hp = aimPart.Position
	local vel = player and GetSmoothedVelocity(player, hrp) or (hrp.AssemblyLinearVelocity or v3new())
	local safeVel = v3new(vel.X, vel.Y * 0.25, vel.Z)
	local dist = (hp - Camera.CFrame.Position).Magnitude

	local pred
	if Settings.UseDynamicPred then
		local t = (dist / math.max(Settings.BulletSpeed, 1)) + Settings.PingComp + _G.CurrentDT
		pred = hp + (safeVel * math_clamp(t, 0, 0.45))
	else
		pred = hp + (safeVel * Settings.StaticPred)
	end
	local offset = pred - hp
	if offset.Magnitude > 30 then
		pred = hp + offset.Unit * 30
	end
	return pred
end

local function IsVisible(targetPos, targetChar)
	if not Settings.WallCheck then return true end
	local char = LocalPlayer.Character
	if not char then return true end
	local filter = { char, Camera }
	if targetChar then table.insert(filter, targetChar) end
	MUMU_RaycastParams.FilterDescendantsInstances = filter
	local origin = Camera.CFrame.Position
	local dir = targetPos - origin
	if dir.Magnitude <= 1e-3 then return true end
	return workspace:Raycast(origin, dir, MUMU_RaycastParams) == nil
end

local function FindBestSnapTarget(myPos, screenCenter)
	local bestChar, bestPlayer, bestScore = nil, nil, math_huge
	for _, p in ipairs(Players:GetPlayers()) do
		if p ~= LocalPlayer then
			local char = p.Character
			local part = GetAimPart(char)
			local hp = GetHealth(char)
			if char and part and hp > 0 and not IsTeammate(p) then
				local dist3D = (part.Position - myPos).Magnitude
				if dist3D <= Settings.MaxDistance and IsVisible(part.Position, char) then
					local sp, onScreen = Camera:WorldToViewportPoint(part.Position)
					if onScreen then
						local d2D = (v2new(sp.X, sp.Y) - screenCenter).Magnitude
						if d2D <= Settings.SnapFOV then
							local score = d2D + (dist3D * 0.15)
							if score < bestScore then
								bestScore = score; bestChar = char; bestPlayer = p
							end
						end
					end
				end
			end
		end
	end
	return bestPlayer, bestChar
end

-- ===== UI 父容器：安全取得，避免 gethui 在部分環境中呼叫失敗 =====
local function ResolveGuiParent()
    -- 某些執行環境提供 gethui，但其內部實作可能失效；用 pcall 隔離。
    local gethuiFn = gethui
    if type(gethuiFn) == "function" then
        local ok, gui = pcall(gethuiFn)
        if ok and typeof(gui) == "Instance" then
            return gui
        end
        warn("MUMU PRO：gethui 無法使用，改用 PlayerGui。")
    end

    -- PlayerGui 是 Roblox 玩家介面的標準容器。
    local ok, playerGui = pcall(function()
        return LocalPlayer:WaitForChild("PlayerGui", 5)
    end)
    if ok and playerGui and typeof(playerGui) == "Instance" then
        return playerGui
    end

    -- 最後才嘗試 CoreGui；若權限不允許，讓錯誤訊息指出初始化階段。
    local coreOk, coreGui = pcall(function()
        return game:GetService("CoreGui")
    end)
    if coreOk and coreGui and typeof(coreGui) == "Instance" then
        return coreGui
    end

    error("MUMU PRO：找不到可用的 UI 容器（gethui、PlayerGui、CoreGui 均不可用）。")
end

-- ===== 升級版 UI 生成 =====
local SafeGui = ResolveGuiParent()
local oldGui = SafeGui:FindFirstChild("MUMU_UI")
if oldGui then
    pcall(function() oldGui:Destroy() end)
end

local Theme = {
	Bg = Color3.fromRGB(11, 14, 22),
	Panel = Color3.fromRGB(17, 21, 33),
	Card = Color3.fromRGB(24, 29, 45),
	CardHover = Color3.fromRGB(30, 36, 56),
	Stroke = Color3.fromRGB(48, 58, 86),
	Accent = Color3.fromRGB(108, 152, 255),
	Accent2 = Color3.fromRGB(154, 118, 255),
	AccentSoft = Color3.fromRGB(38, 52, 92),
	Text = Color3.fromRGB(242, 246, 255),
	Muted = Color3.fromRGB(142, 154, 186),
	Good = Color3.fromRGB(72, 224, 142),
	GoodBg = Color3.fromRGB(20, 48, 40),
	WarnBg = Color3.fromRGB(52, 36, 22),
	Warn = Color3.fromRGB(255, 196, 86),
}

local SG = Instance.new("ScreenGui")
SG.Name = "MUMU_UI"
SG.ResetOnSpawn = false
SG.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
SG.Parent = SafeGui

local Main = Instance.new("Frame")
Main.Size = UDim2.fromOffset(680, 470)
Main.Position = UDim2.fromScale(0.5, 0.5)
Main.AnchorPoint = v2new(0.5, 0.5)
Main.BackgroundColor3 = Theme.Bg
Main.ClipsDescendants = true
Main.Parent = SG
Instance.new("UICorner", Main).CornerRadius = UDim.new(0, 14)

local mainStroke = Instance.new("UIStroke", Main)
mainStroke.Color = Theme.Stroke
mainStroke.Thickness = 1.2
mainStroke.Transparency = 0.15

local TopAccent = Instance.new("Frame")
TopAccent.Size = UDim2.new(1, 0, 0, 3)
TopAccent.BorderSizePixel = 0
TopAccent.ZIndex = 4
TopAccent.Parent = Main
local topGrad = Instance.new("UIGradient", TopAccent)
topGrad.Color = ColorSequence.new({
	ColorSequenceKeypoint.new(0, Theme.Accent),
	ColorSequenceKeypoint.new(0.5, Theme.Accent2),
	ColorSequenceKeypoint.new(1, Color3.fromRGB(72, 224, 142)),
})

local Topbar = Instance.new("Frame")
Topbar.Size = UDim2.new(1, 0, 0, 56)
Topbar.BackgroundColor3 = Theme.Panel
Topbar.BorderSizePixel = 0
Topbar.Parent = Main

local topLine = Instance.new("Frame")
topLine.Size = UDim2.new(1, 0, 0, 1)
topLine.Position = UDim2.new(0, 0, 1, -1)
topLine.BackgroundColor3 = Theme.Stroke
topLine.BackgroundTransparency = 0.45
topLine.BorderSizePixel = 0
topLine.Parent = Topbar

local Title = Instance.new("TextLabel")
Title.Size = UDim2.new(0, 110, 1, 0)
Title.Position = UDim2.new(0, 18, 0, 0)
Title.Text = "MUMU PRO"
Title.TextColor3 = Theme.Text
Title.Font = Enum.Font.GothamBlack
Title.TextSize = 18
Title.BackgroundTransparency = 1
Title.TextXAlignment = Enum.TextXAlignment.Left
Title.Parent = Topbar

local VerPill = Instance.new("TextLabel")
VerPill.Size = UDim2.fromOffset(46, 20)
VerPill.Position = UDim2.new(0, 126, 0.5, -10)
VerPill.Text = "V64"
VerPill.TextColor3 = Theme.Accent
VerPill.Font = Enum.Font.GothamBold
VerPill.TextSize = 11
VerPill.BackgroundColor3 = Theme.AccentSoft
VerPill.Parent = Topbar
Instance.new("UICorner", VerPill).CornerRadius = UDim.new(1, 0)

local StatusBadge = Instance.new("TextLabel")
StatusBadge.Size = UDim2.fromOffset(146, 26)
StatusBadge.Position = UDim2.new(0, 184, 0.5, -13)
StatusBadge.Text = "HOLD SNAP: ON"
StatusBadge.TextColor3 = Theme.Good
StatusBadge.Font = Enum.Font.GothamBold
StatusBadge.TextSize = 11
StatusBadge.BackgroundColor3 = Theme.GoodBg
StatusBadge.Parent = Topbar
Instance.new("UICorner", StatusBadge).CornerRadius = UDim.new(1, 0)
local badgeStroke = Instance.new("UIStroke", StatusBadge)
badgeStroke.Color = Theme.Good
badgeStroke.Transparency = 0.65
badgeStroke.Thickness = 1

local function refreshBadge()
	if Settings.HoldSnap then
		StatusBadge.Text = "HOLD SNAP: ON"
		StatusBadge.TextColor3 = Theme.Good
		StatusBadge.BackgroundColor3 = Theme.GoodBg
		badgeStroke.Color = Theme.Good
	elseif Settings.SilentAim then
		StatusBadge.Text = "SILENT AIM: ON"
		StatusBadge.TextColor3 = Theme.Accent
		StatusBadge.BackgroundColor3 = Theme.AccentSoft
		badgeStroke.Color = Theme.Accent
	elseif Settings.TeamCheck then
		StatusBadge.Text = "TEAM CHECK: ON"
		StatusBadge.TextColor3 = Theme.Warn
		StatusBadge.BackgroundColor3 = Theme.WarnBg
		badgeStroke.Color = Theme.Warn
	else
		StatusBadge.Text = "FFA MODE"
		StatusBadge.TextColor3 = Theme.Muted
		StatusBadge.BackgroundColor3 = Theme.Card
		badgeStroke.Color = Theme.Stroke
	end
end

local MinBtn = Instance.new("TextButton")
MinBtn.Size = UDim2.fromOffset(34, 34)
MinBtn.Position = UDim2.new(1, -48, 0.5, -17)
MinBtn.Text = "—"
MinBtn.TextColor3 = Theme.Text
MinBtn.Font = Enum.Font.GothamBold
MinBtn.TextSize = 16
MinBtn.BackgroundColor3 = Theme.Card
MinBtn.Parent = Topbar
Instance.new("UICorner", MinBtn).CornerRadius = UDim.new(0, 9)
local minStroke = Instance.new("UIStroke", MinBtn)
minStroke.Color = Theme.Stroke
minStroke.Transparency = 0.35

local UnloadBtn = Instance.new("TextButton")
UnloadBtn.Size = UDim2.fromOffset(34, 34)
UnloadBtn.Position = UDim2.new(1, -90, 0.5, -17)
UnloadBtn.Text = "×"
UnloadBtn.TextColor3 = Color3.fromRGB(255, 130, 130)
UnloadBtn.Font = Enum.Font.GothamBold
UnloadBtn.TextSize = 20
UnloadBtn.BackgroundColor3 = Theme.Card
UnloadBtn.Parent = Topbar
Instance.new("UICorner", UnloadBtn).CornerRadius = UDim.new(0, 9)

local Body = Instance.new("Frame")
Body.Size = UDim2.new(1, 0, 1, -56)
Body.Position = UDim2.new(0, 0, 0, 56)
Body.BackgroundTransparency = 1
Body.Parent = Main

local Sidebar = Instance.new("Frame")
Sidebar.Size = UDim2.new(0, 178, 1, -24)
Sidebar.Position = UDim2.new(0, 12, 0, 12)
Sidebar.BackgroundColor3 = Theme.Panel
Sidebar.Parent = Body
Instance.new("UICorner", Sidebar).CornerRadius = UDim.new(0, 12)
local sideStroke = Instance.new("UIStroke", Sidebar)
sideStroke.Color = Theme.Stroke
sideStroke.Transparency = 0.45

local sideLayout = Instance.new("UIListLayout", Sidebar)
sideLayout.Padding = UDim.new(0, 6)
local sidePad = Instance.new("UIPadding", Sidebar)
sidePad.PaddingTop = UDim.new(0, 10)
sidePad.PaddingLeft = UDim.new(0, 8)
sidePad.PaddingRight = UDim.new(0, 8)

local ContentArea = Instance.new("Frame")
ContentArea.Size = UDim2.new(1, -214, 1, -24)
ContentArea.Position = UDim2.new(0, 202, 0, 12)
ContentArea.BackgroundTransparency = 1
ContentArea.Parent = Body

local Toast = Instance.new("TextLabel")
Toast.Size = UDim2.fromOffset(220, 32)
Toast.Position = UDim2.new(1, -234, 1, -46)
Toast.BackgroundColor3 = Theme.Panel
Toast.TextColor3 = Theme.Text
Toast.Font = Enum.Font.GothamMedium
Toast.TextSize = 12
Toast.TextTransparency = 1
Toast.BackgroundTransparency = 1
Toast.ZIndex = 10
Toast.Parent = SG
Instance.new("UICorner", Toast).CornerRadius = UDim.new(0, 8)
local toastStroke = Instance.new("UIStroke", Toast)
toastStroke.Color = Theme.Accent
toastStroke.Transparency = 1

local toastToken = 0
local function showToast(msg)
	toastToken += 1
	local cur = toastToken
	Toast.Text = msg
	TweenService:Create(Toast, TweenInfo.new(0.18), { BackgroundTransparency = 0.1, TextTransparency = 0 }):Play()
	TweenService:Create(toastStroke, TweenInfo.new(0.18), { Transparency = 0.35 }):Play()
	task.delay(1.5, function()
		if toastToken == cur then
			TweenService:Create(Toast, TweenInfo.new(0.25), { BackgroundTransparency = 1, TextTransparency = 1 }):Play()
			TweenService:Create(toastStroke, TweenInfo.new(0.25), { Transparency = 1 }):Play()
		end
	end)
end

local Tabs = {}
local function CreateTab(name, isFirst)
	local btn = Instance.new("TextButton")
	btn.Size = UDim2.new(1, 0, 0, 42)
	btn.Text = "    " .. name
	btn.Font = isFirst and Enum.Font.GothamBold or Enum.Font.GothamMedium
	btn.TextSize = 13
	btn.TextXAlignment = Enum.TextXAlignment.Left
	btn.BackgroundColor3 = isFirst and Theme.AccentSoft or Theme.Panel
	btn.TextColor3 = isFirst and Theme.Text or Theme.Muted
	btn.Parent = Sidebar
	Instance.new("UICorner", btn).CornerRadius = UDim.new(0, 9)

	local indicator = Instance.new("Frame")
	indicator.Size = UDim2.new(0, 4, 0.58, 0)
	indicator.Position = UDim2.new(0, 6, 0.21, 0)
	indicator.BackgroundColor3 = Theme.Accent
	indicator.Visible = isFirst
	indicator.Parent = btn
	Instance.new("UICorner", indicator).CornerRadius = UDim.new(1, 0)

	local page = Instance.new("ScrollingFrame")
	page.Size = UDim2.new(1, 0, 1, 0)
	page.BackgroundTransparency = 1
	page.ScrollBarThickness = 3
	page.ScrollBarImageColor3 = Theme.Accent
	page.AutomaticCanvasSize = Enum.AutomaticSize.Y
	page.CanvasSize = UDim2.new(0, 0, 0, 0)
	page.Visible = isFirst
	page.Parent = ContentArea
	local layout = Instance.new("UIListLayout", page)
	layout.Padding = UDim.new(0, 8)
	local pagePad = Instance.new("UIPadding", page)
	pagePad.PaddingRight = UDim.new(0, 4)

	btn.MouseEnter:Connect(function()
		if not page.Visible then
			TweenService:Create(btn, TweenInfo.new(0.12), { BackgroundColor3 = Theme.CardHover }):Play()
		end
	end)
	btn.MouseLeave:Connect(function()
		if not page.Visible then
			TweenService:Create(btn, TweenInfo.new(0.12), { BackgroundColor3 = Theme.Panel }):Play()
		end
	end)

	btn.MouseButton1Click:Connect(function()
		for _, t in ipairs(Tabs) do
			t.Btn.BackgroundColor3 = Theme.Panel
			t.Btn.TextColor3 = Theme.Muted
			t.Btn.Font = Enum.Font.GothamMedium
			t.Indicator.Visible = false
			t.Page.Visible = false
		end
		btn.BackgroundColor3 = Theme.AccentSoft
		btn.TextColor3 = Theme.Text
		btn.Font = Enum.Font.GothamBold
		indicator.Visible = true
		page.Visible = true
	end)
	table.insert(Tabs, { Btn = btn, Indicator = indicator, Page = page })
	return page
end

local function CreateToggle(parent, name, desc, key, callback)
	local frame = Instance.new("Frame")
	frame.Size = UDim2.new(1, -4, 0, desc and 54 or 46)
	frame.BackgroundColor3 = Theme.Card
	frame.Parent = parent
	Instance.new("UICorner", frame).CornerRadius = UDim.new(0, 10)
	local st = Instance.new("UIStroke", frame)
	st.Color = Theme.Stroke
	st.Transparency = 0.45
	st.Thickness = 1

	local lbl = Instance.new("TextLabel")
	lbl.Size = UDim2.new(0.75, 0, 0, 22)
	lbl.Position = UDim2.new(0, 14, 0, desc and 7 or 12)
	lbl.Text = name
	lbl.TextColor3 = Theme.Text
	lbl.Font = Enum.Font.GothamMedium
	lbl.TextSize = 13
	lbl.BackgroundTransparency = 1
	lbl.TextXAlignment = Enum.TextXAlignment.Left
	lbl.Parent = frame

	if desc then
		local sub = Instance.new("TextLabel")
		sub.Size = UDim2.new(0.75, 0, 0, 16)
		sub.Position = UDim2.new(0, 14, 0, 29)
		sub.Text = desc
		sub.TextColor3 = Theme.Muted
		sub.Font = Enum.Font.Gotham
		sub.TextSize = 11
		sub.BackgroundTransparency = 1
		sub.TextXAlignment = Enum.TextXAlignment.Left
		sub.Parent = frame
	end

	local track = Instance.new("TextButton")
	track.Size = UDim2.fromOffset(50, 26)
	track.Position = UDim2.new(1, -64, 0.5, -13)
	track.Text = ""
	track.Parent = frame
	Instance.new("UICorner", track).CornerRadius = UDim.new(1, 0)

	local knob = Instance.new("Frame")
	knob.Size = UDim2.fromOffset(20, 20)
	knob.BackgroundColor3 = Color3.new(1, 1, 1)
	knob.Parent = track
	Instance.new("UICorner", knob).CornerRadius = UDim.new(1, 0)

	local function sync(instant)
		local on = Settings[key]
		local goalColor = on and Theme.Accent or Color3.fromRGB(56, 65, 92)
		local goalPos = on and UDim2.new(1, -23, 0.5, -10) or UDim2.new(0, 3, 0.5, -10)
		if instant then
			track.BackgroundColor3 = goalColor
			knob.Position = goalPos
		else
			TweenService:Create(track, TweenInfo.new(0.15, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { BackgroundColor3 = goalColor }):Play()
			TweenService:Create(knob, TweenInfo.new(0.15, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Position = goalPos }):Play()
		end
		refreshBadge()
	end
	sync(true)

	track.MouseButton1Click:Connect(function()
		Settings[key] = not Settings[key]
		sync(false)
		showToast((Settings[key] and "開啟 " or "關閉 ") .. name)
		if callback then callback(Settings[key]) end
	end)
end

local ActiveSliderUpdater = nil
trackConnection(UIS.InputEnded, function(i)
	if i.UserInputType == Enum.UserInputType.MouseButton1 then ActiveSliderUpdater = nil end
end)
trackConnection(UIS.InputChanged, function(i)
	if ActiveSliderUpdater and i.UserInputType == Enum.UserInputType.MouseMovement then
		ActiveSliderUpdater(UIS:GetMouseLocation().X)
	end
end)

local function CreateSlider(parent, name, key, min, max, suffix)
	local frame = Instance.new("Frame")
	frame.Size = UDim2.new(1, -4, 0, 58)
	frame.BackgroundColor3 = Theme.Card
	frame.Parent = parent
	Instance.new("UICorner", frame).CornerRadius = UDim.new(0, 10)
	local st = Instance.new("UIStroke", frame)
	st.Color = Theme.Stroke
	st.Transparency = 0.45
	st.Thickness = 1

	local lbl = Instance.new("TextLabel")
	lbl.Size = UDim2.new(0.65, 0, 0, 22)
	lbl.Position = UDim2.new(0, 14, 0, 7)
	lbl.Text = name
	lbl.TextColor3 = Theme.Text
	lbl.Font = Enum.Font.GothamMedium
	lbl.TextSize = 13
	lbl.BackgroundTransparency = 1
	lbl.TextXAlignment = Enum.TextXAlignment.Left
	lbl.Parent = frame

	local val = Instance.new("TextLabel")
	val.Size = UDim2.new(0, 96, 0, 22)
	val.Position = UDim2.new(1, -110, 0, 7)
	val.Text = tostring(Settings[key]) .. (suffix or "")
	val.TextColor3 = Theme.Accent
	val.Font = Enum.Font.GothamBold
	val.TextSize = 13
	val.BackgroundTransparency = 1
	val.TextXAlignment = Enum.TextXAlignment.Right
	val.Parent = frame

	local track = Instance.new("Frame")
	track.Size = UDim2.new(1, -28, 0, 6)
	track.Position = UDim2.new(0, 14, 1, -17)
	track.BackgroundColor3 = Color3.fromRGB(40, 48, 72)
	track.Parent = frame
	Instance.new("UICorner", track).CornerRadius = UDim.new(1, 0)

	local pct0 = math_clamp((Settings[key] - min) / (max - min), 0, 1)
	local fill = Instance.new("Frame")
	fill.Size = UDim2.new(pct0, 0, 1, 0)
	fill.BackgroundColor3 = Theme.Accent
	fill.Parent = track
	Instance.new("UICorner", fill).CornerRadius = UDim.new(1, 0)

	local thumb = Instance.new("Frame")
	thumb.Size = UDim2.fromOffset(14, 14)
	thumb.AnchorPoint = v2new(0.5, 0.5)
	thumb.Position = UDim2.new(pct0, 0, 0.5, 0)
	thumb.BackgroundColor3 = Theme.Text
	thumb.Parent = track
	Instance.new("UICorner", thumb).CornerRadius = UDim.new(1, 0)
	local thumbStroke = Instance.new("UIStroke", thumb)
	thumbStroke.Color = Theme.Accent
	thumbStroke.Thickness = 2

	local btn = Instance.new("TextButton")
	btn.Size = UDim2.new(1, 0, 0, 24)
	btn.Position = UDim2.new(0, 0, 0.5, -12)
	btn.BackgroundTransparency = 1
	btn.Text = ""
	btn.Parent = track

	local function applyX(x)
		if track.AbsoluteSize.X <= 0 then return end
		local pct = math_clamp((x - track.AbsolutePosition.X) / track.AbsoluteSize.X, 0, 1)
		fill.Size = UDim2.new(pct, 0, 1, 0)
		thumb.Position = UDim2.new(pct, 0, 0.5, 0)
		local raw = min + (max - min) * pct
		local finalVal = IntegerKeys[key] and math.floor(raw + 0.5) or (math.floor(raw * 100 + 0.5) / 100)
		Settings[key] = finalVal
		val.Text = tostring(finalVal) .. (suffix or "")
	end

	btn.MouseButton1Down:Connect(function()
		ActiveSliderUpdater = applyX
		applyX(UIS:GetMouseLocation().X)
	end)
end

local TabLegit = CreateTab("常規 Legit", false)
CreateToggle(TabLegit, "啟用自瞄 (Aimbot)", "按住右鍵平滑追蹤目標", "Aimbot")
CreateToggle(TabLegit, "隊伍偵測 (Team Check)", "自動排除隊友", "TeamCheck")
CreateToggle(TabLegit, "自動開火 (TriggerBot)", "準星對準可見敵人時自動射擊", "TriggerBot")
CreateSlider(TabLegit, "自動開火延遲", "TriggerDelay", 0.01, 0.25, "s")
CreateToggle(TabLegit, "顯示 FOV 範圍圈", nil, "ShowFOV")
CreateToggle(TabLegit, "隔牆不瞄 (Wall Check)", nil, "WallCheck")
CreateSlider(TabLegit, "自瞄平滑度 (1=最快)", "AimbotSens", 1.0, 10.0)
CreateToggle(TabLegit, "黏性瞄準 (Sticky Aim)", nil, "StickyAim")
CreateSlider(TabLegit, "自瞄範圍 (FOV)", "FOV", 50, 800, "px")

local TabRage = CreateTab("暴力 Rage", false)
-- 診斷版停用：Silent Aim（依賴全域 Hook）。
CreateToggle(TabRage, "連射持續甩槍 (Hold Snap)", "左鍵按住連射時持續跟隨目標", "HoldSnap")
CreateSlider(TabRage, "甩槍跟隨強度", "SnapStrength", 0.1, 1.0)
CreateSlider(TabRage, "甩槍搜尋範圍", "SnapFOV", 80, 800, "px")
CreateToggle(TabRage, "單發瞬間甩槍 (Snap Aim)", nil, "RageSnap")
-- 診斷版停用：Rage Auto Click（依賴靜默目標）。
CreateToggle(TabRage, "動態物理預判", nil, "UseDynamicPred")
CreateSlider(TabRage, "子彈速度", "BulletSpeed", 500, 5000)

local TabVisuals = CreateTab("透視 Visuals", true)
CreateToggle(TabVisuals, "啟用透視 (ESP)", nil, "ESP")
CreateToggle(TabVisuals, "顯示名稱與距離", nil, "NameESP")
CreateToggle(TabVisuals, "恆定方框 (Constant Box)", nil, "ConstantBox")
CreateToggle(TabVisuals, "顯示血條 (Health Bar)", nil, "HealthBar")
CreateToggle(TabVisuals, "顯示隊友透視 (Team ESP)", nil, "TeamESP")

local TabPlayer = CreateTab("玩家 Player", false)
CreateToggle(TabPlayer, "飛行模式 (Fly)", "WASD + Space / Ctrl", "Fly")
CreateSlider(TabPlayer, "飛行速度", "FlySpeed", 20, 300)
CreateToggle(TabPlayer, "加速模式 (Speed Hack)", nil, "SpeedHack")
CreateSlider(TabPlayer, "移動速度", "WalkSpeed", 16, 300)
CreateToggle(TabPlayer, "無限跳躍 (Inf Jump)", nil, "InfJump")
CreateToggle(TabPlayer, "穿牆模式 (Noclip)", nil, "Noclip", function(state) ToggleNoclip(state) end)

-- 最小化與拖曳
local minimized = false
MinBtn.MouseButton1Click:Connect(function()
	minimized = not minimized
	Body.Visible = not minimized
	MinBtn.Text = minimized and "+" or "—"
	TweenService:Create(Main, TweenInfo.new(0.16), { Size = minimized and UDim2.fromOffset(330, 56) or UDim2.fromOffset(680, 470) }):Play()
end)

local draggingUI, dragStart, startPos = false, nil, nil
Topbar.InputBegan:Connect(function(i)
	if i.UserInputType == Enum.UserInputType.MouseButton1 then draggingUI = true; dragStart = i.Position; startPos = Main.Position end
end)
trackConnection(UIS.InputEnded, function(i)
	if i.UserInputType == Enum.UserInputType.MouseButton1 then draggingUI = false end
end)
trackConnection(UIS.InputChanged, function(i)
	if draggingUI and i.UserInputType == Enum.UserInputType.MouseMovement and dragStart and startPos then
		local delta = i.Position - dragStart
		Main.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + delta.X, startPos.Y.Scale, startPos.Y.Offset + delta.Y)
	end
end)

trackConnection(UIS.InputBegan, function(i, gp)
	if not gp and i.KeyCode == Enum.KeyCode.J then Main.Visible = not Main.Visible end
end)

-- 白名單 (T / 中鍵) 與單發 Snap Aim
trackConnection(UIS.InputBegan, function(i, gp)
	if not gp and (i.KeyCode == Enum.KeyCode.T or i.UserInputType == Enum.UserInputType.MouseButton3) then
		local c, md, ctr = nil, Settings.FOV, Camera.ViewportSize / 2
		for _, p in ipairs(Players:GetPlayers()) do
			local char = p.Character
			if p ~= LocalPlayer and char and char:FindFirstChild("Head") then
				local pos, os = Camera:WorldToViewportPoint(char.Head.Position)
				if os then
					local d = (v2new(pos.X, pos.Y) - ctr).Magnitude
					if d < md then md = d; c = p end
				end
			end
		end
		if c then
			Whitelisted[c.UserId] = not Whitelisted[c.UserId]
			showToast((Whitelisted[c.UserId] and "加入白名單: " or "移除白名單: ") .. c.DisplayName)
		end
	end
	if not gp and i.UserInputType == Enum.UserInputType.MouseButton1 and Settings.RageSnap then
		local closestPlayer, closest = FindBestSnapTarget(Camera.CFrame.Position, Camera.ViewportSize / 2)
		if closest then
			local targetPos = GetPred(closestPlayer, closest) or GetAimPart(closest).Position
			Camera.CFrame = CFrame_new(Camera.CFrame.Position, targetPos)
		end
	end
end)

trackConnection(UIS.JumpRequest, function()
	if Settings.InfJump and LocalPlayer.Character then
		local hum = LocalPlayer.Character:FindFirstChildOfClass("Humanoid")
		if hum then hum:ChangeState(Enum.HumanoidStateType.Jumping) end
	end
end)

-- 診斷版：刻意停用全域攔截器，避免改寫 Roblox CoreGui 的呼叫流程。
-- 因此 Silent Aim / 靜默命中點重導向在此版本不提供。

trackConnection(Players.PlayerRemoving, function(plr)
	VelocityCache[plr] = nil
	VisCache[plr] = nil
	DrawingFailedPlayers[plr] = nil
	Whitelisted[plr.UserId] = nil
	if CurrentStickyPlayer == plr then
		CurrentStickyPlayer = nil
		CurrentStickyTarget = nil
	end
	if LockedSilentPlayer == plr then
		LockedSilentPlayer = nil
		LockedSilentTarget = nil
	end
	local d = _G.MUMU_DRAWINGS and _G.MUMU_DRAWINGS[plr]
	if d then
		removePlayerDrawing(d)
		_G.MUMU_DRAWINGS[plr] = nil
	end
end)

local firingLock = false
local function FireWeapon()
	if firingLock then return end
	firingLock = true
	task.spawn(function()
		local ok, err = pcall(function()
			if mouse1click then
				mouse1click()
			else
				local cameraNow = workspace.CurrentCamera
				if not cameraNow then return end
				local center = cameraNow.ViewportSize / 2
				VIM:SendMouseButtonEvent(center.X, center.Y, 0, true, game, 1)
				task.wait(0.015)
				VIM:SendMouseButtonEvent(center.X, center.Y, 0, false, game, 1)
			end
		end)
		firingLock = false
		if not ok then warn("MUMU FireWeapon error: " .. tostring(err)) end
	end)
end

local lastFire = 0
local CONTROL = { F = 0, B = 0, L = 0, R = 0, UP = 0, DOWN = 0 }
local KeyMap = {
	[Enum.KeyCode.W] = { "F", 1 }, [Enum.KeyCode.S] = { "B", -1 },
	[Enum.KeyCode.A] = { "L", -1 }, [Enum.KeyCode.D] = { "R", 1 },
	[Enum.KeyCode.Space] = { "UP", 1 }, [Enum.KeyCode.LeftControl] = { "DOWN", -1 },
}
trackConnection(UIS.InputBegan, function(i, gp) if not gp and KeyMap[i.KeyCode] then CONTROL[KeyMap[i.KeyCode][1]] = KeyMap[i.KeyCode][2] end end)
trackConnection(UIS.InputEnded, function(i) if KeyMap[i.KeyCode] then CONTROL[KeyMap[i.KeyCode][1]] = 0 end end)
trackConnection(UIS.WindowFocusReleased, function()
	for key in pairs(CONTROL) do CONTROL[key] = 0 end
	ActiveSliderUpdater = nil
end)

local lastVisSweep = 0
local wasFlying = false
local Unloaded = false
local lastRenderErrorAt = 0
local flyingHumanoid = nil
local previousPlatformStand = nil

local speedHumanoid = nil
local originalWalkSpeed = nil
local speedHackActive = false

local function ApplySpeedHack(humanoid, enabled)
	if speedHumanoid ~= humanoid then
		if speedHackActive and speedHumanoid and speedHumanoid.Parent then
			pcall(function() speedHumanoid.WalkSpeed = originalWalkSpeed end)
		end
		speedHumanoid = humanoid
		originalWalkSpeed = nil
		speedHackActive = false
	end

	if not humanoid then return end

	if enabled then
		if not speedHackActive then
			originalWalkSpeed = humanoid.WalkSpeed
			speedHackActive = true
		end
		humanoid.WalkSpeed = Settings.WalkSpeed
	elseif speedHackActive then
		humanoid.WalkSpeed = originalWalkSpeed
		originalWalkSpeed = nil
		speedHackActive = false
	end
end

local function HideDrawing(d)
	d.Box.Visible = false; d.HealthBg.Visible = false; d.HealthBar.Visible = false
	if d.NameTag then d.NameTag.Visible = false end
end

local function CheckTriggerTarget(myPos)
	local char = LocalPlayer.Character
	if not char then return false end
	MUMU_RaycastParams.FilterDescendantsInstances = { char, Camera }
	local hit = workspace:Raycast(myPos, Camera.CFrame.LookVector * Settings.MaxDistance, MUMU_RaycastParams)
	if not hit or not hit.Instance then return false end
	local model = hit.Instance:FindFirstAncestorOfClass("Model")
	if not model then return false end
	local plr = Players:GetPlayerFromCharacter(model)
	if not plr or plr == LocalPlayer or Whitelisted[plr.UserId] or IsTeammate(plr) then return false end
	return GetHealth(model) > 0
end

_G.MUMU_CONN = trackConnection(RunService.RenderStepped, function(dt)
	if Unloaded then return end
	local ok, err = pcall(function()
	Camera = workspace.CurrentCamera or Camera
	if not Camera then return end
	local screenCenter = Camera.ViewportSize / 2
	if _G.MUMU_FOV_CIRCLE then
		pcall(function()
			_G.MUMU_FOV_CIRCLE.Position = screenCenter
			_G.MUMU_FOV_CIRCLE.Radius = Settings.FOV
			_G.MUMU_FOV_CIRCLE.Visible = Settings.Aimbot and Settings.ShowFOV
		end)
	end

	local lpChar = LocalPlayer.Character
	local lpHrp = lpChar and lpChar:FindFirstChild("HumanoidRootPart")
	local lpHum = lpChar and (lpChar:FindFirstChildOfClass("Humanoid") or lpChar:FindFirstChild("Humanoid"))

	if lpChar and lpHrp then
		if Settings.Fly then
			if not wasFlying or flyingHumanoid ~= lpHum then
				if flyingHumanoid and flyingHumanoid.Parent then
					flyingHumanoid.PlatformStand = previousPlatformStand == true
				end
				flyingHumanoid = lpHum
				previousPlatformStand = lpHum and lpHum.PlatformStand or false
				wasFlying = true
			end
			local gyro = lpHrp:FindFirstChild("MUMU_GYRO") or Instance.new("BodyGyro")
			gyro.Name = "MUMU_GYRO"; gyro.P = 9e4; gyro.MaxTorque = v3new(9e9, 9e9, 9e9); gyro.Parent = lpHrp; gyro.CFrame = Camera.CFrame
			local vel = lpHrp:FindFirstChild("MUMU_VELOCITY") or Instance.new("BodyVelocity")
			vel.Name = "MUMU_VELOCITY"; vel.MaxForce = v3new(9e9, 9e9, 9e9); vel.Parent = lpHrp
			local moveDir = (Camera.CFrame.LookVector * (CONTROL.F + CONTROL.B))
				+ (Camera.CFrame.RightVector * (CONTROL.L + CONTROL.R))
				+ (Camera.CFrame.UpVector * (CONTROL.UP + CONTROL.DOWN))
			vel.Velocity = moveDir.Magnitude > 0.01 and (moveDir.Unit * Settings.FlySpeed) or v3new()
			if lpHum then lpHum.PlatformStand = true end
		else
			local gyro = lpHrp:FindFirstChild("MUMU_GYRO"); local vel = lpHrp:FindFirstChild("MUMU_VELOCITY")
			if gyro then gyro:Destroy() end; if vel then vel:Destroy() end
			if wasFlying then
				if flyingHumanoid and flyingHumanoid.Parent then
					flyingHumanoid.PlatformStand = previousPlatformStand == true
					if not previousPlatformStand then
						pcall(function() flyingHumanoid:ChangeState(Enum.HumanoidStateType.GettingUp) end)
					end
				end
				wasFlying = false
				flyingHumanoid = nil
				previousPlatformStand = nil
			end
		end
	end
	ApplySpeedHack(lpHum, Settings.SpeedHack)

	local myPos = Camera.CFrame.Position
	local isRC = UIS:IsMouseButtonPressed(Enum.UserInputType.MouseButton2)
	local isLC = UIS:IsMouseButtonPressed(Enum.UserInputType.MouseButton1)
	local now = os.clock()
	local refreshVis = (now - lastVisSweep) >= 0.05
	if refreshVis then lastVisSweep = now end

	local bestAimbotTarget, bestAimbotPlayer, bestAimbotDist = nil, nil, Settings.FOV
	local bestSilentTarget, bestSilentPlayer, bestSilentDist = nil, nil, Settings.MaxDistance

	for _, p in ipairs(Players:GetPlayers()) do
		if p ~= LocalPlayer then
			if Settings.ESP and DrawingOK and not _G.MUMU_DRAWINGS[p] and not DrawingFailedPlayers[p] then
				local drawing = createPlayerDrawing()
				if drawing then
					_G.MUMU_DRAWINGS[p] = drawing
				else
					DrawingFailedPlayers[p] = true
				end
			end
			local d = _G.MUMU_DRAWINGS[p]
			local char = p.Character
			local hrp = char and char:FindFirstChild("HumanoidRootPart")
			local part = GetAimPart(char)

			if char and hrp and part then
				local hp, maxHp = GetHealth(char)
				local dist3D = (hrp.Position - myPos).Magnitude
				local isTeam = IsTeammate(p)
				local showInESP = hp > 0 and dist3D < Settings.MaxDistance and (not isTeam or Settings.TeamESP)

				if DrawingOK and d then
					if Settings.ESP and showInESP then
						local topPos, onScreen = Camera:WorldToViewportPoint(hrp.Position + v3new(0, 2.6, 0))
						if onScreen then
							local centerPos = Camera:WorldToViewportPoint(hrp.Position)
							local bottomPos = Camera:WorldToViewportPoint(hrp.Position - v3new(0, 3.1, 0))
							local width, height = 30, 46
							if not Settings.ConstantBox then
								height = math_clamp(math_abs(topPos.Y - bottomPos.Y), 16, 400)
								width = height * 0.58
							end
							local boxColor = isTeam and Color3.fromRGB(80, 185, 255) or Color3.fromRGB(255, 82, 100)
							d.Box.Color = boxColor; d.Box.Size = v2new(width, height); d.Box.Position = v2new(centerPos.X - width / 2, centerPos.Y - height / 2); d.Box.Visible = true
							if Settings.HealthBar then
								local pct = math_clamp(hp / maxHp, 0, 1)
								local barX = centerPos.X - width / 2 - 6; local barYBottom = centerPos.Y + height / 2; local barYTop = centerPos.Y - height / 2
								d.HealthBg.From = v2new(barX, barYBottom); d.HealthBg.To = v2new(barX, barYTop); d.HealthBg.Visible = true
								d.HealthBar.From = v2new(barX, barYBottom); d.HealthBar.To = v2new(barX, barYBottom - (height * pct))
								d.HealthBar.Color = Color3.fromRGB(255 * (1 - pct), 220 * pct, 65); d.HealthBar.Visible = true
							else
								d.HealthBg.Visible = false; d.HealthBar.Visible = false
							end
							if Settings.NameESP and d.NameTag then
								d.NameTag.Text = string.format("%s [%dm]", p.DisplayName, math.floor(dist3D))
								d.NameTag.Position = v2new(centerPos.X, centerPos.Y - height / 2 - 16); d.NameTag.Color = boxColor; d.NameTag.Visible = true
							elseif d.NameTag then d.NameTag.Visible = false end
						else HideDrawing(d) end
					else HideDrawing(d) end
				end

				if hp > 0 and not isTeam and dist3D < Settings.MaxDistance then
					local sp, os2 = Camera:WorldToViewportPoint(part.Position)
					local dCenter = os2 and (v2new(sp.X, sp.Y) - screenCenter).Magnitude or math_huge
					local vis = VisCache[p]
					if vis == nil or refreshVis then vis = IsVisible(part.Position, char); VisCache[p] = vis end
					if vis then
						if Settings.SilentAim and os2 and dCenter <= Settings.FOV and dist3D < bestSilentDist then
							bestSilentDist = dist3D; bestSilentTarget = char; bestSilentPlayer = p
						end
						if Settings.Aimbot and os2 and dCenter < bestAimbotDist then
							bestAimbotDist = dCenter; bestAimbotTarget = char; bestAimbotPlayer = p
						end
					end
				end
			else
				if DrawingOK and d then HideDrawing(d) end
			end
		end
	end

	-- 靜默瞄準目標鎖定節流（避免連射時在多目標間跳動）
	if Settings.SilentAim then
		local lockedValid = LockedSilentTarget and GetHealth(LockedSilentTarget) > 0 and LockedSilentPlayer and not IsTeammate(LockedSilentPlayer)
		if lockedValid and now < SilentLockUntil then
			local part = GetAimPart(LockedSilentTarget)
			if part and IsVisible(part.Position, LockedSilentTarget) then
				bestSilentTarget = LockedSilentTarget
				bestSilentPlayer = LockedSilentPlayer
			else
				lockedValid = false
			end
		end
		if bestSilentTarget and (not lockedValid or now >= SilentLockUntil) then
			LockedSilentTarget = bestSilentTarget
			LockedSilentPlayer = bestSilentPlayer
			SilentLockUntil = now + Settings.SilentStickTime
		elseif not lockedValid then
			LockedSilentTarget = nil
			LockedSilentPlayer = nil
		end
	else
		LockedSilentTarget = nil
		LockedSilentPlayer = nil
	end

	_G.SilentTarget = bestSilentTarget
	_G.SilentTargetPos = (Settings.SilentAim and bestSilentTarget) and GetPred(bestSilentPlayer, bestSilentTarget) or nil

	-- 連射持續甩槍（Hold Snap，含幀率補償）
	if Settings.HoldSnap and isLC and not Settings.Aimbot then
		local snapPlayer, snapChar = FindBestSnapTarget(myPos, screenCenter)
		if snapChar then
			local targetPos = GetPred(snapPlayer, snapChar) or GetAimPart(snapChar).Position
			local goalCF = CFrame_new(myPos, targetPos)
			local strength = math_clamp(Settings.SnapStrength, 0.05, 1)
			local frameAlpha = 1 - ((1 - strength) ^ math_clamp((dt or _G.CurrentDT) * 60, 0.1, 4))
			Camera.CFrame = Camera.CFrame:Lerp(goalCF, math_clamp(frameAlpha, 0.05, 1))
		end
	end

	-- 一般 Aimbot
	if Settings.Aimbot then
		if Settings.StickyAim and CurrentStickyTarget then
			local hp = GetHealth(CurrentStickyTarget)
			local part = GetAimPart(CurrentStickyTarget)
			local valid = hp > 0 and part and isRC and CurrentStickyPlayer and not IsTeammate(CurrentStickyPlayer)
			if valid then
				if IsVisible(part.Position, CurrentStickyTarget) then StickyGraceUntil = now + 0.16
				elseif now > StickyGraceUntil then valid = false end
			end
			if not valid then CurrentStickyTarget = nil; CurrentStickyPlayer = nil end
		end
		if not CurrentStickyTarget and isRC and bestAimbotTarget then
			CurrentStickyTarget = bestAimbotTarget; CurrentStickyPlayer = bestAimbotPlayer; StickyGraceUntil = now + 0.16
		end

		local activeTarget = (Settings.StickyAim and CurrentStickyTarget) or bestAimbotTarget
		local activePlayer = (Settings.StickyAim and CurrentStickyPlayer) or bestAimbotPlayer
		if activeTarget and isRC then
			local fp = GetPred(activePlayer, activeTarget)
			if fp then
				local sp, os = Camera:WorldToViewportPoint(fp)
				if os and mousemoverel then
					local dx, dy = sp.X - screenCenter.X, sp.Y - screenCenter.Y
					local alpha = Settings.AimbotSens <= 1.05 and 1 or math_clamp((dt or _G.CurrentDT) * (20 / Settings.AimbotSens), 0.06, 1)
					mousemoverel(dx * alpha, dy * alpha)
				end
			end
		end
	else
		CurrentStickyTarget = nil; CurrentStickyPlayer = nil
	end

	if Settings.TriggerBot and (now - lastFire) >= Settings.TriggerDelay and CheckTriggerTarget(myPos) then
		FireWeapon(); lastFire = now
	end
	if Settings.SilentAim and Settings.RageAutoClick and isRC and _G.SilentTarget and (now - lastFire) >= 0.05 then
		FireWeapon(); lastFire = now
	end
	end)
	if not ok then
		local errorNow = os.clock()
		if errorNow - lastRenderErrorAt >= 3 then
			lastRenderErrorAt = errorNow
			warn("MUMU RenderStepped error: " .. tostring(err))
		end
	end
end)

local function UnloadMUMU()
	if Unloaded then return end
	Unloaded = true

	-- Restore character state before disconnecting the update loop.
	pcall(function() ToggleNoclip(false) end)
	pcall(function() ApplySpeedHack(nil, false) end)
	if flyingHumanoid and flyingHumanoid.Parent then
		pcall(function()
			flyingHumanoid.PlatformStand = previousPlatformStand == true
			if not previousPlatformStand then flyingHumanoid:ChangeState(Enum.HumanoidStateType.GettingUp) end
		end)
	end
	local character = LocalPlayer.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if root then
		local gyro = root:FindFirstChild("MUMU_GYRO")
		local velocity = root:FindFirstChild("MUMU_VELOCITY")
		if gyro then pcall(function() gyro:Destroy() end) end
		if velocity then pcall(function() velocity:Destroy() end) end
	end
	for key in pairs(CONTROL) do CONTROL[key] = 0 end

	disconnectList(_G.MUMU_CONNECTIONS)
	_G.MUMU_CONNECTIONS = {}
	safeDisconnect(_G.MUMU_NOCLIP)
	safeDisconnect(_G.MUMU_NOCLIP_ADDED)
	safeDisconnect(_G.MUMU_NOCLIP_CHAR)
	_G.MUMU_CONN = nil
	_G.MUMU_DT_CONN = nil
	_G.MUMU_NOCLIP = nil
	_G.MUMU_NOCLIP_ADDED = nil
	_G.MUMU_NOCLIP_CHAR = nil

	for _, d in pairs(_G.MUMU_DRAWINGS or {}) do removePlayerDrawing(d) end
	_G.MUMU_DRAWINGS = {}
	safeRemoveDrawing(_G.MUMU_FOV_CIRCLE)
	_G.MUMU_FOV_CIRCLE = nil
	_G.SilentTarget = nil
	_G.SilentTargetPos = nil
	if SG and SG.Parent then pcall(function() SG:Destroy() end) end
	warn("MUMU_UNLOADED：已清理連線、繪圖與角色狀態。")
end

UnloadBtn.MouseButton1Click:Connect(UnloadMUMU)
warn("MUMU_LOADED | Drawing=" .. tostring(DrawingOK) .. " | GlobalHook=OFF | SilentAim=OFF")
