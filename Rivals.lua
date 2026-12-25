-- MUMU PRO (V61 - 穩定與結構整理版，已移除 Webhook)
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UIS = game:GetService("UserInputService")
local VIM = game:GetService("VirtualInputManager")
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
    _G.MUMU_FOV_CIRCLE.Color = Color3.fromRGB(255, 255, 255)
    _G.MUMU_FOV_CIRCLE.Thickness = 1
    _G.MUMU_FOV_CIRCLE.Filled = false
    _G.MUMU_FOV_CIRCLE.Transparency = 0.5
    _G.MUMU_FOV_CIRCLE.Visible = false
end

local Whitelisted = {}
local Settings = {
    ESP = true, TeamESP = true, ConstantBox = true, HealthBar = true,
    Aimbot = false, WallCheck = true, TriggerBot = false, AimbotSens = 2.0, FOV = 250, StickyAim = true, ShowFOV = true,
    SilentAim = false, RageAutoClick = false, UseDynamicPred = true, BulletSpeed = 3500, RageSnap = false,
    Fly = false, FlySpeed = 100, Noclip = false, InfJump = false, SpeedHack = false, WalkSpeed = 100,
    PingComp = 0.05, StaticPred = 0.12, MaxDistance = 500
}
local IntegerKeys = { FOV = true, BulletSpeed = true, FlySpeed = true, WalkSpeed = true }

local CurrentStickyTarget = nil
local StickyGraceUntil = 0
_G.SilentTarget = nil
_G.SilentTargetPos = nil

local MUMU_RaycastParams = RaycastParams.new()
MUMU_RaycastParams.FilterType = Enum.RaycastFilterType.Exclude
MUMU_RaycastParams.IgnoreWater = true

-- 位置差分快取（比單純讀 Velocity 穩一點）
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
    if state then
        _G.MUMU_NOCLIP = RunService.Stepped:Connect(function()
            local char = LocalPlayer.Character
            if char then
                for _, p in ipairs(char:GetDescendants()) do
                    if p:IsA("BasePart") then p.CanCollide = false end
                end
            end
        end)
    else
        local char = LocalPlayer.Character
        if char then
            for _, p in ipairs(char:GetDescendants()) do
                if p:IsA("BasePart") then p.CanCollide = true end
            end
        end
    end
end

local function IsTeammate(p)
    if p == LocalPlayer or Whitelisted[p.UserId] then return true end
    if not Settings.TeamESP then return false end
    if LocalPlayer.Team and p.Team and LocalPlayer.Team == p.Team then return true end
    local lpData = LocalPlayer:FindFirstChild("ClientData")
    local pData = p:FindFirstChild("ClientData")
    if lpData and pData then
        local lpTeam = lpData:FindFirstChild("Team")
        local pTeam = pData:FindFirstChild("Team")
        if lpTeam and pTeam and lpTeam.Value == pTeam.Value then return true end
    end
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

local function GetPred(player, tChar)
    if not tChar then return nil end
    local head = tChar:FindFirstChild("Head")
    local hrp = tChar:FindFirstChild("HumanoidRootPart")
    if not head or not hrp then return nil end

    local hp = head.Position
    local vel = GetSmoothedVelocity(player, hrp)
    local safeVel = v3new(vel.X, vel.Y * 0.3, vel.Z)
    local mp = Camera.CFrame.Position
    local dist = (hp - mp).Magnitude

    local pred
    if Settings.UseDynamicPred then
        local t = (dist / math.max(Settings.BulletSpeed, 1)) + Settings.PingComp + _G.CurrentDT
        pred = hp + (safeVel * math_clamp(t, 0, 0.5))
    else
        pred = hp + (safeVel * Settings.StaticPred)
    end
    -- 限制單次預判偏移，避免傳送/瞬移時拉飛
    local offset = pred - hp
    if offset.Magnitude > 35 then
        pred = hp + offset.Unit * 35
    end
    return pred
end

