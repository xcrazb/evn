--==============================================================
-- FARM A FISH - EVENT + SHOP + FOODTRAY (1 TAB)
--==============================================================
do
    local env = (getgenv and getgenv()) or _G
    if env.FarmAFishLiteLoaded then
        warn("[FarmAFishLite] sudah jalan")
        return
    end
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

local function requireWithRetry(pathFn, name, maxRetry)
    for _ = 1, maxRetry or 30 do
        local ok, result = pcall(pathFn)
        if ok and result then return result end
        task.wait(1)
    end
    warn("[requireWithRetry] GAGAL load: " .. name)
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
end, "player-data")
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

-- modul opsional
local BAITS_CONFIG = tryRequire(function() return require(TS.lists.game.bait).Baits end)
local BAIT_MOD     = tryRequire(function() return require(TS.lists.game.bait) end)

local CHRISTMAS_BITMASK = 8388608
pcall(function()
    local bits = require(TS.lists.game["mutation-bits"]).MUTATION_BITS
    if bits and bits.Christmas then CHRISTMAS_BITMASK = 2 ^ bits.Christmas end
end)

local Container = RS:WaitForChild("rbxts_include"):WaitForChild("node_modules")
    :WaitForChild("@rbxts"):WaitForChild("remo"):WaitForChild("src"):WaitForChild("container")

local function getRemote(name)
    local ok, r = pcall(function() return Container:WaitForChild(name, 10) end)
    return ok and r or nil
end

local R = {
    -- wajib
    placeBuilding = Container:WaitForChild("ponds.placeBuilding"),
    goldenBuy     = Container:WaitForChild("merchant.purchaseItem"),
    -- event
    xmCollectFish = Container:FindFirstChild("bait.collectAllFish"),
    xmFeedSanta   = Container:FindFirstChild("christmas.feedSantaAll"),
    xmDialogue    = Container:FindFirstChild("npc.dialogueCompleted"),
    xmOpenGift    = Container:FindFirstChild("christmas.openGift"),
    xmClaimPickup = Container:FindFirstChild("pickup.claimPickup"),
    -- loadout slot pet
    switchLoadout = getRemote("pets.switchPetLoadout"),
    -- shop (remo functions)
    buyGear = remotes.shop.purchaseGear,
    buyBait = remotes.shop.purchaseBait,
    buyEgg  = remotes.shop.purchaseEgg,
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
    -- shop
    Interval = 5, BuyAll = true, BaitWL = {}, BaitBL = {}, BuyDelay = 0.25, StockTTL = 1.5,
    GoldenInterval = 3, GoldenIdleInterval = 10, GoldenBuyDelay = 0.25, GoldenBulkLoopDelay = 0.4, GoldenMaxPass = 8,
    -- food tray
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
    xmasOn = false, xmasThread = nil,
}

-- hook UI (diisi saat GUI dibuat)
local UI = { Notify = function() end, EventStatus = function() end }

--==============================================================
-- 3b. ANTI-AFK
--==============================================================
local AntiAfk = { running = false, interval = 60 }

local function fireAntiAfk()
    pcall(function() VIM:SendKeyEvent(true, Enum.KeyCode.Z, false, game) end)
    task.wait(0.05)
    pcall(function() VIM:SendKeyEvent(false, Enum.KeyCode.Z, false, game) end)
    pcall(function()
        VirtualUser:CaptureController()
        VirtualUser:ClickButton2(Vector2.new(0, 0))
    end)
end

