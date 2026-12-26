-- MUMU PRO (V63 - 連射甩槍 Hold Snap + 靜默瞄準節流強化版)
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UIS = game:GetService("UserInputService")
local VIM = game:GetService("VirtualInputManager")
local TweenService = game:GetService("TweenService")
local Camera = workspace.CurrentCamera
local LocalPlayer = Players.LocalPlayer

local v2new, v3new = Vector2.new, Vector3.new
local math_clamp, math_abs, math_huge = math.clamp, math.abs, math.huge
local CFrame_new = CFrame.new
local Ray_new = Ray.new
local unpack_fn = (table and table.unpack) or unpack

-- 清理舊連線與繪圖
if _G.MUMU_CONN then pcall(function() _G.MUMU_CONN:Disconnect() end) end
if _G.MUMU_NOCLIP then pcall(function() _G.MUMU_NOCLIP:Disconnect() end) end
if _G.MUMU_DRAWINGS then
    for _, d in pairs(_G.MUMU_DRAWINGS) do
        pcall(function()
            d.Box:Remove()
            d.HealthBg:Remove()
            d.HealthBar:Remove()
            if d.NameTag then d.NameTag:Remove() end
        end)
    end
end
if _G.MUMU_FOV_CIRCLE then pcall(function() _G.MUMU_FOV_CIRCLE:Remove() end) end

_G.MUMU_DRAWINGS = {}
_G.CurrentDT = 1 / 60
RunService.RenderStepped:Connect(function(dt)
    _G.CurrentDT = math_clamp(dt or (1 / 60), 1 / 240, 0.1)
end)

local DrawingOK = (typeof(Drawing) == "table" or typeof(Drawing) == "userdata") and (Drawing.new ~= nil)
if DrawingOK then
    _G.MUMU_FOV_CIRCLE = Drawing.new("Circle")
    _G.MUMU_FOV_CIRCLE.Color = Color3.fromRGB(124, 156, 255)
    _G.MUMU_FOV_CIRCLE.Thickness = 1.4
    _G.MUMU_FOV_CIRCLE.Filled = false
    _G.MUMU_FOV_CIRCLE.Transparency = 0.65
    _G.MUMU_FOV_CIRCLE.Visible = false
end

