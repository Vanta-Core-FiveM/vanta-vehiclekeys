# vanta-vehiclekeys

Vehicle keys and locks for [Vanta Core](https://github.com/Vanta-Core-FiveM/vanta-core). Forked from qb-vehiclekeys.

- **Keys:** kept on the character, so they survive restarts. `/givekeys [id]` hands them to someone next to you
  (or everyone in the car, or the closest player).
- **Locks:** `L` locks and unlocks the car you're in or the closest one you have keys to, with the key fob
  animation, a sound and flashing lights. With `Config.UseKeyfob`, `L` on foot opens a key fob (lock, unlock,
  trunk, engine) in the Vanta UI.
- **Engine:** `G` starts or stops it. Without keys the engine stays off.
- **NPC cars:** parked and NPC-driven cars are locked.
- **Stealing:** hotwire from the driver's seat (`H`), use a `lockpick` or `advancedlockpick` (a Vanta skill check
  opens the door, or the ignition from the driver's seat), take the keys off a dead driver, or carjack an NPC
  driver at gunpoint. Each can alert the police.
- **Job vehicles:** police, EMS and mechanics can use their job's vehicles without keys (`Config.SharedKeys`).

## Requirements

- [vanta-core](https://github.com/Vanta-Core-FiveM/vanta-core) and [oxmysql](https://github.com/overextended/oxmysql)
- [vanta-inventory](https://github.com/Vanta-Core-FiveM/vanta-inventory), for lockpicks
- [vanta-smallresources](https://github.com/Vanta-Core-FiveM/vanta-smallresources), which makes lockpicks usable

## Installation

Put this folder in your `resources` directory and add, after `vanta-core`:

```cfg
ensure vanta-vehiclekeys
```

It also answers to the `qb-vehiclekeys` name. Settings are in `config.lua`.

### For other resources

Give keys from your **server** code when you spawn a vehicle for a player:

```lua
exports['vanta-vehiclekeys']:GiveKeys(source, plate)
exports['vanta-vehiclekeys']:RemoveKeys(source, plate)
exports['vanta-vehiclekeys']:HasKeys(source, plate)
```

On the client, `exports['vanta-vehiclekeys']:HasKeys(plate)` checks the player's own keys.

Resources that still send the old client event `vehiclekeys:client:SetOwner` after their server spawned a
vehicle should mark the vehicle first, so the claim is accepted:

```lua
exports['vanta-vehiclekeys']:MarkFor(vehicle, source) -- server side, right after spawning
```

## Security

The server decides who has keys and every lock change. A client can only ask, and keys are only given for
something the server can check itself:

- **Hotwiring:** the server picks how long it takes, refuses a finish that comes too early, checks you're still
  in the driver's seat and rolls the chance itself.
- **Lockpicking:** you must carry the lockpick; the server checks the distance, the cooldown and that the door is
  actually locked, and rolls whether the pick breaks. (The skill check itself runs on the client.)
- **Carjacking:** the driver must be an NPC (not a player), alive and close, and you must be holding a weapon that
  can carjack. The chance comes from the weapon's type, on the server.
- **Dead drivers:** the server checks the driver is an NPC and dead.
- **Job vehicles:** the server checks your job, duty and the vehicle's model.
- **Spawned vehicles:** server scripts give keys directly, or mark the vehicle for that character.

### Changes from qb-vehiclekeys

- **Anyone could get keys to any vehicle**, including other players' cars:
  `qb-vehiclekeys:server:AcquireVehicleKeys` gave keys to any client within 7.5 m of the vehicle it named.
  Hotwiring, carjacking and the "SetOwner" spawn event all used it with the result decided on the client.
- **Anyone could lock or unlock any vehicle on the server:** `qb-vehiclekeys:server:setVehLockState` set the lock
  state of whatever vehicle a client named, with no keys or distance check.
- The hotwire chance, the carjack chance and the lockpick result were all rolled on the client.
- Whether a parked car is player-owned was asked of the server with a callback any client could use to probe plates.
- The keys list held keys forever in memory after a player's last character left; it's still kept (cheap), but only
  read for that character.
- Replaced: the progress bar (which needed the `progressbar` resource), the `qb-minigames` skill bar and the
  jQuery / Font Awesome key fob, with the Vanta UI. No external scripts or CDNs.
- Removed `qb-vehiclekeys:server:breakLockpick` (the server now decides when a pick breaks) and
  `checkPlayerOwned`.

## Testing

```sh
lua tools/test_server.lua
```

Runs the server code against fake natives (75 checks: the old key and lock holes, locks, keys kept on the
character, NPC car locking, dead drivers, hotwiring and its timing, carjacking, lockpicks and breaking,
spawned and job vehicles, handing keys over, the admin commands and exports).

## Credits

Based on qb-vehiclekeys by Kakarot and the QBCore Framework team; their history is kept in this repository's git log.

## License

GPL-3.0, like qb-vehiclekeys (see LICENSE).