local function startAntiAfk()
    if AntiAfk.running then return end
    AntiAfk.running = true
    if not AntiAfk.idleConn then
        -- Roblox idle kick: reset otomatis saat pemain dianggap idle
        AntiAfk.idleConn = player.Idled:Connect(function()
            pcall(function()
                VirtualUser:CaptureController()
                VirtualUser:ClickButton2(Vector2.new(0, 0))
            end)
        end)
    end
    task.spawn(function()
        task.wait(1)
        fireAntiAfk()
        while AntiAfk.running do
            -- tunggu per detik supaya cepat berhenti saat dimatikan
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

-- flag = nama key di S (gOn / bOn / eOn) supaya berhenti saat toggle off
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
-- 6. EVENT CHRISTMAS (alur slot pet)
--
--   Thread slot  : slot 0 (isi bait) -> bait penuh -> slot 1 (mutasi)
--                  -> semua Christmas -> collect -> langsung slot 0
--   Thread reward: selama ada ikan Christmas di tas / gift ->
--                  feed -> open gift -> pickup (tidak mengganggu slot)
--==============================================================
local XMAS = {
    FillSlot = 0, MutateSlot = 1, SwitchDelay = 1.5,
    CollectDelay = 0.01, OpenGiftDelay = 0.01, PickupDelay = 0.03,
    DialogueRefresh = 10, CheckDelay = 1, StepWait = 0.5,
    FeedWait = 0.4, FeedMax = 40, FeedNoChange = 2,
    PickupTries = 3, PickupIdle = 2, PickupMaxTime = 10,
    BagStall = 3, StallWait = 5,
}

local XMAS_NET_BASE = {
    ["10x10"] = 5, ["15x15"] = 6, ["20x20"] = 7, ["25x25"] = 8,
    ["30x30"] = 9, ["35x35"] = 10, ["40x40"] = 10, ["45x45"] = 11,
}
local xmasLearnedBonus = nil   -- nil = belum diketahui, dipelajari otomatis
local xmasBaitState, xmasGapMax = {}, 0
local lastDialogue = 0
local xmasSlot, xmasLastSwitch = nil, 0

local function isChristmas(mut)
    if not mut then return false end
    if typeof(mut) == "number" then return math.floor(mut / CHRISTMAS_BITMASK) % 2 == 1 end
    if type(mut) == "table" then
        for _, v in pairs(mut) do
            if typeof(v) == "string" and v:lower() == "christmas" then return true end
        end
    end
    return false
end

local function xmasBaseCapacity(b)
    local bt = type(b.bait) == "table" and b.bait.baitType or nil
    local cfg = bt and BAITS_CONFIG and BAITS_CONFIG[bt]
    if not (cfg and cfg.netSize) then return 10 end
    if BAIT_MOD and BAIT_MOD.getNetCapacity then
        local ok, cap = pcall(BAIT_MOD.getNetCapacity, cfg.netSize)
        if ok and type(cap) == "number" and cap > 0 then return cap end
    end
    return XMAS_NET_BASE[cfg.netSize] or 10
end

local function xmasGetPond()
    local pd = getPlayerData(player)
    local pond = pd and pd.ponds and pd.currentPond and pd.ponds[pd.currentPond]
    if type(pond) == "table" and type(pond.baits) == "table" then return pond end
end

local function xmasFishes(bait)
    return type(bait.fishes) == "table" and bait.fishes or {}
end

local function xmasEvent()
    local pd = getPlayerData(player)
    return pd and pd.events and pd.events.Christmas
end

-- jumlah ikan Christmas di tas
local function xmasBagCount()
    local d = getData()
    local fishes = d and d.inventory and d.inventory.fishes
    if type(fishes) ~= "table" then return 0 end
    local n = 0
    for _, fish in pairs(fishes) do
        if type(fish) == "table" and isChristmas(fish.mutations) then n += 1 end
    end
    return n
end

local function xmasGiftCount()
    local ch = xmasEvent()
    return ch and type(ch.gifts) == "table" and #ch.gifts or 0
end

-- scan semua bait aktif di pond saat ini
-- return { baits, full, fish, xmas, allFull, allXmas } atau nil
-- bait dianggap AKTIF jika: punya baitType valid, ATAU sedang berisi ikan
local function xmasIsActiveBait(b)
    if type(b) ~= "table" then return false end
    local bt = type(b.bait) == "table" and b.bait.baitType or nil
    if bt and (not BAITS_CONFIG or BAITS_CONFIG[bt]) then return true end
    return next(xmasFishes(b)) ~= nil
end

local function xmasActiveBaits(pond)
    local list = {}
    for id, b in pairs(pond.baits) do
        if xmasIsActiveBait(b) then list[id] = b end
    end
    return list
end

local SKILLS = tryRequire(function() return require(TS.lists["skills.list"]) end)

-- bonus kapasitas dari milestone Catching "Bigger nets" (lv 97)
local function xmasSkillBonus(d)
    local ok, bonus = pcall(function()
        if not d then return 0 end
        local add = (SKILLS and SKILLS.BIGGER_NETS_CAPACITY_BONUS) or 1
        local cm = d.claimedSkillMilestones
        local claimed = type(cm) == "table" and type(cm.catching) == "table" and cm.catching.biggerNets
        return claimed and add or 0
    end)
    return ok and bonus or 0
end

local xmasSeenMax = {}

-- jendela "ikan tidak bertambah lagi" = dianggap penuh (menyesuaikan kecepatan tangkap)
local function xmasStableWindow()
    if xmasGapMax <= 0 then return 30 end
    return math.clamp(xmasGapMax * 2.5, 15, 120)
end

-- scan hanya bait AKTIF; kapasitas bonus dipelajari otomatis per akun
local function xmasScan()
    local pond = xmasGetPond()
    if not pond then return nil end

    local active = xmasActiveBaits(pond)
    if next(active) == nil then return nil end

    local now = os.clock()
    local window = xmasStableWindow()

    -- PASS 1: update riwayat jumlah ikan + belajar bonus
    for id, b in pairs(active) do
        local cnt = countKeys(xmasFishes(b))
        local st = xmasBaitState[id]
        if not st then
            st = { cnt = cnt, t = now }
            xmasBaitState[id] = st
        elseif cnt ~= st.cnt then
            if cnt > st.cnt and st.cnt > 0 then
                xmasGapMax = math.max(xmasGapMax, math.min(now - st.t, 300))
            end
            st.cnt, st.t = cnt, now
        end

        local bt = type(b.bait) == "table" and b.bait.baitType or nil
        if bt and BAITS_CONFIG and BAITS_CONFIG[bt] then
            local base = xmasBaseCapacity(b)
            local stable = cnt >= base and (now - st.t) >= window
            if xmasLearnedBonus == nil then
                if stable then xmasLearnedBonus = cnt - base end
            elseif cnt - base > xmasLearnedBonus then
                xmasLearnedBonus = cnt - base -- koreksi naik
            end
        end
    end

    -- PASS 2: hitung status
    local info = { baits = 0, full = 0, fish = 0, xmas = 0, bonus = xmasLearnedBonus }
    for id, b in pairs(active) do
        local fishes = xmasFishes(b)
        local cnt = countKeys(fishes)
        local st = xmasBaitState[id]
        local stable = st and (now - st.t) >= window
        local bt = type(b.bait) == "table" and b.bait.baitType or nil

        local isFull = false
        if cnt > 0 then
            if bt and BAITS_CONFIG and BAITS_CONFIG[bt] and xmasLearnedBonus ~= nil then
                isFull = cnt >= xmasBaseCapacity(b) + xmasLearnedBonus
            else
                isFull = stable and true or false
            end
        end

        info.baits += 1
        info.fish += cnt
        if isFull then info.full += 1 end
        for _, f in pairs(fishes) do
            if type(f) == "table" and isChristmas(f.mutations) then info.xmas += 1 end
        end
    end
    info.allFull = info.baits > 0 and info.full == info.baits
    info.allXmas = info.allFull and info.fish > 0 and info.xmas == info.fish
    return info
end

-- ganti slot loadout pet (dengan jeda anti-spam)
local function xmasSetSlot(idx)
    if xmasSlot == idx then return true end
    if not R.switchLoadout then return false end
    local elapsed = os.clock() - xmasLastSwitch
    if elapsed < XMAS.SwitchDelay then task.wait(XMAS.SwitchDelay - elapsed) end
    local ok = pcall(function() R.switchLoadout:InvokeServer(idx) end)
    if ok then
        xmasSlot = idx
        xmasLastSwitch = os.clock()
        task.wait(XMAS.SwitchDelay)
    end
    return ok
end

local function xmasCollect()
    if not R.xmCollectFish then return end
    local pond = xmasGetPond()
    if not pond then return end
    for baitId, bait in pairs(xmasActiveBaits(pond)) do
        if not S.xmasOn then return end
        if next(xmasFishes(bait)) ~= nil then
            pcall(function() R.xmCollectFish:FireServer(baitId) end)
            task.wait(XMAS.CollectDelay)
        end
    end
end

-- feed berulang sampai gift penuh / progress 100 / tidak ada perubahan
local function xmasFeed()
    if not R.xmFeedSanta then return end
    local noChange, lastSig = 0, nil

    for _ = 1, XMAS.FeedMax do
        if not S.xmasOn then return end
        local ch = xmasEvent()
        if not ch then return end
        if #(ch.gifts or {}) >= 10 or (ch.feedingProgress or 0) >= 100 then return end

        if R.xmDialogue and (os.time() - lastDialogue) > XMAS.DialogueRefresh then
            pcall(function() R.xmDialogue:FireServer("Santa") end)
            lastDialogue = os.time()
            task.wait(0.3)
        end

        pcall(function() R.xmFeedSanta:FireServer() end)
        task.wait(XMAS.FeedWait)

        local ch2 = xmasEvent()
        local sig = ch2 and (#(ch2.gifts or {}) .. "|" .. tostring(ch2.feedingProgress or 0)) or "nil"
        if sig == lastSig then
            noChange += 1
            if noChange >= XMAS.FeedNoChange then return end
        else
            noChange = 0
        end
        lastSig = sig
    end
end

local function xmasOpenGift()
    if not R.xmOpenGift then return end
    local ch = xmasEvent()
    local gifts = ch and ch.gifts
    if type(gifts) ~= "table" or #gifts == 0 then return end
    local snapshot = table.clone(gifts)
    for _, giftId in ipairs(snapshot) do
        if not S.xmasOn then return end
        pcall(function() R.xmOpenGift:FireServer(tonumber(giftId) or giftId) end)
        task.wait(XMAS.OpenGiftDelay)
    end
end

local function xmasPickup()
    if not R.xmClaimPickup then return end
    local attempts = {}
    local startT = os.clock()
    local lastSeen = startT

    while S.xmasOn and (os.clock() - startT) < XMAS.PickupMaxTime do
        local pending = 0
        for _, obj in ipairs(workspace:GetDescendants()) do
            if not S.xmasOn then return end
            if obj.Parent and obj.Name:sub(1, 7) == "Pickup_" and (obj:IsA("BasePart") or obj:IsA("Model")) then
                local uuid = obj.Name:sub(8)
                local n = attempts[uuid] or 0
                if #uuid > 0 and n < XMAS.PickupTries then
                    pending += 1
                    attempts[uuid] = n + 1
                    pcall(function() R.xmClaimPickup:FireServer(uuid) end)
                    task.wait(XMAS.PickupDelay)
                end
            end
        end

        if pending > 0 then
            lastSeen = os.clock()
        elseif os.clock() - lastSeen >= XMAS.PickupIdle then
            break
        end
        task.wait(0.2)
    end
end

local xmasSlotText, xmasRewardText = "-", "-"
local function xmasPushStatus()
    UI.EventStatus("Slot: " .. xmasSlotText .. "\nReward: " .. xmasRewardText)
end

local function stopXmas()
    S.xmasOn = false
    for _, k in ipairs({ "xmasThread", "xmasRewardThread" }) do
        if S[k] then
            pcall(task.cancel, S[k])
            S[k] = nil
        end
    end
    UI.EventStatus("Status: Berhenti")
end

local function startXmas()
    stopXmas()
    S.xmasOn = true
    xmasSlot = nil -- paksa sinkron ulang slot saat mulai
    xmasBaitState = {}
    xmasSlotText, xmasRewardText = "-", "menunggu ikan Christmas di tas"
    xmasPushStatus()

    -- THREAD 1: slot + collect (tidak menunggu feed)
    S.xmasThread = task.spawn(function()
        while S.xmasOn do
            local okS, info = pcall(xmasScan)
            info = okS and info or nil

            if info and info.allXmas then
                -- semua ikan Christmas -> collect, lalu LANGSUNG balik ke slot isi bait
                xmasSlotText = ("COLLECT %d ikan"):format(info.xmas)
                xmasPushStatus()
                pcall(xmasCollect)
                if not S.xmasOn then break end
                xmasSetSlot(XMAS.FillSlot)
                task.wait(XMAS.StepWait)

            elseif info and info.allFull then
                -- semua bait penuh -> slot mutasi Christmas
                xmasSetSlot(XMAS.MutateSlot)
                xmasSlotText = ("MUTASI (slot %d) | Christmas %d/%d"):format(XMAS.MutateSlot, info.xmas, info.fish)
                xmasPushStatus()
                task.wait(XMAS.CheckDelay)

            else
                -- tunggu bait penuh -> slot isi bait
                xmasSetSlot(XMAS.FillSlot)
                if info then
                    xmasSlotText = ("ISI BAIT (slot %d) | Penuh %d/%d | Bonus: %s"):format(
                        XMAS.FillSlot, info.full, info.baits, info.bonus and ("+" .. info.bonus) or "mendeteksi...")
                else
                    xmasSlotText = "Tidak ada bait aktif di pond"
                end
                xmasPushStatus()
                task.wait(XMAS.CheckDelay)
            end
        end
    end)

    -- THREAD 2: reward (feed -> open gift -> pickup), jalan sendiri selama ada ikan di tas
    S.xmasRewardThread = task.spawn(function()
        local lastBag, stall = math.huge, 0

        while S.xmasOn do
            local okB, bag = pcall(xmasBagCount)
            bag = okB and bag or 0
            local gifts = xmasGiftCount()

            if bag > 0 or gifts > 0 then
                xmasRewardText = ("FEED | Tas: %d | Gift: %d"):format(bag, gifts)
                xmasPushStatus()

                pcall(xmasFeed)
                if not S.xmasOn then break end
                pcall(xmasOpenGift)
                if not S.xmasOn then break end
                pcall(xmasPickup)
                task.wait(XMAS.StepWait)

                -- deteksi macet: ikan di tas tidak berkurang
                local okB2, bag2 = pcall(xmasBagCount)
                bag2 = okB2 and bag2 or 0
                if bag2 > 0 and bag2 >= lastBag then
                    stall += 1
                    if stall >= XMAS.BagStall then
                        stall = 0
                        xmasRewardText = "Macet, jeda sebentar..."
                        xmasPushStatus()
                        task.wait(XMAS.StallWait)
                    end
                else
                    stall = 0
                end
                lastBag = bag2
            else
                lastBag, stall = math.huge, 0
                xmasRewardText = "menunggu ikan Christmas di tas"
                xmasPushStatus()
                task.wait(XMAS.CheckDelay)
            end
        end
    end)
end

--==============================================================
-- 7. SCHEDULER (tiap 1 detik dari GUI): shop + foodtray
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
        task.spawn(function()
            local ok, err = pcall(doFood)
            if not ok then warn("[AutoFood]", err) end
        end)
    end
end

--==============================================================
-- 8. GUI (1 TAB)
--==============================================================
local function BuildGUI()
    pcall(function()
        for _, holder in ipairs({ game:GetService("CoreGui"), player:FindFirstChild("PlayerGui") }) do
            local old = holder and holder:FindFirstChild("FarmAFishLiteGUI")
            if old then old:Destroy() end
        end
    end)

    local C = {
        Bg = Color3.fromRGB(8, 8, 15), Panel = Color3.fromRGB(17, 17, 30), Element = Color3.fromRGB(28, 28, 48),
        Accent = Color3.fromRGB(168, 85, 247), Accent2 = Color3.fromRGB(34, 211, 238),
        Text = Color3.fromRGB(255, 255, 255), Sub = Color3.fromRGB(176, 176, 210), Stroke = Color3.fromRGB(62, 56, 100),
        Danger = Color3.fromRGB(251, 113, 133), Success = Color3.fromRGB(74, 222, 128), Warn = Color3.fromRGB(251, 191, 36),
    }
    local WHITE = Color3.new(1, 1, 1)

    local function New(class, props, parent)
        local o = Instance.new(class)
        for k, v in pairs(props or {}) do o[k] = v end
        o.Parent = parent
        return o
    end
    local function corner(o, r)
        return New("UICorner", { CornerRadius = r == "full" and UDim.new(1, 0) or UDim.new(0, r) }, o)
    end
    local function stroke(o, color, thickness, transparency)
        return New("UIStroke", {
            Color = color or C.Stroke, Thickness = thickness or 1, Transparency = transparency or 0.5,
            ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
        }, o)
    end
    local function pad(o, l, r, t, b)
        return New("UIPadding", {
            PaddingLeft = UDim.new(0, l or 0), PaddingRight = UDim.new(0, r or 0),
            PaddingTop = UDim.new(0, t or 0), PaddingBottom = UDim.new(0, b or 0),
        }, o)
    end
    local function tween(o, t, props, style, dir)
        TweenService:Create(o, TweenInfo.new(t, style or Enum.EasingStyle.Quad, dir or Enum.EasingDirection.Out), props):Play()
    end

    local Conns = {}
    local function track(conn) Conns[#Conns + 1] = conn; return conn end

    local cam = workspace.CurrentCamera
    local vp = cam and cam.ViewportSize or Vector2.new(1280, 720)
    local FULL_W = math.clamp(vp.X - 24, 300, 420)
    local FULL_H = math.clamp(vp.Y - 24, 280, 460)
    local MINI_W, MINI_H = 240, 48

    local ScreenGui = New("ScreenGui", {
        Name = "FarmAFishLiteGUI", ResetOnSpawn = false, ZIndexBehavior = Enum.ZIndexBehavior.Sibling, DisplayOrder = 999,
    }, player:WaitForChild("PlayerGui"))

    local Main = New("Frame", {
        Size = UDim2.new(0, 0, 0, 0), Position = UDim2.new(0.5, 0, 0.5, 0),
        BackgroundColor3 = C.Bg, BackgroundTransparency = 0.02, BorderSizePixel = 0, ClipsDescendants = true,
    }, ScreenGui)
    corner(Main, 14)
    stroke(Main, C.Accent, 2, 0.2)

    local TopBar = New("Frame", {
        Size = UDim2.new(1, 0, 0, 48), BackgroundColor3 = C.Panel, BackgroundTransparency = 0.1, BorderSizePixel = 0,
    }, Main)
    corner(TopBar, 14)

    local Title = New("TextLabel", {
        Size = UDim2.new(1, -110, 0, 22), Position = UDim2.new(0, 14, 0, 6), BackgroundTransparency = 1,
        Text = "FARM A FISH LITE", TextColor3 = C.Accent2, Font = Enum.Font.GothamBlack, TextSize = 15,
        TextXAlignment = Enum.TextXAlignment.Left,
    }, TopBar)
    New("TextLabel", {
        Size = UDim2.new(1, -110, 0, 14), Position = UDim2.new(0, 14, 0, 28), BackgroundTransparency = 1,
        Text = "Event • Shop • FoodTray  |  by SUKI", TextColor3 = C.Sub, Font = Enum.Font.GothamBold, TextSize = 10,
        TextXAlignment = Enum.TextXAlignment.Left,
    }, TopBar)

    local function makeCtrl(icon, posX, color, cb)
        local b = New("TextButton", {
            Size = UDim2.new(0, 30, 0, 30), Position = UDim2.new(1, posX, 0.5, -15),
            BackgroundColor3 = color, BackgroundTransparency = 0.85, Text = icon, TextColor3 = color,
            TextSize = 15, Font = Enum.Font.GothamBold, BorderSizePixel = 0, AutoButtonColor = false,
        }, TopBar)
        corner(b, "full")
        b.MouseButton1Click:Connect(cb)
        return b
    end

    local Body = New("ScrollingFrame", {
        Size = UDim2.new(1, -16, 1, -60), Position = UDim2.new(0, 8, 0, 54), BackgroundTransparency = 1,
        BorderSizePixel = 0, ScrollBarThickness = 3, ScrollBarImageColor3 = C.Accent,
        CanvasSize = UDim2.new(0, 0, 0, 0), AutomaticCanvasSize = Enum.AutomaticSize.Y,
        ScrollingDirection = Enum.ScrollingDirection.Y,
    }, Main)
    New("UIListLayout", { Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder }, Body)
    pad(Body, 4, 8, 2, 8)

    local order = 0
    local function nextOrder() order += 1; return order end

    ------------------------------------------------------------
    -- NOTIFY
    ------------------------------------------------------------
    local function Notify(title, message, color)
        color = color or C.Accent
        local n = New("Frame", {
            Size = UDim2.new(0, 260, 0, 60), Position = UDim2.new(1, 0, 1, -90), BackgroundColor3 = C.Panel,
            BorderSizePixel = 0, ZIndex = 100,
        }, ScreenGui)
        corner(n, 10)
        stroke(n, color, 1.5, 0.2)
        New("TextLabel", {
            Size = UDim2.new(1, -20, 0, 22), Position = UDim2.new(0, 12, 0, 6), BackgroundTransparency = 1,
            Text = title, TextColor3 = C.Text, Font = Enum.Font.GothamBlack, TextSize = 13,
            TextXAlignment = Enum.TextXAlignment.Left, ZIndex = 101,
        }, n)
        New("TextLabel", {
            Size = UDim2.new(1, -20, 0, 26), Position = UDim2.new(0, 12, 0, 28), BackgroundTransparency = 1,
            Text = message, TextColor3 = C.Sub, Font = Enum.Font.Gotham, TextSize = 11, TextWrapped = true,
            TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top, ZIndex = 101,
        }, n)
        tween(n, 0.35, { Position = UDim2.new(1, -276, 1, -90) }, Enum.EasingStyle.Back)
        task.delay(3, function()
            tween(n, 0.3, { Position = UDim2.new(1, 0, 1, -90) })
            task.delay(0.3, function() n:Destroy() end)
        end)
    end
    UI.Notify = Notify

    ------------------------------------------------------------
    -- ELEMENT LIBRARY
    ------------------------------------------------------------
    local function CreateSection(text)
        local f = New("Frame", { Size = UDim2.new(1, 0, 0, 26), BackgroundTransparency = 1, LayoutOrder = nextOrder() }, Body)
        local bar = New("Frame", {
            Size = UDim2.new(0, 3, 0, 16), Position = UDim2.new(0, 0, 0.5, -8), BackgroundColor3 = C.Accent, BorderSizePixel = 0,
        }, f)
        corner(bar, "full")
        New("TextLabel", {
            Size = UDim2.new(1, -12, 1, 0), Position = UDim2.new(0, 12, 0, 0), BackgroundTransparency = 1,
            Text = text:upper(), TextColor3 = C.Sub, Font = Enum.Font.GothamBlack, TextSize = 12,
            TextXAlignment = Enum.TextXAlignment.Left,
        }, f)
    end

    local function CreateRow(height)
        local f = New("Frame", {
            Size = UDim2.new(1, 0, 0, height or 44), BackgroundColor3 = C.Element, BackgroundTransparency = 0.25,
            BorderSizePixel = 0, LayoutOrder = nextOrder(),
        }, Body)
        corner(f, 9)
        return f, stroke(f, C.Stroke, 1, 0.5)
    end

    local function CreateStatus(text)
        return New("TextLabel", {
            Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1,
            Text = text, TextColor3 = C.Success, Font = Enum.Font.GothamBold, TextSize = 11, TextWrapped = true,
            TextXAlignment = Enum.TextXAlignment.Left, LayoutOrder = nextOrder(),
        }, Body)
    end

    local function CreateToggle(text, default, callback)
        local toggled = default and true or false
        local f, fs = CreateRow(44)

        New("TextLabel", {
            Size = UDim2.new(1, -76, 1, 0), Position = UDim2.new(0, 14, 0, 0), BackgroundTransparency = 1,
            Text = text, TextColor3 = C.Text, Font = Enum.Font.GothamBold, TextSize = 12, TextWrapped = true,
            TextXAlignment = Enum.TextXAlignment.Left,
        }, f)

        local tb = New("TextButton", {
            Size = UDim2.new(0, 46, 0, 24), Position = UDim2.new(1, -58, 0.5, -12), BackgroundColor3 = C.Stroke,
            Text = "", BorderSizePixel = 0, AutoButtonColor = false,
        }, f)
        corner(tb, "full")
        local circle = New("Frame", {
            Size = UDim2.new(0, 18, 0, 18), Position = UDim2.new(0, 3, 0.5, -9), BackgroundColor3 = WHITE, BorderSizePixel = 0,
        }, tb)
        corner(circle, "full")

        local function visual(animate)
            local pos = toggled and UDim2.new(1, -21, 0.5, -9) or UDim2.new(0, 3, 0.5, -9)
            local col = toggled and C.Accent or C.Stroke
            local sTr = toggled and 0.3 or 0.5
            if animate then
                tween(circle, 0.25, { Position = pos }, Enum.EasingStyle.Back)
                tween(tb, 0.2, { BackgroundColor3 = col })
                tween(fs, 0.2, { Color = col, Transparency = sTr })
            else
                circle.Position, tb.BackgroundColor3, fs.Color, fs.Transparency = pos, col, col, sTr
            end
        end
        visual(false)

        tb.MouseButton1Click:Connect(function()
            toggled = not toggled
            visual(true)
            if callback then callback(toggled) end
        end)

        return {
            Set = function(v) toggled = v and true or false; visual(true) end,
            Get = function() return toggled end,
        }
    end

    local function CreateInput(text, default, callback)
        local f = CreateRow(44)
        New("TextLabel", {
            Size = UDim2.new(0.55, -14, 1, 0), Position = UDim2.new(0, 14, 0, 0), BackgroundTransparency = 1,
            Text = text, TextColor3 = C.Text, Font = Enum.Font.GothamBold, TextSize = 12, TextWrapped = true,
            TextXAlignment = Enum.TextXAlignment.Left,
        }, f)
        local box = New("TextBox", {
            Size = UDim2.new(0.45, -14, 0, 28), Position = UDim2.new(0.55, 0, 0.5, -14), BackgroundColor3 = C.Bg,
            BackgroundTransparency = 0.2, Text = tostring(default), TextColor3 = C.Accent2, Font = Enum.Font.GothamBold,
            TextSize = 12, BorderSizePixel = 0, ClearTextOnFocus = false, ClipsDescendants = true,
        }, f)
        corner(box, 7)
        stroke(box, C.Stroke, 1, 0.5)
        box.FocusLost:Connect(function() if callback then callback(box.Text, box) end end)
        return box
    end

    ------------------------------------------------------------
    -- ISI TAB
    ------------------------------------------------------------
    -- ===== EVENT =====
    CreateSection("Christmas Event")
    local eventStatus = CreateStatus("Status: Berhenti")
    eventStatus.TextColor3 = C.Sub
    UI.EventStatus = function(t) eventStatus.Text = t end

    CreateToggle("Auto Christmas (Slot 0 → Slot 1 → Collect/Feed/Pickup)", false, function(state)
        if state then startXmas() else stopXmas() end
    end)

    -- ===== SHOP =====
    CreateSection("Shop - Auto Buy")
    CreateToggle("Auto Buy All Stock Gear", false, function(s) S.gOn = s; S.nextGear = 0 end)
    CreateToggle("Auto Buy All Stock Bait", false, function(s) S.bOn = s; S.nextBait = 0 end)
    CreateToggle("Auto Buy All Stock Egg", false, function(s) S.eOn = s; S.nextEgg = 0 end)
    CreateToggle("Auto Buy All Stock Golden Merchant", false, function(s) S.gdOn = s; S.nextGolden = 0 end)

    -- ===== FOOD TRAY =====
    CreateSection("Food Tray")
    CreateToggle("Auto Place FoodTray (Supreme/Advanced/Basic)", false, function(s)
        CFG.FoodOn = s
        S.nextFood = 0
    end)
    CreateInput("Interval FoodTray (s)", CFG.FoodInt, function(text, box)
        local n = tonumber(text)
        if n and n >= 1 then CFG.FoodInt = n end
        box.Text = tostring(CFG.FoodInt)
    end)

    ------------------------------------------------------------
    -- MINIMIZE / CLOSE / DRAG
    ------------------------------------------------------------
    local origSize = UDim2.new(0, FULL_W, 0, FULL_H)
    local lastPos = UDim2.new(0.5, -FULL_W / 2, 0.5, -FULL_H / 2)
    local minimized = false

    makeCtrl("-", -72, C.Sub, function()
        minimized = not minimized
        Body.Visible = not minimized
        if minimized then lastPos = Main.Position end
        tween(Main, 0.35, {
            Size = minimized and UDim2.new(0, MINI_W, 0, MINI_H) or origSize,
            Position = minimized and UDim2.new(0, 16, 0, 16) or lastPos,
        }, Enum.EasingStyle.Quart)
    end)

    makeCtrl("X", -36, C.Danger, function()
        S.gOn, S.bOn, S.eOn, S.gdOn = false, false, false, false
        CFG.FoodOn = false
        stopXmas()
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
    TopBar.InputBegan:Connect(function(i)
        if isPress(i) and not minimized then
            dragging, dragStart, startPos = true, i.Position, Main.Position
        end
    end)
    track(UserInputService.InputChanged:Connect(function(i)
        if dragging and (i.UserInputType == Enum.UserInputType.MouseMovement or i.UserInputType == Enum.UserInputType.Touch) then
            local d = i.Position - dragStart
            Main.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X, startPos.Y.Scale, startPos.Y.Offset + d.Y)
        end
    end))
    track(UserInputService.InputEnded:Connect(function(i) if isPress(i) then dragging = false end end))

    -- scheduler tiap 1 detik
    task.spawn(function()
        while ScreenGui.Parent do
            task.wait(1)
            local ok, err = pcall(tickScheduler)
            if not ok then warn("[Scheduler]", err) end
        end
    end)

    -- intro
    tween(Main, 0.5, { Size = origSize, Position = UDim2.new(0.5, -FULL_W / 2, 0.5, -FULL_H / 2) }, Enum.EasingStyle.Back)
    task.delay(0.6, function() Notify("Welcome!", "Farm A Fish Lite loaded ✨", C.Success) end)
end

BuildGUI()