local Whitelisted = {}
local Settings = {
    ESP = true, TeamESP = false, ConstantBox = false, HealthBar = true, NameESP = true,
    Aimbot = false, WallCheck = true, TriggerBot = false, TriggerDelay = 0.04,
    AimbotSens = 2.0, FOV = 220, StickyAim = true, ShowFOV = true,
    SilentAim = false, SilentStickTime = 0.09, SilentHitPart = "Head",
    RageAutoClick = false, UseDynamicPred = true, BulletSpeed = 3500,
    RageSnap = false, HoldSnap = true, SnapStrength = 0.85, SnapFOV = 350,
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

local function ToggleNoclip(state)
    if _G.MUMU_NOCLIP then _G.MUMU_NOCLIP:Disconnect(); _G.MUMU_NOCLIP = nil end
    local char = LocalPlayer.Character
    if state then
        _G.MUMU_NOCLIP = RunService.Stepped:Connect(function()
            local c = LocalPlayer.Character
            if c then
                for _, p in ipairs(c:GetDescendants()) do
                    if p:IsA("BasePart") then p.CanCollide = false end
                end
            end
        end)
    elseif char then
        for _, p in ipairs(char:GetDescendants()) do
            if p:IsA("BasePart") then p.CanCollide = true end
        end
    end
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
    if mx <= 0 or mx ~= mx then mx = 100 end
    if hp ~= hp or hp < 0 then hp = 0 end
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

-- UI 生成
local SafeGui = (gethui and gethui()) or game:GetService("CoreGui")
if SafeGui:FindFirstChild("MUMU_UI") then SafeGui.MUMU_UI:Destroy() end

local Theme = {
    Bg = Color3.fromRGB(14, 16, 22), Panel = Color3.fromRGB(22, 25, 34), Card = Color3.fromRGB(28, 32, 43),
    Stroke = Color3.fromRGB(44, 50, 68), Accent = Color3.fromRGB(116, 148, 255), AccentSoft = Color3.fromRGB(46, 58, 96),
    Text = Color3.fromRGB(238, 241, 250), Muted = Color3.fromRGB(145, 154, 178), Good = Color3.fromRGB(76, 217, 130),
}

local SG = Instance.new("ScreenGui")
SG.Name = "MUMU_UI"; SG.ResetOnSpawn = false; SG.ZIndexBehavior = Enum.ZIndexBehavior.Sibling; SG.Parent = SafeGui

local Main = Instance.new("Frame")
Main.Size = UDim2.fromOffset(640, 450); Main.Position = UDim2.fromScale(0.5, 0.5); Main.AnchorPoint = v2new(0.5, 0.5)
Main.BackgroundColor3 = Theme.Bg; Main.ClipsDescendants = true; Main.Parent = SG
Instance.new("UICorner", Main).CornerRadius = UDim.new(0, 12)
local mainStroke = Instance.new("UIStroke", Main); mainStroke.Color = Theme.Stroke; mainStroke.Thickness = 1.2

local Topbar = Instance.new("Frame")
Topbar.Size = UDim2.new(1, 0, 0, 54); Topbar.BackgroundColor3 = Theme.Panel; Topbar.BorderSizePixel = 0; Topbar.Parent = Main

local Title = Instance.new("TextLabel")
Title.Size = UDim2.new(0, 240, 1, 0); Title.Position = UDim2.new(0, 18, 0, 0); Title.Text = "MUMU PRO  V63"
Title.TextColor3 = Theme.Text; Title.Font = Enum.Font.GothamBold; Title.TextSize = 18
Title.BackgroundTransparency = 1; Title.TextXAlignment = Enum.TextXAlignment.Left; Title.Parent = Topbar

local StatusBadge = Instance.new("TextLabel")
StatusBadge.Size = UDim2.fromOffset(124, 24); StatusBadge.Position = UDim2.new(0, 168, 0.5, -12)
StatusBadge.Text = "HOLD SNAP: ON"; StatusBadge.TextColor3 = Theme.Good; StatusBadge.Font = Enum.Font.GothamBold
StatusBadge.TextSize = 11; StatusBadge.BackgroundColor3 = Color3.fromRGB(24, 46, 38); StatusBadge.Parent = Topbar
Instance.new("UICorner", StatusBadge).CornerRadius = UDim.new(1, 0)

local MinBtn = Instance.new("TextButton")
MinBtn.Size = UDim2.fromOffset(32, 32); MinBtn.Position = UDim2.new(1, -46, 0.5, -16); MinBtn.Text = "—"
MinBtn.TextColor3 = Theme.Text; MinBtn.Font = Enum.Font.GothamBold; MinBtn.TextSize = 16
MinBtn.BackgroundColor3 = Theme.Card; MinBtn.Parent = Topbar
Instance.new("UICorner", MinBtn).CornerRadius = UDim.new(0, 8)

local Body = Instance.new("Frame")
Body.Size = UDim2.new(1, 0, 1, -54); Body.Position = UDim2.new(0, 0, 0, 54); Body.BackgroundTransparency = 1; Body.Parent = Main

local Sidebar = Instance.new("Frame")
Sidebar.Size = UDim2.new(0, 162, 1, -16); Sidebar.Position = UDim2.new(0, 12, 0, 12); Sidebar.BackgroundColor3 = Theme.Panel; Sidebar.Parent = Body
Instance.new("UICorner", Sidebar).CornerRadius = UDim.new(0, 10)
local sideLayout = Instance.new("UIListLayout", Sidebar); sideLayout.Padding = UDim.new(0, 6)
local sidePad = Instance.new("UIPadding", Sidebar); sidePad.PaddingTop = UDim.new(0, 10); sidePad.PaddingLeft = UDim.new(0, 8); sidePad.PaddingRight = UDim.new(0, 8)

local ContentArea = Instance.new("Frame")
ContentArea.Size = UDim2.new(1, -194, 1, -16); ContentArea.Position = UDim2.new(0, 184, 0, 12); ContentArea.BackgroundTransparency = 1; ContentArea.Parent = Body

local Tabs = {}
local function CreateTab(name, isFirst)
    local btn = Instance.new("TextButton")
    btn.Size = UDim2.new(1, 0, 0, 40); btn.Text = "   " .. name; btn.Font = Enum.Font.GothamMedium; btn.TextSize = 14
    btn.TextXAlignment = Enum.TextXAlignment.Left; btn.BackgroundColor3 = isFirst and Theme.AccentSoft or Theme.Panel
    btn.TextColor3 = isFirst and Theme.Text or Theme.Muted; btn.Parent = Sidebar
    Instance.new("UICorner", btn).CornerRadius = UDim.new(0, 8)

    local indicator = Instance.new("Frame")
    indicator.Size = UDim2.new(0, 4, 0.6, 0); indicator.Position = UDim2.new(0, 4, 0.2, 0)
    indicator.BackgroundColor3 = Theme.Accent; indicator.Visible = isFirst; indicator.Parent = btn
    Instance.new("UICorner", indicator).CornerRadius = UDim.new(1, 0)

    local page = Instance.new("ScrollingFrame")
    page.Size = UDim2.new(1, 0, 1, 0); page.BackgroundTransparency = 1; page.ScrollBarThickness = 3
    page.ScrollBarImageColor3 = Theme.Accent; page.AutomaticCanvasSize = Enum.AutomaticSize.Y; page.CanvasSize = UDim2.new(0, 0, 0, 0)
    page.Visible = isFirst; page.Parent = ContentArea
    local layout = Instance.new("UIListLayout", page); layout.Padding = UDim.new(0, 8)

    btn.MouseButton1Click:Connect(function()
        for _, t in ipairs(Tabs) do
            t.Btn.BackgroundColor3 = Theme.Panel; t.Btn.TextColor3 = Theme.Muted; t.Indicator.Visible = false; t.Page.Visible = false
        end
        btn.BackgroundColor3 = Theme.AccentSoft; btn.TextColor3 = Theme.Text; indicator.Visible = true; page.Visible = true
    end)
    table.insert(Tabs, { Btn = btn, Indicator = indicator, Page = page })
    return page
end

local function CreateToggle(parent, name, desc, key, callback)
    local frame = Instance.new("Frame")
    frame.Size = UDim2.new(1, -6, 0, desc and 52 or 44); frame.BackgroundColor3 = Theme.Card; frame.Parent = parent
    Instance.new("UICorner", frame).CornerRadius = UDim.new(0, 8)
    local st = Instance.new("UIStroke", frame); st.Color = Theme.Stroke; st.Thickness = 1

    local lbl = Instance.new("TextLabel")
    lbl.Size = UDim2.new(0.75, 0, 0, 22); lbl.Position = UDim2.new(0, 14, 0, desc and 6 or 11)
    lbl.Text = name; lbl.TextColor3 = Theme.Text; lbl.Font = Enum.Font.GothamMedium; lbl.TextSize = 13
    lbl.BackgroundTransparency = 1; lbl.TextXAlignment = Enum.TextXAlignment.Left; lbl.Parent = frame

    if desc then
        local sub = Instance.new("TextLabel")
        sub.Size = UDim2.new(0.75, 0, 0, 18); sub.Position = UDim2.new(0, 14, 0, 27)
        sub.Text = desc; sub.TextColor3 = Theme.Muted; sub.Font = Enum.Font.Gotham; sub.TextSize = 11
        sub.BackgroundTransparency = 1; sub.TextXAlignment = Enum.TextXAlignment.Left; sub.Parent = frame
    end

    local track = Instance.new("TextButton")
    track.Size = UDim2.fromOffset(48, 24); track.Position = UDim2.new(1, -62, 0.5, -12); track.Text = ""; track.Parent = frame
    Instance.new("UICorner", track).CornerRadius = UDim.new(1, 0)

    local knob = Instance.new("Frame")
    knob.Size = UDim2.fromOffset(18, 18); knob.BackgroundColor3 = Color3.new(1, 1, 1); knob.Parent = track
    Instance.new("UICorner", knob).CornerRadius = UDim.new(1, 0)

    local function sync(instant)
        local on = Settings[key]
        local goalColor = on and Theme.Accent or Color3.fromRGB(62, 68, 86)
        local goalPos = on and UDim2.new(1, -21, 0.5, -9) or UDim2.new(0, 3, 0.5, -9)
        if instant then
            track.BackgroundColor3 = goalColor; knob.Position = goalPos
        else
            TweenService:Create(track, TweenInfo.new(0.14), { BackgroundColor3 = goalColor }):Play()
            TweenService:Create(knob, TweenInfo.new(0.14), { Position = goalPos }):Play()
        end
        StatusBadge.Text = Settings.HoldSnap and "HOLD SNAP: ON" or (Settings.TeamCheck and "TEAM CHECK: ON" or "FFA MODE")
    end
    sync(true)

    track.MouseButton1Click:Connect(function()
        Settings[key] = not Settings[key]; sync(false)
        if callback then callback(Settings[key]) end
    end)
end

local ActiveSliderUpdater = nil
UIS.InputEnded:Connect(function(i)
    if i.UserInputType == Enum.UserInputType.MouseButton1 then ActiveSliderUpdater = nil end
end)
UIS.InputChanged:Connect(function(i)
    if ActiveSliderUpdater and i.UserInputType == Enum.UserInputType.MouseMovement then ActiveSliderUpdater(i.Position.X) end
end)

local function CreateSlider(parent, name, key, min, max, suffix)
    local frame = Instance.new("Frame")
    frame.Size = UDim2.new(1, -6, 0, 56); frame.BackgroundColor3 = Theme.Card; frame.Parent = parent
    Instance.new("UICorner", frame).CornerRadius = UDim.new(0, 8)
    local st = Instance.new("UIStroke", frame); st.Color = Theme.Stroke; st.Thickness = 1

    local lbl = Instance.new("TextLabel")
    lbl.Size = UDim2.new(0.65, 0, 0, 22); lbl.Position = UDim2.new(0, 14, 0, 6)
    lbl.Text = name; lbl.TextColor3 = Theme.Text; lbl.Font = Enum.Font.GothamMedium; lbl.TextSize = 13
    lbl.BackgroundTransparency = 1; lbl.TextXAlignment = Enum.TextXAlignment.Left; lbl.Parent = frame

    local val = Instance.new("TextLabel")
    val.Size = UDim2.new(0, 90, 0, 22); val.Position = UDim2.new(1, -104, 0, 6)
    val.Text = tostring(Settings[key]) .. (suffix or ""); val.TextColor3 = Theme.Accent; val.Font = Enum.Font.GothamBold
    val.TextSize = 13; val.BackgroundTransparency = 1; val.TextXAlignment = Enum.TextXAlignment.Right; val.Parent = frame

    local track = Instance.new("Frame")
    track.Size = UDim2.new(1, -28, 0, 6); track.Position = UDim2.new(0, 14, 1, -16)
    track.BackgroundColor3 = Color3.fromRGB(45, 50, 66); track.Parent = frame
    Instance.new("UICorner", track).CornerRadius = UDim.new(1, 0)

    local fill = Instance.new("Frame")
    fill.Size = UDim2.new(math_clamp((Settings[key] - min) / (max - min), 0, 1), 0, 1, 0)
    fill.BackgroundColor3 = Theme.Accent; fill.Parent = track
    Instance.new("UICorner", fill).CornerRadius = UDim.new(1, 0)

    local btn = Instance.new("TextButton")
    btn.Size = UDim2.new(1, 0, 0, 22); btn.Position = UDim2.new(0, 0, 0.5, -11)
    btn.BackgroundTransparency = 1; btn.Text = ""; btn.Parent = track

    local function applyX(x)
        if track.AbsoluteSize.X <= 0 then return end
        local pct = math_clamp((x - track.AbsolutePosition.X) / track.AbsoluteSize.X, 0, 1)
        fill.Size = UDim2.new(pct, 0, 1, 0)
        local raw = min + (max - min) * pct
        local finalVal = IntegerKeys[key] and math.floor(raw + 0.5) or (math.floor(raw * 100 + 0.5) / 100)
        Settings[key] = finalVal; val.Text = tostring(finalVal) .. (suffix or "")
    end

    btn.MouseButton1Down:Connect(function(i)
        ActiveSliderUpdater = applyX; applyX(i.Position.X)
    end)
end

local TabLegit = CreateTab("常規 Legit", true)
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
CreateToggle(TabRage, "靜默自瞄 (Silent Aim)", "攔截射線與滑鼠命中點", "SilentAim")
CreateSlider(TabRage, "靜默鎖定節流", "SilentStickTime", 0.02, 0.25, "s")
CreateToggle(TabRage, "連射持續甩槍 (Hold Snap)", "左鍵按住連射時持續跟隨目標", "HoldSnap")
CreateSlider(TabRage, "甩槍跟隨強度", "SnapStrength", 0.1, 1.0)
CreateSlider(TabRage, "甩槍搜尋範圍", "SnapFOV", 80, 800, "px")
CreateToggle(TabRage, "單發瞬間甩槍 (Snap Aim)", nil, "RageSnap")
CreateToggle(TabRage, "開鏡自動連發 (Rage Auto Click)", nil, "RageAutoClick")
CreateToggle(TabRage, "動態物理預判", nil, "UseDynamicPred")
CreateSlider(TabRage, "子彈速度", "BulletSpeed", 500, 5000)

local TabVisuals = CreateTab("透視 Visuals", false)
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
    minimized = not minimized; Body.Visible = not minimized; MinBtn.Text = minimized and "+" or "—"
    TweenService:Create(Main, TweenInfo.new(0.16), { Size = minimized and UDim2.fromOffset(330, 54) or UDim2.fromOffset(640, 450) }):Play()
end)

