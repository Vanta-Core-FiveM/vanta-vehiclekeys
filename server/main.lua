-- vanta-vehiclekeys server. It owns who has keys to which plate and every lock change. Clients only ask:
-- keys are only ever given for something the server can check (a hotwire it timed, a lockpick the player
-- carries, a carjack or a dead driver it can see, a job vehicle, or a vehicle a server script spawned).

Core = exports['vanta-core']:GetCoreObject()

local Keys = {}       -- [plate] = { [citizenid] = true }
local Owned = {}      -- [plate] = { owned = bool, at = ms } cache of player_vehicles lookups
local Picked = {}     -- [netId] = true: vehicles a player lockpicked open (not re-locked on entry)
local pending = {}    -- [src] = { kind, netId, plate, startedAt, duration, item }
local cooldown = {}   -- [src] = { [kind] = ms }
local alertAt = {}    -- [src] = ms

local VK = {}
VehicleKeys = VK -- for the tests

local function now() return GetGameTimer() end

function VK.Plate(plate)
    if type(plate) ~= 'string' then return nil end
    plate = plate:gsub('^%s+', ''):gsub('%s+$', ''):upper()
    return plate ~= '' and plate or nil
end

local function citizenid(src)
    local Player = Core.Functions.GetPlayer(src)
    return Player and Player.PlayerData.citizenid, Player
end

local function notify(src, key, kind, subs)
    if src == 0 then return end
    Core.Functions.Notify(src, Lang:t(key, subs), kind or 'primary')
end

-- ── Keys ───────────────────────────────────────────────────────────────────

function VK.HasKeys(src, plate)
    plate = VK.Plate(plate)
    local cid, Player = citizenid(src)
    if not plate or not cid then return false end
    if Keys[plate] and Keys[plate][cid] then return true end
    local saved = Config.PersistentKeys and Player.PlayerData.metadata and Player.PlayerData.metadata.vehicleKeys
    return saved ~= nil and saved[plate] == true
end

function VK.GiveKeys(src, plate, silent)
    plate = VK.Plate(plate)
    local cid, Player = citizenid(src)
    if not plate or not cid then return false end
    Keys[plate] = Keys[plate] or {}
    Keys[plate][cid] = true
    if Config.PersistentKeys then
        local saved = Player.PlayerData.metadata.vehicleKeys or {}
        saved[plate] = true
        Player.Functions.SetMetaData('vehicleKeys', saved)
    end
    TriggerClientEvent('vanta-vehiclekeys:client:AddKeys', src, plate)
    if not silent then notify(src, 'notify.vgetkeys', 'success') end
    return true
end

function VK.RemoveKeys(src, plate)
    plate = VK.Plate(plate)
    local cid, Player = citizenid(src)
    if not plate or not cid then return false end
    if Keys[plate] then Keys[plate][cid] = nil end
    local saved = Player.PlayerData.metadata.vehicleKeys
    if saved and saved[plate] then
        saved[plate] = nil
        Player.Functions.SetMetaData('vehicleKeys', saved)
    end
    TriggerClientEvent('vanta-vehiclekeys:client:RemoveKeys', src, plate)
    return true
end

--- Every plate this character has keys to.
function VK.KeysOf(src)
    local cid, Player = citizenid(src)
    local list = {}
    if not cid then return list end
    for plate, holders in pairs(Keys) do if holders[cid] then list[plate] = true end end
    if Config.PersistentKeys then
        for plate in pairs(Player.PlayerData.metadata.vehicleKeys or {}) do list[plate] = true end
    end
    return list
end

-- ── Vehicles ───────────────────────────────────────────────────────────────

--- The vehicle for a network id, with its plate, if it exists and is within `distance` of src.
function VK.Vehicle(src, netId, distance)
    if type(netId) ~= 'number' then return nil end
    local veh = NetworkGetEntityFromNetworkId(netId)
    if not veh or veh == 0 or not DoesEntityExist(veh) or GetEntityType(veh) ~= 2 then return nil end
    local ped = GetPlayerPed(src)
    if not ped or ped == 0 then return nil end
    if distance and #(GetEntityCoords(ped) - GetEntityCoords(veh)) > distance then return nil end
    return veh, VK.Plate(GetVehicleNumberPlateText(veh))
end

local function isPlayerPed(ped)
    if not ped or ped == 0 then return false end
    for _, id in ipairs(GetPlayers()) do
        if GetPlayerPed(id) == ped then return true end
    end
    return false
end

local function modelIn(veh, list)
    local model = GetEntityModel(veh)
    for _, name in ipairs(list or {}) do
        if joaat(name) == model then return true end
    end
    return false
