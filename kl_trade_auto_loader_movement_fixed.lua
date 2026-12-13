-- KL trade loader + receiver movement fix
-- Use this file INSTEAD OF the old kl_trade_auto_loader (2).lua.
-- It loads the original loader, while disabling only the receiver's farm anchor.

local env = getgenv()
local Players = game:GetService("Players")
local player = Players.LocalPlayer

local function getReceiverName()
    local override = env.KL_RECEIVER
    if type(override) == "string" and override ~= "" then
        return override
    end
    local cfg = env.TradeConfig
    if type(cfg) == "table" and type(cfg.Receiver) == "string" and cfg.Receiver ~= "" then
        return cfg.Receiver
    end
    return "kamishi029"
end

local isReceiver = player and player.Name:lower() == getReceiverName():lower()

if isReceiver then
    task.spawn(function()
        while true do
            -- The farm script's Heartbeat calls this function to keep the
            -- character suspended. Replace it only on the receiver account.
            local debugState = env.klDebug
            local characterApi = type(debugState) == "table" and debugState.Character
            if type(characterApi) == "table" then
                characterApi.anchorInAir = function()
                    local character = player.Character
                    local root = character and character:FindFirstChild("HumanoidRootPart")
                    local anchor = root and root:FindFirstChild("jacky")
                    if anchor then
                        anchor:Destroy()
                    end
                end
            end

            -- Also remove an anchor that was created before this patch ran.
            local character = player.Character
            local root = character and character:FindFirstChild("HumanoidRootPart")
            local anchor = root and root:FindFirstChild("jacky")
            if anchor then
                anchor:Destroy()
            end

            task.wait(0.2)
        end
    end)
end

-- Start the updated trade loader directly (no old GitHub loader download).

--[[
  KL farm hub trade → hop farm. Selected materials, 8 kinds/trade, trade cooldown only.
  loadstring(game:HttpGet("https://no1roblox.com/kl/shop/kl_trade_auto_loader.lua"))()
]]

if type(getgenv().TradeConfig) ~= "table" then
	getgenv().TradeConfig = {}
end

local defaults = {
	Receiver = "kamishi029",
	Items = {
		"Sea King's Fin",
		"Hydra's Tail",
		"Sea's Wraith",
		"Sea King's Blood",
		"Depth King Shell",
		"Depth King Tail",
		"Dragon Fang",
		"Phoenix's Tear",
		"Crab Meat",
		"Severed Kraken",
		"Depth King Blood",
		"Kraken's Ink",
		"Turtle Core",
		"Depth King Scale",
		"Depth King Crystal",
		"Serpent Fin",
	},
	TradeAll = false,
	MaxSlots = 8,
	TradeCooldown = 12,
	PutDelay = 0.12,
	InviteInterval = 15,
	-- Receiver-side fruit cap: stop sending a fruit once the receiver's synced
	-- inventory already holds this many of it (0 = no cap).
	ReceiverFruitCap = 0,
	StockUrl = "https://no1roblox.com/kl/api/stock/counts",
	StockKey = "", -- Supply externally only if stock lookup is enabled.
	Api = {
		Base = "https://lucus-track-v2.onrender.com",
		JobId = "",
		HeartbeatInterval = 30,
		DoneDelay = 0,
		NotifySenderDone = true,
		NotifyReceiverDone = false,
		WebhookURL = "",
		JoinHub = true,
		HubPollSeconds = 22,
		HarvestCoord = "",
		HarvestPollSec = 25,
		FarmUrl = "https://no1roblox.com/kl/shop/kl_hop_farm.lua",
	},
}

local config = getgenv().TradeConfig
config.Items = defaults.Items
config.TradeAll = false
for key, val in pairs(defaults) do
	if config[key] == nil then
		config[key] = val
	elseif key == "Api" and type(config.Api) == "table" and type(val) == "table" then
		for ak, av in pairs(val) do
			if config.Api[ak] == nil then
				config.Api[ak] = av
			end
		end
	end
end

-- Lucus Track V2 connection: disable receiver stock lookup and use the new server.
config.ReceiverFruitCap = 0
config.Api.Base = "https://lucus-track-v2.onrender.com"

if getgenv().klTradeRunning then
	return
end
getgenv().klTradeRunning = true

repeat
	task.wait()
until game:IsLoaded()

local cloneref = cloneref or function(instance)
	return instance
end
local request = request or http_request or (syn and syn.request)

local function getService(serviceName)
	return cloneref(game:GetService(serviceName))
end

local playerService = getService("Players")
local replicatedStorage = getService("ReplicatedStorage")
local httpService = getService("HttpService")
local teleportService = getService("TeleportService")

local apiConfig = config.Api
local player = playerService.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local ENTER_RETRY_SECONDS = 4
local LOADING_GUI_GRACE = 25
local TRADE_TIMEOUT = 20
local ACCEPT_TIMEOUT = 7
local READY_RETRY_SECONDS = 0.8
local ANTI_AFK_JUMP_SECONDS = 60
local LOOP_TICK = 0.08

local lastTradeSuccessAt = -math.huge

local function log(message)
	print("[kl trade] " .. message)
end

local failedNames = (type(getgenv().klTradeSkipNames) == "table" and getgenv().klTradeSkipNames) or {}
getgenv().klTradeSkipNames = failedNames

