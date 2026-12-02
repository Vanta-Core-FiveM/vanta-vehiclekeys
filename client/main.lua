-- vanta-vehiclekeys client: the key fob (L), the engine (G), hotwiring (H), lockpicking, carjacking and
-- taking keys from dead drivers. Every outcome is decided by the server; this side only shows prompts,
-- plays animations and runs the timers the server hands it.

Core = exports['vanta-core']:GetCoreObject()
RegisterNetEvent('Vanta:Client:UpdateObject', function() Core = exports['vanta-core']:GetCoreObject() end)

local KeysList = {}
local busy = false        -- a timed action (progress or skill check) is running
local lastEntering = 0
local jobAsked = {}       -- [plate] = true once we asked for job keys

local function plateOf(veh)
    local plate = Core.Functions.GetPlate(veh)
    return plate and plate:gsub('^%s+', ''):gsub('%s+$', ''):upper() or nil
end

local function HasKeys(plate)
    return plate ~= nil and KeysList[plate:gsub('^%s+', ''):gsub('%s+$', ''):upper()] == true
end
exports('HasKeys', HasKeys)

local function getKeys()
    Core.Functions.TriggerCallback('vanta-vehiclekeys:server:GetKeys', function(list) KeysList = list or {} end)
end

RegisterNetEvent('Vanta:Client:OnPlayerLoaded', getKeys)
RegisterNetEvent('Vanta:Client:OnPlayerUnload', function() KeysList = {} end)
AddEventHandler('onResourceStart', function(name)
    if name == GetCurrentResourceName() and LocalPlayer.state.isLoggedIn then getKeys() end
end)

RegisterNetEvent('vanta-vehiclekeys:client:AddKeys', function(plate)
    KeysList[plate] = true
end)

RegisterNetEvent('vanta-vehiclekeys:client:RemoveKeys', function(plate)
    KeysList[plate] = nil
end)

-- ── Helpers ────────────────────────────────────────────────────────────────

local function inList(veh, list)
    local model = GetEntityModel(veh)
    for _, name in ipairs(list or {}) do if joaat(name) == model then return true end end
    return false
end

local function neverLocks(veh)
    return inList(veh, Config.NoLockVehicles) or Entity(veh).state.ignoreLocks == true or GetVehicleClass(veh) == 13
end

local function jobShared(veh)
    local job = Core.Functions.GetPlayerData().job
    local shared = job and Config.SharedKeys[job.name]
    if not shared or (shared.requireOnduty and not job.onduty) then return false end
    return inList(veh, shared.vehicles)
end

local function canUse(veh)
    if HasKeys(plateOf(veh)) then return true end
    if jobShared(veh) then
        local plate = plateOf(veh)
        if plate and not jobAsked[plate] then
            jobAsked[plate] = true
            TriggerServerEvent('vanta-vehiclekeys:server:JobKeys', NetworkGetNetworkIdFromEntity(veh))
        end
        return true
    end
    return false
end

