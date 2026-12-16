-- ASIA EPEX | Pixel Dinosaur Auto Farm
-- Phiên bản: 3.8 (Delta) - đi bộ tránh vách đá và mặt nước, giữ nút SWIM UP (MouseButton1Down/Up) khi lỡ xuống nước
-- Uống: gọi trực tiếp Drink(Vector3 mặt nước), đứng trên BỜ chứ không lao xuống nước
-- Ăn: tự học bằng cách theo dõi lúc Hunger TĂNG THẬT
-- Quay về vị trí cũ sau khi xong, tự cứu lên mặt nước khi oxy thấp
-- Mới: TỰ VỆ khi treo (né người chơi lại gần, né khi mất máu/bị tấn công, điểm an toàn, whitelist)

-- [1] CLEANUP & BIẾN CHUNG
local genv = (typeof(getgenv) == "function" and getgenv()) or _G
if genv.AsiaEpex_Cleanup then pcall(genv.AsiaEpex_Cleanup) end

local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")
local TweenService = game:GetService("TweenService")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TeleportService = game:GetService("TeleportService")
local PathfindingService = game:GetService("PathfindingService")
local LocalPlayer = Players.LocalPlayer

local Rayfield
local Alive = true
local currentTween
local noclipConn
local savedCollide = {}
local hoverBV            -- BodyVelocity giữ con lơ lửng trên không
local parkGround         -- độ cao mặt đất đã nhớ tại chỗ đỗ
local FlyTo, Land        -- khai báo trước, gán ở phần dưới

local function GetRoot()
    local char = LocalPlayer.Character
    return char and char:FindFirstChild("HumanoidRootPart")
end

-- Giữ nhân vật đứng yên trên không (triệt tiêu trọng lực). Instance nằm trên nhân vật
-- nên nếu script bị tắt đột ngột con vẫn lơ lửng, không rơi.
local function SetHover(on)
    if on then
        local root = GetRoot()
        if not root then return end
        if hoverBV and hoverBV.Parent == root then return end
        if hoverBV then hoverBV:Destroy() end
        local bv = Instance.new("BodyVelocity")
        bv.Name = "AsiaHover"
        bv.Velocity = Vector3.zero
        bv.MaxForce = Vector3.new(1e9, 1e9, 1e9)
        bv.Parent = root
        hoverBV = bv
    else
        if hoverBV then
            hoverBV:Destroy()
            hoverBV = nil
        end
    end
end

local function Hovering()
    return hoverBV ~= nil and hoverBV.Parent ~= nil
end

local function SetNoclip(on)
    if on then
        if noclipConn then return end
        noclipConn = RunService.Stepped:Connect(function()
            local char = LocalPlayer.Character
            if not char then return end
            for _, p in ipairs(char:GetDescendants()) do
                if p:IsA("BasePart") then
                    if savedCollide[p] == nil then savedCollide[p] = p.CanCollide end
                    p.CanCollide = false
                end
            end
            local root = char:FindFirstChild("HumanoidRootPart")
            if root then root.AssemblyLinearVelocity = Vector3.zero end
        end)
    else
        if noclipConn then
            noclipConn:Disconnect()
            noclipConn = nil
        end
        for p, original in pairs(savedCollide) do
            if p.Parent then p.CanCollide = original end
        end
        savedCollide = {}
    end
end

local walkToken = 0 -- mỗi lần tăng giá trị này thì mọi chuyến đi bộ đang chạy sẽ dừng
local cancelToken = 0 -- chỉ tăng khi bị hủy từ bên ngoài (để chuyến đi dài biết mình bị hủy chứ không phải bị kẹt)
local function CancelTween()
    walkToken = walkToken + 1
    cancelToken = cancelToken + 1
    local char0 = LocalPlayer.Character
    local hum0 = char0 and char0:FindFirstChildOfClass("Humanoid")
    local root0 = GetRoot()
    if hum0 and root0 then pcall(function() hum0:MoveTo(root0.Position) end) end -- dừng bước
    if currentTween then
        currentTween:Cancel()
        currentTween = nil
    end
    SetNoclip(false)
end

local function Cleanup()
    Alive = false
    CancelTween()
    if Hovering() and Land then task.spawn(Land) end -- hạ cánh trước khi dọn dẹp
    genv.AsiaEpex_OnCall = nil
    genv.AsiaEpex_BlockKick = false
    if Rayfield then pcall(function() Rayfield:Destroy() end) end
end
genv.AsiaEpex_Cleanup = Cleanup

-- [2] CONFIG & STATE
local Config = {
    StartPct = 60,       -- dưới mức % này thì bắt đầu ăn/uống
    StopPct = 95,        -- đạt mức % này thì dừng
    Speed = 35,          -- studs/giây khi bay bình thường
    RescueSpeed = 60,    -- studs/giây khi cứu lên mặt nước
    Fly = false,         -- (suy ra từ MoveMode) true chỉ khi ở chế độ bay
    Return = true,       -- quay về vị trí cũ sau khi xong
    OxygenMin = 7,       -- oxy <= mức này (và đang tụt) thì tự cứu lên mặt nước
    Interval = 1.5,      -- giây giữa các lần kiểm tra
    Shots = 6,           -- số lần gọi remote mỗi đợt
    ShotGap = 0.4,       -- giây giữa các lần gọi

    -- Di chuyển
    MoveMode = "walk",   -- "walk" đi bộ | "fly" bay | "none" đứng yên (chỉ gọi khi mục tiêu trong tầm)
    CallRangeDrink = 20, -- tầm gọi tối đa khi uống (đã đo: server chấp nhận tới ít nhất 90 studs)
    CallRangeEat = 12,   -- tầm gọi tối đa khi ăn (mặc định 12; nếu ăn không tăng Hunger thì hạ xuống 8)
    WalkTimeout = 90,    -- tối đa bao nhiêu giây cho một chuyến đi bộ
    EmergencyFly = false,-- cho phép bay khi khẩn cấp (chạy trốn / thiếu oxy) dù đang ở chế độ đi bộ
    Camp = true,         -- khi rảnh thì treo ở chỗ có cả nước lẫn thức ăn
    CampMaxGap = 60,     -- khoảng cách tối đa giữa nước và thức ăn để chọn làm chỗ treo (studs)
    CampSearch = 400,    -- bán kính tìm chỗ treo quanh con (studs); không thấy thì tự mở rộng gấp 2, rồi gấp 4
    LegLength = 150,     -- đi quãng đường dài thì chia thành các chặng tối đa bấy nhiêu studs

    -- Tự vệ
    Guard = true,        -- bật tự vệ khi đang treo
    ThreatRadius = 100,  -- người chơi khác lại gần trong bán kính này (studs) là nguy hiểm
    TargetClearRadius = 50, -- chỉ chọn nước/thức ăn không có người chơi khác đứng trong bán kính này (studs)
    HealthDropPct = 5,   -- mất >= % máu tối đa trong 0.5 giây thì coi là bị tấn công
    CombatTrigger = true,-- StatsFolder.InCombat = true cũng coi là bị tấn công
    FleeDistance = 200,  -- chạy xa bao nhiêu studs khi không có điểm an toàn
    FleeSpeed = 70,      -- studs/giây khi chạy trốn
    CalmTime = 8,        -- giây tạm dừng ăn/uống sau khi chạy trốn
    SafePoint = nil,     -- điểm an toàn do bạn đặt (nếu có)
    HopServer = false,   -- đổi server nếu phải chạy trốn 3 lần trong 60 giây

    -- Đỗ trên không
    Sky = true,          -- khi rảnh thì bay lên cao và lơ lửng ở đó
    SkyHeight = 150,     -- độ cao so với mặt đất (studs)

    -- Chống kick
    AntiAFK = true,      -- chống bị ngắt kết nối vì không thao tác (~20 phút)
    AntiKick = true,     -- chặn lệnh LocalPlayer:Kick() do script phía client của game gọi
    AutoRejoin = true,   -- tự vào lại game khi bị ngắt kết nối
    ScriptFile = "AsiaEpex.lua", -- tên file script trong thư mục workspace của Delta (để tự chạy lại sau khi vào lại)

    -- Thức ăn
    Diet = "Tự động"     -- "Tự động" | "Thịt" | "Cỏ"
}

local State = { AutoDrink = false, AutoEat = false }
local Whitelist = {}     -- tên người chơi được bỏ qua (bạn bè, cùng nhóm)

