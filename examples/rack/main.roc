## Rack: a score keeper for letter-tile word games, with no server data. rocx writes the program
## from routes/ (`Generated/App`: the game and the games played); this says what is around it: one
## plugin, the browser's half of packages/local (`LocalStore`), which keeps the players, the game in
## progress and the games played in the browser's `localStorage`. A phone needs no script: its shell
## keeps them. The app has no endpoints and no database of its own, so `rocx build --static` copies
## it whole, and a phone app built with no server address asks for nothing.
app [program] { intl: "../../packages/intl/main.roc", local: "../../packages/local/main.roc", pf: platform "../../server/platform/main.roc", time: "../../packages/time/main.roc" }

import local.LocalStore
import Generated/App

program = App.program({
	init!: |_started| Ok({}),
	plugins: [LocalStore.plugin({})],
})
