--==============================================================================
-- RESET PLAYER — INDEPENDENT SCRIPT
-- Arquitetura modular | Whitelist automática | Reset AFK-efficiente
--==============================================================================

--==============================================================================
-- 1. UTILIDADES
--==============================================================================
local function getService(name)
    local ok, svc = pcall(game.GetService, game, name)
    if ok and svc then return svc end
    ok, svc = pcall(game.FindService, game, name)
    if ok and svc then return svc end
    return game[name]
end

local Services = {
    Players           = getService("Players"),
    ReplicatedStorage = getService("ReplicatedStorage"),
    RunService        = getService("RunService"),
    UserInputService  = getService("UserInputService"),
    TweenService      = getService("TweenService"),
    Workspace         = getService("Workspace"),
    CoreGui           = getService("CoreGui"),
    StarterGui        = getService("StarterGui"),
}

local LocalPlayer = Services.Players.LocalPlayer
if not LocalPlayer then return end

local function getGuiParent()
    local ok, p = pcall(function() return gethui() end)
    if ok and p and typeof(p) == "Instance" then return p end
    return Services.CoreGui
end

local function Notify(title, text, duration)
    pcall(function()
        Services.StarterGui:SetCore("SendNotification", {
            Title = title, Text = text, Duration = duration or 2
        })
    end)
end

local Maid = {}
Maid.__index = Maid
function Maid.new()
    return setmetatable({_tasks = {}, _destroyed = false}, Maid)
end
function Maid:GiveTask(task)
    if self._destroyed then
        local t = typeof(task)
        if t == "RBXScriptConnection" then pcall(function() task:Disconnect() end)
        elseif t == "Instance" then pcall(function() task:Destroy() end)
        elseif t == "function" then pcall(task)
        end
        return
    end
    table.insert(self._tasks, task)
    return task
end
function Maid:Destroy()
    if self._destroyed then return end
    self._destroyed = true
    for _, task in ipairs(self._tasks) do
        local t = typeof(task)
        if t == "RBXScriptConnection" then pcall(function() task:Disconnect() end)
        elseif t == "Instance" then pcall(function() task:Destroy() end)
        elseif t == "function" then pcall(task)
        end
    end
    self._tasks = {}
end

--==============================================================================
-- 2. TEMA
--==============================================================================
local Theme = {
    Background   = Color3.fromRGB(24, 26, 29),
    Surface      = Color3.fromRGB(34, 37, 41),
    SurfaceLight = Color3.fromRGB(44, 48, 53),
    Border       = Color3.fromRGB(58, 62, 68),
    Text         = Color3.fromRGB(224, 228, 232),
    TextDim      = Color3.fromRGB(148, 154, 162),
    Accent       = Color3.fromRGB(34, 139, 87),
    AccentLight  = Color3.fromRGB(48, 172, 110),
    Danger       = Color3.fromRGB(196, 62, 62),
    Warning      = Color3.fromRGB(208, 158, 60),
}

--==============================================================================
-- 3. ROLE DETECTOR
--==============================================================================
local RoleDetector = {}
RoleDetector.__index = RoleDetector

function RoleDetector.new()
    local self = setmetatable({}, RoleDetector)
    self._cache       = {}
    self._lastRefresh = 0
    self._ttl         = 1.0
    self._remoteOK    = false
    return self
end

function RoleDetector:_detectByTools(player)
    local char = player.Character
    if not char then return nil end
    local function hasTool(patterns)
        for _, container in ipairs({player.Backpack, char}) do
            if container then
                for _, tool in ipairs(container:GetChildren()) do
                    if tool:IsA("Tool") then
                        local n = tool.Name:lower()
                        for _, pat in ipairs(patterns) do
                            if n:find(pat) then return true end
                        end
                    end
                end
            end
        end
        return false
    end
    if hasTool({"knife"}) then return "Murderer" end
    if hasTool({"gun", "revolver"}) then return "Sheriff" end
    return "Innocent"
end

function RoleDetector:_refresh()
    local now = tick()
    if now - self._lastRefresh < self._ttl and next(self._cache) then return end
    self._lastRefresh = now

    local newCache = {}
    local remoteOK = false

    local ok, roleData = pcall(function()
        local remote = Services.ReplicatedStorage:FindFirstChild("GetPlayerData", true)
        if remote and remote:IsA("RemoteFunction") then
            return remote:InvokeServer()
        end
    end)

    if ok and type(roleData) == "table" then
        remoteOK = true
        for playerName, data in pairs(roleData) do
            local player = Services.Players:FindFirstChild(playerName)
            if player and data.Role and not data.Dead then
                newCache[player.UserId] = data.Role
            end
        end
    end

    if not remoteOK then
        for _, player in ipairs(Services.Players:GetPlayers()) do
            local r = self:_detectByTools(player)
            if r then newCache[player.UserId] = r end
        end
    end

    self._cache    = newCache
    self._remoteOK = remoteOK
end

function RoleDetector:GetRole(player)
    if not player then return nil end
    self:_refresh()
    return self._cache[player.UserId]
end

function RoleDetector:GetLocalRole()
    return self:GetRole(LocalPlayer)
end

function RoleDetector:FindMurderer()
    self:_refresh()
    for userId, role in pairs(self._cache) do
        if role == "Murderer" then
            local p = Services.Players:GetPlayerByUserId(userId)
            if p and p.Parent then return p end
        end
    end
    return nil
end

function RoleDetector:FindSheriff()
    self:_refresh()
    for userId, role in pairs(self._cache) do
        if role == "Sheriff" then
            local p = Services.Players:GetPlayerByUserId(userId)
            if p and p.Parent then return p end
        end
    end
    return nil
end

function RoleDetector:IsDetectionReliable()
    self:_refresh()
    return self._remoteOK == true
end

function RoleDetector:Invalidate()
    self._lastRefresh = 0
end

--==============================================================================
-- 4. WHITELIST MANAGER
--==============================================================================
local WhitelistManager = {}
WhitelistManager.__index = WhitelistManager

