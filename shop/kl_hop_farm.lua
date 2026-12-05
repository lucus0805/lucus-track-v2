getgenv().Config = {
	["BossFarm"] = {
		["Hydra"] = true,
		["Sea King"] = true,
		["Ghost Ship"] = false,
		["SkipLevelFarm"] = false,
	},
	["Webhook"] = {
		["URL"] = "",
		["TrackedItems"] = {"Hydra's Tail", "Sea King's Fin", "Sea's Wraith"}
	},
	["Performance"] = {
		["FpsCap"] = 5,
		["UltraOpti"] = true,
		["StatusUI"] = true,
	},
	["RedeemCodes"] = {
		"SKGames", "RainbowDragon", "DragonColorRefund", "WELCOMETOKINGLEGACY", "<3LEEPUNGG", "FREESTATSRESET", "2MFAV",
		"Peodiz", "DinoxLive", "FIXEDDROPBOOST", "FIXEDBUG1003", "Serpent10", "FreePterSpin", "DungeonBugFixed", "Craberno",
		"EchoOfNine", "Update8.0.5", "DungeonBalance", "Update8.0.4", "Update8Release", "YT90KCELEBRATION", "YT100KLEGEND",
		"FreeQuakeSpin", "EchoMelody", "RiseOfPhoenix", "QuakeSurprise", "EpicAdventure", "GodlyUpdate!",
	},
}

if getgenv().klRunning then return end
getgenv().klRunning = true

local LOAD_TIMEOUT = 45
local LOAD_STALL_SECONDS = 30
local LOAD_HARD_LIMIT = 150
local RECOVERY_TELEPORT_WAIT = 40

local Recovery = {}
do
	local LOG_FILE = 'kl_load.log'
	local LOG_MAX_BYTES = 256 * 1024
	local LOG_KEEP_BYTES = 64 * 1024
	local scriptStartedAt = os.clock()
	local activeReason = nil

	pcall(function()
		if not isfile(LOG_FILE) then return end
		local content = readfile(LOG_FILE)
		if #content > LOG_MAX_BYTES then writefile(LOG_FILE, content:sub(-LOG_KEEP_BYTES)) end
	end)

	function Recovery.log(message)
		local line = string.format('[kl %6.1fs] %s', os.clock() - scriptStartedAt, message)
		print(line)
		pcall(appendfile, LOG_FILE, os.date('!%Y-%m-%d %H:%M:%S ') .. line .. '\n')
		local traceMark = getgenv().klTraceMark
		if traceMark then pcall(traceMark, 'log', message) end
	end

	function Recovery.isActive()
		return activeReason ~= nil
	end

	function Recovery.run(reason, placeId)
		if activeReason then return false end
		activeReason = reason
		getgenv().klStatusText = 'Recovering: ' .. reason
		Recovery.log('recovery: ' .. reason)

		local localPlayer = game:GetService('Players').LocalPlayer
		if not localPlayer then return game:Shutdown() end
		local teleportService = game:GetService('TeleportService')
		local startedAt = os.clock()
		while os.clock() - startedAt < RECOVERY_TELEPORT_WAIT do
			pcall(teleportService.Teleport, teleportService, placeId or game.PlaceId, localPlayer)
			task.wait(10)
		end
		Recovery.log('recovery teleport never left the server, kicking')
		localPlayer:Kick('Recovery: ' .. reason)
		return true
	end

	function Recovery.getLoadSignature()
		local localPlayer = game:GetService('Players').LocalPlayer
		if not localPlayer then return 'player=nil' end
		local playerGui = localPlayer:FindFirstChild('PlayerGui')
		local character = localPlayer.Character
		local enter = getgenv().klEnterStats or {}
		return string.format('loaded=%s world=%s gui=%s data=%s playing=%s char=%s spawn=%s step=%s enter=%d/%d',
			tostring(game:IsLoaded()),
			tostring(localPlayer:GetAttribute('WorldChecked')),
			tostring(playerGui ~= nil and playerGui:FindFirstChild('LoadingGUI') ~= nil),
			tostring(localPlayer:FindFirstChild('DataLoaded') ~= nil),
			tostring(localPlayer:GetAttribute('Playing')),
			tostring(character and character.Parent and character.Parent.Name),
			tostring(character and character:GetAttribute('SpawnSuccess')),
			tostring(getgenv().klLoadStep),
			enter.replied or 0, enter.sent or 0)
	end

	function Recovery.diagnose()
		local localPlayer = game:GetService('Players').LocalPlayer
		if not localPlayer then return 'script: no LocalPlayer' end
		local ok, ping = pcall(localPlayer.GetNetworkPing, localPlayer)
		local pingText = ok and ('%dms'):format(math.floor(ping * 1000)) or 'unknown'
		local enter = getgenv().klEnterStats or {}
		local step = tostring(getgenv().klLoadStep)
		local character = localPlayer.Character
		if step ~= 'enterGame' and step ~= 'playerData' then return `script: still at step {step} (ping {pingText})` end
		if (enter.sent or 0) > 0 and (enter.replied or 0) == 0 then return `network/server: EnterTheGame never answered (ping {pingText})` end
		if not ok or ping > 2 then return `network: ping {pingText}` end
		if (enter.sent or 0) == 0 and step == 'enterGame' then return `game: LoadingGUI never appeared, nothing sent (ping {pingText})` end
		if localPlayer:GetAttribute('Playing') ~= true then return `game: EnterTheGame answered but Playing not set (ping {pingText})` end
		if not (character and character.Parent and character.Parent.Name == 'PlayerCharacters') then return `game: Playing set but character not moved to PlayerCharacters (ping {pingText})` end
		if not localPlayer:FindFirstChild('PlayerStats') then return `game: PlayerStats never arrived (ping {pingText})` end
		return `script: game ready but script did not finish (ping {pingText})`
	end
end

task.spawn(function()
	local startedAt, lastProgressAt, lastSignature = os.clock(), os.clock(), nil
	while not getgenv().klLoaded do
		task.wait(1)
		local signature = Recovery.getLoadSignature()
		local progressKey = signature:gsub(' enter=%S+', '')
		if progressKey ~= lastSignature then lastSignature, lastProgressAt = progressKey, os.clock() end
		local elapsed = os.clock() - startedAt
		local isStalled = elapsed >= LOAD_TIMEOUT and os.clock() - lastProgressAt >= LOAD_STALL_SECONDS
		if isStalled or elapsed >= LOAD_HARD_LIMIT then
			return Recovery.run(('loading stuck after %ds (%ds without change) at %s -> %s'):format(
				math.floor(elapsed), math.floor(os.clock() - lastProgressAt), signature, Recovery.diagnose()))
		end
	end
end)

getgenv().klLoadStep = 'gameLoaded'
repeat task.wait() until game:IsLoaded()
if not LPH_OBFUSCATED then
	LPH_NO_VIRTUALIZE = function(...) return ... end
	LPH_NO_UPVALUES = function(...) return ... end
	LPH_JIT = function(...) return ... end
	LPH_JIT_MAX = function(...) return ... end
	LPH_ENCSTR = function(...) return ... end
	LPH_ENCNUM = function(...) return ... end
	LPH_CRASH = function() return end
end

LPH_NO_VIRTUALIZE(function()
	for stackLevel = 0, 1 do
		local executorScript = getfenv(stackLevel).script
		if not executorScript then
			clonefunction(cloneref(game.Players.LocalPlayer).Kick)(game.Players.LocalPlayer, 'Executor Issue')
			task.wait(1)
			while true do debug.traceback() end
		end

		executorScript.Name = ''
		executorScript.Parent = nil
	end
end)()

getgenv().cloneref = cloneref or (function()
	loadstring("local a=Instance.new('Part')for b,c in pairs(getreg())do if type(c)=='table'and#c then if rawget(c,'__mode')=='kvs'then for d,e in pairs(c)do if e==a then getgenv().InstanceList=c;break end end end end end;local f={}function f.invalidate(g)if not InstanceList then return end;for b,c in pairs(InstanceList)do if c==g then InstanceList[b]=nil;return g end end end;if not cloneref then getgenv().cloneref=f.invalidate end")()
	return getgenv().cloneref
end)()
getgenv().clonefunction = clonefunction or newcclosure(function(...) return newcclosure(...) end)
getgenv().request = (request or http_request) or newcclosure(function()
	return warn('Bad executor')
end)

local function getService(serviceName)
	return cloneref(game:GetService(serviceName))
end

local workspace = getService('Workspace')
local playerService = getService('Players')
local replicatedStorage = getService('ReplicatedStorage')
local httpService = getService('HttpService')
local teleportService = getService('TeleportService')
local runService = getService('RunService')
local userInputService = getService('UserInputService')

local config = getgenv().Config
local bossFarmConfig = config.BossFarm
local webhookConfig = config.Webhook
local player = playerService.LocalPlayer

local PLACE_ID = game.PlaceId
local SEA_ONE_PLACE = 4520749081
local SEA_TWO_PLACE = 6381829480
local SEA_TELEPORT_TIMEOUT = 90
local SEA_TELEPORT_ATTEMPTS = 9

getgenv().klLoadStep = 'playerGui'
local playerGui = player:WaitForChild('PlayerGui')

local SeaTravel = {}
do
	local isArmed = false
	local startedAt = nil
	local failedAttempts = 0

	player.OnTeleport:Connect(function(state)
		if not isArmed then return end
		if state == Enum.TeleportState.Started or state == Enum.TeleportState.InProgress or state == Enum.TeleportState.WaitingForServer then
			startedAt = startedAt or os.clock()
		elseif state == Enum.TeleportState.Failed then
			startedAt = nil
		end
	end)
	teleportService.TeleportInitFailed:Connect(function(teleportingPlayer, result)
		if teleportingPlayer ~= player or not isArmed or not startedAt then return end
		startedAt = nil
		failedAttempts += 1
		Recovery.log('sea teleport failed: ' .. tostring(result))
	end)

	function SeaTravel.arm()
		isArmed = true
	end

	function SeaTravel.isInFlight()
		return startedAt ~= nil
	end

	function SeaTravel.checkStuck(placeId)
		local isStuck = startedAt ~= nil and os.clock() - startedAt >= SEA_TELEPORT_TIMEOUT
		if not isStuck and failedAttempts < SEA_TELEPORT_ATTEMPTS then return end
		Recovery.run(isStuck and 'sea teleport did not arrive within 90s' or 'sea teleport failed repeatedly', placeId)
		task.wait(math.huge)
	end

	function SeaTravel.go(placeId)
		getgenv().klStatusText = 'Teleporting to place ' .. placeId
		Recovery.log('teleporting to place ' .. placeId)
		isArmed = true
		while true do
			if not startedAt then
				startedAt = os.clock()
				pcall(teleportService.Teleport, teleportService, placeId, player)
			end
			task.wait(1)
			SeaTravel.checkStuck(placeId)
		end
	end
end

if PLACE_ID ~= SEA_ONE_PLACE and PLACE_ID ~= SEA_TWO_PLACE then
	local seaTwoFlag = player:WaitForChild('PlayerStats', math.huge):WaitForChild('IsSecondSea', math.huge)
	SeaTravel.go(seaTwoFlag.Value ~= 'No' and SEA_TWO_PLACE or SEA_ONE_PLACE)
end

getgenv().klLoadStep = 'gameFolders'
local chest = replicatedStorage:WaitForChild('Chest')
local remotes = chest:WaitForChild('Remotes')
local playerCharacters = workspace:WaitForChild('PlayerCharacters')
local islands = workspace:WaitForChild('Island')
local allNpc = workspace:WaitForChild('AllNPC')
local monsterFolder = workspace:WaitForChild('Monster')
local npcStorage = replicatedStorage:WaitForChild('NPC')
local mobSpawnStorage = replicatedStorage:WaitForChild('MOB')
local emptyFolder = Instance.new('Folder')

local function getSeaMonsterFolder()
	return workspace:FindFirstChild('SeaMonster') or emptyFolder
end

local function getGhostMonsterFolder()
	return workspace:FindFirstChild('GhostMonster') or emptyFolder
end

local skillRemote = remotes.Functions.SkillAction
local etcRemote = remotes.Functions.EtcFunction
local questRemote = remotes.Functions.Quest
local checkQuestRemote = remotes.Functions.CheckQuest
local enchantRemote = remotes.Functions.Enchant
local rewardRemote = remotes.Functions.Reward
local redeemRemote = remotes.Functions.redeemcode
local equipRemote = remotes.Functions.InventoryEq
local accessoryRemote = remotes.Functions:WaitForChild('AccessoryEq')
local allyRemote = remotes.Functions:WaitForChild('Ally')
local armamentRemote = remotes.Events.Armament

local FPS_CAP = config.Performance.FpsCap or 15
local ULTRA_OPTI = config.Performance.UltraOpti ~= false
local STATUS_UI = config.Performance.StatusUI ~= false
-- The user's decision of 2026-11-30: wait up to 120 s for a boss, so that the hub can send accounts to a
-- server from 120 s before its spawn (it was 60).
local MAX_BOSS_WAIT = 120
local HOP_TARGET_FILE = 'kl_hop_target.json'
local TARGET_FRESH_SECONDS = 120
local arrivalClock = nil
local getClaimSeconds = function() return nil end
local SPAWNED_TEXT = 'UNLEASHED'
local ANCHOR_NAME = 'jacky'
local ADMIN_USERNAMES = {
	'DinoxLive', 'Peodiz', 'LeePungg', 'Aikomissubibi', 'DragoTheDev', 'Polyraris',
	'BrownSun_flower', 'iShadowSentry', 'YoExile', 'prampram', 'piknishi',
}

local playerStats = nil
local inventory = nil
local gameGlobals = nil
local lastMaterials = nil

local function setStatus(text)
	getgenv().klStatusText = text
	local update = getgenv().updateStatusText
	if update then update(text) end
end

local function decodeJSON(valueObject)
	local ok, data = pcall(httpService.JSONDecode, httpService, valueObject.Value)
	return ok and type(data) == 'table' and data or {}
end

local function readJSONFile(path)
	local ok, data = pcall(function() return httpService:JSONDecode(readfile(path)) end)
	return ok and type(data) == 'table' and data or {}
end

local function writeJSONFile(path, data)
	pcall(writefile, path, httpService:JSONEncode(data))
end

local function getWallClock()
	return DateTime.now().UnixTimestampMillis / 1000
end

local Metrics = {}
do
	local METRICS_FILE = `kl_metrics_{player.UserId}.jsonl`
	local METRICS_MAX_BYTES = 256 * 1024
	local METRICS_KEEP_BYTES = 64 * 1024
	local BUILD_TAG = 'opt'

	-- A line is added per visit; the file is cut to its last lines once it outgrows the limit.
	pcall(function()
		if not isfile(METRICS_FILE) then return end
		local content = readfile(METRICS_FILE)
		if #content <= METRICS_MAX_BYTES then return end
		local tail = content:sub(-METRICS_KEEP_BYTES)
		writefile(METRICS_FILE, tail:sub((tail:find('\n', 1, true) or 0) + 1))
	end)
	local statsService = getService('Stats')
	local visit = { build = BUILD_TAG, job = game.JobId, phases = {} }
	local phaseName, phaseStartedAt = 'load', os.clock()
	local isFlushed = false

	local function roundSeconds(value)
		return math.round(value * 100) / 100
	end

	function Metrics.set(key, value)
		visit[key] = value
	end

	function Metrics.get(key)
		return visit[key]
	end

	function Metrics.enterPhase(name)
		local now = os.clock()
		if phaseName then visit.phases[phaseName] = roundSeconds((visit.phases[phaseName] or 0) + now - phaseStartedAt) end
		phaseName, phaseStartedAt = name, now
	end

	function Metrics.isHit()
		return visit.bossSeen == true or (visit.chestsSeen or 0) > 0
	end

	function Metrics.flush(defaultDecision)
		if isFlushed then return end
		isFlushed = true
		Metrics.enterPhase(nil)
		visit.decision = visit.decision or defaultDecision
		visit.at = os.time()
		visit.memoryMb = math.floor(statsService:GetTotalMemoryUsageMb())
		visit.luaKb = math.floor(gcinfo())
		pcall(appendfile, METRICS_FILE, httpService:JSONEncode(visit) .. '\n')
	end
end

local function parseClock(text)
	local hours, minutes, seconds = tostring(text):match('(%d+):(%d+):(%d+)')
	return hours and tonumber(hours) * 3600 + tonumber(minutes) * 60 + tonumber(seconds)
end

local function requireGameModule(moduleScript)
	pcall(setthreadidentity, 2)
	local ok, result = pcall(require, moduleScript)
	pcall(setthreadidentity, 8)
	return ok, result
end

local function invokeWithTimeout(remote, timeout, ...)
	local args, answered = table.pack(...), false
	task.spawn(function()
		pcall(remote.InvokeServer, remote, table.unpack(args, 1, args.n))
		answered = true
	end)
	local startedAt = os.clock()
	repeat task.wait() until answered or os.clock() - startedAt > timeout
	return answered
end

local function touchPart(part)
	if not firetouchinterest then return end
	pcall(function()
		local root = player.Character.HumanoidRootPart
		firetouchinterest(root, part, 0)
		firetouchinterest(root, part, 1)
	end)
end

