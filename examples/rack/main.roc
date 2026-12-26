## Rack: a score keeper for letter-tile word games, with no server data. rocx writes the program
## from routes/ (`Generated/App`: the game and the games played); this says what is around it: two
## plugins, the browser's halves of packages/device. `BrowserStorage` keeps the players, the game in
## progress and the games played in the browser's `localStorage`; `Updater` answers that a browser has
## nothing to update. A phone needs no script: its shell keeps them, and its host has the updates. The app has no endpoints and no database of its own, so `rocx build --static` copies
## it whole, and a phone app built with no server address asks for nothing.
app [program] { device: "../../packages/device/main.roc", intl: "../../packages/intl/main.roc", pf: platform "../../server/platform/main.roc", qr: "../../packages/qr/main.roc" }

import device.BrowserStorage
import device.Updater
import Generated/App

program = App.program({
	init!: |_started| Ok({}),
	plugins: [BrowserStorage.plugin(), Updater.plugin()],
})