local drinking, eating = false, false
local homePos = nil      -- vị trí xuất phát của chuyến đi ăn/uống
local emergency = false  -- đang cứu oxy hoặc đang chạy trốn
local calmUntil = 0      -- trước thời điểm này thì không ăn/uống
local fleeTimes = {}
local badUntil = { meat = 0, plant = 0 } -- loại thức ăn con không ăn được (tạm bỏ qua đến thời điểm này)
local campDirty = false -- true khi một thức ăn vừa bị đánh dấu hết: cần tìm lại khu treo
local failCount = { meat = 0, plant = 0 } -- số lần liên tiếp ăn mà Hunger không tăng (theo loại)

-- Mục tiêu đã hết thức ăn / không ăn được: bỏ qua một thời gian rồi mới thử lại
local deadTargets = setmetatable({}, { __mode = "k" })
local function IsDead(inst)
    local t = deadTargets[inst]
    return t ~= nil and os.clock() < t
end
local function MarkDead(inst, seconds)
    if inst then deadTargets[inst] = os.clock() + (seconds or 120) end
end

LocalPlayer.CharacterAdded:Connect(function()
    if not Alive then return end
    homePos = nil
    drinking, eating = false, false
    emergency = false
    calmUntil = 0
    hoverBV = nil
    parkGround = nil
    badUntil = { meat = 0, plant = 0 }
    failCount = { meat = 0, plant = 0 }
    deadTargets = setmetatable({}, { __mode = "k" })
end)

-- [3] TỰ HỌC CÁCH ĂN
-- Hook ghi lại các remote game gọi (bỏ qua remote nhiễu). Khi Hunger tăng thật,
-- remote được gọi nhiều nhất trong 2 giây trước đó sẽ được học là "cách ăn".
genv.AsiaEpex_Learned2 = genv.AsiaEpex_Learned2 or {}
local Learned = genv.AsiaEpex_Learned2
local IGNORE = {
    Stamina = true, Dust = true, DustCloud = true, Splash = true, Grow = true,
    MoveState = true, MoveFish = true, HeadLook = true, NeckLook = true, Drink = true
}
local recent = {}
local statusLabel

local function Describe(entry)
    local t = {}
    for i = 1, entry.n do
        local d = entry.args[i]
        if d.kind == "inst" then
            t[i] = "Inst:" .. d.name
        elseif d.kind == "vec" then
            t[i] = "Vector3"
        else
            t[i] = typeof(d.value) .. ":" .. tostring(d.value)
        end
    end
    return entry.via .. "(" .. table.concat(t, ", ") .. ")"
end

local function UpdateStatus()
    local f = "có sẵn, không cần học (thịt: EatMeat, cỏ: Eat)"
    if statusLabel then
        pcall(function() statusLabel:Set("Uống: tự động | Ăn: " .. f) end)
    end
end

local HttpService = game:GetService("HttpService")
local FOOD_FILE = "AsiaEpex_food.json"
local lastSaved

-- Lưu cách ăn đã học ra file để các lần sau không phải học lại
local function SaveFood()
    local f = Learned.food
    if not f then return end
    local args = {}
    for i = 1, f.n do
        local d = f.args[i]
        if d.kind == "inst" then
            args[i] = { kind = "inst", name = d.name }
        elseif d.kind == "vec" then
            args[i] = { kind = "vec" }
        elseif type(d.value) == "string" or type(d.value) == "number" or type(d.value) == "boolean" then
            args[i] = { kind = "val", value = d.value }
        else
            return -- có tham số không lưu được (bảng, CFrame...), bỏ qua
        end
    end
    pcall(function()
        local encoded = HttpService:JSONEncode({ via = f.via, method = f.method, n = f.n, args = args })
        if encoded ~= lastSaved then
            lastSaved = encoded
            writefile(FOOD_FILE, encoded)
        end
    end)
end

-- Nạp lại cách ăn đã lưu (nếu có)
local function LoadFood()
    if Learned.food then return end
    pcall(function()
        if not (isfile and isfile(FOOD_FILE)) then return end
        local data = HttpService:JSONDecode(readfile(FOOD_FILE))
        local events = ReplicatedStorage:FindFirstChild("Events")
        local remote = events and events:FindFirstChild(data.via)
        if not remote then return end
        local list = {}
        for i = 1, data.n do
            local a = data.args[i]
            if a.kind == "inst" then
                list[i] = { kind = "inst", name = a.name }
            elseif a.kind == "vec" then
                list[i] = { kind = "vec", value = Vector3.zero }
            else
                list[i] = { kind = "val", value = a.value }
            end
        end
        Learned.food = { remote = remote, method = data.method, n = data.n, args = list, via = data.via }
    end)
end

local function Learn(c)
    local list = {}
    for i = 1, c.args.n do
        local v = c.args[i]
        if typeof(v) == "Instance" then
            list[i] = { kind = "inst", name = v.Name, inst = v }
        elseif typeof(v) == "Vector3" then
            list[i] = { kind = "vec", value = v }
        else
            list[i] = { kind = "val", value = v }
        end
    end
    Learned.food = { remote = c.remote, method = c.method, n = c.args.n, args = list, via = c.name }
    UpdateStatus()
    SaveFood()
end

genv.AsiaEpex_OnCall = function(remote, name, method, args)
    if not Alive or IGNORE[name] then return end
    local c = { t = os.clock(), remote = remote, name = name, method = method, args = args }
    table.insert(recent, c)
    if #recent > 40 then table.remove(recent, 1) end
    if name == "Eat" or name == "EatMeat" then Learn(c) end
end

local function OnHungerUp()
    local now = os.clock()
    local counts, lastOf = {}, {}
    for _, c in ipairs(recent) do
        if now - c.t <= 2 then
            counts[c.name] = (counts[c.name] or 0) + 1
            lastOf[c.name] = c
        end
    end
    local bestName, bestCount
    for n, k in pairs(counts) do
        if not bestCount or k > bestCount then bestName, bestCount = n, k end
    end
    if bestName then Learn(lastOf[bestName]) end
end

local function WatchHunger()
    local function attach(char)
        task.spawn(function()
            local hum = char:WaitForChild("Humanoid", 10)
            local sf = hum and hum:WaitForChild("StatsFolder", 10)
            local hv = sf and sf:WaitForChild("Hunger", 10)
            if not (hv and hv:IsA("ValueBase")) then return end
            local last = hv.Value
            hv.Changed:Connect(function(new)
                if Alive and type(new) == "number" and type(last) == "number" and new > last then
                    OnHungerUp()
                end
                last = new
            end)
        end)
    end
    if LocalPlayer.Character then attach(LocalPlayer.Character) end
    LocalPlayer.CharacterAdded:Connect(attach)
end
WatchHunger()

-- [4] ĐỌC CHỈ SỐ
local seenMax = {}
local function ReadStat(barName, statName)
    local gui = LocalPlayer:FindFirstChild("PlayerGui")
    local bar = gui and gui:FindFirstChild(barName, true)
    local label = bar and bar:FindFirstChild("Value", true)
    if label and label:IsA("TextLabel") then
        local c, m = string.match(label.Text, "(%d+)%s*/%s*(%d+)")
        if c then return tonumber(c), tonumber(m) end
    end
    local char = LocalPlayer.Character
    local hum = char and char:FindFirstChildOfClass("Humanoid")
    local sf = hum and hum:FindFirstChild("StatsFolder")
    local v = sf and sf:FindFirstChild(statName)
    if v and v:IsA("ValueBase") and type(v.Value) == "number" then
        seenMax[statName] = math.max(seenMax[statName] or 0, v.Value)
        return v.Value, seenMax[statName]
    end
end

local function ReadOxygen()
    local char = LocalPlayer.Character
    local hum = char and char:FindFirstChildOfClass("Humanoid")
    local sf = hum and hum:FindFirstChild("StatsFolder")
    local v = sf and sf:FindFirstChild("Oxygen")
    if v and v:IsA("ValueBase") and type(v.Value) == "number" then
        return v.Value
    end
end

local function ReadHealth()
    local c, m = ReadStat("HealthBar", "Health")
    if c then return c, m end
    local char = LocalPlayer.Character
    local hum = char and char:FindFirstChildOfClass("Humanoid")
    if hum then return hum.Health, hum.MaxHealth end
end

local function InCombat()
    local char = LocalPlayer.Character
    local hum = char and char:FindFirstChildOfClass("Humanoid")
    local sf = hum and hum:FindFirstChild("StatsFolder")
    local v = sf and sf:FindFirstChild("InCombat")
    return v and v:IsA("ValueBase") and v.Value == true
end

-- [5] TÌM MỤC TIÊU & NGƯỜI CHƠI KHÁC
local function TopSurfacePoint(part, pos)
    local lp = part.CFrame:PointToObjectSpace(pos)
    local h = part.Size / 2
    local c = Vector3.new(
        math.clamp(lp.X, -h.X, h.X),
        h.Y,
        math.clamp(lp.Z, -h.Z, h.Z)
    )
    return part.CFrame:PointToWorldSpace(c)
