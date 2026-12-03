## Pomodoro: a focus timer, in a browser and, the same page, on an Android phone (D-063). rocx writes
## the program from routes/ (`Generated/App`: the page, `GET /api/today` and
## `POST /api/sessions`); this says what is around it: the database (SQLite, a file beside the
## server: each focus session done is a row) and its plugins, the browser's halves of the sound a
## session's end plays and the buzz (packages/device's audio and vibrate plugins). A phone needs
## neither script: its host plays and buzzes itself.
app [program] { device: "../../packages/device/main.roc", pf: platform "../../server/platform/main.roc", testing: "../../packages/testing/main.roc" }

import device.AudioPlayer
import device.Vibrator
import Generated/App

program = App.program({
	init!: |_started| Ok({}),
	database: Sqlite("data/pomodoro.db"),
	plugins: [AudioPlayer.plugin(), Vibrator.plugin()],
})