local draggingUI, dragStart, startPos = false, nil, nil
Topbar.InputBegan:Connect(function(i)
    if i.UserInputType == Enum.UserInputType.MouseButton1 then draggingUI = true; dragStart = i.Position; startPos = Main.Position end
end)
UIS.InputEnded:Connect(function(i)
    if i.UserInputType == Enum.UserInputType.MouseButton1 then draggingUI = false end
end)
UIS.InputChanged:Connect(function(i)
    if draggingUI and i.UserInputType == Enum.UserInputType.MouseMovement and dragStart and startPos then
        local delta = i.Position - dragStart
        Main.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + delta.X, startPos.Y.Scale, startPos.Y.Offset + delta.Y)
    end
end)

UIS.InputBegan:Connect(function(i, gp)
    if not gp and i.KeyCode == Enum.KeyCode.J then Main.Visible = not Main.Visible end
end)

-- 白名單 (T / 中鍵) 與單發 Snap Aim
UIS.InputBegan:Connect(function(i, gp)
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
        if c then Whitelisted[c.UserId] = not Whitelisted[c.UserId] end
    end
    if not gp and i.UserInputType == Enum.UserInputType.MouseButton1 and Settings.RageSnap then
        local closestPlayer, closest = FindBestSnapTarget(Camera.CFrame.Position, Camera.ViewportSize / 2)
        if closest then
            local targetPos = GetPred(closestPlayer, closest) or GetAimPart(closest).Position
            Camera.CFrame = CFrame_new(Camera.CFrame.Position, targetPos)
        end
    end
end)