end

function VK.NeverLocks(veh)
    return modelIn(veh, Config.NoLockVehicles) or Entity(veh).state.ignoreLocks == true
end

--- Is this plate a player's car (owned, or someone holds keys to it)? player_vehicles lookups are cached.
function VK.PlayerVehicle(plate)
    if not plate then return false end
    if Keys[plate] and next(Keys[plate]) then return true end
    local cached = Owned[plate]
    if cached and now() - cached.at < 60000 then return cached.owned end
    -- pcall: player_vehicles is created by a garage / vehicle shop resource, which may not be installed yet
    local ok, found = pcall(MySQL.scalar.await, 'SELECT 1 FROM player_vehicles WHERE plate = ? LIMIT 1', { plate })
    local owned = ok and found ~= nil
    Owned[plate] = { owned = owned, at = now() }
    return owned
end

--- May this player use this vehicle without keys because it belongs to their job?
function VK.JobShared(src, veh)
    local Player = Core.Functions.GetPlayer(src)
    local job = Player and Player.PlayerData.job
    local shared = job and Config.SharedKeys[job.name]
    if not shared then return false end
    if shared.requireOnduty and not job.onduty then return false end
    return modelIn(veh, shared.vehicles)
end

local function canUse(src, veh, plate)
    return VK.HasKeys(src, plate) or VK.JobShared(src, veh)
end

-- ── Police alerts ──────────────────────────────────────────────────────────

local function alert(src, kind)
    local t = now()
    if alertAt[src] and t - alertAt[src] < Config.AlertCooldown then return end
    alertAt[src] = t
    local chance = Config.PoliceAlertChance
    if GetResourceState('vanta-weathersync') == 'started' then
        local ok, hour = pcall(function() return exports['vanta-weathersync']:getTime() end)
        if ok and hour and hour >= 1 and hour <= 6 then chance = Config.PoliceNightAlertChance end
    end
    if math.random() > chance then return end
    TriggerEvent(Config.PoliceAlertEvent, src, Lang:t('info.palert') .. Lang:t('info.' .. kind), GetEntityCoords(GetPlayerPed(src)))
end

-- ── Locks ──────────────────────────────────────────────────────────────────

-- The key fob (L): lock or unlock a vehicle you have keys to, within range.
RegisterNetEvent('vanta-vehiclekeys:server:ToggleLock', function(netId, wanted)
    local src = source
    local veh, plate = VK.Vehicle(src, netId, Config.LockToggleDist + 2.0)
    if not veh then return end
    if VK.NeverLocks(veh) then return SetVehicleDoorsLocked(veh, 1) end
    if not canUse(src, veh, plate) then return notify(src, 'notify.ydhk', 'error') end
    local locked = GetVehicleDoorLockStatus(veh) >= 2
    if wanted == 'lock' then locked = false elseif wanted == 'unlock' then locked = true end
    SetVehicleDoorsLocked(veh, locked and 1 or 2)
    Picked[netId] = nil
    TriggerClientEvent('vanta-vehiclekeys:client:Locked', src, netId, not locked)
end)

-- A player is getting into a vehicle: NPC cars lock (the server only ever locks here), and a car driven by
-- an NPC can be taken when Config.LockNPCDrivingCars is off.
RegisterNetEvent('vanta-vehiclekeys:server:Entering', function(netId)
    local src = source
    local veh, plate = VK.Vehicle(src, netId, 10.0)
    if not veh or VK.NeverLocks(veh) or VK.HasKeys(src, plate) or VK.JobShared(src, veh) then return end
    local driver = GetPedInVehicleSeat(veh, -1)
    if driver ~= 0 and not isPlayerPed(driver) then
        if GetEntityHealth(driver) <= 0 then return end -- a dead driver: the client asks to take the keys
        if modelIn(veh, Config.ImmuneVehicles) then return SetVehicleDoorsLocked(veh, 2) end
        if Config.LockNPCDrivingCars then
            SetVehicleDoorsLocked(veh, 2)
        else
            SetVehicleDoorsLocked(veh, 1)
            VK.GiveKeys(src, plate)
        end
    elseif driver == 0 and not Picked[netId] and not VK.PlayerVehicle(plate) and Config.LockNPCParkedCars then
        SetVehicleDoorsLocked(veh, 2)
    end
end)

-- ── Timed actions: start, then finish after the time has passed ────────────

local ACTIONS = {}