local function IsVisible(targetPos)
    if not Settings.WallCheck then return true end
    local char = LocalPlayer.Character
    if not char or not char:FindFirstChild("Head") then return true end
    MUMU_RaycastParams.FilterDescendantsInstances = { char, Camera }
    local origin = Camera.CFrame.Position
    local dir = targetPos - origin
    if dir.Magnitude <= 1e-3 then return true end
    return not workspace:Raycast(origin, dir, MUMU_RaycastParams)
end

-- UI 生成
local SafeGui = (gethui and gethui()) or game:GetService("CoreGui")
if SafeGui:FindFirstChild("MUMU_UI") then SafeGui.MUMU_UI:Destroy() end

local SG = Instance.new("ScreenGui")
SG.Name = "MUMU_UI"
SG.ResetOnSpawn = false
SG.Parent = SafeGui

local Main = Instance.new("Frame")
Main.Size = UDim2.fromOffset(580, 420)
Main.Position = UDim2.fromScale(0.5, 0.5)
Main.AnchorPoint = v2new(0.5, 0.5)
Main.BackgroundColor3 = Color3.fromRGB(17, 18, 20)
Main.Parent = SG
Instance.new("UICorner", Main).CornerRadius = UDim.new(0, 8)
local stroke = Instance.new("UIStroke", Main)
stroke.Color = Color3.fromRGB(26, 29, 37)
stroke.Thickness = 1.5

local Title = Instance.new("TextLabel")
Title.Size = UDim2.new(1, 0, 0, 50)
Title.Position = UDim2.new(0, 20, 0, 0)
Title.Text = "MUMU PRO (V61)"
Title.TextColor3 = Color3.new(1, 1, 1)
Title.FontFace = Font.new("rbxasset://fonts/families/Nunito.json", Enum.FontWeight.Bold)
Title.TextSize = 22
Title.BackgroundTransparency = 1
Title.TextXAlignment = Enum.TextXAlignment.Left
Title.Parent = Main

local Sidebar = Instance.new("Frame")
Sidebar.Size = UDim2.new(0, 140, 1, -60)
Sidebar.Position = UDim2.new(0, 10, 0, 50)
Sidebar.BackgroundTransparency = 1
Sidebar.Parent = Main
Instance.new("UIListLayout", Sidebar).Padding = UDim.new(0, 6)

local ContentArea = Instance.new("Frame")
ContentArea.Size = UDim2.new(1, -160, 1, -60)
ContentArea.Position = UDim2.new(0, 150, 0, 50)
ContentArea.BackgroundTransparency = 1
ContentArea.Parent = Main

local Tabs = {}
local function CreateTab(name, isFirst)
    local btn = Instance.new("TextButton")
    btn.Size = UDim2.new(1, 0, 0, 36)
    btn.Text = "  " .. name
    btn.FontFace = Font.new("rbxasset://fonts/families/Nunito.json", Enum.FontWeight.SemiBold)
    btn.TextSize = 15
    btn.TextColor3 = Color3.new(1, 1, 1)
    btn.TextXAlignment = Enum.TextXAlignment.Left
    btn.Parent = Sidebar
    Instance.new("UICorner", btn).CornerRadius = UDim.new(0, 6)

    local page = Instance.new("ScrollingFrame")
    page.Size = UDim2.new(1, -10, 1, 0)
    page.BackgroundTransparency = 1
    page.ScrollBarThickness = 2
    page.Visible = isFirst
    page.CanvasSize = UDim2.new(0, 0, 1.5, 0)
    page.Parent = ContentArea
    Instance.new("UIListLayout", page).Padding = UDim.new(0, 8)

    btn.BackgroundColor3 = isFirst and Color3.fromRGB(30, 32, 38) or Color3.fromRGB(17, 18, 20)
    btn.MouseButton1Click:Connect(function()
        for _, t in ipairs(Tabs) do
            t.Btn.BackgroundColor3 = Color3.fromRGB(17, 18, 20)
            t.Page.Visible = false
        end
        btn.BackgroundColor3 = Color3.fromRGB(30, 32, 38)
        page.Visible = true
    end)
    table.insert(Tabs, { Btn = btn, Page = page })
    return page