end

local function WaterFolder()
    local map = Workspace:FindFirstChild("Map")
    return map and map:FindFirstChild("Water")
end

-- Vị trí của những người chơi khác (bỏ qua whitelist và người đã chết)
local function OtherPositions()
    local list = {}
    for _, p in ipairs(Players:GetPlayers()) do
        if p ~= LocalPlayer and not Whitelist[string.lower(p.Name)] then
            local char = p.Character
            local hrp = char and char:FindFirstChild("HumanoidRootPart")
            local hum = char and char:FindFirstChildOfClass("Humanoid")
            if hrp and (not hum or hum.Health > 0) then
                table.insert(list, hrp.Position)
            end
        end
    end
    return list
end

-- Một vị trí là "trống" nếu không có người chơi nào trong bán kính TargetClearRadius
local function IsClear(pos, others)
    for _, op in ipairs(others) do
        if (op - pos).Magnitude <= Config.TargetClearRadius then return false end
    end
    return true
end

-- Với mảng nước lớn (như biển): nếu điểm gần nhất có người, thử các điểm khác trên cùng mảng
local function ClearSurfacePoint(part, p, others)
    if IsClear(p, others) then return p end
    local root = GetRoot()
    local r = Config.TargetClearRadius + 10
    local best, bestD
    for k = 0, 7 do
        local a = math.rad(45 * k)
        local c = TopSurfacePoint(part, p + Vector3.new(math.cos(a) * r, 0, math.sin(a) * r))
        if IsClear(c, others) then
            local d = root and (c - root.Position).Magnitude or 0
            if not bestD or d < bestD then best, bestD = c, d end
        end
    end
    return best
end

-- Nước: Workspace > Map > Water > (nhiều Part tên "Water")
-- avoidPlayers = true: chỉ chọn điểm mặt nước gần nhất KHÔNG có người đứng cạnh
local function NearestWater(avoidPlayers)
    local root = GetRoot()
    local folder = WaterFolder()
    if not (root and folder) then return end
    local others = avoidPlayers and OtherPositions() or nil
    local best, bestPos, bestD = nil, nil, math.huge
    for _, o in ipairs(folder:GetDescendants()) do
        if o.Name == "Water" and o:IsA("BasePart") and not (avoidPlayers and IsDead(o)) then
            local p = TopSurfacePoint(o, root.Position)
            if others then p = ClearSurfacePoint(o, p, others) end
            if p then
                local d = (p - root.Position).Magnitude
                if d < bestD then best, bestPos, bestD = o, p, d end
            end
        end
    end
    return best, bestPos
end

-- Điểm đứng trên BỜ, cách mép nước ~6 studs về phía mình đang đứng, dò mặt đất bằng raycast
local function ShoreStandPoint(waterPos)
    local root = GetRoot()
    local from = root and root.Position or waterPos
    local flat = Vector3.new(from.X - waterPos.X, 0, from.Z - waterPos.Z)
    local dir = flat.Magnitude > 0.1 and flat.Unit or Vector3.new(1, 0, 0)
    local p = waterPos + dir * 6

    local params = RaycastParams.new()
    params.FilterType = Enum.RaycastFilterType.Exclude
    params.IgnoreWater = true
    local ex = {}
    if LocalPlayer.Character then table.insert(ex, LocalPlayer.Character) end
    local wf = WaterFolder()
    if wf then table.insert(ex, wf) end
    params.FilterDescendantsInstances = ex

    local hit = Workspace:Raycast(Vector3.new(p.X, waterPos.Y + 80, p.Z), Vector3.new(0, -160, 0), params)
    if hit then
        return Vector3.new(p.X, hit.Position.Y, p.Z)
    end
    return Vector3.new(p.X, waterPos.Y, p.Z)
end

-- Thịt: Workspace > Map > ... > Corpse (Model) > Meat (NumberValue = lượng thịt còn lại)
local function NearestMeat(avoidPlayers)
    local root = GetRoot()
    local map = Workspace:FindFirstChild("Map")
    if not (root and map) then return end
    local others = avoidPlayers and OtherPositions() or nil
    local bestVal, bestModel, bestPos, bestD = nil, nil, nil, math.huge
    for _, o in ipairs(map:GetDescendants()) do
        if o.Name == "Meat" and o:IsA("ValueBase") and type(o.Value) == "number" and o.Value > 0 then
            local model = o.Parent
            local pos
            if model and model:IsA("Model") then
                pos = model:GetPivot().Position
            elseif model and model:IsA("BasePart") then
                pos = model.Position
            end
            if pos and not IsDead(model) and (not others or IsClear(pos, others)) then
                local d = (pos - root.Position).Magnitude
                if d < bestD then bestVal, bestModel, bestPos, bestD = o, model, pos, d end
            end
        end
    end
    return bestVal, bestModel, bestPos
end

-- Cây/cỏ: một Part tên "Leaf" nằm trong vật tên "Edible" (tìm được bằng Dex)
local plantCache, plantCacheAt = {}, 0
local function NearestPlant(avoidPlayers)
    local root = GetRoot()
    if not root then return end
    if os.clock() - plantCacheAt > 10 then
        plantCacheAt = os.clock()
        plantCache = {}
        for _, o in ipairs(Workspace:GetDescendants()) do
            if o.Name == "Leaf" and o:IsA("BasePart") and o.Parent and o.Parent.Name == "Edible" then
                table.insert(plantCache, o)
            end
        end
    end
    local others = avoidPlayers and OtherPositions() or nil
    local best, bestD = nil, math.huge
    for _, leaf in ipairs(plantCache) do
        if leaf.Parent and leaf.Transparency < 0.95 and not IsDead(leaf) and (not others or IsClear(leaf.Position, others)) then
            local d = (leaf.Position - root.Position).Magnitude
            if d < bestD then best, bestD = leaf, d end
        end
    end
    return best, best and best.Position, bestD
end

-- Người chơi khác gần một vị trí (bỏ qua người trong whitelist)
local function NearestOtherPlayer(pos)
    local best, bestPos, bestD = nil, nil, math.huge
    for _, p in ipairs(Players:GetPlayers()) do
        if p ~= LocalPlayer and not Whitelist[string.lower(p.Name)] then
            local char = p.Character
            local hrp = char and char:FindFirstChild("HumanoidRootPart")
            local hum = char and char:FindFirstChildOfClass("Humanoid")
            if hrp and (not hum or hum.Health > 0) then
                local d = (hrp.Position - pos).Magnitude
                if d < bestD then best, bestPos, bestD = p, hrp.Position, d end
            end
        end
    end
    return best, bestPos, bestD
end

local function ThreatNear(pos)
    local _, _, d = NearestOtherPlayer(pos)
    return d <= Config.ThreatRadius
end

-- Tìm điểm chạy trốn trên mặt đất liền (không phải nước), ngược hướng với mối đe dọa
local function FindFleePoint(from, threatPos)
    local away = Vector3.new(from.X - threatPos.X, 0, from.Z - threatPos.Z)
    if away.Magnitude < 0.1 then away = Vector3.new(1, 0, 0) end
    away = away.Unit

    local params = RaycastParams.new()
    params.FilterType = Enum.RaycastFilterType.Exclude
    local ex = {}
    if LocalPlayer.Character then table.insert(ex, LocalPlayer.Character) end
    params.FilterDescendantsInstances = ex
    local wf = WaterFolder()

    for _, deg in ipairs({ 0, 45, -45, 90, -90, 135, -135, 180 }) do
        local dir = CFrame.Angles(0, math.rad(deg), 0):VectorToWorldSpace(away)
        local p = from + dir * Config.FleeDistance
        local hit = Workspace:Raycast(Vector3.new(p.X, from.Y + 150, p.Z), Vector3.new(0, -400, 0), params)
        if hit and not (wf and hit.Instance:IsDescendantOf(wf)) then
            return Vector3.new(p.X, hit.Position.Y, p.Z)
        end
    end
    return nil
end

-- [6] BAY & GỌI REMOTE
FlyTo = function(pos, stopDist, speed)
    local root = GetRoot()
    if not root then return false end
    local dist = (pos - root.Position).Magnitude
    if dist <= stopDist then return true end

    SetHover(false) -- đang lơ lửng thì thả ra trước khi bay
    CancelTween()
    SetNoclip(true)
    local rot = root.CFrame - root.CFrame.Position
    local goal = CFrame.new(pos + Vector3.new(0, 3, 0)) * rot
    local tween = TweenService:Create(
        root,
        TweenInfo.new(dist / (speed or Config.Speed), Enum.EasingStyle.Linear),
        { CFrame = goal }
    )
    currentTween = tween
    tween:Play()
    local state = tween.Completed:Wait()
    -- chỉ dọn dẹp nếu chuyến bay này vẫn là chuyến hiện tại (tránh đè lên chuyến cứu hộ)
    if currentTween == tween then
        currentTween = nil
        SetNoclip(false)
    end
    return state == Enum.PlaybackState.Completed