-- Keys from the body of a dead NPC driver
ACTIONS.deadDriver = {
    start = function(src, veh, plate)
        local driver = GetPedInVehicleSeat(veh, -1)
        if driver == 0 or isPlayerPed(driver) or GetEntityHealth(driver) > 0 then return nil end
        if VK.HasKeys(src, plate) then return nil end
        return Config.TakeKeysFromBodyTime
    end,
    finish = function(src, veh, plate)
        SetVehicleDoorsLocked(veh, 1)
        VK.GiveKeys(src, plate)
    end,
    distance = 6.0,
}

-- Hotwiring from the driver's seat
ACTIONS.hotwire = {
    start = function(src, veh, plate)
        if GetPedInVehicleSeat(veh, -1) ~= GetPlayerPed(src) then return nil end
        if VK.HasKeys(src, plate) or VK.JobShared(src, veh) or VK.NeverLocks(veh) then return nil end
        alert(src, 'steal')
        return math.random(Config.minHotwireTime, Config.maxHotwireTime)
    end,
    finish = function(src, veh, plate)
        if GetPedInVehicleSeat(veh, -1) ~= GetPlayerPed(src) then return end
        if math.random() <= Config.HotwireChance then
            VK.GiveKeys(src, plate)
        else
            notify(src, 'notify.fvlockpick', 'error')
        end
    end,
    cooldown = Config.TimeBetweenHotwires,
    distance = 4.0,
}

local function carjackChance(src)
    local weapon = GetSelectedPedWeapon(GetPlayerPed(src))
    if not weapon or weapon == 0 then return nil end
    for _, name in ipairs(Config.NoCarjackWeapons) do
        if joaat(name:lower()) == weapon or joaat(name) == weapon then return nil end
    end
    local info = Core.Shared.Weapons and Core.Shared.Weapons[weapon]
    if not info then return 0.5 end
    return Config.CarjackChance[info.weapontype]
end

-- Carjacking an NPC driver at gunpoint
ACTIONS.carjack = {
    start = function(src, veh, plate)
        if not Config.CarJackEnable or modelIn(veh, Config.ImmuneVehicles) then return nil end
        local driver = GetPedInVehicleSeat(veh, -1)
        if driver == 0 or isPlayerPed(driver) or GetEntityHealth(driver) <= 0 then return nil end
        if VK.HasKeys(src, plate) or not carjackChance(src) then return nil end
        return Config.CarjackingTime
    end,
    finish = function(src, veh, plate)
        local driver = GetPedInVehicleSeat(veh, -1)
        local chance = carjackChance(src)
        local ok = chance and driver ~= 0 and not isPlayerPed(driver) and GetEntityHealth(driver) > 0 and math.random() <= chance
        if ok then
            SetVehicleDoorsLocked(veh, 1)
            VK.GiveKeys(src, plate)
        else
            notify(src, 'notify.cjackfail', 'error')
        end
        TriggerClientEvent('vanta-vehiclekeys:client:CarjackResult', src, NetworkGetNetworkIdFromEntity(veh), ok == true)
        SetTimeout(2000, function() alert(src, 'carjack') end)
    end,
    cooldown = Config.DelayBetweenCarjackings,
    distance = 7.5,
}

local function lockpickItem(src, advanced)
    local item = advanced and 'advancedlockpick' or 'lockpick'
    local inv = Core.Config.Integrations and Core.Config.Integrations.Inventory or 'vanta-inventory'
    local ok, has = pcall(function() return exports[inv]:HasItem(src, item, 1) end)
    return ok and has and item or nil
end

-- Lockpicking a locked door (opens it) or the ignition from the driver's seat (keys)
ACTIONS.lockpick = {
    start = function(src, veh, plate, advanced)
        local item = lockpickItem(src, advanced)
        if not item or VK.HasKeys(src, plate) or VK.NeverLocks(veh) then return nil end
        local inside = GetPedInVehicleSeat(veh, -1) == GetPlayerPed(src)
        if not inside and GetVehicleDoorLockStatus(veh) < 2 then return nil end
        return 1500, item -- the skill check takes at least this long
    end,
    finish = function(src, veh, plate, success, p)
        -- the pick can break whether or not it worked
        if math.random() <= (Config.Lockpick.BreakChance[p.item] or 0.5) then
            local inv = Core.Config.Integrations and Core.Config.Integrations.Inventory or 'vanta-inventory'
            pcall(function() exports[inv]:RemoveItem(src, p.item, 1, false, 'vanta-vehiclekeys:lockpick') end)
            TriggerClientEvent('vanta-inventory:client:ItemBox', src, Core.Shared.Items[p.item], 'remove')
            notify(src, 'notify.pick_broke', 'error')
        end
        if not success then return alert(src, 'steal') end
        if GetPedInVehicleSeat(veh, -1) == GetPlayerPed(src) then
            VK.GiveKeys(src, plate)
        else
            SetVehicleDoorsLocked(veh, 1)
            Picked[NetworkGetNetworkIdFromEntity(veh)] = true
            notify(src, 'notify.vlockpick', 'success')
        end
    end,
    cooldown = Config.Lockpick.Cooldown * 1000,
    distance = Config.Lockpick.Distance + 1.5,
    needsResult = true,
}