local UNTRADABLE = {
    candy = true,
    ["cursed candy"] = true,
    ["fate book"] = true,
    ["fortune tales"] = true,
    ["gold key"] = true,
    ["silver key"] = true,
    ["copper key"] = true,
    map = true,
    none = true,
    ["chronicles lore"] = true,
}

local function num(value)
	if type(value) == "number" then
		return math.max(0, math.floor(value))
	end
	if type(value) == "string" then
		return math.max(0, math.floor(tonumber(value) or 0))
	end
	if type(value) == "table" then
		local n = value.Amt or value.amt or value.Amount or value.amount or value.Count or value.count or value.Value
		return math.max(0, math.floor(tonumber(n) or 0))
	end
	return 0
end

-- Keep material selection local even when the server enables trade_all.
local allowedMaterials = {}
for _, name in ipairs(defaults.Items) do
	allowedMaterials[string.lower(name)] = true
end

local function skipMaterial(name)
	local lower = string.lower(tostring(name or ""))
	if UNTRADABLE[lower] then
		return true
	end
	if failedNames[name] == true or failedNames[lower] == true then
		return true
	end
	if lower:find("katana", 1, true) or lower:find("authentic", 1, true) then
		return true
	end
	if lower:find("lore", 1, true) and lower:find("chronicle", 1, true) then
		return true
	end
	return allowedMaterials[lower] ~= true
end

local function markUntradable(name)
	if type(name) == "string" and name ~= "" then
		failedNames[name] = true
		failedNames[string.lower(name)] = true
	end
end

function getMaterials()
	local stats = player:FindFirstChild("PlayerStats")
	local material = stats and stats:FindFirstChild("Material")
	if not material then
		return {}
	end
	local ok, decoded = pcall(httpService.JSONDecode, httpService, material.Value)
	return ok and type(decoded) == "table" and decoded or {}
end

local function matCount(name)
	return num(getMaterials()[name])
end

local FRUIT_MIN_RANK = 5
local LEGEND_FRUITS = {
	erebus = true,
	pter = true,
	dragon = true,
	phoenix = true,
	toy = true,
	demon = true,
	dough = true,
	melody = true,
	tree = true,
	gate = true,
}

local function fruitBase(name)
	local key = string.lower(tostring(name or "")):gsub("%s+", "")
	return (key:gsub("fruit$", ""))
end

-- Receiver map keys arrive in several shapes (DragonFruit, dragon fruit,
-- Dragon-Fruit); collapse both sides to the same token.
local function collapseFruitKey(name)
	local key = string.lower(tostring(name or "")):gsub("[%s%-_%.']", "")
	return (key:gsub("fruit$", ""))
end

local function receiverHaveFor(map, name)
	if type(map) ~= "table" then
		return nil
	end
	local value = map[collapseFruitKey(name)]
	if value == nil then
		return 0
	end
	return tonumber(value) or 0
end

local function isWantedFruit(name)
	return LEGEND_FRUITS[fruitBase(name)] == true
end

local TIER_RANK = {
	Common = 1,
	Uncommon = 2,
	Rare = 3,
	Epic = 4,
	Legendary = 5,
	Mythical = 6,
	Exotic = 7,
	Limited = 7,
	Divine = 8,
	Exclusive = 8,
}

local fruitListCache, fruitListRetryAt = nil, 0
local function fruitList()
	if fruitListCache and next(fruitListCache) ~= nil then
		return fruitListCache
	end
	if os.clock() < fruitListRetryAt then
		return fruitListCache or {}
	end
	fruitListRetryAt = os.clock() + 10
	local chest = replicatedStorage:FindFirstChild("Chest")
	local modules = chest and chest:FindFirstChild("Modules")
	local module = modules and modules:FindFirstChild("FruitList")
	if not module then
		return {}
	end
	local ok, data = pcall(require, module)
	if ok and type(data) == "table" then
		fruitListCache = data
		return data
	end
	return {}
end

local function getFruitStore()
	local stats = player:FindFirstChild("PlayerStats")
	local store = stats and stats:FindFirstChild("FruitStore")
	if not store then
		return {}
	end
	local ok, decoded = pcall(httpService.JSONDecode, httpService, store.Value)
	return ok and type(decoded) == "table" and decoded or {}
end

local function fruitCount(name)
	return num(getFruitStore()[name])
end

local function fruitRank(name)
	local entry = fruitList()[name]
	if type(entry) ~= "table" then
		return 0
	end
	local tier = entry.Tier or entry.Rarity or entry.tier or entry.rarity
	if type(tier) ~= "string" then
		return 0
	end
	return TIER_RANK[tier] or 0
end

-- Receiver fruit counts come from the receiver's own inventory sync, so a
-- fruit is skipped once it is at the cap instead of overfilling the account.
local receiverFruitCache, receiverFruitAt = nil, 0
local RECEIVER_FRUIT_CACHE_SEC = 45

