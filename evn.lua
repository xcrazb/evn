--==============================================================
-- FARM A FISH - ATLANTIS + SHOP + FOODTRAY (1 HALAMAN)
--==============================================================
do
    local env = (getgenv and getgenv()) or _G
    if env.FarmAFishLiteLoaded then return end
    env.FarmAFishLiteLoaded = true
end

--==============================================================
-- 1. SERVICES & HELPERS
--==============================================================
local RS               = game:GetService("ReplicatedStorage")
local Players          = game:GetService("Players")
local TweenService     = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local VIM              = game:GetService("VirtualInputManager")
local VirtualUser      = game:GetService("VirtualUser")
local player           = Players.LocalPlayer

local function requireWithRetry(pathFn, maxRetry)
    for _ = 1, maxRetry or 30 do
        local ok, result = pcall(pathFn)
        if ok and result then return result end
        task.wait(1)
    end
    return nil
end

local function tryRequire(fn)
    local ok, r = pcall(fn)
    return ok and r or nil
end

local function countKeys(t)
    local n = 0
    for _ in pairs(t) do n += 1 end
    return n
end

--==============================================================
-- 2. GAME MODULES & REMOTES
--==============================================================
local TS = RS:WaitForChild("TS", 30)
if not TS then return end

local playerDataMod = requireWithRetry(function()
    return require(TS:WaitForChild("state", 10):WaitForChild("player-data", 10))
end)
if not playerDataMod then return end

local getPlayerData = playerDataMod.getPlayerData

local function getData()
    local ok, d = pcall(playerDataMod.getPlayerDataById, tostring(player.UserId))
    return ok and d or nil
end

local remotes = require(TS:WaitForChild("remotes")).default
local shopMod = require(TS.state:WaitForChild("shop-restock"))
local shopRestock, ShopType, personalRestockItems =
    shopMod.shopRestock, shopMod.ShopType, shopMod.personalRestockItems
local travellingMerchants = require(TS.state:WaitForChild("travelling-merchant")).travellingMerchants

local BAITS_CONFIG = tryRequire(function() return require(TS.lists.game.bait).Baits end)
local BAIT_MOD     = tryRequire(function() return require(TS.lists.game.bait) end)

local TARGET_BITMASK = 2097152 -- Atlantean (bit 21)
pcall(function()
    local bits = require(TS.lists.game["mutation-bits"]).MUTATION_BITS
    if bits and bits.Atlantean then TARGET_BITMASK = 2 ^ bits.Atlantean end
end)

local Container = RS:WaitForChild("rbxts_include"):WaitForChild("node_modules")
    :WaitForChild("@rbxts"):WaitForChild("remo"):WaitForChild("src"):WaitForChild("container")

local function getRemote(name)
    local ok, r = pcall(function() return Container:WaitForChild(name, 10) end)
    return ok and r or nil
end

local R = {
    placeBuilding = Container:WaitForChild("ponds.placeBuilding"),
    goldenBuy     = Container:WaitForChild("merchant.purchaseItem"),
    collectFish   = Container:FindFirstChild("bait.collectAllFish"),
    switchLoadout = getRemote("pets.switchPetLoadout"),
    buyGear = remotes.shop.purchaseGear,
    buyBait = remotes.shop.purchaseBait,
    buyEgg  = remotes.shop.purchaseEgg,
    buyEvent = remotes.shop.purchaseEventItem,
}

local function getGearAmount(name)
    local d = getData()
    local g = d and d.inventory and d.inventory.gears and d.inventory.gears[name]
    return g and (g.amount or 0) or 0
end

--==============================================================
-- 3. CONFIG & STATE
--==============================================================
local CFG = {
    Interval = 5, BuyAll = true, BaitWL = {}, BaitBL = {}, BuyDelay = 0.25, StockTTL = 1.5,
    GoldenInterval = 3, GoldenIdleInterval = 10, GoldenBuyDelay = 0.25, GoldenBulkLoopDelay = 0.4, GoldenMaxPass = 8,
    FoodOn = false, FoodInt = 30, FoodCat = "booster",
    FoodList = { "SupremeFoodTray", "AdvancedFoodTray", "BasicFoodTray" },
    FoodPos = Vector3.new(10.86, 0.5, -11),
}

local GEAR_LIST = {
    "NetMover", "FoodScoop", "MagnifyingGlass", "TeleportWand", "StarLock", "TradingTicket",
    "BasicAutoFeeder", "AdvancedAutoFeeder", "SupremeAutoFeeder", "ExtremeAutoFeeder", "GodlyAutoFeeder",
    "BasicFoodTray", "AdvancedFoodTray", "SupremeFoodTray", "XpCookie", "PetToy", "PetWhistle",
    "GoldenCookie", "EggHatcher", "EggIncubator", "MutationBeacon", "StormHorn", "SizeDice", "LuckyWorm", "BabyBottle",
}
local EGG_WL = { "Starter", "Novice", "Forest", "Polar", "Tropical", "Exotic" }

local S = {
    gOn = false, bOn = false, eOn = false, gdOn = false, gdActive = false,
    nextGear = 0, nextBait = 0, nextEgg = 0, nextGolden = 0, nextFood = 0,
    stockCache = {},
    eventOn = false, eventThread = nil,
    mOn = false, mBusy = false, nextMerchant = 0, picked = {},
}

-- live log Auto Atlantean (diisi saat GUI dibuat)
local UI = { EventStatus = function() end, SellStatus = function() end }

--==============================================================
-- 3b. ANTI-AFK
--==============================================================
local AntiAfk = { running = false, interval = 60 }

local function clickIdle()
    pcall(function()
        VirtualUser:CaptureController()
        VirtualUser:ClickButton2(Vector2.new(0, 0))
    end)