--- Starts a timed action. Returns the duration in ms, or nil if it isn't allowed.
function VK.Start(src, kind, netId, extra)
    local action = ACTIONS[kind]
    if not action then return nil end
    local veh, plate = VK.Vehicle(src, netId, action.distance)
    if not veh or not plate then return nil end
    cooldown[src] = cooldown[src] or {}
    local last = cooldown[src][kind]
    if last and now() - last < (action.cooldown or 1000) then return nil end
    if pending[src] then return nil end
    local duration, item = action.start(src, veh, plate, extra == true)
    if not duration then return nil end
    cooldown[src][kind] = now()
    pending[src] = { kind = kind, netId = netId, plate = plate, startedAt = now(), duration = duration, item = item }
    return duration
end

--- Finishes it: only after the time has passed, and only for the same vehicle.
function VK.Finish(src, kind, success)
    local p = pending[src]
    pending[src] = nil
    if not p or p.kind ~= kind then return false end
    if now() - p.startedAt < p.duration - 300 then return false end -- too soon: the client skipped the wait
    local action = ACTIONS[kind]
    local veh, plate = VK.Vehicle(src, p.netId, action.distance)
    if not veh or plate ~= p.plate then return false end
    action.finish(src, veh, plate, success == true, p)
    return true
end

function VK.Cancel(src) pending[src] = nil end

Core.Functions.CreateCallback('vanta-vehiclekeys:server:Start', function(source, cb, kind, netId, extra)
    cb(VK.Start(source, kind, netId, extra))
end)

RegisterNetEvent('vanta-vehiclekeys:server:Finish', function(kind, success)
    VK.Finish(source, kind, success)
end)

RegisterNetEvent('vanta-vehiclekeys:server:Cancel', function()
    VK.Cancel(source)
end)

-- ── Job vehicles and spawned vehicles ──────────────────────────────────────

-- An employee gets keys to a job vehicle they're in or next to
RegisterNetEvent('vanta-vehiclekeys:server:JobKeys', function(netId)
    local src = source
    local veh, plate = VK.Vehicle(src, netId, 6.0)
    if veh and not VK.HasKeys(src, plate) and VK.JobShared(src, veh) then VK.GiveKeys(src, plate, true) end
end)

--- Server scripts that spawn a vehicle for a player can call this instead of GiveKeys when the player's
--- client still sends the old 'vehiclekeys:client:SetOwner': the vehicle is marked for that character.
function VK.MarkFor(vehOrNet, src)
    local veh = vehOrNet
    if not (DoesEntityExist(veh) and GetEntityType(veh) == 2) then veh = NetworkGetEntityFromNetworkId(vehOrNet) end
    local cid = citizenid(src)
    if not cid or not veh or veh == 0 or not DoesEntityExist(veh) then return false end
    Entity(veh).state:set('vantaKeysFor', cid, false)
    return true
end

-- The old 'vehiclekeys:client:SetOwner' (sent after a server spawned a vehicle): keys only if the vehicle
-- was marked for this character, or for admins (who can spawn vehicles anyway).
RegisterNetEvent('vanta-vehiclekeys:server:ClaimSpawned', function(netId)
    local src = source
    local veh, plate = VK.Vehicle(src, netId, 15.0)
    if not veh or VK.HasKeys(src, plate) then return end
    local cid = citizenid(src)
    if (cid and Entity(veh).state.vantaKeysFor == cid) or Core.Functions.HasPermission(src, { 'god', 'admin' }) then
        VK.GiveKeys(src, plate)
    end
end)

-- ── Handing keys over ──────────────────────────────────────────────────────