UIS.JumpRequest:Connect(function()
    if Settings.InfJump and LocalPlayer.Character then
        local hum = LocalPlayer.Character:FindFirstChildOfClass("Humanoid")
        if hum then hum:ChangeState(Enum.HumanoidStateType.Jumping) end
    end
end)

-- 攔截器（增加起點/方向安全防護）
if hookmetamethod and getnamecallmethod and checkcaller then
    local OldNC
    OldNC = hookmetamethod(game, "__namecall", function(self, ...)
        local m = getnamecallmethod()
        local a = { ... }
        if not checkcaller() and Settings.SilentAim and _G.SilentTargetPos then
            if m == "Raycast" and typeof(a[1]) == "Vector3" and typeof(a[2]) == "Vector3" then
                local origLen = a[2].Magnitude
                local dir = (_G.SilentTargetPos - a[1])
                if origLen > 1e-3 and dir.Magnitude > 1e-3 and dir.Unit:Dot(a[2].Unit) > -0.2 then
                    a[2] = dir.Unit * origLen
                    return OldNC(self, unpack_fn(a))
                end
            elseif (m == "FindPartOnRay" or m == "FindPartOnRayWithIgnoreList") and typeof(a[1]) == "Ray" then
                local origLen = a[1].Direction.Magnitude
                local dir = (_G.SilentTargetPos - a[1].Origin)
                if origLen > 1e-3 and dir.Magnitude > 1e-3 then
                    a[1] = Ray_new(a[1].Origin, dir.Unit * origLen)
                    return OldNC(self, unpack_fn(a))
                end
            end
        end
        return OldNC(self, ...)
    end)

    local OldIdx
    OldIdx = hookmetamethod(game, "__index", function(self, k)
        if not checkcaller() and Settings.SilentAim and _G.SilentTargetPos and typeof(self) == "Instance" and self:IsA("Mouse") then
            if k == "Hit" then return CFrame_new(_G.SilentTargetPos)
            elseif k == "Target" and _G.SilentTarget then return GetAimPart(_G.SilentTarget) end
        end
        return OldIdx(self, k)
    end)