end

local function CreateToggle(parent, name, key, callback)
    local frame = Instance.new("Frame")
    frame.Size = UDim2.new(1, -10, 0, 42)
    frame.BackgroundColor3 = Color3.fromRGB(24, 25, 29)
    frame.Parent = parent
    Instance.new("UICorner", frame).CornerRadius = UDim.new(0, 6)
    Instance.new("UIStroke", frame).Color = Color3.fromRGB(35, 37, 43)

    local lbl = Instance.new("TextLabel")
    lbl.Size = UDim2.new(0.8, 0, 1, 0)
    lbl.Position = UDim2.new(0, 15, 0, 0)
    lbl.Text = name
    lbl.TextColor3 = Color3.new(1, 1, 1)
    lbl.FontFace = Font.new("rbxasset://fonts/families/Nunito.json")
    lbl.TextSize = 14
    lbl.BackgroundTransparency = 1
    lbl.TextXAlignment = Enum.TextXAlignment.Left
    lbl.Parent = frame

    local btn = Instance.new("TextButton")
    btn.Size = UDim2.new(0, 44, 0, 22)
    btn.Position = UDim2.new(1, -60, 0.5, -11)
    btn.Text = ""
    btn.Parent = frame
    Instance.new("UICorner", btn).CornerRadius = UDim.new(1, 0)

    local function update()
        btn.BackgroundColor3 = Settings[key] and Color3.fromRGB(140, 155, 208) or Color3.fromRGB(60, 60, 65)
    end
    update()
    btn.MouseButton1Click:Connect(function()
        Settings[key] = not Settings[key]
        update()
        if callback then callback(Settings[key]) end
    end)
end

-- 單一全域滑桿拖曳管理
local ActiveSliderUpdater = nil
UIS.InputEnded:Connect(function(i)
    if i.UserInputType == Enum.UserInputType.MouseButton1 then
        ActiveSliderUpdater = nil
    end
end)
UIS.InputChanged:Connect(function(i)
    if ActiveSliderUpdater and i.UserInputType == Enum.UserInputType.MouseMovement then
        ActiveSliderUpdater(i.Position.X)
    end
end)

local function CreateSlider(parent, name, key, min, max)
    local frame = Instance.new("Frame")
    frame.Size = UDim2.new(1, -10, 0, 50)
    frame.BackgroundColor3 = Color3.fromRGB(24, 25, 29)
    frame.Parent = parent
    Instance.new("UICorner", frame).CornerRadius = UDim.new(0, 6)
    Instance.new("UIStroke", frame).Color = Color3.fromRGB(35, 37, 43)

    local lbl = Instance.new("TextLabel")
    lbl.Size = UDim2.new(0.65, 0, 0.5, 0)
    lbl.Position = UDim2.new(0, 15, 0, 5)
    lbl.Text = name
    lbl.TextColor3 = Color3.new(1, 1, 1)
    lbl.FontFace = Font.new("rbxasset://fonts/families/Nunito.json")
    lbl.TextSize = 13
    lbl.BackgroundTransparency = 1
    lbl.TextXAlignment = Enum.TextXAlignment.Left
    lbl.Parent = frame

    local val = Instance.new("TextLabel")
    val.Size = UDim2.new(0, 60, 0.5, 0)
    val.Position = UDim2.new(1, -75, 0, 5)
    val.Text = tostring(Settings[key])
    val.TextColor3 = Color3.fromRGB(140, 155, 208)
    val.FontFace = Font.new("rbxasset://fonts/families/Nunito.json", Enum.FontWeight.Bold)
    val.TextSize = 13
    val.BackgroundTransparency = 1
    val.TextXAlignment = Enum.TextXAlignment.Right
    val.Parent = frame

    local track = Instance.new("Frame")
    track.Size = UDim2.new(1, -30, 0, 6)
    track.Position = UDim2.new(0, 15, 1, -15)
    track.BackgroundColor3 = Color3.fromRGB(40, 42, 48)
    track.Parent = frame
    Instance.new("UICorner", track).CornerRadius = UDim.new(1, 0)

    local fill = Instance.new("Frame")
    fill.Size = UDim2.new(math_clamp((Settings[key] - min) / (max - min), 0, 1), 0, 1, 0)
    fill.BackgroundColor3 = Color3.fromRGB(140, 155, 208)
    fill.Parent = track
    Instance.new("UICorner", fill).CornerRadius = UDim.new(1, 0)

    local btn = Instance.new("TextButton")
    btn.Size = UDim2.new(1, 0, 0, 20)
    btn.Position = UDim2.new(0, 0, 0.5, -10)
    btn.BackgroundTransparency = 1
    btn.Text = ""
    btn.Parent = track

    local function applyX(x)
        if track.AbsoluteSize.X <= 0 then return end
        local pct = math_clamp((x - track.AbsolutePosition.X) / track.AbsoluteSize.X, 0, 1)
        fill.Size = UDim2.new(pct, 0, 1, 0)
        local raw = min + (max - min) * pct
        local finalVal = IntegerKeys[key] and math.floor(raw + 0.5) or (math.floor(raw * 10 + 0.5) / 10)
        Settings[key] = finalVal
        val.Text = tostring(finalVal)
    end

    btn.MouseButton1Down:Connect(function(i)
        ActiveSliderUpdater = applyX
        applyX(i.Position.X)
    end)