end

-- Danh sách mảng nước (lưu đệm 30 giây)
local waterCache, waterCacheAt = {}, 0
local function WaterParts()
    if os.clock() - waterCacheAt > 30 then
        waterCacheAt = os.clock()
        waterCache = {}
        local folder = WaterFolder()
        if folder then
            for _, o in ipairs(folder:GetDescendants()) do
                if o.Name == "Water" and o:IsA("BasePart") then table.insert(waterCache, o) end
            end
        end
    end
    return waterCache
end

-- Một điểm có nằm DƯỚI mặt nước của mảng nước nào không (trong phạm vi ngang của mảng đó)
local function InWater(p)
    for _, o in ipairs(WaterParts()) do
        local lp = o.CFrame:PointToObjectSpace(p)
        local h = o.Size / 2
        if math.abs(lp.X) <= h.X and math.abs(lp.Z) <= h.Z and lp.Y <= h.Y + 0.5 then
            return true
        end
    end
    return false
end

-- Đường đi (chuỗi điểm) có băng qua nước không: lấy mẫu mỗi ~8 studs
local function CrossesWater(points, from)
    local prev = from
    for _, p in ipairs(points) do
        local seg = p - prev
        local steps = math.max(1, math.floor(seg.Magnitude / 8))
        for i = 1, steps do
            if InWater(prev + seg * (i / steps)) then return true end
        end
        prev = p
    end
    return false
end

-- Đi bộ tới gần một vị trí bằng cách di chuyển bình thường của nhân vật (có tính đường đi quanh vật cản).
-- Trả về true nếu tới nơi (cách đích <= stopDist theo mặt phẳng), false nếu bị hủy / kẹt / quá giờ.
local function WalkTo(pos, stopDist, allowWater)
    local char = LocalPlayer.Character
    local hum = char and char:FindFirstChildOfClass("Humanoid")
    local root = GetRoot()
    if not (hum and root) then return false end

    local function flat(a, b)
        return Vector3.new(a.X - b.X, 0, a.Z - b.Z).Magnitude
    end
    if flat(root.Position, pos) <= stopDist then return true end

    walkToken = walkToken + 1
    local token = walkToken
    local startT = os.clock()

    for _ = 1, 3 do -- kẹt thì tính lại đường, tối đa 3 lần
        local r0 = GetRoot()
        if not r0 then return false end

        -- tính đường theo kích thước thật của con (con to cần lối đi rộng hơn)
        local size = char:GetExtentsSize()
        local radius = math.clamp(math.min(size.X, size.Z) / 2, 2, 10)
        local height = math.clamp(size.Y, 4, 18)

        local points
        pcall(function()
            local path = PathfindingService:CreatePath({ AgentRadius = radius, AgentHeight = height, AgentCanJump = false })
            path:ComputeAsync(r0.Position, pos)
            if path.Status == Enum.PathStatus.Success then
                points = {}
                for _, wp in ipairs(path:GetWaypoints()) do
                    table.insert(points, wp.Position)
                end
            end
        end)

        if not points then
            -- không có đường đi: chỉ đi thẳng khi rất gần, còn xa thì coi như không tới được
            -- (đi thẳng sẽ đâm vào vách đá và kẹt)
            if flat(r0.Position, pos) > 15 then return false end
            points = { pos }
        end

        -- đường băng qua nước thì bỏ (đi xuống nước sẽ chìm và mất oxy)
        if not allowWater and CrossesWater(points, r0.Position) then return false end

        local stuck = false
        local lastPos, lastMove = r0.Position, os.clock()
        for _, p in ipairs(points) do
            hum:MoveTo(p)
            while true do
                if walkToken ~= token or not Alive then return false end
                local r = GetRoot()
                if not r then return false end

                if flat(r.Position, pos) <= stopDist then
                    hum:MoveTo(r.Position)
                    return true
                end
                if flat(r.Position, p) <= 4 then break end

                if (r.Position - lastPos).Magnitude > 1.5 then
                    lastPos, lastMove = r.Position, os.clock()
                end
                if os.clock() - startT > Config.WalkTimeout then
                    hum:MoveTo(r.Position)
                    return false
                end
                if os.clock() - lastMove > 4 then -- 4 giây gần như không nhúc nhích: kẹt
                    stuck = true
                    break
                end

                hum:MoveTo(p) -- MoveTo tự hết hiệu lực sau một lúc nên gọi lại đều đặn
                task.wait(0.25)
            end
            if stuck then break end
        end

        local r = GetRoot()
        if r then hum:MoveTo(r.Position) end -- dừng bước
        if not stuck then return true end
    end
    return false
end

-- Điểm trên đất liền (không phải mặt nước) bên dưới một vị trí, dùng để chọn chặng đi
local function LegGround(p)
    local params = RaycastParams.new()
    params.FilterType = Enum.RaycastFilterType.Exclude
    local ex = {}
    if LocalPlayer.Character then table.insert(ex, LocalPlayer.Character) end
    params.FilterDescendantsInstances = ex
    local hit = Workspace:Raycast(p + Vector3.new(0, 80, 0), Vector3.new(0, -300, 0), params)
    local wf = WaterFolder()
    if hit and not (wf and hit.Instance:IsDescendantOf(wf)) then
        return hit.Position
    end
    return nil
end

-- Đi bộ quãng đường dài: chia thành các chặng ngắn, mỗi chặng chọn điểm trên đất liền
-- và thử lệch hướng nếu bị kẹt (vật cản, mặt nước). Bị hủy từ bên ngoài thì dừng ngay.
local function WalkFar(pos, stopDist)
    local ct = cancelToken
    for _ = 1, 40 do
        local root = GetRoot()
        if not root then return false end
        local dx, dz = pos.X - root.Position.X, pos.Z - root.Position.Z
        local flat = math.sqrt(dx * dx + dz * dz)
        if flat <= stopDist then return true end
        if flat <= Config.LegLength then
            return WalkTo(pos, stopDist)
        end

        local dir = Vector3.new(dx, 0, dz).Unit
        local moved = false
        for _, deg in ipairs({ 0, 30, -30, 60, -60, 90, -90 }) do
            local d = CFrame.Angles(0, math.rad(deg), 0):VectorToWorldSpace(dir)
            local g = LegGround(root.Position + d * Config.LegLength)
            if g and math.abs(g.Y - root.Position.Y) <= 30 then -- bỏ điểm nằm trên vách / dưới vực
                if WalkTo(g, 6) then
                    moved = true
                    break
                end
                if cancelToken ~= ct or not Alive then return false end
            end
        end
        if not moved then return false end
    end
    return false
end

-- Di chuyển theo chế độ đã chọn
local function Travel(pos, stopDist, speed)
    if Config.MoveMode == "fly" then
        return FlyTo(pos, stopDist, speed)
    elseif Config.MoveMode == "walk" then
        return WalkFar(pos, stopDist)
    end
    return true -- "none": không di chuyển
end

-- Khẩn cấp (chạy trốn / thiếu oxy) có được bay không
local function CanEmergencyFly()
    return Config.MoveMode == "fly" or Config.EmergencyFly
end

local function GroundBelow(pos)
    local params = RaycastParams.new()
    params.FilterType = Enum.RaycastFilterType.Exclude
    local ex = {}
    if LocalPlayer.Character then table.insert(ex, LocalPlayer.Character) end
    params.FilterDescendantsInstances = ex
    local hit = Workspace:Raycast(pos, Vector3.new(0, -3000, 0), params)
    return hit and hit.Position
end

-- Đỗ trên không: bay lên cao rồi giữ nguyên vị trí
local function Park()
    if not (Config.Sky and Config.Fly) then return end
    local root = GetRoot()
    if not root or Hovering() then return end

    local pos = root.Position
    local ground = GroundBelow(pos)
    local gy
    if ground then
        gy = ground.Y
    elseif parkGround and Vector3.new(pos.X - parkGround.X, 0, pos.Z - parkGround.Z).Magnitude < 30 then
        gy = parkGround.Y -- địa hình phía dưới chưa tải (streaming), dùng độ cao đã nhớ
    else
        gy = pos.Y
    end
    parkGround = Vector3.new(pos.X, gy, pos.Z)

    local targetY = gy + Config.SkyHeight
    if pos.Y < targetY - 5 then
        if not FlyTo(Vector3.new(pos.X, targetY - 3, pos.Z), 2) then return end
    end
    SetHover(true)