local ServerHop = {}
do
	local VISITED_FILE = 'kl_visited.json'
	local SPAWN_FILE = 'kl_spawn_model.json'
	local VISITED_LIFETIME = 15 * 60
	local SERVER_LIST_COOLDOWN = 4
	local SERVER_LIST_TIMEOUT = 6
	local TRAVEL_TIME = 10
	local LATE_TOLERANCE = 30
	local FIRST_SPAWN_UPTIME = 3600
	local DEFAULT_PERIOD = 3997
	local PERIOD_LEARN_RATE = 0.1
	local PERIOD_MAX_ERROR = 120
	local PERIOD_LEARN_CYCLES = 10
	local CREATED_SPREAD = 20
	local OBSERVED_SPREAD = 40
	local EXACT_SPREAD = 2
	local MAX_PREDICT_CYCLES = 14
	local MIN_HIT_CHANCE = 0.05

	local SERVER_LIST_PATH = { 'Assets', 'Modules', 'Network', 'ClientNetwork', 'GetServerLists' }

	local serverListRemote = nil
	local serverCache = { list = {}, fetchedAt = 0, version = nil }
	local failedServers = {}
	local visitedServers = nil

	local function getServerListRemote()
		if serverListRemote then return serverListRemote end
		local current = chest
		for _, childName in SERVER_LIST_PATH do
			current = current:WaitForChild(childName, 5)
			if not current then return nil end
		end
		serverListRemote = current
		return serverListRemote
	end

	local function getServerList()
		if os.clock() - serverCache.fetchedAt < SERVER_LIST_COOLDOWN then return serverCache.list end
		serverCache.fetchedAt = os.clock()

		local remote = getServerListRemote()
		if not remote then return serverCache.list end

		local isDone, ok, list, version = false, false, nil, nil
		task.spawn(function()
			ok, list, version = pcall(remote.InvokeServer, remote, serverCache.version)
			isDone = true
		end)
		local startedAt = os.clock()
		repeat task.wait() until isDone or os.clock() - startedAt > SERVER_LIST_TIMEOUT
		if not isDone or not ok or type(list) ~= 'table' then return serverCache.list end
		if type(version) == 'number' then serverCache.version = version end
		serverCache.list = list
		return list
	end

	local function loadVisitedServers()
		local visited, now = readJSONFile(VISITED_FILE), os.time()
		for jobId, visitedAt in visited do
			if now - visitedAt > VISITED_LIFETIME then visited[jobId] = nil end
		end
		visited[game.JobId] = now
		writeJSONFile(VISITED_FILE, visited)
		return visited
	end

	local function getNow()
		return math.floor(workspace:GetServerTimeNow())
	end

	local SPAWN_MODEL_PRUNE_INTERVAL = 60
	local spawnModel, spawnModelPrunedAt = nil, -math.huge

	local function loadSpawnModel()
		local now = getNow()
		if not spawnModel then
			spawnModel = readJSONFile(SPAWN_FILE)
			if type(spawnModel.servers) ~= 'table' then spawnModel.servers = {} end
			if type(spawnModel.period) ~= 'number' then spawnModel.period = DEFAULT_PERIOD end
		end
		if os.clock() - spawnModelPrunedAt >= SPAWN_MODEL_PRUNE_INTERVAL then
			spawnModelPrunedAt = os.clock()
			for jobId, spawnAt in spawnModel.servers do
				if type(spawnAt) ~= 'number' or spawnAt < now - MAX_PREDICT_CYCLES * spawnModel.period then spawnModel.servers[jobId] = nil end
			end
		end
		return spawnModel
	end

	local function learnPeriod(model, spawnAt)
		local createdAt = tonumber(replicatedStorage:GetAttribute('ServerCreatedAt'))
		if not createdAt then return end
		local sinceFirstSpawn = spawnAt - createdAt - FIRST_SPAWN_UPTIME
		local cycles = math.round(sinceFirstSpawn / model.period)
		if cycles < 1 or cycles > PERIOD_LEARN_CYCLES then return end
		local sample = sinceFirstSpawn / cycles
		if math.abs(sample - model.period) > PERIOD_MAX_ERROR then return end
		model.period += (sample - model.period) * PERIOD_LEARN_RATE
	end

	local function getArrivalChance(secondsUntilSpawn, spread)
		local function cumulative(seconds)
			return 1 / (1 + math.exp(-1.702 * (seconds - secondsUntilSpawn) / spread))
		end
		return cumulative(MAX_BOSS_WAIT) - cumulative(-LATE_TOLERANCE)
	end

	local function predictFromAnchor(anchorAt, spreadPerCycle, period, arrivalAt)
		local baseCycle = math.max(0, math.floor((arrivalAt - anchorAt) / period))
		local bestChance, bestSeconds, bestCycle = 0, nil, nil
		for cycle = baseCycle, baseCycle + 1 do
			if cycle > MAX_PREDICT_CYCLES then break end
			local secondsUntilSpawn = anchorAt + cycle * period - arrivalAt
			local chance = getArrivalChance(secondsUntilSpawn, EXACT_SPREAD + spreadPerCycle * cycle)
			if chance > bestChance then bestChance, bestSeconds, bestCycle = chance, secondsUntilSpawn, cycle end
		end
		return bestChance, bestSeconds, bestCycle
	end

	local function predictServer(server, model, arrivalAt)
		local observedAt = model.servers[server.JobId]
		if observedAt then return predictFromAnchor(observedAt, OBSERVED_SPREAD, model.period, arrivalAt) end
		if type(server.CreatedAt) ~= 'number' then return 0 end
		return predictFromAnchor(server.CreatedAt + FIRST_SPAWN_UPTIME, CREATED_SPREAD, model.period, arrivalAt)
	end

	function ServerHop.recordSpawn(countdownText)
		local secondsLeft = parseClock(countdownText)
		if not secondsLeft then return end
		local model = loadSpawnModel()
		local spawnAt = getNow() + secondsLeft
		if math.abs((model.servers[game.JobId] or 0) - spawnAt) <= 2 then return end
		if not model.servers[game.JobId] then learnPeriod(model, spawnAt) end
		model.servers[game.JobId] = spawnAt
		writeJSONFile(SPAWN_FILE, model)
	end

	function ServerHop.pickServer()
		local model, arrivalAt = loadSpawnModel(), getNow() + TRAVEL_TIME
		local bestServer, bestChance, bestSeconds = nil, MIN_HIT_CHANCE, nil
		for _, server in getServerList() do
			if type(server) ~= 'table' or server.PlaceId ~= PLACE_ID or server.JobId == game.JobId or failedServers[server.JobId] then continue end
			if server.PlayerCount and server.MaxPlayers and server.PlayerCount >= server.MaxPlayers - 1 then continue end

			local observedAt = model.servers[server.JobId]
			if visitedServers[server.JobId] and (not observedAt or observedAt < arrivalAt - LATE_TOLERANCE) then continue end
			local chance, secondsUntilSpawn = predictServer(server, model, arrivalAt)
			-- Shortest wait at arrival first (an event already out counts as 0).
			if not secondsUntilSpawn or chance < MIN_HIT_CHANCE then continue end
			local wait = math.max(0, secondsUntilSpawn)
			if not bestSeconds or wait < math.max(0, bestSeconds) then bestServer, bestChance, bestSeconds = server, chance, secondsUntilSpawn end
		end
		if bestServer then return bestServer, 'target', math.round(bestSeconds), bestChance end
	end

	function ServerHop.markVisited(jobId)
		visitedServers[jobId] = os.time()
		writeJSONFile(VISITED_FILE, visitedServers)
	end

	function ServerHop.markFailed(jobId)
		failedServers[jobId] = true
	end

	function ServerHop.resetVisited()
		visitedServers = { [game.JobId] = os.time() }
	end

	-- The game's list as it came, for the hub client to normalise (HubCore.normalizeList: the same rows
	-- from both scripts).
	function ServerHop.takeServerList()
		return getServerList()
	end

	visitedServers = loadVisitedServers()
end

