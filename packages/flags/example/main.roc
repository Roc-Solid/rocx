## An app that uses packages/flags: maintenance mode on every request, a route behind a feature
## flag, a page that shows the new checkout to those who have it on, and an admin's route that sets
## a flag's rule while the server runs. The overrides are kept in its database (SQLite) too, by the
## package's plugin, so a restart keeps them (D-057). `rocx dev` runs it, as any app.
app [program] { flags: "../main.roc", pf: platform "../../../server/platform/main.roc" }

import Generated/App
import flags.FeatureFlags

## Every request: routes/+middleware.roc's, then each directory's on the way to its route.
program = App.program({
	init!: |started| Ok({ facts: started }),
	# A file beside where the server starts (`--database-url sqlite:<path>` puts it elsewhere).
	database: Sqlite("data/flags.db"),
	plugins: [FeatureFlags.plugin({})],
})
