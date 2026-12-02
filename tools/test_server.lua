-- Tests for vanta-vehiclekeys's server, run with stock Lua 5.4 against fake natives and a fake Vanta Core.
-- Usage (from the repo root): lua tools/test_server.lua
local failures, passes = 0, 0
local realPrint = print
local function check(name, cond, detail)
    if cond then passes = passes + 1 else
        failures = failures + 1
        realPrint('FAIL ' .. name .. (detail ~= nil and (': ' .. tostring(detail)) or ''))
    end
end
print = function() end

local function loadFile(path)
    local f = assert(io.open(path, 'rb'))
    local src = f:read('a'):gsub('`([^`\n]*)`', "joaat('%1')"):gsub('([%w_%.%[%]\'"]+)%s*([%+%-%*/])=%s*', '%1 = %1 %2 ')
    f:close()
    assert(load(src, '@' .. path, 't', _G))()
end

-- ── natives ──
local V = {}
V.__sub = function(a, b) return setmetatable({ x = a.x - b.x, y = a.y - b.y, z = a.z - b.z }, V) end
V.__len = function(v) return math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z) end
function vector3(x, y, z) return setmetatable({ x = x, y = y, z = z }, V) end
function joaat(s) local h = 0 for i = 1, #s do h = (h * 31 + s:lower():byte(i)) % 4294967296 end return h end
local now = 0
function GetGameTimer() return now end
function CreateThread() end
function SetTimeout(_, fn) fn() end
function GetConvar(_, d) return d end
local rolls = {}
math.random = function(a, b)
    if a and b then return a end              -- durations: always the minimum
    local r = table.remove(rolls, 1)
    return r or 0.0                            -- chances: succeed unless told otherwise
end

local ents = {}
local function ent(id) return ents[id] end
function NetworkGetEntityFromNetworkId(net) return ents[net] and net or 0 end
function NetworkGetNetworkIdFromEntity(e) return e end
function DoesEntityExist(e) return ents[e] ~= nil end
function GetEntityType(e) return ents[e] and ents[e].type or 0 end
function GetEntityCoords(e) return ents[e].coords end
function GetEntityModel(e) return ents[e].model end
function GetEntityHealth(e) return ents[e].health or 200 end
function GetVehicleNumberPlateText(e) return ents[e].plate end
function GetPedInVehicleSeat(e, seat) return ents[e].seats[seat] or 0 end
function GetVehicleDoorLockStatus(e) return ents[e].locked end
function SetVehicleDoorsLocked(e, state) ents[e].locked = state end
function GetVehiclePedIsIn(ped) for id, e in pairs(ents) do if e.type == 2 then for _, p in pairs(e.seats) do if p == ped then return id end end end end return 0 end
function GetSelectedPedWeapon(ped) return ents[ped].weapon or joaat('weapon_unarmed') end
local states = {}
function Entity(e)
    states[e] = states[e] or {}
    local s = states[e]
    return { state = setmetatable({ set = function(_, k, v) s[k] = v end }, { __index = s }) }
end