local Hub = {}
do
	local hubConfig = config.Hub or {}
	local HUB_URL = hubConfig.URL or 'https://h701qgoljn.yorubz.net'
	local HUB_KEY = hubConfig.Key or '4e58f86d35a1987dc75ef89eedb37a3863a3d0bbee394811'
	local SESSION_ID = tostring(player.UserId)
	local REQUEST_TIMEOUT = 4
	local REQUEST_ATTEMPTS = 2
	local DOWN_COOLDOWN = 30
	local UPLOAD_TIMEOUT = 8
	local HUB_MIN_FREE_SLOTS = 1
	local HUB_BACKUPS = 8
	local HUB_MAX_SESSIONS = 4

	local EXCLUDE_FILE = 'kl_hop_exclude.json'
	local ATTEMPT_EXCLUDE_SECONDS = 120
	local FAIL_EXCLUDE_SECONDS = 300
	local MAX_EXCLUDES = 60

	local excludedUntil = {}
	do
		local now = os.time()
		for jobId, untilAt in readJSONFile(EXCLUDE_FILE) do
			if type(untilAt) == 'number' and untilAt > now then excludedUntil[jobId] = untilAt end
		end
	end

	local function excludeJob(jobId, seconds)
		local untilAt = os.time() + seconds
		if (excludedUntil[jobId] or 0) >= untilAt then return end
		excludedUntil[jobId] = untilAt
		writeJSONFile(EXCLUDE_FILE, excludedUntil)
	end

	local function getExcludedJobs()
		local now, jobs = os.time(), {}
		for jobId, untilAt in excludedUntil do
			if untilAt <= now then
				excludedUntil[jobId] = nil
			elseif #jobs < MAX_EXCLUDES then
				table.insert(jobs, jobId)
			end
		end
		return jobs
	end

	-- Hub v42: the client of the hub is the code of sdk/hubcore.lua, the same the SDK port loads (reading
	-- and normalising the data, the one request at a time, the retries, the pacing of a wait). This script
	-- is one file, so it carries a copy between the two markers below; sdk-tools/sync_hubcore.mjs writes
	-- it from sdk/hubcore.lua. Do not edit the copy.
	local HubCore = (function()
	--@hubcore-begin
	-- The hub client both scripts share: sdk/main.lua loads this file with require, kl.lua carries a copy
	-- between its "hubcore" markers (sdk-tools/sync_hubcore.mjs writes that copy; edit only this file).
	-- Everything that reads, normalises and judges data for the hub is here, so the two scripts cannot drift
	-- apart; what differs between the runtimes (the clock, HTTP, files, how a game value is read) comes in
	-- through the table rt. Which server an account gets is decided at the hub alone.
	--
	-- rt: client ('sdk' or 'kl'), session, placeId, timeout, attempts, downCooldown,
	--     clock() seconds that only move forward, http(path, payload, timeoutSeconds) -> body text or nil,
	--     encode(value), decode(text), wait(seconds), spawn(fn, ...), guid(), random() in [0, 1), log(text),
	--     jobId() the server the session is in (nil in a relay place), sinceArrival() seconds or nil.
	local HubCore = {}
	HubCore.__index = HubCore
	HubCore.VERSION = 42
	HubCore.SPAWNED_TEXT = 'UNLEASHED'

	local OBS_QUEUE_MAX = 24
	local OBS_BATCH = 16
	local LIST_BATCH = 1500
	local LIVE_REPORT_INTERVAL = 15
	local WAIT_REPORT_INTERVAL = 45
	local SPAWN_CHANGE_TOLERANCE = 5
	local DEFAULT_RETRY_SECONDS = 5
	local OBSERVE_FAIL_PAUSE = 60

	function HubCore.parseClock(text)
		local hours, minutes, seconds = tostring(text):match('(%d+):(%d+):(%d+)')
		return hours and tonumber(hours) * 3600 + tonumber(minutes) * 60 + tonumber(seconds)
	end

	-- What one look at the server the account is in says, as the hub's fields. Only what was really read is
	-- set: a value that could not be read stays out (the hub keeps what it has), it is not sent as false or 0.
	-- raw: countdownText, claimSeconds, players, maxPlayers, createdAt, hydra.
	-- isStaying: a spawned event is "live" for an account that stays and "ended" for one that leaves.
	function HubCore.readServer(raw, isStaying)
		local fields = {}
		if type(raw.players) == 'number' and raw.players >= 0 then fields.players = raw.players end
		if type(raw.maxPlayers) == 'number' and raw.maxPlayers > 0 then fields.maxPlayers = raw.maxPlayers end
		if type(raw.createdAt) == 'number' and raw.createdAt > 0 then fields.createdAt = raw.createdAt end
		if type(raw.hydra) == 'boolean' then fields.hydra = raw.hydra end
		if raw.countdownText == HubCore.SPAWNED_TEXT then
			fields[isStaying and 'live' or 'ended'] = true
			if type(raw.claimSeconds) == 'number' and raw.claimSeconds >= 0 then fields.claimSeconds = raw.claimSeconds end
		else
			fields.secondsLeft = HubCore.parseClock(raw.countdownText)
		end
		return fields
	end

	function HubCore.hasEvent(fields)
		return fields.live == true or fields.ended == true or fields.secondsLeft ~= nil or fields.claimSeconds ~= nil
	end

	-- The game's server list as the rows the hub takes: { jobId, createdAt, players, maxPlayers }, one per job.
	function HubCore.normalizeList(list, placeId)
		local rows, seenJobs = {}, {}
		for _, server in type(list) == 'table' and list or {} do
			if type(server) ~= 'table' or server.PlaceId ~= placeId or type(server.JobId) ~= 'string' then continue end
			if seenJobs[server.JobId] then continue end
			seenJobs[server.JobId] = true
			table.insert(rows, {
				server.JobId,
				tonumber(server.CreatedAt) or -1,
				tonumber(server.PlayerCount) or -1,
				tonumber(server.MaxPlayers) or -1,
			})
		end
		return rows
	end

	local WAIT_TEXT = {
		no_event_server = 'no chest or boss server known',
		next_server_not_due = 'the next server is not due yet',
		slots_held = 'the free slots went to accounts ahead in the queue',
		cooling_after_full = 'servers are paused after a full join',
		session_cap = 'servers have their share of hub sessions',
		all_full = 'every event server is full',
		full_by_old_count = 'every event server is full by an old count',
		boss_has_sentinel = 'only boss servers, each with its account',
		granted_to_another = 'the open servers are granted to other accounts',
		used_by_fleet = 'only servers the fleet has used',
		already_visited = 'only servers this account has done',
		reserved_for_sdk = 'only servers kept for the SDK accounts (event out or within 60 s)',
		queued = 'a server is free, the queue is being served',
		hub_reset = 'the hub restarted',
	}

	function HubCore.describeWait(wait)
		if type(wait) ~= 'table' then return 'no reason given' end
		local text = WAIT_TEXT[wait.reason] or tostring(wait.reason)
		local due = tonumber(wait.recheckIn) and (', next due in %ds'):format(wait.recheckIn) or ''
		return ('%s [chest %s boss %s: full %s held %s paused %s used %s granted %s done %s; queue %s, ahead %s; pool %s%s]'):format(
			text, tostring(wait.chest), tostring(wait.boss), tostring(wait.full), tostring(wait.held), tostring(wait.cooling),
			tostring(wait.used), tostring(wait.granted), tostring(wait.mine), tostring(wait.queue), tostring(wait.ahead), tostring(wait.pool), due)
	end

	function HubCore.new(rt)
		return setmetatable({
			rt = rt,
			bootId = rt.guid(),
			queue = {},
			seq = 0,
			arrival = nil,
			isAsking = false,
			isFlushing = false,
			downUntil = 0,
			observeOffUntil = 0,
			lastOwn = { kind = nil, spawnAt = 0, sentAt = -1e9 },
		}, HubCore)
	end

	function HubCore:isEnabled()
		return self.rt.clock() >= self.downUntil
	end

	function HubCore:resetDown()
		self.downUntil = 0
	end

	-- Queues what was read about a server. A newer reading of the same server replaces the one still waiting,
	-- so the queue cannot grow with the length of a stay; the age is worked out when the request leaves.
	function HubCore:observe(jobId, fields)
		if type(jobId) ~= 'string' or type(fields) ~= 'table' then return end
		self.seq += 1
		local item = { id = ('%s-%s-%d'):format(self.rt.session, self.bootId, self.seq), jobId = jobId, readAt = self.rt.clock(), fields = fields }
		for index, queued in self.queue do
			if queued.jobId == jobId then
				self.queue[index] = item
				return item
			end
		end
		table.insert(self.queue, item)
		while #self.queue > OBS_QUEUE_MAX do table.remove(self.queue, 1) end
		return item
	end

	-- The session is in a server: said to the hub once, with the grant that brought it here (kept by the
	-- script through the teleport). target: { jobId, kind, grantId, at } or nil for an unplanned arrival.
	function HubCore:arrived(jobId, target, fields)
		local isTarget = type(target) == 'table' and target.jobId == jobId
		self.arrival = {
			jobId = jobId,
			kind = isTarget and target.kind or nil,
			grantId = isTarget and target.grantId or nil,
			planned = type(target) == 'table' and target.jobId or nil,
		}
		if fields then self:observe(jobId, fields) end
		self:flush()
	end

	-- Adds to a request what waits to be told: the readings (with their age now) and the arrival.
	local function attach(self, body)
		local now = self.rt.clock()
		local sent = {}
		if #self.queue > 0 then
			body.obs = {}
			for index = 1, math.min(#self.queue, OBS_BATCH) do
				local item = self.queue[index]
				local row = { id = item.id, jobId = item.jobId, age = math.floor((now - item.readAt) * 10) / 10 }
				for key, value in item.fields do row[key] = value end
				table.insert(body.obs, row)
				sent[item.id] = true
			end
		else
			body.obs = nil
		end
		body.arrived = self.arrival
		return sent, self.arrival
	end

	local function acknowledge(self, sent, arrival)
		for index = #self.queue, 1, -1 do
			if sent[self.queue[index].id] then table.remove(self.queue, index) end
		end
		if arrival and self.arrival == arrival then self.arrival = nil end
	end

	-- One POST with its retries. stamp: { fields, readAt, id } becomes body.report with the age of the reading
	-- at the moment each attempt leaves, so a retry does not make old data look fresh.
	function HubCore:post(path, body, options)
		options = options or {}
		local rt = self.rt
		if not options.isQuiet and not self:isEnabled() then return nil end
		local attempts = options.openSeconds and 1 or (options.attempts or rt.attempts)
		for attempt = 1, attempts do
			body.placeId, body.session, body.client = rt.placeId, rt.session, rt.client
			body.sinceArrival = rt.sinceArrival()
			-- Only the requests the hub reads readings from carry them (a /fail or a list would swallow them).
			local sent, arrival = {}, nil
			if path == '/hop' or path == '/report' or path == '/observe' then sent, arrival = attach(self, body) end
			local stamp = options.stamp
			if stamp then
				local report = { id = stamp.id, age = math.floor((rt.clock() - stamp.readAt) * 10) / 10 }
				for key, value in stamp.fields do report[key] = value end
				body.report = report
			end
			local text = rt.http(path, rt.encode(body), rt.timeout + (options.openSeconds or 0))
			local ok, data = pcall(rt.decode, text)
			if text and ok and type(data) == 'table' then
				acknowledge(self, sent, arrival)
				return data
			end
			-- Clients that retry in the same instant hit a busy hub together again.
			if attempt < attempts then rt.wait(0.3 + rt.random() * 1.2) end
		end
		if not options.isQuiet then self.downUntil = rt.clock() + rt.downCooldown end
		return nil
	end

	-- Sends what is queued now, without waiting for the next request for a server. One flush at a time.
	function HubCore:flush()
		local rt = self.rt
		if self.isFlushing or rt.clock() < self.observeOffUntil then return end
		if #self.queue == 0 and not self.arrival then return end
		self.isFlushing = true
		rt.spawn(function()
			local ok, data = pcall(self.post, self, '/observe', { jobId = rt.jobId() }, { isQuiet = true, attempts = 1 })
			-- A hub that does not know /observe (before v42) or is away: the readings ride on the next request.
			if not ok or not data then self.observeOffUntil = rt.clock() + OBSERVE_FAIL_PAUSE end
			self.isFlushing = false
		end)
	end

	function HubCore:stamp(fields)
		self.seq += 1
		return { fields = fields, readAt = self.rt.clock(), id = ('%s-%s-%d'):format(self.rt.session, self.bootId, self.seq) }
	end

	-- The report of an account that stays in its server: sent when the state changes (a spawn, a new spawn
	-- time) and otherwise at a slow interval. Returns true when a report was sent.
	function HubCore:syncOwn(jobId, raw)
		local rt = self.rt
		if not self:isEnabled() then return false end
		local fields = HubCore.readServer(raw, true)
		if not fields.live and not fields.secondsLeft then return false end

		local kind = fields.live and 'live' or 'countdown'
		local spawnAt = fields.live and 0 or rt.clock() + fields.secondsLeft
		local interval = fields.live and LIVE_REPORT_INTERVAL or WAIT_REPORT_INTERVAL
		local isChanged = kind ~= self.lastOwn.kind or math.abs(spawnAt - self.lastOwn.spawnAt) > SPAWN_CHANGE_TOLERANCE
		if not isChanged and rt.clock() - self.lastOwn.sentAt < interval then return false end

		self.lastOwn = { kind = kind, spawnAt = spawnAt, sentAt = rt.clock() }
		rt.spawn(self.post, self, '/report', { jobId = jobId }, { stamp = self:stamp(fields) })
		return true
	end

	-- The game's server list, in batches of a bounded size. Returns true when the hub took all of it.
	function HubCore:uploadList(list)
		local rows = HubCore.normalizeList(list, self.rt.placeId)
		if #rows == 0 then return false end
		local batches = math.ceil(#rows / LIST_BATCH)
		for batch = 1, batches do
			local servers = table.move(rows, (batch - 1) * LIST_BATCH + 1, math.min(batch * LIST_BATCH, #rows), 1, {})
			local body = { servers = servers }
			if batches > 1 then body.part, body.partial = batch, batch < batches or nil end
			if not self:post('/servers', body) then return false end
		end
		return true
	end

	-- One request for a server at a time: a second call while one is out returns nil, 'busy'.
	-- params: jobId, own (raw reading of the own server, nil in a relay place), visit, exclude, avoid, failed,
	--         want (servers of an earlier answer the account is about to join: the hub checks and holds one of
	--         them in one step, or gives another), stayLimit, minFree, backups, maxSessions, travel,
	--         claimMargin, openSeconds (how long the hub may keep the request open).
	-- Returns servers (the granted one first, then backups that must be claimed with want before use), or a
	-- single { kind = 'scout', wait = ... } while the account has to wait; nil and 'silent' / 'empty' / 'busy'.
	-- The third value is the hub's raw answer.
	function HubCore:requestServer(params)
		if self.isAsking then return nil, 'busy' end
		self.isAsking = true
		local ok, servers, why, data = pcall(self.ask, self, params)
		self.isAsking = false
		if not ok then
			self.rt.log('hub request error: ' .. tostring(servers))
			return nil, 'error'
		end
		return servers, why, data
	end

	function HubCore:ask(params)
		local rt = self.rt
		local body = {
			jobId = params.jobId,
			exclude = params.exclude,
			requestId = rt.guid(),
			visit = params.visit,
			stayLimit = params.stayLimit,
			avoid = params.avoid,
			minFree = params.minFree,
			backups = params.backups,
			maxSessions = params.maxSessions,
			travel = params.travel,
			claimMargin = params.claimMargin,
			failed = params.failed,
			want = params.want,
			waitSeconds = params.openSeconds,
		}
		local stamp = params.own and self:stamp(HubCore.readServer(params.own, false)) or nil
		local requestedAt = rt.clock()
		local data = self:post('/hop', body, { openSeconds = params.openSeconds, stamp = stamp })
		local wasOpenLost = false
		if not data and params.openSeconds then
			-- The open request got no answer. The same request (same requestId) is asked the short way at once:
			-- a grant the hub made for it and whose answer was lost comes back as it was, not as a second server.
			self:resetDown()
			body.waitSeconds = nil
			data = self:post('/hop', body, { stamp = stamp })
			wasOpenLost = data ~= nil
		end
		local elapsed = rt.clock() - requestedAt
		if not data then
			rt.log(('hub hop failed after %.2fs (no answer: hub busy or network)'):format(elapsed))
			return nil, 'silent', { elapsed = elapsed }
		end
		data.elapsed, data.wasOpenLost, data.requestId = elapsed, wasOpenLost, body.requestId
		local server = type(data.server) == 'table' and data.server or nil
		rt.log(('hub hop answered in %.2fs: %s %s eta=%s needServers=%s pool=%s request=%s%s'):format(elapsed,
			server and tostring(server.jobId):sub(1, 8) or 'none', server and tostring(server.kind) or '', server and tostring(server.eta) or '-',
			tostring(data.needServers), tostring(data.pool), tostring(body.requestId):sub(1, 8),
			type(data.wait) == 'table' and (' wait=%s'):format(tostring(data.wait.reason))
				or (data.reissued and ' (same server as before)' or data.replayed and ' (same answer as before)' or data.claimed and ' (backup claimed)' or '')))

		if not server or type(server.jobId) ~= 'string' then
			if type(data.wait) == 'table' then return { { kind = 'scout', live = false, wait = data.wait } }, nil, data end
			return nil, 'empty', data
		end
		server.wait = data.wait
		server.requestId = body.requestId
		local servers = { server }
		for _, backup in type(data.backups) == 'table' and data.backups or {} do
			if type(backup) == 'table' and type(backup.jobId) == 'string' then table.insert(servers, backup) end
		end
		return servers, nil, data
	end

	-- Whether an answer means "wait where you are" (the hub's fallback, kind 'scout', is not a grant).
	function HubCore.isWait(servers)
		return type(servers) == 'table' and type(servers[1]) == 'table' and servers[1].kind == 'scout' and not servers[1].live
	end

	-- Seconds to pause before asking again. A request the hub kept open has done its waiting there; one that
	-- came back at once waits here, out of step with the other accounts.
	function HubCore:nextPause(wait, askedSeconds, openSeconds)
		local random = self.rt.random()
		if openSeconds and askedSeconds >= openSeconds then return 0.2 + random * 0.8 end
		local retryAfter = type(wait) == 'table' and tonumber(wait.retryAfter) or DEFAULT_RETRY_SECONDS
		return retryAfter * (0.8 + random * 0.4)
	end

	function HubCore:reportFailure(jobId, reason)
		self.rt.spawn(self.post, self, '/fail', { jobId = jobId, reason = reason })
	end

	return HubCore
	--@hubcore-end
	end)()

	-- The hub keeps a hop request open and answers it the moment a server is free, so the timeout of such
	-- a request is that much longer.
	local function httpPost(path, payload, timeoutSeconds)
		local response = nil
		task.spawn(function()
			local ok, result = pcall(request, {
				Url = HUB_URL .. path,
				Method = 'POST',
				Headers = { ['Content-Type'] = 'application/json', ['x-hub-key'] = HUB_KEY },
				Body = payload,
			})
			response = ok and result or false
		end)
		local startedAt = os.clock()
		repeat task.wait() until response ~= nil or os.clock() - startedAt > timeoutSeconds
		if type(response) ~= 'table' or response.StatusCode ~= 200 then return nil end
		return response.Body
	end

	local core = HubCore.new({
		client = 'kl',
		session = SESSION_ID,
		placeId = PLACE_ID,
		timeout = REQUEST_TIMEOUT,
		attempts = REQUEST_ATTEMPTS,
		downCooldown = DOWN_COOLDOWN,
		clock = os.clock,
		http = httpPost,
		encode = function(value) return httpService:JSONEncode(value) end,
		decode = function(text) return httpService:JSONDecode(text) end,
		wait = task.wait,
		spawn = task.spawn,
		guid = function() return httpService:GenerateGUID(false) end,
		random = function() return math.random() end,
		log = function(text) Recovery.log(text) end,
		jobId = function() return game.JobId end,
		sinceArrival = function() return arrivalClock and math.floor(os.clock() - arrivalClock) or nil end,
	})

	function Hub.isEnabled()
		return core:isEnabled()
	end

	Hub.describeWait = HubCore.describeWait
	Hub.isWait = HubCore.isWait

	function Hub.nextPause(wait, askedSeconds, openSeconds)
		return core:nextPause(wait, askedSeconds, openSeconds)
	end

	-- What this client reads about its own server, for HubCore.readServer.
	local function readOwn()
		local countdownText = replicatedStorage:GetAttribute('SeaMonsterSpawnText')
		return {
			countdownText = countdownText,
			claimSeconds = countdownText == SPAWNED_TEXT and getClaimSeconds() or nil,
			players = #playerService:GetPlayers(),
			maxPlayers = playerService.MaxPlayers,
			createdAt = tonumber(replicatedStorage:GetAttribute('ServerCreatedAt')),
			hydra = replicatedStorage:GetAttribute('Hydra') == true,
		}
	end

	-- The client is in a server: the hub hears it at once, with what the server shows (a chest, a
	-- countdown) and the grant that brought the account here. Nothing waits for a scan or for the hop.
	function Hub.arrived(target)
		local ok, raw = pcall(readOwn)
		core:arrived(game.JobId, target, ok and HubCore.readServer(raw, true) or nil)
	end

	function Hub.uploadServers()
		local isDone, isUploaded = false, false
		task.spawn(function()
			local ok, list = pcall(ServerHop.takeServerList)
			if ok then isUploaded = core:uploadList(list) end
			isDone = true
		end)
		local startedAt = os.clock()
		repeat task.wait(0.1) until isDone or os.clock() - startedAt > UPLOAD_TIMEOUT
		return isUploaded
	end

	function Hub.sync()
		core:syncOwn(game.JobId, readOwn())
	end

	local isOpenRequestBroken = false

	-- openSeconds: the request may stay open at the hub that long. While the account has to wait, the first
	-- server returned is the hub's fallback (kind 'scout') with the reason in its field wait.
	-- want: backups of an earlier answer; the hub holds one of them for this account or gives another.
	-- Which servers this client gets first (the long waits, the SDK accounts the chests) is the hub's rule
	-- for client = 'kl'; nothing here states a preference.
	function Hub.requestServer(failedJobId, failReason, openSeconds, want)
		if isOpenRequestBroken then openSeconds = nil end
		local params = {
			jobId = game.JobId,
			own = readOwn(),
			visit = { hit = Metrics.isHit() },
			exclude = getExcludedJobs(),
			stayLimit = MAX_BOSS_WAIT,
			minFree = HUB_MIN_FREE_SLOTS,
			backups = HUB_BACKUPS,
			-- Sharing makes this client a queue client like the SDK accounts: it waits in place in the hub's
			-- queue instead of being sent scouting.
			maxSessions = HUB_MAX_SESSIONS,
			failed = failedJobId and { { jobId = failedJobId, reason = failReason } } or nil,
			want = want,
			openSeconds = openSeconds,
		}
		local servers, why, data = core:requestServer(params)
		if type(data) == 'table' and data.wasOpenLost then
			isOpenRequestBroken = true
			Recovery.log(('hub: an open request got no answer in %.1fs but a short one did, polling from now on'):format(data.elapsed))
		end
		if not servers and why ~= 'empty' then return nil end
		if type(data) == 'table' and data.needServers then
			if type(data.server) == 'table' then
				task.spawn(Hub.uploadServers)
			else
				setStatus('Hub: uploading server list')
				if Hub.uploadServers() then
					params.failed, params.openSeconds = nil, nil
					local retryServers = core:requestServer(params)
					if retryServers then servers = retryServers end
				end
			end
		end
		return servers
	end

	function Hub.markAttempted(jobId)
		excludeJob(jobId, ATTEMPT_EXCLUDE_SECONDS)
	end

	function Hub.markFailed(jobId, reason)
		excludeJob(jobId, FAIL_EXCLUDE_SECONDS)
		core:reportFailure(jobId, reason)
	end

	function Hub.excludeFailed(jobId)
		excludeJob(jobId, FAIL_EXCLUDE_SECONDS)
	end
end

local StatusHud = {}
do
	local HUD_NAME = 'ScriptStatusUI'
	local REFRESH_INTERVAL = 1
	local TEXT_COLOR = Color3.new(1, 1, 1)
	local ITEM_ROWS = {
		{ label = 'Total Fin', item = "Sea King's Fin" },
		{ label = 'Hydra Tail', item = "Hydra's Tail" },
		{ label = "Sea's Wraith", item = "Sea's Wraith" },
	}

	local function createLabel(parent, order, textSize)
		local label = Instance.new('TextLabel')
		label.BackgroundTransparency = 1
		label.Size = UDim2.new(1, 0, 0, textSize + 12)
		label.Font = Enum.Font.FredokaOne
		label.TextSize = textSize
		label.TextColor3 = TEXT_COLOR
		label.TextWrapped = true
		label.Text = ''
		label.LayoutOrder = order
		label.Parent = parent
		return label
	end

	local lastMaterialText = nil

	local function refresh(labels)
		local stats = player:FindFirstChild('PlayerStats')
		if not stats then return end
		labels.level.Text = 'Level ' .. tostring(stats:FindFirstChild('lvl') and stats.lvl.Value or '-')
		local material = stats:FindFirstChild('Material')
		if not material or material.Value == lastMaterialText then return end
		lastMaterialText = material.Value
		local materials = decodeJSON(material)
		for index, row in ITEM_ROWS do
			labels.items[index].Text = `{row.label}: {materials[row.item] or 0}`
		end
	end

	function StatusHud.build()
		local existing = playerGui:FindFirstChild(HUD_NAME)
		if existing then existing:Destroy() end

		local gui = Instance.new('ScreenGui')
		gui.Name = HUD_NAME
		gui.ResetOnSpawn = false
		gui.IgnoreGuiInset = true
		gui.DisplayOrder = 99999

		local overlay = Instance.new('Frame')
		overlay.Size = UDim2.fromScale(1, 1)
		overlay.BackgroundColor3 = Color3.new(0, 0, 0)
		overlay.BackgroundTransparency = 0
		overlay.BorderSizePixel = 0
		overlay.Active = true
		overlay.Parent = gui

		local column = Instance.new('Frame')
		column.AnchorPoint = Vector2.new(0.5, 0.5)
		column.Position = UDim2.fromScale(0.5, 0.5)
		column.Size = UDim2.new(0.9, 0, 0, 0)
		column.AutomaticSize = Enum.AutomaticSize.Y
		column.BackgroundTransparency = 1
		column.Parent = overlay

		local layout = Instance.new('UIListLayout')
		layout.SortOrder = Enum.SortOrder.LayoutOrder
		layout.HorizontalAlignment = Enum.HorizontalAlignment.Center
		layout.Padding = UDim.new(0, 6)
		layout.Parent = column

		local labels = {
			status = createLabel(column, 1, 30),
			level = createLabel(column, 2, 44),
			items = {},
		}
		labels.status.Size = UDim2.new(1, 0, 0, 0)
		labels.status.AutomaticSize = Enum.AutomaticSize.Y
		labels.status.Text = getgenv().klStatusText or 'Initializing...'
		for index in ITEM_ROWS do
			labels.items[index] = createLabel(column, 2 + index, 36)
		end

		gui.Parent = playerGui
		task.spawn(function()
			while gui.Parent do
				pcall(refresh, labels)
				task.wait(REFRESH_INTERVAL)
			end
		end)
		return labels
	end
end

local function getReadyCharacter()
	local character = player.Character
	local humanoid = character and character:FindFirstChild('Humanoid')
	local isReady = humanoid ~= nil
		and character:IsDescendantOf(playerCharacters)
		and character:FindFirstChild('HumanoidRootPart') ~= nil
		and humanoid.Health > 0
		and character:GetAttribute('SpawnSuccess') ~= false
	return isReady and character or nil
end

local getCharacter = LPH_NO_VIRTUALIZE(function()
	while true do
		local character = getReadyCharacter()
		if character then return character end
		task.wait()
	end
end)

local Character = {}
do
	local EQUIP_INTERVAL = 2
	local REEQUIP_DELAY = 0.3
	local FALLBACK_TOOL_TIPS = { 'Sword', 'Combat' }

	local desiredWeapon = nil
	local lastEquipAt = 0

	function Character.teleportTo(cframe)
		getCharacter().HumanoidRootPart.CFrame = cframe
	end

	function Character.reset()
		getCharacter().Humanoid.Health = 0
	end

	function Character.disableCollisions()
		for _, part in getCharacter():GetDescendants() do
			if part:IsA('BasePart') then part.CanCollide = false end
		end
	end

	function Character.anchorInAir()
		local character = getCharacter()
		local root = character.HumanoidRootPart
		character.Humanoid.Sit = false
		if root:FindFirstChild(ANCHOR_NAME) then return end

		root.AssemblyLinearVelocity = Vector3.zero
		local bodyVelocity = Instance.new('BodyVelocity')
		bodyVelocity.Name = ANCHOR_NAME
		bodyVelocity.MaxForce = Vector3.new(math.huge, math.huge, math.huge)
		bodyVelocity.Velocity = Vector3.zero
		bodyVelocity.Parent = root
	end

	function Character.enableArmament()
		if getCharacter().Services.Haki.Value <= 0 then armamentRemote:FireServer() end
	end

	function Character.setWeapon(weaponName)
		desiredWeapon = weaponName
	end

	function Character.equipWeapon()
		local character = getCharacter()
		local humanoid = character.Humanoid

		if desiredWeapon then
			local tool = character:FindFirstChild(desiredWeapon) or player.Backpack:FindFirstChild(desiredWeapon)
			if not tool and inventory:FindFirstChild(desiredWeapon) then
				invokeWithTimeout(equipRemote, 2, desiredWeapon)
				task.wait(0.25)
				tool = player.Backpack:FindFirstChild(desiredWeapon)
			end
			if tool and tool.Parent == player.Backpack then pcall(humanoid.EquipTool, humanoid, tool) end
			if tool then return end
		end

		local heldTool = character:FindFirstChildOfClass('Tool')
		if heldTool and table.find(FALLBACK_TOOL_TIPS, heldTool.ToolTip) then return end
		for _, toolTip in FALLBACK_TOOL_TIPS do
			for _, tool in player.Backpack:GetChildren() do
				if tool:IsA('Tool') and tool.ToolTip == toolTip and pcall(humanoid.EquipTool, humanoid, tool) then return end
			end
		end
	end

	function Character.keepWeaponEquipped()
		local sinceEquip = os.clock() - lastEquipAt
		local isUnarmed = not getCharacter():FindFirstChildOfClass('Tool')
		if sinceEquip > EQUIP_INTERVAL or (isUnarmed and sinceEquip > REEQUIP_DELAY) then
			lastEquipAt = os.clock()
			task.spawn(pcall, Character.equipWeapon)
		end
	end
end

local Combat = {}
do
	local WEAPON_TYPES = {
		Sword = { prefix = 'SW', dataFolder = 'Swords' },
		Combat = { prefix = 'FS', dataFolder = 'Styles' },
	}
	local WEAPON_STATS = { Sword = 'sword', Combat = 'Melee' }
	local PRIMARY_TOOL_TIP = 'Sword'
	local NON_SKILL_KEYWORDS = { 'Require', 'Awake', 'Respawn', 'V3' }
	local INVOKE_TIMEOUT = 1.5
	local SKILL_INTERVAL = 0.2
	local SKILL_MAX_PENDING = 2
	local M1_INTERVAL = 0.12
	local M1_MAX_PENDING = 3
	local STAND_OFFSET = Vector3.new(0, 8.5, 0.1)
	local DEFAULT_AIM_OFFSET = CFrame.new(0, -5, 0)

	local skillDataFolder = chest.Modules.SkillData
	local MODULE_RETRY_SECONDS = 10
	local skillIdCache = {}
	local skillRetryAt = {}
	local pendingInvokes = {}
	local lastSkillAt = {}
	local damageDealt = 0

	local trackedHumanoid, trackedHealth = nil, 0

	function Combat.trackTargetHealth(humanoid)
		if not humanoid then return end
		local health = humanoid.Health
		if humanoid == trackedHumanoid and health < trackedHealth then
			damageDealt += trackedHealth - health
		end
		trackedHumanoid, trackedHealth = humanoid, health
	end

	function Combat.getTotalDamage()
		return damageDealt
	end

	local function getWeapons()
		local swords, fallbackWeapons = {}, {}
		for _, container in { player.Backpack, getCharacter() } do
			for _, tool in container:GetChildren() do
				if not tool:IsA('Tool') or not WEAPON_TYPES[tool.ToolTip] then continue end
				table.insert(tool.ToolTip == PRIMARY_TOOL_TIP and swords or fallbackWeapons, tool)
			end
		end
		return #swords > 0 and swords or fallbackWeapons
	end

	local function isSkillName(name)
		for _, keyword in NON_SKILL_KEYWORDS do
			if name:find(keyword) then return false end
		end
		return true
	end

	local function readSkillIds(prefix, weaponName, dataModule)
		local ok, skillData = requireGameModule(dataModule)
		if not ok or type(skillData) ~= 'table' then return nil end
		local skills = {}
		for skillName in skillData do
			skillName = tostring(skillName)
			if isSkillName(skillName) then
				table.insert(skills, { id = `{prefix}_{weaponName}_{skillName}`, require = tonumber(skillData[skillName .. 'Require']) or 0 })
			end
		end
		return skills
	end

	local function isSkillUnlocked(tool, skill)
		if skill.require <= 0 then return true end
		local stat = playerStats and playerStats:FindFirstChild(WEAPON_STATS[tool.ToolTip])
		return stat ~= nil and stat.Value >= skill.require
	end

	local function getSkillIds(tool)
		local cacheKey = tool.ToolTip .. tool.Name
		if skillIdCache[cacheKey] then return skillIdCache[cacheKey] end

		local weaponType = WEAPON_TYPES[tool.ToolTip]
		local dataModule = skillDataFolder[weaponType.dataFolder]:FindFirstChild(tool.Name .. '_Data')
		if not dataModule then
			skillIdCache[cacheKey] = {}
			return skillIdCache[cacheKey]
		end
		if os.clock() < (skillRetryAt[cacheKey] or 0) then return {} end
		local skillIds = readSkillIds(weaponType.prefix, tool.Name, dataModule)
		if skillIds then
			skillIdCache[cacheKey] = skillIds
		else
			skillRetryAt[cacheKey] = os.clock() + MODULE_RETRY_SECONDS
		end
		return skillIds or {}
	end

	local function invokeSkillRemote(slot, ...)
		pendingInvokes[slot] = (pendingInvokes[slot] or 0) + 1
		local isReleased = false
		local function release()
			if isReleased then return end
			isReleased = true
			pendingInvokes[slot] -= 1
		end
		local args = table.pack(...)
		task.spawn(function()
			pcall(skillRemote.InvokeServer, skillRemote, table.unpack(args, 1, args.n))
			release()
		end)
		task.delay(INVOKE_TIMEOUT, release)
	end

	local castSkill = LPH_NO_VIRTUALIZE(function(skillId, aimCFrame)
		local now = os.clock()
		if (pendingInvokes[skillId] or 0) >= SKILL_MAX_PENDING or now - (lastSkillAt[skillId] or 0) < SKILL_INTERVAL then return end
		lastSkillAt[skillId] = now
		invokeSkillRemote(skillId, skillId, { MouseHit = aimCFrame, Type = 'Down' })
		invokeSkillRemote(skillId, skillId, { MouseHit = aimCFrame, Type = 'Up' })
	end)

	local swingM1 = LPH_NO_VIRTUALIZE(function(tool, aimCFrame)
		local m1Id = `{WEAPON_TYPES[tool.ToolTip].prefix}_{tool.Name}_M1`
		local now = os.clock()
		if (pendingInvokes[m1Id] or 0) >= M1_MAX_PENDING or now - (lastSkillAt[m1Id] or 0) < M1_INTERVAL then return end
		lastSkillAt[m1Id] = now
		invokeSkillRemote(m1Id, m1Id, { MouseHit = aimCFrame })
	end)

	Combat.attack = LPH_NO_VIRTUALIZE(function(aimCFrame)
		local root = getCharacter():FindFirstChild('HumanoidRootPart')
		if not root then return end
		aimCFrame = aimCFrame or root.CFrame * DEFAULT_AIM_OFFSET
		local weapons = getWeapons()

		for _, tool in weapons do
			swingM1(tool, aimCFrame)
		end

		for _, tool in weapons do
			for _, skill in getSkillIds(tool) do
				if isSkillUnlocked(tool, skill) then castSkill(skill.id, aimCFrame) end
			end
		end
	end)

	function Combat.getStandCFrame(targetRoot)
		return CFrame.lookAt(targetRoot.Position + STAND_OFFSET, targetRoot.Position)
	end
end

local Performance = {}
do
	local EFFECT_REMOTES = { 'Skill_Effect', 'NPCSkill_Effect', 'FSEffect', 'SwordEffect', 'DFEffect', 'DFClientEffect', 'camshake' }

	local RENDER_SIGNALS = { 'RenderStepped', 'PreRender' }
	local EFFECT_DESTROY_DELAY = 1.5
	local MEMORY_LIMIT_MB = 4000

	local statsService = getService('Stats')

	local isApplied = false
	local pausedRenderConnections = {}
	local isRenderPaused = false
	local mutedRemoteConnections = {}
	local effectSweepConnection = nil
	local savedMasterVolume = nil

	local function getGameSettings()
		return UserSettings():GetService('UserGameSettings')
	end

	local skippedOptions = {}

	local function applyOption(name, isSupported, apply)
		if not isSupported then
			table.insert(skippedOptions, name .. ' (unsupported)')
			return
		end
		local ok, message = pcall(apply)
		if not ok then table.insert(skippedOptions, `{name} ({message})`) end
	end

	local function disableEffectRemotes()
		for _, remoteName in EFFECT_REMOTES do
			local remote = remotes.Events:FindFirstChild(remoteName)
			for _, connection in remote and getconnections(remote.OnClientEvent) or {} do
				local isGameConnection = connection.Function ~= nil and not isexecutorclosure(connection.Function)
				if isGameConnection and connection.Enabled ~= false and pcall(connection.Disable, connection) then
					table.insert(mutedRemoteConnections, connection)
				end
			end
		end
	end

	local function restoreEffectRemotes()
		for _, connection in mutedRemoteConnections do pcall(connection.Enable, connection) end
		table.clear(mutedRemoteConnections)
	end

	local function muteAudio()
		savedMasterVolume = savedMasterVolume or getGameSettings().MasterVolume
		getGameSettings().MasterVolume = 0
	end

	local function restoreAudio()
		if savedMasterVolume then getGameSettings().MasterVolume = savedMasterVolume end
		savedMasterVolume = nil
	end

	function Performance.lockFps()
		applyOption('fps cap', setfpscap ~= nil, function() setfpscap(FPS_CAP) end)
	end

	function Performance.applyEarly()
		Performance.lockFps()
		applyOption('quality level', settings ~= nil, function() settings().Rendering.QualityLevel = Enum.QualityLevel.Level01 end)
	end

	function Performance.applyInGame()
		if isApplied then return end
		isApplied = true
		table.clear(skippedOptions)
		if STATUS_UI then
			applyOption('3d rendering', runService.Set3dRenderingEnabled ~= nil, function() runService:Set3dRenderingEnabled(false) end)
		end
		applyOption('core gui', true, function() getService('StarterGui'):SetCoreGuiEnabled(Enum.CoreGuiType.All, false) end)
		applyOption('audio', true, muteAudio)
		applyOption('lighting', true, function()
			local lighting = getService('Lighting')
			lighting.GlobalShadows = false
			lighting.FogEnd = 9e9
		end)
		applyOption('terrain', workspace:FindFirstChild('Terrain') ~= nil, function()
			local terrain = workspace.Terrain
			terrain.WaterWaveSize, terrain.WaterWaveSpeed, terrain.WaterReflectance = 0, 0, 0
			terrain.Decoration = false
		end)
		applyOption('effect remotes', getconnections ~= nil, disableEffectRemotes)
		if #skippedOptions > 0 then Recovery.log('graphics options skipped: ' .. table.concat(skippedOptions, ', ')) end
	end

	function Performance.revertInGame()
		if not isApplied then return end
		isApplied = false
		restoreEffectRemotes()
		pcall(restoreAudio)
		if effectSweepConnection then
			effectSweepConnection:Disconnect()
			effectSweepConnection = nil
		end
		pcall(runService.Set3dRenderingEnabled, runService, true)
		pcall(function() getService('StarterGui'):SetCoreGuiEnabled(Enum.CoreGuiType.All, true) end)
	end

	function Performance.getHandleCounts()
		return {
			mutedRemoteConnections = #mutedRemoteConnections,
			pausedRenderConnections = #pausedRenderConnections,
			hasEffectSweep = effectSweepConnection ~= nil,
		}
	end

	local function destroyInstance(instance)
		pcall(instance.Destroy, instance)
	end

	function Performance.removeMap(shouldKeepIsland)
		for _, island in islands:GetChildren() do
			if not shouldKeepIsland(island) then destroyInstance(island) end
		end
	end

	function Performance.removeEffects()
		local effectsFolder = workspace:FindFirstChild('Effects')
		if not effectsFolder then return end
		for _, effect in effectsFolder:GetChildren() do destroyInstance(effect) end
		if effectSweepConnection then return end
		effectSweepConnection = effectsFolder.ChildAdded:Connect(function(effect)
			task.delay(EFFECT_DESTROY_DELAY, function()
				if effect.Parent == effectsFolder then destroyInstance(effect) end
			end)
		end)
	end

	function Performance.pauseGameRenderLoops()
		if isRenderPaused or not getconnections then return end
		isRenderPaused = true
		for _, signalName in RENDER_SIGNALS do
			for _, connection in getconnections(runService[signalName]) do
				local callback = connection.Function
				if callback and not isexecutorclosure(callback) and pcall(connection.Disable, connection) then
					table.insert(pausedRenderConnections, connection)
				end
			end
		end
	end

	function Performance.resumeGameRenderLoops()
		if not isRenderPaused then return end
		isRenderPaused = false
		for _, connection in pausedRenderConnections do pcall(connection.Enable, connection) end
		table.clear(pausedRenderConnections)
	end

	local MEMORY_MIN_UPTIME = 600
	local MEMORY_REJOIN_COOLDOWN = 1800
	local MEMORY_REJOIN_FILE = 'kl_memory_rejoin.json'
	local sessionStartedAt = os.clock()

	function Performance.shouldRejoinForMemory()
		if os.clock() - sessionStartedAt < MEMORY_MIN_UPTIME then return false end
		local memoryMb = statsService:GetTotalMemoryUsageMb()
		if memoryMb <= MEMORY_LIMIT_MB then return false end
		local lastRejoinAt = tonumber(readJSONFile(MEMORY_REJOIN_FILE).at) or 0
		if os.time() - lastRejoinAt < MEMORY_REJOIN_COOLDOWN then return false end
		writeJSONFile(MEMORY_REJOIN_FILE, { at = os.time(), memoryMb = math.floor(memoryMb) })
		Recovery.log(('memory %d MB over %d MB, rejoining once'):format(math.floor(memoryMb), MEMORY_LIMIT_MB))
		return true
	end

	function Performance.trimWorld(shouldKeepIsland)
		Performance.removeMap(shouldKeepIsland)
		Performance.removeEffects()
	end

	function Performance.extendRenderDistance(servicesScript)
		if gameGlobals then gameGlobals.RenderDist1 = math.huge end
		pcall(function()
			local renderPerformance = getsenv(servicesScript).RenderPerformance
			for index, upvalue in debug.getupvalues(renderPerformance) do
				if type(upvalue) == 'table' and rawget(upvalue, 'SeaMonsterRenderDistance') ~= nil then
					debug.setupvalue(renderPerformance, index, {
						WeaponRenderDistance = 800,
						ModelRenderDistance = 1500,
						SeaMonsterRenderDistance = math.huge,
					})
				end
			end
		end)
	end
end

local UltraOpti = {}
do
	local IDLE_FPS_CAP = 5
	local DISABLED_FPS_CAP = 60

	local isEnabled, isIdle, wantsRenderLoopsPaused = false, false, false

	local function applyFpsCap()
		if not setfpscap then return end
		local fpsCap = not isEnabled and DISABLED_FPS_CAP or isIdle and IDLE_FPS_CAP or FPS_CAP
		pcall(setfpscap, fpsCap)
	end

	local function applyRenderLoopState()
		if isEnabled and wantsRenderLoopsPaused then
			Performance.pauseGameRenderLoops()
		else
			Performance.resumeGameRenderLoops()
		end
	end

	function UltraOpti.enable()
		if isEnabled then return end
		isEnabled = true
		Performance.applyInGame()
		Performance.removeEffects()
		applyRenderLoopState()
		applyFpsCap()
	end

	function UltraOpti.disable()
		if not isEnabled then return end
		isEnabled = false
		applyRenderLoopState()
		Performance.revertInGame()
		applyFpsCap()
	end

	function UltraOpti.setEnabled(shouldEnable)
		if shouldEnable then UltraOpti.enable() else UltraOpti.disable() end
	end

	function UltraOpti.setIdle(shouldIdle)
		if isIdle == shouldIdle then return end
		isIdle = shouldIdle
		applyFpsCap()
	end

	function UltraOpti.setRenderLoopsPaused(shouldPause)
		if wantsRenderLoopsPaused == shouldPause then return end
		wantsRenderLoopsPaused = shouldPause
		applyRenderLoopState()
	end

	function UltraOpti.getState()
		local state = Performance.getHandleCounts()
		state.isEnabled, state.isIdle = isEnabled, isIdle
		return state
	end
end

local World = {}
do
	local CHEST_MIN_SECONDS = 8
	local FRUIT_FOLDERS = { 'AllspawnDF', 'AllDroppedFruit' }
	local EVENT_CHEST_NAMES = { 'SeaBeastChest', 'DragonChest' }
	local EVENT_ISLAND_MARKERS = { 'ChestSpawner', 'SeaBeastChest', 'DragonChest', 'ClockTime' }
	local FAKE_BOSS_HEALTH = 1e9

	function World.isSeaKingIsland(island)
		return island.Name:find('Legacy') ~= nil or island.Name:find('Sea King') ~= nil
	end

	function World.isHydraIsland(island)
		return island.Name:find('Hydra') ~= nil or island.Name:find('Sea King') ~= nil
	end

	function World.isSeaKingMob(mob)
		return mob.Name == 'SeaKing' or mob.Name == 'Sea King'
	end

	function World.isHydraMob(mob)
		return mob.Name:find('Hydra') ~= nil
	end

	function World.isEventIsland(island)
		if not island:IsA('Model') or not (World.isSeaKingIsland(island) or World.isHydraIsland(island)) then return false end
		for _, markerName in EVENT_ISLAND_MARKERS do
			if island:FindFirstChild(markerName) then return true end
		end
		return false
	end

	function World.getEventIslands(filter)
		local eventIslands = {}
		for _, island in islands:GetChildren() do
			if World.isEventIsland(island) and (not filter or filter(island)) then table.insert(eventIslands, island) end
		end
		return eventIslands
	end

	function World.isBossAlive(boss)
		local humanoid = boss:FindFirstChild('Humanoid')
		return boss.Parent ~= nil and boss:FindFirstChild('HumanoidRootPart') ~= nil and humanoid ~= nil
			and humanoid.Health > 0 and humanoid.MaxHealth < FAKE_BOSS_HEALTH
	end

	function World.findSeaMonster(isWanted)
		for _, mob in getSeaMonsterFolder():GetChildren() do
			if isWanted(mob) and World.isBossAlive(mob) then return mob end
		end
	end

	function World.getChestPart(chestModel)
		local rootPart = chestModel:FindFirstChild('RootPart')
		if rootPart and rootPart:IsA('BasePart') then return rootPart end
		return chestModel:FindFirstChildWhichIsA('BasePart', true)
	end

	function World.getIslandChest(island)
		for _, chestName in EVENT_CHEST_NAMES do
			local islandChest = island:FindFirstChild(chestName)
			if islandChest and World.getChestPart(islandChest) then return islandChest end
		end
		local spawner = island:FindFirstChild('ChestSpawner')
		if not spawner then return nil end
		for _, child in spawner:GetChildren() do
			if child:IsA('Model') and child:FindFirstChild('RootPart') then return child end
		end
	end

	local function getIslandCountdown(island)
		local clock = island:FindFirstChild('ClockTime')
		local label = clock and clock:FindFirstChild('SurfaceGui') and clock.SurfaceGui:FindFirstChild('Countdown')
		return label and parseClock(label.Text)
	end

	function World.isChestCollectable(island)
		if not island or not island.Parent or not World.getIslandChest(island) then return false end
		local secondsLeft = getIslandCountdown(island)
		return secondsLeft == nil or secondsLeft > CHEST_MIN_SECONDS
	end

	function World.getClaimSeconds()
		local claimSeconds = nil
		for _, island in World.getEventIslands() do
			local secondsLeft = World.getIslandChest(island) and getIslandCountdown(island)
			if secondsLeft and (not claimSeconds or secondsLeft < claimSeconds) then claimSeconds = secondsLeft end
		end
		return claimSeconds
	end
	getClaimSeconds = World.getClaimSeconds

	function World.hasCollectableChest()
		for _, island in World.getEventIslands() do
			if World.isChestCollectable(island) then return true end
		end
		return false
	end

	function World.getFruits()
		local fruits = {}
		for _, folderName in FRUIT_FOLDERS do
			local folder = workspace:FindFirstChild(folderName)
			for _, fruit in folder and folder:GetChildren() or {} do
				if fruit:IsA('Tool') and fruit:FindFirstChild('Handle') then table.insert(fruits, fruit) end
			end
		end
		return fruits
	end

	function World.canStoreFruit(fruitName)
		if gameGlobals and type(gameGlobals.CanStoreFruitClient) == 'function' then
			local ok, canStore = pcall(gameGlobals.CanStoreFruitClient, fruitName, 1)
			if ok then return canStore == true end
		end
		local stored = decodeJSON(playerStats.FruitStore)
		return (stored[fruitName] or 0) + 1 <= playerStats.FruitStorage.Value
	end
end

local autoAlly, removeEatenFruit
do
	local ALLY_INTERVAL = 3
	local ALLY_REINVITE_SECONDS = 45
	local FRUIT_REMOVE_INTERVAL = 5

	local invitedPlayers = {}
	local lastAllyAt, lastFruitRemoveAt = 0, 0
	local isAllyBusy = false

	playerService.PlayerRemoving:Connect(function(leavingPlayer)
		invitedPlayers[leavingPlayer.Name] = nil
	end)

	autoAlly = function()
		if isAllyBusy or os.clock() - lastAllyAt < ALLY_INTERVAL then return end
		lastAllyAt = os.clock()
		isAllyBusy = true
		local ok, pendingRequests = pcall(allyRemote.InvokeServer, allyRemote, { Action = 'Get' })
		isAllyBusy = false
		if ok and type(pendingRequests) == 'table' then
			for requesterName in pendingRequests do
				task.spawn(pcall, allyRemote.InvokeServer, allyRemote, { Action = 'Accept', Target = tostring(requesterName) })
			end
		end

		local allies = player:FindFirstChild('Allies')
		for _, other in playerService:GetPlayers() do
			local isAlly = allies and allies:FindFirstChild(other.Name)
			local invitedAt = invitedPlayers[other.Name]
			if other == player or isAlly or (invitedAt and os.clock() - invitedAt < ALLY_REINVITE_SECONDS) then continue end
			invitedPlayers[other.Name] = os.clock()
			task.spawn(pcall, allyRemote.InvokeServer, allyRemote, { Action = 'Invite', Target = other.Name })
		end
	end

	removeEatenFruit = function()
		local fruitName = playerStats and playerStats:FindFirstChild('DFName')
		if not fruitName or fruitName.Value == 'None' or os.clock() - lastFruitRemoveAt < FRUIT_REMOVE_INTERVAL then return end
		lastFruitRemoveAt = os.clock()
		task.spawn(pcall, etcRemote.InvokeServer, etcRemote, 'RemoveDFPower')
	end
end

local Farm = {}
Farm.__index = Farm

function Farm.new()
	return setmetatable({
		stage = nil,
		quests = {},
		questSeconds = {},
		isHopping = false,
		isTeleporting = false,
		isFightingBoss = false,
		isBossEventActive = false,
	}, Farm)
end

local TELEPORT_START_TIMEOUT = 8
local TELEPORT_ARRIVE_TIMEOUT = 40

function Farm:teleportToServer(jobId)
	if self.isTeleporting then return 'Busy' end
	self.isTeleporting = true
	ServerHop.markVisited(jobId)

	local failReason, isStarted = nil, false
	local failConnection = teleportService.TeleportInitFailed:Connect(function(teleportingPlayer, result)
		if teleportingPlayer == player and result ~= Enum.TeleportResult.IsTeleporting then failReason = result.Name end
	end)
	local stateConnection = player.OnTeleport:Connect(function(state)
		if state == Enum.TeleportState.Started or state == Enum.TeleportState.InProgress or state == Enum.TeleportState.WaitingForServer then
			isStarted = true
		elseif state == Enum.TeleportState.Failed then
			failReason = failReason or 'Failed'
		end
	end)
	pcall(teleportService.TeleportToPlaceInstance, teleportService, PLACE_ID, jobId, player)

	local startedAt = os.clock()
	repeat
		task.wait(0.1)
		local elapsed = os.clock() - startedAt
	until failReason or (not isStarted and elapsed >= TELEPORT_START_TIMEOUT) or elapsed >= TELEPORT_ARRIVE_TIMEOUT
	failConnection:Disconnect()
	stateConnection:Disconnect()
	self.isTeleporting = false
	if not failReason and not isStarted then failReason = 'NotStarted' end
	return failReason
end

local HUB_STATUS = {
	boss = 'Hub: joining boss server, spawn in %ds',
	target = 'Hub: joining server, boss in %ds',
	near = 'Hub: joining server, boss in %ds',
	predicted = 'Hub: joining server, boss predicted in %ds',
}

local HUB_HOP_ATTEMPTS = 4
local HOP_FAILURE_LIMIT = 8
local HOP_STUCK_SECONDS = 150
local FULL_REASON = 'GameFull'

local function countJoinFailures(failures)
	local joinFailures = 0
	for _, reason in failures do
		if reason ~= FULL_REASON then joinFailures += 1 end
	end
	return joinFailures
end

function Farm:hopThroughHub()
	self.hopFailures = self.hopFailures or {}
	local HUB_OPEN_SECONDS, SCOUT_WAIT_LIMIT = 6, 15
	local findStartedAt = os.clock()
	local ok, servers = pcall(Hub.requestServer, nil, nil, HUB_OPEN_SECONDS)
	-- While the hub has only an unknown server to offer (a scout: one visit in twenty finds anything), the
	-- account stays where it is and stands in the hub's queue; the request stays open and is answered the
	-- moment a server with a chest or a boss has a slot for it. Only when the wait runs out does it scout.
	local waitStartedAt, lastReason = os.clock(), nil
	while ok and servers and servers[1].kind == 'scout' and not servers[1].live and os.clock() - waitStartedAt < SCOUT_WAIT_LIMIT do
		local wait = servers[1].wait
		local reason = Hub.describeWait(wait)
		setStatus('Hub: waiting, ' .. reason)
		local reasonKey = type(wait) == 'table' and tostring(wait.reason) or 'none'
		if reasonKey ~= lastReason then
			lastReason = reasonKey
			Recovery.log(('hub wait after %ds: %s'):format(math.floor(os.clock() - waitStartedAt), reason))
		end
		self.hopLoopStartedAt = os.clock()
		local askedAt = os.clock()
		local retryOk, retryServers = pcall(Hub.requestServer, nil, nil, HUB_OPEN_SECONDS)
		-- A request the hub kept open has done its waiting there; one that came back at once waits here, out
		-- of step with the others (the rule is the hub client's, the same in the SDK port).
		task.wait(Hub.nextPause(wait, os.clock() - askedAt, HUB_OPEN_SECONDS))
		if retryOk and retryServers then servers = retryServers end
		self.hopLoopStartedAt = os.clock()
	end
	self.hopFindSeconds = (self.hopFindSeconds or 0) + os.clock() - findStartedAt
	if not ok or not servers or type(servers[1].jobId) ~= 'string' then return false end

	local server = table.remove(servers, 1)
	for _ = 1, HUB_HOP_ATTEMPTS do
		if server.live then
			setStatus('Hub: joining live boss server')
		elseif HUB_STATUS[server.kind] and server.eta then
			setStatus(HUB_STATUS[server.kind]:format(server.eta))
		else
			setStatus('Hub: scouting server')
		end

		Hub.markAttempted(server.jobId)
		writeJSONFile(HOP_TARGET_FILE, {
			jobId = server.jobId, kind = server.kind, eta = server.eta, live = server.live, at = os.time(),
			teleportClock = getWallClock(), hopStartedClock = self.hopStartedClock,
			findSeconds = self.hopFindSeconds, failures = self.hopFailures,
			-- The grant, kept through the teleport: the next run confirms it to the hub from the server the
			-- client really landed in (Hub.arrived).
			grantId = server.grantId, requestId = server.requestId,
		})
		local failReason = self:teleportToServer(server.jobId) or 'Hung'
		table.insert(self.hopFailures, failReason)
		Recovery.log(`hop to {tostring(server.jobId):sub(1, 8)} failed: {failReason}`)
		if countJoinFailures(self.hopFailures) >= HOP_FAILURE_LIMIT then
			Hub.markFailed(server.jobId, failReason)
			Recovery.run(`hop failed {#self.hopFailures} times in a row, last: {failReason}`, PLACE_ID)
			return true
		end
		ServerHop.markFailed(server.jobId)
		Hub.excludeFailed(server.jobId)

		-- The backups of the last answer go along as a wish: the hub holds one of them for this account in
		-- the same step as it checks it, or grants another server. A backup is never joined unheld.
		local wanted = {}
		for _, backup in servers do
			if type(backup) == 'table' and type(backup.jobId) == 'string' then table.insert(wanted, backup.jobId) end
		end
		local retryStartedAt = os.clock()
		local retryOk, retryServers = pcall(Hub.requestServer, server.jobId, failReason, nil, wanted)
		self.hopFindSeconds += os.clock() - retryStartedAt
		if not (retryOk and retryServers) then
			-- The hub gave no answer: the hop loop asks again (it stands in the queue), no unheld join.
			Hub.markFailed(server.jobId, failReason)
			return true
		end
		server = table.remove(retryServers, 1)
		servers = retryServers
		-- Nothing better than a scout after the failed join: back to the wait in place (the hop loop
		-- calls this function again), not a blind join.
		if Hub.isWait({ server }) or type(server.jobId) ~= 'string' then return true end
	end
	return true
end

local RANDOM_HOP_WAIT = 3

function Farm:hopOnce()
	if self:hopThroughHub() then return end

	local ok, server, kind, secondsUntilBoss, hitChance = pcall(ServerHop.pickServer)
	if ok and server then
		setStatus(`Joining server, boss in {secondsUntilBoss}s ({math.round(hitChance * 100)}%)`)
		if self:teleportToServer(server.JobId) then ServerHop.markFailed(server.JobId) end
		return
	end

	-- Nothing known anywhere: ask again shortly.
	ServerHop.resetVisited()
	setStatus('No server for this client yet, waiting')
	task.wait(RANDOM_HOP_WAIT)
end

function Farm:hopServer()
	self.isHopping = true
	if self.isHopLoopRunning then return end
	self.isHopLoopRunning = true
	self.hopStartedClock = getWallClock()
	UltraOpti.setIdle(false)
	Metrics.flush('other')
	setStatus('Hopping Server...')
	Recovery.log(('hop started (stage %s, level %s)'):format(tostring(self.stage), tostring(playerStats and playerStats.lvl.Value)))
	self.hopLoopStartedAt = os.clock()
	task.spawn(function()
		while true do
			local ok, message = pcall(self.hopOnce, self)
			if not ok then
				warn('[kl] hop error:', message)
				task.wait(1)
			end
			if os.clock() - self.hopLoopStartedAt > HOP_STUCK_SECONDS and not Recovery.isActive() then
				Recovery.run(('still in the same server %ds after the hop started'):format(HOP_STUCK_SECONDS), PLACE_ID)
			end
			task.wait()
		end
	end)
end

function Farm:leaveServer()
	if self.isHopping then return task.wait(1) end
	self.isHopping = true
	pcall(self.rollPassives, self)
	pcall(self.rollFishRace, self)
	pcall(self.collectFruits, self)
	self:hopServer()
end

local BOSS_NONE, BOSS_SOON, BOSS_LIVE = 'none', 'soon', 'live'
local ISLAND_SPAWN_GRACE = 25

local hopTarget = readJSONFile(HOP_TARGET_FILE)
local isHubTarget = hopTarget.jobId == game.JobId and type(hopTarget.at) == 'number'
	and os.time() - hopTarget.at < TARGET_FRESH_SECONDS and hopTarget.kind ~= nil and hopTarget.kind ~= 'scout'
local STAY_LIMIT = MAX_BOSS_WAIT

local function getCountdownState(countdownText)
	local secondsLeft = parseClock(countdownText)
	return secondsLeft ~= nil and secondsLeft <= STAY_LIMIT and BOSS_SOON or BOSS_NONE
end

function Farm:getBossStates()
	local seaCountdownText = replicatedStorage:GetAttribute('SeaMonsterSpawnText')
	local ghostCountdownText = replicatedStorage:GetAttribute('GhostShipSpawnText')
	pcall(ServerHop.recordSpawn, seaCountdownText)

	local eventIslands = World.getEventIslands()
	local isHydraEvent = replicatedStorage:GetAttribute('Hydra') == true or World.findSeaMonster(World.isHydraMob) ~= nil
	for _, island in eventIslands do
		if island.Name:find('Hydra') then isHydraEvent = true end
	end

	local function getSeaEventState()
		if seaCountdownText ~= SPAWNED_TEXT then
			self.unleashedAt = nil
			return getCountdownState(seaCountdownText)
		end
		self.unleashedAt = self.unleashedAt or os.clock()
		if #eventIslands == 0 then
			if World.findSeaMonster(World.isHydraMob) or World.findSeaMonster(World.isSeaKingMob) then return BOSS_LIVE end
			if os.clock() - self.unleashedAt < ISLAND_SPAWN_GRACE then return BOSS_SOON end
			if not self.loggedMissingEvent then
				self.loggedMissingEvent = true
				local islandNames, monsterNames, rootText = {}, {}, '?'
				for _, island in islands:GetChildren() do table.insert(islandNames, island.Name) end
				for _, mob in getSeaMonsterFolder():GetChildren() do table.insert(monsterNames, mob.Name) end
				pcall(function() rootText = tostring(player.Character.HumanoidRootPart.Position) end)
				Recovery.log(`unleashed but no event found: islands=[{table.concat(islandNames, ',')}] sea=[{table.concat(monsterNames, ',')}] at {rootText}`)
			end
			return BOSS_NONE
		end
		for _, island in eventIslands do
			if World.getIslandChest(island) == nil then return BOSS_LIVE end
			if World.isChestCollectable(island) then return BOSS_LIVE end
		end
		return BOSS_NONE
	end

	setStatus('Hydra / Sea King after: ' .. tostring(seaCountdownText))

	local hydraState, seaKingState, ghostShipState = BOSS_NONE, BOSS_NONE, BOSS_NONE
	if bossFarmConfig['Hydra'] and isHydraEvent then hydraState = getSeaEventState() end
	if bossFarmConfig['Sea King'] and not isHydraEvent then seaKingState = getSeaEventState() end
	if bossFarmConfig['Ghost Ship'] then
		ghostShipState = ghostCountdownText == SPAWNED_TEXT and BOSS_LIVE or getCountdownState(ghostCountdownText)
	end
	return hydraState, seaKingState, ghostShipState, seaCountdownText
end

local BossCombat = {}
do
	local SPOT_SECONDS = 4
	local MISS_SECONDS = 1.5
	local HIT_FRACTION = 0.02
	local SPOT_MEMORY_FILE = 'kl_boss_spots.json'
	local SPOT_MEMORY_SECONDS = 120
	local spotMemory = nil
	local RECOVER_BELOW_HEALTH = 0.35
	local RECOVER_ABOVE_HEALTH = 0.6
	local SAFETY_WEIGHT = 25
	local RECOVER_SAFETY_WEIGHT = 400
	local MIN_BODY_SIZE = 40
	local SURFACE_GAP = 5
	local BODY_LENGTH_FRACTION = 0.4
	local CORE_HEIGHT = 17
	local UNDER_DEPTH = 60
	local LOOK_NUDGE = Vector3.new(0, 0, 0.1)
	local HEAD_PART_NAMES = { 'UpperTeeth', 'LowerTeeth', 'Tongue', 'WaterHead', 'Headpart', 'Head' }

	local function getBodyPart(boss, preferredName)
		local preferredPart = preferredName and boss:FindFirstChild(preferredName, true)
		if preferredPart and preferredPart:IsA('BasePart') then return preferredPart end
		local bodyPart, bodyVolume = nil, 0
		for _, part in boss:GetDescendants() do
			if not part:IsA('BasePart') or part.Size.Magnitude < MIN_BODY_SIZE then continue end
			local volume = part.Size.X * part.Size.Y * part.Size.Z
			if volume > bodyVolume then bodyPart, bodyVolume = part, volume end
		end
		return bodyPart
	end

	local function getTailSign(boss, bodyPart)
		local headPart = nil
		for _, name in HEAD_PART_NAMES do
			headPart = headPart or boss:FindFirstChild(name, true)
		end
		if not headPart or not bodyPart then return 1 end
		return bodyPart.CFrame:PointToObjectSpace(headPart.Position).Z > 0 and -1 or 1
	end

	local function getBackSpot(bodyPart, lengthFraction)
		local along = bodyPart.Size.Z * lengthFraction
		local standPosition = (bodyPart.CFrame * CFrame.new(0, bodyPart.Size.Y / 2 + SURFACE_GAP, along)).Position
		return standPosition, (bodyPart.CFrame * CFrame.new(0, 0, along)).Position
	end

	local function getBellySpot(bodyPart, lengthFraction)
		local along = bodyPart.Size.Z * lengthFraction
		local standPosition = (bodyPart.CFrame * CFrame.new(0, -bodyPart.Size.Y / 2 - SURFACE_GAP, along)).Position
		return standPosition, (bodyPart.CFrame * CFrame.new(0, 0, along)).Position
	end

	local function getRootSpot(offset)
		return function(_, bossRoot)
			return (bossRoot.CFrame * offset).Position, bossRoot.Position
		end
	end

	local DEFAULT_PROFILE = {
		spots = {
			function(bodyPart, _, tailSign)
				if bodyPart then return getBackSpot(bodyPart, tailSign * BODY_LENGTH_FRACTION) end
			end,
			function(_, bossRoot)
				return bossRoot.Position - Vector3.new(0, UNDER_DEPTH, 0), bossRoot.Position
			end,
			function(bodyPart, _, tailSign)
				if bodyPart then return getBackSpot(bodyPart, -tailSign * BODY_LENGTH_FRACTION) end
			end,
			function(_, bossRoot)
				return bossRoot.Position + Vector3.new(0, CORE_HEIGHT, 0), bossRoot.Position
			end,
		},
	}

	local function getEndSpot(bodyPart, side)
		local standPosition = (bodyPart.CFrame * CFrame.new(side * (bodyPart.Size.X / 2 + SURFACE_GAP), 0, 0)).Position
		return standPosition, (bodyPart.CFrame * CFrame.new(side * bodyPart.Size.X * BODY_LENGTH_FRACTION, 0, 0)).Position
	end

	BossCombat.GHOST_SHIP_PROFILE = {
		bodyPartName = 'Hitbox',
		spots = {
			function(bodyPart)
				if bodyPart then return getEndSpot(bodyPart, 1) end
			end,
			function(bodyPart)
				if bodyPart then return getBellySpot(bodyPart, 0) end
			end,
			function(bodyPart)
				if bodyPart then return getEndSpot(bodyPart, -1) end
			end,
			function(_, bossRoot)
				return bossRoot.Position - Vector3.new(0, UNDER_DEPTH, 0), bossRoot.Position
			end,
		},
	}

	local function loadSpotStats(bossKey, spotCount)
		spotMemory = spotMemory or readJSONFile(SPOT_MEMORY_FILE)
		local saved = type(spotMemory[bossKey]) == 'table' and spotMemory[bossKey] or {}
		local spotStats = {}
		for index = 1, spotCount do
			local entry = type(saved[index]) == 'table' and saved[index] or {}
			spotStats[index] = {
				damage = tonumber(entry.damage) or 0,
				time = tonumber(entry.time) or 0,
				healthLost = tonumber(entry.healthLost) or 0,
			}
		end
		return spotStats
	end

	local function saveSpotStats(bossKey, spotStats)
		local saved = {}
		for index, stats in spotStats do
			local scale = stats.time > SPOT_MEMORY_SECONDS and SPOT_MEMORY_SECONDS / stats.time or 1
			saved[index] = { damage = stats.damage * scale, time = stats.time * scale, healthLost = stats.healthLost * scale }
		end
		spotMemory[bossKey] = saved
		writeJSONFile(SPOT_MEMORY_FILE, spotMemory)
	end

	function BossCombat.fight(boss, profile)
		profile = profile or DEFAULT_PROFILE
		local SPOTS = profile.spots
		local bodyPart = getBodyPart(boss, profile.bodyPartName)
		local tailSign = getTailSign(boss, bodyPart)
		local bossKey = profile.name or (World.isHydraMob(boss) and 'Hydra' or boss.Name)
		local spotStats = loadSpotStats(bossKey, #SPOTS)

		local spotIndex = 1
		local spotStartedAt, spotStartDamage = os.clock(), Combat.getTotalDamage()
		local isRecovering, hasRespawned = false, false
		local lastDamage, lastDamageAt = Combat.getTotalDamage(), os.clock()
		local lastHumanoid, lastHealth = nil, 0

		local function closeSpot()
			local stats = spotStats[spotIndex]
			stats.damage += Combat.getTotalDamage() - spotStartDamage
			stats.time += os.clock() - spotStartedAt
			spotStartedAt, spotStartDamage = os.clock(), Combat.getTotalDamage()
		end

		local function pickSpot(bossRoot, maxHealth)
			local safetyWeight = isRecovering and RECOVER_SAFETY_WEIGHT or SAFETY_WEIGHT
			local bestIndex, bestScore = spotIndex, -1
			for index, stats in spotStats do
				if not SPOTS[index](bodyPart, bossRoot, tailSign) then continue end
				local score = isRecovering and 0 or math.huge
				if stats.time > 0 then
					local healthLostRate = stats.healthLost / stats.time
					score = stats.damage / stats.time / (1 + safetyWeight * healthLostRate)
				end
				if score > bestScore then bestIndex, bestScore = index, score end
			end
			return bestIndex
		end

		repeat
			task.wait()
			local bossRoot = boss:FindFirstChild('HumanoidRootPart')
			if not bossRoot then continue end
			if bodyPart and not bodyPart.Parent then bodyPart = getBodyPart(boss, profile.bodyPartName) end

			local humanoid = getCharacter().Humanoid
			local maxHealth = math.max(humanoid.MaxHealth, 1)
			local now = os.clock()
			if humanoid ~= lastHumanoid then
				if lastHumanoid then
					spotStats[spotIndex].healthLost += 1
					hasRespawned = true
					Metrics.set('deaths', (Metrics.get('deaths') or 0) + 1)
				end
				lastHumanoid, lastHealth = humanoid, humanoid.Health
			end

			local healthLost = lastHealth - humanoid.Health
			lastHealth = humanoid.Health
			if healthLost > maxHealth * HIT_FRACTION then spotStats[spotIndex].healthLost += healthLost / maxHealth end

			local healthFraction = humanoid.Health / maxHealth
			local wasRecovering = isRecovering
			if healthFraction < RECOVER_BELOW_HEALTH then
				isRecovering = true
			elseif healthFraction > RECOVER_ABOVE_HEALTH then
				isRecovering = false
			end

			Combat.trackTargetHealth(boss:FindFirstChild('Humanoid'))
			local totalDamage = Combat.getTotalDamage()
			if totalDamage > lastDamage then lastDamage, lastDamageAt = totalDamage, now end
			local isMissing = now - math.max(lastDamageAt, spotStartedAt) >= MISS_SECONDS

			if hasRespawned then
				hasRespawned = false
				closeSpot()
				spotIndex = pickSpot(bossRoot, maxHealth)
			elseif isRecovering ~= wasRecovering or isMissing or now - spotStartedAt >= SPOT_SECONDS then
				closeSpot()
				spotIndex = pickSpot(bossRoot, maxHealth)
			end
			local standPosition, aimPosition = SPOTS[spotIndex](bodyPart, bossRoot, tailSign)
			if not standPosition then
				spotIndex = pickSpot(bossRoot, maxHealth)
				standPosition, aimPosition = SPOTS[spotIndex](bodyPart, bossRoot, tailSign)
			end

			Character.teleportTo(CFrame.lookAt(standPosition, aimPosition + LOOK_NUDGE))
			Character.keepWeaponEquipped()
			Combat.attack(CFrame.new(aimPosition))
		until not World.isBossAlive(boss)
		closeSpot()
		pcall(saveSpotStats, bossKey, spotStats)
	end
end

function Farm:attackBoss(boss, profile)
	self.isFightingBoss = true
	Metrics.set('bossSeen', true)
	Metrics.enterPhase('fight')
	local ok, message = pcall(BossCombat.fight, boss, profile)
	Metrics.enterPhase('detect')
	self.isFightingBoss = false
	if not ok then error(message, 0) end
end

local HYDRA_PHASE_WAIT = 45
local HYDRA_CHEST_WAIT = 150

local function getHydraStandCFrame(island)
	return island:GetModelCFrame() * CFrame.new(0, 2, 0)
end

local function getSeaKingStandCFrame(island)
	local islandCFrame = island:GetModelCFrame()
	return CFrame.new(islandCFrame.X, 2, islandCFrame.Z)
end

local EVENT_SPOT_FILE = 'kl_event_spot.json'
local EVENT_SPOT_HEIGHT = 40
local eventSpots = nil

local function getEventSpotKey()
	return `{PLACE_ID}_{replicatedStorage:GetAttribute('Hydra') == true and 'hydra' or 'seaking'}`
end

local function rememberEventSpot(cframe)
	eventSpots = eventSpots or readJSONFile(EVENT_SPOT_FILE)
	local key = getEventSpotKey()
	local saved = eventSpots[key]
	if saved and (Vector3.new(saved[1], saved[2], saved[3]) - cframe.Position).Magnitude < 5 then return end
	eventSpots[key] = { cframe.X, cframe.Y, cframe.Z }
	writeJSONFile(EVENT_SPOT_FILE, eventSpots)
end

local function waitAtEventSpot()
	eventSpots = eventSpots or readJSONFile(EVENT_SPOT_FILE)
	local saved = eventSpots[getEventSpotKey()]
	if type(saved) ~= 'table' or #saved ~= 3 then return end
	Character.teleportTo(CFrame.new(saved[1], saved[2] + EVENT_SPOT_HEIGHT, saved[3]))
end

local function visitEventIslands(isWantedIsland, getStandCFrame)
	for _, island in World.getEventIslands(isWantedIsland) do
		local standCFrame = getStandCFrame(island)
		pcall(rememberEventSpot, standCFrame)
		Character.teleportTo(standCFrame)
		if World.getIslandChest(island) ~= nil then return true end
	end
	return false
end

local function hasEventIslandChest(isWantedIsland)
	for _, island in World.getEventIslands(isWantedIsland) do
		if World.getIslandChest(island) ~= nil then return true end
	end
	return false
end

function Farm:fightHydra()
	if self:getBossStates() == BOSS_NONE then return end

	local lastSeenAt = os.clock()
	repeat
		task.wait()
		local hydra = World.findSeaMonster(World.isHydraMob)
		if hydra then
			setStatus('Attacking Hydra')
			self:attackBoss(hydra)
			lastSeenAt = os.clock()
		else
			visitEventIslands(World.isHydraIsland, getHydraStandCFrame)
		end
		local idleSeconds = os.clock() - lastSeenAt
		local hasEventEnded = idleSeconds > HYDRA_PHASE_WAIT and self:getBossStates() == BOSS_NONE
	until hasEventIslandChest(World.isHydraIsland) or hasEventEnded or idleSeconds > HYDRA_CHEST_WAIT
end

function Farm:fightSeaKing()
	local _, seaKingState = self:getBossStates()
	if seaKingState == BOSS_NONE then return end

	setStatus('Attacking Sea King')
	if visitEventIslands(World.isSeaKingIsland, getSeaKingStandCFrame) then return end
	repeat
		task.wait()
		local hasChest = visitEventIslands(World.isSeaKingIsland, getSeaKingStandCFrame)
		_, seaKingState = self:getBossStates()
		if seaKingState == BOSS_NONE then break end
	until World.findSeaMonster(World.isSeaKingMob) ~= nil or hasChest

	setStatus('Attacking Sea King')
	for _, mob in getSeaMonsterFolder():GetChildren() do
		if World.isSeaKingMob(mob) then self:attackBoss(mob) end
	end
end

function Farm:fightGhostShip()
	local _, _, ghostShipState = self:getBossStates()
	if ghostShipState == BOSS_NONE then return end

	setStatus('Attacking Ghost Ship')
	for _, mob in getGhostMonsterFolder():GetChildren() do
		if World.isBossAlive(mob) then self:attackBoss(mob, BossCombat.GHOST_SHIP_PROFILE) end
	end
end

local CHEST_TAG = 'ChestReward'
local CHEST_OPEN_EVENT = 'ChestOpen'
local CHEST_APPEAR_TIMEOUT = 7
local CHEST_PAYOUT_TIMEOUT = 10
local CHEST_PAYOUT_SETTLE = 0.7
local CHEST_STAND_INTERVAL = 0.1
local CHEST_STAND_OFFSET = CFrame.new(0, 2, 0)
local CHEST_PAYOUT_STATS = { 'beli', 'Gem', 'Material' }
local LOOSE_CHEST_COUNT = 6
local LOOSE_CHEST_OFFSET = CFrame.new(0, 5, 0)
local LOOSE_CHEST_SECONDS = 0.5
local LOOSE_CHEST_PAYOUT_TIMEOUT = 6
local HYDRA_STAND_ISLANDS = { 'Sea King', 'Legacy Island' }
local chestEventRemote = remotes:FindFirstChild('PeodizEvent', true)
local collectionService = getService('CollectionService')

local function hasHydraStandName(island)
	for _, namePart in HYDRA_STAND_ISLANDS do
		if island.Name:find(namePart, 1, true) then return true end
	end
	return false
end

local function hasAnyEventChest()
	if workspace:FindFirstChild('Chest1') then return true end
	for _, island in islands:GetChildren() do
		if World.getIslandChest(island) then return true end
	end
	return false
end

local function countGainedItems(materialsBefore, materialsAfter)
	local gainedItems = 0
	for itemName, amount in materialsAfter do
		local gained = (tonumber(amount) or 0) - (tonumber(materialsBefore[itemName]) or 0)
		if gained > 0 then gainedItems += gained end
	end
	return gainedItems
end

local function getChestStandCFrames(island)
	local standCFrames = {}
	local hydraStand = hasHydraStandName(island) and island:FindFirstChild('HydraStand')
	local chestSpawner = island:FindFirstChild('ChestSpawner')
	local islandChest = World.getIslandChest(island)
	if hydraStand then table.insert(standCFrames, hydraStand.CFrame) end
	if chestSpawner then
		table.insert(standCFrames, chestSpawner.CFrame)
	elseif islandChest then
		table.insert(standCFrames, World.getChestPart(islandChest).CFrame * CHEST_STAND_OFFSET)
	end
	return standCFrames, islandChest
end

function Farm:collectChests()
	setStatus('Collecting Chest')
	local materialsBefore = decodeJSON(playerStats.Material)
	local beliBefore, gemBefore = playerStats.beli.Value, playerStats.Gem.Value
	local startedAt = os.clock()

	local opens, lastOpenAt, lastPayoutAt = 0, nil, nil
	local connections = {}
	for _, statName in CHEST_PAYOUT_STATS do
		table.insert(connections, playerStats[statName].Changed:Connect(function()
			lastPayoutAt = os.clock()
		end))
	end
	if chestEventRemote then
		table.insert(connections, chestEventRemote.OnClientEvent:Connect(function(eventName)
			if eventName ~= CHEST_OPEN_EVENT then return end
			opens += 1
			lastOpenAt = os.clock()
		end))
	end

	local function isPaidSince(claimStartedAt)
		if chestEventRemote then
			if not lastOpenAt or lastOpenAt < claimStartedAt then return false end
			claimStartedAt = lastOpenAt
		end
		return lastPayoutAt ~= nil and lastPayoutAt >= claimStartedAt and os.clock() - lastPayoutAt >= CHEST_PAYOUT_SETTLE
	end

	local function standUntilPaid(standCFrames)
		local standStartedAt = os.clock()
		local secondsPerStand = CHEST_PAYOUT_TIMEOUT / #standCFrames
		repeat
			local standIndex = math.min(#standCFrames, 1 + math.floor((os.clock() - standStartedAt) / secondsPerStand))
			if not lastOpenAt or lastOpenAt < standStartedAt then Character.teleportTo(standCFrames[standIndex]) end
			task.wait(CHEST_STAND_INTERVAL)
		until isPaidSince(standStartedAt) or os.clock() - standStartedAt >= CHEST_PAYOUT_TIMEOUT
		return isPaidSince(standStartedAt)
	end

	Metrics.enterPhase('chestWait')
	getCharacter().HumanoidRootPart.Anchored = false
	repeat task.wait(CHEST_STAND_INTERVAL) until hasAnyEventChest() or os.clock() - startedAt >= CHEST_APPEAR_TIMEOUT
	Metrics.enterPhase('chest')

	local chestsSeen, chestsPaid = 0, 0
	local looseStartedAt = os.clock()
	pcall(function()
		for chestIndex = 1, LOOSE_CHEST_COUNT do
			local looseChest = workspace['Chest' .. chestIndex]
			chestsSeen += 1
			Character.teleportTo(looseChest.RootPart.CFrame * LOOSE_CHEST_OFFSET)
			task.wait(LOOSE_CHEST_SECONDS)
		end
	end)
	local looseChestsSeen = chestsSeen

	for _, island in islands:GetChildren() do
		local standCFrames, islandChest = getChestStandCFrames(island)
		if islandChest then
			chestsSeen += 1
			setStatus(`Collecting Chest ({chestsPaid} paid)`)
			if standUntilPaid(standCFrames) then chestsPaid += 1 end
		elseif #standCFrames > 0 then
			Character.teleportTo(standCFrames[#standCFrames])
		end
	end

	if looseChestsSeen > 0 and chestsPaid == 0 then
		repeat task.wait(CHEST_STAND_INTERVAL) until isPaidSince(looseStartedAt) or os.clock() - looseStartedAt >= LOOSE_CHEST_PAYOUT_TIMEOUT
	end
	for _, connection in connections do connection:Disconnect() end

	local gainedItems = countGainedItems(materialsBefore, decodeJSON(playerStats.Material))
	local gainedBeli, gainedGem = playerStats.beli.Value - beliBefore, playerStats.Gem.Value - gemBefore
	Metrics.set('chestsSeen', chestsSeen)
	Metrics.set('rewards', gainedItems)
	Metrics.enterPhase('leave')
	Recovery.log(('chests: %d seen, %d opened, %d paid, %d items, %d beli, %d gem in %.1fs, claim clock %s'):format(
		chestsSeen, opens, chestsPaid, gainedItems, gainedBeli, gainedGem, os.clock() - startedAt, tostring(getClaimSeconds())))
	return chestsPaid > 0 or gainedBeli > 0 or gainedItems > 0
end
local ITEM_EMBED_STYLES = {
	["Hydra's Tail"] = { color = 0xC0392B, image = 'https://static.wikia.nocookie.net/king-legacy-official/images/9/9a/Hydra%27s_Tail.png/revision/latest/thumbnail/width/360/height/450?cb=20251021195426' },
	["Sea King's Fin"] = { color = 0x8E44AD, image = 'https://static.wikia.nocookie.net/king-legacy-official/images/0/0b/Sea_King%27s_Fin.png/revision/latest/thumbnail/width/360/height/450?cb=20251021182221' },
	["Sea's Wraith"] = { color = 0x2ECC71, image = 'https://static.wikia.nocookie.net/king-legacy-official/images/5/54/Sea%27s_Wraith.png/revision/latest/thumbnail/width/360/height/450?cb=20251021182825' },
}
local DEFAULT_EMBED_COLOR = 0x95A5A6

local function sendWebhook(embeds)
	local url = webhookConfig.URL
	if type(url) ~= 'string' or #url == 0 then return end
	pcall(request, {
		Url = url,
		Method = 'POST',
		Headers = { ['Content-Type'] = 'application/json' },
		Body = httpService:JSONEncode({ username = 'KL Logs', embeds = embeds }),
	})
end

function Farm:reportItemChanges()
	local materials = decodeJSON(playerStats.Material)
	local embeds = {}
	for _, itemName in webhookConfig.TrackedItems or {} do
		local oldCount, newCount = lastMaterials[itemName] or 0, materials[itemName] or 0
		if oldCount == newCount then continue end
		local style = ITEM_EMBED_STYLES[itemName]
		local difference = newCount - oldCount
		table.insert(embeds, {
			title = string.format('%s %s%d', itemName, difference > 0 and '+' or '-', math.abs(difference)),
			description = string.format('**%s**\n`%d` → `%d`', player.Name, oldCount, newCount),
			color = style and style.color or DEFAULT_EMBED_COLOR,
			thumbnail = style and { url = style.image } or nil,
			timestamp = os.date('!%Y-%m-%dT%H:%M:%SZ'),
		})
	end
	lastMaterials = materials
	if #embeds > 0 then task.spawn(sendWebhook, embeds) end
end

local BossWatch = {}
do
	local changeCount = 0
	local connections = {}

	local function markChanged()
		changeCount += 1
	end

	local function watchSeaMonsterFolder(folder)
		if folder.Name ~= 'SeaMonster' then return end
		table.insert(connections, folder.ChildAdded:Connect(markChanged))
		markChanged()
	end

	function BossWatch.start()
		if #connections > 0 then return end
		table.insert(connections, replicatedStorage:GetAttributeChangedSignal('SeaMonsterSpawnText'):Connect(function()
			if replicatedStorage:GetAttribute('SeaMonsterSpawnText') == SPAWNED_TEXT then markChanged() end
		end))
		table.insert(connections, replicatedStorage:GetAttributeChangedSignal('Hydra'):Connect(markChanged))
		table.insert(connections, islands.ChildAdded:Connect(markChanged))
		table.insert(connections, collectionService:GetInstanceAddedSignal(CHEST_TAG):Connect(markChanged))
		table.insert(connections, workspace.ChildAdded:Connect(watchSeaMonsterFolder))
		local seaMonsterFolder = workspace:FindFirstChild('SeaMonster')
		if seaMonsterFolder then watchSeaMonsterFolder(seaMonsterFolder) end
	end

	function BossWatch.getConnectionCount()
		return #connections
	end

	function BossWatch.waitForChange(timeout)
		local seenCount = changeCount
		local startedAt = os.clock()
		repeat task.wait() until changeCount ~= seenCount or os.clock() - startedAt >= timeout
	end
end

function Farm:farmBosses()
	if self.isHopping then return task.wait(1) end
	BossWatch.start()

	local hydraState, seaKingState, ghostShipState
	Metrics.enterPhase('wait')
	while true do
		hydraState, seaKingState, ghostShipState = self:getBossStates()
		if hydraState == BOSS_LIVE or seaKingState == BOSS_LIVE or ghostShipState == BOSS_LIVE then break end
		if hydraState == BOSS_NONE and seaKingState == BOSS_NONE and ghostShipState == BOSS_NONE then
			Metrics.set('decision', 'no_target')
			Metrics.enterPhase('leave')
			UltraOpti.setIdle(false)
			return self:leaveServer()
		end
		if hydraState == BOSS_SOON or seaKingState == BOSS_SOON then pcall(waitAtEventSpot) end
		UltraOpti.setIdle(true)
		BossWatch.waitForChange(1)
	end

	UltraOpti.setIdle(false)
	self.isBossEventActive = true
	Metrics.set('decision', 'event')
	Metrics.enterPhase('detect')
	local ok, message = pcall(function()
		if hydraState == BOSS_LIVE then self:fightHydra() end
		if seaKingState == BOSS_LIVE then self:fightSeaKing() end
		if ghostShipState == BOSS_LIVE then self:fightGhostShip() end
		self:collectChests()
	end)
	self.isBossEventActive = false
	if not ok then error(message, 0) end

	self:reportItemChanges()
	self:leaveServer()
end

local PREFERRED_SWORD = 'Authentic Triple Katana'
local SEA_TWO_BOSS = 'Seasoned Fishman [Lv. 2200]'
local SEA_TWO_BOSS_CFRAME = CFrame.new(-1865.43, 45.27, 6722.85)
local SEA_TWO_LEVEL = 2250
local TARGET_LEVEL = 3634
local ACCESSORY_COOLDOWN = 10
local ACCESSORY_BUFF_TARGETS = { Damage = { Sword = true, All = true }, Defense = { All = true } }
local PASSIVE_TREE_NAME = 'PassiveTree'
local PASSIVE_UNLOCK_COOLDOWN = 60
local NPC_DIALOG_TIMEOUT = 10
local NPC_RESPAWN_WAIT = 4
local NPC_CLICK_WAIT = 1.5
local QUEST_MAX_LEVEL_GAP = 170
local QUEST_OVERHEAD_SECONDS = 4
local QUEST_TIME_SMOOTHING = 0.5
local DEFAULT_LEVEL_DPS = 2500
local MOB_RESPAWN_SECONDS = 5
local PASSIVE_NAME, PASSIVE_LEVEL = 'Chance', 5
local PASSIVE_BOOK_BATCH = 20
local PASSIVE_ROLL_TIMEOUT = 5
local SAFE_ZONE_FOLDER = 'Safezone'
local SAFE_ZONE_OFFSET = Vector3.new(0, 6, 0)
local SAFE_ZONE_SETTLE = 1.5
local DAILY_COOLDOWN = 600
local BUY_COOLDOWN = 30
local MOB_STUCK_TIME = 4
local MOB_IGNORE_TIME = 20
local MOB_IGNORE_ATTRIBUTE = 'klIgnored'
local MOB_BRING_RANGE = 175
local FILLER_MOB_RANGE = 400
local SPAWN_WAIT_OFFSET = CFrame.new(0, 25, 0)
local NPC_TALK_OFFSET = CFrame.new(0, 0, 4)
local TIER_RANK = { Common = 1, Uncommon = 2, Rare = 3, Epic = 4, Legendary = 5, Mythical = 6, Exotic = 7, Limited = 7, Divine = 8, Exclusive = 8 }
local PASSIVE_BOOKS = {
	{ name = 'Chronicles Lore', level = 4000 },
	{ name = 'Fortune Tales', level = 2250 },
	{ name = 'Essence Book', level = 1000 },
	{ name = 'Fate Book', level = 1 },
}

local function getLevel() return playerStats.lvl.Value end
local function getMaterialCount(name) return decodeJSON(playerStats.Material)[name] or 0 end
local function getCurrentQuest() return player.CurrentQuest.Value end
local function getNpcCFrame(npc) return npc:IsA('Model') and npc:GetPivot() or npc.CFrame end

local function clickButton(button)
	replicatesignal(button.MouseButton1Click)
end

local function waitForGui(name, timeout)
	local startedAt = os.clock()
	repeat
		local gui = playerGui:FindFirstChild(name)
		if gui then return gui end
		task.wait(0.1)
	until os.clock() - startedAt > (timeout or 5)
end

local FRUIT_DIALOG_NAME = 'EatFruitBecky'
local FRUIT_PICKUP_TIMEOUT = 3
local FRUIT_DIALOG_TIMEOUT = 3
local FRUIT_STORE_TIMEOUT = 3

local function getStoredFruitCount(fruitName)
	return decodeJSON(playerStats.FruitStore)[fruitName] or 0
end

local function getHeldFruits()
	local heldFruits = {}
	for _, container in { getCharacter(), player.Backpack } do
		for _, tool in container:GetChildren() do
			if tool:IsA('Tool') and tool:GetAttribute('LegacyFruit') then table.insert(heldFruits, tool) end
		end
	end
	return heldFruits
end

local function pickUpFruit(fruit)
	local originalParent = fruit.Parent
	local startedAt = os.clock()
	repeat
		Character.teleportTo(fruit.Handle.CFrame)
		touchPart(fruit.Handle)
		task.wait(0.2)
	until fruit.Parent ~= originalParent or os.clock() - startedAt >= FRUIT_PICKUP_TIMEOUT
end

local function storeHeldFruit(tool)
	local character = getCharacter()
	local storedBefore = getStoredFruitCount(tool.Name)
	if tool.Parent ~= character then
		pcall(character.Humanoid.EquipTool, character.Humanoid, tool)
		task.wait(0.3)
	end

	local dialog = playerGui:FindFirstChild(FRUIT_DIALOG_NAME)
	if not dialog then
		tool:Activate()
		dialog = waitForGui(FRUIT_DIALOG_NAME, FRUIT_DIALOG_TIMEOUT)
	end
	local collectButton = dialog and dialog:WaitForChild('Dialogue', 2) and dialog.Dialogue:WaitForChild('Collect', 2)
	if not collectButton then return false end
	clickButton(collectButton)

	local startedAt = os.clock()
	repeat task.wait(0.1) until getStoredFruitCount(tool.Name) > storedBefore or os.clock() - startedAt >= FRUIT_STORE_TIMEOUT
	return getStoredFruitCount(tool.Name) > storedBefore
end

function Farm:collectFruits()
	for _, fruit in World.getFruits() do
		if not World.canStoreFruit(fruit.Name) then continue end
		setStatus('Picking up ' .. fruit.Name)
		pickUpFruit(fruit)
	end
	for _, tool in getHeldFruits() do
		if not World.canStoreFruit(tool.Name) then continue end
		setStatus('Storing ' .. tool.Name)
		storeHeldFruit(tool)
	end
end

local function closeGui(name)
	local gui = playerGui:FindFirstChild(name)
	if gui then gui:Destroy() end
end

local DIALOG_CLOSE_TIMEOUT = 7
local CANCEL_TALK_REPLY = 'Cancel NPCTalk'
local NPC_SETTLE_SECONDS = 0.8
local NPC_RETRY_SECONDS = 0.8

local function waitForGuiClosed(gui, timeout)
	local startedAt = os.clock()
	repeat task.wait(0.1) until not gui.Parent or os.clock() - startedAt > timeout
	return not gui.Parent
end

local function closeNpcDialog(npcName)
	local gui = playerGui:FindFirstChild(npcName)
	if not gui then return end
	local dialogue = gui:FindFirstChild('Dialogue')
	local declineButton = dialogue and dialogue:FindFirstChild('Decline')
	local deleteRemote = gui:FindFirstChild('DelGui')
	if declineButton then pcall(clickButton, declineButton) end
	if deleteRemote then deleteRemote:FireServer() end
	if waitForGuiClosed(gui, DIALOG_CLOSE_TIMEOUT) then return end
	if gui.Parent then gui:Destroy() end
end

local function closeAllNpcDialogs()
	for _, gui in playerGui:GetChildren() do
		if gui:FindFirstChild('DelGui') and gui:FindFirstChild('Dialogue') then closeNpcDialog(gui.Name) end
	end
end

local function holdAt(cframe, seconds)
	local startedAt = os.clock()
	repeat
		Character.teleportTo(cframe)
		task.wait(0.1)
	until os.clock() - startedAt >= seconds
end

local function openNpcDialog(npc, allowReset)
	closeAllNpcDialogs()
	local talkCFrame = getNpcCFrame(npc) * NPC_TALK_OFFSET
	local startedAt = os.clock()
	local wasCancelled = false
	holdAt(talkCFrame, NPC_SETTLE_SECONDS)
	repeat
		local isAnswered, ok, reply = false, false, nil
		task.spawn(function()
			ok, reply = pcall(checkQuestRemote.InvokeServer, checkQuestRemote, npc)
			isAnswered = true
		end)
		local gui = nil
		local requestedAt = os.clock()
		repeat
			Character.teleportTo(talkCFrame)
			task.wait(0.1)
			gui = playerGui:FindFirstChild(npc.Name)
		until gui or isAnswered and os.clock() - requestedAt > 0.5 or os.clock() - requestedAt > 3
		gui = gui or waitForGui(npc.Name, 0.5)
		if gui and gui:WaitForChild('Dialogue', 2) then return gui end
		wasCancelled = ok and reply == CANCEL_TALK_REPLY
		holdAt(talkCFrame, NPC_RETRY_SECONDS)
	until os.clock() - startedAt > NPC_DIALOG_TIMEOUT

	closeAllNpcDialogs()
	if allowReset or wasCancelled then
		Recovery.log(`npc {npc.Name}: {wasCancelled and 'talk state stuck' or 'dialog did not open'}, respawning`)
		Character.reset()
		task.wait(NPC_RESPAWN_WAIT)
	end
	return nil, wasCancelled and 'talk state stuck (respawned)' or 'dialog did not open'
end

local function clickNpcDialog(npcOrName, buttonName, allowReset)
	local npc = typeof(npcOrName) == 'Instance' and npcOrName or allNpc:FindFirstChild(npcOrName)
	if not npc then return false, 'npc not found' end
	local gui, reason = openNpcDialog(npc, allowReset ~= false)
	if not gui then return false, reason end
	local button = gui.Dialogue:WaitForChild(buttonName, 2)
	if not button then
		closeNpcDialog(npc.Name)
		return false, `no {buttonName} button`
	end
	clickButton(button)
	local reply = ''
	local clickedAt = os.clock()
	repeat
		task.wait(0.2)
		for _, label in gui:GetDescendants() do
			if label:IsA('TextLabel') and label.Name ~= 'LevelRequire' and #label.Text > #reply then reply = label.Text end
		end
	until not gui.Parent or os.clock() - clickedAt > NPC_CLICK_WAIT + DIALOG_CLOSE_TIMEOUT
	if gui.Parent then closeNpcDialog(npc.Name) end
	return true, (reply:gsub('<[^>]+>', ''))
end

local MODULE_RETRY_SECONDS = 10

local function createModuleLoader(moduleName)
	local cache, retryAt = nil, 0
	return function()
		if cache then return cache end
		if os.clock() < retryAt then return {} end
		local ok, result = requireGameModule(chest.Modules:FindFirstChild(moduleName))
		if ok and type(result) == 'table' and next(result) ~= nil then
			cache = result
			return cache
		end
		retryAt = os.clock() + MODULE_RETRY_SECONDS
		Recovery.log(`{moduleName} failed to load: {result}`)
		return {}
	end
end

local getSwordList = createModuleLoader('SwordList')
local getAccessoryList = createModuleLoader('AccessoriesList')
local recentlyBoughtSwords = {}

local function getSwordRank(swordName)
	local data = getSwordList()[swordName]
	return data and TIER_RANK[data.Tier] or 0
end

local function ownsSword(swordName)
	if recentlyBoughtSwords[swordName] or playerStats.SwordName.Value == swordName or inventory:FindFirstChild(swordName) then return true end
	local character = player.Character
	return player.Backpack:FindFirstChild(swordName) ~= nil or (character ~= nil and character:FindFirstChild(swordName) ~= nil)
end

local function getBestSword()
	if ownsSword(PREFERRED_SWORD) then return PREFERRED_SWORD end
	local bestName, bestRank = nil, -1
	local candidates = { playerStats.SwordName.Value }
	for swordName in recentlyBoughtSwords do table.insert(candidates, swordName) end
	for _, item in inventory:GetChildren() do table.insert(candidates, item.Name) end
	for _, swordName in candidates do
		if swordName == 'None' or swordName == '' then continue end
		local rank = getSwordRank(swordName)
		if rank > bestRank then bestName, bestRank = swordName, rank end
	end
	return bestName
end

local function hasSword() return getBestSword() ~= nil end

local function getAccessoryScore(accessoryName, upgradeLevel)
	local data = getAccessoryList()[accessoryName]
	local upgrade = data and type(data.Upgrade) == 'table' and (data.Upgrade[upgradeLevel] or data.Upgrade[0])
	local buffs = upgrade and upgrade.Buff
	if type(buffs) ~= 'table' then return 0 end

	local score = 0
	for buffName, buff in buffs do
		if type(buff) ~= 'table' or type(buff[1]) ~= 'number' then continue end
		local targets = ACCESSORY_BUFF_TARGETS[buffName]
		if targets and targets[buff[2]] then score += buff[1] end
		if buffName == 'Health' then score += buff[1] / getCharacter().Humanoid.MaxHealth * 100 end
	end
	return score
end

local function getBestAccessory()
	local accessories = player:FindFirstChild('Accessories')
	if not accessories then return nil end
	local upgradeLevels = decodeJSON(playerStats.UpgradeData)
	local bestName, bestScore = nil, 0
	for _, accessory in accessories:GetChildren() do
		local score = getAccessoryScore(accessory.Name, tonumber(upgradeLevels[accessory.Name]) or 0)
		if score > bestScore then bestName, bestScore = accessory.Name, score end
	end
	return bestName
end

local lastAccessoryEquipAt = -math.huge
local function autoAccessory()
	if os.clock() - lastAccessoryEquipAt < ACCESSORY_COOLDOWN then return end
	local bestAccessory = getBestAccessory()
	if not bestAccessory or playerStats.Accessory.Value == bestAccessory then return end
	lastAccessoryEquipAt = os.clock()
	task.spawn(pcall, accessoryRemote.InvokeServer, accessoryRemote, bestAccessory)
end

local hasResetStats = false
local function autoStats()
	local statsFrame = playerGui:FindFirstChild('MainGui') and playerGui.MainGui:FindFirstChild('StatsFrame', true)
	local statsRemote = statsFrame and statsFrame:FindFirstChild('RemoteEvent')
	if not statsRemote then return end

	local points = playerStats.Points.Value
	if not hasSword() then
		if points > 0 then statsRemote:FireServer('Melee', points) end
		return
	end

	if not hasResetStats and playerStats.Melee.Value > 1 and playerStats.RestatsStock.Value > 0 then
		hasResetStats = true
		invokeWithTimeout(etcRemote, 3, 'ResetStats')
		task.wait(1)
		points = playerStats.Points.Value
	end
	if points <= 0 then return end

	local defensePoints = math.floor(points / 3)
	statsRemote:FireServer('Sword', points - defensePoints)
	if defensePoints > 0 then statsRemote:FireServer('Defense', defensePoints) end
end

local function getPassiveLevel(passiveName)
	local best = 0
	for _, passive in decodeJSON(playerStats.Passives).Character or {} do
		if type(passive) == 'table' and passive.PassiveName == passiveName then
			best = math.max(best, tonumber(passive.PassiveLevel) or 0)
		end
	end
	return best
end

local function getUsableBooks()
	local bookNames, bookTotal = {}, 0
	for _, book in PASSIVE_BOOKS do
		local count = getLevel() >= book.level and getMaterialCount(book.name) or 0
		if count > 0 then
			table.insert(bookNames, book.name)
			bookTotal += count
		end
	end
	return bookNames, bookTotal
end

local function getNearestSafeZone()
	local safeZoneFolder = workspace:FindFirstChild(SAFE_ZONE_FOLDER)
	local rootPosition = getCharacter().HumanoidRootPart.Position
	local nearest, nearestDistance = nil, math.huge
	for _, part in safeZoneFolder and safeZoneFolder:GetDescendants() or {} do
		if not part:IsA('BasePart') then continue end
		local distance = (part.Position - rootPosition).Magnitude
		if distance < nearestDistance then nearest, nearestDistance = part, distance end
	end
	return nearest
end

-- 2026-12-01: every account on the Fish race. Hector (Workspace.AllNPC.RaceRerollsGem, Second Sea) rerolls
-- for 35 Gem (his dialog says "Successfully" only from 100 Gem); a roll never repeats the current race and
-- the four races are equally likely. The race is PlayerStats.RaceTbl ({"Race":"Fish","Appearance":n}).
local RaceRoll = { npcName = 'RaceRerollsGem', wanted = 'Fish', gemMin = 100, rollsPerSession = 12, changeTimeout = 5 }

function RaceRoll.text()
	local value = playerStats and playerStats:FindFirstChild('RaceTbl')
	return value and value.Value or ''
end

function RaceRoll.current()
	local ok, data = pcall(httpService.JSONDecode, httpService, RaceRoll.text())
	return ok and type(data) == 'table' and data.Race or nil
end

function Farm:rollFishRace()
	if PLACE_ID ~= SEA_TWO_PLACE or getgenv().klRaceDone then return end
	local race = RaceRoll.current()
	if race == nil then return end
	if race == RaceRoll.wanted then
		getgenv().klRaceDone = true
		return
	end
	local npc = allNpc:FindFirstChild(RaceRoll.npcName)
	if not npc then return end
	for _ = 1, RaceRoll.rollsPerSession do
		if RaceRoll.current() == RaceRoll.wanted then break end
		local gem = playerStats:FindFirstChild('Gem')
		if not gem or (tonumber(gem.Value) or 0) < RaceRoll.gemMin then break end
		local before = RaceRoll.text()
		setStatus(('Rolling race for Fish (now %s)'):format(tostring(RaceRoll.current())))
		local ok, reason = clickNpcDialog(npc, 'Accept', false)
		if not ok then
			Recovery.log('race: reroll dialog failed: ' .. tostring(reason))
			break
		end
		local startedAt = os.clock()
		repeat task.wait(0.2) until RaceRoll.text() ~= before or os.clock() - startedAt > RaceRoll.changeTimeout
		if RaceRoll.text() == before then break end
	end
	local after = RaceRoll.current()
	getgenv().klRaceDone = after == RaceRoll.wanted
	Recovery.log(('race: %s -> %s'):format(tostring(race), tostring(after)))
end

function Farm:rollPassives()
	if getPassiveLevel(PASSIVE_NAME) >= PASSIVE_LEVEL then return end
	local _, bookTotal = getUsableBooks()
	if bookTotal < PASSIVE_BOOK_BATCH then return end
	local safeZone = getNearestSafeZone()
	if not safeZone then return end

	local standCFrame = CFrame.new(safeZone.Position + SAFE_ZONE_OFFSET)
	setStatus('Going to Safe Zone to roll passive')
	Character.teleportTo(standCFrame)
	task.wait(SAFE_ZONE_SETTLE)

	while getPassiveLevel(PASSIVE_NAME) < PASSIVE_LEVEL do
		local bookName = getUsableBooks()[1]
		if not bookName then break end

		local countBefore = getMaterialCount(bookName)
		setStatus(('Rolling passive: %s x%d'):format(bookName, countBefore))
		Character.teleportTo(standCFrame)
		invokeWithTimeout(enchantRemote, PASSIVE_ROLL_TIMEOUT, bookName)

		local startedAt = os.clock()
		repeat
			Character.teleportTo(standCFrame)
			task.wait(0.1)
		until getMaterialCount(bookName) < countBefore or os.clock() - startedAt > PASSIVE_ROLL_TIMEOUT
		if getMaterialCount(bookName) >= countBefore then break end
	end
end

local lastDailyClaimAt = -math.huge
local function autoDaily()
	if os.clock() - lastDailyClaimAt < DAILY_COOLDOWN then return end
	lastDailyClaimAt = os.clock()
	task.spawn(pcall, rewardRemote.InvokeServer, rewardRemote)
end

local REDEEM_TIMEOUT = 5
local REDEEM_COOLDOWN = 1.5
local REDEEM_ATTEMPTS = 3
local INVALID_CODE_MESSAGE = 'Invalid Code'

local function invokeRedeem(code)
	local isDone, message = false, nil
	task.spawn(function()
		local ok, _, serverMessage = pcall(redeemRemote.InvokeServer, redeemRemote, code)
		message = ok and serverMessage or nil
		isDone = true
	end)
	local startedAt = os.clock()
	repeat task.wait() until isDone or os.clock() - startedAt > REDEEM_TIMEOUT
	return message
end

local function redeemCodes()
	local usedCodes = {}
	for key, value in decodeJSON(playerStats.CodeUsed) do
		usedCodes[tostring(key)] = true
		usedCodes[tostring(value)] = true
	end
	local triedFile = `kl_codes_v2_{player.UserId}.json`
	local triedCodes = readJSONFile(triedFile)
	for _, code in config.RedeemCodes or {} do
		if usedCodes[code] or triedCodes[code] then continue end
		setStatus('Redeeming ' .. code)
		for _ = 1, REDEEM_ATTEMPTS do
			local message = invokeRedeem(code)
			if message then
				triedCodes[code] = true
				if message ~= INVALID_CODE_MESSAGE then task.wait(REDEEM_COOLDOWN) end
				break
			end
			task.wait(REDEEM_COOLDOWN)
		end
	end
	writeJSONFile(triedFile, triedCodes)
end

function Farm:loadQuests()
	local hasQuests, questManager = requireGameModule(chest.Modules.QuestManager)
	local hasDialogue, chatDialogue = requireGameModule(chest.Modules.ChatDialogue)
	if not hasQuests then return end

	local quests = self.quests
	for title, info in questManager do
		local isRepeatableKill = type(info) == 'table' and not info.OneTimeQuest and not info.DailyQuest
			and tostring(title):find('Kill') and (tonumber(info.Ammount) or 0) >= 1
		if isRepeatableKill then
			quests[title] = {
				title = title,
				amount = tonumber(info.Ammount),
				level = tonumber(info.Level) or 0,
				mob = info.Mob,
				exp = type(info.Rewards) == 'table' and tonumber(info.Rewards.exp) or 0,
			}
		end
	end

	local function linkQuestNpc(node, npcName, depth, visited)
		if depth > 8 or visited[node] then return end
		visited[node] = true
		for key, value in node do
			if key == 'QuestName' and quests[value] then quests[value].npc = npcName end
			if type(value) == 'table' then linkQuestNpc(value, npcName, depth + 1, visited) end
		end
	end
	if hasDialogue then
		for npcName, dialogue in chatDialogue do
			if type(dialogue) == 'table' then linkQuestNpc(dialogue, npcName, 0, {}) end
		end
	end
end

function Farm:loadGameData()
	self:loadQuests()
end

local function isMobIgnored(mob)
	local ignoredAt = mob:GetAttribute(MOB_IGNORE_ATTRIBUTE)
	return ignoredAt ~= nil and os.clock() - ignoredAt < MOB_IGNORE_TIME
end

local function isMobAlive(mob)
	local humanoid, root = mob:FindFirstChild('Humanoid'), mob:FindFirstChild('HumanoidRootPart')
	return humanoid ~= nil and root ~= nil and humanoid.Health > 0
end

local function findMobs(mobName)
	local mobs = {}
	for _, folderName in { 'Mon', 'Boss' } do
		local folder = monsterFolder:FindFirstChild(folderName)
		for _, mob in folder and folder:GetChildren() or {} do
			if mob.Name == mobName and isMobAlive(mob) and not isMobIgnored(mob) then table.insert(mobs, mob) end
		end
	end
	return mobs
end

local function getQuestNpc(quest)
	return npcStorage:FindFirstChild(quest.npc) or allNpc:FindFirstChild(quest.npc)
end

local function isQuestAvailable(quest)
	if not quest.npc or not quest.mob or not getQuestNpc(quest) then return false end
	return mobSpawnStorage:FindFirstChild(quest.mob) ~= nil or #findMobs(quest.mob) > 0
end

local function getQuestHealth(quest, mobs)
	return quest.amount * mobs[1].Humanoid.MaxHealth
end

function Farm:estimateQuestSeconds(quest)
	local mobs = findMobs(quest.mob)
	if #mobs == 0 then return nil end
	local measuredSeconds = self.questSeconds[quest.title]
	local questSeconds = measuredSeconds or getQuestHealth(quest, mobs) / (self.levelDps or DEFAULT_LEVEL_DPS) + QUEST_OVERHEAD_SECONDS
	local missingMobs = math.max(0, quest.amount - #mobs)
	return questSeconds + missingMobs * MOB_RESPAWN_SECONDS
end

function Farm:recordQuestTime(quest, seconds, questHealth)
	local previousSeconds = self.questSeconds[quest.title]
	self.questSeconds[quest.title] = previousSeconds and previousSeconds + (seconds - previousSeconds) * QUEST_TIME_SMOOTHING or seconds
	self.levelDps = questHealth / math.max(seconds - QUEST_OVERHEAD_SECONDS, 1)
end

function Farm:pickQuest()
	local playerLevel = getLevel()
	local bestQuest, bestRate = nil, 0
	local respawningQuest = nil
	local waitingBosses = {}
	for _, quest in self.quests do
		local levelGap = playerLevel - quest.level
		if levelGap < 0 or levelGap > QUEST_MAX_LEVEL_GAP or not quest.npc or not getQuestNpc(quest) then continue end

		local seconds = self:estimateQuestSeconds(quest)
		if seconds then
			local rate = quest.exp / seconds
			if rate > bestRate then bestQuest, bestRate = quest, rate end
		elseif quest.amount > 1 and (not respawningQuest or quest.level > respawningQuest.level) then
			respawningQuest = quest
		elseif quest.amount == 1 then
			waitingBosses[#waitingBosses + 1] = quest
		end
	end
	if bestQuest then self.bossWaitStartedAt = nil end
	if bestQuest or respawningQuest or #waitingBosses == 0 then return bestQuest or respawningQuest end
	-- Levels 2800-3024 have boss quests only, and a boss is seen only near its island: an account that saw
	-- none stood on "No quest found" although a dead boss is back about 10 s after its death (measured on
	-- the SDK fleet, 2026-11-30). So it takes a boss quest and waits at the spawn (fightFillerMob goes
	-- there), and moves on to the next boss of its range when none came. The account's id picks the first.
	local BOSS_SPAWN_WAIT_SECONDS = 25
	self.bossWaitStartedAt = self.bossWaitStartedAt or os.clock()
	local turn = math.floor((os.clock() - self.bossWaitStartedAt) / BOSS_SPAWN_WAIT_SECONDS) + player.UserId
	return waitingBosses[turn % #waitingBosses + 1]
end

function Farm:takeQuest(quest)
	if getCurrentQuest() == quest.title then return true end
	Character.teleportTo(getNpcCFrame(getQuestNpc(quest)))
	task.wait(0.3)
	if getCurrentQuest() ~= '' then invokeWithTimeout(etcRemote, 2, 'CancelQuest', {}) end
	invokeWithTimeout(questRemote, 3, 'take', quest.title)

	local startedAt = os.clock()
	repeat task.wait() until getCurrentQuest() == quest.title or os.clock() - startedAt > 1
	return getCurrentQuest() == quest.title
end

local function freezeMob(mob)
	local root = mob.HumanoidRootPart
	if root:FindFirstChild(ANCHOR_NAME) then return end
	local animator = mob.Humanoid:FindFirstChild('Animator')
	if animator then animator:Destroy() end
	local bodyVelocity = Instance.new('BodyVelocity')
	bodyVelocity.Name = ANCHOR_NAME
	bodyVelocity.MaxForce = Vector3.new(math.huge, math.huge, math.huge)
	bodyVelocity.Velocity = Vector3.zero
	bodyVelocity.Parent = root
end

local function bringMobs(mobs, target)
	local targetRoot = target.HumanoidRootPart
	for _, mob in mobs do
		local root = mob:FindFirstChild('HumanoidRootPart')
		if not root or not mob:FindFirstChild('Humanoid') then continue end

		local isOwned = isnetworkowner and select(2, pcall(isnetworkowner, root)) == true
		if not isOwned then
			local staleAnchor = root:FindFirstChild(ANCHOR_NAME)
			if staleAnchor then staleAnchor:Destroy() end
		elseif (root.Position - targetRoot.Position).Magnitude < MOB_BRING_RANGE then
			freezeMob(mob)
			if mob ~= target then root.CFrame = targetRoot.CFrame end
		end
	end
end

local function getNearestMob(mobs, position, maxDistance)
	local nearest, nearestDistance = nil, maxDistance or math.huge
	for _, mob in mobs do
		if isMobAlive(mob) and not isMobIgnored(mob) then
			local distance = (mob.HumanoidRootPart.Position - position).Magnitude
			if distance < nearestDistance then nearest, nearestDistance = mob, distance end
		end
	end
	return nearest
end

function Farm:fightFillerMob(mobName, shouldStop)
	local spawn = mobSpawnStorage:FindFirstChild(mobName)
	local spawnPart = spawn and (spawn:IsA('BasePart') and spawn or spawn.PrimaryPart)
	local center = spawnPart and spawnPart.Position or getCharacter().HumanoidRootPart.Position

	local otherMobs = {}
	for _, mob in monsterFolder.Mon:GetChildren() do
		if mob.Name ~= mobName then table.insert(otherMobs, mob) end
	end
	local filler = getNearestMob(otherMobs, center, FILLER_MOB_RANGE)
	if filler then
		return self:fightMob(filler.Name, function() return #findMobs(mobName) > 0 or shouldStop() end, true)
	end

	if spawnPart then Character.teleportTo(spawnPart.CFrame * SPAWN_WAIT_OFFSET) end
	task.wait(0.3)
end

function Farm:fightMob(mobName, shouldStop, isFiller)
	local mobs = findMobs(mobName)
	if #mobs == 0 then
		if not isFiller then self:fightFillerMob(mobName, shouldStop) end
		return
	end

	local target, lastHealth, lastDamageAt
	local function selectTarget()
		target = getNearestMob(mobs, getCharacter().HumanoidRootPart.Position)
		if not target then return false end
		lastHealth, lastDamageAt = target.Humanoid.Health, os.clock()
		return true
	end
	if not selectTarget() then return end

	pcall(sethiddenproperty, player, 'SimulationRadius', math.huge)
	repeat
		task.wait()
		if not isMobAlive(target) then
			if shouldStop() then break end
			mobs = findMobs(mobName)
			if not selectTarget() then break end
		end

		local health = target.Humanoid.Health
		if health < lastHealth then
			lastHealth, lastDamageAt = health, os.clock()
		elseif os.clock() - lastDamageAt > MOB_STUCK_TIME then
			target:SetAttribute(MOB_IGNORE_ATTRIBUTE, os.clock())
			if not selectTarget() then break end
		end

		local targetRoot = target.HumanoidRootPart
		pcall(bringMobs, mobs, target)
		Character.teleportTo(Combat.getStandCFrame(targetRoot))
		Character.keepWeaponEquipped()
		Combat.attack(targetRoot.CFrame)
	until getgenv().klPause or shouldStop()
end

local BUY_CONFIRM_TIMEOUT = 6
local BUY_FAIL_LIMIT = 2
local BUY_BLOCK_SECONDS = 600

function Farm:buyBestSword()
	if os.clock() - (self.lastBuyAt or -math.huge) < BUY_COOLDOWN then return 'cooldown' end
	self.lastBuyAt = os.clock()
	self.buyFailures = self.buyFailures or {}
	self.buyBlockedUntil = self.buyBlockedUntil or {}
	if next(getSwordList()) == nil then return 'sword list not loaded yet' end

	local beli = playerStats.beli.Value
	local currentRank = getSwordRank(getBestSword() or '')
	local bestShop, bestRank, bestPrice, cheapestMissing = nil, 0, 0, nil
	for _, npc in allNpc:GetChildren() do
		local setting = npc:FindFirstChild('Setting')
		local weapon = setting and setting:FindFirstChild('NameWeapon')
		local price = setting and setting:FindFirstChild('Price')
		local data = weapon and price and getSwordList()[weapon.Value]
		if not data or data.FightingStyle or ownsSword(weapon.Value) then continue end
		if (self.buyBlockedUntil[weapon.Value] or 0) > os.clock() then continue end
		local rank = getSwordRank(weapon.Value)
		if rank <= currentRank then continue end
		if price.Value > beli then
			cheapestMissing = math.min(cheapestMissing or math.huge, price.Value)
			continue
		end
		if not bestShop or rank > bestRank or (rank == bestRank and price.Value > bestPrice) then
			bestShop, bestRank, bestPrice = npc, rank, price.Value
		end
	end
	if not bestShop then
		return cheapestMissing and `not enough beli ({beli}/{cheapestMissing})` or 'no better sword for sale'
	end

	local weaponName = bestShop.Setting.NameWeapon.Value
	setStatus('Buying ' .. weaponName)
	local beliBefore = playerStats.beli.Value
	local isClicked, reason = clickNpcDialog(bestShop, 'Accept', false)
	local npcReply = isClicked and reason or ''
	local isBought = false
	if isClicked then
		local startedAt = os.clock()
		repeat
			task.wait(0.2)
			isBought = inventory:FindFirstChild(weaponName) ~= nil or playerStats.SwordName.Value == weaponName
				or playerStats.beli.Value <= beliBefore - bestPrice
		until isBought or os.clock() - startedAt > BUY_CONFIRM_TIMEOUT
		reason = isBought and 'bought' or `no inventory or beli change after Accept (npc: {npcReply})`
	end
	closeNpcDialog(bestShop.Name)

	if isBought then
		recentlyBoughtSwords[weaponName] = true
		self.buyFailures[weaponName] = nil
	else
		self.buyFailures[weaponName] = (self.buyFailures[weaponName] or 0) + 1
		if self.buyFailures[weaponName] >= BUY_FAIL_LIMIT then
			self.buyBlockedUntil[weaponName] = os.clock() + BUY_BLOCK_SECONDS
			reason ..= ', skipped for 10 minutes'
		end
	end
	return `{weaponName}: {reason}`
end

function Farm:farmLevel()
	local ok, buyResult = pcall(self.buyBestSword, self)
	buyResult = ok and buyResult or ('error: ' .. tostring(buyResult))
	if buyResult ~= 'cooldown' and buyResult ~= self.lastBuyResult then
		self.lastBuyResult = buyResult
		Recovery.log('buy sword: ' .. buyResult)
	end

	local quest = self:pickQuest()
	if not quest then
		setStatus('No quest found')
		return task.wait(2)
	end
	setStatus(('Lv %d | %s'):format(getLevel(), quest.title))
	local wasQuestActive = getCurrentQuest() == quest.title
	local startedAt = os.clock()
	if not self:takeQuest(quest) then return task.wait(1) end
	local mobs = findMobs(quest.mob)
	local questHealth = #mobs > 0 and getQuestHealth(quest, mobs) or nil
	local isBossQuest = quest.amount == 1
	self:fightMob(quest.mob, function()
		return getCurrentQuest() ~= quest.title or (isBossQuest and #findMobs(quest.mob) == 0)
	end)
	local isQuestDone = getCurrentQuest() ~= quest.title
	if isQuestDone and questHealth and not wasQuestActive then self:recordQuestTime(quest, os.clock() - startedAt, questHealth) end
end

local SEA_PROGRESS_WAIT = 5
local ELITE_PIRATE_TELEPORT_WAIT = 20

local function waitUntil(predicate, timeout)
	local startedAt = os.clock()
	repeat task.wait(0.25) until predicate() or os.clock() - startedAt > timeout
	return predicate()
end

local SEA_TWO_QUEST = 'Second Sea Map'
local SEA_TWO_QUEST_ATTEMPTS = 3

function Farm:unlockSeaTwo()
	setStatus('Unlocking Second Sea')
	local progression = playerStats.SecondSeaProgression
	local seaState = `progression={progression.Value} map={getMaterialCount('Map')} quest={getCurrentQuest()} secondSea={playerStats.IsSecondSea.Value}`
	if seaState ~= self.lastSeaState then
		self.lastSeaState = seaState
		Recovery.log('sea 2: ' .. seaState)
	end

	if progression.Value == 'No' and getMaterialCount('Map') >= 1 then
		local _, reason = clickNpcDialog('Traveler', 'Accept')
		if not waitUntil(function() return progression.Value ~= 'No' or getMaterialCount('Map') == 0 end, SEA_PROGRESS_WAIT) then
			Recovery.log('sea 2: map hand-in not confirmed yet ' .. tostring(reason or ''))
			return task.wait(1)
		end
	end

	if progression.Value ~= 'No' then
		SeaTravel.arm()
		local _, reason = clickNpcDialog('Elite Pirate', 'Accept')
		local isLeaving = waitUntil(function() return SeaTravel.isInFlight() or playerStats.IsSecondSea.Value ~= 'No' end, ELITE_PIRATE_TELEPORT_WAIT)
		if not SeaTravel.isInFlight() then
			if not isLeaving then Recovery.log('sea 2: Elite Pirate did not start a teleport ' .. tostring(reason or '')) end
			return
		end
		setStatus('Travelling to the Second Sea')
		while SeaTravel.isInFlight() do
			task.wait(1)
			SeaTravel.checkStuck(SEA_TWO_PLACE)
		end
		return
	end

	if getCurrentQuest() ~= SEA_TWO_QUEST then
		if getCurrentQuest() ~= '' then invokeWithTimeout(etcRemote, 2, 'CancelQuest', {}) end
		local _, reason = clickNpcDialog('Traveler', 'Accept')
		local hasQuest = waitUntil(function() return getCurrentQuest() == SEA_TWO_QUEST end, SEA_PROGRESS_WAIT)
		self.seaTwoQuestFailures = hasQuest and 0 or (self.seaTwoQuestFailures or 0) + 1
		if not hasQuest and self.seaTwoQuestFailures < SEA_TWO_QUEST_ATTEMPTS then
			Recovery.log('sea 2: Traveler did not give the map quest ' .. tostring(reason or ''))
			return task.wait(1)
		end
	end

	if #findMobs(SEA_TWO_BOSS) == 0 then
		local bossNpc = npcStorage:FindFirstChild(SEA_TWO_BOSS)
		Character.teleportTo(bossNpc and getNpcCFrame(bossNpc) or SEA_TWO_BOSS_CFRAME)
		return task.wait(1)
	end
	self:fightMob(SEA_TWO_BOSS, function() return getMaterialCount('Map') >= 1 end)
end

local function resolveStage(placeId, secondSeaFlag, level, skipLevelFarm)
	if placeId == SEA_TWO_PLACE then
		return (skipLevelFarm or level >= TARGET_LEVEL) and 'farm' or 'level'
	end
	local isSeaTwoUnlocked = secondSeaFlag ~= 'No'
	if placeId ~= SEA_ONE_PLACE then return isSeaTwoUnlocked and 'toSea2' or 'toSea1' end
	if isSeaTwoUnlocked then return 'toSea2' end
	return level >= SEA_TWO_LEVEL and 'unlockSea2' or 'level'
end

function Farm:getStage()
	return resolveStage(PLACE_ID, playerStats.IsSecondSea.Value, getLevel(), bossFarmConfig.SkipLevelFarm == true)
end

local STAGE_FILE = `kl_stage_{player.UserId}.json`

-- The early hop decides from the saved stage, before the level can be read. A "farm" saved while
-- SkipLevelFarm was on kept an account below the target level hopping for bosses after the setting was
-- turned off (it never entered a server far from its spawn, so the stage was never worked out again).
-- So the file says whether the level itself allows the farm; without that only the setting does.
local function saveStage(stage)
	local byLevel = stage == 'farm' and getLevel() >= TARGET_LEVEL
	local saved = readJSONFile(STAGE_FILE)
	if saved.stage ~= stage or saved.byLevel ~= byLevel then
		writeJSONFile(STAGE_FILE, { stage = stage, byLevel = byLevel, at = os.time() })
	end
end

function Farm.isFarmStageSaved()
	local saved = readJSONFile(STAGE_FILE)
	return saved.stage == 'farm' and (saved.byLevel == true or bossFarmConfig.SkipLevelFarm == true)
end

local STAGE_HANDLERS = {
	toSea1 = function() SeaTravel.go(SEA_ONE_PLACE) end,
	toSea2 = function() SeaTravel.go(SEA_TWO_PLACE) end,
	level = function(self) self:farmLevel() end,
	unlockSea2 = function(self) self:unlockSeaTwo() end,
	farm = function(self) self:farmBosses() end,
}

local function isPassiveUnlocked()
	return decodeJSON(playerStats.QuestProgression).IsPassive ~= nil
end

function Farm:unlockPassive()
	local tree = allNpc:FindFirstChild(PASSIVE_TREE_NAME)
	if not tree or isPassiveUnlocked() then return false end
	if os.clock() - (self.lastPassiveUnlockAt or -math.huge) < PASSIVE_UNLOCK_COOLDOWN then return false end
	self.lastPassiveUnlockAt = os.clock()

	setStatus('Unlocking passive')
	Character.teleportTo(getNpcCFrame(tree) * NPC_TALK_OFFSET)
	task.wait(1.5)
	Character.teleportTo(getNpcCFrame(tree) * NPC_TALK_OFFSET)
	invokeWithTimeout(etcRemote, 4, 'Blessing Passive', {})
	task.wait(1.5)
	return true
end

function Farm:step()
	if self.isHopping or getgenv().klPause then return task.wait(1) end
	if self:unlockPassive() then return end

	local previousStage = self.stage
	self.stage = self:getStage()
	if self.stage ~= previousStage then pcall(saveStage, self.stage) end
	UltraOpti.setRenderLoopsPaused(self.stage ~= 'farm')
	Character.setWeapon(getBestSword())
	STAGE_HANDLERS[self.stage](self)
end

local ENTER_RETRY_SECONDS = 4
local ENTER_REPLY_TIMEOUT = 15
local LOADING_GUI_GRACE = 25

local function enterGame()
	local enterStats = { sent = 0, replied = 0 }
	getgenv().klEnterStats = enterStats
	getgenv().klLoadStep = 'enterGame'
	local startedAt = os.clock()
	local lastSignature, isInFlight, lastSentAt = nil, false, -math.huge

	while not (player:GetAttribute('Playing') == true and getReadyCharacter()) do
		local signature = Recovery.getLoadSignature()
		if signature ~= lastSignature then
			lastSignature = signature
			Recovery.log('load: ' .. signature)
		end

		local hasLoadingGui = playerGui:FindFirstChild('LoadingGUI') ~= nil
		local isPlaying = player:GetAttribute('Playing') == true
		local canSend = not isPlaying and not isInFlight and os.clock() - lastSentAt >= ENTER_RETRY_SECONDS
			and (hasLoadingGui or os.clock() - startedAt >= LOADING_GUI_GRACE)
		if canSend then
			isInFlight, lastSentAt = true, os.clock()
			enterStats.sent += 1
			task.spawn(function()
				local sentAt = os.clock()
				local ok, message = pcall(etcRemote.InvokeServer, etcRemote, 'EnterTheGame', {})
				enterStats.replied += 1
				Recovery.log(('EnterTheGame reply after %.1fs%s'):format(os.clock() - sentAt, ok and '' or ': ' .. tostring(message)))
				isInFlight = false
			end)
		elseif isInFlight and os.clock() - lastSentAt > ENTER_REPLY_TIMEOUT then
			Recovery.log('EnterTheGame unanswered for 15s, allowing a retry')
			isInFlight = false
		end
		task.wait(0.25)
	end

	closeGui('LoadingGUI')
	local _, ping = pcall(player.GetNetworkPing, player)
	Recovery.log(('entered game in %.1fs (EnterTheGame sent %d, replied %d, ping %s)'):format(
		os.clock() - startedAt, enterStats.sent, enterStats.replied, type(ping) == 'number' and math.floor(ping * 1000) .. 'ms' or '?'))
end

local function disableAntiAfk()
	if getconnections then
		for _, connection in getconnections(player.Idled) do connection:Disable() end
	end
	if setfflag then
		pcall(setfflag, 'HumanoidParallelRemoveNoPhysics', 'False')
		pcall(setfflag, 'HumanoidParallelRemoveNoPhysicsNoSimulate2', 'False')
	end
end

local EARLY_HOP_TEXT_WAIT = 8

local EARLY_EVENT_WAIT = 2

local function isEventOver(countdownText)
	if countdownText ~= SPAWNED_TEXT then return false end
	local startedAt = os.clock()
	local eventIslands = World.getEventIslands()
	while #eventIslands == 0 and os.clock() - startedAt < EARLY_EVENT_WAIT do
		task.wait(0.2)
		eventIslands = World.getEventIslands()
	end
	if #eventIslands == 0 then return false end
	if World.findSeaMonster(World.isHydraMob) or World.findSeaMonster(World.isSeaKingMob) then return false end
	for _, island in eventIslands do
		if World.getIslandChest(island) == nil or World.isChestCollectable(island) then return false end
	end
	return true
end

local function isFarFromSpawn(countdownText)
	return countdownText ~= SPAWNED_TEXT and parseClock(countdownText) ~= nil and getCountdownState(countdownText) == BOSS_NONE
end

local isStatusHudShown = false

local function showStatusHud()
	if not STATUS_UI or isStatusHudShown then return end
	isStatusHudShown = true
	local hudLabels = StatusHud.build()
	getgenv().updateStatusText = function(text)
		pcall(function() hudLabels.status.Text = text end)
	end
end

local function markArrival()
	if arrivalClock then return end
	arrivalClock = os.clock()
	-- The hub hears at once where the client really is and what the server shows.
	pcall(Hub.arrived, hopTarget)
	local countdownText = replicatedStorage:GetAttribute('SeaMonsterSpawnText')
	local secondsLeft = countdownText == SPAWNED_TEXT and 0 or parseClock(countdownText)
	local isPickedServer = hopTarget.jobId == game.JobId
	Metrics.set('countdown', secondsLeft or -1)
	Metrics.set('targetAtArrival', secondsLeft ~= nil and secondsLeft <= STAY_LIMIT)
	Metrics.set('kind', isPickedServer and (hopTarget.kind or 'local') or 'unplanned')
	if not isPickedServer then return Metrics.enterPhase('enter') end
	Metrics.set('hubEta', hopTarget.eta)
	Metrics.set('failures', hopTarget.failures)
	if type(hopTarget.findSeconds) == 'number' then Metrics.set('findSeconds', math.round(hopTarget.findSeconds * 100) / 100) end
	if type(hopTarget.teleportClock) == 'number' then
		Metrics.set('joinSeconds', math.round((getWallClock() - hopTarget.teleportClock) * 100) / 100)
	end
	if type(hopTarget.hopStartedClock) == 'number' then
		Metrics.set('hopSeconds', math.round((getWallClock() - hopTarget.hopStartedClock) * 100) / 100)
	end
	Metrics.enterPhase('enter')
end

function Farm:tryEarlyHop()
	if PLACE_ID ~= SEA_TWO_PLACE or not Farm.isFarmStageSaved() then return false end
	local startedAt = os.clock()
	repeat task.wait(0.1) until replicatedStorage:GetAttribute('SeaMonsterSpawnText') ~= nil or os.clock() - startedAt >= EARLY_HOP_TEXT_WAIT
	markArrival()
	if isHubTarget then
		Recovery.log(('arrived at hub %s: countdown %s, hub eta %s, %ds after pick'):format(tostring(hopTarget.kind),
			tostring(replicatedStorage:GetAttribute('SeaMonsterSpawnText')), tostring(hopTarget.eta), os.time() - hopTarget.at))
	end

	local isSeaFar = not (bossFarmConfig['Hydra'] or bossFarmConfig['Sea King']) or isFarFromSpawn(replicatedStorage:GetAttribute('SeaMonsterSpawnText'))
		or isEventOver(replicatedStorage:GetAttribute('SeaMonsterSpawnText'))
	local isGhostFar = not bossFarmConfig['Ghost Ship'] or isFarFromSpawn(replicatedStorage:GetAttribute('GhostShipSpawnText'))
	if not (isSeaFar and isGhostFar) then return false end

	pcall(ServerHop.recordSpawn, replicatedStorage:GetAttribute('SeaMonsterSpawnText'))
	Recovery.log('early hop from loading screen: ' .. tostring(replicatedStorage:GetAttribute('SeaMonsterSpawnText')))
	getgenv().klLoaded = true
	getgenv().klLoadStep = 'earlyHop'
	Metrics.set('decision', 'early_hop')
	pcall(showStatusHud)
	self:hopServer()
	return true
end

function Farm:leaveIfNoBoss()
	if self:getStage() ~= 'farm' then return false end

	local startedAt = os.clock()
	repeat task.wait(0.1) until replicatedStorage:GetAttribute('SeaMonsterSpawnText') ~= nil or os.clock() - startedAt >= 8
	markArrival()

	local hydraState, seaKingState, ghostShipState, seaCountdownText = self:getBossStates()
	local hasNoBoss = hydraState == BOSS_NONE and seaKingState == BOSS_NONE and ghostShipState == BOSS_NONE
	local hasCountdown = type(seaCountdownText) == 'string' and seaCountdownText:find(':') ~= nil
	if not (hasNoBoss and hasCountdown) then return false end

	Metrics.set('decision', 'no_target')
	self:hopServer()
	return true
end

local REJOIN_TIMEOUT = 30

function Farm:rejoinServer()
	self.isHopping = true
	setStatus('Rejoining to free memory')
	task.spawn(function()
		local isServerFull = #playerService:GetPlayers() >= playerService.MaxPlayers
		if not isServerFull then
			pcall(teleportService.TeleportToPlaceInstance, teleportService, PLACE_ID, game.JobId, player)
			task.wait(REJOIN_TIMEOUT)
		end
		self:hopServer()
	end)
end

function Farm:startLoops()
	task.spawn(LPH_NO_VIRTUALIZE(function()
		while true do
			task.wait()
			local ok, message = pcall(self.step, self)
			if not ok then
				Recovery.log('step error: ' .. tostring(message))
				task.wait(1)
			end
		end
	end))

	task.spawn(LPH_NO_VIRTUALIZE(function()
		while true do
			task.wait(1)
			pcall(Character.disableCollisions)
			pcall(Character.enableArmament)
			pcall(autoStats)
			pcall(autoDaily)
			pcall(autoAccessory)
			if self.stage == 'farm' and not self.isHopping then pcall(Hub.sync) end
			pcall(removeEatenFruit)
			task.spawn(pcall, autoAlly)
			local isBusy = self.isHopping or self.isFightingBoss or self.isBossEventActive
			if not isBusy and Performance.shouldRejoinForMemory() then self:rejoinServer() end
		end
	end))

	runService.Heartbeat:Connect(LPH_NO_VIRTUALIZE(function()
		Character.anchorInAir()
	end))

	playerService.PlayerAdded:Connect(function(joiningPlayer)
		if table.find(ADMIN_USERNAMES, joiningPlayer.Name) then self:hopServer() end
	end)
end

local GAME_SCRIPT_WAIT = 10

local function loadGameScriptEnv()
	local playerScripts = player:WaitForChild('PlayerScripts', GAME_SCRIPT_WAIT)
	local services = playerScripts and playerScripts:WaitForChild('Services', GAME_SCRIPT_WAIT)
	local servicesScript = services and services:WaitForChild('LocalScript', GAME_SCRIPT_WAIT)
	if not servicesScript then return Recovery.log('game Services script not found, skipping render distance') end
	local ok, env = pcall(getsenv, servicesScript)
	if ok and type(env) == 'table' then gameGlobals = env._G end
	Performance.extendRenderDistance(servicesScript)
end

function Farm:start()
	Performance.applyEarly()
	disableAntiAfk()
	if self:tryEarlyHop() then return end
	enterGame()

	getgenv().klLoadStep = 'playerData'
	playerStats = player:WaitForChild('PlayerStats', math.huge)
	inventory = player:WaitForChild('Inventory', math.huge)
	getgenv().klLoaded = true
	lastMaterials = decodeJSON(playerStats.Material)

	showStatusHud()
	UltraOpti.setEnabled(ULTRA_OPTI)
	task.spawn(pcall, autoAlly)

	local startStage = self:getStage()
	pcall(saveStage, startStage)
	if startStage == 'toSea1' or startStage == 'toSea2' then return STAGE_HANDLERS[startStage]() end

	if self:leaveIfNoBoss() then return end
	task.spawn(loadGameScriptEnv)
	redeemCodes()
	pcall(autoDaily)
	if startStage ~= 'farm' then self:loadGameData() end

	if ULTRA_OPTI then Performance.removeMap(World.isEventIsland) end
	self:startLoops()
end

local farm = Farm.new()
getgenv().klDebug = {
	farm = farm, Combat = Combat, Character = Character, BossCombat = BossCombat, World = World,
	getCharacter = getCharacter, resolveStage = resolveStage, getBestSword = function() return getBestSword() end,
	ownsSword = function(name) return ownsSword(name) end, getSwordList = getSwordList,
	clickNpcDialog = clickNpcDialog, closeNpcDialog = closeNpcDialog, openNpcDialog = openNpcDialog,
	createModuleLoader = createModuleLoader, recentlyBoughtSwords = recentlyBoughtSwords, Recovery = Recovery,
	UltraOpti = UltraOpti, Metrics = Metrics, BossWatch = BossWatch,
}
farm:start()
