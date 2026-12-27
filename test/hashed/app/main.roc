## The app test/hashed.test.mjs builds: files in static/ its markup names, which name others (D-281).
app [program] { pf: platform "../../../server/platform/main.roc" }

import Generated/App

program = App.program({
	init!: |_started| Ok({}),
})