function WhitelistManager.new()
    local self = setmetatable({}, WhitelistManager)
    self._entries   = {}   -- userId -> { reason = string }
    self._manual    = {}   -- userId -> true
    self._callbacks = {}
    return self
end

function WhitelistManager:OnChanged(cb)
    table.insert(self._callbacks, cb)
end

function WhitelistManager:_notify()
    for _, cb in ipairs(self._callbacks) do
        pcall(cb)
    end
end

function WhitelistManager:IsWhitelisted(player)
    if not player then return false end
    if player.UserId == LocalPlayer.UserId then return true end
    if self._manual[player.UserId] then return true end
    return self._entries[player.UserId] ~= nil
end

function WhitelistManager:AddManual(player, reason)
    if not player or player.UserId == LocalPlayer.UserId then return end
    self._manual[player.UserId] = true
    self._entries[player.UserId] = { reason = reason or "Manual Whitelist" }
    self:_notify()
end

function WhitelistManager:RemoveManual(userId)
    if userId == LocalPlayer.UserId then return end
    self._manual[userId] = nil
    self._entries[userId] = nil
    self:_notify()
end

function WhitelistManager:ClearManual()
    for userId, _ in pairs(self._manual) do
        self._entries[userId] = nil
    end
    self._manual = {}
    self:_notify()
end

function WhitelistManager:ReconcileAuto(desired)
    local changed = false

    -- remove auto entries not in desired (nunca remove local nem manual)
    for userId, _ in pairs(self._entries) do
        if userId ~= LocalPlayer.UserId and not self._manual[userId] then
            if not desired[userId] then
                self._entries[userId] = nil
                changed = true
            end
        end
    end

    -- adiciona/atualiza
    for userId, reason in pairs(desired) do
        if userId == LocalPlayer.UserId then
            if not self._entries[userId] then
                self._entries[userId] = { reason = reason }
                changed = true
            elseif self._entries[userId].reason ~= reason then
                self._entries[userId].reason = reason
                changed = true
            end
        else
            local existing = self._entries[userId]
            if not existing then
                self._entries[userId] = { reason = reason }
                changed = true
            elseif existing.reason ~= reason then
                existing.reason = reason
                changed = true
            end
        end
    end

    if changed then self:_notify() end
end

function WhitelistManager:GetEntries()
    local list = {}
    for userId, info in pairs(self._entries) do
        local player = Services.Players:GetPlayerByUserId(userId)
        table.insert(list, {
            userId = userId,
            player = player,
            reason = info.reason,
            manual = self._manual[userId] == true,
            local  = userId == LocalPlayer.UserId,
        })
    end
    table.sort(list, function(a, b)
        if a.local ~= b.local then return a.local end
        if a.manual ~= b.manual then return a.manual end
        local an = a.player and a.player.Name or ("#" .. tostring(a.userId))
        local bn = b.player and b.player.Name or ("#" .. tostring(b.userId))
        return an:lower() < bn:lower()
    end)
    return list
end

--==============================================================================
-- 5. RANDOM SELECTOR (estável por rodada)
--==============================================================================
local RandomSelector = {}
RandomSelector.__index = RandomSelector

function RandomSelector.new()
    local self = setmetatable({}, RandomSelector)
    self._selectedUserId = nil
    self._roundId        = nil
    return self
end