end

local function fireAntiAfk()
    pcall(function() VIM:SendKeyEvent(true, Enum.KeyCode.Z, false, game) end)
    task.wait(0.05)
    pcall(function() VIM:SendKeyEvent(false, Enum.KeyCode.Z, false, game) end)
    clickIdle()
end

local function startAntiAfk()
    if AntiAfk.running then return end
    AntiAfk.running = true
    AntiAfk.idleConn = AntiAfk.idleConn or player.Idled:Connect(clickIdle)
    task.spawn(function()
        task.wait(1)
        fireAntiAfk()
        while AntiAfk.running do
            for _ = 1, AntiAfk.interval do
                if not AntiAfk.running then return end
                task.wait(1)
            end
            if AntiAfk.running then fireAntiAfk() end
        end
    end)
end

local function stopAntiAfk()
    AntiAfk.running = false
    if AntiAfk.idleConn then
        pcall(function() AntiAfk.idleConn:Disconnect() end)
        AntiAfk.idleConn = nil
    end
end

startAntiAfk()

--==============================================================
-- 4. SHOP / GOLDEN MERCHANT
--==============================================================
local function stockKey(shopType, itemType) return shopType .. "|" .. itemType end

local function getStock(shopType, itemType)
    local key, now = stockKey(shopType, itemType), os.clock()
    local cached = S.stockCache[key]
    if cached and (now - cached.t) < CFG.StockTTL then return cached.v end

    local val = 0
    local ok, rs, personal, data = pcall(function()
        return shopRestock(), personalRestockItems(), getPlayerData(player)
    end)
    if ok and rs and data then
        local pr = data.personalRestocks and data.personalRestocks[shopType]
        local active = pr and pr.endTime and os.time() < pr.endTime
        local avail
        if active then
            local uid = tostring(player.UserId)
            avail = personal[uid] and personal[uid][shopType] and personal[uid][shopType][itemType] or 0
        else
            avail = rs.availableItems and rs.availableItems[shopType] and rs.availableItems[shopType][itemType] or 0
        end
        local bought = 0
        local pur = data.shopPurchases and data.shopPurchases[shopType]
        if pur and pur.purchases then
            if active and pur.currentTimeSlot == pr.timeSlot then
                bought = pur.purchases[itemType] or 0
            elseif not active and pur.currentTimeSlot == rs.currentTimeSlot then
                bought = pur.purchases[itemType] or 0
            end
        end
        val = math.max(0, avail - bought)
    end
    S.stockCache[key] = { v = val, t = now }
    return val
end