end

local TabLegit = CreateTab("常規 (Legit)", true)
CreateToggle(TabLegit, "啟用自瞄 (Enable)", "Aimbot")
CreateToggle(TabLegit, "顯示 FOV 範圍圈", "ShowFOV")
CreateToggle(TabLegit, "隔牆不瞄 (Wall Check)", "WallCheck")
CreateSlider(TabLegit, "自瞄平滑度 (1.0=較快)", "AimbotSens", 1.0, 10.0)
CreateToggle(TabLegit, "啟用黏性瞄準 (Sticky Aim)", "StickyAim")
CreateSlider(TabLegit, "自瞄範圍 (FOV)", "FOV", 50, 800)

local TabRage = CreateTab("暴力 (Rage)", false)
CreateToggle(TabRage, "靜默自瞄 (Silent Aim)", "SilentAim")
CreateToggle(TabRage, "一鍵瞬間甩槍 (Snap Aim)", "RageSnap")
CreateToggle(TabRage, "開鏡自動連發 (Auto Click)", "RageAutoClick")
CreateToggle(TabRage, "啟用動態物理預判", "UseDynamicPred")
CreateSlider(TabRage, "預判子彈速度", "BulletSpeed", 500, 5000)

local TabVisuals = CreateTab("透視 (Visuals)", false)
CreateToggle(TabVisuals, "啟用透視 (ESP)", "ESP")
CreateToggle(TabVisuals, "恆定方框 (Constant Box)", "ConstantBox")
CreateToggle(TabVisuals, "顯示血條 (Health Bar)", "HealthBar")
CreateToggle(TabVisuals, "隊友透視 (Team ESP)", "TeamESP")

local TabPlayer = CreateTab("玩家 (Player)", false)
CreateToggle(TabPlayer, "飛行模式 (Fly)", "Fly")
CreateSlider(TabPlayer, "飛行速度", "FlySpeed", 20, 300)
CreateToggle(TabPlayer, "加速模式 (Speed Hack)", "SpeedHack")
CreateSlider(TabPlayer, "移動速度", "WalkSpeed", 16, 300)
CreateToggle(TabPlayer, "無限跳躍 (Inf Jump)", "InfJump")
CreateToggle(TabPlayer, "穿牆模式 (Noclip)", "Noclip", function(state) ToggleNoclip(state) end)