end

Players.PlayerRemoving:Connect(function(plr)
    VelocityCache[plr] = nil; Whitelisted[plr.UserId] = nil
    local d = _G.MUMU_DRAWINGS and _G.MUMU_DRAWINGS[plr]
    if d then
        pcall(function()
            d.Box:Remove(); d.HealthBg:Remove(); d.HealthBar:Remove()
            if d.NameTag then d.NameTag:Remove() end
        end)
        _G.MUMU_DRAWINGS[plr] = nil
    end
end)

local firingLock = false
local function FireWeapon()
    if firingLock then return end
    firingLock = true
    task.spawn(function()
        if mouse1click then pcall(mouse1click)
        else
            local c = Camera.ViewportSize / 2
            VIM:SendMouseButtonEvent(c.X, c.Y, 0, true, game, 1)
            task.wait(0.015)
            VIM:SendMouseButtonEvent(c.X, c.Y, 0, false, game, 1)
        end
        firingLock = false
    end)
end

local lastFire = 0
local CONTROL = { F = 0, B = 0, L = 0, R = 0, UP = 0, DOWN = 0 }
local KeyMap = {
    [Enum.KeyCode.W] = { "F", 1 }, [Enum.KeyCode.S] = { "B", -1 },
    [Enum.KeyCode.A] = { "L", -1 }, [Enum.KeyCode.D] = { "R", 1 },
    [Enum.KeyCode.Space] = { "UP", 1 }, [Enum.KeyCode.LeftControl] = { "DOWN", -1 },
}
UIS.InputBegan:Connect(function(i, gp) if not gp and KeyMap[i.KeyCode] then CONTROL[KeyMap[i.KeyCode][1]] = KeyMap[i.KeyCode][2] end end)
UIS.InputEnded:Connect(function(i) if KeyMap[i.KeyCode] then CONTROL[KeyMap[i.KeyCode][1]] = 0 end end)