function RandomSelector:GetProtectedTarget(murdererPlayer, currentRoundId)
    if not murdererPlayer then return nil end

    -- se já selecionou nessa rodada e o jogador ainda existe, mantém
    if self._roundId == currentRoundId and self._selectedUserId then
        local chosen = Services.Players:GetPlayerByUserId(self._selectedUserId)
        if chosen and chosen.Parent and chosen ~= LocalPlayer and chosen ~= murdererPlayer then
            return chosen
        end
    end

    -- nova seleção
    local candidates = {}
    for _, p in ipairs(Services.Players:GetPlayers()) do
        if p ~= LocalPlayer and p ~= murdererPlayer then
            table.insert(candidates, p)
        end
    end

    if #candidates == 0 then
        self._selectedUserId = nil
        self._roundId = currentRoundId
        return nil
    end

    local pick = candidates[math.random(1, #candidates)]
    self._selectedUserId = pick.UserId
    self._roundId        = currentRoundId
    return pick
end

function RandomSelector:Reset()
    self._selectedUserId = nil
    self._roundId        = nil
end

--==============================================================================
-- 6. ROUND OBSERVER (atualizado externamente)
--==============================================================================
local RoundObserver = {}
RoundObserver.__index = RoundObserver

function RoundObserver.new()
    local self = setmetatable({}, RoundObserver)
    self._state     = "Idle"   -- Idle | Lobby | Playing
    self._roundId   = 0
    self._callbacks = {}
    return self
end

function RoundObserver:OnChanged(cb)
    table.insert(self._callbacks, cb)
end

function RoundObserver:_fire(ev, ...)
    for _, cb in ipairs(self._callbacks) do
        pcall(cb, ev, ...)
    end
end

function RoundObserver:Update(hasMurderer)
    local newState = hasMurderer and "Playing" or "Lobby"
    if newState ~= self._state then
        local old = self._state
        self._state = newState
        if newState == "Playing" and old ~= "Playing" then
            self._roundId = self._roundId + 1
            self:_fire("roundStart", self._roundId)
        elseif newState ~= "Playing" and old == "Playing" then
            self:_fire("roundEnd", self._roundId)
        end
    end
end

function RoundObserver:GetState()   return self._state end
function RoundObserver:GetRoundId() return self._roundId end

--==============================================================================
-- 7. LOCAL PLAYER GUARD
--==============================================================================
local LocalPlayerGuard = {}
LocalPlayerGuard.__index = LocalPlayerGuard

function LocalPlayerGuard.new(whitelist, maid)
    local self = setmetatable({}, LocalPlayerGuard)
    self._whitelist = whitelist
    self._maid      = maid
    return self
end

function LocalPlayerGuard:Start()
    self._maid:GiveTask(task.spawn(function()
        while true do
            self._whitelist:ReconcileAuto({
                [LocalPlayer.UserId] = "Local Player (Immutable)",
            })
            task.wait(0.5)
        end
    end))
end

--==============================================================================
-- 8. ACTION FILTER
--==============================================================================
local ActionFilter = {}
ActionFilter.__index = ActionFilter

function ActionFilter.new(whitelist)
    local self = setmetatable({}, ActionFilter)
    self._whitelist = whitelist
    return self
end

function ActionFilter:CanReset(player)
    if not player then return false end
    if player == LocalPlayer then return false end
    if not player.Parent then return false end
    if self._whitelist:IsWhitelisted(player) then return false end
    return true
end

--==============================================================================
-- 9. RESET ENGINE
--==============================================================================
local ResetEngine = {}
ResetEngine.__index = ResetEngine

function ResetEngine.new(whitelist)
    local self = setmetatable({}, ResetEngine)
    self._whitelist  = whitelist
    self._filter     = ActionFilter.new(whitelist)
    self._cooldown   = 0.35
    self._lastReset  = 0
    self._busy       = false
    self._duration   = 1.0
    self._startStuds = 5
    self._destroyed  = false
    return self
end

function ResetEngine:SetDuration(v)   self._duration   = v end
function ResetEngine:SetStartStuds(v) self._startStuds = v end
function ResetEngine:IsBusy()         return self._busy end

function ResetEngine:Reset(player, force)
    if self._destroyed then return false end
    if self._busy then return false end
    if tick() - self._lastReset < self._cooldown then return false end
    if not player or player == LocalPlayer then return false end
    if not player.Parent then return false end
    if not force and not self._filter:CanReset(player) then return false end

    local char = LocalPlayer.Character
    if not char then return false end
    local humanoid = char:FindFirstChildOfClass("Humanoid")
    local root     = humanoid and humanoid.RootPart
    if not (humanoid and root) then return false end

    local tChar = player.Character
    if not tChar then return false end
    local tRoot = tChar:FindFirstChild("HumanoidRootPart")
    local tHead = tChar:FindFirstChild("Head")
    if not tRoot then return false end

    self._busy      = true
    self._lastReset = tick()

    local duration = self._duration
    if duration <= 0 then duration = 0.1 end

    local savedCFrame = root.CFrame
    humanoid.PlatformStand = true

    local bv = Instance.new("BodyVelocity")
    bv.MaxForce = Vector3.new(math.huge, math.huge, math.huge)
    bv.Velocity = Vector3.new(0, -50000, 0)
    bv.Parent   = root

    local bg = Instance.new("BodyGyro")
    bg.MaxTorque = Vector3.new(math.huge, math.huge, math.huge)
    bg.P       = 1000000
    bg.Parent  = root

    local prevFall = Services.Workspace.FallenPartsDestroyHeight
    pcall(function() Services.Workspace.FallenPartsDestroyHeight = 0 / 0 end)

    local finished = false
    local function cleanup()
        if finished then return end
        finished = true
        pcall(function() Services.Workspace.FallenPartsDestroyHeight = prevFall end)
        pcall(function() if bv.Parent then bv:Destroy() end end)
        pcall(function() if bg.Parent then bg:Destroy() end end)
        pcall(function()
            sethiddenproperty(root, "PhysicsRepRootRef", nil)
            sethiddenproperty(root, "PhysicsRepRootPart", nil)
        end)
        pcall(function()
            humanoid.PlatformStand = false
            for _, track in ipairs(humanoid:GetPlayingAnimationTracks()) do
                track:Stop()
            end
            root.AssemblyLinearVelocity  = Vector3.zero
            root.AssemblyAngularVelocity = Vector3.zero
            root.CFrame = savedCFrame
            humanoid:ChangeState(Enum.HumanoidStateType.GettingUp)
            for _, part in ipairs(char:GetDescendants()) do
                if part:IsA("BasePart") then part.CanCollide = true end
            end
        end)
        self._busy = false
    end

    local startTime = tick()
    local conn
    conn = Services.RunService.Heartbeat:Connect(function()
        if tick() - startTime > duration or not tRoot.Parent or not char.Parent or self._destroyed then
            if conn then conn:Disconnect() end
            cleanup()
            return
        end

        if tRoot.Parent and char.Parent then
            local pos = tHead and tHead.Position or (tRoot.Position + Vector3.new(0, self._startStuds, 0))
            pcall(function()
                root.CFrame = CFrame.new(pos) * CFrame.Angles(math.pi / 2, 0, 0)
                root.AssemblyLinearVelocity  = Vector3.new(0, -50000, 0)
                root.AssemblyAngularVelocity = Vector3.new(7500, 7500, 7500)

                for _ = 1, 5 do
                    firetouchinterest(root, tRoot, 0)
                    firetouchinterest(root, tRoot, 1)
                    if tHead then
                        firetouchinterest(root, tHead, 0)
                        firetouchinterest(root, tHead, 1)
                    end
                end

                sethiddenproperty(root, "PhysicsRepRootRef",  InstanceHandle.new(tRoot))
                sethiddenproperty(root, "PhysicsRepRootPart", tRoot)
            end)
        end
    end)

    local timeout = tick() + duration + 1.5
    while not finished and tick() < timeout and not self._destroyed do
        task.wait(0.05)
    end

    if conn then conn:Disconnect() end
    cleanup()
    return true
end

function ResetEngine:Destroy()
    self._destroyed = true
end

--==============================================================================
-- 10. EXTENSION REGISTRY
--==============================================================================
local ExtensionRegistry = {}
ExtensionRegistry.__index = ExtensionRegistry

function ExtensionRegistry.new()
    return setmetatable({ _extensions = {} }, ExtensionRegistry)
end
function ExtensionRegistry:Register(name, ext)   self._extensions[name] = ext end
function ExtensionRegistry:Get(name)             return self._extensions[name] end
function ExtensionRegistry:GetAll()              return self._extensions end
function ExtensionRegistry:Unregister(name)      self._extensions[name] = nil end

--==============================================================================
-- 11. UI CONTROLLER
--==============================================================================
local UIController = {}
UIController.__index = UIController

function UIController.new(deps)
    local self = setmetatable({}, UIController)
    self._deps = deps
    self._maid = Maid.new()
    self._open = false
    self._playerCycle = 0
    self._playerCycleList = {}
    self._extensionRegistry = deps.extensions
    self:_build()
    return self
end

function UIController:_create(class, props, parent)
    local obj = Instance.new(class)
    for k, v in pairs(props or {}) do
        if k ~= "Parent" then obj[k] = v end
    end
    obj.Parent = parent
    return obj
end

function UIController:_makeDraggable(frame, handle)
    local dragging   = false
    local dragStart  = nil
    local startPos   = nil
    local moved      = false
    local THRESHOLD  = 8

    self._maid:GiveTask(handle.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1
        or input.UserInputType == Enum.UserInputType.Touch then
            dragging  = true
            moved     = false
            dragStart = input.Position
            startPos  = frame.Position
        end
    end))

    self._maid:GiveTask(handle.InputChanged:Connect(function(input)
        if not dragging then return end
        if input.UserInputType ~= Enum.UserInputType.MouseMovement
        and input.UserInputType ~= Enum.UserInputType.Touch then
            return
        end
        local delta = input.Position - dragStart
        if delta.Magnitude > THRESHOLD then moved = true end
        if moved then
            frame.Position = UDim2.new(
                startPos.X.Scale + delta.X / frame.Parent.AbsoluteSize.X,
                startPos.X.Offset,
                startPos.Y.Scale + delta.Y / frame.Parent.AbsoluteSize.Y,
                startPos.Y.Offset
            )
        end
    end))

    self._maid:GiveTask(Services.UserInputService.InputEnded:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1
        or input.UserInputType == Enum.UserInputType.Touch then
            if dragging and not moved then
                frame:SetAttribute("Tapped", true)
            end
            dragging = false
        end
    end))