-- UI 拖曳 & J 鍵隱藏
local draggingUI, dragStart, startPos = false, nil, nil
Main.InputBegan:Connect(function(i)
    if i.UserInputType == Enum.UserInputType.MouseButton1 then
        draggingUI = true
        dragStart = i.Position
        startPos = Main.Position
    end
end)
UIS.InputEnded:Connect(function(i)
    if i.UserInputType == Enum.UserInputType.MouseButton1 then
        draggingUI = false
    end
end)
UIS.InputChanged:Connect(function(i)
    if draggingUI and i.UserInputType == Enum.UserInputType.MouseMovement and dragStart and startPos then
        local delta = i.Position - dragStart
        Main.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + delta.X, startPos.Y.Scale, startPos.Y.Offset + delta.Y)
    end
end)

UIS.InputBegan:Connect(function(i, gp)
    if not gp and i.KeyCode == Enum.KeyCode.J then
        Main.Visible = not Main.Visible
    end
end)

-- 白名單與 Snap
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
        local closest, md = nil, math_huge
        local closestPlayer = nil
        for _, p in ipairs(Players:GetPlayers()) do
            local char = p.Character
            local hp = GetHealth(char)
            if p ~= LocalPlayer and char and char:FindFirstChild("Head") and hp > 0 and not IsTeammate(p) then
                local headPos = char.Head.Position
                local d = (Camera.CFrame.Position - headPos).Magnitude
                if d < md and IsVisible(headPos) then
                    md = d; closest = char; closestPlayer = p
                end
            end
        end
        if closest then
            local targetPos = GetPred(closestPlayer, closest) or closest.Head.Position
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

-- 攔截器（保留原始射線長度）
if hookmetamethod and getnamecallmethod and checkcaller then
    local OldNC
    OldNC = hookmetamethod(game, "__namecall", function(self, ...)
        local m = getnamecallmethod()
        local a = { ... }
        if not checkcaller() and Settings.SilentAim and _G.SilentTargetPos then
            if m == "Raycast" and typeof(a[1]) == "Vector3" and typeof(a[2]) == "Vector3" then
                local origLen = a[2].Magnitude
                local dir = (_G.SilentTargetPos - a[1])
                if dir.Magnitude > 1e-3 then
                    a[2] = dir.Unit * origLen
                    return OldNC(self, unpack_fn(a))
                end
            elseif (m == "FindPartOnRay" or m == "FindPartOnRayWithIgnoreList") and typeof(a[1]) == "Ray" then
                local origLen = a[1].Direction.Magnitude
                local dir = (_G.SilentTargetPos - a[1].Origin)
                if dir.Magnitude > 1e-3 then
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
            if k == "Hit" then
                return CFrame_new(_G.SilentTargetPos)
            elseif k == "Target" and _G.SilentTarget then
                return _G.SilentTarget:FindFirstChild("Head")
            end
        end
        return OldIdx(self, k)
    end)
end

Players.PlayerRemoving:Connect(function(plr)
    VelocityCache[plr] = nil
    Whitelisted[plr.UserId] = nil
    local d = _G.MUMU_DRAWINGS and _G.MUMU_DRAWINGS[plr]
    if d then
        pcall(function() d.Box:Remove(); d.HealthBg:Remove(); d.HealthBar:Remove() end)
        _G.MUMU_DRAWINGS[plr] = nil
    end
end)

local function FireWeapon()
    if mouse1click then
        pcall(mouse1click)
    else
        local c = Camera.ViewportSize / 2
        VIM:SendMouseButtonEvent(c.X, c.Y, 0, true, game, 1)
        task.wait(0.01)
        VIM:SendMouseButtonEvent(c.X, c.Y, 0, false, game, 1)
    end
end

local lastFire = 0
local CONTROL = { F = 0, B = 0, L = 0, R = 0, UP = 0, DOWN = 0 }
local KeyMap = {
    [Enum.KeyCode.W] = { "F", 1 }, [Enum.KeyCode.S] = { "B", -1 },
    [Enum.KeyCode.A] = { "L", -1 }, [Enum.KeyCode.D] = { "R", 1 },
    [Enum.KeyCode.Space] = { "UP", 1 }, [Enum.KeyCode.LeftControl] = { "DOWN", -1 },
}
UIS.InputBegan:Connect(function(i, gp)
    if not gp and KeyMap[i.KeyCode] then
        CONTROL[KeyMap[i.KeyCode][1]] = KeyMap[i.KeyCode][2]
    end
end)
UIS.InputEnded:Connect(function(i)
    if KeyMap[i.KeyCode] then
        CONTROL[KeyMap[i.KeyCode][1]] = 0
    end
end)