local VisCache = {}
local lastVisSweep = 0

local function HideDrawing(d)
    d.Box.Visible = false; d.HealthBg.Visible = false; d.HealthBar.Visible = false
    if d.NameTag then d.NameTag.Visible = false end
end

local function CheckTriggerTarget(myPos)
    local char = LocalPlayer.Character
    MUMU_RaycastParams.FilterDescendantsInstances = { char, Camera }
    local hit = workspace:Raycast(myPos, Camera.CFrame.LookVector * Settings.MaxDistance, MUMU_RaycastParams)
    if not hit or not hit.Instance then return false end
    local model = hit.Instance:FindFirstAncestorOfClass("Model")
    if not model then return false end
    local plr = Players:GetPlayerFromCharacter(model)
    if not plr or plr == LocalPlayer or IsTeammate(plr) then return false end
    return GetHealth(model) > 0
end

_G.MUMU_CONN = RunService.RenderStepped:Connect(function(dt)
    local screenCenter = Camera.ViewportSize / 2
    if _G.MUMU_FOV_CIRCLE then
        _G.MUMU_FOV_CIRCLE.Position = screenCenter
        _G.MUMU_FOV_CIRCLE.Radius = Settings.FOV
        _G.MUMU_FOV_CIRCLE.Visible = Settings.Aimbot and Settings.ShowFOV
    end

    local lpChar = LocalPlayer.Character
    local lpHrp = lpChar and lpChar:FindFirstChild("HumanoidRootPart")
    local lpHum = lpChar and (lpChar:FindFirstChildOfClass("Humanoid") or lpChar:FindFirstChild("Humanoid"))

    if lpChar and lpHrp then
        if Settings.Fly then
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
            if lpHum then lpHum.PlatformStand = false end
        end
        if Settings.SpeedHack and lpHum then lpHum.WalkSpeed = Settings.WalkSpeed end
    end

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
            if DrawingOK and not _G.MUMU_DRAWINGS[p] then
                local box = Drawing.new("Square"); box.Thickness = 1.5; box.Filled = false
                local hBg = Drawing.new("Line"); hBg.Color = Color3.fromRGB(0, 0, 0); hBg.Thickness = 4
                local hBar = Drawing.new("Line"); hBar.Thickness = 2
                local nameTag = Drawing.new("Text"); nameTag.Size = 13; nameTag.Center = true; nameTag.Outline = true
                _G.MUMU_DRAWINGS[p] = { Box = box, HealthBg = hBg, HealthBar = hBar, NameTag = nameTag }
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

    -- 連射持續甩槍（Hold Snap）
    if Settings.HoldSnap and isLC and not Settings.Aimbot then
        local snapPlayer, snapChar = FindBestSnapTarget(myPos, screenCenter)
        if snapChar then
            local targetPos = GetPred(snapPlayer, snapChar) or GetAimPart(snapChar).Position
            local goalCF = CFrame_new(myPos, targetPos)
            Camera.CFrame = Camera.CFrame:Lerp(goalCF, math_clamp(Settings.SnapStrength, 0.05, 1))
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