end

function UIController:_build()
    local gui = Instance.new("ScreenGui")
    gui.Name = "ResetPlayerIndependent"
    gui.ResetOnSpawn = false
    gui.IgnoreGuiInset = true
    gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
    gui.Parent = getGuiParent()
    self._gui = gui
    self._maid:GiveTask(gui)

    -- Floating toggle
    local toggle = Instance.new("TextButton")
    toggle.Name = "FloatingToggle"
    toggle.Size = UDim2.new(0, 52, 0, 52)
    toggle.Position = UDim2.new(0.04, 0, 0.5, 0)
    toggle.BackgroundColor3 = Theme.Accent
    toggle.BorderSizePixel = 0
    toggle.Text = "RP"
    toggle.TextColor3 = Theme.Text
    toggle.Font = Enum.Font.GothamBold
    toggle.TextSize = 18
    toggle.AutoButtonColor = false
    toggle.Parent = gui
    Instance.new("UICorner", toggle).CornerRadius = UDim.new(1, 0)

    local tStroke = Instance.new("UIStroke", toggle)
    tStroke.Color = Theme.AccentLight
    tStroke.Thickness = 2

    -- Window
    local window = Instance.new("Frame")
    window.Name = "MainWindow"
    window.Size = UDim2.new(0, 340, 0, 420)
    window.Position = UDim2.new(0.5, -170, 0.5, -210)
    window.BackgroundColor3 = Theme.Background
    window.BorderSizePixel = 0
    window.Visible = false
    window.Parent = gui
    Instance.new("UICorner", window).CornerRadius = UDim.new(0, 10)

    local wStroke = Instance.new("UIStroke", window)
    wStroke.Color = Theme.Border
    wStroke.Thickness = 1

    -- Title bar
    local titleBar = Instance.new("Frame")
    titleBar.Name = "TitleBar"
    titleBar.Size = UDim2.new(1, 0, 0, 40)
    titleBar.BackgroundColor3 = Theme.Surface
    titleBar.BorderSizePixel = 0
    titleBar.Parent = window
    Instance.new("UICorner", titleBar).CornerRadius = UDim.new(0, 10)

    local titleLabel = self:_create("TextLabel", {
        Size = UDim2.new(1, -45, 1, 0),
        Position = UDim2.new(0, 14, 0, 0),
        BackgroundTransparency = 1,
        Text = "Reset Player",
        TextColor3 = Theme.Text,
        Font = Enum.Font.GothamBold,
        TextSize = 15,
        TextXAlignment = Enum.TextXAlignment.Left,
    }, titleBar)

    local closeBtn = self:_create("TextButton", {
        Size = UDim2.new(0, 28, 0, 28),
        Position = UDim2.new(1, -34, 0, 6),
        BackgroundColor3 = Theme.SurfaceLight,
        BorderSizePixel = 0,
        Text = "×",
        TextColor3 = Theme.Text,
        Font = Enum.Font.GothamBold,
        TextSize = 18,
        AutoButtonColor = false,
    }, titleBar)
    Instance.new("UICorner", closeBtn).CornerRadius = UDim.new(0, 6)

    -- Content scroll
    local content = Instance.new("ScrollingFrame")
    content.Name = "Content"
    content.Size = UDim2.new(1, -8, 1, -46)
    content.Position = UDim2.new(0, 4, 0, 42)
    content.BackgroundTransparency = 1
    content.BorderSizePixel = 0
    content.ScrollBarThickness = 4
    content.ScrollBarImageColor3 = Theme.Accent
    content.CanvasSize = UDim2.new(0, 0, 0, 0)
    content.AutomaticCanvasSize = Enum.AutomaticSize.Y
    content.Parent = window

    local layout = Instance.new("UIListLayout")
    layout.Padding = UDim.new(0, 8)
    layout.SortOrder = Enum.SortOrder.LayoutOrder
    layout.Parent = content

    local pad = Instance.new("UIPadding")
    pad.PaddingTop = UDim.new(0, 5)
    pad.PaddingBottom = UDim.new(0, 12)
    pad.PaddingLeft = UDim.new(0, 5)
    pad.PaddingRight = UDim.new(0, 5)
    pad.Parent = content

    self._content = content
    self._window  = window
    self._toggle  = toggle

    self:_makeDraggable(window, titleBar)
    self:_makeDraggable(toggle, toggle)

    self._maid:GiveTask(toggle:GetAttributeChangedSignal("Tapped"):Connect(function()
        if toggle:GetAttribute("Tapped") then
            toggle:SetAttribute("Tapped", false)
            self:_setOpen(not self._open)
        end
    end))

    self._maid:GiveTask(closeBtn.MouseButton1Click:Connect(function()
        self:_setOpen(false)
    end))

    self:_buildStatusSection()
    self:_buildActionsSection()
    self:_buildWhitelistSection()
    self:_buildSettingsSection()
    self:_buildExtensionsSection()
