local _defaults = {
	["Hop"] = {
		["MinFreeSlots"] = 1,
		-- Original value. The hop scorer only lands on servers where the boss
		-- spawns within this window; raising it to 600 dropped the hit rate
		-- because arrivals were too early for the observed spawn cycle.
		["MaxWaitSeconds"] = 300,
		["Debug"] = false,
	},
	["BossFarm"] = {
		["Hydra"] = true,
		["Sea King"] = true,
		["Ghost Ship"] = false,
	},
	["Webhook"] = {
		["URL"] = "",
		["TrackedItems"] = {"Hydra's Tail", "Sea King's Fin", "Sea's Wraith"}
	},
	["Performance"] = {
		["FpsCap"] = 15,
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

local _cfg = getgenv().Config
if type(_cfg) ~= "table" then _cfg = {} end
getgenv().Config = _cfg
for _key, _value in pairs(_defaults) do
	if _cfg[_key] == nil then _cfg[_key] = _value end
end
_cfg.TradeDeposit = _cfg.TradeDeposit or {
	Enabled = true,
	LoaderUrl = "https://no1roblox.com/kl/shop/kl_trade_deposit_loader.lua",
	PollSec = 90,
	MinKinds = 1,
	OnlyLeader = true,
}

local _currentJob = tostring(game.JobId or "")
if _currentJob == "" then
	_currentJob = "place:" .. tostring(game.PlaceId or 0)
end

-- Press play before anything else can stall. The script body below waits on
-- ReplicatedStorage/Workspace children, and a wait that never resolves used to
-- park the account on the loading screen with nobody calling EnterTheGame.
-- This loop runs first and keeps pressing until Playing flips.
task.spawn(function()
	local players = game:GetService("Players")
	local lp = players.LocalPlayer
	if not lp then return end
	for _ = 1, 60 do
		if lp:GetAttribute("Playing") == true then return end
		pcall(function()
			local rs = game:GetService("ReplicatedStorage")
			local chest = rs:WaitForChild("Chest", 15)
			if not chest then return end
			local remotes = chest:WaitForChild("Remotes", 15)
			if not remotes then return end
			local functions = remotes:WaitForChild("Functions", 15)
			if not functions then return end
			local etc = functions:WaitForChild("EtcFunction", 15)
			if not etc then return end
			etc:InvokeServer("EnterTheGame", {})
		end)
		task.wait(4)
	end
end)

local _running = getgenv().klRunning
if type(_running) == "table" and _running.job == _currentJob then
	local age = os.time() - (tonumber(_running.at) or 0)
	-- Same server, but the previous run never got in game: that run is dead, so
	-- take the lane back instead of returning into a frozen loading screen.
	if age < 180 and getgenv().klLoaded then
		return
	end
	getgenv().klRunning = nil
end
getgenv().klRunning = { job = _currentJob, at = os.time() }

local restockBusySince = 0

local function restockBusy()
	local busy = getgenv().klTradeRunning == true
		or getgenv().klHubDeposit == true
		or getgenv().KLRestockJob ~= nil
	if not busy then
		restockBusySince = 0
		return false
	end
	if restockBusySince == 0 then
		restockBusySince = os.clock()
	end
	-- A deposit that crashed mid-run left these flags on forever and the whole
	-- farm sat in "restock in progress". Ten minutes with no progress means the
	-- trade never happened: clear the lane and farm again.
	if os.clock() - restockBusySince >= 600 then
		getgenv().klTradeRunning = false
		getgenv().klHubDeposit = false
		getgenv().KLRestockJob = nil
		restockBusySince = 0
		warn("[kl] cleared stale trade flags after 600s")
		return false
	end
	return true
end


local LOAD_TIMEOUT = 45
local LOAD_STALL_SECONDS = 30
local LOAD_HARD_LIMIT = 150
local RECOVERY_TELEPORT_WAIT = 40

local Recovery = {}
do
	local activeReason = nil

	function Recovery.isActive()
		return activeReason ~= nil
	end

	function Recovery.run(reason, placeId)
		if activeReason then return false end
		activeReason = reason
		getgenv().klStatusText = 'Recovering: ' .. reason

		local localPlayer = game:GetService('Players').LocalPlayer
		if not localPlayer then return game:Shutdown() end
		local teleportService = game:GetService('TeleportService')
		local startedAt = os.clock()
		while os.clock() - startedAt < RECOVERY_TELEPORT_WAIT do
			pcall(teleportService.Teleport, teleportService, placeId or game.PlaceId, localPlayer)
			task.wait(10)
		end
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
getgenv().request = (request or http_request) or newcclosure(function() end)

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
local SEA_THREE_PLACE = 15759515082
local SPAWN_ATTRIBUTE = 'SeaMonsterSpawnText'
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

local function leaveSeaThree()
	getgenv().klStatusText = 'Leaving Sea 3'
	local functions = replicatedStorage:WaitForChild('Chest'):WaitForChild('Remotes'):WaitForChild('Functions')
	local squid = workspace:WaitForChild('AllNPC'):WaitForChild('The Squid')
	local playerGui = player:WaitForChild('PlayerGui')
	while true do
		if player:GetAttribute('Playing') ~= true then pcall(functions.EtcFunction.InvokeServer, functions.EtcFunction, 'EnterTheGame', {}) end
		local character = player.Character
		local root = character and character.Parent and character.Parent.Name == 'PlayerCharacters' and character:FindFirstChild('HumanoidRootPart')
		if root then
			local loading = playerGui:FindFirstChild('LoadingGUI')
			if loading then loading:Destroy() end
			local talkCFrame = squid:GetPivot() * CFrame.new(0, 0, 4)
			task.spawn(pcall, functions.CheckQuest.InvokeServer, functions.CheckQuest, squid)
			local startedAt = os.clock()
			local gui = nil
			repeat
				root.CFrame = talkCFrame
				task.wait(0.1)
				gui = playerGui:FindFirstChild(squid.Name)
			until gui or os.clock() - startedAt > 3
			local accept = gui and gui:WaitForChild('Dialogue', 2) and gui.Dialogue:FindFirstChild('Accept')
			if accept then
				task.wait(1.5)
				replicatesignal(accept.MouseButton1Click)
				task.wait(30)
			end
		end
		task.wait(2)
	end
end

if PLACE_ID == SEA_THREE_PLACE then
	leaveSeaThree()
elseif PLACE_ID ~= SEA_ONE_PLACE and PLACE_ID ~= SEA_TWO_PLACE then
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
local MAX_BOSS_WAIT = 90
local arrivalClock = nil
local SPAWNED_TEXT = 'UNLEASHED'
local ANCHOR_NAME = 'jacky'
local function getEventClockText()
	return replicatedStorage:GetAttribute(SPAWN_ATTRIBUTE)
end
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
	local visit = {}

	function Metrics.set(key, value)
		visit[key] = value
	end

	function Metrics.get(key)
		return visit[key]
	end

	function Metrics.enterPhase() end

	function Metrics.isHit()
		return visit.bossSeen == true or (visit.chestsSeen or 0) > 0
	end

	function Metrics.flush() end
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

local BossHop = {
	mode = { ['Hydra'] = true, ['Sea King'] = true },
	minFree = 1,
	isHopping = false,
}
do
	local FIRST_SPAWN = 3600
	local PERIOD_AFTER_SEA_KING = 3971
	local PERIOD_AFTER_HYDRA = 4038
	local HYDRA_EVERY = 4
	local SPREAD_PER_CYCLE = 3
	local OLD_SPREAD_PER_CYCLE = 8
	local YOUNG_CYCLES = 6
	local OBSERVED_SPREAD_PER_ROLL = 20
	local MAX_SPREAD = 120
	local MAX_ROLLS = 2
	local ARRIVE_EARLIEST = math.max(30, (tonumber((config.Hop or {}).MaxWaitSeconds) or 180) - 5)
	local ARRIVE_LATEST = -20
	local FREE_SLOT_BONUS = 25
	local FREE_SLOT_BONUS_CAP = 3
	local LIST_POLL_SECONDS = 0.5
	local CANDIDATE_TTL = 10
	local ARRIVE_BEST = 60
	local WAIT_PENALTY = 1
	local LATE_PENALTY = 3
	local UPCOMING_HORIZON = 900
	local DEFAULT_TRAVEL = 12
	local TRAVEL_LEARN_RATE = 0.3
	local LIST_TIMEOUT = 8
	local TELEPORT_FAIL_WAIT = 5
	local TELEPORT_ARRIVE_WAIT = 25
	local FULL_RETRY_SECONDS = 5
	local FLOOD_BACKOFF_SECONDS = 1
	local GONE_RETRY_SECONDS = 600
	local REVISIT_SECONDS = 900
	local SPAWN_KEEP_SECONDS = 6 * 3600
	local RANDOM_HOP_AFTER = 60
	local CLAIM_TTL = 45
	local CLAIM_INTERVAL = 5
	local CLAIM_SETTLE = 0.3
	local SPAWNS_FILE = 'bosshop_spawns.json'
	local CLAIM_PREFIX = 'bosshop_claim_'

	local httpService = game:GetService('HttpService')
	local localPlayer = game.Players.LocalPlayer
	local userId = localPlayer.UserId
	local CLAIM_FILE = CLAIM_PREFIX .. userId .. '.json'
	local VISITED_FILE = 'bosshop_visited_' .. userId .. '.json'
	local TRAVEL_FILE = 'bosshop_travel_' .. userId .. '.json'
	local TARGET_FILE = 'bosshop_target_' .. userId .. '.json'
	local failedUntil = {}
	local isTeleporting, isRandomHopRunning = false, false
	local myTarget, myTargetAt = nil, nil
	local serverList, serverListAt = {}, -math.huge
	local listVersion, listSignature, isPolling, isFetching = 0, nil, false, false

	local function readJSON(path)
		local ok, data = pcall(function() return httpService:JSONDecode(readfile(path)) end)
		return ok and type(data) == 'table' and data or {}
	end

	local function writeJSON(path, data)
		pcall(writefile, path, httpService:JSONEncode(data))
	end

	local function wallClock()
		return DateTime.now().UnixTimestampMillis / 1000
	end

	local LOG_FILE = 'bosshop_log_' .. game.Players.LocalPlayer.UserId .. '.txt'
	local hopStartedAt = nil

	local function setHopStatus(text)
		local update = getgenv().updateStatusText
		if update then pcall(update, text) end
	end

	local isHopLogOn = (config.Hop or {}).Debug == true

	local function logHop(text)
		if not isHopLogOn then return end
		pcall(appendfile, LOG_FILE, ('%s +%.1fs %s\n'):format(os.date('%H:%M:%S'), hopStartedAt and os.clock() - hopStartedAt or 0, text))
	end

	local function parseClock(text)
		local hours, minutes, seconds = tostring(text):match('(%d+):(%d+):(%d+)')
		return hours and tonumber(hours) * 3600 + tonumber(minutes) * 60 + tonumber(seconds)
	end

	local function getSpawnUptime(cycle)
		return FIRST_SPAWN + cycle * PERIOD_AFTER_SEA_KING + math.floor(cycle / HYDRA_EVERY) * (PERIOD_AFTER_HYDRA - PERIOD_AFTER_SEA_KING)
	end

	local function isWanted(isHydra)
		if isHydra == nil then return BossHop.mode['Hydra'] and BossHop.mode['Sea King'] end
		return isHydra and BossHop.mode['Hydra'] or not isHydra and BossHop.mode['Sea King']
	end

	local function getFreeSlots(server)
		return (tonumber(server.MaxPlayers) or 12) - (tonumber(server.PlayerCount) or 0)
	end

	local travelSeconds = tonumber(readJSON(TRAVEL_FILE).seconds) or DEFAULT_TRAVEL

	local function markVisited(jobId, isVisited)
		local visited, now = readJSON(VISITED_FILE), os.time()
		for otherJobId, visitedAt in visited do
			if type(visitedAt) ~= 'number' or now - visitedAt > REVISIT_SECONDS then visited[otherJobId] = nil end
		end
		visited[jobId] = isVisited ~= false and now or nil
		writeJSON(VISITED_FILE, visited)
	end

	local function writeClaim()
		writeJSON(CLAIM_FILE, { user = userId, current = game.JobId, target = myTarget, targetAt = myTargetAt, at = wallClock() })
	end

	local function readOtherClaims()
		local claims, now = {}, wallClock()
		local ok, files = pcall(listfiles, '')
		for _, path in ok and type(files) == 'table' and files or {} do
			local name = tostring(path):match('[^/\\]+$')
			if not name or name:sub(1, #CLAIM_PREFIX) ~= CLAIM_PREFIX or name == CLAIM_FILE then continue end
			local claim = readJSON(name)
			if type(claim.at) == 'number' and now - claim.at <= CLAIM_TTL and claim.user ~= userId then table.insert(claims, claim) end
		end
		return claims
	end

	local function getHeadingCounts()
		local heading = {}
		for _, claim in readOtherClaims() do
			if type(claim.target) == 'string' and claim.target ~= claim.current then
				heading[claim.target] = (heading[claim.target] or 0) + 1
			end
		end
		return heading
	end

	local function setTarget(jobId)
		myTarget, myTargetAt = jobId, jobId and wallClock() or nil
		writeClaim()
	end

	local function claimServer(jobId, freeSlots, otherClaims)
		setTarget(jobId)
		if #otherClaims == 0 then return true end
		task.wait(CLAIM_SETTLE + math.random() * CLAIM_SETTLE)
		local ahead = 0
		for _, claim in readOtherClaims() do
			if claim.target ~= jobId or claim.current == jobId or type(claim.targetAt) ~= 'number' then continue end
			if claim.targetAt < myTargetAt or claim.targetAt == myTargetAt and (tonumber(claim.user) or 0) < userId then ahead += 1 end
		end
		if freeSlots - ahead >= BossHop.minFree then return true end
		setTarget(nil)
		return false
	end

	function BossHop.recordSpawn()
		local secondsLeft = parseClock(replicatedStorage:GetAttribute('SeaMonsterSpawnText'))
		if not secondsLeft then return end
		local spawns, oldest = readJSON(SPAWNS_FILE), os.time() - SPAWN_KEEP_SECONDS
		for jobId, data in spawns do
			if type(data) ~= 'table' or (tonumber(data.at) or 0) < oldest then spawns[jobId] = nil end
		end
		spawns[game.JobId] = { at = os.time() + secondsLeft, hydra = replicatedStorage:GetAttribute('Hydra') == true }
		writeJSON(SPAWNS_FILE, spawns)
	end

	local function tryTeleport(jobId)
		if isTeleporting then return false end
		isTeleporting = true
		local failReason, isStarted = nil, false
		local failConnection = teleportService.TeleportInitFailed:Connect(function(teleportingPlayer, result)
			if teleportingPlayer == localPlayer then failReason = result end
		end)
		local stateConnection = localPlayer.OnTeleport:Connect(function(state)
			if state == Enum.TeleportState.Failed then
				failReason = failReason or Enum.TeleportResult.Failure
			elseif state == Enum.TeleportState.Started or state == Enum.TeleportState.InProgress or state == Enum.TeleportState.WaitingForServer then
				if not isStarted then logHop(('join %s started'):format(jobId:sub(1, 8))) end
				isStarted = true
			end
		end)
		markVisited(jobId)
		writeJSON(TARGET_FILE, { jobId = jobId, at = wallClock() })
		pcall(teleportService.TeleportToPlaceInstance, teleportService, PLACE_ID, jobId, localPlayer)
		local startedAt = os.clock()
		repeat
			task.wait(0.05)
			local elapsed = os.clock() - startedAt
		until failReason or (not isStarted and elapsed >= TELEPORT_FAIL_WAIT) or elapsed >= TELEPORT_ARRIVE_WAIT
		failConnection:Disconnect()
		stateConnection:Disconnect()
		isTeleporting = false
		logHop(('join %s -> %s after %.1fs'):format(jobId:sub(1, 8), failReason and tostring(failReason) or isStarted and 'started' or 'no response', os.clock() - startedAt))
		if not failReason and isStarted then return true end
		-- Full boss servers churn fast (rival hoppers leave after the kill), so retry them within seconds instead of locking them out.
		local isFlooded = failReason == Enum.TeleportResult.Flooded
		local isFull = isFlooded or failReason == Enum.TeleportResult.GameFull
		failedUntil[jobId] = os.time() + (isFull and FULL_RETRY_SECONDS or GONE_RETRY_SECONDS)
		if isFull then markVisited(jobId, false) end
		if isFlooded then task.wait(FLOOD_BACKOFF_SECONDS) end
		setTarget(nil)
		return false
	end

	local function getListSignature(list)
		local count, total = 0, 0
		for _, server in list do
			if type(server) == 'table' then
				count += 1
				total += (tonumber(server.PlayerCount) or 0) * (count % 7 + 1)
			end
		end
		return count .. ':' .. total
	end

	local function fetchServers()
		if isFetching then return false end
		local ok, remote = pcall(function()
			return replicatedStorage.Chest.Assets.Modules.Network.ClientNetwork.GetServerLists
		end)
		if not ok or not remote then return false end
		isFetching = true
		local isDone, isSuccess, list = false, false, nil
		task.spawn(function()
			isSuccess, list = pcall(remote.InvokeServer, remote)
			isDone = true
		end)
		local startedAt = os.clock()
		repeat task.wait() until isDone or os.clock() - startedAt > LIST_TIMEOUT
		isFetching = false
		if not (isDone and isSuccess and type(list) == 'table' and next(list) ~= nil) then return false end
		serverList, serverListAt = list, os.clock()
		local signature = getListSignature(list)
		if signature == listSignature then return false end
		listSignature, listVersion = signature, listVersion + 1
		return true
	end

	-- The server rebuilds this list every 30s; polling catches each rebuild within a second so we race other hoppers on fresh data.
	function BossHop.startPolling()
		if isPolling then return end
		isPolling = true
		task.spawn(function()
			while isPolling do
				fetchServers()
				task.wait(LIST_POLL_SECONDS)
			end
		end)
	end

	function BossHop.getServers()
		if isPolling and next(serverList) ~= nil then return serverList end
		fetchServers()
		return serverList
	end

	function BossHop.getListVersion()
		return listVersion
	end

	local function predictObserved(observed, arrival)
		local spawnAt, isHydra, rolls = tonumber(observed.at), observed.hydra == true, 0
		while spawnAt - arrival < ARRIVE_LATEST and rolls < MAX_ROLLS do
			spawnAt += isHydra and PERIOD_AFTER_HYDRA or PERIOD_AFTER_SEA_KING
			if isHydra then isHydra = false else isHydra = nil end
			rolls += 1
		end
		return spawnAt - arrival, isHydra, rolls * OBSERVED_SPREAD_PER_ROLL
	end

	local function predictModel(createdAt, arrival)
		local arrivalUptime = arrival - createdAt
		for cycle = 0, YOUNG_CYCLES + math.floor((MAX_SPREAD - YOUNG_CYCLES * SPREAD_PER_CYCLE) / OLD_SPREAD_PER_CYCLE) do
			local eta = getSpawnUptime(cycle) - arrivalUptime
			if eta >= ARRIVE_LATEST then
				local spread = math.min(cycle, YOUNG_CYCLES) * SPREAD_PER_CYCLE + math.max(0, cycle - YOUNG_CYCLES) * OLD_SPREAD_PER_CYCLE
				return eta, cycle % HYDRA_EVERY == HYDRA_EVERY - 1, spread
			end
		end
		return nil
	end

	-- Waiting a few seconds in a live server is cheap; landing after the kill wastes a whole hop.
	local function scoreEta(eta, spread)
		if eta >= ARRIVE_BEST then return (eta - ARRIVE_BEST) * WAIT_PENALTY + spread end
		return (ARRIVE_BEST - eta) * LATE_PENALTY + spread
	end

	function BossHop.getCandidates(list)
		local spawns, visited, heading, now = readJSON(SPAWNS_FILE), readJSON(VISITED_FILE), getHeadingCounts(), os.time()
		local arrival = now + travelSeconds
		local ready, upcoming, nextEta = {}, 0, nil
		for _, server in list do
			if type(server) ~= 'table' or server.PlaceId ~= PLACE_ID or type(server.JobId) ~= 'string' or server.JobId == game.JobId then continue end
			if (failedUntil[server.JobId] or 0) > now then continue end
			local freeSlots = getFreeSlots(server) - (heading[server.JobId] or 0)
			if freeSlots < BossHop.minFree then continue end
			if type(visited[server.JobId]) == 'number' and now - visited[server.JobId] < REVISIT_SECONDS then continue end
			local createdAt = tonumber(server.CreatedAt)
			if not createdAt then continue end
			local eta, isHydra, spread
			local observed = spawns[server.JobId]
			if type(observed) == 'table' and tonumber(observed.at) then
				eta, isHydra, spread = predictObserved(observed, arrival)
			else
				eta, isHydra, spread = predictModel(createdAt, arrival)
			end
			if not eta or spread > MAX_SPREAD or not isWanted(isHydra) then continue end
			if eta >= ARRIVE_LATEST + spread and eta <= ARRIVE_EARLIEST - spread then
				local slotBonus = math.min(freeSlots - 1, FREE_SLOT_BONUS_CAP) * FREE_SLOT_BONUS
				table.insert(ready, { jobId = server.JobId, eta = eta, hydra = isHydra, freeSlots = freeSlots, score = scoreEta(eta, spread) - slotBonus })
			elseif eta > ARRIVE_EARLIEST - spread and eta <= UPCOMING_HORIZON then
				upcoming += 1
				nextEta = math.min(nextEta or math.huge, eta - (ARRIVE_EARLIEST - spread))
			end
		end
		table.sort(ready, function(a, b) return a.score < b.score end)
		return ready, upcoming, nextEta
	end

	local function describe(candidate, eta)
		local bossName = candidate.hydra and 'Hydra' or candidate.hydra == false and 'Sea King' or 'Boss'
		if eta > 0 then return ('%s spawns %ds after landing'):format(bossName, eta) end
		return ('%s spawned %ds before landing'):format(bossName, -eta)
	end

	function BossHop.hop()
		if BossHop.isHopping then return end
		BossHop.isHopping = true
		pcall(BossHop.recordSpawn)
		hopStartedAt = os.clock()
		BossHop.startPolling()
		setHopStatus('Hopping Server...')
		task.spawn(function()
			local lastFoundAt, lastSummary, hasFailed = os.clock(), nil, false
			while true do
				local listedAt = os.clock()
				local list = BossHop.getServers()
				local ready, upcoming, nextEta = BossHop.getCandidates(list)
				if #ready > 0 or upcoming > 0 then lastFoundAt = os.clock() end
				local summary = ('list=%d ready=%d upcoming=%d'):format(#list, #ready, upcoming)
				if summary ~= lastSummary then
					lastSummary = summary
					logHop(summary)
				end
				local otherClaims = #ready > 0 and readOtherClaims() or {}
				-- A failed join falls straight through to the next candidate; the list is only rebuilt once it is older than a poll cycle.
				local isStale = false
				for index, candidate in ready do
					if os.clock() - listedAt > CANDIDATE_TTL then isStale = true break end
					local eta = math.floor(candidate.eta - (os.clock() - listedAt))
					if eta < ARRIVE_LATEST or (failedUntil[candidate.jobId] or 0) > os.time() then continue end
					if not claimServer(candidate.jobId, candidate.freeSlots, otherClaims) then continue end
					setHopStatus(('Joining %d/%d: %s'):format(index, #ready, describe(candidate, eta)))
					logHop(('try %s eta=%d free=%d'):format(candidate.jobId:sub(1, 8), eta, candidate.freeSlots))
					if not tryTeleport(candidate.jobId) then hasFailed = true end
				end
				if #ready == 0 then
					setHopStatus(upcoming > 0 and ('%d boss servers coming up, next in %ds'):format(upcoming, math.floor(nextEta)) or 'Waiting for a boss server...')
				end
				-- Once a join has failed the hop never idles: with no boss server left to try, any server is joined.
				if hasFailed and not isStale then
					setHopStatus('Join failed, joining any server...')
					BossHop.joinAny()
				end
				if os.clock() - lastFoundAt > RANDOM_HOP_AFTER then
					BossHop.hop2()
					return
				end
				task.wait(nextEta and #ready == 0 and math.clamp(nextEta, 0.1, LIST_POLL_SECONDS) or LIST_POLL_SECONDS)
			end
		end)
	end

	-- One pass over every joinable server, emptiest first; a failed join goes straight on to the next one.
	function BossHop.joinAny()
		local heading, otherClaims, servers = getHeadingCounts(), readOtherClaims(), {}
		for _, server in BossHop.getServers() do
			if type(server) ~= 'table' or server.PlaceId ~= PLACE_ID or server.JobId == game.JobId then continue end
			if (failedUntil[server.JobId] or 0) > os.time() then continue end
			local freeSlots = getFreeSlots(server) - (heading[server.JobId] or 0)
			if freeSlots >= BossHop.minFree then table.insert(servers, { jobId = server.JobId, freeSlots = freeSlots }) end
		end
		-- Emptier servers are least likely to fill up while we are in flight.
		table.sort(servers, function(a, b) return a.freeSlots > b.freeSlots end)
		for _, server in servers do
			if claimServer(server.jobId, server.freeSlots, otherClaims) then tryTeleport(server.jobId) end
		end
	end

	function BossHop.hop2()
		if isRandomHopRunning then return end
		isRandomHopRunning = true
		setHopStatus('No boss server found, random hop...')
		BossHop.startPolling()
		task.spawn(function()
			while true do
				BossHop.joinAny()
				task.wait(LIST_POLL_SECONDS)
			end
		end)
	end

	do
		local target = readJSON(TARGET_FILE)
		local travel = target.jobId == game.JobId and type(target.at) == 'number' and wallClock() - target.at
		if travel and travel >= 3 and travel <= 60 then
			travelSeconds += (travel - travelSeconds) * TRAVEL_LEARN_RATE
			writeJSON(TRAVEL_FILE, { seconds = math.round(travelSeconds * 10) / 10 })
		end
		task.spawn(function()
			local startedAt = os.clock()
			repeat task.wait(0.2) until replicatedStorage:GetAttribute('SeaMonsterSpawnText') or os.clock() - startedAt > 20
			logHop(('arrived %s travel=%s countdown=%s hydra=%s'):format(game.JobId:sub(1, 8), travel and ('%.1fs'):format(travel) or '?', tostring(replicatedStorage:GetAttribute('SeaMonsterSpawnText')), tostring(replicatedStorage:GetAttribute('Hydra'))))
		end)
		markVisited(game.JobId)
		writeClaim()
		task.spawn(fetchServers)
		task.spawn(function()
			while true do
				task.wait(CLAIM_INTERVAL)
				writeClaim()
			end
		end)
		task.spawn(function()
			local startedAt = os.clock()
			repeat task.wait(0.5) until replicatedStorage:GetAttribute('SeaMonsterSpawnText') or os.clock() - startedAt > 20
			pcall(BossHop.recordSpawn)
		end)
	end
end
BossHop.mode = bossFarmConfig
BossHop.minFree = math.max(1, tonumber((config.Hop or {}).MinFreeSlots) or 1)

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
	local SWORD_FIRST = { 'Sword', 'Combat' }
	local FIST_FIRST = { 'Combat', 'Sword' }
	local fallbackToolTips = SWORD_FIRST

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
		-- The game anchors the root on sea arrival; an anchored root stops replicating our teleports, so hits never land.
		if root.Anchored then root.Anchored = false end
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

	function Character.setWeapon(weaponName, preferFist)
		desiredWeapon = not preferFist and weaponName or nil
		fallbackToolTips = preferFist and FIST_FIRST or SWORD_FIRST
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
		if heldTool and heldTool.ToolTip == fallbackToolTips[1] then return end
		for _, toolTip in fallbackToolTips do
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
		if Combat.preferFist and #fallbackWeapons > 0 then return fallbackWeapons end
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

	function Combat.isSwordUsable(swordName)
		local stat = playerStats and playerStats:FindFirstChild(WEAPON_STATS.Sword)
		local swordStat = stat and stat.Value or 0
		local tool = player.Backpack:FindFirstChild(swordName) or (player.Character and player.Character:FindFirstChild(swordName))
		if not tool or tool.ToolTip ~= PRIMARY_TOOL_TIP then return true end
		local skills = getSkillIds(tool)
		if #skills == 0 then return true end
		for _, skill in skills do
			if skill.require <= swordStat then return true end
		end
		return false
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
	local MEMORY_MIN_GROWTH_MB = 1000
	local sessionStartedAt = os.clock()
	local baselineMemoryMb = nil

	function Performance.shouldRejoinForMemory()
		local memoryMb = statsService:GetTotalMemoryUsageMb()
		baselineMemoryMb = baselineMemoryMb or memoryMb
		if os.clock() - sessionStartedAt < MEMORY_MIN_UPTIME then return false end
		if memoryMb <= MEMORY_LIMIT_MB then return false end
		-- The client process survives teleports, so only rejoin when this session itself leaked memory.
		if memoryMb - baselineMemoryMb < MEMORY_MIN_GROWTH_MB then return false end
		local lastRejoinAt = tonumber(readJSONFile(MEMORY_REJOIN_FILE).at) or 0
		if os.time() - lastRejoinAt < MEMORY_REJOIN_COOLDOWN then return false end
		writeJSONFile(MEMORY_REJOIN_FILE, { at = os.time(), memoryMb = math.floor(memoryMb) })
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

	local SEA_KING_MOB_NAMES = { SeaKing = true, ['Sea King'] = true, ['Skull King'] = true, SeaDragon = true }

	function World.isSeaKingMob(mob)
		return SEA_KING_MOB_NAMES[mob.Name] == true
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

local HOP_STUCK_SECONDS = 150
local TARGET_STAY_LIMIT = tonumber((config.Hop or {}).MaxWaitSeconds) or 180

function Farm:hopServer()
	if restockBusy() then
		setStatus('Restock in progress; holding hop')
		return task.wait(1)
	end
	self.isHopping = true
	if BossHop.isHopping then return end
	UltraOpti.setIdle(false)
	Metrics.flush('other')
	setStatus('Hopping Server...')
	BossHop.hop()
	task.delay(HOP_STUCK_SECONDS, function()
		if Recovery.isActive() then return end
		Recovery.run(('still in the same server %ds after the hop started'):format(HOP_STUCK_SECONDS), PLACE_ID)
	end)
end

function Farm:leaveServer()
	if restockBusy() then return task.wait(1) end
	if self.isHopping then return task.wait(1) end
	self.isHopping = true
	local sideTasks = readJSONFile('kl_side_tasks.json')
	if os.time() - (tonumber(sideTasks.at) or 0) >= 1800 then
		writeJSONFile('kl_side_tasks.json', { at = os.time() })
		pcall(self.rollPassives, self)
		pcall(self.rollFishRace, self)
	end
	pcall(self.collectFruits, self)
	self:hopServer()
end

local BOSS_NONE, BOSS_SOON, BOSS_LIVE = 'none', 'soon', 'live'
local ISLAND_SPAWN_GRACE = 25

local STAY_LIMIT = TARGET_STAY_LIMIT

local function getCountdownState(countdownText)
	local secondsLeft = parseClock(countdownText)
	return secondsLeft ~= nil and secondsLeft <= STAY_LIMIT and BOSS_SOON or BOSS_NONE
end

function Farm:getBossStates()
	local seaCountdownText = replicatedStorage:GetAttribute(SPAWN_ATTRIBUTE)
	local ghostCountdownText = replicatedStorage:GetAttribute('GhostShipSpawnText')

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
	-- Player-summoned bosses (Skull King) ignore the event countdown, so a live one always counts.
	if bossFarmConfig['Hydra'] and World.findSeaMonster(World.isHydraMob) then hydraState = BOSS_LIVE end
	if bossFarmConfig['Sea King'] and World.findSeaMonster(World.isSeaKingMob) then seaKingState = BOSS_LIVE end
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
			if restockBusy() then break end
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
	if restockBusy() then return end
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
	if restockBusy() then return end
	local _, seaKingState = self:getBossStates()
	if seaKingState == BOSS_NONE then return end

	setStatus('Attacking Sea King')
	if visitEventIslands(World.isSeaKingIsland, getSeaKingStandCFrame) and not World.findSeaMonster(World.isSeaKingMob) then return end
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
	if restockBusy() then return end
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
	if restockBusy() then return end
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
		table.insert(connections, replicatedStorage:GetAttributeChangedSignal(SPAWN_ATTRIBUTE):Connect(function()
			if replicatedStorage:GetAttribute(SPAWN_ATTRIBUTE) == SPAWNED_TEXT then markChanged() end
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
	if restockBusy() then return end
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
	BossHop.startPolling()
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
local PASSIVE_STAND_OFFSETS = { Vector3.new(0, 0, 5), Vector3.new(5, 0, 0), Vector3.new(0, 0, -5), Vector3.new(-5, 0, 0) }
local PASSIVE_SETTLE_SECONDS = 2
local PASSIVE_STEP_WAIT = 1.5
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
	if restockBusy() then return end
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
			break
		end
		local startedAt = os.clock()
		repeat task.wait(0.2) until RaceRoll.text() ~= before or os.clock() - startedAt > RaceRoll.changeTimeout
		if RaceRoll.text() == before then break end
	end
	local after = RaceRoll.current()
	getgenv().klRaceDone = after == RaceRoll.wanted
end

function Farm:rollPassives()
	if restockBusy() then return end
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
	local isAccountTooYoung = false
	for _, code in config.RedeemCodes or {} do
		if isAccountTooYoung then break end
		if usedCodes[code] or triedCodes[code] then continue end
		setStatus('Redeeming ' .. code)
		for _ = 1, REDEEM_ATTEMPTS do
			local message = invokeRedeem(code)
			-- Age-gated rejections are temporary; retry on a later session instead of marking the code as tried.
			if type(message) == 'string' and message:find('Account age') then
				isAccountTooYoung = true
				break
			end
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
	until getgenv().klPause or restockBusy() or shouldStop()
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
	end

	if progression.Value == 'No' and getMaterialCount('Map') >= 1 then
		local _, reason = clickNpcDialog('Traveler', 'Accept')
		if not waitUntil(function() return progression.Value ~= 'No' or getMaterialCount('Map') == 0 end, SEA_PROGRESS_WAIT) then
			return task.wait(1)
		end
	end

	if progression.Value ~= 'No' then
		SeaTravel.arm()
		local _, reason = clickNpcDialog('Elite Pirate', 'Accept')
		waitUntil(function() return SeaTravel.isInFlight() or playerStats.IsSecondSea.Value ~= 'No' end, ELITE_PIRATE_TELEPORT_WAIT)
		if not SeaTravel.isInFlight() then return end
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

local function resolveStage(placeId, secondSeaFlag, level)
	if placeId == SEA_TWO_PLACE then return level >= TARGET_LEVEL and 'farm' or 'level' end
	local isSeaTwoUnlocked = secondSeaFlag ~= 'No'
	if placeId ~= SEA_ONE_PLACE then return isSeaTwoUnlocked and 'toSea2' or 'toSea1' end
	if isSeaTwoUnlocked then return 'toSea2' end
	return level >= SEA_TWO_LEVEL and 'unlockSea2' or 'level'
end

function Farm:getStage()
	return resolveStage(PLACE_ID, playerStats.IsSecondSea.Value, getLevel())
end

local STAGE_FILE = `kl_stage_{player.UserId}.json`

local function saveStage(stage)
	local saved = readJSONFile(STAGE_FILE)
	if saved.stage ~= stage or saved.place ~= PLACE_ID then
		writeJSONFile(STAGE_FILE, { stage = stage, place = PLACE_ID, at = os.time() })
	end
end

function Farm.isFarmStageSaved()
	local saved = readJSONFile(STAGE_FILE)
	return saved.stage == 'farm' and saved.place == PLACE_ID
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
	-- The tree's dialogue is client-side and only sends this remote; the server accepts it once we have settled beside the tree.
	for _, offset in PASSIVE_STAND_OFFSETS do
		if isPassiveUnlocked() or not tree.Parent then break end
		local standCFrame = CFrame.new(getNpcCFrame(tree).Position + offset)
		holdAt(standCFrame, PASSIVE_SETTLE_SECONDS)
		invokeWithTimeout(etcRemote, 4, 'Blessing Passive', {})
		waitUntil(isPassiveUnlocked, PASSIVE_STEP_WAIT)
	end
	return true
end

function Farm:step()
	if self.isHopping or getgenv().klPause then return task.wait(1) end
	if restockBusy() then
		setStatus('Restock in progress')
		return task.wait(1)
	end
	if self:unlockPassive() then return end

	local previousStage = self.stage
	self.stage = self:getStage()
	if self.stage ~= previousStage then pcall(saveStage, self.stage) end
	UltraOpti.setRenderLoopsPaused(self.stage ~= 'farm')
	local bestSword = getBestSword()
	Combat.preferFist = bestSword == nil or not Combat.isSwordUsable(bestSword)
	Character.setWeapon(bestSword, Combat.preferFist)
	STAGE_HANDLERS[self.stage](self)
end

local ENTER_RETRY_SECONDS = 4
local ENTER_REPLY_TIMEOUT = 15
local LOADING_GUI_GRACE = 25
-- A server that never flips Playing leaves this loop retrying forever and the
-- client sits on the loading screen until FarmSync rejoins by hand.
local ENTER_MAX_SECONDS = 240

local function enterGame()
	local enterStats = { sent = 0, replied = 0 }
	getgenv().klEnterStats = enterStats
	getgenv().klLoadStep = 'enterGame'
	local startedAt = os.clock()
	local isInFlight, lastSentAt = false, -math.huge

	while not (player:GetAttribute('Playing') == true and getReadyCharacter()) do
		if os.clock() - startedAt >= ENTER_MAX_SECONDS then
			warn(('[farm] enterGame stuck %ds; forcing recovery'):format(ENTER_MAX_SECONDS))
			pcall(function()
				Recovery.run(('enterGame stuck %ds'):format(ENTER_MAX_SECONDS), PLACE_ID)
			end)
			startedAt = os.clock()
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
				isInFlight = false
			end)
		elseif isInFlight and os.clock() - lastSentAt > ENTER_REPLY_TIMEOUT then
			isInFlight = false
		end
		task.wait(0.25)
	end

	closeGui('LoadingGUI')
	local _, ping = pcall(player.GetNetworkPing, player)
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
end

function Farm:tryEarlyHop()
	if PLACE_ID ~= SEA_TWO_PLACE or not Farm.isFarmStageSaved() then return false end
	local startedAt = os.clock()
	repeat task.wait(0.1) until getEventClockText() ~= nil or os.clock() - startedAt >= EARLY_HOP_TEXT_WAIT
	markArrival()
	local clockText = getEventClockText()

	local hasLiveSeaBoss = bossFarmConfig['Sea King'] and World.findSeaMonster(World.isSeaKingMob) ~= nil
		or bossFarmConfig['Hydra'] and World.findSeaMonster(World.isHydraMob) ~= nil
	local isSeaFar = not hasLiveSeaBoss and (not (bossFarmConfig['Hydra'] or bossFarmConfig['Sea King']) or isFarFromSpawn(clockText) or isEventOver(clockText))
	local isGhostFar = not bossFarmConfig['Ghost Ship'] or isFarFromSpawn(replicatedStorage:GetAttribute('GhostShipSpawnText'))
	if not (isSeaFar and isGhostFar) then return false end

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
	repeat task.wait(0.1) until getEventClockText() ~= nil or os.clock() - startedAt >= 8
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
	self.areLoopsRunning = true
	task.spawn(LPH_NO_VIRTUALIZE(function()
		while true do
			task.wait()
			local ok, message = pcall(self.step, self)
			if not ok then
				getgenv().klLastError = tostring(message)
				pcall(appendfile, `kl_errors_{player.UserId}.txt`, `{os.date('%H:%M:%S')} [{tostring(self.stage)}] {tostring(message)}\n`)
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
	if not servicesScript then return  end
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

local function loadRemoteScript(url, label)
	task.spawn(function()
		local ok, err = pcall(function()
			local body = game:HttpGet(url .. (url:find('?', 1, true) and '&' or '?') .. 't=' .. tostring(os.time()))
			local loader = loadstring or load
			local chunk, cerr = loader(body)
			if not chunk then error(tostring(cerr)) end
			chunk()
		end)
		if not ok then warn('[kl] ' .. tostring(label) .. ' failed: ' .. tostring(err)) end
	end)
end
if type(Recovery.log) ~= 'function' then
	Recovery.log = function(msg) warn('[kl] ' .. tostring(msg)) end
end

local DEPOSIT_SKIP = {
	candy = true,
	["fate book"] = true,
	["fortune tales"] = true,
	["gold key"] = true,
	["silver key"] = true,
	["copper key"] = true,
	map = true,
	none = true,
}

local function depositTradableStats()
	local stats = player:FindFirstChild("PlayerStats")
	local material = stats and stats:FindFirstChild("Material")
	if not material or type(material.Value) ~= "string" then
		return 0, 0, 0
	end
	local ok, decoded = pcall(httpService.JSONDecode, httpService, material.Value)
	if not ok or type(decoded) ~= "table" then
		return 0, 0, 0
	end
	local kinds, total, fin = 0, 0, 0
	for key, value in pairs(decoded) do
		if type(key) == "string" and not tonumber(key) then
			local lower = string.lower(key)
			if not DEPOSIT_SKIP[lower] and not lower:find("katana", 1, true) then
				local n = math.floor(tonumber(value) or 0)
				if n > 0 then
					kinds += 1
					total += n
				end
			end
			if lower == "sea king's fin" then
				fin = math.floor(tonumber(value) or 0)
			end
		end
	end
	return kinds, total, fin
end

local function countTradableKinds()
	return depositTradableStats()
end

local depositCoordCache = nil
local function depositCoordBase()
	if depositCoordCache then return depositCoordCache end
	if type(getgenv().KL2S_COORD) == "string" and getgenv().KL2S_COORD:match("^https?://") then
		depositCoordCache = getgenv().KL2S_COORD:gsub("/+$", "")
		return depositCoordCache
	end
	local ok, text = pcall(function()
		return game:HttpGet("https://no1roblox.com/kl/shop/kl2s_url.txt?t=" .. tostring(os.time()))
	end)
	if ok and type(text) == "string" then
		local trimmed = text:gsub("%s+", "")
		if trimmed:match("^https?://") then
			depositCoordCache = trimmed:gsub("/+$", "")
			return depositCoordCache
		end
	end
	return nil
end

local function depositCoordRequest(method, path, body)
	local reqFn = request or getgenv().request
	if type(reqFn) ~= "function" then return nil end
	local base = depositCoordBase()
	if not base then return nil end
	local ok, res = pcall(function()
		return reqFn({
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

local function depositHarvestPing()
	local kinds, total, fin = depositTradableStats()
	depositCoordRequest("POST", "/harvest/ping", ("%s|%d|%d|%d"):format(player.Name, kinds, total, fin))
	return kinds
end

local function isDepositLeader()
	local raw = depositCoordRequest("GET", "/harvest")
	if type(raw) ~= "string" or raw == "" then
		return false
	end
	local active = raw:match("^([^|]+)|")
	return type(active) == "string" and string.lower(active) == string.lower(player.Name)
end

local function startTradeFarmLoader()
	local tf = getgenv().Config and getgenv().Config.TradeFarm
	if type(tf) ~= "table" or tf.Enabled ~= true then
		return
	end
	task.spawn(function()
		task.wait(25)
		if getgenv().klTradeRunning then
			return
		end
		local coord = tostring(tf.CoordUrl or "https://no1roblox.com/kl/shop/kl_trade_coord.lua")
		pcall(function()
			if not getgenv().KpTradeCoord then
				loadstring(game:HttpGet(coord .. "?t=" .. tostring(os.time())))()
			end
		end)
		loadRemoteScript(tostring(tf.LoaderUrl or "https://no1roblox.com/kl/shop/kl_trade_auto_loader.lua"), "TradeFarm")
	end)
end

local depositLoaderBusy = false

local function startTradeDepositWatcher()
	local kl2s = getgenv().Config and getgenv().Config.KL2S
	if type(kl2s) == "table" and kl2s.Enabled == true then
		return
	end
	local td = getgenv().Config and getgenv().Config.TradeDeposit
	if type(td) ~= "table" or td.Enabled ~= true then
		return
	end
	local poll = math.max(45, tonumber(td.PollSec) or 90)
	local minKinds = math.max(1, tonumber(td.MinKinds) or 1)
	local onlyLeader = td.OnlyLeader ~= false
	local loader = tostring(td.LoaderUrl or "https://no1roblox.com/kl/shop/kl_trade_deposit_loader.lua")
	task.spawn(function()
		task.wait(45)
		while true do
			task.wait(poll)
			if depositLoaderBusy or getgenv().klTradeRunning or getgenv().klHubDeposit or getgenv().KLRestockJob then
				continue
			end
			local farmSelf = getgenv().klDebug and getgenv().klDebug.farm
			if farmSelf and farmSelf.stage and farmSelf.stage ~= "farm" then
				continue
			end
			if farmSelf and (farmSelf.isHopping or farmSelf.isFightingBoss or farmSelf.isBossEventActive) then
				continue
			end
			if onlyLeader and depositCoordBase() then
				depositHarvestPing()
				local leaderOk = isDepositLeader()
				if not leaderOk then
					local kindsNow, totalNow = depositTradableStats()
					if kindsNow < 1 then
						continue
					end
					-- Coord returns empty until first ping window; don't starve deposit forever.
					local raw = depositCoordRequest("GET", "/harvest")
					if type(raw) == "string" and raw ~= "" and raw:find("|") then
						continue
					end
					if totalNow < minKinds then
						continue
					end
					Recovery.log("trade deposit: no harvest leader yet, kinds=" .. tostring(kindsNow))
				end
			end
			local kindsNow = depositTradableStats()
			if kindsNow < minKinds then
				continue
			end
			depositLoaderBusy = true
			getgenv().klHubDeposit = true
			Recovery.log("trade deposit: pausing hop, loading deposit")
			loadRemoteScript(loader, "TradeDeposit")
			repeat
				task.wait(5)
			until not getgenv().klTradeRunning
			depositLoaderBusy = false
			getgenv().klHubDeposit = false
		end
	end)
end

local function startHarvestPingLoop()
	local td = getgenv().Config and getgenv().Config.TradeDeposit
	if type(td) ~= "table" or td.Enabled ~= true then
		return
	end
	local sec = math.max(40, tonumber(td.PingSec) or 55)
	task.spawn(function()
		task.wait(20)
		while true do
			local kinds = depositHarvestPing()
			if kinds and kinds > 0 then
				local raw = depositCoordRequest("GET", "/harvest")
				if type(raw) == "string" and raw ~= "" then
					getgenv().klHarvestSlot = raw
				end
			end
			task.wait(sec)
		end
	end)
end

-- Restock agent: the farm script owns the material-deposit loop so an account
-- only has to load this file. The entry wrapper spawns it too; the JobId guard
-- below keeps a teleport from starting a second agent.
local function startRestockAgent()
	local target = "redjw1111"
	local cfg = getgenv().Config
	if type(cfg) == "table" and type(cfg.KL2S) == "table" and cfg.KL2S.Target then
		target = tostring(cfg.KL2S.Target)
	end
	local players = game:GetService("Players")
	local lp = players.LocalPlayer
	if not lp then
		lp = players.PlayerAdded:Wait()
	end
	if lp and string.lower(lp.Name) == string.lower(target) then
		return
	end
	local job = tostring(game.JobId or "")
	local flag = getgenv().klRestockAgent
	if type(flag) == "table" and flag.job == job then
		return
	end
	getgenv().klRestockAgent = { job = job, at = os.time() }
	task.spawn(function()
		task.wait(8)
		loadRemoteScript("https://no1roblox.com/kl/shop/kl_farm_restock.lua", "FarmRestock")
	end)
end

-- Every side-loader is optional: a broken one must never stop the farm loop.
local function safeStart(label, fn)
	if type(fn) ~= "function" then
		warn("[kl] " .. label .. " missing, skipped")
		return false
	end
	local ok, err = pcall(fn)
	if not ok then
		warn("[kl] " .. label .. " failed: " .. tostring(err))
	end
	return ok
end

safeStart("restock", startRestockAgent)
safeStart("tradeFarm", startTradeFarmLoader)
safeStart("harvestPing", startHarvestPingLoop)
safeStart("tradeDeposit", startTradeDepositWatcher)
-- Inventory reports come from the site tracker (kl_track_site.lua) on the farm
-- config; this build carries no second reporter and no KL2S bridge.

-- One-shot marker: proves on the site that this account reached the farm loop.
task.spawn(function()
	pcall(function()
		local hs = game:GetService("HttpService")
		local who = player and player.Name or "?"
		local body = hs:JSONEncode({
			player = who,
			event = "farm_started",
			role = "farm",
			job_id = tostring(game.JobId or ""),
			job = tostring(game.JobId or ""),
			place_id = game.PlaceId,
		})
		local req = request or http_request or (syn and syn.request) or (http and http.request)
		if type(req) == "function" then
			req({
				Url = "https://no1roblox.com/kl/api/trade-farm/event",
				Method = "POST",
				Headers = { ["Content-Type"] = "application/json" },
				Body = body,
			})
		else
			hs:PostAsync("https://no1roblox.com/kl/api/trade-farm/event", body, Enum.HttpContentType.ApplicationJson)
		end
	end)
end)

-- Stage heartbeat: online-but-idle and hunting look identical from outside.
-- One small row a minute per account lands in trade_farm_events as farm_stage.
task.spawn(function()
	task.wait(45)
	local hs = game:GetService("HttpService")
	local req = request or http_request or (syn and syn.request) or (http and http.request)
	while true do
		pcall(function()
			local f = getgenv().klDebug and getgenv().klDebug.farm
			local hydra, seaking, ghost, clockText = "?", "?", "?", ""
			if f and type(f.getBossStates) == "function" then
				pcall(function()
					hydra, seaking, ghost, clockText = f:getBossStates()
				end)
			end
			local swordName, fpsCap = "?", "?"
			pcall(function()
				local s = getBestSword()
				swordName = tostring(s or "none")
			end)
			pcall(function()
				fpsCap = tostring((config.Performance or {}).FpsCap)
			end)
			local bossHp, bossMax, fighting = -1, -1, false
			pcall(function()
				fighting = f and f.isFightingBoss == true
				local mob = World.findSeaMonster(World.isSeaKingMob)
				local hum = mob and mob:FindFirstChildOfClass("Humanoid")
				if hum then
					bossHp = math.floor(hum.Health)
					bossMax = math.floor(hum.MaxHealth)
				end
			end)
			local body = hs:JSONEncode({
				player = player and player.Name or "?",
				event = "farm_stage",
				role = "farm",
				job_id = tostring(game.JobId or ""),
				stage = tostring(f and f.stage or ""),
				step = tostring(getgenv().klLoadStep or ""),
				hop = tostring(f and f.isHopping or false),
				busy = tostring(restockBusy()),
				trade = tostring(getgenv().klTradeRunning == true),
				restock = tostring(getgenv().KLRestockJob ~= nil),
				level = tostring(player and player.Character and player.Character:FindFirstChild("Humanoid") and player.Character.Humanoid.Health or 0),
				clock = tostring(clockText),
				hydra = tostring(hydra),
				seaking = tostring(seaking),
				ghost = tostring(ghost),
				err = tostring(getgenv().klLastError or ""),
				bossHp = bossHp,
				bossMax = bossMax,
				fighting = tostring(fighting),
				sword = tostring(swordName),
				fpscap = tostring(fpsCap),
				chest = tostring((function()
					local ok, has = pcall(hasAnyEventChest)
					return ok and has or "?"
				end)()),
			})
			if type(req) == "function" then
				req({
					Url = "https://no1roblox.com/kl/api/trade-farm/event",
					Method = "POST",
					Headers = { ["Content-Type"] = "application/json" },
					Body = body,
				})
			else
				hs:PostAsync("https://no1roblox.com/kl/api/trade-farm/event", body, Enum.HttpContentType.ApplicationJson)
			end
		end)
		task.wait(60)
	end
end)

-- Tracker fallback: the farm config runs a separate tracker script, but one
-- failed fetch there leaves the account invisible to the dashboard. If no
-- tracker ever started in this session, start it from here.
task.spawn(function()
	task.wait(20)
	if (tonumber(getgenv().KL_TRACK_AT) or 0) > 0 then
		return
	end
	local url = "https://no1roblox.com/kl/shop/kl_track_site.lua"
	for attempt = 1, 5 do
		local ok, body = pcall(function()
			return game:HttpGet(url .. "?t=" .. tostring(os.time()))
		end)
		if ok and type(body) == "string" and #body > 500 then
			local chunk = (loadstring or load)(body)
			if chunk then
				pcall(chunk)
				warn("[kl] tracker started from farm fallback")
			end
			return
		end
		task.wait(attempt * 3)
	end
end)

farm:start()