end

-- Hạ cánh xuống mặt đất bên dưới
Land = function()
    local root = GetRoot()
    if not root then
        SetHover(false)
        return
    end
    if not Hovering() then return end

    local ground = GroundBelow(root.Position)
    local target = ground or (parkGround and Vector3.new(root.Position.X, parkGround.Y, root.Position.Z))
    parkGround = nil
    if target then
        FlyTo(target, 2)
    end
    SetHover(false)
end

local function Fire(entry, instResolver, vec)
    local out = {}
    for i = 1, entry.n do
        local d = entry.args[i]
        if d.kind == "inst" then
            local r = instResolver(d) or d.inst
            if r == nil then return end -- không xác định được thức ăn thì không gọi
            out[i] = r
        elseif d.kind == "vec" then
            out[i] = vec or d.value
        else
            out[i] = d.value
        end
    end
    task.spawn(function()
        pcall(function()
            if entry.method == "InvokeServer" then
                entry.remote:InvokeServer(table.unpack(out, 1, entry.n))
            else
                entry.remote:FireServer(table.unpack(out, 1, entry.n))
            end
        end)
    end)
end

local function Notify(title, content)
    if Rayfield then
        pcall(function() Rayfield:Notify({ Title = title, Content = content, Duration = 4 }) end)
    end
end

-- Quay về vị trí xuất phát sau khi xong chuyến
local function ReturnHome()
    local target = homePos
    homePos = nil
    if Config.Return and Config.MoveMode ~= "none" and target then
        Travel(target, 4)
    end
end

-- Oxy thấp: lên mặt nước trước, rồi về bờ / vị trí cũ
-- Nút SWIM UP của game (nút trên giao diện). Tìm theo tên hoặc chữ trên nút.
local swimBtn
local function FindSwimButton()
    if swimBtn and swimBtn.Parent then return swimBtn end
    swimBtn = nil
    local pg = LocalPlayer:FindFirstChild("PlayerGui")
    if not pg then return nil end

    -- đường dẫn đã dò được: PlayerGui.GameUI.MobileFrame.SwimUp
    local direct = pg:FindFirstChild("GameUI")
    direct = direct and direct:FindFirstChild("MobileFrame")
    direct = direct and direct:FindFirstChild("SwimUp")
    if direct and direct:IsA("GuiButton") then
        swimBtn = direct
        return direct
    end

    for _, o in ipairs(pg:GetDescendants()) do
        if o:IsA("GuiButton") then
            local nm = string.lower(o.Name)
            local txt = o:IsA("TextButton") and string.lower(o.Text) or ""
            for _, c in ipairs(o:GetDescendants()) do
                if c:IsA("TextLabel") then txt = txt .. " " .. string.lower(c.Text) end
            end
            if string.find(nm, "swimup", 1, true) or string.find(nm, "swim up", 1, true)
                or string.find(txt, "swim up", 1, true) then
                swimBtn = o
                return o
            end
        end
    end
    -- chữ nằm ở một TextLabel; lấy nút cha của nó nếu có
    for _, o in ipairs(pg:GetDescendants()) do
        if o:IsA("TextLabel") and string.find(string.lower(o.Text), "swim up", 1, true) then
            swimBtn = o:FindFirstAncestorWhichIsA("GuiButton") or o
            return swimBtn
        end
    end
    return nil
end

-- Bấm giữ / thả nút. Dò được game chỉ nghe MouseButton1Down và MouseButton1Up trên nút này,
-- nên chỉ kích hoạt đúng hai sự kiện đó (firesignal, hoặc gọi trực tiếp các kết nối nếu không có firesignal).
local function PressButton(btn, down)
    local ev = down and btn.MouseButton1Down or btn.MouseButton1Up
    if firesignal then
        pcall(firesignal, ev, 0, 0)
    elseif getconnections then
        pcall(function()
            for _, c in ipairs(getconnections(ev)) do
                c:Fire(0, 0)
            end
        end)
    end
end

-- Lỡ xuống nước: giữ nút SWIM UP của game để bơi lên (trong lúc đang nằm dưới mặt nước).
-- Có thêm lệnh "nhảy" thông thường làm dự phòng.
local function SwimUp(seconds)
    local char = LocalPlayer.Character
    local hum = char and char:FindFirstChildOfClass("Humanoid")
    local btn = FindSwimButton()
    local t0 = os.clock()
    local held = false
    while os.clock() - t0 < seconds and Alive do
        local r = GetRoot()
        local wet = r and InWater(r.Position)
        if wet and not held then
            held = true
            if btn then PressButton(btn, true) end
        elseif not wet and held then
            held = false
            if btn then PressButton(btn, false) end
        end
        if wet and hum then pcall(function() hum.Jump = true end) end
        task.wait(0.15)
    end
    if held and btn then PressButton(btn, false) end
end

local function Rescue()
    CancelTween()
    local water, pos = NearestWater()
    local home = homePos or (pos and ShoreStandPoint(pos))
    if CanEmergencyFly() then
        if water and pos then
            FlyTo(pos + Vector3.new(0, 4, 0), 2, Config.RescueSpeed)
        end
        if home then
            FlyTo(home, 4, Config.RescueSpeed)
        end
    elseif home then
        task.spawn(SwimUp, 12) -- cố bơi lên trong lúc đi vào bờ
        WalkTo(home, 4, true) -- được phép đi qua nước để vào bờ
    end
    drinking = false
    parkGround = nil
end

-- Chạy trốn: tới điểm an toàn (nếu bạn đã đặt) hoặc chạy ngược hướng mối đe dọa
local function Flee(threatPos, reason)
    emergency = true
    CancelTween()
    Notify("Tự vệ", reason)

    local root = GetRoot()
    if root then
        local from = threatPos or (root.Position + root.CFrame.LookVector * 10)
        local dest = Config.SafePoint or FindFleePoint(root.Position, from)
        if dest then
            if CanEmergencyFly() then
                FlyTo(dest, 4, Config.FleeSpeed)
            else
                local ct = cancelToken
                if not WalkTo(dest, 6) and cancelToken == ct then
                    WalkTo(dest, 6, true) -- không có đường khô ráo thì vẫn chạy, kể cả qua nước
                end
            end
        end
    end

    homePos = nil
    parkGround = nil
    calmUntil = os.clock() + Config.CalmTime

    -- đổi server nếu bị đuổi liên tục (tùy chọn)
    local now = os.clock()
    table.insert(fleeTimes, now)
    for i = #fleeTimes, 1, -1 do
        if now - fleeTimes[i] > 60 then table.remove(fleeTimes, i) end
    end
    if Config.HopServer and #fleeTimes >= 3 then
        pcall(function() TeleportService:Teleport(game.PlaceId, LocalPlayer) end)
    end

    emergency = false
end

local function DoDrink()
    local events = ReplicatedStorage:FindFirstChild("Events")
    local remote = events and events:FindFirstChild("Drink")
    if not remote then return end

    -- chọn mặt nước gần nhất KHÔNG có người đứng cạnh
    local water, pos = NearestWater(Config.Guard)
    if not water then return end
    local root = GetRoot()
    if not root then return end

    -- ở xa tầm gọi thì đi tới bờ trước (trừ chế độ "Đứng yên")
    if (pos - root.Position).Magnitude > Config.CallRangeDrink then
        if Config.MoveMode == "none" then return end
        if not Travel(ShoreStandPoint(pos), 4) then
            MarkDead(water, 60) -- không tới được mảng nước này, lần sau chọn chỗ khác
            return
        end
        water, pos = NearestWater() -- điểm mặt nước ngay cạnh chỗ vừa tới
        if not water then return end
        -- đến nơi mà có người vừa lại gần thì bỏ, lượt sau sẽ chọn chỗ khác
        if Config.Guard and not IsClear(pos, OtherPositions()) then return end
        root = GetRoot()
        if not root then return end
    end

    -- không bao giờ gọi khi mục tiêu ngoài tầm gọi
    if (pos - root.Position).Magnitude > Config.CallRangeDrink then return end

    for _ = 1, Config.Shots do
        if not (Alive and State.AutoDrink) or emergency then break end
        pcall(function() remote:FireServer(pos) end)
        task.wait(Config.ShotGap)
    end
end