local function receiverFruitCounts()
	if receiverFruitCache and (os.clock() - receiverFruitAt) < RECEIVER_FRUIT_CACHE_SEC then
		return receiverFruitCache
	end
	local cap = tonumber(config.ReceiverFruitCap) or 0
	if cap <= 0 then
		return nil
	end
	-- Executors differ: some only expose syn.request/http.request, and a plain
	-- `request` may be a table. Resolve the callable explicitly.
	local reqFn = request
	if type(reqFn) ~= "function" then
		reqFn = http_request or (syn and syn.request) or (http and http.request)
	end
	if type(reqFn) ~= "function" then
		warn("[KL] fruit cap: no HTTP function available")
		return receiverFruitCache
	end
	local ok, body = xpcall(function()
		local res = reqFn({
			Url = config.StockUrl,
			Method = "GET",
			Headers = { ["X-API-Key"] = config.StockKey },
		})
		return res and (res.Body or res.body)
	end, function(err)
		warn("[KL] fruit cap request error: " .. tostring(err))
		return nil
	end)
	if not ok or type(body) ~= "string" then
		return receiverFruitCache
	end
	local ok2, data = pcall(function()
		return httpService:JSONDecode(body)
	end)
	if not ok2 or type(data) ~= "table" then
		return receiverFruitCache
	end
	-- No live receiver inventory: fruit counts are unknown, so fruit trades
	-- pause instead of overfilling the account.
	if data.connected == false then
		warn("[KL] fruit cap: receiver stock offline — fruit trades paused")
		return nil
	end
	local map = {}
	local items = data.items or {}
	if type(items) == "table" then
		for name, qty in pairs(items) do
			if type(name) == "string" then
				local base = collapseFruitKey(name)
				map[base] = math.max(map[base] or 0, tonumber(qty) or 0)
			elseif type(qty) == "table" then
				local nm = qty.name or qty.item_key
				local q = qty.stock or qty.available or 0
				if nm then
					local base = collapseFruitKey(nm)
					map[base] = math.max(map[base] or 0, tonumber(q) or 0)
				end
			end
		end
	end
	receiverFruitCache = map
	receiverFruitAt = os.clock()
	return map
end