--- The vehicle you're in, or the closest one within the fob's range.
local function targetVehicle()
    local ped = PlayerPedId()
    local veh = GetVehiclePedIsIn(ped, false)
    if veh ~= 0 then return veh end
    local closest, distance = Core.Functions.GetClosestVehicle()
    if closest and closest ~= 0 and (distance or #(GetEntityCoords(ped) - GetEntityCoords(closest))) <= Config.LockToggleDist then
        return closest
    end
    return nil
end

local function loadDict(dict)
    if HasAnimDictLoaded(dict) then return true end
    RequestAnimDict(dict)
    local timeout = GetGameTimer() + 3000
    while not HasAnimDictLoaded(dict) and GetGameTimer() < timeout do Wait(10) end
    return HasAnimDictLoaded(dict)
end

local function flash(veh)
    PlaySoundFromEntity(-1, 'Remote_Control_Fob', veh, 'PI_Menu_Sounds', true, 0)
    SetVehicleLights(veh, 2) Wait(250)
    SetVehicleLights(veh, 1) Wait(200)
    SetVehicleLights(veh, 0)
end

-- ── Timed actions (the server sets the time) ───────────────────────────────

local CANCEL_KEY = 73 -- X

--- Asks the server to start `kind` on a vehicle, shows a countdown for as long as it says, then finishes.
--- check(): return false to cancel early (target gone). Returns true if it ran to the end.
local function timed(kind, veh, label, opts, check)
    if busy then return false end
    busy = true
    local netId = NetworkGetNetworkIdFromEntity(veh)
    local duration = Core.Functions.TriggerCallback('vanta-vehiclekeys:server:Start', kind, netId, opts and opts.extra)
    if not duration then busy = false return false end
    local ped = PlayerPedId()
    if opts and opts.anim and loadDict(opts.anim.dict) then
        TaskPlayAnim(ped, opts.anim.dict, opts.anim.clip, 8.0, -8.0, -1, opts.anim.flags or 49, 0, false, false, false)
    end
    local endsAt = GetGameTimer() + duration
    local shown, cancelled = nil, false
    while GetGameTimer() < endsAt do
        local seconds = math.ceil((endsAt - GetGameTimer()) / 1000)
        if seconds ~= shown then
            shown = seconds
            exports['vanta-core']:DrawText(('%s %ds · %s'):format(label, seconds, Lang:t('progress.cancel_hint')), 'left')
        end
        DisableControlAction(0, 24, true) DisableControlAction(0, 25, true)
        if opts and opts.frozen then
            for _, c in ipairs({ 30, 31, 21, 22, 71, 72 }) do DisableControlAction(0, c, true) end
        end
        if IsControlJustPressed(0, CANCEL_KEY) or IsEntityDead(ped) or (check and not check()) then
            cancelled = true
            break
        end
        Wait(0)
    end
    exports['vanta-core']:HideText()
    if opts and opts.anim then StopAnimTask(ped, opts.anim.dict, opts.anim.clip, 1.0) end
    if cancelled then
        TriggerServerEvent('vanta-vehiclekeys:server:Cancel')
    else
        TriggerServerEvent('vanta-vehiclekeys:server:Finish', kind, true)
    end
    busy = false
    return not cancelled
end

-- ── Skill check (lockpicking) ──────────────────────────────────────────────

local skillPromise = nil

local function skillCheck(difficulty)
    skillPromise = promise.new()
    SetNuiFocus(true, false)
    SendNUIMessage({ action = 'skill', difficulty = difficulty })
    local ok = Citizen.Await(skillPromise)
    SetNuiFocus(false, false)
    skillPromise = nil
    return ok == true
end

RegisterNUICallback('skillDone', function(data, cb)
    cb({})
    if skillPromise then skillPromise:resolve(type(data) == 'table' and data.success == true) end
end)

-- ── Locks, engine, trunk ───────────────────────────────────────────────────

local function toggleLock(veh, wanted)
    if not veh then return end
    if neverLocks(veh) then return end
    if not canUse(veh) then return Core.Functions.Notify(Lang:t('notify.ydhk'), 'error') end
    local ped = PlayerPedId()
    local inside = GetVehiclePedIsIn(ped, false) ~= 0
    local anim = Config.LockToggleAnimation
    local object
    if not inside and loadDict(anim.AnimDict) then
        if anim.Prop then
            local model = joaat(anim.Prop)
            RequestModel(model)
            local timeout = GetGameTimer() + 1000
            while not HasModelLoaded(model) and GetGameTimer() < timeout do Wait(10) end
            if HasModelLoaded(model) then
                object = CreateObject(model, 0.0, 0.0, 0.0, true, true, false)
                AttachEntityToEntity(object, ped, GetPedBoneIndex(ped, anim.PropBone), 0.1, 0.0, 0.0, 0.0, 0.0, 0.0, true, true, false, true, 1, true)
                SetModelAsNoLongerNeeded(model)
            end
        end
        TaskPlayAnim(ped, anim.AnimDict, anim.Anim, 8.0, -8.0, -1, 52, 0, false, false, false)
        SetTimeout(anim.WaitTime, function()
            StopAnimTask(ped, anim.AnimDict, anim.Anim, 8.0)
            if object and DoesEntityExist(object) then DeleteObject(object) end
        end)
    end
    TriggerServerEvent('vanta-vehiclekeys:server:ToggleLock', NetworkGetNetworkIdFromEntity(veh), wanted)
end

RegisterNetEvent('vanta-vehiclekeys:client:Locked', function(netId, locked)
    local veh = NetworkGetEntityFromNetworkId(netId)
    if locked then Core.Functions.Notify(Lang:t('notify.vlock'), 'primary')
    else Core.Functions.Notify(Lang:t('notify.vunlock'), 'success') end
    if veh ~= 0 then CreateThread(function() flash(veh) end) end
end)

local function toggleEngine(veh)
    if not veh or GetPedInVehicleSeat(veh, -1) ~= PlayerPedId() then return end
    if neverLocks(veh) or not canUse(veh) then return end
    SetVehicleEngineOn(veh, not GetIsVehicleEngineRunning(veh), false, true)
end

local function toggleTrunk(veh)
    if not veh or not canUse(veh) then return end
    if GetVehicleDoorAngleRatio(veh, 5) > 0.0 then SetVehicleDoorShut(veh, 5, false) else SetVehicleDoorOpen(veh, 5, false, false) end
    CreateThread(function() flash(veh) end)
end

local fobOpen = false
local function openFob()
    fobOpen = true
    SetNuiFocus(true, true)
    SendNUIMessage({ action = 'fob', open = true })
end

RegisterNUICallback('fob', function(data, cb)
    cb({})
    local what = type(data) == 'table' and data.action
    if what == 'close' or not what then
        fobOpen = false
        SetNuiFocus(false, false)
        return
    end
    local veh = targetVehicle()
    if what == 'lock' then toggleLock(veh, 'lock')
    elseif what == 'unlock' then toggleLock(veh, 'unlock')
    elseif what == 'trunk' then toggleTrunk(veh)
    elseif what == 'engine' then toggleEngine(veh) end
end)

RegisterNUICallback('vantaAccent', function(_, cb) cb({ accent = exports['vanta-core']:GetUIAccent() }) end)

RegisterCommand('togglelocks', function()
    if IsPedInAnyVehicle(PlayerPedId(), false) or not Config.UseKeyfob then
        toggleLock(targetVehicle())
    else
        openFob()
    end
end, false)
RegisterKeyMapping('togglelocks', Lang:t('info.tlock'), 'keyboard', 'L')

RegisterCommand('engine', function()
    toggleEngine(GetVehiclePedIsIn(PlayerPedId(), false))
end, false)
RegisterKeyMapping('engine', Lang:t('info.engine'), 'keyboard', 'G')

-- ── Getting in, hotwiring, dead drivers ────────────────────────────────────

local function draw3D(coords, text)
    local onScreen, x, y = World3dToScreen2d(coords.x, coords.y, coords.z)
    if not onScreen then return end
    SetTextScale(0.33, 0.33)
    SetTextFont(4)
    SetTextColour(255, 255, 255, 230)
    SetTextOutline()
    SetTextCentre(true)
    BeginTextCommandDisplayText('STRING')
    AddTextComponentSubstringPlayerName(text)
    EndTextCommandDisplayText(x, y)
end

CreateThread(function()
    while true do
        local sleep = 500
        if LocalPlayer.state.isLoggedIn and not busy then
            local ped = PlayerPedId()
            local entering = GetVehiclePedIsTryingToEnter(ped)
            if entering ~= 0 and entering ~= lastEntering then
                lastEntering = entering
                if not neverLocks(entering) and not canUse(entering) then
                    local driver = GetPedInVehicleSeat(entering, -1)
                    if driver ~= 0 and not IsPedAPlayer(driver) and IsEntityDead(driver) then
                        CreateThread(function()
                            timed('deadDriver', entering, Lang:t('progress.takekeys'), { frozen = false })
                        end)
                    else
                        TriggerServerEvent('vanta-vehiclekeys:server:Entering', NetworkGetNetworkIdFromEntity(entering))
                    end
                end
            elseif entering == 0 then
                lastEntering = 0
            end

            local veh = GetVehiclePedIsIn(ped, false)
            if veh ~= 0 and GetPedInVehicleSeat(veh, -1) == ped and not neverLocks(veh) and not canUse(veh) then
                sleep = 0
                SetVehicleEngineOn(veh, false, true, true)
                local pos = GetOffsetFromEntityInWorldCoords(veh, 0.0, 1.0, 0.5)
                draw3D(pos, Lang:t('info.skeys'))
                if IsControlJustPressed(0, 74) then -- H
                    CreateThread(function()
                        SetVehicleAlarm(veh, true)
                        SetVehicleAlarmTimeLeft(veh, Config.maxHotwireTime)
                        timed('hotwire', veh, Lang:t('progress.hskeys'), {
                            frozen = true,
                            anim = { dict = 'anim@amb@clubhouse@tutorial@bkr_tut_ig3@', clip = 'machinic_loop_mechandplayer', flags = 16 },
                        }, function() return GetVehiclePedIsIn(PlayerPedId(), false) == veh end)
                        SetVehicleAlarm(veh, false)
                    end)
                end
            elseif veh ~= 0 then
                sleep = 250
            end
        end
        Wait(sleep)
    end
end)

-- ── Carjacking ─────────────────────────────────────────────────────────────

local function blockedWeapon()
    local weapon = GetSelectedPedWeapon(PlayerPedId())
    for _, name in ipairs(Config.NoCarjackWeapons) do
        if weapon == joaat(name) or weapon == joaat(name:lower()) then return true end
    end
    return false
end

local function npcsIn(veh)
    local list = {}
    for seat = -1, GetVehicleModelNumberOfSeats(GetEntityModel(veh)) - 2 do
        local p = GetPedInVehicleSeat(veh, seat)
        if p ~= 0 and not IsPedAPlayer(p) then list[#list + 1] = p end
    end
    return list
end

local function flee(ped)
    SetPedFleeAttributes(ped, 0, false)
    TaskReactAndFleePed(ped, PlayerPedId())
end

local function carjack(target)
    local veh = GetVehiclePedIsIn(target, false)
    if veh == 0 or busy or inList(veh, Config.ImmuneVehicles) then return end
    local occupants = npcsIn(veh)
    if loadDict('mp_am_hold_up') then
        for _, p in ipairs(occupants) do
            TaskPlayAnim(p, 'mp_am_hold_up', 'holdup_victim_20s', 8.0, -8.0, -1, 49, 0, false, false, false)
            PlayPain(p, 6, 0)
        end
    end
    FreezeEntityPosition(veh, true)
    SetVehicleUndriveable(veh, true)
    local done = timed('carjack', veh, Lang:t('progress.acjack'), nil, function()
        return not IsPedDeadOrDying(target, true) and #(GetEntityCoords(PlayerPedId()) - GetEntityCoords(target)) <= 7.5
    end)
    FreezeEntityPosition(veh, false)
    SetVehicleUndriveable(veh, false)
    if not done then for _, p in ipairs(occupants) do flee(p) end end
end

RegisterNetEvent('vanta-vehiclekeys:client:CarjackResult', function(netId, ok)
    local veh = NetworkGetEntityFromNetworkId(netId)
    if veh == 0 then return end
    for _, p in ipairs(npcsIn(veh)) do
        if ok then
            TaskLeaveVehicle(p, veh, 0)
            PlayPain(p, 6, 0)
            SetTimeout(1250, function() ClearPedTasksImmediately(p) flee(p) end)
        else
            flee(p)
        end
    end
end)

CreateThread(function()
    while true do
        local sleep = 500
        if Config.CarJackEnable and LocalPlayer.state.isLoggedIn and not busy and IsPedArmed(PlayerPedId(), 4) then
            sleep = 100
            local aiming, target = GetEntityPlayerIsFreeAimingAt(PlayerId())
            if aiming and target and target ~= 0 and DoesEntityExist(target) and IsEntityAPed(target) and IsPedInAnyVehicle(target, false)
                and not IsEntityDead(target) and not IsPedAPlayer(target) and not blockedWeapon() then
                local veh = GetVehiclePedIsIn(target, false)
                if GetPedInVehicleSeat(veh, -1) == target and #(GetEntityCoords(PlayerPedId()) - GetEntityCoords(target)) < 5.0 then
                    carjack(target)
                    sleep = Config.DelayBetweenCarjackings
                end
            end
        end
        Wait(sleep)
    end
end)

-- ── Lockpicks (vanta-smallresources sends this when one is used) ─────────

RegisterNetEvent('lockpicks:UseLockpick', function(advanced)
    if busy then return end
    local ped = PlayerPedId()
    local veh = GetVehiclePedIsIn(ped, false)
    if veh == 0 then
        local closest, distance = Core.Functions.GetClosestVehicle()
        if not closest or closest == 0 then return end
        if (distance or #(GetEntityCoords(ped) - GetEntityCoords(closest))) > Config.Lockpick.Distance then return end
        if GetVehicleDoorLockStatus(closest) < 2 then return end
        veh = closest
    end
    if HasKeys(plateOf(veh)) then return end
    busy = true
    local item = advanced and 'advancedlockpick' or 'lockpick'
    local duration = Core.Functions.TriggerCallback('vanta-vehiclekeys:server:Start', 'lockpick', NetworkGetNetworkIdFromEntity(veh), advanced == true)
    if not duration then busy = false return end
    local started = GetGameTimer()
    local success = skillCheck(Config.Lockpick.Difficulty[item] or 'medium')
    local left = duration - (GetGameTimer() - started)
    if left > 0 then Wait(left) end
    TriggerServerEvent('vanta-vehiclekeys:server:Finish', 'lockpick', success)
    busy = false
end)

-- ── Handing keys over ──────────────────────────────────────────────────────

RegisterNetEvent('vanta-vehiclekeys:client:GiveKeys', function(target)
    local veh = targetVehicle()
    if not veh then return Core.Functions.Notify(Lang:t('notify.vehclose'), 'error') end
    TriggerServerEvent('vanta-vehiclekeys:server:GiveKeysTo', NetworkGetNetworkIdFromEntity(veh), target)
end)

-- The old event resources send after a server spawned a vehicle for this player
RegisterNetEvent('vehiclekeys:client:SetOwner', function(plate)
    plate = type(plate) == 'string' and plate:gsub('^%s+', ''):gsub('%s+$', ''):upper()
    if not plate or HasKeys(plate) then return end
    local here = GetEntityCoords(PlayerPedId())
    for _, veh in ipairs(GetGamePool('CVehicle')) do
        if plateOf(veh) == plate and #(here - GetEntityCoords(veh)) < 15.0 then
            TriggerServerEvent('vanta-vehiclekeys:server:ClaimSpawned', NetworkGetNetworkIdFromEntity(veh))
            return
        end
    end
end)

RegisterNetEvent('qb-vehiclekeys:client:ToggleEngine', function()
    toggleEngine(GetVehiclePedIsIn(PlayerPedId(), false))
end)

-- ── Exports ────────────────────────────────────────────────────────────────

exports('addNoLockVehicles', function(model) Config.NoLockVehicles[#Config.NoLockVehicles + 1] = model end)
exports('removeNoLockVehicles', function(model)
    for i = #Config.NoLockVehicles, 1, -1 do if Config.NoLockVehicles[i] == model then table.remove(Config.NoLockVehicles, i) end end
end)

AddEventHandler('onResourceStop', function(name)
    if name ~= GetCurrentResourceName() then return end
    if fobOpen or skillPromise then SetNuiFocus(false, false) end
    if busy then exports['vanta-core']:HideText() end
end)