-- Cách ăn (đã xác nhận bằng ảnh nhãn):
--   thịt: ReplicatedStorage.Events.EatMeat:FireServer(Corpse)
--   cỏ:   ReplicatedStorage.Events.Eat:FireServer(Leaf)
local function EventRemote(name)
    local events = ReplicatedStorage:FindFirstChild("Events")
    return events and events:FindFirstChild(name)
end

local function FoodKind()
    if Config.Diet == "Thịt" then return "meat" end
    if Config.Diet == "Cỏ" then return "plant" end
    return "any"
end

local function FindFood(kind, avoid)
    local best
    local root = GetRoot()
    local function allowed(t)
        return kind == t or (kind == "any" and os.clock() >= badUntil[t])
    end
    if allowed("meat") then
        local meat, model, pos = NearestMeat(avoid)
        if meat then best = { type = "meat", model = model, pos = pos } end
    end
    if allowed("plant") then
        local leaf, pos = NearestPlant(avoid)
        if leaf then
            if not best or (root and (pos - root.Position).Magnitude < (best.pos - root.Position).Magnitude) then
                best = { type = "plant", leaf = leaf, pos = pos }
            end
        end
    end
    return best
end

local function DoEat()
    local kind = FoodKind()
    -- chọn thức ăn gần nhất KHÔNG có người đứng cạnh
    local food = FindFood(kind, Config.Guard)
    if not food then return end

    local root = GetRoot()
    if not root then return end
    local range = Config.CallRangeEat
    local target = food.type == "meat" and food.model or food.leaf
    if (food.pos - root.Position).Magnitude > range then
        if Config.MoveMode == "none" then return end
        -- khoảng cách NGANG cần đạt để khoảng cách 3D (tính cả chênh lệch độ cao) nằm trong tầm
        local dy = math.abs(root.Position.Y - food.pos.Y)
        local stop = math.max(1.5, math.sqrt(math.max(0, (range - 1) ^ 2 - dy ^ 2)))
        if not Travel(food.pos, stop) then
            MarkDead(target, 60) -- không tới được, lần sau chọn chỗ khác
            campDirty = true
            return
        end
        food = FindFood(kind, false)
        if not food then return end
        -- đến nơi mà có người vừa lại gần thì bỏ, lượt sau sẽ chọn chỗ khác
        if Config.Guard and not IsClear(food.pos, OtherPositions()) then return end
        root = GetRoot()
        if not root then return end
    end

    -- không bao giờ gọi khi mục tiêu ngoài tầm gọi (đứng sát rồi mà vẫn ngoài tầm thì bỏ mục tiêu này)
    if (food.pos - root.Position).Magnitude > range then
        MarkDead(target, 120)
        campDirty = true
        return
    end

    local remote = EventRemote(food.type == "meat" and "EatMeat" or "Eat")
    if not remote then return end
    local arg = food.type == "meat" and food.model or food.leaf

    local before, maxHunger = ReadStat("HungerBar", "Hunger")
    for _ = 1, Config.Shots do
        if not (Alive and State.AutoEat) or emergency then break end
        pcall(function() remote:FireServer(arg) end)
        task.wait(Config.ShotGap)
    end

    -- Kiểm tra kết quả thật: Hunger có tăng không?
    if emergency or not State.AutoEat then return end
    task.wait(1)
    local after = ReadStat("HungerBar", "Hunger")
    local ate = before and after and after > before
    local nearlyFull = maxHunger and after and after >= maxHunger * 0.97
    if ate or nearlyFull then
        failCount[food.type] = 0
    else
        -- Không tăng: thức ăn này đã hết hoặc không ăn được -> bỏ qua 2 phút, lượt sau chọn chỗ khác
        MarkDead(arg, 120)
        campDirty = true -- khu này có thể đã cạn thức ăn, tìm lại khu treo
        failCount[food.type] = failCount[food.type] + 1
        -- Chế độ Tự động: thất bại liên tiếp 2 lần cùng loại thì loại đó không hợp với con, bỏ qua 10 phút
        if kind == "any" and failCount[food.type] >= 2 then
            badUntil[food.type] = os.clock() + 600
        end
    end
end

-- Chỗ treo: điểm giữa một chỗ thức ăn và mặt nước gần nó nhất (nước và thức ăn càng gần nhau càng tốt)
local campPos, campExpire, campLast = nil, 0, 0

local function NearestWaterPointTo(pos)
    local folder = WaterFolder()
    if not folder then return end
    local bestP, bestD = nil, math.huge
    for _, o in ipairs(folder:GetDescendants()) do
        if o.Name == "Water" and o:IsA("BasePart") then
            local p = TopSurfacePoint(o, pos)
            local d = (p - pos).Magnitude
            if d < bestD then bestP, bestD = p, d end
        end
    end
    return bestP, bestD
end

local function FoodCandidates()
    local list = {}
    local kind = FoodKind()
    if (kind == "plant" or kind == "any") and (kind == "plant" or os.clock() >= badUntil.plant) then
        NearestPlant() -- làm mới danh sách cây (có lưu đệm)
        for _, leaf in ipairs(plantCache) do
            if leaf.Parent and leaf.Transparency < 0.95 and not IsDead(leaf) then
                table.insert(list, leaf.Position)
            end
        end
    end
    if (kind == "meat" or kind == "any") and (kind == "meat" or os.clock() >= badUntil.meat) then
        local map = Workspace:FindFirstChild("Map")
        if map then
            for _, o in ipairs(map:GetDescendants()) do
                if o.Name == "Meat" and o:IsA("ValueBase") and type(o.Value) == "number" and o.Value > 0 then
                    local m = o.Parent
                    if m and not IsDead(m) then
                        if m:IsA("Model") then
                            table.insert(list, m:GetPivot().Position)
                        elseif m:IsA("BasePart") then
                            table.insert(list, m.Position)
                        end
                    end
                end
            end
        end
    end
    return list
end

-- Điểm đứng trên đất liền (không phải mặt nước) bên dưới một vị trí
local function LandPoint(p)
    local params = RaycastParams.new()
    params.FilterType = Enum.RaycastFilterType.Exclude
    local ex = {}
    if LocalPlayer.Character then table.insert(ex, LocalPlayer.Character) end
    params.FilterDescendantsInstances = ex
    local hit = Workspace:Raycast(p + Vector3.new(0, 60, 0), Vector3.new(0, -300, 0), params)
    local wf = WaterFolder()
    if hit and not (wf and hit.Instance:IsDescendantOf(wf)) then
        return hit.Position
    end
    return nil
end