local function collectFruits()
	local store = getFruitStore()
	local list = {}
	local cap = tonumber(config.ReceiverFruitCap) or 0
	local receiverHave = cap > 0 and receiverFruitCounts() or nil
	for name, value in pairs(store) do
		if type(name) == "string" and not tonumber(name) and not failedNames[name] then
			local count = num(value)
			if count > 0 and (isWantedFruit(name) or fruitRank(name) >= FRUIT_MIN_RANK) then
				if cap > 0 then
					-- Unknown receiver counts must block sending, not allow it.
					local have = receiverHaveFor(receiverHave, name)
					if have == nil then
						count = 0
					else
						local room = cap - have
						if room <= 0 then
							count = 0 -- receiver is at the cap: never send this fruit
						else
							count = math.min(count, room)
						end
					end
				end
				if count > 0 then
					list[#list + 1] = { name = name, count = count, type = "Fruit" }
				end
			end
		end
	end
	return list
end

local function collectTradable()
	local json = getMaterials()
	local list = {}
	for key, value in pairs(json) do
		if type(key) == "string" and not tonumber(key) and not skipMaterial(key) then
			local count = num(value)
			if count > 0 then
				list[#list + 1] = { name = key, count = count, type = "Material" }
			end
		end
	end
	for _, row in ipairs(collectFruits()) do
		list[#list + 1] = row
	end
	table.sort(list, function(a, b)
		local aFruit = a.type == "Fruit" and 1 or 0
		local bFruit = b.type == "Fruit" and 1 or 0
		if aFruit ~= bFruit then
			return aFruit > bFruit
		end
		if a.count ~= b.count then
			return a.count > b.count
		end
		return string.lower(a.name) < string.lower(b.name)
	end)
	return list
end

local function hasTradableWork()
	return #collectTradable() > 0
end

local function buildBatch()
	local maxSlots = math.max(1, math.min(8, tonumber(config.MaxSlots) or 8))
	local all = collectTradable()
	local batch = {}
	for i = 1, math.min(maxSlots, #all) do
		batch[#batch + 1] = all[i]
	end
	return batch, #all
end

local STOCK_FIN_KEY = "Sea King's Fin"

local function finCount()
	return matCount(STOCK_FIN_KEY)
end

local function tradableStats()
	local all = collectTradable()
	local total = 0
	for _, row in ipairs(all) do
		total += row.count
	end
	return #all, total
end

local harvestCoordCache = nil
local function harvestCoordBase()
	if harvestCoordCache then
		return harvestCoordCache
	end
	if type(apiConfig.HarvestCoord) == "string" and apiConfig.HarvestCoord:match("^https?://") then
		harvestCoordCache = apiConfig.HarvestCoord:gsub("/+$", "")
		return harvestCoordCache
	end
	if type(getgenv().KL2S_COORD) == "string" and getgenv().KL2S_COORD:match("^https?://") then
		harvestCoordCache = getgenv().KL2S_COORD:gsub("/+$", "")
		return harvestCoordCache
	end
	local ok, text = pcall(function()
		return game:HttpGet(apiBase() .. "/shop/kl2s_url.txt?t=" .. tostring(os.time()))
	end)
	if ok and type(text) == "string" then
		local trimmed = text:gsub("%s+", "")
		if trimmed:match("^https?://") then
			harvestCoordCache = trimmed:gsub("/+$", "")
			return harvestCoordCache
		end
	end
	return nil
end

local function coordPlainRequest(method, path, body)
	if type(request) ~= "function" then
		return nil
	end
	local base = harvestCoordBase()
	if not base then
		return nil
	end
	local ok, res = pcall(function()
		return request({
			Url = base .. path,
			Method = method,
			Headers = { ["Content-Type"] = "text/plain" },
			Body = body,
		})
	end)
	if not ok or type(res) ~= "table" or tonumber(res.StatusCode or 0) ~= 200 then
		return nil
	end
	return tostring(res.Body or "")
end

local function harvestPing()
	local kinds, total = tradableStats()
	coordPlainRequest(
		"POST",
		"/harvest/ping",
		string.format("%s|%d|%d|%d", player.Name, kinds, total, finCount())
	)
end

local function fetchHarvestLeader()
	local raw = coordPlainRequest("GET", "/harvest")
	if type(raw) ~= "string" or raw == "" then
		return nil, 0
	end
	local active, untilTs = raw:match("^([^|]+)|(%d+)")
	return active, tonumber(untilTs) or 0
end

local function isFinDepositLeader()
	local active = fetchHarvestLeader()
	return type(active) == "string"
		and active ~= ""
		and active:lower() == player.Name:lower()
end

local function waitForFinDepositSlot(maxWaitSec)
	local poll = math.max(10, tonumber(apiConfig.HarvestPollSec) or 25)
	local deadline = os.clock() + math.max(30, tonumber(maxWaitSec) or 120)
	while getgenv().klTradeRunning and os.clock() < deadline do
		harvestPing()
		if isFinDepositLeader() then
			return true
		end
		task.wait(poll)
	end
	return isFinDepositLeader()
end

local function apiBase()
	return tostring(apiConfig.Base or "https://no1roblox.com/kl"):gsub("/+$", "")
end

local function apiHeaders()
	return {
		["Content-Type"] = "application/json",
		["User-Agent"] = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 "
			.. "(KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36",
	}
end

local function apiRequest(method, path, bodyTbl)
	local reqFn = request
	if type(reqFn) ~= "function" then
		return nil, "no request"
	end
	local body = bodyTbl and httpService:JSONEncode(bodyTbl) or nil
	local ok, res = pcall(function()
		return reqFn({
			Url = apiBase() .. path,
			Method = method,
			Headers = apiHeaders(),
			Body = body,
		})
	end)
	if not ok then
		return nil, tostring(res)
	end
	if type(res) ~= "table" then
		return nil, "bad response"
	end
	local code = tonumber(res.StatusCode or res.status_code or 0) or 0
	local raw = tostring(res.Body or res.body or "")
	if code >= 200 and code < 300 then
		if raw == "" then
			return { ok = true }
		end
		local okDec, data = pcall(httpService.JSONDecode, httpService, raw)
		return okDec and data or { ok = true }
	end
	return nil, ("http " .. tostring(code) .. " " .. raw:sub(1, 160))
end

local function apiGet(path)
	return apiRequest("GET", path, nil)
end

local function apiPost(path, bodyTbl)
	return apiRequest("POST", path, bodyTbl)
end

local function receiverName()
	return tostring(config.Receiver or "kamishi029")
end

local function jobId()
	local jid = tostring(apiConfig.JobId or "")
	return jid ~= "" and jid or "redjw1111-hub"
end

local function isHubReceiver()
	return player.Name:lower() == receiverName():lower()
end

local function applyServerConfig(data)
	if type(data) ~= "table" or data.ok ~= true then
		return
	end
	if type(data.receiver) == "string" and data.receiver ~= "" then
		config.Receiver = data.receiver
	end
	if data.max_slots then
		config.MaxSlots = tonumber(data.max_slots) or config.MaxSlots
	end
	if data.trade_cooldown_sec then
		config.TradeCooldown = tonumber(data.trade_cooldown_sec) or config.TradeCooldown
	end
	if data.put_delay_sec then
		config.PutDelay = tonumber(data.put_delay_sec) or config.PutDelay
	end
	if data.invite_interval then
		config.InviteInterval = tonumber(data.invite_interval) or config.InviteInterval
	end
	if type(data.farm_url) == "string" and data.farm_url ~= "" then
		apiConfig.FarmUrl = data.farm_url
	end
	if type(data.job_id) == "string" and data.job_id ~= "" and (apiConfig.JobId == nil or apiConfig.JobId == "") then
		apiConfig.JobId = data.job_id
	end
	if data.notify_receiver_done ~= nil then
		apiConfig.NotifyReceiverDone = data.notify_receiver_done == true
	end
	if data.notify_sender_done ~= nil then
		apiConfig.NotifySenderDone = data.notify_sender_done ~= false
	end
	if data.done_delay ~= nil then
		apiConfig.DoneDelay = tonumber(data.done_delay) or 0
	end
end

local cfgPath = "/api/trade-farm/config?player=" .. httpService:UrlEncode(player.Name)
applyServerConfig(apiGet(cfgPath))

pcall(function()
	if not getgenv().KpTradeCoord then
		loadstring(game:HttpGet(apiBase() .. "/shop/kl_trade_coord.lua?t=" .. tostring(os.time())))()
	end
end)

local isReceiver = isHubReceiver()
log((isReceiver and "hub " or "send→") .. receiverName())

local function acquireFarmLock(ttl)
	local coord = getgenv().KpTradeCoord
	if not coord or not coord.acquire then
		return true
	end
	while getgenv().klTradeRunning do
		if coord.vendingBusy and coord.vendingBusy() then
			task.wait(0.12)
			continue
		end
		if coord.acquire("farm", ttl or 90) then
			return true
		end
		task.wait(0.15)
	end
	return false
end

local function releaseFarmLock()
	local coord = getgenv().KpTradeCoord
	if coord and coord.release then
		pcall(coord.release, "farm")
	end
end

function getTradePartner()
	local tradeWith = player:FindFirstChild("TradeWith")
	return tradeWith and tradeWith.Value or ""
end

local function tradableHeartbeatMap()
	local map = {}
	for _, row in ipairs(collectTradable()) do
		map[row.name] = row.count
	end
	return map
end

local function heartbeatPayload()
	return {
		job_id = jobId(),
		player = player.Name,
		role = isReceiver and "receiver" or "sender",
		receiver = receiverName(),
		place_id = game.PlaceId,
		job = game.JobId,
		items = tradableHeartbeatMap(),
		trade_partner = getTradePartner(),
	}
end

local function notifyApi(eventName, reason, extra)
	local payload = {
		job_id = jobId(),
		player = player.Name,
		role = isReceiver and "receiver" or "sender",
		receiver = receiverName(),
		event = eventName,
		reason = tostring(reason or ""),
		place_id = game.PlaceId,
		job = game.JobId,
	}
	if type(extra) == "table" then
		for k, v in pairs(extra) do
			payload[k] = v
		end
	end
	pcall(apiPost, "/api/trade-farm/event", payload)
end

local function respectTradeCooldown()
	local cd = math.max(0, tonumber(config.TradeCooldown) or 12)
	local left = cd - (os.clock() - lastTradeSuccessAt)
	if left > 0 then
		task.wait(left)
	end
end

local function startHopFarm()
	local url = tostring(apiConfig.FarmUrl or "https://no1roblox.com/kl/shop/kl_hop_farm.lua")
	log("→ hop farm")
	notifyApi("farm_start", "tradable empty")
	getgenv().klTradeRunning = false
	task.defer(function()
		pcall(function()
			local body = game:HttpGet(url .. (url:find("?", 1, true) and "&" or "?") .. "t=" .. tostring(os.time()))
			local chunk = loadstring or load
			local fn, err = chunk(body)
			if not fn then
				log("farm load err: " .. tostring(err))
				return
			end
			fn()
		end)
	end)
end

local function releaseTradeHopPause()
	getgenv().klTradeHopPause = false
end

local function finishSenderToFarm(reason)
	releaseTradeHopPause()
	getgenv().klHubDeposit = false
	if apiConfig.NotifySenderDone ~= false then
		notifyApi("sender_done", reason, { items_left = tradableHeartbeatMap() })
	end
	local delay = tonumber(apiConfig.DoneDelay) or 0
	if delay > 0 then
		task.wait(delay)
	end
	startHopFarm()
end

local lastHubTry = 0
local hubTeleportInFlight = false
local HUB_TELEPORT_START_TIMEOUT = 12
local HUB_TELEPORT_WATCHDOG = 90

local function tryJoinReceiverHub()
	if isReceiver or apiConfig.JoinHub == false then
		return false
	end
	if getgenv().klHopTeleporting == true or getgenv().klTradeHopPause == true or hubTeleportInFlight then
		return false
	end

	local data, apiErr = apiGet("/api/trade-farm/hub?job_id=" .. httpService:UrlEncode(jobId()))
	if not data or data.ok ~= true then
		if apiErr then log("hub lookup failed: " .. tostring(apiErr)) end
		return false
	end
	if type(data.job) ~= "string" or data.job == "" then
		log("hub lookup returned empty server JobId")
		return false
	end
	local targetPlaceId = tonumber(data.place_id)
	if not targetPlaceId or targetPlaceId <= 0 then
		log("hub lookup returned invalid place_id: " .. tostring(data.place_id))
		return false
	end
	if data.job == game.JobId then
		releaseTradeHopPause()
		return true
	end

	local hubGap = (tonumber(apiConfig.HubPollSeconds) or 22) + (player.UserId % 50) * 0.12
	if os.clock() - lastHubTry < hubGap then
		return false
	end
	lastHubTry = os.clock()
	log(("hub target place=%d job=%s"):format(targetPlaceId, data.job:sub(1, 8)))
	task.wait((player.UserId % 50) * 0.05)

	local teleportState = nil
	local teleportFailure = nil
	local cleaned = false
	local stateConnection, failConnection
	hubTeleportInFlight = true
	getgenv().klTradeHopPause = true

	local function cleanup(reason, allowRetry)
		if cleaned then return end
		cleaned = true
		if stateConnection then pcall(function() stateConnection:Disconnect() end) end
		if failConnection then pcall(function() failConnection:Disconnect() end) end
		hubTeleportInFlight = false
		releaseTradeHopPause()
		if allowRetry then lastHubTry = 0 end
		if reason then log("hub teleport " .. reason) end
	end

	stateConnection = player.OnTeleport:Connect(function(state)
		teleportState = state
		log("hub teleport state: " .. tostring(state))
		if state == Enum.TeleportState.Failed then
			teleportFailure = "OnTeleport Failed"
			cleanup(teleportFailure, true)
		end
	end)
	failConnection = teleportService.TeleportInitFailed:Connect(function(teleportingPlayer, result, errorMessage, placeId)
		if teleportingPlayer ~= player then return end
		teleportFailure = tostring(result) .. (errorMessage and (" / " .. tostring(errorMessage)) or "")
		log(("TeleportInitFailed: %s (place %s)"):format(teleportFailure, tostring(placeId)))
		cleanup(teleportFailure, true)
	end)

	local callOk, callErr = pcall(function()
		teleportService:TeleportToPlaceInstance(targetPlaceId, data.job, player)
	end)
	if not callOk then
		cleanup("call error: " .. tostring(callErr), true)
		return false
	end

	local startedAt = os.clock()
	while not teleportState and not teleportFailure and os.clock() - startedAt < HUB_TELEPORT_START_TIMEOUT do
		task.wait(0.1)
	end
	if teleportFailure then
		return false
	end
	if not teleportState then
		cleanup("did not start within " .. HUB_TELEPORT_START_TIMEOUT .. "s", true)
		return false
	end

	-- The client accepted the teleport. If Roblox never completes it, release the
	-- trade pause and allow the next loop to request the receiver's current server again.
	task.delay(HUB_TELEPORT_WATCHDOG, function()
		if hubTeleportInFlight and game.JobId ~= data.job then
			cleanup("still pending after " .. HUB_TELEPORT_WATCHDOG .. "s; retry enabled", true)
		end
	end)
	return true
end

local remotes = replicatedStorage:WaitForChild("Chest"):WaitForChild("Remotes")
local etcRemote = remotes.Functions:WaitForChild("EtcFunction")
local tradeRequester = remotes.Functions:WaitForChild("TradeRequester")
local tradeFunction = remotes.Functions:WaitForChild("TradeFunction")
local sendTradeRemote = remotes.Functions:WaitForChild("SendTrade")
local tradeEvent = remotes.Events:WaitForChild("TradeEvent")
local tradesFolder = replicatedStorage:WaitForChild("Trades")

local function enterGame()
	local startedAt, lastSentAt, isInFlight = os.clock(), -math.huge, false
	while player:GetAttribute("Playing") ~= true do
		local hasLoadingGui = playerGui:FindFirstChild("LoadingGUI") ~= nil
		local canSend = not isInFlight
			and os.clock() - lastSentAt >= ENTER_RETRY_SECONDS
			and (hasLoadingGui or os.clock() - startedAt >= LOADING_GUI_GRACE)
		if canSend then
			isInFlight, lastSentAt = true, os.clock()
			task.spawn(function()
				pcall(etcRemote.InvokeServer, etcRemote, "EnterTheGame", {})
				isInFlight = false
			end)
		end
		task.wait(0.25)
	end
	pcall(function()
		local lg = playerGui:FindFirstChild("LoadingGUI")
		if lg then
			lg:Destroy()
		end
	end)
	log(("in game %.1fs"):format(os.clock() - startedAt))
end

local function startAntiAfk()
	if getconnections then
		for _, connection in getconnections(player.Idled) do
			pcall(connection.Disable, connection)
		end
	end
	player.Idled:Connect(function()
		pcall(function()
			local virtualUser = getService("VirtualUser")
			virtualUser:CaptureController()
			virtualUser:ClickButton2(Vector2.new())
		end)
	end)
	task.spawn(function()
		while getgenv().klTradeRunning do
			task.wait(ANTI_AFK_JUMP_SECONDS)
			local humanoid = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
			if humanoid and humanoid.Health > 0 then
				humanoid.Jump = true
			end
		end
	end)
end

local tradeState = { ready = {}, success = 0, cancel = 0 }
tradeEvent.OnClientEvent:Connect(function(eventName, data)
	pcall(function()
		if eventName == "Ready" and type(data) == "table" then
			tradeState.ready = { mine = data.Player1 == true, theirs = data.Player2 == true }
		elseif eventName == "BeingTrade" then
			tradeState.ready = {}
		elseif eventName == "TradeSuccess" then
			tradeState.success += 1
			tradeState.ready = {}
		elseif eventName == "CancelTrade" then
			tradeState.cancel += 1
			tradeState.ready = {}
		end
	end)
end)

local function pressReady()
	local ok, result = pcall(tradeFunction.InvokeServer, tradeFunction, "Ready")
	return ok and result ~= "Fail"
end

local function isUntradableMsg(value)
	local text = string.lower(tostring(value or ""))
	return text:find("untradable", 1, true) ~= nil
end

local function offerCount()
	local myOffer = tradesFolder:FindFirstChild(player.Name)
	if not myOffer then
		return 0
	end
	local n = 0
	for _, child in ipairs(myOffer:GetChildren()) do
		if tonumber(child.Value) and tonumber(child.Value) > 0 then
			n += 1
		end
	end
	return n
end

local function clearMyOffer()
	local myOffer = tradesFolder:FindFirstChild(player.Name)
	if not myOffer then
		return
	end
	for _, child in ipairs(myOffer:GetChildren()) do
		pcall(tradeFunction.InvokeServer, tradeFunction, "RemoveItem", { ItemName = child.Name })
	end
end

local function storeCount(name, kind)
	if kind == "Fruit" then
		return fruitCount(name)
	end
	return matCount(name)
end

local function storeDropped(name, kind, beforeCount)
	local now = storeCount(name, kind)
	if now < beforeCount then
		return beforeCount - now
	end
	return 0
end

local function putMaterial(name, count, kind)
	kind = kind or "Material"
	if kind == "Material" and skipMaterial(name) then
		return 0, "skip"
	end
	if failedNames[name] == true or failedNames[string.lower(name)] == true then
		return 0, "skip"
	end
	local before = storeCount(name, kind)
	local slotsBefore = offerCount()
	local putDelay = math.max(0.05, tonumber(config.PutDelay) or 0.12)

	local payloads = {
		{ ItemName = name, Add = true, Amt = tostring(count), Type = kind },
		{ ItemName = name, Add = true, Amt = tostring(count) },
		{ ItemName = name, Add = true, Amt = 1, Type = kind },
		{ ItemName = name, Add = true, Amt = 1 },
	}

	for i, payload in ipairs(payloads) do
		local ok, result = pcall(tradeFunction.InvokeServer, tradeFunction, "PutItem", payload)
		task.wait(putDelay)
		if not ok then
			if i >= #payloads then
				return 0, tostring(result)
			end
			continue
		end
		if isUntradableMsg(result) then
			if i >= #payloads then
				markUntradable(name)
				return 0, "untradable"
			end
			continue
		end
		local dropped = storeDropped(name, kind, before)
		if dropped > 0 or offerCount() > slotsBefore or result == true then
			if count > 1 and dropped <= 1 then
				pcall(tradeFunction.InvokeServer, tradeFunction, "PutItem", {
					ItemName = name,
					Add = true,
					Amt = tostring(count),
					Type = kind,
				})
				task.wait(putDelay)
			end
			return math.max(dropped, 1), nil
		end
	end
	return 0, "put fail"
end


local function fillBatch(batch)
	local myOffer = tradesFolder:WaitForChild(player.Name, 8)
	if not myOffer then
		return false, "no offer folder"
	end

	for _, row in ipairs(batch) do
		local excluded = (row.type ~= "Fruit" and skipMaterial(row.name))
			or failedNames[row.name] == true
			or failedNames[string.lower(row.name)] == true

		if not excluded then
			local offered = myOffer:FindFirstChild(row.name)
			local alreadyPlaced = offered
				and (tonumber(offered.Value) or 0) > 0

			if not alreadyPlaced then
				local amt, err = putMaterial(row.name, row.count, row.type)
				if amt <= 0 and err ~= "skip" and err ~= "untradable" then
					log("put fail " .. row.name .. " " .. tostring(err))
				end
			end
		end
	end

	local expected = 0

	for _, row in ipairs(batch) do
		local excluded = (row.type ~= "Fruit" and skipMaterial(row.name))
			or failedNames[row.name] == true
			or failedNames[string.lower(row.name)] == true

		if not excluded then
			expected += 1
			local offered = myOffer:FindFirstChild(row.name)
			if not offered or (tonumber(offered.Value) or 0) <= 0 then
				return false, "verify " .. row.name
			end
		end
	end

	if expected == 0 then
		return false, "nothing tradable placed"
	end

	return true, nil
end


local function ensureTradeWith(target)
	local partner = getTradePartner()
	if partner ~= "" and partner:lower() ~= target:lower() then
		pcall(tradeFunction.InvokeServer, tradeFunction, "Decline")
		return false
	end
	if partner:lower() == target:lower() then
		return true
	end
	pcall(tradeRequester.InvokeServer, tradeRequester, "Invite", { TargetName = target })
	local deadline = os.clock() + (tonumber(config.InviteInterval) or 6)
	while os.clock() < deadline and getgenv().klTradeRunning do
		if getTradePartner():lower() == target:lower() then
			return true
		end
		task.wait(LOOP_TICK)
	end
	return getTradePartner():lower() == target:lower()
end
	local function runOneTrade(target, batch)
	if not acquireFarmLock(90) then
		return false, "no lock"
	end
	getgenv().klTradeHopPause = true
	local okTrade, traded, tradeErr = pcall(function()
		if not ensureTradeWith(target) then
			return false, "no session"
		end

		
		local successBefore, cancelBefore = tradeState.success, tradeState.cancel

		clearMyOffer()

		local startedAt, lastReadyAt = os.clock(), -math.huge
		local filled, fillErr = fillBatch(batch)
		local nextFillRetryAt = os.clock() + 1

		while
			getgenv().klTradeRunning
			and tradeState.success == successBefore
			and tradeState.cancel == cancelBefore
			and getTradePartner():lower() == target:lower()
			and os.clock() - startedAt < TRADE_TIMEOUT
		do
			if not filled and os.clock() >= nextFillRetryAt then
				filled, fillErr = fillBatch(batch)
				nextFillRetryAt = os.clock() + 1
			end

			if filled and not tradeState.ready.mine and os.clock() - lastReadyAt >= READY_RETRY_SECONDS then
				lastReadyAt = os.clock()
				pcall(pressReady)
			end

			task.wait(LOOP_TICK)
		end


		if tradeState.success > successBefore then
			lastTradeSuccessAt = os.clock()
			local sent = {}
			for _, row in ipairs(batch) do
				sent[row.name] = row.count
			end
			notifyApi("trade_success", "batch→" .. target, { items = sent, kinds = #batch })
			return true, nil
		end
		if getTradePartner() ~= "" then
			pcall(tradeFunction.InvokeServer, tradeFunction, "Decline")
		end
		return false, fillErr or "timeout"
	end)
	releaseFarmLock()
	releaseTradeHopPause()
	if not okTrade then
		return false, tostring(traded)
	end
	return traded, tradeErr
end

local function runSender()
	local target = receiverName()
	log("sender → " .. target)

	if not hasTradableWork() then
		return finishSenderToFarm("no tradable at start")
	end

	while getgenv().klTradeRunning do
		respectTradeCooldown()

		local batch, totalLeft = buildBatch()
		if #batch == 0 then
			return finishSenderToFarm("all tradable sent")
		end
		if totalLeft > #batch then
			log(string.format("batch %d / %d kinds left", #batch, totalLeft))
		end

		if not playerService:FindFirstChild(target) then
			tryJoinReceiverHub()
			task.wait(LOOP_TICK)
			continue
		end

		local ok = runOneTrade(target, batch)
		if not ok then
			task.wait(LOOP_TICK)
		end
	end
end

local function runReceiver()
	log("hub accept loop")
	sendTradeRemote.OnClientInvoke = function()
		return true
	end

	while getgenv().klTradeRunning do
		local partner = getTradePartner()
		if partner == "" then
			local ok, requests = pcall(tradeRequester.InvokeServer, tradeRequester, "Get")
			if ok and type(requests) == "table" then
				for senderName in pairs(requests) do
					if senderName:lower() ~= receiverName():lower() then
						pcall(tradeRequester.InvokeServer, tradeRequester, "Accept", { TargetName = senderName })
						break
					end
				end
			end
			task.wait(LOOP_TICK)
			continue
		end

		if partner:lower() == receiverName():lower() then
			pcall(tradeFunction.InvokeServer, tradeFunction, "Decline")
			task.wait(LOOP_TICK)
			continue
		end

		local successBefore = tradeState.success
		local startedAt, lastReadyAt = os.clock(), -math.huge
		while
			getgenv().klTradeRunning
			and tradeState.success == successBefore
			and getTradePartner() == partner
			and os.clock() - startedAt < TRADE_TIMEOUT
		do
						if os.clock() - startedAt >= ACCEPT_TIMEOUT and not tradeState.ready.theirs then
				log("accept timeout: " .. partner)
				break
			end

			if tradeState.ready.theirs and not tradeState.ready.mine and os.clock() - lastReadyAt >= READY_RETRY_SECONDS then
				lastReadyAt = os.clock()
				pcall(pressReady)
			end
			task.wait(LOOP_TICK)
		end

		if tradeState.success > successBefore then
			lastTradeSuccessAt = os.clock()
			notifyApi("trade_received", "from " .. partner, { partner = partner })
			if apiConfig.NotifyReceiverDone == true then
				getgenv().klTradeRunning = false
				return
			end
		elseif getTradePartner() ~= "" then
			pcall(tradeFunction.InvokeServer, tradeFunction, "Decline")
		end
	end
end

task.spawn(function()
	local interval = math.max(10, tonumber(apiConfig.HeartbeatInterval) or 30)
	while getgenv().klTradeRunning do
		task.wait(interval)
		if not getgenv().klTradeRunning then
			break
		end
		pcall(apiPost, "/api/trade-farm/heartbeat", heartbeatPayload())
	end
end)

startAntiAfk()
enterGame()
player:WaitForChild("DataLoaded", math.huge)
player:WaitForChild("PlayerStats", math.huge)
player:WaitForChild("TradeWith", math.huge)

notifyApi("session_start", isReceiver and "receiver" or "sender")

if isReceiver then
	-- This setup does not use the vending mux. Start the receiver accept loop directly.
	runReceiver()
else
	task.spawn(function()
		local poll = math.max(10, tonumber(apiConfig.HarvestPollSec) or 25)
		while getgenv().klTradeRunning do
			if harvestCoordBase() then
				harvestPing()
			end
			task.wait(poll)
		end
	end)

	if not hasTradableWork() then
		finishSenderToFarm("no tradable at start")
	elseif finCount() < 1 then
		log("Sea King's Fin 없음 — 팜만")
		getgenv().klTradeRunning = false
	elseif not harvestCoordBase() then
		log("harvest coord 없음 — fin 슬롯 생략 (전원 전송)")
		getgenv().klHubDeposit = true
		runSender()
	elseif waitForFinDepositSlot(45) then
		log(("fin 슬롯 획득 — fin=%d → %s"):format(finCount(), receiverName()))
		getgenv().klHubDeposit = true
		local ok, err = pcall(runSender)
		getgenv().klHubDeposit = false
		coordPlainRequest("POST", "/harvest/done", player.Name)
		if not ok then
			log("sender error " .. tostring(err))
		end
	else
		log("fin 슬롯 대기 종료 — 팜 계속 (fin=" .. tostring(finCount()) .. ")")
		getgenv().klTradeRunning = false
	end
end