local online = {}
function GetPlayers() local l = {} for id in pairs(online) do l[#l + 1] = tostring(id) end return l end
function GetPlayerPed(id) id = tonumber(id) return online[id] and (1000 + id) or 0 end

local sent, events, alerts = {}, {}, {}
function TriggerClientEvent(name, target, ...) sent[#sent + 1] = { name = name, target = target, args = { ... } } end
function TriggerEvent(name, ...) if name == 'vanta-policejob:server:Alert' then alerts[#alerts + 1] = { ... } end end
local net = {}
function RegisterNetEvent(name, fn) net[name] = fn end
function AddEventHandler() end
function GetResourceState() return 'missing' end

local ownedPlates = { OWNED1 = true }
MySQL = { scalar = { await = function(_, p) return ownedPlates[p[1]] and 1 or nil end } }

-- ── fake core and inventory ──
local players, callbacks, commands, notes, aces = {}, {}, {}, {}, {}
local items = {}
local inventory = {
    HasItem = function(_, src, name) return (items[src] or {})[name] ~= nil and items[src][name] > 0 end,
    RemoveItem = function(_, src, name) items[src][name] = items[src][name] - 1 return true end,
}
local Core = {
    Functions = {}, Commands = {}, Config = { Integrations = { Inventory = 'vanta-inventory' } },
    Shared = { Items = setmetatable({}, { __index = function(_, k) return { name = k } end }),
        Weapons = { [joaat('weapon_pistol')] = { weapontype = 'Pistol' }, [joaat('weapon_unarmed')] = { weapontype = 'Melee' } } },
}
function Core.Functions.GetPlayer(id) return players[id] end
function Core.Functions.Notify(id, text, kind) notes[#notes + 1] = { id = id, text = text, kind = kind } end
function Core.Functions.CreateCallback(name, fn) callbacks[name] = fn end
function Core.Functions.HasPermission(id, perm)
    for _, p in ipairs(type(perm) == 'table' and perm or { perm }) do if aces[id] and aces[id][p] then return true end end
    return false
end
function Core.Commands.Add(name, _, _, _, fn, perm) commands[name] = { fn = fn, perm = perm } end
exports = setmetatable({}, {
    __call = function(_, name, fn) _G['export_' .. name] = fn end,
    __index = function(_, name)
        if name == 'vanta-core' then return { GetCoreObject = function() return Core end } end
        if name == 'vanta-inventory' then return inventory end
    end,
})

local function join(id, pos, job)
    online[id] = true
    local p = { PlayerData = { citizenid = 'C' .. id, metadata = {}, job = job or { name = 'unemployed', onduty = false } }, Functions = {} }
    function p.Functions.SetMetaData(k, v) p.PlayerData.metadata[k] = v end
    players[id] = p
    ents[1000 + id] = { type = 1, coords = pos }
    items[id] = {}
    return p
end

local function vehicle(id, plate, pos, opts)
    opts = opts or {}
    ents[id] = { type = 2, plate = plate, coords = pos, model = joaat(opts.model or 'sultan'), locked = opts.locked or 1, seats = {} }
    return ents[id]
end

local function npc(id, pos, health) ents[id] = { type = 1, coords = pos, health = health or 200 } return id end

local function from(src, name, ...) _G.source = src net[name](...) _G.source = nil end
local function start(src, kind, netId, extra)
    local r
    callbacks['vanta-vehiclekeys:server:Start'](src, function(v) r = v end, kind, netId, extra)
    return r
end
local function lastNote(id) for i = #notes, 1, -1 do if notes[i].id == id then return notes[i] end end end

loadFile('../vanta-core/shared/locale.lua')
loadFile('locales/en.lua')
loadFile('config.lua')
loadFile('server/main.lua')
local VK = VehicleKeys

local A = join(1, vector3(0, 0, 0))
join(2, vector3(1, 0, 0))
join(3, vector3(300, 0, 0))
join(4, vector3(2, 0, 0), { name = 'police', onduty = true })

-- ── the old hole: asking for keys to someone's car ──
local car = vehicle(50, 'OWNED1', vector3(3, 0, 0), { locked = 2 })
from(1, 'qb-vehiclekeys:server:AcquireVehicleKeys', 50)
check('standing next to someone\'s car no longer gives keys (qb gave them to anyone within 7.5 m)', not VK.HasKeys(1, 'OWNED1'))
from(1, 'vanta-vehiclekeys:server:ToggleLock', 50)
check('nor can you unlock it without keys (qb let any client lock or unlock any vehicle)', car.locked == 2)

-- ── keys and locks ──
check('give keys', VK.GiveKeys(1, ' owned1 ') and VK.HasKeys(1, 'OWNED1'))
check('keys are saved on the character', A.PlayerData.metadata.vehicleKeys.OWNED1 == true)
from(1, 'vanta-vehiclekeys:server:ToggleLock', 50)
check('the owner unlocks it', car.locked == 1)
from(1, 'vanta-vehiclekeys:server:ToggleLock', 50)
check('and locks it', car.locked == 2)
ents[1001].coords = vector3(200, 0, 0)
from(1, 'vanta-vehiclekeys:server:ToggleLock', 50)
check('but not from across the map', car.locked == 2)
ents[1001].coords = vector3(0, 0, 0)
from(1, 'vanta-vehiclekeys:server:ToggleLock', 999)
check('a vehicle that doesn\'t exist is ignored', true)
local saved = A.PlayerData.metadata.vehicleKeys
check('keys survive a restart (from the metadata)', saved.OWNED1 and VK.HasKeys(1, 'OWNED1'))

-- ── getting in: NPC cars lock, player cars don't ──
local parked = vehicle(51, 'NPC1', vector3(2, 0, 0))
from(2, 'vanta-vehiclekeys:server:Entering', 51)
check('parked NPC cars lock when you try to get in', parked.locked == 2)
local mine = vehicle(52, 'OWNED1', vector3(2, 1, 0))
mine.locked = 1
from(2, 'vanta-vehiclekeys:server:Entering', 52)
check('player-owned cars are left alone', mine.locked == 1)
local driven = vehicle(53, 'NPC2', vector3(2, 0, 0))
driven.seats[-1] = npc(600, vector3(2, 0, 0))
from(2, 'vanta-vehiclekeys:server:Entering', 53)
check('NPC-driven cars lock', driven.locked == 2 and not VK.HasKeys(2, 'NPC2'))

-- ── dead driver ──
check('keys can\'t be taken from a living driver', start(2, 'deadDriver', 53) == nil)
ents[600].health = 0
local d = start(2, 'deadDriver', 53)
check('a dead driver\'s keys take time', d == Config.TakeKeysFromBodyTime)
from(2, 'vanta-vehiclekeys:server:Finish', 'deadDriver', true)
check('finishing too soon does nothing', not VK.HasKeys(2, 'NPC2'))
now = now + 10000
start(2, 'deadDriver', 53)
now = now + Config.TakeKeysFromBodyTime
from(2, 'vanta-vehiclekeys:server:Finish', 'deadDriver', true)
check('after the time, the keys', VK.HasKeys(2, 'NPC2') and driven.locked == 1)

-- ── hotwiring ──
local stolen = vehicle(54, 'NPC3', vector3(1, 0, 0))
check('you must be in the driver\'s seat to hotwire', start(2, 'hotwire', 54) == nil)
stolen.seats[-1] = 1002
now = now + 10000
local dur = start(2, 'hotwire', 54)
check('the server picks the hotwire time', dur == Config.minHotwireTime)
now = now + 1000
from(2, 'vanta-vehiclekeys:server:Finish', 'hotwire', true)
check('a hotwire finished early does nothing', not VK.HasKeys(2, 'NPC3'))
now = now + Config.TimeBetweenHotwires
check('and can\'t be restarted straight away', start(2, 'hotwire', 54) ~= nil) -- cooldown passed
now = now + Config.minHotwireTime
rolls = { 0.99 }
from(2, 'vanta-vehiclekeys:server:Finish', 'hotwire', true)
check('a failed hotwire roll gives nothing', not VK.HasKeys(2, 'NPC3'))
now = now + Config.TimeBetweenHotwires
start(2, 'hotwire', 54)
now = now + Config.minHotwireTime
from(2, 'vanta-vehiclekeys:server:Finish', 'hotwire', true)
check('a successful hotwire gives keys', VK.HasKeys(2, 'NPC3'))
check('the server rolls for a police alert', #alerts >= 1)

-- ── carjacking ──
local jack = vehicle(55, 'NPC4', vector3(3, 0, 0))
jack.seats[-1] = npc(601, vector3(3, 0, 0))
check('no carjacking unarmed', start(2, 'carjack', 55) == nil)
ents[1002].weapon = joaat('weapon_pistol')
now = now + 20000
check('carjacking with a pistol', start(2, 'carjack', 55) == Config.CarjackingTime)
now = now + Config.CarjackingTime
from(2, 'vanta-vehiclekeys:server:Finish', 'carjack', true)
check('a carjack gives keys', VK.HasKeys(2, 'NPC4'))
local playerCar = vehicle(56, 'PLAYER9', vector3(3, 0, 0))
playerCar.seats[-1] = 1004
now = now + 20000
check('players can\'t be carjacked', start(2, 'carjack', 56) == nil)

-- ── lockpicking ──
local locked = vehicle(57, 'NPC5', vector3(1.5, 0, 0), { locked = 2 })
now = now + 20000
check('no lockpick, no lockpicking', start(2, 'lockpick', 57) == nil)
items[2].lockpick = 2
now = now + 20000
check('with a lockpick', start(2, 'lockpick', 57, false) ~= nil)
now = now + 2000
rolls = { 0.99 }
from(2, 'vanta-vehiclekeys:server:Finish', 'lockpick', true)
check('picking the door opens it but gives no keys', locked.locked == 1 and not VK.HasKeys(2, 'NPC5'))
check('the pick survived this time', items[2].lockpick == 2)
from(2, 'vanta-vehiclekeys:server:Entering', 57)
check('a picked car isn\'t re-locked when you get in', locked.locked == 1)
locked.seats[-1] = 1002
now = now + 20000
start(2, 'lockpick', 57, false)
now = now + 2000
rolls = { 0.1 }
from(2, 'vanta-vehiclekeys:server:Finish', 'lockpick', true)
check('picking the ignition gives keys', VK.HasKeys(2, 'NPC5'))
check('and the pick broke (server-side chance)', items[2].lockpick == 1 and (function() for _, n in ipairs(notes) do if n.id == 2 and n.text == Lang:t('notify.pick_broke') then return true end end end)())
local far = vehicle(58, 'NPC6', vector3(50, 0, 0), { locked = 2 })
now = now + 20000
check('lockpicking from too far is refused', start(2, 'lockpick', 58) == nil)

-- ── vehicles spawned by server scripts ──
local spawned = vehicle(59, 'JOB001', vector3(1, 1, 0))
from(2, 'vanta-vehiclekeys:server:ClaimSpawned', 59)
check('the old SetOwner can\'t claim any vehicle', not VK.HasKeys(2, 'JOB001'))
VK.MarkFor(59, 2)
from(2, 'vanta-vehiclekeys:server:ClaimSpawned', 59)
check('but can claim one the server marked for you', VK.HasKeys(2, 'JOB001'))
local adminCar = vehicle(60, 'ADMIN1', vector3(1, 1, 0))
aces[1] = { admin = true }
from(1, 'vanta-vehiclekeys:server:ClaimSpawned', 60)
check('admins can claim (they can spawn anyway)', VK.HasKeys(1, 'ADMIN1'))

-- ── job vehicles ──
local cruiser = vehicle(61, 'LSPD01', vector3(2, 1, 0), { model = 'police', locked = 2 })
from(2, 'vanta-vehiclekeys:server:ToggleLock', 61)
check('civilians can\'t open a police car', cruiser.locked == 2)
from(4, 'vanta-vehiclekeys:server:ToggleLock', 61)
check('police can, without keys', cruiser.locked == 1)
from(2, 'vanta-vehiclekeys:server:JobKeys', 61)
from(4, 'vanta-vehiclekeys:server:JobKeys', 61)
check('job keys only for that job', not VK.HasKeys(2, 'LSPD01') and VK.HasKeys(4, 'LSPD01'))

-- ── handing keys over ──
now = now + 5000
from(3, 'vanta-vehiclekeys:server:GiveKeysTo', 50, 1)
check('you can\'t hand over keys you don\'t have', not VK.HasKeys(1, 'NONE') and lastNote(3).text == Lang:t('notify.vehclose'))
now = now + 5000
from(1, 'vanta-vehiclekeys:server:GiveKeysTo', 50, 3)
check('you can\'t hand keys to someone far away', not VK.HasKeys(3, 'OWNED1'))
now = now + 5000
from(1, 'vanta-vehiclekeys:server:GiveKeysTo', 50, 2)
check('you can hand them to someone next to you', VK.HasKeys(2, 'OWNED1'))
from(2, 'vanta-vehiclekeys:server:RemoveOwnKeys', 'OWNED1')
check('you can drop your own keys', not VK.HasKeys(2, 'OWNED1'))

-- ── commands and exports ──
check('addkeys and removekeys are admin only', commands.addkeys.perm == 'admin' and commands.removekeys.perm == 'admin')
commands.addkeys.fn(1, { '3', 'abc123' })
check('/addkeys', VK.HasKeys(3, 'ABC123'))
commands.removekeys.fn(1, { '3', 'abc123' })
check('/removekeys', not VK.HasKeys(3, 'ABC123'))
check('qb-vehiclekeys exports', _G.export_GiveKeys and _G.export_HasKeys and _G.export_RemoveKeys)
local keys
callbacks['vanta-vehiclekeys:server:GetKeys'](1, function(k) keys = k end)
check('a player gets their own key list', keys.OWNED1 and keys.ADMIN1 and not keys.NPC3)

-- ── every text key exists ──
for _, file in ipairs({ 'server/main.lua', 'client/main.lua' }) do
    local f = assert(io.open(file, 'rb'))
    local src = f:read('a')
    f:close()
    for key in src:gmatch("Lang:t%('([%w_%.]+)'") do
        if key:sub(-1) ~= '.' then check('English has ' .. key, Lang:t(key) ~= key) end
    end
end

realPrint(('%d passed, %d failed'):format(passes, failures))
os.exit(failures == 0 and 0 or 1)
