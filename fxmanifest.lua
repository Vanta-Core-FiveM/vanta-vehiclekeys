fx_version 'cerulean'
game 'gta5'
lua54 'yes'
name 'vanta-vehiclekeys'
author 'Vanta Core (based on qb-vehiclekeys by Kakarot)'
description 'Vehicle keys and locks for Vanta Core: key fob, engine, hotwiring, lockpicking and carjacking, all decided by the server'
version '2.0.0'
repository 'https://github.com/Vanta-Core-FiveM/vanta-vehiclekeys'

-- Resources that use qb-vehiclekeys's exports and events keep working.
provide 'qb-vehiclekeys'

shared_scripts {
    '@vanta-core/shared/locale.lua',
    'locales/en.lua',
    'locales/*.lua',
    'config.lua',
}

server_scripts {
    '@oxmysql/lib/MySQL.lua',
    'server/main.lua',
}
client_script 'client/main.lua'

ui_page 'html/index.html'

files {
    'html/index.html',
    'html/vanta.css',
    'html/keys.css',
    'html/app.js',
}

dependencies {
    'vanta-core',
    'oxmysql',
}