local function closePlayers(src, distance)
    local here = GetEntityCoords(GetPlayerPed(src))
    local list = {}
    for _, id in ipairs(GetPlayers()) do
        id = tonumber(id)
        if id ~= src then
            local d = #(here - GetEntityCoords(GetPlayerPed(id)))
            if d <= distance then list[#list + 1] = { id = id, d = d } end
        end
    end
    table.sort(list, function(a, b) return a.d < b.d end)
    return list
end

--- target: a player id, or nil for everyone else in the vehicle (if you're in it) or the closest player.
function VK.Hand(src, netId, target)
    local veh, plate = VK.Vehicle(src, netId, Config.LockToggleDist + 2.0)
    if not veh then return notify(src, 'notify.vehclose', 'error') end
    if not VK.HasKeys(src, plate) then return notify(src, 'notify.ydhk', 'error') end
    local receivers = {}
    if target then
        for _, p in ipairs(closePlayers(src, Config.GiveKeysDistance)) do
            if p.id == target then receivers[1] = target end
        end
    elseif GetVehiclePedIsIn(GetPlayerPed(src), false) == veh then
        for _, id in ipairs(GetPlayers()) do
            id = tonumber(id)
            if id ~= src and GetVehiclePedIsIn(GetPlayerPed(id), false) == veh then receivers[#receivers + 1] = id end
        end
    else
        local close = closePlayers(src, Config.GiveKeysDistance)
        if close[1] then receivers[1] = close[1].id end
    end
    if #receivers == 0 then return notify(src, 'notify.nonear', 'error') end
    for _, id in ipairs(receivers) do VK.GiveKeys(id, plate) end
    notify(src, 'notify.vgkeys', 'success')
    return true
end

RegisterNetEvent('vanta-vehiclekeys:server:GiveKeysTo', function(netId, target)
    local src = source
    cooldown[src] = cooldown[src] or {}
    if cooldown[src].hand and now() - cooldown[src].hand < 1000 then return end
    cooldown[src].hand = now()
    VK.Hand(src, netId, tonumber(target))
end)

-- Dropping your own keys
RegisterNetEvent('vanta-vehiclekeys:server:RemoveOwnKeys', function(plate)
    VK.RemoveKeys(source, plate)
end)

Core.Functions.CreateCallback('vanta-vehiclekeys:server:GetKeys', function(source, cb)
    cb(VK.KeysOf(source))
end)

AddEventHandler('playerDropped', function()
    pending[source], cooldown[source], alertAt[source] = nil, nil, nil
end)

-- ── Commands ───────────────────────────────────────────────────────────────

Core.Commands.Add('givekeys', Lang:t('addcom.givekeys'), { { name = Lang:t('addcom.givekeys_id'), help = Lang:t('addcom.givekeys_id_help') } }, false, function(source, args)
    TriggerClientEvent('vanta-vehiclekeys:client:GiveKeys', source, tonumber(args[1]))
end)

Core.Commands.Add('addkeys', Lang:t('addcom.addkeys'), { { name = Lang:t('addcom.addkeys_id'), help = Lang:t('addcom.addkeys_id_help') }, { name = Lang:t('addcom.addkeys_plate'), help = Lang:t('addcom.addkeys_plate_help') } }, true, function(source, args)
    local target = tonumber(args[1])
    if not target or not Core.Functions.GetPlayer(target) or not VK.Plate(args[2]) then return notify(source, 'notify.fpid', 'error') end
    VK.GiveKeys(target, args[2])
end, 'admin')

Core.Commands.Add('removekeys', Lang:t('addcom.rkeys'), { { name = Lang:t('addcom.rkeys_id'), help = Lang:t('addcom.rkeys_id_help') }, { name = Lang:t('addcom.rkeys_plate'), help = Lang:t('addcom.rkeys_plate_help') } }, true, function(source, args)
    local target = tonumber(args[1])
    if not target or not Core.Functions.GetPlayer(target) or not VK.Plate(args[2]) then return notify(source, 'notify.fpid', 'error') end
    VK.RemoveKeys(target, args[2])
end, 'admin')

-- ── Exports (qb-vehiclekeys names) ─────────────────────────────────────────

exports('GiveKeys', function(src, plate) return VK.GiveKeys(src, plate) end)
exports('RemoveKeys', VK.RemoveKeys)
exports('HasKeys', VK.HasKeys)
exports('MarkFor', VK.MarkFor)

-- Old server events other qb resources send. Only the server-side forms are honoured: clients can't use
-- them to get keys (AcquireVehicleKeys from a client goes through ClaimSpawned's checks instead).
RegisterNetEvent('qb-vehiclekeys:server:AcquireVehicleKeys', function(netIdOrPlate)
    local src = source
    if type(netIdOrPlate) == 'number' then
        local veh, plate = VK.Vehicle(src, netIdOrPlate, 15.0)
        if not veh or VK.HasKeys(src, plate) then return end
        local cid = citizenid(src)
        if (cid and Entity(veh).state.vantaKeysFor == cid) or VK.JobShared(src, veh) or Core.Functions.HasPermission(src, { 'god', 'admin' }) then
            VK.GiveKeys(src, plate)
        end
    end
end)