-- 節流可見性快取
local VisCache = {}
local lastVisSweep = 0

local function HideDrawing(d)
    d.Box.Visible = false
    d.HealthBg.Visible = false
    d.HealthBar.Visible = false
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
            gyro.Name = "MUMU_GYRO"; gyro.P = 9e4; gyro.MaxTorque = v3new(9e9, 9e9, 9e9); gyro.Parent = lpHrp
            gyro.CFrame = Camera.CFrame

            local vel = lpHrp:FindFirstChild("MUMU_VELOCITY") or Instance.new("BodyVelocity")
            vel.Name = "MUMU_VELOCITY"; vel.MaxForce = v3new(9e9, 9e9, 9e9); vel.Parent = lpHrp

            local moveDir = (Camera.CFrame.LookVector * (CONTROL.F + CONTROL.B))
                + (Camera.CFrame.RightVector * (CONTROL.L + CONTROL.R))
                + (Camera.CFrame.UpVector * (CONTROL.UP + CONTROL.DOWN))
            vel.Velocity = moveDir.Magnitude > 0.01 and (moveDir.Unit * Settings.FlySpeed) or v3new()
            if lpHum then lpHum.PlatformStand = true end
        else
            local gyro = lpHrp:FindFirstChild("MUMU_GYRO")
            local vel = lpHrp:FindFirstChild("MUMU_VELOCITY")
            if gyro then gyro:Destroy() end
            if vel then vel:Destroy() end
            if lpHum then lpHum.PlatformStand = false end
        end
        if Settings.SpeedHack and lpHum then
            lpHum.WalkSpeed = Settings.WalkSpeed
        end
    end

    local myPos = Camera.CFrame.Position
    local isRC = UIS:IsMouseButtonPressed(Enum.UserInputType.MouseButton2)
    local now = os.clock()
    local refreshVis = (now - lastVisSweep) >= 0.06
    if refreshVis then lastVisSweep = now end

    local bestAimbotTarget, bestAimbotPlayer, bestAimbotDist = nil, nil, Settings.FOV
    local bestSilentTarget, bestSilentPlayer, bestSilentDist = nil, nil, Settings.MaxDistance

    for _, p in ipairs(Players:GetPlayers()) do
        if p ~= LocalPlayer then
            if DrawingOK and not _G.MUMU_DRAWINGS[p] then
                local box = Drawing.new("Square")
                box.Color = Color3.fromRGB(255, 50, 50); box.Thickness = 1.5; box.Filled = false
                local hBg = Drawing.new("Line")
                hBg.Color = Color3.fromRGB(0, 0, 0); hBg.Thickness = 4
                local hBar = Drawing.new("Line")
                hBar.Thickness = 2
                _G.MUMU_DRAWINGS[p] = { Box = box, HealthBg = hBg, HealthBar = hBar }
            end
            local d = _G.MUMU_DRAWINGS[p]
            local char = p.Character
            local hrp = char and char:FindFirstChild("HumanoidRootPart")
            local head = char and char:FindFirstChild("Head")

            if char and hrp and head then
                local hp, maxHp = GetHealth(char)
                local dist3D = (hrp.Position - myPos).Magnitude
                if hp > 0 and not IsTeammate(p) and dist3D < Settings.MaxDistance then
                    if DrawingOK and d then
                        if Settings.ESP then
                            local topPos, onScreen = Camera:WorldToViewportPoint(hrp.Position + v3new(0, 2.5, 0))
                            if onScreen then
                                local centerPos = Camera:WorldToViewportPoint(hrp.Position)
                                local bottomPos = Camera:WorldToViewportPoint(hrp.Position - v3new(0, 3, 0))
                                local width, height
                                if Settings.ConstantBox then
                                    width, height = 30, 45
                                else
                                    height = math_abs(topPos.Y - bottomPos.Y)
                                    width = height * 0.6
                                end
                                d.Box.Size = v2new(width, height)
                                d.Box.Position = v2new(centerPos.X - width / 2, centerPos.Y - height / 2)
                                d.Box.Visible = true
                                if Settings.HealthBar then
                                    local pct = math_clamp(hp / maxHp, 0, 1)
                                    local barX = centerPos.X - width / 2 - 6
                                    local barYBottom = centerPos.Y + height / 2
                                    local barYTop = centerPos.Y - height / 2
                                    d.HealthBg.From = v2new(barX, barYBottom); d.HealthBg.To = v2new(barX, barYTop); d.HealthBg.Visible = true
                                    d.HealthBar.From = v2new(barX, barYBottom)
                                    d.HealthBar.To = v2new(barX, barYBottom - (height * pct))
                                    d.HealthBar.Color = Color3.fromRGB(50, 255, 50); d.HealthBar.Visible = true
                                else
                                    d.HealthBg.Visible = false; d.HealthBar.Visible = false
                                end
                            else
                                HideDrawing(d)
                            end
                        else
                            HideDrawing(d)
                        end
                    end

                    local sp, os2 = Camera:WorldToViewportPoint(head.Position)
                    local dCenter = os2 and (v2new(sp.X, sp.Y) - screenCenter).Magnitude or math_huge

                    local vis = VisCache[p]
                    if vis == nil or refreshVis then
                        vis = IsVisible(head.Position)
                        VisCache[p] = vis
                    end

                    if vis then
                        if Settings.SilentAim and os2 and dCenter <= Settings.FOV and dist3D < bestSilentDist then
                            bestSilentDist = dist3D; bestSilentTarget = char; bestSilentPlayer = p
                        end
                        if Settings.Aimbot and os2 and dCenter < bestAimbotDist then
                            bestAimbotDist = dCenter; bestAimbotTarget = char; bestAimbotPlayer = p
                        end
                    end
                else
                    if DrawingOK and d then HideDrawing(d) end
                end
            else
                if DrawingOK and d then HideDrawing(d) end
            end
        end
    end

    _G.SilentTarget = bestSilentTarget
    _G.SilentTargetPos = (Settings.SilentAim and bestSilentTarget) and GetPred(bestSilentPlayer, bestSilentTarget) or nil

    if Settings.Aimbot then
        if Settings.StickyAim and CurrentStickyTarget then
            local hp = GetHealth(CurrentStickyTarget)
            local head = CurrentStickyTarget:FindFirstChild("Head")
            local valid = hp > 0 and head and isRC
            if valid then
                if IsVisible(head.Position) then
                    StickyGraceUntil = now + 0.15
                elseif now > StickyGraceUntil then
                    valid = false
                end
            end
            if not valid then CurrentStickyTarget = nil end
        end
        if not CurrentStickyTarget and isRC then
            CurrentStickyTarget = bestAimbotTarget
            StickyGraceUntil = now + 0.15
        end

        local activeTarget = (Settings.StickyAim and CurrentStickyTarget) or bestAimbotTarget
        local activePlayer = (activeTarget == bestAimbotTarget) and bestAimbotPlayer or nil
        if activeTarget and isRC then
            local fp = GetPred(activePlayer, activeTarget)
            if fp then
                local sp, os = Camera:WorldToViewportPoint(fp)
                if os and mousemoverel then
                    local dx = sp.X - screenCenter.X
                    local dy = sp.Y - screenCenter.Y
                    local alpha = Settings.AimbotSens <= 1.05 and 1 or math_clamp((dt or _G.CurrentDT) * (18 / Settings.AimbotSens), 0.05, 1)
                    mousemoverel(dx * alpha, dy * alpha)
                end
            end
        end
    else
        CurrentStickyTarget = nil
    end

    if Settings.SilentAim and Settings.RageAutoClick and isRC and _G.SilentTarget and (tick() - lastFire > 0.05) then
        FireWeapon()
        lastFire = tick()
    end
end)