local function getAvailableNames(shopType, wl, bl)
    local names = {}
    local rs = shopRestock()
    local shop = rs and rs.availableItems and rs.availableItems[shopType]
    if not shop then return names end
    local wlSet, blSet
    if wl and #wl > 0 then wlSet = {} for _, v in ipairs(wl) do wlSet[v] = true end end
    if bl and #bl > 0 then blSet = {} for _, v in ipairs(bl) do blSet[v] = true end end
    for t in pairs(shop) do
        if (not wlSet or wlSet[t]) and not (blSet and blSet[t]) then names[#names + 1] = t end
    end
    return names
end

local function bulkBuy(shopType, items, buyFn, flag)
    for _, itemType in ipairs(items) do
        if not S[flag] then return end
        local remaining = getStock(shopType, itemType)
        if remaining > 0 then
            local max = CFG.BuyAll and (remaining + 2) or 1
            for a = 1, max do
                if not S[flag] then return end
                if not pcall(buyFn, itemType) then break end
                S.stockCache[stockKey(shopType, itemType)] = nil
                if a < max then task.wait(CFG.BuyDelay) end
            end
        end
    end
end

local function bulkGear() bulkBuy(ShopType.Gear, GEAR_LIST, R.buyGear, "gOn") end
local function bulkBait() bulkBuy(ShopType.Bait, getAvailableNames(ShopType.Bait, CFG.BaitWL, CFG.BaitBL), R.buyBait, "bOn") end
local function bulkEgg()  bulkBuy(ShopType.Eggs, getAvailableNames(ShopType.Eggs, EGG_WL), R.buyEgg, "eOn") end

local function getGoldenStock()
    local m = travellingMerchants()
    local md = m and m.golden
    if not md or not md.isActive or not md.availableStock then return {}, false end
    local map = {}
    for k, v in pairs(md.availableStock) do map[k] = v end
    return map, true
end

local function goldenBulkBuy()
    local pass = 0
    while S.gdOn and pass < CFG.GoldenMaxPass do
        pass += 1
        local map, active = getGoldenStock()
        if not active then break end
        local targets = {}
        for name, stock in pairs(map) do
            if stock > 0 then targets[#targets + 1] = name end
        end
        if #targets == 0 then break end
        for _, name in ipairs(targets) do
            if not S.gdOn then break end
            pcall(function() R.goldenBuy:FireServer("golden", name) end)
            task.wait(CFG.GoldenBuyDelay)
        end
        task.wait(CFG.GoldenBulkLoopDelay)
    end
end

--==============================================================
-- 4b. MERCHANT ATLANTIS, key item = "jenis:nama"
--==============================================================
local function getMerchantCatalog()
    local list, seen = {}, {}
    local function add(key, price)
        if seen[key] then return end
        seen[key] = true
        list[#list + 1] = { key = key, price = price }
    end

    local cfg = tryRequire(function() return require(TS.lists["event-configs"]) end)
    local event = cfg and cfg.EVENT_SHOP_EVENT
    local function scan(kind, getList)
        if not event then return end
        pcall(function()
            for name, item in pairs(getList()) do
                if type(item) == "table" and item.event == event and not (kind == "egg" and item.hidden) then
                    add(kind .. ":" .. tostring(name), item.price)
                end
            end
        end)
    end
    scan("egg", function() return require(TS.lists.eggs).Eggs end)
    scan("baitpack", function() return require(TS.lists["bait-packs.list"]).BaitPacks end)
    scan("gear", function() return require(TS.lists.game.gears.gears).Gears end)
    scan("cosmetic", function() return require(TS.lists.game.cosmetics).Cosmetics end)
    scan("cosmeticExtra", function() return require(TS.lists.game.cosmetics).CosmeticsExtra end)

    pcall(function()
        for key in pairs(shopRestock().availableItems[ShopType.Event]) do add(key) end
    end)

    table.sort(list, function(a, b) return a.key < b.key end)
    return list
end

local merchantWait = {}

local function buyMerchant()
    local keys = {}
    for key in pairs(S.picked) do keys[#keys + 1] = key end

    for _, key in ipairs(keys) do
        if not S.mOn then return end
        if os.clock() >= (merchantWait[key] or 0) then
            S.stockCache[stockKey(ShopType.Event, key)] = nil
            local before = getStock(ShopType.Event, key)
            if before > 0 then
                for _ = 1, before do
                    if not S.mOn then return end
                    if not pcall(R.buyEvent, key) then break end
                    task.wait(CFG.BuyDelay)
                end
                task.wait(1)
                S.stockCache[stockKey(ShopType.Event, key)] = nil
                if getStock(ShopType.Event, key) >= before then
                    merchantWait[key] = os.clock() + 30
                end
            end
        end
    end
end

--==============================================================
-- 5. AUTO PLACE FOODTRAY
--==============================================================
local function doFood()
    for _, foodName in ipairs(CFG.FoodList) do
        if getGearAmount(foodName) > 0 then
            pcall(function() R.placeBuilding:InvokeServer(CFG.FoodCat, foodName, CFG.FoodPos) end)
            return
        end
    end
end

--==============================================================
-- 6. EVENT ATLANTIS
--    slot 0 (isi bait) -> penuh -> slot 1 (mutasi)
--    -> semua Atlantean -> collect -> sell all -> slot 0
--==============================================================
local EV = { FillSlot = 0, MutateSlot = 1, SwitchDelay = 0.8, CollectDelay = 0.01, CheckDelay = 0.3, StepWait = 0.2 }

local NET_BASE = {
    ["10x10"] = 5, ["15x15"] = 6, ["20x20"] = 7, ["25x25"] = 8,
    ["30x30"] = 9, ["35x35"] = 10, ["40x40"] = 10, ["45x45"] = 11,
}
local learnedBonus = nil
local baitState, gapMax = {}, 0
local currentSlot, lastSwitch = nil, 0

local function isAtlantean(mut)
    return type(mut) == "number" and math.floor(mut / TARGET_BITMASK) % 2 == 1
end

local function baitType(b)
    return type(b.bait) == "table" and b.bait.baitType or nil
end

local function baseCapacity(b)
    local bt = baitType(b)
    local cfg = bt and BAITS_CONFIG and BAITS_CONFIG[bt]
    if not (cfg and cfg.netSize) then return 10 end
    if BAIT_MOD and BAIT_MOD.getNetCapacity then
        local ok, cap = pcall(BAIT_MOD.getNetCapacity, cfg.netSize)
        if ok and type(cap) == "number" and cap > 0 then return cap end
    end
    return NET_BASE[cfg.netSize] or 10
end

local function getPond()
    local pd = getPlayerData(player)
    local pond = pd and pd.ponds and pd.currentPond and pd.ponds[pd.currentPond]
    if type(pond) == "table" and type(pond.baits) == "table" then return pond end
end

local function baitFishes(bait)
    return type(bait.fishes) == "table" and bait.fishes or {}
end

local function isActiveBait(b)
    if type(b) ~= "table" then return false end
    local bt = baitType(b)
    if bt and (not BAITS_CONFIG or BAITS_CONFIG[bt]) then return true end
    return next(baitFishes(b)) ~= nil
end

local function activeBaits(pond)
    local list = {}
    for id, b in pairs(pond.baits) do
        if isActiveBait(b) then list[id] = b end
    end
    return list
end

local function stableWindow()
    if gapMax <= 0 then return 4 end
    return math.clamp(gapMax * 1.2, 3, 20)
end

local function scanPond()
    local pond = getPond()
    if not pond then return nil end
    local active = activeBaits(pond)
    if next(active) == nil then return nil end

    local now = os.clock()
    local window = stableWindow()

    for id, b in pairs(active) do
        local cnt = countKeys(baitFishes(b))
        local st = baitState[id]
        if not st then
            st = { cnt = cnt, t = now }
            baitState[id] = st
        elseif cnt ~= st.cnt then
            if cnt > st.cnt and st.cnt > 0 then
                gapMax = math.max(gapMax, math.min(now - st.t, 300))
            end
            st.cnt, st.t = cnt, now
        end

        local bt = baitType(b)
        if bt and BAITS_CONFIG and BAITS_CONFIG[bt] then
            local base = baseCapacity(b)
            local stable = cnt >= base and (now - st.t) >= window
            if learnedBonus == nil then
                if stable then learnedBonus = cnt - base end
            elseif cnt - base > learnedBonus then
                learnedBonus = cnt - base
            end
        end
    end

    local info = { baits = 0, full = 0, fish = 0, atl = 0, bonus = learnedBonus }
    for id, b in pairs(active) do
        local fishes = baitFishes(b)
        local cnt = countKeys(fishes)
        local st = baitState[id]
        local stable = st and (now - st.t) >= window
        local bt = baitType(b)

        local isFull = false
        if cnt > 0 then
            if bt and BAITS_CONFIG and BAITS_CONFIG[bt] and learnedBonus ~= nil then
                isFull = cnt >= baseCapacity(b) + learnedBonus
            else
                isFull = stable and true or false
            end
        end

        info.baits += 1
        info.fish += cnt
        if isFull then info.full += 1 end
        for _, f in pairs(fishes) do
            if type(f) == "table" and isAtlantean(f.mutations) then info.atl += 1 end
        end
    end
    info.allFull = info.baits > 0 and info.full == info.baits
    info.allAtl = info.allFull and info.fish > 0 and info.atl == info.fish
    return info
end

local function setSlot(idx)
    if currentSlot == idx then return true end
    if not R.switchLoadout then return false end
    local elapsed = os.clock() - lastSwitch
    if elapsed < EV.SwitchDelay then task.wait(EV.SwitchDelay - elapsed) end
    local ok = pcall(function() R.switchLoadout:InvokeServer(idx) end)
    if ok then
        currentSlot = idx
        lastSwitch = os.clock()
        task.wait(EV.SwitchDelay)
    end
    return ok
end

local function collectAll()
    if not R.collectFish then return end
    local pond = getPond()
    if not pond then return end
    for baitId, bait in pairs(activeBaits(pond)) do
        if not S.eventOn then return end
        if next(baitFishes(bait)) ~= nil then
            pcall(function() R.collectFish:FireServer(baitId) end)
            task.wait(EV.CollectDelay)
        end
    end
end

local function bagAtlantean()
    local d = getData()
    local fishes = d and d.inventory and d.inventory.fishes
    if type(fishes) ~= "table" then return 0 end
    local n = 0
    for _, fish in pairs(fishes) do
        if type(fish) == "table" and isAtlantean(fish.mutations) then n += 1 end
    end
    return n
end

local function sellAll()
    task.wait(1)
    local before = bagAtlantean()
    local left = before
    for _ = 1, 3 do
        if not S.eventOn then return end
        pcall(function() remotes.sellFish.sellAllEventFish:fire() end)
        task.wait(1)
        left = bagAtlantean()
        if left == 0 then break end
    end
    UI.SellStatus(("Last sell: Atlantean in bag %d -> %d"):format(before, left))
end

local function stopEvent()
    S.eventOn = false
    if S.eventThread then
        pcall(task.cancel, S.eventThread)
        S.eventThread = nil
    end
    UI.EventStatus("Status: Stopped")
end

local function startEvent()
    stopEvent()
    S.eventOn = true
    currentSlot = nil
    baitState = {}

    S.eventThread = task.spawn(function()
        while S.eventOn do
            local ok, info = pcall(scanPond)
            info = ok and info or nil

            if info and info.allAtl then
                UI.EventStatus(("COLLECTING %d fish"):format(info.atl))
                pcall(collectAll)
                if not S.eventOn then break end
                UI.EventStatus("SELLING to the Merchant")
                pcall(sellAll)
                if not S.eventOn then break end
                setSlot(EV.FillSlot)
                task.wait(EV.StepWait)
            elseif info and info.allFull then
                setSlot(EV.MutateSlot)
                UI.EventStatus(("MUTATING (slot %d) | Atlantean %d/%d"):format(EV.MutateSlot, info.atl, info.fish))
                task.wait(EV.CheckDelay)
            else
                setSlot(EV.FillSlot)
                if info then
                    UI.EventStatus(("FILLING BAIT (slot %d) | Full %d/%d | Bonus: %s"):format(
                        EV.FillSlot, info.full, info.baits, info.bonus and ("+" .. info.bonus) or "detecting..."))
                else
                    UI.EventStatus("No active bait in pond")
                end
                task.wait(EV.CheckDelay)
            end
        end
    end)
end

--==============================================================
-- 7. SCHEDULER (tiap 1 detik)
--==============================================================
local function tickScheduler()
    local now = os.clock()

    if S.gOn and now >= S.nextGear then S.nextGear = now + CFG.Interval; task.spawn(bulkGear) end
    if S.bOn and now >= S.nextBait then S.nextBait = now + CFG.Interval; task.spawn(bulkBait) end
    if S.eOn and now >= S.nextEgg  then S.nextEgg  = now + CFG.Interval; task.spawn(bulkEgg) end

    if S.gdOn and now >= S.nextGolden then
        S.nextGolden = now + (S.gdActive and CFG.GoldenInterval or CFG.GoldenIdleInterval)
        task.spawn(function()
            local _, active = getGoldenStock()
            S.gdActive = active
            if active then goldenBulkBuy() end
        end)
    end

    if CFG.FoodOn and now >= S.nextFood then
        S.nextFood = now + CFG.FoodInt
        task.spawn(function() pcall(doFood) end)
    end

    if S.mOn and not S.mBusy and now >= S.nextMerchant then
        S.nextMerchant = now + CFG.Interval
        S.mBusy = true
        task.spawn(function()
            pcall(buyMerchant)
            S.mBusy = false
        end)
    end
end

--==============================================================
-- 8. GUI (tema Atlantis, 1 halaman)
--==============================================================
local function BuildGUI()
    pcall(function()
        for _, holder in ipairs({ game:GetService("CoreGui"), player:FindFirstChild("PlayerGui") }) do
            local old = holder and holder:FindFirstChild("FarmAFishLiteGUI")
            if old then old:Destroy() end
        end
    end)

    local rgb = Color3.fromRGB
    local C = {
        Abyss = rgb(10, 24, 56), Deep = rgb(5, 10, 30), Card = rgb(20, 40, 82), Field = rgb(8, 20, 50),
        Line = rgb(58, 92, 150), Aqua = rgb(72, 229, 214), Gold = rgb(255, 205, 105), Foam = rgb(240, 248, 255),
        Mist = rgb(150, 173, 212), Coral = rgb(255, 122, 122), Violet = rgb(128, 112, 255),
    }
    local WHITE = Color3.new(1, 1, 1)
    local BOLD, BODY, TITLE = Enum.Font.GothamBold, Enum.Font.GothamMedium, Enum.Font.FredokaOne
    local CENTER, CUT = Enum.TextXAlignment.Center, Enum.TextTruncate.AtEnd

    local function New(class, props, parent)
        local o = Instance.new(class)
        for k, v in pairs(props) do o[k] = v end
        o.Parent = parent
        return o
    end
    local function corner(o, r)
        New("UICorner", { CornerRadius = r == "full" and UDim.new(1, 0) or UDim.new(0, r) }, o)
    end
    local function stroke(o, color, thickness, transparency)
        return New("UIStroke", {
            Color = color, Thickness = thickness or 1, Transparency = transparency or 0,
            ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
        }, o)
    end
    local function pad(o, l, r, t, b)
        New("UIPadding", {
            PaddingLeft = UDim.new(0, l), PaddingRight = UDim.new(0, r),
            PaddingTop = UDim.new(0, t), PaddingBottom = UDim.new(0, b),
        }, o)
    end
    local function tween(o, t, props, style, dir)
        TweenService:Create(o, TweenInfo.new(t, style or Enum.EasingStyle.Quad, dir or Enum.EasingDirection.Out), props):Play()
    end
    -- x,y = posisi offset; w = lebar relatif (offset); h = tinggi
    local function label(parent, text, size, color, font, x, y, w, h)
        return New("TextLabel", {
            BackgroundTransparency = 1, Text = text, TextSize = size, TextColor3 = color, Font = font,
            TextXAlignment = Enum.TextXAlignment.Left, TextTruncate = CUT,
            Position = UDim2.new(0, x, 0, y), Size = UDim2.new(1, w, 0, h),
        }, parent)
    end
    local function button(parent, text, props)
        local b = New("TextButton", {
            Text = text, Font = BOLD, TextSize = 11, TextColor3 = C.Foam, BackgroundColor3 = C.Card,
            BorderSizePixel = 0, AutoButtonColor = false,
        }, parent)
        for k, v in pairs(props) do b[k] = v end
        return b
    end

    local cam = workspace.CurrentCamera
    local vp = cam and cam.ViewportSize or Vector2.new(1280, 720)
    local FULL_W = math.clamp(vp.X - 24, 300, 400)
    local FULL_H = math.clamp(vp.Y - 24, 300, 500)
    local HEADER_H, MINI_W = 64, 250

    local ScreenGui = New("ScreenGui", {
        Name = "FarmAFishLiteGUI", ResetOnSpawn = false, ZIndexBehavior = Enum.ZIndexBehavior.Sibling, DisplayOrder = 999,
    }, player:WaitForChild("PlayerGui"))

    local Main = New("Frame", {
        Size = UDim2.new(0, 0, 0, 0), Position = UDim2.new(0.5, 0, 0.5, 0),
        BackgroundColor3 = WHITE, BorderSizePixel = 0, ClipsDescendants = true,
    }, ScreenGui)
    corner(Main, 22)
    New("UIGradient", { Color = ColorSequence.new(C.Abyss, C.Deep), Rotation = 90 }, Main)
    local rim = New("UIGradient", {
        Color = ColorSequence.new({
            ColorSequenceKeypoint.new(0, C.Aqua), ColorSequenceKeypoint.new(0.5, C.Violet),
            ColorSequenceKeypoint.new(1, C.Gold),
        }),
    }, stroke(Main, WHITE, 2))
    TweenService:Create(rim, TweenInfo.new(8, Enum.EasingStyle.Linear, Enum.EasingDirection.Out, -1), { Rotation = 360 }):Play()

    -- ===== HEADER =====
    local Header = New("Frame", {
        Size = UDim2.new(1, 0, 0, HEADER_H), BackgroundTransparency = 1, ClipsDescendants = true, Active = true,
    }, Main)
    for i = 1, 8 do
        local size, x = 4 + (i % 3) * 3, 0.05 + i * 0.1
        local bubble = New("Frame", {
            Size = UDim2.new(0, size, 0, size), Position = UDim2.new(x, 0, 1, 4),
            BackgroundColor3 = C.Aqua, BackgroundTransparency = 0.65, BorderSizePixel = 0,
        }, Header)
        corner(bubble, "full")
        TweenService:Create(bubble,
            TweenInfo.new(3 + i * 0.35, Enum.EasingStyle.Sine, Enum.EasingDirection.In, -1, false, i * 0.25),
            { Position = UDim2.new(x, 8, 0, -12), BackgroundTransparency = 1 }):Play()
    end

    label(Header, "Farm A Fish", 21, C.Foam, TITLE, 18, 11, -98, 24)
    label(Header, "Atlantis edition by SUKI", 10, C.Mist, BODY, 18, 37, -98, 14)

    local function makeCtrl(icon, posX, color)
        local b = button(Header, icon, {
            Size = UDim2.new(0, 30, 0, 30), Position = UDim2.new(1, posX, 0.5, -15),
            BackgroundColor3 = color, BackgroundTransparency = 0.82, TextColor3 = color, TextSize = 15,
        })
        corner(b, "full")
        return b
    end

    -- ===== SATU HALAMAN =====
    local Content = New("ScrollingFrame", {
        Size = UDim2.new(1, -16, 1, -HEADER_H - 10), Position = UDim2.new(0, 8, 0, HEADER_H),
        BackgroundTransparency = 1, BorderSizePixel = 0, ScrollBarThickness = 3, ScrollBarImageColor3 = C.Aqua,
        CanvasSize = UDim2.new(0, 0, 0, 0), AutomaticCanvasSize = Enum.AutomaticSize.Y,
        ScrollingDirection = Enum.ScrollingDirection.Y,
    }, Main)
    New("UIListLayout", { Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder }, Content)
    pad(Content, 4, 9, 2, 10)

    local order = 0
    local function nextOrder() order += 1; return order end

    local function CreateHeading(text)
        label(Content, text, 14, C.Gold, TITLE, 0, 0, 0, 24).LayoutOrder = nextOrder()
    end

    local function CreateToggle(parent, title, desc, big, callback)
        local row = button(parent, "", {
            Size = UDim2.new(1, 0, 0, big and 72 or 64), BackgroundColor3 = WHITE, LayoutOrder = nextOrder(),
        })
        corner(row, big and 18 or 14)
        local fill = New("UIGradient", { Color = ColorSequence.new(C.Card), Rotation = 25 }, row)
        local edge = stroke(row, C.Line, 1, 0.4)
        if big then
            label(row, title, 17, C.Foam, TITLE, 16, 15, -86, 22)
            label(row, desc, 10, C.Mist, BODY, 16, 43, -86, 14)
        else
            label(row, title, 13, C.Foam, BOLD, 12, 13, -68, 18)
            label(row, desc, 10, C.Mist, BODY, 12, 42, -18, 14)
        end
        local rail = New("Frame", {
            Size = UDim2.new(0, 44, 0, 24), BackgroundColor3 = C.Field, BorderSizePixel = 0,
            Position = big and UDim2.new(1, -58, 0.5, -12) or UDim2.new(1, -54, 0, 10),
        }, row)
        corner(rail, "full")
        local knob = New("Frame", {
            Size = UDim2.new(0, 18, 0, 18), Position = UDim2.new(0, 3, 0.5, -9), BackgroundColor3 = C.Mist, BorderSizePixel = 0,
        }, rail)
        corner(knob, "full")

        local on = false
        row.MouseButton1Click:Connect(function()
            on = not on
            fill.Color = on and ColorSequence.new(rgb(20, 112, 128), rgb(62, 52, 150)) or ColorSequence.new(C.Card)
            tween(knob, 0.22, {
                Position = on and UDim2.new(1, -21, 0.5, -9) or UDim2.new(0, 3, 0.5, -9),
                BackgroundColor3 = on and WHITE or C.Mist,
            }, Enum.EasingStyle.Back)
            tween(rail, 0.2, { BackgroundColor3 = on and C.Aqua or C.Field })
            tween(edge, 0.2, { Color = on and C.Aqua or C.Line, Transparency = on and 0 or 0.4 })
            callback(on)
        end)
    end

    -- ===== LIVE LOG AUTO ATLANTEAN =====
    local function CreateTracker()
        local card = New("Frame", {
            Size = UDim2.new(1, 0, 0, 134), BackgroundColor3 = C.Card, BorderSizePixel = 0, LayoutOrder = nextOrder(),
        }, Content)
        corner(card, 14)
        stroke(card, C.Line, 1, 0.3)
        New("Frame", {
            Size = UDim2.new(2 / 3, 0, 0, 2), Position = UDim2.new(1 / 6, 0, 0, 25),
            BackgroundColor3 = C.Line, BorderSizePixel = 0,
        }, card)

        local steps = {}
        for i, name in ipairs({ "Fill bait", "Mutate", "Sell" }) do
            local dot = label(card, tostring(i), 12, C.Mist, BOLD, 0, 0, 0, 28)
            dot.Size, dot.Position = UDim2.new(0, 28, 0, 28), UDim2.new((i - 0.5) / 3, -14, 0, 12)
            dot.BackgroundTransparency, dot.BackgroundColor3 = 0, C.Field
            dot.TextXAlignment, dot.ZIndex = CENTER, 2
            corner(dot, "full")
            local caption = label(card, name, 10, C.Mist, BOLD, 0, 0, 0, 14)
            caption.Size, caption.Position = UDim2.new(1 / 3, 0, 0, 14), UDim2.new((i - 1) / 3, 0, 0, 45)
            caption.TextXAlignment = CENTER
            steps[i] = { dot = dot, ring = stroke(dot, C.Line, 2), caption = caption }
        end

        local rail = New("Frame", {
            Size = UDim2.new(1, -24, 0, 8), Position = UDim2.new(0, 12, 0, 66), BackgroundColor3 = C.Field, BorderSizePixel = 0,
        }, card)
        corner(rail, "full")
        local fill = New("Frame", { Size = UDim2.new(0, 0, 1, 0), BackgroundColor3 = WHITE, BorderSizePixel = 0 }, rail)
        corner(fill, "full")
        New("UIGradient", { Color = ColorSequence.new(C.Aqua, C.Gold) }, fill)

        local info = label(card, "Status: Stopped", 10, C.Foam, BODY, 10, 78, -20, 32)
        info.TextXAlignment, info.TextWrapped = CENTER, true
        local sell = label(card, "Last sell: -", 10, C.Mist, BODY, 10, 112, -20, 14)
        sell.TextXAlignment = CENTER
        UI.SellStatus = function(t) sell.Text = t end

        UI.EventStatus = function(text)
            info.Text = text
            local step
            if text:find("^FILLING") then step = 1
            elseif text:find("^MUTATING") then step = 2
            elseif text:find("^COLLECTING") or text:find("^SELLING") then step = 3 end

            for i, st in ipairs(steps) do
                local active, done = i == step, step ~= nil and i < step
                st.dot.BackgroundColor3 = active and C.Aqua or (done and C.Line or C.Field)
                st.dot.TextColor3 = active and C.Deep or (done and C.Foam or C.Mist)
                st.ring.Color = (active or done) and C.Aqua or C.Line
                st.caption.TextColor3 = active and C.Aqua or C.Mist
            end

            local a, b = text:match("Full (%d+)/(%d+)")
            if not a then a, b = text:match("Atlantean (%d+)/(%d+)") end
            local ratio = 0
            if step == 3 then
                ratio = 1
            elseif a and tonumber(b) > 0 then
                ratio = math.clamp(tonumber(a) / tonumber(b), 0, 1)
            end
            tween(fill, 0.35, { Size = UDim2.new(ratio, 0, 1, 0) })
        end
    end

    -- ===== DROPDOWN ITEM MERCHANT =====
    local KIND_NAMES = { egg = "Egg", baitpack = "Bait pack", gear = "Gear", cosmetic = "Cosmetic", cosmeticExtra = "Cosmetic" }

    local function CreateDropdown(selected)
        local HEAD, FULL = 48, 264
        local card = New("Frame", {
            Size = UDim2.new(1, 0, 0, HEAD), BackgroundColor3 = C.Card, BorderSizePixel = 0,
            ClipsDescendants = true, LayoutOrder = nextOrder(),
        }, Content)
        corner(card, 14)
        stroke(card, C.Line, 1, 0.4)
        local head = button(card, "", { Size = UDim2.new(1, 0, 0, HEAD), BackgroundTransparency = 1 })
        local title = label(head, "", 12, C.Foam, BOLD, 14, 0, -54, HEAD)
        local chevron = label(head, "▼", 11, C.Aqua, BOLD, 0, 0, 0, HEAD)
        chevron.Position, chevron.Size = UDim2.new(1, -30, 0, 0), UDim2.new(0, 20, 0, HEAD)

        local search = New("TextBox", {
            Size = UDim2.new(1, -16, 0, 32), Position = UDim2.new(0, 8, 0, HEAD), BackgroundColor3 = C.Field,
            BorderSizePixel = 0, Text = "", PlaceholderText = "Search items...", PlaceholderColor3 = C.Mist,
            TextColor3 = C.Foam, Font = BODY, TextSize = 12, ClearTextOnFocus = false, Visible = false,
        }, card)
        corner(search, 8)
        local listBox = New("ScrollingFrame", {
            Size = UDim2.new(1, -16, 0, 170), Position = UDim2.new(0, 8, 0, HEAD + 38), BackgroundColor3 = C.Field,
            BorderSizePixel = 0, ScrollBarThickness = 3, ScrollBarImageColor3 = C.Gold,
            CanvasSize = UDim2.new(0, 0, 0, 0), AutomaticCanvasSize = Enum.AutomaticSize.Y, Visible = false,
        }, card)
        corner(listBox, 8)
        New("UIListLayout", { Padding = UDim.new(0, 3), SortOrder = Enum.SortOrder.LayoutOrder }, listBox)
        pad(listBox, 4, 8, 4, 4)

        local rows = {}
        local function refresh()
            local n = countKeys(selected)
            title.Text = n > 0 and ("Select items (" .. n .. " selected)") or "Select items"
            for _, r in ipairs(rows) do
                local on = selected[r.key] == true
                r.tick.Text = on and "✓" or ""
                r.frame.BackgroundTransparency = on and 0 or 1
            end
        end
        local function applyFilter()
            local q = search.Text:lower()
            for _, r in ipairs(rows) do
                r.frame.Visible = q == "" or r.search:find(q, 1, true) ~= nil
            end
        end
        local function build()
            for _, r in ipairs(rows) do r.frame:Destroy() end
            rows = {}
            local ok, options = pcall(getMerchantCatalog)
            for i, o in ipairs(ok and options or {}) do
                local kind, raw = o.key:match("^(.-):(.+)$")
                local name = (raw or o.key):gsub("(%l)(%u)", "%1 %2")
                local frame = button(listBox, "", { Size = UDim2.new(1, 0, 0, 38), BackgroundTransparency = 1, LayoutOrder = i })
                corner(frame, 8)
                local tick = label(frame, "", 15, C.Aqua, BOLD, 8, 0, 0, 38)
                tick.Size = UDim2.new(0, 20, 0, 38)
                label(frame, name, 11, C.Foam, BOLD, 34, 4, -112, 16)
                label(frame, KIND_NAMES[kind] or "", 9, C.Mist, BODY, 34, 22, -112, 12)
                local price = label(frame, o.price and tostring(o.price) or "", 11, C.Gold, BOLD, 0, 0, 0, 38)
                price.Position, price.Size = UDim2.new(1, -76, 0, 0), UDim2.new(0, 68, 0, 38)
                price.TextXAlignment = Enum.TextXAlignment.Right
                rows[#rows + 1] = { key = o.key, search = (name .. " " .. o.key):lower(), frame = frame, tick = tick }
                frame.MouseButton1Click:Connect(function()
                    selected[o.key] = not selected[o.key] or nil
                    refresh()
                end)
            end
            refresh()
            applyFilter()
        end

        local open = false
        head.MouseButton1Click:Connect(function()
            open = not open
            search.Visible, listBox.Visible = open, open
            if open then build() end
            chevron.Text = open and "▲" or "▼"
            tween(card, 0.3, { Size = UDim2.new(1, 0, 0, open and FULL or HEAD) }, Enum.EasingStyle.Quart)
        end)
        search:GetPropertyChangedSignal("Text"):Connect(applyFilter)
        refresh()
    end

    -- ===== ISI HALAMAN =====
    CreateTracker()
    CreateToggle(Content, "Auto Atlantean", "Fill bait, mutate, then sell", true, function(on)
        if on then startEvent() else stopEvent() end
    end)

    CreateHeading("Merchant Atlantis")
    CreateToggle(Content, "Auto Buy", "Buys all selected items", true, function(on)
        S.mOn = on
        S.nextMerchant = 0
        table.clear(merchantWait)
    end)
    CreateDropdown(S.picked)

    CreateHeading("Shop")
    local grid = New("Frame", {
        Size = UDim2.new(1, 0, 0, 136), BackgroundTransparency = 1, LayoutOrder = nextOrder(),
    }, Content)
    New("UIGridLayout", {
        CellSize = UDim2.new(0.5, -4, 0, 64), CellPadding = UDim2.new(0, 8, 0, 8), SortOrder = Enum.SortOrder.LayoutOrder,
    }, grid)
    CreateToggle(grid, "Gear", "All gear", false, function(on) S.gOn = on; S.nextGear = 0 end)
    CreateToggle(grid, "Bait", "All bait", false, function(on) S.bOn = on; S.nextBait = 0 end)
    CreateToggle(grid, "Egg", "Starter to Exotic", false, function(on) S.eOn = on; S.nextEgg = 0 end)
    CreateToggle(grid, "Golden", "When merchant visits", false, function(on) S.gdOn = on; S.nextGolden = 0 end)

    CreateHeading("Food Tray")
    CreateToggle(Content, "Auto Place", "Supreme, Advanced, Basic", true, function(on)
        CFG.FoodOn = on
        S.nextFood = 0
    end)

    local stepRow = New("Frame", {
        Size = UDim2.new(1, 0, 0, 48), BackgroundColor3 = C.Card, BorderSizePixel = 0, LayoutOrder = nextOrder(),
    }, Content)
    corner(stepRow, 14)
    stroke(stepRow, C.Line, 1, 0.4)
    label(stepRow, "Place delay (seconds)", 12, C.Foam, BOLD, 14, 0, -164, 48)
    local box = New("TextBox", {
        Size = UDim2.new(0, 64, 0, 30), Position = UDim2.new(1, -108, 0.5, -15), BackgroundColor3 = C.Field,
        Text = tostring(CFG.FoodInt), TextColor3 = C.Gold, Font = BOLD, TextSize = 14, BorderSizePixel = 0,
        ClearTextOnFocus = false,
    }, stepRow)
    corner(box, 8)
    local function setInterval(n)
        if n then CFG.FoodInt = math.max(1, n) end
        box.Text = tostring(CFG.FoodInt)
    end
    box.FocusLost:Connect(function() setInterval(tonumber(box.Text)) end)
    for _, s in ipairs({ { "-", -142, -5 }, { "+", -40, 5 } }) do
        local b = button(stepRow, s[1], {
            Size = UDim2.new(0, 30, 0, 30), Position = UDim2.new(1, s[2], 0.5, -15),
            BackgroundColor3 = C.Field, TextColor3 = C.Aqua, TextSize = 18,
        })
        corner(b, "full")
        b.MouseButton1Click:Connect(function() setInterval(CFG.FoodInt + s[3]) end)
    end

    -- ===== MINIMIZE / CLOSE / DRAG =====
    local origSize = UDim2.new(0, FULL_W, 0, FULL_H)
    local center = UDim2.new(0.5, -FULL_W / 2, 0.5, -FULL_H / 2)
    local lastPos, minimized = center, false
    local Conns = {}

    makeCtrl("-", -72, C.Mist).MouseButton1Click:Connect(function()
        minimized = not minimized
        Content.Visible = not minimized
        if minimized then lastPos = Main.Position end
        tween(Main, 0.35, {
            Size = minimized and UDim2.new(0, MINI_W, 0, HEADER_H) or origSize,
            Position = minimized and UDim2.new(0, 16, 0, 16) or lastPos,
        }, Enum.EasingStyle.Quart)
    end)

    makeCtrl("X", -36, C.Coral).MouseButton1Click:Connect(function()
        S.gOn, S.bOn, S.eOn, S.gdOn, S.mOn = false, false, false, false, false
        CFG.FoodOn = false
        stopEvent()
        stopAntiAfk()
        local env = (getgenv and getgenv()) or _G
        env.FarmAFishLiteLoaded = nil
        for _, c in ipairs(Conns) do pcall(function() c:Disconnect() end) end
        tween(Main, 0.3, { Size = UDim2.new(0, 0, 0, 0), Position = UDim2.new(0.5, 0, 0.5, 0) },
            Enum.EasingStyle.Back, Enum.EasingDirection.In)
        task.delay(0.3, function() ScreenGui:Destroy() end)
    end)

    local function isPress(i)
        return i.UserInputType == Enum.UserInputType.Touch or i.UserInputType == Enum.UserInputType.MouseButton1
    end
    local dragging, dragStart, startPos
    Header.InputBegan:Connect(function(i)
        if isPress(i) then dragging, dragStart, startPos = true, i.Position, Main.Position end
    end)
    Conns[1] = UserInputService.InputChanged:Connect(function(i)
        if dragging and (i.UserInputType == Enum.UserInputType.MouseMovement or i.UserInputType == Enum.UserInputType.Touch) then
            local d = i.Position - dragStart
            Main.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X, startPos.Y.Scale, startPos.Y.Offset + d.Y)
        end
    end)
    Conns[2] = UserInputService.InputEnded:Connect(function(i) if isPress(i) then dragging = false end end)

    task.spawn(function()
        while ScreenGui.Parent do
            task.wait(1)
            pcall(tickScheduler)
        end
    end)

    tween(Main, 0.5, { Size = origSize, Position = center }, Enum.EasingStyle.Back)
end

BuildGUI()
