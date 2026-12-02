Config = {}

-- ── Keys ───────────────────────────────────────────────────────────────────
Config.PersistentKeys = true           -- keys are kept on the character (metadata) across restarts
Config.GiveKeysDistance = 3.0          -- how close someone must be to be handed keys

-- ── Locking ────────────────────────────────────────────────────────────────
Config.LockToggleDist = 8.0            -- how far away you can lock / unlock with the fob (L)
Config.LockToggleAnimation = {
    AnimDict = 'anim@mp_player_intmenu@key_fob@',
    Anim = 'fob_click',
    Prop = 'prop_cuff_keys_01',
    PropBone = 57005,
    WaitTime = 500,
}
Config.UseKeyfob = false               -- true: L on foot opens a key fob (lock, unlock, trunk, engine) instead

-- NPC cars (the server sets these when a player tries to get in)
Config.LockNPCDrivingCars = true       -- cars driven by NPCs are locked (false: you can pull the driver out and take it)
Config.LockNPCParkedCars = true        -- parked NPC cars are locked

-- ── Lockpicking (lockpick / advancedlockpick items) ────────────────────────
Config.Lockpick = {
    Distance = 2.5,
    Cooldown = 3,                      -- seconds between attempts
    BreakChance = { lockpick = 0.5, advancedlockpick = 0.2 }, -- chance the pick breaks on each attempt
    Difficulty = { lockpick = 'medium', advancedlockpick = 'easy' },
}

-- ── Hotwiring (H in the driver's seat of a car you have no keys for) ───────
Config.HotwireChance = 0.5
Config.TimeBetweenHotwires = 5000      -- ms
Config.minHotwireTime = 20000          -- ms
Config.maxHotwireTime = 40000          -- ms

-- ── Carjacking (aim a gun at an NPC driver) ────────────────────────────────
Config.CarJackEnable = true
Config.CarjackingTime = 7500           -- ms
Config.DelayBetweenCarjackings = 10000 -- ms
Config.CarjackChance = {               -- by weapon type (vanta-core's shared weapons list)
    ['Pistol'] = 0.5,
    ['Submachine Gun'] = 0.75,
    ['Shotgun'] = 0.9,
    ['Assault Rifle'] = 0.9,
    ['Light Machine Gun'] = 0.99,
    ['Sniper Rifle'] = 0.99,
    ['Heavy Weapons'] = 0.99,
}
Config.TakeKeysFromBodyTime = 2500     -- ms to take keys from a dead NPC driver

-- ── Police alerts ──────────────────────────────────────────────────────────
Config.AlertCooldown = 10000           -- ms
Config.PoliceAlertChance = 0.75        -- during the day
Config.PoliceNightAlertChance = 0.50   -- 01:00-06:00
-- Sent on the server as TriggerEvent(Config.PoliceAlertEvent, source, message, coords) so a police
-- resource can show it (vanta-policejob listens for this one).
Config.PoliceAlertEvent = 'vanta-policejob:server:Alert'

-- ── Job vehicles ───────────────────────────────────────────────────────────
-- Employees can lock, unlock and start any of their job's listed vehicles without keys.
Config.SharedKeys = {
    ['police'] = { requireOnduty = false, vehicles = { 'police', 'police2', 'police3', 'police4', 'policeb', 'policet', 'polmav' } },
    ['ambulance'] = { requireOnduty = false, vehicles = { 'ambulance', 'polmav' } },
    ['mechanic'] = { requireOnduty = false, vehicles = { 'towtruck', 'flatbed' } },
}

-- These can't be carjacked
Config.ImmuneVehicles = { 'stockade' }

-- These never lock
Config.NoLockVehicles = {}

-- These weapons can't be used to carjack
Config.NoCarjackWeapons = {
    'WEAPON_UNARMED', 'WEAPON_KNIFE', 'WEAPON_NIGHTSTICK', 'WEAPON_HAMMER', 'WEAPON_BAT', 'WEAPON_CROWBAR',
    'WEAPON_GOLFCLUB', 'WEAPON_BOTTLE', 'WEAPON_DAGGER', 'WEAPON_HATCHET', 'WEAPON_KNUCKLE', 'WEAPON_MACHETE',
    'WEAPON_FLASHLIGHT', 'WEAPON_SWITCHBLADE', 'WEAPON_POOLCUE', 'WEAPON_WRENCH', 'WEAPON_BATTLEAXE',
    'WEAPON_GRENADE', 'WEAPON_STICKYBOMB', 'WEAPON_PROXMINE', 'WEAPON_BZGAS', 'WEAPON_MOLOTOV',
    'WEAPON_FIREEXTINGUISHER', 'WEAPON_PETROLCAN', 'WEAPON_FLARE', 'WEAPON_BALL', 'WEAPON_SNOWBALL', 'WEAPON_SMOKEGRENADE',
}