end

function UIController:_section(name, hint)
    local frame = self:_create("Frame", {
        Size = UDim2.new(1, 0, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        BackgroundColor3 = Theme.Surface,
        BorderSizePixel = 0,
    }, self._content)
    Instance.new("UICorner", frame).CornerRadius = UDim.new(0, 8)

    local list = Instance.new("UIListLayout")
    list.Padding = UDim.new(0, 6)
    list.SortOrder = Enum.SortOrder.LayoutOrder
    list.Parent = frame

    local pad = Instance.new("UIPadding")
    pad.PaddingTop = UDim.new(0, 8)
    pad.PaddingBottom = UDim.new(0, 8)
    pad.PaddingLeft = UDim.new(0, 10)
    pad.PaddingRight = UDim.new(0, 10)
    pad.Parent = frame

    local header = self:_create("TextLabel", {
        Size = UDim2.new(1, 0, 0, 18),
        BackgroundTransparency = 1,
        Text = name,
        TextColor3 = Theme.AccentLight,
        Font = Enum.Font.GothamBold,
        TextSize = 12,
        TextXAlignment = Enum.TextXAlignment.Left,
    }, frame)

    if hint then
        self:_create("TextLabel", {
            Size = UDim2.new(1, 0, 0, 14),
            BackgroundTransparency = 1,
            Text = hint,
            TextColor3 = Theme.TextDim,
            Font = Enum.Font.Gotham,
            TextSize = 10,
            TextXAlignment = Enum.TextXAlignment.Left,
            TextWrapped = true,
        }, frame)
    end

    return frame
end

function UIController:_row(parent)
    return self:_create("Frame", {
        Size = UDim2.new(1, 0, 0, 26),
        BackgroundTransparency = 1,
    }, parent)
end

function UIController:_label(parent, text, color)
    return self:_create("TextLabel", {
        Size = UDim2.new(0.55, 0, 1, 0),
        BackgroundTransparency = 1,
        Text = text,
        TextColor3 = color or Theme.TextDim,
        Font = Enum.Font.Gotham,
        TextSize = 11,
        TextXAlignment = Enum.TextXAlignment.Left,
    }, parent)
end

function UIController:_value(parent, text)
    return self:_create("TextLabel", {
        Size = UDim2.new(0.45, 0, 1, 0),
        Position = UDim2.new(0.55, 0, 0, 0),
        BackgroundTransparency = 1,
        Text = text,
        TextColor3 = Theme.Text,
        Font = Enum.Font.GothamBold,
        TextSize = 11,
        TextXAlignment = Enum.TextXAlignment.Right,
    }, parent)
end

function UIController:_button(parent, text, color, click)
    local btn = self:_create("TextButton", {
        Size = UDim2.new(1, 0, 0, 26),
        BackgroundColor3 = color or Theme.SurfaceLight,
        BorderSizePixel = 0,
        Text = text,
        TextColor3 = Theme.Text,
        Font = Enum.Font.Gotham,
        TextSize = 11,
        AutoButtonColor = false,
    }, parent)
    Instance.new("UICorner", btn).CornerRadius = UDim.new(0, 5)
    self._maid:GiveTask(btn.MouseButton1Click:Connect(function()
        pcall(click)
    end))
    return btn
end

function UIController:_buildStatusSection()
    local sec = self:_section("STATUS")

    local r1 = self:_row(sec)
    self:_label(r1, "Your Role")
    self._roleLabel = self:_value(r1, "—")

    local r2 = self:_row(sec)
    self:_label(r2, "Round State")
    self._stateLabel = self:_value(r2, "—")

    local r3 = self:_row(sec)
    self:_label(r3, "Murderer")
    self._murdererLabel = self:_value(r3, "—")

    local r4 = self:_row(sec)
    self:_label(r4, "Detection")
    self._detectionLabel = self:_value(r4, "—")
end

function UIController:_buildActionsSection()
    local sec = self:_section("RESET ACTIONS")

    self:_button(sec, "Reset All (respects whitelist)", Theme.Accent, function()
        self._deps.onResetAll(false)
    end)
    self:_button(sec, "Reset Murderer (force)", Theme.SurfaceLight, function()
        self._deps.onResetMurderer()
    end)
    self:_button(sec, "Reset Sheriff (force)", Theme.SurfaceLight, function()
        self._deps.onResetSheriff()
    end)

    local loopRow = self:_row(sec)
    self:_label(loopRow, "Auto-Loop Reset All")
    self._loopBtn = self:_create("TextButton", {
        Size = UDim2.new(0, 46, 0, 22),
        Position = UDim2.new(1, -46, 0.5, -11),
        BackgroundColor3 = Theme.SurfaceLight,
        BorderSizePixel = 0,
        Text = "OFF",
        TextColor3 = Theme.Text,
        Font = Enum.Font.GothamBold,
        TextSize = 10,
        AutoButtonColor = false,
    }, loopRow)
    Instance.new("UICorner", self._loopBtn).CornerRadius = UDim.new(0, 5)
    self._loopEnabled = false
    self._maid:GiveTask(self._loopBtn.MouseButton1Click:Connect(function()
        self._loopEnabled = not self._loopEnabled
        self._deps.onLoopToggle(self._loopEnabled)
        self:_refreshLoopBtn()
    end))
end

function UIController:_refreshLoopBtn()
    self._loopBtn.Text = self._loopEnabled and "ON" or "OFF"
    self._loopBtn.BackgroundColor3 = self._loopEnabled and Theme.Accent or Theme.SurfaceLight
end

function UIController:_buildWhitelistSection()
    local sec = self:_section("WHITELIST", "Automática: local + murderer (ou local + 1 aleatório)")

    -- manual add
    local addRow = self:_create("Frame", {
        Size = UDim2.new(1, 0, 0, 26),
        BackgroundTransparency = 1,
    }, sec)
    self._cycleBtn = self:_create("TextButton", {
        Size = UDim2.new(0.42, 0, 1, 0),
        BackgroundColor3 = Theme.SurfaceLight,
        BorderSizePixel = 0,
        Text = "Cycle",
        TextColor3 = Theme.Text,
        Font = Enum.Font.Gotham,
        TextSize = 10,
        AutoButtonColor = false,
    }, addRow)
    Instance.new("UICorner", self._cycleBtn).CornerRadius = UDim.new(0, 5)
    self._maid:GiveTask(self._cycleBtn.MouseButton1Click:Connect(function()
        self:_cyclePlayer()
    end))

    self._cycleLabel = self:_create("TextLabel", {
        Size = UDim2.new(0.30, 0, 1, 0),
        Position = UDim2.new(0.44, 0, 0, 0),
        BackgroundTransparency = 1,
        Text = "—",
        TextColor3 = Theme.Text,
        Font = Enum.Font.Gotham,
        TextSize = 10,
        TextXAlignment = Enum.TextXAlignment.Center,
    }, addRow)

    local addBtn = self:_create("TextButton", {
        Size = UDim2.new(0.24, 0, 1, 0),
        Position = UDim2.new(0.76, 0, 0, 0),
        BackgroundColor3 = Theme.Accent,
        BorderSizePixel = 0,
        Text = "Add",
        TextColor3 = Theme.Text,
        Font = Enum.Font.GothamBold,
        TextSize = 10,
        AutoButtonColor = false,
    }, addRow)
    Instance.new("UICorner", addBtn).CornerRadius = UDim.new(0, 5)
    self._maid:GiveTask(addBtn.MouseButton1Click:Connect(function()
        self:_addSelectedPlayer()
    end))

    -- lista de protegidos
    local listFrame = self:_create("Frame", {
        Size = UDim2.new(1, 0, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        BackgroundTransparency = 1,
    }, sec)
    local listLayout = Instance.new("UIListLayout")
    listLayout.Padding = UDim.new(0, 3)
    listLayout.Parent = listFrame
    self._whitelistList = listFrame

    self:_button(sec, "Clear Manual Whitelist", Theme.Danger, function()
        self._deps.whitelist:ClearManual()
    end)

    -- subscribe
    self._deps.whitelist:OnChanged(function()
        task.spawn(function() self:_refreshWhitelist() end)
    end)
end

function UIController:_cyclePlayer()
    local players = {}
    for _, p in ipairs(Services.Players:GetPlayers()) do
        if p ~= LocalPlayer then
            table.insert(players, p)
        end
    end
    if #players == 0 then
        self._playerCycleList = {}
        self._playerCycle = 0
        self._cycleLabel.Text = "None"
        return
    end
    self._playerCycleList = players
    self._playerCycle = (self._playerCycle % #players) + 1
    self._cycleLabel.Text = players[self._playerCycle].Name
end

function UIController:_addSelectedPlayer()
    if self._playerCycleList[self._playerCycle] then
        local p = self._playerCycleList[self._playerCycle]
        self._deps.whitelist:AddManual(p, "Manual Whitelist")
    end
end

function UIController:_refreshWhitelist()
    if not self._whitelistList then return end
    for _, child in ipairs(self._whitelistList:GetChildren()) do
        if child:IsA("Frame") then child:Destroy() end
    end

    local entries = self._deps.whitelist:GetEntries()
    if #entries == 0 then
        self:_create("TextLabel", {
            Size = UDim2.new(1, 0, 0, 18),
            BackgroundTransparency = 1,
            Text = "Nenhum jogador protegido",
            TextColor3 = Theme.TextDim,
            Font = Enum.Font.Gotham,
            TextSize = 10,
            TextXAlignment = Enum.TextXAlignment.Left,
        }, self._whitelistList)
        return
    end

    for _, e in ipairs(entries) do
        local row = self:_create("Frame", {
            Size = UDim2.new(1, 0, 0, 22),
            BackgroundTransparency = 1,
        }, self._whitelistList)

        local nameText = e.player and e.player.Name or ("#" .. tostring(e.userId))
        local prefix = e.local and "[ME] " or (e.manual and "[MAN] " or "[AUTO] ")
        local nameLabel = self:_create("TextLabel", {
            Size = UDim2.new(0.60, 0, 1, 0),
            BackgroundTransparency = 1,
            Text = prefix .. nameText,
            TextColor3 = e.local and Theme.AccentLight or (e.manual and Theme.Warning or Theme.Text),
            Font = Enum.Font.GothamBold,
            TextSize = 10,
            TextXAlignment = Enum.TextXAlignment.Left,
        }, row)

        self:_create("TextLabel", {
            Size = UDim2.new(0.40, 0, 1, 0),
            Position = UDim2.new(0.60, 0, 0, 0),
            BackgroundTransparency = 1,
            Text = e.reason,
            TextColor3 = Theme.TextDim,
            Font = Enum.Font.Gotham,
            TextSize = 9,
            TextXAlignment = Enum.TextXAlignment.Right,
            TextTruncate = Enum.TextTruncate.AtEnd,
        }, row)
    end
end

function UIController:_buildSettingsSection()
    local sec = self:_section("SETTINGS")

    local durationRow = self:_row(sec)
    self:_label(durationRow, "Reset Duration")
    self._durationLabel = self:_value(durationRow, "1.0s")
    self._durationValues = {0.5, 1.0, 2.0, 3.0, 5.0}
    self._durationIdx = 2
    self._maid:GiveTask(durationRow.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            self._durationIdx = (self._durationIdx % #self._durationValues) + 1
            local v = self._durationValues[self._durationIdx]
            self._durationLabel.Text = string.format("%.1fs", v)
            self._deps.setDuration(v)
        end
    end))

    local startRow = self:_row(sec)
    self:_label(startRow, "Start Studs")
    self._startLabel = self:_value(startRow, "5")
    self._startValues = {-5, 0, 5, 10, 15, 20}
    self._startIdx = 3
    self._maid:GiveTask(startRow.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            self._startIdx = (self._startIdx % #self._startValues) + 1
            local v = self._startValues[self._startIdx]
            self._startLabel.Text = tostring(v)
            self._deps.setStartStuds(v)
        end
    end))

    local delayRow = self:_row(sec)
    self:_label(delayRow, "Loop Delay")
    self._delayLabel = self:_value(delayRow, "1.0s")
    self._delayValues = {0, 0.5, 1.0, 2.0, 3.0}
    self._delayIdx = 3
    self._maid:GiveTask(delayRow.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            self._delayIdx = (self._delayIdx % #self._delayValues) + 1
            local v = self._delayValues[self._delayIdx]
            self._delayLabel.Text = string.format("%.1fs", v)
            self._deps.setLoopDelay(v)
        end
    end))

    local autoRow = self:_row(sec)
    self:_label(autoRow, "Auto Whitelist")
    self._autoWLBtn = self:_create("TextButton", {
        Size = UDim2.new(0, 46, 0, 22),
        Position = UDim2.new(1, -46, 0.5, -11),
        BackgroundColor3 = Theme.Accent,
        BorderSizePixel = 0,
        Text = "ON",
        TextColor3 = Theme.Text,
        Font = Enum.Font.GothamBold,
        TextSize = 10,
        AutoButtonColor = false,
    }, autoRow)
    Instance.new("UICorner", self._autoWLBtn).CornerRadius = UDim.new(0, 5)
    self._autoWL = true
    self._maid:GiveTask(self._autoWLBtn.MouseButton1Click:Connect(function()
        self._autoWL = not self._autoWL
        self._autoWLBtn.Text = self._autoWL and "ON" or "OFF"
        self._autoWLBtn.BackgroundColor3 = self._autoWL and Theme.Accent or Theme.SurfaceLight
        self._deps.setAutoWhitelist(self._autoWL)
    end))

    local pauseRow = self:_row(sec)
    self:_label(pauseRow, "Pause if Detection Fails")
    self._pauseBtn = self:_create("TextButton", {
        Size = UDim2.new(0, 46, 0, 22),
        Position = UDim2.new(1, -46, 0.5, -11),
        BackgroundColor3 = Theme.Accent,
        BorderSizePixel = 0,
        Text = "ON",
        TextColor3 = Theme.Text,
        Font = Enum.Font.GothamBold,
        TextSize = 10,
        AutoButtonColor = false,
    }, pauseRow)
    Instance.new("UICorner", self._pauseBtn).CornerRadius = UDim.new(0, 5)
    self._pauseDetection = true
    self._maid:GiveTask(self._pauseBtn.MouseButton1Click:Connect(function()
        self._pauseDetection = not self._pauseDetection
        self._pauseBtn.Text = self._pauseDetection and "ON" or "OFF"
        self._pauseBtn.BackgroundColor3 = self._pauseDetection and Theme.Accent or Theme.SurfaceLight
        self._deps.setPauseDetection(self._pauseDetection)
    end))
end

function UIController:_buildExtensionsSection()
    local sec = self:_section("EXTENSIONS", "Espaço reservado para módulos adicionais")
    local list = self:_create("Frame", {
        Size = UDim2.new(1, 0, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        BackgroundTransparency = 1,
    }, sec)
    self._extensionList = list
    self:_refreshExtensions()
end

function UIController:_refreshExtensions()
    for _, child in ipairs(self._extensionList:GetChildren()) do
        if child:IsA("TextLabel") then child:Destroy() end
    end
    local exts = self._extensionRegistry:GetAll()
    local hasAny = false
    for name, _ in pairs(exts) do
        hasAny = true
        self:_create("TextLabel", {
            Size = UDim2.new(1, 0, 0, 18),
            BackgroundTransparency = 1,
            Text = "• " .. name,
            TextColor3 = Theme.Text,
            Font = Enum.Font.Gotham,
            TextSize = 10,
            TextXAlignment = Enum.TextXAlignment.Left,
        }, self._extensionList)
    end
    if not hasAny then
        self:_create("TextLabel", {
            Size = UDim2.new(1, 0, 0, 18),
            BackgroundTransparency = 1,
            Text = "Nenhuma extensão registrada",
            TextColor3 = Theme.TextDim,
            Font = Enum.Font.Gotham,
            TextSize = 10,
            TextXAlignment = Enum.TextXAlignment.Left,
        }, self._extensionList)
    end
end

function UIController:_setOpen(v)
    self._open = v
    self._window.Visible = v
end

function UIController:UpdateStatus(info)
    if self._roleLabel then
        self._roleLabel.Text = info.localRole or "—"
    end
    if self._stateLabel then
        self._stateLabel.Text = info.roundState or "—"
    end
    if self._murdererLabel then
        self._murdererLabel.Text = info.murdererName or "—"
    end
    if self._detectionLabel then
        self._detectionLabel.Text = info.detectionOK and "OK" or "FALHA"
        self._detectionLabel.TextColor3 = info.detectionOK and Theme.AccentLight or Theme.Warning
    end
end

function UIController:Destroy()
    self._maid:Destroy()
end

--==============================================================================
-- 12. MAIN
--==============================================================================
local roleDetector      = RoleDetector.new()
local whitelist         = WhitelistManager.new()
local randomSelector    = RandomSelector.new()
local roundObserver     = RoundObserver.new()
local localPlayerGuard  = LocalPlayerGuard.new(whitelist, Maid.new())
local resetEngine       = ResetEngine.new(whitelist)
local extensions        = ExtensionRegistry.new()

local autoWhitelistEnabled = true
local pauseDetection       = true
local loopDelay            = 1.0
local loopEnabled          = false
local loopThread           = nil
local resetAllThread       = nil
local destroyed            = false

--==============================================================================
-- SYNC LOOP
--==============================================================================
local function syncWhitelist(localRole, murderer)
    local desired = {}
    desired[LocalPlayer.UserId] = "Local Player (Immutable)"

    if autoWhitelistEnabled then
        if localRole == "Murderer" then
            local picked = randomSelector:GetProtectedTarget(LocalPlayer, roundObserver:GetRoundId())
            if picked then
                desired[picked.UserId] = "Random Protected (Round)"
            end
        else
            if murderer then
                desired[murderer.UserId] = "Murderer (Round)"
            end
        end
    end

    whitelist:ReconcileAuto(desired)
end

local function syncLoop()
    while not destroyed do
        roleDetector:Invalidate()
        local localRole = roleDetector:GetLocalRole()
        local murderer  = roleDetector:FindMurderer()
        local detection = roleDetector:IsDetectionReliable()

        roundObserver:Update(murderer ~= nil)
        syncWhitelist(localRole, murderer)

        if self_updateStatus then
            -- atualiza UI
            self_updateStatus({
                localRole    = localRole or "—",
                murdererName = murderer and murderer.Name or "—",
                roundState   = roundObserver:GetState(),
                detectionOK  = detection,
            })
        end

        task.wait(0.5)
    end
end

--==============================================================================
-- ACTIONS
--==============================================================================
local function canRunAuto()
    if pauseDetection and not roleDetector:IsDetectionReliable() then
        return false
    end
    return true
end

local function doResetAll()
    if resetAllThread then return end
    resetAllThread = task.spawn(function()
        if not canRunAuto() then
            Notify("Reset Player", "Detecção de papéis falhou. Ação pausada.", 3)
            resetAllThread = nil
            return
        end
        for _, player in ipairs(Services.Players:GetPlayers()) do
            if destroyed or not resetAllThread then break end
            if player ~= LocalPlayer and not whitelist:IsWhitelisted(player) then
                if resetEngine:Reset(player) then
                    task.wait(0.1)
                end
            end
        end
        resetAllThread = nil
    end)
end

local function doResetMurderer()
    local m = roleDetector:FindMurderer()
    if not m then
        Notify("Reset Player", "Nenhum Murderer detectado.", 2)
        return
    end
    if m == LocalPlayer then
        Notify("Reset Player", "Você é o Murderer — impossível resetar a si mesmo.", 2)
        return
    end
    task.spawn(function() resetEngine:Reset(m, true) end)
end

local function doResetSheriff()
    local s = roleDetector:FindSheriff()
    if not s then
        Notify("Reset Player", "Nenhum Sheriff detectado.", 2)
        return
    end
    if s == LocalPlayer then
        Notify("Reset Player", "Você é o Sheriff — impossível resetar a si mesmo.", 2)
        return
    end
    task.spawn(function() resetEngine:Reset(s, true) end)
end

local function setLoopEnabled(v)
    loopEnabled = v
    if v then
        if loopThread then return end
        loopThread = task.spawn(function()
            while loopEnabled and not destroyed do
                if canRunAuto() then
                    for _, player in ipairs(Services.Players:GetPlayers()) do
                        if not loopEnabled or destroyed then break end
                        if player ~= LocalPlayer and not whitelist:IsWhitelisted(player) then
                            resetEngine:Reset(player)
                        end
                        task.wait(0.1)
                    end
                end
                task.wait(loopDelay)
            end
            loopThread = nil
        end)
    else
        if loopThread then
            task.cancel(loopThread)
            loopThread = nil
        end
    end
end

--==============================================================================
-- UI
--==============================================================================
local ui = UIController.new({
    whitelist    = whitelist,
    extensions   = extensions,
    onResetAll   = doResetAll,
    onResetMurderer = doResetMurderer,
    onResetSheriff  = doResetSheriff,
    onLoopToggle = setLoopEnabled,
    setDuration  = function(v) resetEngine:SetDuration(v) end,
    setStartStuds = function(v) resetEngine:SetStartStuds(v) end,
    setLoopDelay = function(v) loopDelay = v end,
    setAutoWhitelist = function(v) autoWhitelistEnabled = v end,
    setPauseDetection = function(v) pauseDetection = v end,
})

-- hook UI status update
self_updateStatus = function(info) ui:UpdateStatus(info) end

--==============================================================================
-- CLEANUP GLOBAL
--==============================================================================
local globalMaid = Maid.new()
globalMaid:GiveTask(function()
    destroyed = true
    resetEngine:Destroy()
    ui:Destroy()
    setLoopEnabled(false)
    if resetAllThread then task.cancel(resetAllThread) end
    pcall(function()
        Services.Workspace.FallenPartsDestroyHeight = -500
    end)
end)

-- Garante que o ciclo nunca para mesmo após round end
roundObserver:OnChanged(function(ev)
    if ev == "roundEnd" or ev == "roundStart" then
        -- limpa seleções/entradas automáticas antigas; sync loop re-adiciona
        randomSelector:Reset()
        whitelist:ReconcileAuto({
            [LocalPlayer.UserId] = "Local Player (Immutable)",
        })
    end
end)

--==============================================================================
-- START
--==============================================================================
localPlayerGuard:Start()
syncLoop()

Notify("Reset Player", "Script independente carregado.", 3)