local function FindCamp()
    local root = GetRoot()
    if not root then return end
    local others = OtherPositions()
    local cands = FoodCandidates()

    -- tìm trong bán kính CampSearch; không thấy thì mở rộng gấp 2, rồi gấp 4
    for _, scale in ipairs({ 1, 2, 4 }) do
        local radius = Config.CampSearch * scale
        local near = {}
        for _, fp in ipairs(cands) do
            local d = (fp - root.Position).Magnitude
            if d <= radius and IsClear(fp, others) then
                table.insert(near, { fp, d })
            end
        end
        table.sort(near, function(a, b) return a[2] < b[2] end)

        local bestFood, bestWater, bestGap
        for i = 1, math.min(#near, 40) do
            local fp = near[i][1]
            local wp, gap = NearestWaterPointTo(fp)
            if wp and gap <= Config.CampMaxGap and IsClear(wp, others) and (not bestGap or gap < bestGap) then
                bestFood, bestWater, bestGap = fp, wp, gap
            end
        end

        if bestFood then
            -- ưu tiên điểm giữa nước và thức ăn; nếu nó nằm trên mặt nước thì dùng chỗ thức ăn
            local p = LandPoint((bestFood + bestWater) / 2) or LandPoint(bestFood)
            if p then return p end
        end
    end
    return nil
end

-- Rảnh thì về chỗ treo (đi bộ). Chế độ "Đứng yên" thì không di chuyển.
local function GoCamp()
    if not Config.Camp or Config.MoveMode == "none" then return end
    local root = GetRoot()
    if not root then return end

    if campPos and (campPos - root.Position).Magnitude > Config.CampSearch * 4 + 200 then
        campPos = nil -- đã đổi chỗ quá xa (ví dụ vừa hồi sinh)
    end
    if campDirty and os.clock() - campLast > 10 then
        campPos = nil -- khu hiện tại cạn thức ăn: tìm khu mới (cách nhau ít nhất 10 giây giữa hai lần tìm)
        campDirty = false
    end
    if campPos and Config.Guard and not IsClear(campPos, OtherPositions()) then
        campPos = nil -- có người đứng ở chỗ treo, tìm chỗ khác
    end
    if not campPos or os.clock() > campExpire then
        campPos = FindCamp()
        campExpire = os.clock() + 120
        campLast = os.clock()
    end
    if campPos then
        local flat = Vector3.new(root.Position.X - campPos.X, 0, root.Position.Z - campPos.Z).Magnitude
        if flat > 10 then
            Travel(campPos, 6)
        end
    end
end

-- [7] VÒNG LẶP CHÍNH
local function Tick()
    if emergency or os.clock() < calmUntil then return end
    local root = GetRoot()
    if not root then return end

    if State.AutoDrink then
        local c, m = ReadStat("ThirstBar", "Thirst")
        if c and m and m > 0 then
            local pct = c / m * 100
            if drinking and pct >= Config.StopPct then
                drinking = false
            elseif not drinking and pct <= Config.StartPct then
                drinking = true
            end
        end
    else
        drinking = false
    end

    if State.AutoEat then
        local c, m = ReadStat("HungerBar", "Hunger")
        if c and m and m > 0 then
            local pct = c / m * 100
            if eating and pct >= Config.StopPct then
                eating = false
            elseif not eating and pct <= Config.StartPct then
                eating = true
            end
        end
    else
        eating = false
    end

    local active = drinking or eating
    if active and not homePos then
        homePos = root.Position -- nhớ vị trí trước khi bắt đầu chuyến đi
    end

    if drinking then
        DoDrink()
    elseif eating then
        DoEat()
    elseif homePos then
        ReturnHome()
    elseif State.AutoDrink or State.AutoEat then
        if Config.MoveMode == "fly" then
            Park() -- rảnh thì bay lên đỗ trên không
        else
            GoCamp() -- rảnh thì về chỗ treo gần nước và thức ăn
        end
    end
end

task.spawn(function()
    while Alive do
        pcall(Tick)
        task.wait(Config.Interval)
    end
end)

-- Giám sát oxy: game trừ 1 oxy mỗi giây khi ở dưới nước.
-- Chỉ cứu khi oxy <= mức đặt VÀ đang tụt (tránh cứu lặp lại khi oxy đang hồi trên mặt nước).
task.spawn(function()
    local lastVal, lastDrop = nil, 0
    while Alive do
        task.wait(0.5)
        local ox = ReadOxygen()
        if ox then
            if lastVal and ox < lastVal then lastDrop = os.clock() end
            lastVal = ox
            if (State.AutoDrink or State.AutoEat) and not emergency
                and ox <= Config.OxygenMin and os.clock() - lastDrop <= 1.5 then
                emergency = true
                pcall(Rescue)
                emergency = false
                lastVal, lastDrop = ReadOxygen(), 0
            end
        end
    end
end)

-- Giám sát an toàn: người chơi lại gần, mất máu nhanh, hoặc đang trong giao tranh
task.spawn(function()
    local lastHp = nil
    while Alive do
        task.wait(0.5)
        local root = GetRoot()
        local hp, maxHp = ReadHealth()

        if Config.Guard and (State.AutoDrink or State.AutoEat) and not emergency and root then
            local reason, threatPos

            -- 1. người chơi khác lại gần
            local p, ppos, d = NearestOtherPlayer(root.Position)
            if p and d <= Config.ThreatRadius then
                reason = "Có người chơi lại gần: " .. p.Name
                threatPos = ppos
            end

            -- 2 & 3. mất máu nhanh / đang giao tranh (bỏ qua trong lúc đang bình tĩnh sau khi chạy)
            if not reason and os.clock() >= calmUntil then
                if hp and maxHp and maxHp > 0 and lastHp and (lastHp - hp) >= maxHp * Config.HealthDropPct / 100 then
                    reason = "Mất máu nhanh, có thể đang bị tấn công"
                elseif Config.CombatTrigger and InCombat() then
                    reason = "Đang trong giao tranh"
                end
            end

            if reason then
                pcall(Flee, threatPos, reason)
                hp = select(1, ReadHealth())
            end
        end
        lastHp = hp
    end
end)

-- [7b] CHỐNG KICK
-- Lưu ý: chỉ chặn được kick từ phía client và chống treo lâu bị ngắt.
-- Kick/ban do server (anti-cheat) thì script không chặn được.

-- 1) Anti-AFK: Roblox tự ngắt kết nối sau ~20 phút không có thao tác
pcall(function()
    local VirtualUser = game:GetService("VirtualUser")
    LocalPlayer.Idled:Connect(function()
        if not (Alive and Config.AntiAFK) then return end
        VirtualUser:CaptureController()
        VirtualUser:ClickButton2(Vector2.new())
    end)
end)

-- 2) Chặn lệnh LocalPlayer:Kick() do script phía client của game gọi
genv.AsiaEpex_BlockKick = Config.AntiKick
genv.AsiaEpex_OnKick = function()
    Notify("Anti-kick", "Đã chặn một lệnh Kick từ phía client")
end
if not genv.AsiaEpex_KickHook then
    genv.AsiaEpex_KickHook = true
    pcall(function()
        local old
        old = hookmetamethod(game, "__namecall", newcclosure(function(self, ...)
            local method = getnamecallmethod()
            if method == "Kick" and genv.AsiaEpex_BlockKick and self == LocalPlayer and not checkcaller() then
                local cb = genv.AsiaEpex_OnKick
                if cb then task.defer(cb) end
                return nil
            end
            return old(self, ...)
        end))
    end)
end

-- 3) Tự vào lại khi bị ngắt kết nối (kick/mất mạng)
local function CanRejoin()
    local ok, data = pcall(function()
        return isfile("AsiaEpex_rejoin.txt") and readfile("AsiaEpex_rejoin.txt")
    end)
    local last = ok and tonumber(data) or 0
    return os.time() - last > 120 -- tránh vào lại liên tục nếu bị kick ngay khi vừa vào
end

local function Rejoin()
    if not (Alive and Config.AutoRejoin) or not CanRejoin() then return end
    pcall(function() writefile("AsiaEpex_rejoin.txt", tostring(os.time())) end)
    pcall(function()
        if queue_on_teleport and isfile and isfile(Config.ScriptFile) then
            queue_on_teleport('loadstring(readfile("' .. Config.ScriptFile .. '"))()')
        end
    end)
    task.wait(3)
    pcall(function() TeleportService:Teleport(game.PlaceId, LocalPlayer) end)
end

task.spawn(function()
    pcall(function()
        local gui = game:GetService("CoreGui"):WaitForChild("RobloxPromptGui", 15)
        local overlay = gui and gui:WaitForChild("promptOverlay", 15)
        if overlay then
            overlay.ChildAdded:Connect(function(child)
                if child.Name == "ErrorPrompt" then task.spawn(Rejoin) end
            end)
        end
    end)
end)

-- [8] GIAO DIỆN (Rayfield)
local ok, lib = pcall(function()
    return loadstring(game:HttpGet("https://sirius.menu/rayfield"))()
end)
if not ok or not lib then
    warn("[AsiaEpex] Không tải được Rayfield")
    Alive = false
    return
end
Rayfield = lib

-- Tắt một nút Auto: hủy chuyến bay; nếu cả hai Auto đều tắt thì hạ cánh xuống đất
local function OnToggleOff()
    CancelTween()
    if not State.AutoDrink and not State.AutoEat then
        task.spawn(Land)
    end
end

local Window = Rayfield:CreateWindow({
    Name = "ASIA EPEX Hub | Pixel Dinosaur",
    LoadingTitle = "Đang khởi tạo...",
    LoadingSubtitle = "by ASIA EPEX",
    ConfigurationSaving = { Enabled = true, FolderName = "AsiaEpex", FileName = "Config" }
})

local Tab = Window:CreateTab("Auto Farm", "leaf")

statusLabel = Tab:CreateLabel("...")
LoadFood()
UpdateStatus()

Tab:CreateParagraph({
    Title = "Cách dùng",
    Content = "Bật Auto Uống và Auto Ăn là chạy, không cần học gì. Loại thức ăn để Tự động thì script tự thử thịt và cỏ, rồi nhớ loại con của bạn ăn được."
})

Tab:CreateToggle({
    Name = "Auto Uống (khi khát)",
    CurrentValue = false,
    Flag = "AutoDrink",
    Callback = function(val)
        State.AutoDrink = val
        if not val then OnToggleOff() end
    end
})

Tab:CreateToggle({
    Name = "Auto Ăn (khi đói)",
    CurrentValue = false,
    Flag = "AutoEat",
    Callback = function(val)
        State.AutoEat = val
        if not val then OnToggleOff() end
    end
})

Tab:CreateDropdown({
    Name = "Loại thức ăn",
    Options = { "Tự động", "Thịt", "Cỏ" },
    CurrentOption = { "Tự động" },
    MultipleOptions = false,
    Flag = "Diet",
    Callback = function(opt)
        local v = type(opt) == "table" and opt[1] or opt
        Config.Diet = v or "Tự động"
    end
})

local MODE_NAMES = {
    ["Đi bộ"] = "walk",
    ["Bay"] = "fly",
    ["Đứng yên (gọi từ xa)"] = "none"
}

Tab:CreateDropdown({
    Name = "Cách di chuyển",
    Options = { "Đi bộ", "Bay", "Đứng yên (gọi từ xa)" },
    CurrentOption = { "Đi bộ" },
    MultipleOptions = false,
    Flag = "MoveMode",
    Callback = function(opt)
        local v = type(opt) == "table" and opt[1] or opt
        Config.MoveMode = MODE_NAMES[v] or "walk"
        Config.Fly = Config.MoveMode == "fly"
        if not Config.Fly then task.spawn(Land) end -- đang lơ lửng thì hạ cánh
    end
})

Tab:CreateSlider({
    Name = "Tầm gọi tối đa khi UỐNG",
    Range = { 8, 90 },
    Increment = 1,
    Suffix = " studs",
    CurrentValue = Config.CallRangeDrink,
    Flag = "CallRangeDrink",
    Callback = function(v) Config.CallRangeDrink = v end
})

Tab:CreateSlider({
    Name = "Tầm gọi tối đa khi ĂN",
    Range = { 4, 30 },
    Increment = 1,
    Suffix = " studs",
    CurrentValue = Config.CallRangeEat,
    Flag = "CallRangeEat",
    Callback = function(v) Config.CallRangeEat = v end
})

Tab:CreateToggle({
    Name = "Treo gần chỗ có cả nước lẫn thức ăn",
    CurrentValue = true,
    Flag = "Camp",
    Callback = function(val)
        Config.Camp = val
        campPos = nil
    end
})

Tab:CreateSlider({
    Name = "Nước và thức ăn cách nhau tối đa",
    Range = { 20, 150 },
    Increment = 5,
    Suffix = " studs",
    CurrentValue = Config.CampMaxGap,
    Flag = "CampMaxGap",
    Callback = function(v)
        Config.CampMaxGap = v
        campPos = nil
    end
})

Tab:CreateSlider({
    Name = "Bán kính tìm khu treo (tự mở rộng x2, x4 nếu không thấy)",
    Range = { 100, 1500 },
    Increment = 50,
    Suffix = " studs",
    CurrentValue = Config.CampSearch,
    Flag = "CampSearch",
    Callback = function(v)
        Config.CampSearch = v
        campPos = nil
    end
})

Tab:CreateToggle({
    Name = "Quay về vị trí cũ sau khi xong",
    CurrentValue = true,
    Flag = "ReturnHome",
    Callback = function(val)
        Config.Return = val
    end
})

Tab:CreateSlider({
    Name = "Bắt đầu ăn/uống khi dưới (%)",
    Range = { 10, 95 },
    Increment = 5,
    Suffix = "%",
    CurrentValue = Config.StartPct,
    Flag = "StartPct",
    Callback = function(v) Config.StartPct = v end
})

Tab:CreateSlider({
    Name = "Cứu lên mặt nước khi oxy <=",
    Range = { 2, 9 },
    Increment = 1,
    Suffix = "",
    CurrentValue = Config.OxygenMin,
    Flag = "OxygenMin",
    Callback = function(v) Config.OxygenMin = v end
})

Tab:CreateSlider({
    Name = "Tốc độ bay",
    Range = { 10, 80 },
    Increment = 5,
    Suffix = " studs/s",
    CurrentValue = Config.Speed,
    Flag = "FlySpeed",
    Callback = function(v) Config.Speed = v end
})

local Guard = Window:CreateTab("Tự vệ", "shield")

Guard:CreateParagraph({
    Title = "Tự vệ khi treo",
    Content = "Khi bạn đang bật Auto, script sẽ chạy trốn nếu có người chơi lại gần, mất máu nhanh hoặc đang giao tranh. Nên đặt 'điểm an toàn' ở nơi ít người."
})

Guard:CreateToggle({
    Name = "Bật tự vệ",
    CurrentValue = true,
    Flag = "GuardEnabled",
    Callback = function(val) Config.Guard = val end
})

Guard:CreateSlider({
    Name = "Bán kính coi là nguy hiểm",
    Range = { 30, 300 },
    Increment = 10,
    Suffix = " studs",
    CurrentValue = Config.ThreatRadius,
    Flag = "ThreatRadius",
    Callback = function(v) Config.ThreatRadius = v end
})

Guard:CreateSlider({
    Name = "Tránh mục tiêu có người đứng trong bán kính",
    Range = { 20, 150 },
    Increment = 10,
    Suffix = " studs",
    CurrentValue = Config.TargetClearRadius,
    Flag = "TargetClearRadius",
    Callback = function(v) Config.TargetClearRadius = v end
})

Guard:CreateSlider({
    Name = "Mất máu nhanh từ (% máu tối đa)",
    Range = { 1, 30 },
    Increment = 1,
    Suffix = "%",
    CurrentValue = Config.HealthDropPct,
    Flag = "HealthDropPct",
    Callback = function(v) Config.HealthDropPct = v end
})

Guard:CreateSlider({
    Name = "Tạm dừng sau khi chạy trốn",
    Range = { 3, 30 },
    Increment = 1,
    Suffix = " giây",
    CurrentValue = Config.CalmTime,
    Flag = "CalmTime",
    Callback = function(v) Config.CalmTime = v end
})

Guard:CreateToggle({
    Name = "Coi 'đang giao tranh' là nguy hiểm",
    CurrentValue = true,
    Flag = "CombatTrigger",
    Callback = function(val) Config.CombatTrigger = val end
})

Guard:CreateInput({
    Name = "Bỏ qua người chơi (cách nhau dấu phẩy)",
    PlaceholderText = "ban1, ban2",
    RemoveTextAfterFocusLost = false,
    Callback = function(text)
        Whitelist = {}
        for name in string.gmatch(text or "", "[^,%s]+") do
            Whitelist[string.lower(name)] = true
        end
    end
})

Guard:CreateButton({
    Name = "Đặt điểm an toàn tại đây",
    Callback = function()
        local root = GetRoot()
        if root then
            Config.SafePoint = root.Position
            Notify("Điểm an toàn", "Đã lưu vị trí hiện tại")
        end
    end
})

Guard:CreateButton({
    Name = "Xóa điểm an toàn",
    Callback = function()
        Config.SafePoint = nil
        Notify("Điểm an toàn", "Đã xóa, sẽ chạy ngược hướng mối đe dọa")
    end
})

Guard:CreateToggle({
    Name = "Đổi server nếu bị đuổi 3 lần/phút",
    CurrentValue = false,
    Flag = "HopServer",
    Callback = function(val) Config.HopServer = val end
})

Guard:CreateToggle({
    Name = "Cho phép bay khi khẩn cấp (chạy trốn / thiếu oxy)",
    CurrentValue = false,
    Flag = "EmergencyFly",
    Callback = function(val) Config.EmergencyFly = val end
})

Guard:CreateToggle({
    Name = "Chống AFK (không bị ngắt vì đứng yên)",
    CurrentValue = true,
    Flag = "AntiAFK",
    Callback = function(val) Config.AntiAFK = val end
})

Guard:CreateToggle({
    Name = "Chặn lệnh Kick phía client",
    CurrentValue = true,
    Flag = "AntiKick",
    Callback = function(val)
        Config.AntiKick = val
        genv.AsiaEpex_BlockKick = val
    end
})

Guard:CreateToggle({
    Name = "Tự vào lại khi bị ngắt kết nối",
    CurrentValue = true,
    Flag = "AutoRejoin",
    Callback = function(val) Config.AutoRejoin = val end
})

Guard:CreateToggle({
    Name = "Đỗ trên không khi rảnh",
    CurrentValue = true,
    Flag = "SkyParking",
    Callback = function(val)
        Config.Sky = val
        if not val then task.spawn(Land) end
    end
})

Guard:CreateSlider({
    Name = "Độ cao đỗ so với mặt đất",
    Range = { 50, 400 },
    Increment = 10,
    Suffix = " studs",
    CurrentValue = Config.SkyHeight,
    Flag = "SkyHeight",
    Callback = function(v) Config.SkyHeight = v end
})

Tab:CreateButton({
    Name = "Thử lại cả thịt lẫn cỏ",
    Callback = function()
        badUntil.meat = 0
        badUntil.plant = 0
    end
})

Tab:CreateButton({
    Name = "Dọn sạch (Cleanup)",
    Callback = Cleanup
})

Rayfield:LoadConfiguration()
